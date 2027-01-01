"""Pause decisions always refer to frame positions on the uncut timeline."""
from core import *

def candidates(keep,words,clips):
 result=[];base=0
 for clip in clips:
  end=base+clip['n']
  edges=np.diff(np.r_[0,~keep[base:end],0].astype(int))
  for l,r in zip(np.where(edges==1)[0].tolist(),np.where(edges==-1)[0].tolist()):
   a,b=l+base,r+base
   before=[w['word'] for w in words if a-4*F<=round(w['end']*F)<=a][-4:]
   after=[w['word'] for w in words if b<=round(w['start']*F)<=b+4*F][:4]
   result.append(dict(start=a,end=b,before=' '.join(before),after=' '.join(after),file=Path(clip['path']).name))
  base=end
 return result

def stage(keep,config,clips,words,project):
 items=candidates(keep,words,clips)
 if not items:return False
 at=0;sources=[]
 for c in clips:
  sources.append(dict(c,at=at));at+=c['n']
 check(at==len(keep),'Не совпадает длина исходников.')
 save('pause-choices.json',[0]*len(items))
 save('plan.json',dict(config=config,clips=sources,total=at,removed=0,project=project,pauses=items,groups=[],rows=[]))
 info('Паузы готовы к проверке',100)
 return True

def mask(plan,decisions):
 items=plan.get('pauses')
 check(items and isinstance(decisions,list) and len(decisions)==len(items),'Проверьте выбор пауз.')
 keep=np.ones(plan['total'],bool);last=0
 # v0.7 used booleans (True meant remove). New values are frames to retain.
 starts={c['at'] for c in plan['clips']}
 ends={c['at']+c['n'] for c in plan['clips']}
 for item,retained in zip(items,decisions):
  a,b=item['start'],item['end']
  check(last<=a<b<=len(keep),'Проверьте границы пауз.')
  if type(retained) is bool:retained=0 if retained else b-a
  check(type(retained) is int and 0<=retained<=b-a,'Проверьте длину паузы.')
  # Trim the middle, or trim from the outside at a clip edge.
  left=0 if a in starts else retained if b in ends else retained//2
  keep[a+left:b-(retained-left)]=False
  last=b
 check(keep.any(),'Не осталось видео. Оставьте хотя бы одну паузу.')
 return keep

def apply(plan):
 from dynamic import verify_media
 choices=load('pause-choices.json')
 keep=mask(plan,choices)
 verify_media(plan['clips'])
 audio=readwav('Original.wav')
 check(len(audio)==plan['total']*N,'Не совпадает длина звука. Повторите анализ.')
 save('pause-review.json',dict(plan,decisions=choices))
 info('Применяю выбранные склейки',15)
 assemble(plan['config'],plan['clips'],plan['project'],audio,load('words.json'),keep)
