"""Local hand pose scanning and shared frame-expression adapter.

Only the selected local source and <=15 seconds of fixed 9:16 framing are
decoded. Vision receives RGB frames via a pipe; no network or model download.
"""
import base64, hashlib, io, json, math, os, re, select, subprocess as sp, sys, tempfile, time
from pathlib import Path
from core import AS, Image, check
MAX_TRACK_FRAMES=450
STEP=3 # 10 samples/s on a 30fps clock
WIDTH,HEIGHT=360,640
FRAME_BYTES=WIDTH*HEIGHT*3
FORMATS='mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mpeg,mpegts,asf'
MIN_CONF=.45
def _number(v,a,b):return type(v) in (float,int) and math.isfinite(v) and a<=v<=b
def _int(v):return type(v) is int
def _roundu(v):
    check(_number(v,0,86400000),'Повреждён источник трекинга.')
    return math.floor(v*1_000_000+0.5)
def base_key(plan,timeline):
    sources=plan['clips']
    if timeline is None:
        clips=[{'source':i,'start':0,'count':s['n']} for i,s in enumerate(sources)]
    else:
        clips=timeline['clips']
        check(timeline['sourceCounts']==[s['n'] for s in sources],'Лента изменилась. Пересчитайте привязку.')
    a=[]
    for s in sources:
        path=base64.b64encode(s['path'].encode('utf-8')).decode('ascii')
        a.append(':'.join(map(str,(path,_roundu(s['start']),_roundu(s.get('z',1)),s['n'],s['at']))))
    b=[':'.join(map(str,(c['source'],c['start'],c['count']))) for c in clips]
    return hashlib.sha256(('R1\n'+'\n'.join(a)+'\n--\n'+'\n'.join(b)).encode('utf-8')).hexdigest()
def tracking_allowed(opt,caption_only):
    if caption_only:return True
    if (opt.get('dynamic') or opt.get('cinematic')) and opt.get('framing',True):return False
    if opt.get('cinematic') and any(e.get('kind')=='ai' and e.get('result') for e in opt.get('cinema') or []):return False
    return True
def project_context(job):
    try:
        plan=json.loads((job/'plan.json').read_text())
        opt=json.loads((job/'options.json').read_text())
        timeline=json.loads((job/'timeline.json').read_text()) if (job/'timeline.json').exists() else None
        check(tracking_allowed(opt,plan.get('config',{}).get('captionsOnly',False)),
              'Трекинг руки требует фиксированного кадрирования без замены видео. Выключите чередование крупности или сбросьте привязку.')
        key=base_key(plan,timeline)
        # The main clean render checks stamps on decode. Verify now as well so
        # a cached preview cannot show stale hand positions after source changes.
        for c in plan['clips']:
            p=Path(c['path']);st=p.stat()
            check(p.is_absolute() and p.is_file() and c.get('stamp')==[st.st_size,st.st_mtime_ns],
                  'Исходник трекинга изменён. Повторите анализ и привязку.')
        return key
    except (KeyError,TypeError,OSError,json.JSONDecodeError) as e:
        raise ValueError('Не удалось проверить исходную ленту трекинга.') from e
def validate_binding(item,key):
    track=item.get('handTrack')
    if track is None:return None
    check(isinstance(track,dict) and set(track)=={'baseKey','start','count','points'} and item['kind']!='audio'
          and isinstance(track.get('baseKey'),str) and re.fullmatch('[0-9a-f]{64}',track['baseKey'])
          and _int(track.get('start')) and _int(track.get('count'))
          and track['start']==item['start'] and track['count']==item['count'] and 6<=track['count']<=MAX_TRACK_FRAMES,
          'Некорректная привязка руки. Сбросьте её и повторите анализ.')
    check(key==track['baseKey'],'Основная лента изменилась. Сбросьте или пересчитайте привязку руки.')
    points=track['points']
    check(isinstance(points,list) and 2<=len(points)<=MAX_TRACK_FRAMES//STEP+1,
          'Повреждена траектория руки.')
    prev=None
    for p in points:
        check(isinstance(p,dict) and set(p)=={'frame','x','y'} and _int(p.get('frame'))
              and _number(p.get('x'),0,1) and _number(p.get('y'),0,1) and 0<=p['frame']<track['count'],
              'Повреждена траектория руки.')
        if prev is None:check(p['frame']==0,'Начало привязки не совпадает с клипом.')
        else:
            check(0<p['frame']-prev['frame']<=STEP and math.hypot(p['x']-prev['x'],p['y']-prev['y'])<=.25,
                  'Некорректные точки привязки руки.')
        prev=p
    return track
