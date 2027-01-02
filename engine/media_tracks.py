"""Independent, non-destructive media layers for the 30-fps ReelCut timeline.

All timestamps are integer output frames. Ordered visual items are bottom-to-top;
audio is independent of visual opacity. The user's original file is never
rewritten. No network inputs, generated audio, or shell interpolation.
"""
from core import *
from export_format import video_encoder
import tempfile
from copy import deepcopy
import hand_tracking

VERSION=1
MAX_ITEMS=48
MAX_VISUALS=16
MAX_SIMULTANEOUS_VIDEO=4
MAX_FRAMES=F*300
DECODE_FORMATS='mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mpeg,mpegts,mp3,wav,aiff,aac,flac,ogg,asf,caf'
LOCAL_INPUT=['-protocol_whitelist','file,pipe','-format_whitelist',DECODE_FORMATS]
VIDEO_EXT={'.mov','.mp4','.m4v','.mkv','.webm','.avi','.mpg','.mpeg','.mts','.m2ts','.ts'}
AUDIO_EXT={'.wav','.aif','.aiff','.mp3','.m4a','.aac','.flac','.ogg','.opus','.wma','.caf'}
IMAGE_EXT={'.jpg','.jpeg','.png','.webp','.bmp','.tif','.tiff','.gif','.heic','.heif'}
DEFAULT=dict(version=VERSION,timescale=F,items=[])

def read_document(path):
    return load(path) if path.is_file() else deepcopy(DEFAULT)

def _int(x):return type(x) is int

def _number(x,a,b):
    return type(x) in (float,int) and math.isfinite(x) and a<=x<=b

def _file(path,kind):
    check(isinstance(path,str) and len(path)<=4096 and '\x00' not in path,'Некорректный путь материала.')
    f=Path(path)
    check(f.is_absolute() and f.is_file(),'Локальный материал не найден: '+f.name)
    st=f.stat()
    ext=f.suffix.lower()
    allowed=IMAGE_EXT if kind=='image' else VIDEO_EXT if kind=='video' else AUDIO_EXT|VIDEO_EXT
    check(ext in allowed,'Неподдерживаемый формат: '+f.name)
    limit=100*1024**2 if kind=='image' else 4*1024**3 if kind=='video' else 1024**3
    check(0<st.st_size<=limit,'Файл пустой или слишком большой: '+f.name)
    return f,[st.st_size,st.st_mtime_ns]

def _probe(f):
    # Explicit demuxers and local protocols only. A playlist renamed MP4
    # cannot cause network access or arbitrary file concatenation.
    try:
        result=sp.run(['ffprobe','-v','error',*LOCAL_INPUT,'-show_entries',
                       'stream=width,height,codec_type,duration:stream_side_data=rotation:format=duration',
                       '-of','json',str(f)],capture_output=True,check=True,timeout=15)
        return json.loads(result.stdout)
    except (sp.CalledProcessError,sp.TimeoutExpired,ValueError) as e:
        raise ValueError('Не удаётся прочитать материал: '+f.name) from e

def _duration(q,stream):
    d=stream.get('duration') or q.get('format',{}).get('duration')
    try: value=float(d)
    except (ValueError,TypeError):value=0.
    check(math.isfinite(value) and value>0,'Не удалось определить длительность материала.')
    return max(1,round(value*F))

def _is_heif(f):return Path(f).suffix.lower() in ('.heic','.heif')

def _heif_size(f):
    try:
        result=run('/usr/bin/sips','-g','pixelWidth','-g','pixelHeight','-g','orientation',f).decode(errors='replace')
        dimensions=[re.search(r'^[ \t]*'+key+r':[ \t]*(\d+)[ \t]*$',result,re.M) for key in ('pixelWidth','pixelHeight','orientation')]
        check(dimensions[0] is not None and dimensions[1] is not None,'Не удалось определить размер HEIC.')
        w,h=(int(dimensions[i].group(1)) for i in (0,1));ori=int(dimensions[2].group(1)) if dimensions[2] else 1
        check(w>0 and h>0 and w*h<=45_000_000,'Слишком большое изображение (до 45 Мп).')
        return (h,w) if ori in (5,6,7,8) else (w,h)
    except (OSError,sp.CalledProcessError,ValueError) as e:
        raise ValueError('Не удалось прочитать HEIC: '+f.name+'. Сохраните его как JPEG или PNG.') from e

