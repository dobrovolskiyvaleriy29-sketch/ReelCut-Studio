from pathlib import Path
import subprocess as sp,json,sys,os,wave,math,hashlib,re,shutil
ROOT=Path(__file__).resolve().parent.parent
AS=ROOT/'assets'
sys.path.insert(0,str(AS/'lib'))
import numpy as np
from PIL import Image,ImageFont,ImageDraw,ImageChops,ImageFilter,ImageOps
F=30
R=48000
N=1600
FONT='/System/Library/Fonts/HelveticaNeue.ttc'
def info(msg,pct):
 print(f'{pct}|{msg}',flush=True)
def check(test,message):
 if not test:raise ValueError(message)
def load(p):return json.loads(Path(p).read_text())
def save(p,data):
 p=Path(p);tmp=p.with_suffix('.pending');tmp.write_text(json.dumps(data,ensure_ascii=False,indent=1));tmp.replace(p)
def digest(data):return hashlib.sha256(data).hexdigest()
def run(*arg):
 return sp.check_output([str(a) for a in arg],stderr=sp.PIPE)
def wav(p,x):
 with wave.open(str(p),'wb') as w:
  w.setparams((2,2,R,0,'NONE',''))
  w.writeframes((np.clip(x,-1,1)*32767).astype('<i2').tobytes())
def readwav(p):
 with wave.open(str(p)) as w:return np.frombuffer(w.readframes(w.getnframes()),'<i2').astype('f').reshape(-1,2)/32768
def sec(t):return round(t/F,6)
def frames(us):return round(us*F/1000000)
def ts(n):return round(n*1000000/F)
def probe(path):
 return json.loads(run('ffprobe','-v','error','-show_entries','stream=width,height,codec_type,nb_frames,codec_name,pix_fmt,duration,r_frame_rate,avg_frame_rate:stream_side_data=rotation:format=duration','-of','json',path))
def sources(paths,max_seconds=300):
 project=None;clips=[]
 if len(paths)==1 and (Path(paths[0]).is_dir() or paths[0].endswith('draft_info.json')):
  p=Path(paths[0]);p=p if p.is_dir() else p.parent
  buf=(p/'draft_info.json').read_bytes()
  try:d=json.loads(buf)
  except:raise ValueError('Этот проект закрытого формата. Выберите исходное видео.')
  check(d.get('tracks') and d['tracks'][0]['type']=='video','Нет основной видеодорожки.')
  project=dict(folder=str(p),hash=digest(buf),simple=len(d['tracks'])==1 and d['fps'] in (30,60) and d['canvas_config']['height']>d['canvas_config']['width'])
  vs={v['id']:v for v in d['materials']['videos']}
  at=0
  for j,s in enumerate(d['tracks'][0]['segments']):
   r=s['source_timerange'];u=s['target_timerange'];c=s['clip']
   check(r and abs(s['speed']-1)<.0001 and not s.get('reverse') and abs(u['start']-at)<35000,'Нужна непрерывная дорожка со скоростью 1×. Можно выбрать экспортированный MP4.')
   if s.get('common_keyframes') or c['rotation'] or any(c['transform'].values()) or any(c['flip'].values()) or abs(c['scale']['x']-c['scale']['y'])>.001:project['simple']=False
   n=frames(u['start']+u['duration'])-frames(u['start']);at=u['start']+u['duration']
   clips.append(dict(path=vs[s['material_id']]['path'],start=r['start']/1e6,n=n,z=max(1,c['scale']['x']),gain=s['volume'],index=j))
 else:
  for j,path in enumerate(paths):
   clips.append(dict(path=path,start=0,z=1.,gain=1.,index=j))
 check(clips,'Нет клипов.')
 seen={}
 for c in clips:
  path=c['path'];f=Path(path)
  check(f.is_file(),'Нет локального исходника '+path)
  if path not in seen:seen[path]=probe(path)
  q=seen[path];vs=[s for s in q['streams'] if s['codec_type']=='video']
  check(vs and any(s['codec_type']=='audio' for s in q['streams']),'У каждого клипа должны быть видео и звук.')
  c['stamp']=[f.stat().st_size,f.stat().st_mtime_ns]
  c.setdefault('n',round(float(vs[0].get('duration') or q['format']['duration'])*F))
  check(c['n']>=1 and c['z']<=5,'Проверьте масштаб и длину клипа.')
  if project and abs(vs[0]['width']/vs[0]['height']-9/16)>.01 and not vs[0].get('side_data_list'):project['simple']=False
 check(0<sum(c['n'] for c in clips)<=F*max_seconds,'Исходники: до десяти минут со сценарием, иначе до пяти минут.')
 return clips,project
