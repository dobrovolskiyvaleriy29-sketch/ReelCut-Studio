"""Quiet, original non-musical sound textures synced to accent word onsets."""
from core import *

def accent_frames(rows,total):
 out=[]
 for row in rows:
  a,b=int(row['start']),int(row['end'])
  words=row['text'].split();nt=len(words)
  if b<=a or not words:continue
  times=row.get('times',[])
  if len(times)!=nt:times=[a+round((b-a)*i/nt) for i in range(nt)]
  selected=sorted({int(k)-1 for k in (row.get('accents') or [row.get('accent',0)]) if 1<=int(k)<=nt})
  for j in selected:
   # Adjacent highlighted words are one spoken accent, not repetitive clicks.
   if j-1 in selected:continue
   at=max(a,min(b-1,int(times[j])))
   if 0<=at<total:out.append(at)
 # Avoid a double transient if two neighboring cues share effectively one onset.
 frames=[]
 for at in sorted(set(out)):
  if not frames or at-frames[-1]>=4:frames.append(at)
 return frames

def smooth(x,n):
 return np.convolve(x,np.ones(n,dtype='f')/n,mode='same')

def texture(style,seed):
 # Broadband one-shot transients, no tune, tempo, or musical source recording.
 rng=np.random.default_rng(seed)
 length={'ordinary':.13,'cinematic':.25,'lamp':.115}[style]
 n=round(R*length);t=np.arange(n,dtype='f')/R
 x=rng.standard_normal(n).astype('f')
 if style=='ordinary':
  # Soft, close UI tap with a small paper-like tail.
  raw=(smooth(x,8)-smooth(x,70))*np.exp(-t*32)
  raw+=.24*smooth(x,32)*np.exp(-t*20)
 elif style=='cinematic':
  # Short airy sweep into a muted body impact. All components are noise.
  airy=(smooth(x,7)-smooth(x,110))*np.exp(-((t-.070)/.047)**2)
  body=smooth(x,85)*np.exp(-((t-.105)/.026)**2)
  raw=.55*airy+1.8*body
 else:
  # Crisp, but rounded dry pop: higher, shorter and more tightly focused.
  raw=(smooth(x,4)-smooth(x,23))*np.exp(-t*67)
  raw+=.6*smooth(x,36)*np.exp(-t*40)
 env=np.minimum(1,t/.006)*np.minimum(1,(length-t)/.015)
 raw*=env
 raw/=max(1e-8,float(np.abs(raw).max()))
 return raw.astype('f')

def track(rows,voice,total,style,strength=.85):
 fx=np.zeros_like(voice)
 strength=float(np.clip(strength,0,1.25))
 for i,at in enumerate(accent_frames(rows,total)):
  mono=texture(style,884+i*97)
  # The airy cinematic attack leads the actual word slightly; taps start on it.
  offset=round(.070*R) if style=='cinematic' else 0
  anchor=at*N;start=max(0,anchor-offset);left=max(0,offset-anchor)
  end=min(len(voice),start+len(mono)-left)
  if end<=start:continue
  phrase=voice[max(0,anchor-int(.06*R)):min(len(voice),anchor+int(.27*R))]
  rms=float(np.sqrt(np.mean(phrase**2))) if len(phrase) else 0.
  # Respect the voice, including quiet speaking. Peak ceiling ~-24 dBFS.
  amp=float(np.clip(rms*.36,.012,.057))*strength
  fx[start:end]+=mono[left:left+end-start,None]*amp
 # Limit the additional signal only, never compress or normalize the voice.
 np.clip(fx,-.073,.073,out=fx)
 positive=np.maximum(0.,.998-voice)
 negative=np.maximum(0.,.998+voice)
 np.minimum(fx,positive,out=fx);np.maximum(fx,-negative,out=fx)
 return fx