def _still_size(f):
    if _is_heif(f):return _heif_size(f)
    try:
        with Image.open(f) as src:
            check(src.width>0 and src.height>0 and src.width*src.height<=45_000_000,'Слишком большое изображение (до 45 Мп): '+f.name)
            # Verify contents; apply EXIF orientation again when decoding.
            ori=src.getexif().get(274,1)
            w,h=(src.height,src.width) if ori in (5,6,7,8) else src.size
            src.load()
            return w,h
    except (OSError,ValueError,RuntimeError,Image.DecompressionBombError) as e:
        raise ValueError('Не удалось открыть изображение: '+f.name+'. Используйте JPEG или PNG.') from e

def validate(doc,total):
    """Validate actual source duration/stat and layout. Return resolved metadata.

    The normalized records retain the original item fields, add a file stamp,
    dimensions and audio presence for the render/cache signature. Never trust a
    declared length as sole evidence that bytes exist.
    """
    check(_int(total) and 0<total<=MAX_FRAMES,'Некорректная длина монтажной ленты.')
    check(isinstance(doc,dict) and doc.get('version')==VERSION and doc.get('timescale')==F,
          'Неподдерживаемый формат дополнительных дорожек.')
    items=doc.get('items')
    check(isinstance(items,list) and len(items)<=MAX_ITEMS,'До 48 дополнительных клипов на ролик.')
    ids=set();cache={};out=[]
    hand_key=None
    if any(isinstance(p,dict) and p.get("handTrack") is not None for p in items):
        hand_key=hand_tracking.project_context(Path.cwd())
    for item in items:
        check(isinstance(item,dict),'Повреждён дополнительный клип.')
        uid=item.get('id');kind=item.get('kind')
        check(isinstance(uid,str) and 0<len(uid)<=128 and uid not in ids and kind in ('image','video','audio'),
              'Некорректный идентификатор или тип дополнительного клипа.')
        ids.add(uid)
        check(all(_int(item.get(k)) for k in ('start','count','sourceStart','sourceCount')),
              'Некорректный интервал дополнительного клипа.')
        a,n,s,m=(item[k] for k in ('start','count','sourceStart','sourceCount'))
        check(a>=0 and n>0 and a+n<=MAX_FRAMES and s>=0,'Дополнительный клип выходит за границы монтажной ленты.')
        check((kind=='image' and s==0 and m==1) or (kind!='image' and 0<m<=F*24*60*60 and s+n<=m),
              'Дополнительный клип выходит за границы исходника.')
        check(_number(item.get('x'),0,1) and _number(item.get('y'),0,1)
              and _number(item.get('scale'),.1,1) and _number(item.get('opacity'),0,1)
              and _number(item.get('volume'),0,1),'Некорректные параметры дополнительного клипа.')
        track=hand_tracking.validate_binding(item,hand_key)
        path=item.get('path')
        check(isinstance(path,str) and len(path)<=4096 and '\x00' not in path and Path(path).is_absolute(),
              'Некорректный путь материала.')
        # Retain hidden ranges on the original document for undo. The
        # active render signature covers only media within the edited cut.
        if a>=total:continue
        n=min(n,total-a)
        f,stamp=_file(path,kind)
        key=(str(f),kind,tuple(stamp))
        if key not in cache:
            w=h=actual=0;has_audio=False
            if kind=='image':w,h=_still_size(f);actual=1
            else:
                q=_probe(f);streams=q.get('streams',[])
                audio=next((p for p in streams if p.get('codec_type')=='audio'),None)
                video=next((p for p in streams if p.get('codec_type')=='video'),None)
                wanted=video if kind=='video' else audio
                check(wanted is not None,'Нет нужной дорожки в файле: '+f.name)
                actual=_duration(q,wanted);has_audio=audio is not None
                if kind=='video':
                    w,h=wanted.get('width',0),wanted.get('height',0)
                    check(type(w) is int and type(h) is int and 0<w<=8192 and 0<h<=8192 and w*h<=45_000_000,
                          'Неподдерживаемый размер видео: '+f.name)
                    if any(abs(z.get('rotation',0))%180==90 for z in wanted.get('side_data_list',[])):w,h=h,w
            if kind!='audio':
                check(w and h and h/w<=8,'Слишком узкое изображение или видео: '+f.name)
            cache[key]=(w,h,actual,has_audio)
        w,h,actual,has_audio=cache[key]
        if kind!='image':
            # AVFoundation and ffprobe may differ by one or two frames for
            # variable-rate sources. Rendering still checks decoded lengths.
            check(m<=actual+2 and s+n<=actual+2,'Длительность исходника изменилась: '+f.name)
        record={k:item[k] for k in ('id','kind','path','start','count','sourceStart','sourceCount','x','y','scale','opacity','volume')}
        record.update(count=n,stamp=stamp,width=w,height=h,available=actual,hasAudio=has_audio)
        if track is not None:record["handTrack"]=deepcopy(track)
        out.append(record)
    visuals=[p for p in out if p['kind']!='audio' and p['opacity']>0]
    check(len(visuals)<=MAX_VISUALS,'До 16 фото и видео на ролик.')
    changes=[]
    for p in visuals:
        if p['kind']=='video':changes.extend([(p['start'],1),(p['start']+p['count'],-1)])
    live=0
    for _,delta in sorted(changes):
        live+=delta
        check(live<=MAX_SIMULTANEOUS_VIDEO,'Одновременно можно наложить до четырёх видео.')
    return out

