"""Caption lanes on the final, post-crop 720x1280 canvas."""
from core import *
from contextlib import ExitStack

# 720x1280 working frame. Conservative intersection of centered 3:4 and 4:5
# crops, the provided right-side UI guide, and Meta's 14/35/6% ad safe margins.
# Additional padding for blur/shadow and different phone UI.
SAFE_LEFT,SAFE_TOP,SAFE_RIGHT,SAFE_BOTTOM=62,212,584,824
TEXT_X=(SAFE_LEFT+SAFE_RIGHT)//2
TEXT_Y=750


def detect(total,first,last):
 key=Path('source.key').read_text()
 cache=Path.cwd().parent/'.faces'
 cache.mkdir(exist_ok=True)
 path=cache/(key+'.json')
 if path.exists():
  data=load(path)
  if len(data)==total:return data
 info('Проверяю лица на каждом кадре',first)
 with ExitStack() as stack:
  frames=sp.Popen(['ffmpeg','-nostdin','-v','error','-threads','3','-i','Clean.mp4','-an','-vf','scale=324:576','-pix_fmt','rgb24','-f','rawvideo','-'],stdout=sp.PIPE)
  stack.callback(lambda:frames.terminate() if frames.poll() is None else None)
  vision=sp.Popen([AS/'faces'],stdin=frames.stdout,stdout=sp.PIPE)
  stack.callback(lambda:vision.terminate() if vision.poll() is None else None)
  frames.stdout.close()
  data=[]
  for n,line in enumerate(vision.stdout):
   data.append(json.loads(line))
   if n%30==0:info('Проверяю лица на каждом кадре',first+int((last-first)*n/total))
  check(vision.wait()==0 and frames.wait()==0 and len(data)==total,'Не удалось проверить лица. Повторите экспорт.')
 save(path,data)
 return data

def rects(faces,a,b):
 # Expand vertically to cover forehead, chin, tracking error and the shadow.
 return [(max(0,math.floor((x-.20*w)*720/324)-10),max(0,math.floor((y-.38*h)*720/324)-14),
          min(720,math.ceil((x+1.20*w)*720/324)+10),min(1280,math.ceil((y+1.25*h)*720/324)+14))
         for frame in faces[max(0,a-2):b+2] for x,y,w,h in frame if w>=7 and h>=7]

def bands(boxes):
 start=SAFE_TOP+16;end=SAFE_BOTTOM-16;free=[]
 for _,top,_,bottom in sorted(boxes,key=lambda r:r[1]):
  if top-22>start:free.append((start,min(end,top-22)))
  start=max(start,bottom+22)
  if start>=end:break
 if start<end:free.append((start,end))
 return [(a,b) for a,b in free if b>a]

def find_space(boxes,h,center):
 free=bands(boxes)
 if not free:return SAFE_BOTTOM-120,SAFE_BOTTOM-16
 def score(span):
  a,b=span
  return (max(0,h-b+a),max(0,a+h/2-center,center-b+h/2))
 return min(free,key=score)

def regular_positions(subs,faces):
 positions=[];i=0
 while i<len(subs):
  j=i+1
  while j<len(subs) and subs[j][0]-subs[j-1][1]<=6 and subs[j][1]-subs[i][0]<=115:j+=1
  boxes=rects(faces,subs[i][0],subs[j-1][1])
  lo,hi=find_space(boxes,104,TEXT_Y)
  if hi-lo<104 and j>i+1:
   j=i+1;lo,hi=find_space(rects(faces,*subs[i][:2]),104,TEXT_Y)
  positions.extend([int(max(lo+52,min(TEXT_Y,hi-52)))]*(j-i))
  i=j
 return positions

def locate(ev,heights):
 boxes=ev.pop('_faces',[])
 raw=sum(heights)
 scale=min(1.,464/max(1,raw))
 lo,hi=find_space(boxes,round(raw*scale),TEXT_Y)
 scale=min(scale,max(1,hi-lo-4)/max(1,raw))
 hs=[max(1,round(h*scale)) for h in heights]
 total=sum(hs)-sum(min(12,int(min(a,b)*.14)) for a,b in zip(hs,hs[1:]))
 head=ev.get('safe')
 behind=bool(head and ev['position']!='front' and total+100<head[1]<805 and head[2]-head[0]>86)
 if behind:
  top=round(head[1]-total+min(22,hs[-1]*.22))
  # If the mask edge is near a detected forehead, raise the whole
  # title into the lane just above it instead of dropping to the chest.
  slot=next(((l,r) for l,r in bands(boxes) if l<=top and r-l>=total and r>=head[1]-140),None)
  if slot:
   lo,hi=slot
   top=min(top,hi-total)
  else:behind=False
 if not behind:top=int(max(lo,min(TEXT_Y-total/2,hi-total)))
 # The full entrance, including its first blurred frame, stays in the same lane.
 travel=min(124,max(0,hi-top-total)) if top+total/2>=640 else -min(124,max(0,top-lo))
 ev.update(top=top,behind=behind,travel=travel,scale=scale)

def protect(layer,faces,n):
 # Final guard for unusually tight closeups or a face crossing the whole frame.
 for box in rects(faces,n,n+1):
  layer.paste((0,0,0,0),box)
 return layer