def position(track,offset,center_x,center_y):
    """Reference evaluator, also used in tests of the actual expression render."""
    points=track['points']
    if offset<0 or offset>points[-1]['frame']:return None
    left=right=points[-1]
    for a,b in zip(points,points[1:]):
        if a['frame']<=offset<=b['frame']:left,right=a,b;break
    f=(offset-left['frame'])/(right['frame']-left['frame']) if right['frame']!=left['frame'] else 0
    x=left['x']+(right['x']-left['x'])*f;y=left['y']+(right['y']-left['y'])*f
    return (max(0,min(1,center_x+x-points[0]['x'])),max(0,min(1,center_y+y-points[0]['y'])))
def visual_duration(record):
    track=record.get('handTrack')
    if track is None:return record['count']
    return max(0,min(record['count'],track['points'][-1]['frame']+1-record.get('handOffset',0)))
def coordinate_expression(record,axis):
    track=record.get('handTrack')
    if track is None:return f'{record[axis]:.9f}'
    points=track['points']
    # t is the main frame timestamp; the nearest integer is robust to
    # rational time-base conversion. Translate sample window to original track.
    clock=f'(floor(t*30+0.5)-{record["start"]}+{record.get("handOffset",0)})'
    def leaf(a,b):
        slope=(b[axis]-a[axis])/(b['frame']-a['frame'])
        return f'({a[axis]:.9f}+({clock}-{a["frame"]})*{slope:.9f})'
    intervals=list(zip(points,points[1:]))
    def branch(l,r):
        if r-l==1:return leaf(*intervals[l])
        m=(l+r)//2
        return f'if(lt({clock},{intervals[m][0]["frame"]}),{branch(l,m)},{branch(m,r)})'
    curve=branch(0,len(intervals))
    return f'clip({record[axis]:.9f}+{curve}-{points[0][axis]:.9f},0,1)'
def _wait_ready(fd,deadline,write=False):
    left=deadline-time.monotonic()
    check(left>0,'Трекинг превысил допустимое время.')
    a,b,_=select.select([] if write else [fd],[fd] if write else [],[],left)
    check(a or b,'Трекинг превысил допустимое время.')
def _read_exact(fd,size,deadline):
    out=bytearray()
    while len(out)<size:
        _wait_ready(fd,deadline)
        chunk=os.read(fd,size-len(out))
        if not chunk:break
        out+=chunk
    return bytes(out)
def _write_exact(fd,data,deadline):
    view=memoryview(data);i=0
    while i<len(view):
        _wait_ready(fd,deadline,True)
        i+=os.write(fd,view[i:i+16384])
def _line(fd,deadline):
    out=bytearray()
    while len(out)<8192:
        chunk=_read_exact(fd,1,deadline)
        check(chunk,'Vision не вернула точки руки.')
        if chunk==b'\n':return bytes(out)
        out+=chunk
    raise ValueError('Неверный ответ Vision.')