def signature(records):
    return {'version':VERSION,'timescale':F,'items':records}

def confirm_sources(records):
    for p in records:
        _,stamp=_file(p['path'],p['kind'])
        check(stamp==p['stamp'],'Материал изменён: '+Path(p['path']).name+'. Повторите экспорт.')

def windowed(records,window,total):
    """Intersect a sample window and translate item/source starts exactly."""
    result=[]
    for item in records:
        a=max(window,item['start']);b=min(window+total,item['start']+item['count'])
        if a>=b:continue
        p=dict(item,start=a-window,count=b-a)
        if item['kind']!='image':p['sourceStart']+=a-item['start']
        if item.get('handTrack') is not None:p['handOffset']=a-item['start']
        result.append(p)
    return result

def _still_png(p,dest,width):
    source=Path(p['path']);converted=None
    if _is_heif(source):
        # macOS's native HEIF decoder handles iPhone photos locally.
        converted=dest.with_name(dest.stem+'-native.png')
        h=max(2,round(p['height']*width/p['width']))
        check(h<=8640,'Слишком высокое изображение.')
        try:run('/usr/bin/sips','-s','format','png','-Z',max(width,h),source,'--out',converted)
        except sp.CalledProcessError as e:raise ValueError('Не удалось преобразовать HEIC: '+source.name) from e
        source=converted
    with Image.open(source) as src:
        check(src.width*src.height<=45_000_000,'Слишком большое изображение.')
        img=ImageOps.exif_transpose(src).convert('RGBA')
        h=max(2,round(img.height*width/img.width))
        check(h<=8640,'Слишком высокое изображение.')
        img=img.resize((width,h),Image.Resampling.LANCZOS)
        img.save(dest,'PNG')
    if converted:converted.unlink(missing_ok=True)

def _visual_width(p,canvas):
    return max(2,round(canvas*p['scale']/2)*2)