def recognize(x):
 import ctypes as ct
 lib=ct.CDLL(str(AS/'vosk/libvosk.dyld'))
 def fn(n,ret,*args):
  f=getattr(lib,'vosk_'+n);f.restype=ret;f.argtypes=args;return f
 p=ct.c_void_p;i=ct.c_int;b=ct.c_char_p
 fn('set_log_level',None,i)(-1)
 model=fn('model_new',p,b)(os.fsencode(AS/'vosk-model-small-ru-0.22'))
 check(model,'Модель распознавания недоступна.')
 rec=fn('recognizer_new',p,p,ct.c_float)(model,16000)
 fn('recognizer_set_words',None,p,i)(rec,1)
 acc=fn('recognizer_accept_waveform',i,p,b,i);get=fn('recognizer_result',b,p)
 pcm=run('ffmpeg','-v','error','-i','Original.wav','-ar','16000','-ac','1','-f','s16le','-')
 words=[]
 for n in range(0,len(pcm),8000):
  part=pcm[n:n+8000]
  if acc(rec,part,len(part)):words+=json.loads(get(rec)).get('result',[])
  if n%128000==0:info('Распознаю русскую речь',8+int(58*n/len(pcm)))
 words+=json.loads(fn('recognizer_final_result',b,p)(rec)).get('result',[])
 return words
def plan_rows(words,keep,boundaries):
 idx=np.r_[0,np.cumsum(keep)]
 rows=[];group=[]
 def push(g):
  if not g:return
  rows.append(dict(text=' '.join(w[2] for w in g),start=g[0][0],end=g[-1][1],times=[w[0] for w in g],accent=0,position='auto',uncertain=any(w[3]<.8 for w in g)))
 small=set('в с а к на по и не из у о во за но от до для об со без про как что я'.split())
 for w in words:
  a=int(idx[min(len(keep),round(F*w['start']))]);b=int(idx[min(len(keep),round(F*w['end']))])
  if b<=a:continue
  if group and (any(group[-1][0]<q<=a for q in boundaries) or group[-1][2].endswith(('.', '!', '?', ',')) or a-group[-1][1]>9 or (len(group)>=3 and lexical(group[-1][2]) not in small) or len(group)>=5):
   push(group);group=[]
  group.append((a,b,w['word'],w.get('conf',1)))
 push(group)
 for i,r in enumerate(rows):
  r['end']=min(int(idx[-1]),r['end']+4,rows[i+1]['start'] if i+1<len(rows) else int(idx[-1]))
 last=-99
 for i,r in enumerate(rows):
  a=r['start'];tokens=r['text'].split()
  if a-last<112 or r['end']-a<22 or len(tokens)>4:continue
  candidates=[(min(len(t),8)+j*.64+(2 if t[0].isupper() else 0)+(1 if t.endswith(('!','?','.')) else 0)-(3 if lexical(t).endswith(('ют','ется','ятся','ала','или','ыми','ий','ой')) else 0)+(3 if t.isdigit() else 0),j)for j,t in enumerate(tokens) if lexical(t) not in small.union('также только если можно или который которой что здесь есть после очень этой это туда сейчас так там свои мы для хочу нет кстати те самые этим этого такой когда будет наши всё все был постоянно этой уже про тоже этот его этот которой вас еще также тебя того сразу хотя потому что каждый была чтобы точно всегда это моей чем такие эти они она теперь взяла просто даже совсем один довольно неделю сегодня теперь довольно сделала появилась появились появился появляется каждая каждый сделать этого такая можно именно чей тебя чуть здесь ведь перед после хочу'.split()) and len(t)>2 and r['end']-r['times'][j]>=10]
  if candidates and max(candidates)[0]>=4.5:
   r['accent']=max(candidates)[1]+1;last=a
 for i,r in enumerate(rows):
  if r['end']-r['start']<len(r['times'])*5:r['uncertain']=True
 return rows