def scan(path,source_start,z,count,detector=None,stamp=None):
    p=Path(path)
    check(p.is_absolute() and p.is_file() and p.suffix.lower() in {'.mp4','.mov','.m4v','.mkv','.avi','.webm','.mpg','.mpeg','.mts','.m2ts','.ts'},
          'Выберите локальный видеоисточник.')
    check(_number(source_start,0,86400) and _number(z,1,3) and _int(count) and 6<=count<=MAX_TRACK_FRAMES,
          'Неверный диапазон трекинга (от 6 кадров до 15 секунд).')
    before=p.stat()
    expected_stamp=[before.st_size,before.st_mtime_ns]
    if stamp is not None:check(stamp==expected_stamp,"Исходник изменён. Повторите анализ речи.")
    detector=Path(detector) if detector is not None else AS/'handpose'
    check(detector.is_file() and os.access(detector,os.X_OK),'Локальный Vision-трекер отсутствует.')
    expected=list(range(0,count,STEP));last=count-1
    if expected[-1]!=last:expected.append(last)
    ww=math.ceil(WIDTH*z/2)*2;hh=math.ceil(HEIGHT*z/2)*2
    filt=f"fps=30,scale={ww}:{hh}:force_original_aspect_ratio=increase:force_divisible_by=2,crop={WIDTH}:{HEIGHT},setsar=1,tpad=stop_mode=clone:stop_duration=0.30,trim=end_frame={count},select='not(mod(n,{STEP}))+eq(n,{last})'"
    with tempfile.TemporaryFile() as es,tempfile.TemporaryFile() as ds:
        dec=sp.Popen(['ffmpeg','-nostdin','-v','error','-threads','2','-protocol_whitelist','file,pipe','-format_whitelist',FORMATS,
                     '-ss',f'{source_start:.9f}','-i',str(p),'-an','-vf',filt,'-fps_mode','passthrough','-pix_fmt','rgb24','-f','rawvideo','-'],stdout=sp.PIPE,stderr=es)
        vision=sp.Popen([str(detector)],stdin=sp.PIPE,stdout=sp.PIPE,stderr=ds)
        frames=[];preview=''
        deadline=time.monotonic()+120
        try:
            # Unbuffered descriptor reads; no bulk unbounded rawvideo allocation.
            for frame in expected:
                raw=_read_exact(dec.stdout.fileno(),FRAME_BYTES,deadline)
                check(len(raw)==FRAME_BYTES,'Исходный фрагмент короче заданного интервала.')
                if frame==0:
                    buf=io.BytesIO()
                    Image.frombytes('RGB',(WIDTH,HEIGHT),raw).save(buf,'JPEG',quality=80)
                    preview=base64.b64encode(buf.getvalue()).decode('ascii')
                _write_exact(vision.stdin.fileno(),raw,deadline)
                palms=json.loads(_line(vision.stdout.fileno(),deadline))
                check(isinstance(palms,list) and len(palms)<=2 and all(isinstance(c,dict) and set(c)=={'x','y','confidence'} and _number(c['x'],0,1) and _number(c['y'],0,1) and _number(c['confidence'],MIN_CONF,1) for c in palms),
                      'Некорректный ответ Vision.')
                frames.append({'frame':frame,'palms':sorted(palms,key=lambda palm:palm['x'])})
            vision.stdin.close()
            check(dec.wait(timeout=5)==0 and vision.wait(timeout=5)==0,'Не удалось завершить локальную проверку руки.')
            after=p.stat();check([after.st_size,after.st_mtime_ns]==expected_stamp,'Исходник изменился во время анализа.')
            return {'preview':preview,'frames':frames}
        finally:
            for task in (dec,vision):
                if task.poll() is None:
                    task.kill();task.wait()
                for stream in (task.stdin,task.stdout):
                    if stream is not None and not stream.closed:stream.close()
if __name__=='__main__':
    try:
        check(len(sys.argv)==7,'Некорректный запрос трекинга.')
        result=scan(sys.argv[1],float(sys.argv[2]),float(sys.argv[3]),int(sys.argv[4]),stamp=[int(sys.argv[5]),int(sys.argv[6])])
        print(json.dumps(result,ensure_ascii=False))
    except Exception as e:
        print(json.dumps({'error':str(e)[:400]},ensure_ascii=False));sys.exit(1)