def apply_visuals(records,path,width,total):
    """Single FFmpeg composition in source z-order, before color and captions."""
    items=[p for p in records if p['kind']!='audio' and p['opacity']>0 and hand_tracking.visual_duration(p)>0]
    if not items:return False
    confirm_sources(items)
    path=Path(path);dest=path.with_name('Clean-media.mp4')
    height=width*16//9
    info('Накладываю фото и видео',22)
    try:
        with tempfile.TemporaryDirectory(dir=path.parent,prefix='.media-') as temp:
            args=['ffmpeg','-nostdin','-v','error','-xerror','-y','-threads','2','-i',str(path)]
            graphs=['[0:v]fps=30,setsar=1,setpts=PTS-STARTPTS[main0]']
            for i,p in enumerate(items,1):
                n=p['count'];a=p['start'];w=_visual_width(p,width)
                if p['kind']=='image':
                    img=Path(temp)/('%02d.png'%i);_still_png(p,img,w)
                    args+=['-threads','1','-loop','1','-framerate','30','-t',str(sec(n+1)),'-i',str(img)]
                else:
                    args+=['-threads','2',*LOCAL_INPUT,'-ss',str(sec(p['sourceStart'])),
                           '-t',str(sec(n+2)),'-i',p['path']]
                # Decode at a normalized clock, trim to exactly count, and
                # place the layer's first frame on the output timeline. One
                # or two frames of clone padding tolerate VFR tail rounding.
                chain=f'fps=30,scale={w}:-2:flags=lanczos,setsar=1,format=rgba,'
                chain+=f'colorchannelmixer=aa={p["opacity"]:.8f},tpad=stop_mode=clone:stop_duration={sec(2)},'
                chain+=f'trim=end_frame={n},setpts=PTS-STARTPTS+{a}/30/TB'
                graphs.append(f'[{i}:v:0]{chain}[layer{i}]')
                # Center coordinates are normalized. The output canvas clips
                # any source portion beyond its own edges; no stretching.
                x=f'main_w*{hand_tracking.coordinate_expression(p,"x")}-overlay_w/2'
                y=f'main_h*{hand_tracking.coordinate_expression(p,"y")}-overlay_h/2'
                visible=hand_tracking.visual_duration(p)
                graphs.append(f"[main{i-1}][layer{i}]overlay=x='{x}':y='{y}':enable='between(n,{a},{a+visible-1})':eof_action=pass:repeatlast=0:shortest=0[main{i}]")
            args+=['-filter_complex_threads','2','-filter_complex',';'.join(graphs),'-map',f'[main{len(items)}]',
                   '-map','0:a?','-frames:v',str(total),*video_encoder(width),'-c:a','copy','-movflags','+faststart',str(dest)]
            run(*args)
        actual=probe(dest)['streams'][0]
        check(int(actual.get('nb_frames',-1))==total and (int(actual['width']),int(actual['height']))==(width,height),
              'Дополнительные дорожки изменили размеры или длительность видео.')
        confirm_sources(items)
        dest.replace(path)
        return True
    finally:
        dest.unlink(missing_ok=True)

def audio_track(records,total):
    """Sum independently timed source audio, keeping the original Voice.wav untouched."""
    items=[p for p in records if p['kind']!='image' and p['hasAudio'] and p['volume']>0]
    if not items:return None
    confirm_sources(items)
    mix=np.zeros((total*N,2),dtype='f')
    info('Собираю дополнительный звук',28)
    for p in items:
        expected=p['count']*N;a=p['start']*N
        raw=run('ffmpeg','-nostdin','-v','error','-xerror','-threads','2',*LOCAL_INPUT,
                '-ss',sec(p['sourceStart']),'-i',p['path'],'-map','0:a:0','-vn',
                '-t',sec(p['count']),'-ar',R,'-ac','2','-acodec','pcm_f32le','-f','f32le','-')
        check(len(raw)%8==0,'Не удалось прочитать звук: '+Path(p['path']).name)
        x=np.frombuffer(raw,dtype='<f4').reshape(-1,2)
        # AAC/VFR can end within a frame of video. Keep exact output clock,
        # but do not silently accept materially truncated or broken audio.
        check(len(x)>=expected-2*N and np.isfinite(x).all(),'Звуковая дорожка короче заданного интервала: '+Path(p['path']).name)
        n=min(expected,len(x))
        mix[a:a+n]+=x[:n]*p['volume']
    confirm_sources(items)
    return mix

def add_without_clipping(voice_and_fx,extra,gain):
    """Protect existing speech. Apply headroom only to the added track;
    legacy voice+FX gain/level behavior remains exactly as before."""
    base=voice_and_fx*gain
    if extra is None:return base
    check(extra.shape==base.shape,'Неверная длительность дополнительного звука.')
    # Avoid abrupt global voice attenuation when multiple audio items overlap.
    # Clamp extra signal independently per sample and channel.
    room=np.clip(extra,-0.999-base,0.999-base)
    # A full-level existing signal already outside .999 is not attenuated to
    # make room. Original rendering's own output clipping remains unchanged.
    return np.where(np.abs(base)>=.999,base,base+room)