def analyze(config):
 clips,project=sources(config['paths'],600 if config.get('scriptText') and not config.get('captionsOnly') else 300);data=[]
 for i,c in enumerate(clips):
  info('Читаю звук',int(7*i/len(clips)))
  buf=run('ffmpeg','-v','error','-ss',c['start'],'-i',c['path'],'-t',sec(c['n']),'-vn','-ar',R,'-ac',2,'-f','f32le','-')
  x=np.frombuffer(buf,'<f4').reshape(-1,2)[:c['n']*N]
  data.append(np.pad(x,((0,c['n']*N-len(x)),(0,0)))*c['gain'])
 x=np.concatenate(data);del data
 wav('Original.wav',x)
 orig_words=recognize(x)
 info('Сверяю текст и тайминг',67)
 words=align(orig_words,preserve=config.get('captionsOnly',False) or config.get('reviewPauses',False) or bool(config.get('scriptText')),script_reference=bool(config.get('scriptText')))
 if words and lexical(words[-1]['word'])=='следует' and len(words)>1 and lexical(words[-2]['word'])=='продолжение' and all(w.get('conf')==.55 for w in words[-2:]) and words[-1]['end']-words[-2]['start']<.65:
  words=words[:-2]
 save('words.json',words)
 if config.get('captionsOnly'):
  # Keep a one-to-one mapping to the input timeline. No VAD, take
  # selection, fades, level changes or any other ripple edits.
  info('Привязываю субтитры к исходному времени',72)
  at=0
  for c in clips:
   c.update(at=at,original=at,offset=0)
   at+=c['n']
  bounds=[c['at'] for c in clips]+[at]
  rows=plan_rows(words,np.ones(at,bool),bounds)
  from bisect import bisect_right
  for r in rows:r['end']=min(r['end'],bounds[bisect_right(bounds,r['start'])])
  shutil.copyfile('Original.wav','Voice.wav')
  save('plan.json',dict(project=project,clips=clips,groups=[],total=at,removed=0,rows=rows,config=config))
  info('Субтитры готовы · все паузы сохранены',100)
  return
 from audioedit import speech_plan
 info('Ищу паузы между репликами',69)
 script=config.get('scriptText') or ''
 # Preserve original timed words in addition to refined transcription; a
 # script cannot justify cutting speech that the recognizer missed/reworded.
 keep=speech_plan(x,words+orig_words if script else words,config['pause'],clips)
 if script:
  from script_takes import preserve_sentence_pauses
  keep=preserve_sentence_pauses(keep,words,script)
 if config.get('reviewPauses') and config['pause']>0:
  from pauses import stage
  if stage(keep,config,clips,words,project):return
 assemble(config,clips,project,x,words,keep)

def assemble(config,clips,project,x,words,keep):
 check(int(keep.sum())<=F*300,'После удаления пауз осталось больше пяти минут. Разделите запись на части или сократите паузы.')
 info('Выравниваю громкость' if config['level'] else 'Собираю звук',70)
 edits=[];sounds=[];at=out=0
 for c in clips:
  k=keep[at:at+c['n']];e=np.diff(np.r_[0,k,0].astype(int))
  for a,b in zip(np.where(e==1)[0],np.where(e==-1)[0]):
   a,b=int(a),int(b)
   y=x[(at+a)*N:(at+b)*N].copy();gain=1.
   if config['level']:
    loud=np.sqrt(np.mean(y.reshape(b-a,-1)**2,axis=1))
    active=loud[loud>.003]
    if len(active):gain=float(np.clip(.117/np.percentile(active,72),.32,3.5))
    gain=min(gain,.86/max(.001,float(abs(y).max())))
   y*=gain
   fade=np.linspace(0,1,160)[:,None];y[:160]*=fade;y[-160:]*=fade[::-1]
   sounds.append(y);edits.append({**c,'gain':c['gain']*gain,'start':c['start']+a/F,'n':b-a,'at':out,'offset':a,'original':at+a});out+=b-a
  at+=c['n']
 wav('Voice.wav',np.concatenate(sounds))
 from takes import groups
 script=config.get('scriptText') or ''
 if script:
  from script_takes import script_groups
  info('Сверяю дубли со сценарием',85)
  candidates=script_groups(edits,words,script)
 else:candidates=groups(edits,words)
 bounds={c['at'] for c in edits}|{t['start'] for g in candidates for t in g}
 rows=plan_rows(words,keep,sorted(bounds))
 for r in rows:
  r['end']=min([r['end']]+[q for q in bounds if r['start']<q<r['end']])
 save('plan.json',dict(project=project,clips=edits,groups=candidates,total=out,removed=len(keep)-out,rows=rows,config=config))
 info('Разметка готова',100)
