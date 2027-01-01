"""Build the visual edit on the unabridged timeline, before cropping a preview."""
from core import *
from contextlib import ExitStack
from functools import lru_cache
W,H=324,576
STEP=6
VERSION=5
def verify_media(clips):
 for c in clips:
  st=Path(c['path']).stat()
  check([st.st_size,st.st_mtime_ns]==c['stamp'],'Изменился исходник. Повторите анализ.')

@lru_cache(None)
def geometry(path):
 data=json.loads(run('ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=width,height,color_transfer,color_space:stream_side_data=rotation','-of','json',path))['streams'][0]
 w,h=data['width'],data['height']
 if any(abs(meta.get('rotation',0))%180==90 for meta in data.get('side_data_list',[])):w,h=h,w
 return w,h,data.get('color_transfer',''),data.get('color_space','')

def filter_for(c,w,view=(1.,0.,0.)):
 # One resize from the source, so 4K retains detail on close-ups.
 h=w*16//9
 iw,ih,tr,space=geometry(c['path'])
 z,x,y=view
 outw=math.ceil(w*c['z']*z/2)*2;outh=math.ceil(h*c['z']*z/2)*2
 sw=round(w*z/2)*2;sh=round(h*z/2)*2
 matrix='bt709' if space=='bt709' or (not space and max(iw,ih)>=1280) else 'auto'
 color=f'in_color_matrix={matrix}:out_color_matrix=bt709'
 if tr in ('arib-std-b67','smpte2084'):
  # Transfer and gamut conversion for the SDR output format only.
  color=f'in_color_matrix=bt2020:in_transfer={tr}:in_primaries=bt2020:out_primaries=bt709:out_transfer=bt709:out_color_matrix=bt709'
 crop=f'crop={w}:{h}'
 if z!=1:crop+=f':(iw-{sw})/2+{x*sw}:(ih-{sh})/2+{y*sh}'
 return (f'scale={outw}:{outh}:force_original_aspect_ratio=increase:force_divisible_by=2:{color},'
         +('format=yuv420p,' if tr in ('arib-std-b67','smpte2084') else '')+crop+',setsar=1')

def measure(img,boxes):
 rgb=np.asarray(img,dtype=np.float32)
 grid=rgb[::4,::4]
 y=grid@np.array([.2126,.7152,.0722],dtype='f')
 small=y.reshape(16,9,9,9).mean((1,3)).astype(int).ravel()
 boxes=[b for b in boxes if b[2]>9 and b[3]>10]
 boxes.sort(key=lambda b:b[2]*(1-.65*abs((b[0]+b[2]/2)/W-.5)),reverse=True)
 return dict(boxes=boxes,grid=small.tolist())

def scan(c):
 # Decode at low resolution only. Chunk long takes to bound memory.
 result=[]
 for off in range(0,c['n'],900):
  length=min(900,c['n']-off)
  n=(length+STEP-1)//STEP
  vf='fps=30,tpad=stop_mode=clone:stop_duration=0.25,select=not(mod(n\\,6)),'+filter_for(c,W)
  buf=run('ffmpeg','-nostdin','-v','error','-threads','3','-filter_threads','2','-ss',c['start']+off/F,'-i',c['path'],'-an','-vf',vf,'-frames:v',n,'-fps_mode','passthrough','-pix_fmt','rgb24','-f','rawvideo','-')
  check(len(buf)==n*H*W*3,'Недостаточно кадров для анализа '+Path(c['path']).name)
  faces=sp.check_output([AS/'faces'],input=buf,stderr=sp.PIPE).splitlines()
  check(len(faces)==n,'Не удалось проверить положение лиц.')
  for i,frame in enumerate(np.frombuffer(buf,np.uint8).reshape(-1,H,W,3)):
   result.append(dict(at=c['at']+off+STEP*i,**measure(frame,json.loads(faces[i]))))
 return result

def measured_file(c,job):
 fingerprint=digest(json.dumps([VERSION,c],sort_keys=True).encode())
 return job/'.framing'/(fingerprint+'.json')

def measurements(d,job):
 verify_media(d['clips']);geometry.cache_clear()
 cache=job/'.framing';cache.mkdir(exist_ok=True);allclips=[]
 for i,c in enumerate(d['clips']):
  info('Ищу склейки и проверяю положение лиц',2+int(i*23/len(d['clips'])))
  f=measured_file(c,job)
  if not f.exists():save(f,scan(c))
  allclips.append(load(f))
 return allclips

def scenes(c,ss):
 # Large changes in structure survive subtraction of a global exposure step.
 a=c['at'];b=a+c['n'];i=0
 for j in range(1,len(ss)):
  delta=np.subtract(ss[j]['grid'],ss[j-1]['grid'])
  if np.mean(abs(delta-np.median(delta)))>43 and ss[j]['at']-a>=24 and b-ss[j]['at']>=24:
   yield a,ss[j]['at'],ss[i:j]
   i=j;a=ss[j]['at']
 yield a,b,ss[i:]

def phrasing(a,b,rows):
 while b-a>=112:
  choices=[r for r in rows if a+42<=r['start']<=min(a+113,b-39)]
  if not choices:break
  cut=min(choices,key=lambda r:abs(r['start']-a-75)-10*bool(r['accent']))['start']
  yield a,cut
  a=cut
 yield a,b

