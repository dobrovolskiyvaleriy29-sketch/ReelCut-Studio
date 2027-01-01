"""Speech boundaries and optional noise reduction, both processed locally."""
import ctypes as ct
from core import *

def probabilities(x):
 import onnxruntime as rt
 if hasattr(rt,'disable_telemetry_events'):rt.disable_telemetry_events()
 opts=rt.SessionOptions();opts.intra_op_num_threads=1;opts.inter_op_num_threads=1
 model=rt.InferenceSession(str(AS/'lib/silero_vad/data/silero_vad.onnx'),opts,providers=['CPUExecutionProvider'])
 # Audio is padded to 30fps (1600 samples/frame), not necessarily divisible by 3.
 mono=x.mean(axis=1)
 if len(mono)%3:mono=np.pad(mono,(0,(-len(mono))%3),mode='edge')
 mono=mono.reshape(-1,3).mean(axis=1)
 pcm=np.pad(mono,(64,512-len(mono)%512))
 state=np.zeros((2,1,128),'f');scores=[]
 for a in range(64,len(pcm)-511,512):
  pred,state=model.run(None,dict(input=pcm[a-64:a+512][None].astype('f'),state=state,sr=np.array(16000,dtype='int64')))
  scores.append(pred.item())
 return np.interp((np.arange(len(x)//N)+.5)/F,(np.arange(len(scores))+.5)*.032,scores)

def speech_plan(x,words,threshold,clips):
 n=len(x)//N;keep=np.ones(n,bool)
 if threshold<=0 or not words:return keep
 prob=probabilities(x)
 np.save('speech-confidence.npy',prob)
 active=np.zeros(n,bool)
 for w in words:
  if w.get('conf',1)<.12:continue
  active[max(0,int(w['start']*F)):math.ceil(w['end']*F)]=True
 at=0
 for clip in clips:
  end=at+clip['n'];base=active[at:end];p=prob[at:end]
  if not base.any():at=end;continue # silent B-roll must survive
  # Trust VAD away from known speech only when it persists.
  strong=p>.64
  edges=np.diff(np.r_[0,strong,0].astype(int))
  speech=base.copy()
  for a,b in zip(np.where(edges==1)[0],np.where(edges==-1)[0]):
   if b-a>=5 or base[max(0,a-4):b+4].any():
    speech[a:b]=True
  quiet=np.diff(np.r_[0,~speech,0].astype(int))
  for a,b in zip(np.where(quiet==1)[0],np.where(quiet==-1)[0]):
   edge=a==0 or b==len(base)
   limit=round(F*threshold*(.68 if edge else 1))
   if b-a<limit:continue
   l=a+(0 if not a else 4);r=b-(0 if b==len(base) else 3)
   if r>l+1:keep[at+l:at+r]=False
  at=end
 return keep

def enhance(x):
 """RNNoise uses 10 ms chunks, mono PCM float in int16 scale."""
 lib=ct.CDLL(str(AS/'lib/librnnoise.dylib'))
 p=ct.c_void_p
 lib.rnnoise_create.argtypes=[p];lib.rnnoise_create.restype=p
 lib.rnnoise_destroy.argtypes=[p];lib.rnnoise_destroy.restype=None
 lib.rnnoise_process_frame.argtypes=[p,p,p];lib.rnnoise_process_frame.restype=ct.c_float
 size=lib.rnnoise_get_frame_size()
 check(size==480,'Неподдерживаемая версия шумоподавления.')
 data=x.mean(axis=1)
 if abs(data).max()<.0001:return x
 buf=np.pad(data*32768,(0,2*size-len(x)%size)).astype('f')
 out=np.zeros_like(buf);state=lib.rnnoise_create(None)
 check(state,'Не удалось запустить очистку голоса.')
 try:
  for k in range(0,len(buf),size):lib.rnnoise_process_frame(state,out.ctypes.data+4*k,buf.ctypes.data+4*k)
 finally:lib.rnnoise_destroy(state)
 clean=out[size:size+len(x)]/32768
 def level(y):return np.percentile(np.sqrt((y.reshape(-1,N)**2).mean(axis=1)),88)
 gain=np.clip(level(data)/max(.001,level(clean)),.9,1.55)
 y=.92*gain*clean[:,None]+.08*x
 return y/max(1,float(abs(y).max())/.93)