def lexical(s):return re.sub(r'[^а-яa-z0-9]','',s.lower().replace('ё','е'))
def align(words,preserve=False,script_reference=False):
 from difflib import SequenceMatcher
 run('ffmpeg','-y','-v','error','-i','Original.wav','-ar','16000','-ac','1','speech.wav')
 if not shutil.which('whisper-cli'):return words
 model=AS/'turbo.bin'
 try:
  run('whisper-cli','-m',model,'-f','speech.wav','-l','ru','-t',4,'-oj','-of','dictation')
 except sp.CalledProcessError:return words
 tokens=[];ref=[]
 for seg in load('dictation.json')['transcription']:
  ts0,ts1=[seg['offsets'][k]/1000 for k in ('from','to')]
  line=[t for t in seg['text'].split() if lexical(t)]
  for i,t in enumerate(line):
   tokens.append(t);ref.append(ts0+(ts1-ts0)*i/len(line))
 if not words or not tokens:return words
 pairs=SequenceMatcher(None,[lexical(w['word']) for w in words],[lexical(t) for t in tokens],autojunk=False)
 res=[]
 for op,a,b,u,v in pairs.get_opcodes():
  if op=='equal':
   for w,t in zip(words[a:b],tokens[u:v]):res.append({**w,'word':t})
  elif op=='delete':
   # A second transcription may collapse repeated phrases into one.
   if preserve:res.extend(dict(w) for w in words[a:b])
   continue
  elif script_reference and op=='replace' and b>a and v-u>max(5,(b-a)*2) and words[b-1]['end']-words[a]['start']<.12*(v-u):
   # A compressed hallucinated segment must not overwrite timed speech.
   res.extend(dict(w) for w in words[a:b])
  elif script_reference and op=='insert' and (v-u)>3 and (words[b]['start'] if b<len(words) else words[b-1]['end']+.1)-(words[b-1]['end'] if b else 0)<.12*(v-u):
   continue
  elif preserve and op=='replace' and b-a==v-u:
   for w,t in zip(words[a:b],tokens[u:v]):res.append({**w,'word':t})
  elif preserve and op=='replace' and any(words[i]['start']-words[i-1]['end']>.32 for i in range(a+1,b)):
   # Never distribute a replacement uniformly across a deliberate pause.
   res.extend(dict(w) for w in words[a:b])
  else:
   l=words[a]['start'] if a<b else (words[a-1]['end'] if a else 0)
   r=words[b-1]['end'] if a<b else (words[b]['start'] if b<len(words) else max(l+.2,ref[v-1]+.2))
   if preserve and op=='insert' and r-l>.40:
    # No timed speech at this location. Avoid captioning a silent gap.
    continue
   if r-l<(v-u)*.093 and res:
    l=max(res[-1]['start']+.08,l-.14);res[-1]['end']=l
   for i,t in enumerate(tokens[u:v]):
    res.append(dict(word=t,start=l+(r-l)*i/(v-u),end=l+(r-l)*(i+1)/(v-u),conf=.55))
 for j,w in enumerate(res):
  a=max(w['start'],res[j-1]['end'] if j else 0)
  w.update(start=a,end=max(a+.068,w['end']))
 return res