def rhythm(d,seconds):
 # One clock across all clips. Snap to nearby cuts/phrases without
 # accumulating drift, or keep the requested cadence during long speech.
 period=round(F*min(8,max(1,seconds)))
 tolerance=min(12,round(period*.20))
 anchors={r['start'] for r in d['rows']}
 cuts={c['at'] for c in d['clips']}
 changes=[]
 for target in range(period,d['total'],period):
  if d['total']-target<min(period//2,24):break
  candidates=[k for k in cuts if abs(k-target)<=tolerance]
  if not candidates:candidates=[k for k in anchors if abs(k-target)<=tolerance]
  at=min(candidates,key=lambda k:(abs(k-target),k)) if candidates else target
  if d['total']-at>=12:changes.append(at)
 return changes

def manual_phrasing(a,b,changes):
 bounds=[a]+[x for x in changes if a<x<b]+[b]
 return zip(bounds,bounds[1:])

def crop(c,ss,number,zoom=None):
 if not ss:return [1.,0.,0.]
 if zoom is not None:
  extra=min(.50,max(.05,zoom))
 else:
  extra=auto_zoom(c,ss,number)
 boxes=principal(ss)
 # Lock a single crop over the whole phrase, with room for hair and chin.
 while extra>.033:
  margin=1-1/(1+extra)
  x=y=margin/2
  if boxes:
   l,t,w,h=np.array(boxes).T
   left=max(0.,max(l+w*1.35)/W-1+margin)
   right=min(margin,min(l-w*.35)/W)
   top=max(0.,max(t+h*1.5)/H-1+margin)
   bottom=min(margin,min(t-h*.68)/H)
   if left>right or top>bottom:
    extra-=.018;continue
   x=np.clip(np.median(l+w/2)/W-(1-margin)/2,left,right)
   y=np.clip(margin*.31,top,bottom)
  return [round(float(v),6) for v in (1+extra,x,y)]
 return [1.,0.,0.]

def principal(ss):
 return [box for s in ss for box in s['boxes'] if box[2]>=.65*s['boxes'][0][2]]

def auto_zoom(c,ss,number):
 iw,ih,*_=geometry(c['path'])
 detail=min(iw/1080,ih/1920)/c['z']
 extra=float(np.interp(detail,[.5,.75,1,2],[0,.065,.155,.315]))
 boxes=principal(ss)
 if not boxes:extra=min(extra,.08)
 else:
  extra*=float(np.interp(max(b[2] for b in boxes)/W,[.23,.39,.55],[1,.68,0]))
 if number%4==3:extra*=.73
 return extra

def plan(d,opt,job):
 ss=measurements(d,job)
 from bisect import bisect_right
 shots=[];index=0
 framing=opt.get('framing',True)
 manual=framing and opt.get('manual',False)
 changes=rhythm(d,opt.get('interval',2.5)) if manual else []
 zoom=opt.get('zoom',.20) if manual else None
 for c,group in zip(d['clips'],ss):
  for a,b,frames in scenes(c,group):
   spans=manual_phrasing(a,b,changes) if manual else phrasing(a,b,d['rows']) if framing else [(a,b)]
   for l,r in spans:
    idx=bisect_right(changes,l) if manual else index
    if framing and not manual and r-l>=27:index+=1
    view=[1.,0.,0.]
    if framing and idx%2 and (manual or r-l>=27):
     view=crop(c,[s for s in frames if l-STEP<s['at']<r+STEP],idx,zoom)
    shots.append(dict(a=l,b=r,view=view))
 return dict(version=VERSION,shots=shots)

def render_clean(d,width):
 from render import pipe
 h=width*16//9;motion=d['motion'];window=d.get('window',0)
 with ExitStack() as stack:
  enc=pipe(stack,['-f','rawvideo','-pix_fmt','yuv420p','-s',f'{width}x{h}','-r',F,'-i','-','-i','Voice.wav','-c:v','libx264','-threads','5','-preset','veryfast','-crf','16','-colorspace','bt709','-color_trc','bt709','-color_primaries','bt709','-c:a','aac','-b:a','192k','-movflags','+faststart','Clean.mp4'])
  for c in d['clips']:
   base=window+c['at']
   for shot in motion['shots']:
    a,b=max(base,shot['a']),min(base+c['n'],shot['b'])
    if b<=a:continue
    info('Чередую планы',25+int(28*(a-window)/d['total']))
    vf=filter_for(c,width,shot['view'])
    vf='fps=30,'+vf+',tpad=stop_mode=clone:stop_duration=0.30'
    with ExitStack() as local:
     dec=pipe(local,['-ss',c['start']+(a-base)/F,'-i',c['path'],'-an','-vf',vf,'-frames:v',b-a,'-pix_fmt','yuv420p','-f','rawvideo','-'],True)
     shutil.copyfileobj(dec.stdout,enc.stdin,524288)
     check(dec.wait()==0,'Ошибка декодирования '+c['path'])
  enc.stdin.close();check(enc.wait()==0,'Ошибка сборки монтажа.')
 check(int(probe('Clean.mp4')['streams'][0]['nb_frames'])==d['total'],'Нарушена синхронизация видео.')
