from core import *
from difflib import SequenceMatcher

def groups(edits,words):
 # Split self-retakes only where the start of a phrase repeats after a gap.
 parts=[]
 for i,c in enumerate(edits):
  a=c['original'];b=a+c['n']
  ww=[w for w in words if a<=round(w['start']*F)<b]
  if not ww:continue
  tokens=[lexical(w['word']) for w in ww];starts=[0]
  for k in range(4,len(ww)-3):
   if ww[k]['start']-ww[k-1]['end']<.32:continue
   if any(tokens[j:j+4]==tokens[k:k+4] for j in range(k-3)):starts.append(k)
  cuts=[a]+[max(a,round(ww[k]['start']*F)-3) for k in starts[1:]]+[b]
  for k,l in enumerate(starts):
   r=starts[k+1] if k+1<len(starts) else len(ww)
   if r-l<2:continue
   u,v=cuts[k:k+2];ll=u-a
   parts.append(dict(start=c['at']+ll,end=c['at']+v-a,source=c['start']+ll/F,path=c['path'],text=' '.join(w['word'] for w in ww[l:r]),tokens=tokens[l:r],index=c['index']))
 def match(t,u):
  a,b=sorted((t['tokens'],u['tokens']),key=len)
  if len(a)<3:return a==b and len(''.join(a))>=13
  if len(''.join(a))<12:return False
  if a==b:return True
  if len(a)>=4 and b[:len(a)]==a:return True
  # Similar camera takes often have different punctuation or a dropped word.
  return len(a)>=5 and SequenceMatcher(None,a,b,autojunk=False).ratio()>=.86 and a[-2:]==b[-2:]
 result=[];seen=set()
 for i,t in enumerate(parts):
  if i in seen:continue
  same=[t]
  for j in range(i+1,len(parts)):
   if j not in seen and match(t,parts[j]):same.append(parts[j]);seen.add(j)
  if len(same)>1:
   for item in same:item.pop('tokens')
   result.append(same)
 return result

def select(d,choice):
 from dynamic import verify_media
 verify_media(d['clips'])
 groups=d.get('groups',[])
 check(groups and len(groups)==len(choice),'Выберите дубли.')
 keep=np.ones(d['total'],bool)
 for seq,i in zip(groups,choice):
  check(0<=i<=len(seq),'Выберите дубль или оставьте все.')
  for k,x in enumerate(seq,1):
   if i and k!=i:keep[x['start']:x['end']]=False
 check(keep.any(),'Не осталось клипов.')
 idx=np.r_[0,np.cumsum(keep)]
 edits=[]
 for c in d['clips']:
  a=c['at'];edges=np.diff(np.r_[0,keep[a:a+c['n']],0].astype(int))
  for l,r in zip(np.where(edges==1)[0].tolist(),np.where(edges==-1)[0].tolist()):
   edits.append({**c,'at':int(idx[a+l]),'n':r-l,'offset':c['offset']+l,'start':c['start']+l/F,'original':c['original']+l})
 rows=[]
 for row in d['rows']:
  a=row['start'];b=row['end']
  if not keep[a] or idx[b]==idx[a]:continue
  valid=[k for k,x in enumerate(row['times']) if x<len(keep) and keep[x]]
  if not valid:continue
  rr=dict(row,start=int(idx[a]),end=int(idx[b]),times=[int(idx[row['times'][k]]) for k in valid])
  if len(valid)<len(row['times']):
   rr['text']=' '.join(t for i,t in enumerate(row['text'].split()) if i in valid);rr['accent']=0
  rows.append(rr)
 x=readwav('Voice.wav').reshape(-1,N,2)[keep].reshape(-1,2)
 for i in np.where(np.diff(np.flatnonzero(keep))>1)[0]:
  at=(i+1)*N;f=np.linspace(0,1,160)[:,None];x[at-160:at]*=f[::-1];x[at:at+160]*=f
 save('all-takes.json',d)
 d.update(total=int(idx[-1]),excluded=int((~keep).sum()),groups=[],clips=edits,rows=rows,choice=choice)
 wav('Selected.wav',x)
 d['voice']='Selected.wav'
 save('plan.json',d)
