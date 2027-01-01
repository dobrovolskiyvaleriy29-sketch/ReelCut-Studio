from core import *
from copy import deepcopy
import uuid
def uid():return str(uuid.uuid4()).upper()
def rng(a,b):return {'start':ts(a),'duration':ts(b)-ts(a)}
def replace_all(files,old,new,folder):
 written=[]
 try:
  for f in files:
   check(not (folder/'.locked').exists() and f.read_bytes()==old,'Проект открыт или уже изменился. Повторите анализ.')
   tmp=f.with_name('.reelcut-'+uid())
   with tmp.open('xb') as out:
    out.write(new);out.flush();os.fsync(out.fileno())
   os.replace(tmp,f);written.append(f)
  check(all(f.read_bytes()==new for f in files),'Ошибка сохранения.')
 except BaseException:
  for f in written:
   if f.read_bytes()==new:
    tmp=f.with_name('.rollback-'+uid());tmp.write_bytes(old);os.replace(tmp,f)
  raise
def fileset(folder,doc):
 name=doc['id']
 check(re.fullmatch('[0-9a-fA-F-]{32,36}',name),'Неизвестная версия таймлайна.')
 return [p/f for p in (folder,folder/'Timelines'/name) for f in ('draft_info.json','template-2.tmp')]
def verify(folder,files,blob):
 check(not (folder/'.locked').exists(),'Закройте проект в CapCut и вернитесь на главную.')
 check(all(f.is_file() and f.resolve().is_relative_to(folder.resolve()) and f.read_bytes()==blob for f in files),'Версии проекта расходятся. Оставил только экспорт.')
def install(d,job,restore=False):
 spec=d['project'];check(spec and spec['simple'],'Автозапись доступна для простой одиночной дорожки 9:16, 30 или 60 к/с.')
 p=Path(spec['folder']);buf=(p/'draft_info.json').read_bytes();doc=json.loads(buf);files=fileset(p,doc)
 verify(p,files,buf)
 if restore:
  blob=(job/'before.json').read_bytes()
  check(digest(blob)==spec['hash'] and digest(buf)==load(job/'installed.json')['hash'],'После записи проект менялся. Прямой откат остановлен.')
  replace_all(files,buf,blob,p);(job/'installed.json').unlink();return
 check(digest(buf)==spec['hash'],'Монтаж изменился после анализа. Повторите анализ.')
 check(len(doc['tracks'])==1 and doc['tracks'][0]['type']=='video' and doc['version']==360000,'Неизвестная структура. Используйте файлы экспорта.')
 for c in d['clips']:
  f=Path(c['path']);check([f.stat().st_size,f.stat().st_mtime_ns]==c['stamp'],'Файл изменился.')
 layers=load('layers.json');style=load(ROOT/'engine/styles.json')
 dest=p/'Resources'/('ReelCut_'+uid())
 check(dest.resolve().is_relative_to(p.resolve()),'Проверьте папку ресурсов.')
 assets=[]
 def copyref(ref,source):
  k,m=source[ref];z=deepcopy(m);z['id']=uid();doc['materials'].setdefault(k,[]).append(z);return z
 original=doc['tracks'][0]['segments']
 source={m['id']:(k,m) for k,v in doc['materials'].items() if isinstance(v,list) for m in v if 'id' in m}
 seen=set();clips=[]
 for c in d['clips']:
  idx=c['index'];s=deepcopy(original[idx])
  check(not s.get('common_keyframes') and not s.get('keyframe_refs') and not s.get('group_id'),'В клипе есть ключи или группы. Используйте экспорт.')
  if idx in seen:
   s['id']=uid();s['material_id']=copyref(s['material_id'],source)['id']
   s['extra_material_refs']=[copyref(r,source)['id'] for r in s['extra_material_refs']]
  seen.add(idx)
  s.update(volume=c['gain'],last_nonzero_volume=c['gain'],source_timerange=dict(start=round(c['start']*1e6),duration=ts(c['n'])),target_timerange=rng(c['at'],c['at']+c['n']))
  for z in doc['materials'].get('loudnesses',[]):
   if z['id'] in s['extra_material_refs']:z.update(enable=False,time_range=s['source_timerange'].copy())
  clips.append(s)
 doc['duration']=ts(d['total']);doc['tracks'][0]['segments']=clips
 def track(i):
  t=deepcopy(style['tracks'][i]);t.update(id=uid(),segments=[]);doc['tracks'].append(t);return t
 def item(t,i,a,b):
  s=deepcopy(style['tracks'][i]['segments'][0]);m=copyref(s['material_id'],style['materials'])
  s.update(id=uid(),material_id=m['id'],target_timerange=rng(a,b),track_render_index=len(doc['tracks'])-1,extra_material_refs=[copyref(r,style['materials'])['id'] for r in s['extra_material_refs']])
  t['segments'].append(s);return s,m
 dynamic=Path('Dynamic.json').exists()
 if dynamic:
  name='Clean.mp4';assets.append(name);t=track(1);t['name']='Динамичный монтаж'
  for shot in load('Dynamic.json')['shots']:
   a,b=shot['a'],shot['b'];s,m=item(t,1,a,b)
   m.update(path=str(dest/name),duration=doc['duration'],local_material_id='',material_name=name,width=1080,height=1920,has_audio=True)
   s.update(source_timerange=rng(a,b),volume=0.,last_nonzero_volume=1.,render_index=1)
 if layers['subs']:
  t=track(0);gid='ru-RU_'+uid();font=ImageFont.truetype(FONT,100)
  for (a,b,word),y in zip(layers['subs'],layers.get('sub_y',[689]*len(layers['subs']))):
   s,m=item(t,0,a,b);styletext=json.loads(m['content']);styletext['text']=word;styletext['styles'][0]['range']=[0,len(word)]
   m.update(content=json.dumps(styletext,ensure_ascii=False),recognize_text=word,words=dict(text=[word],start_time=[0],end_time=[round((b-a)*1000/F)]),group_id=gid)
   z=min(1.2,720/max(1,font.getlength(word))) if layers.get('safe_area') else min(1.2,1.2*860/max(1,font.getlength(word)))
   s['clip']['scale']=dict(x=z,y=z);s['clip']['transform']['y']=1-y/640
   if layers.get('safe_area'):s['clip']['transform']['x']=(layers['sub_x']-360)/360
 if layers.get('enhance'):
  for s in clips:s['volume']=0.
  name='VoiceClean.wav';assets.append(name);t=track(2);t['name']='Очищенный голос'
  s,m=item(t,2,0,d['total'])
  m.update(path=str(dest/name),duration=doc['duration'],local_material_id='',name=name,music_id=uid())
  s.update(source_timerange=rng(0,d['total']),volume=1.,last_nonzero_volume=1.)
 for i,name in [(1,'Accents.mov'),(2,'Sound.wav')]:
  if not layers['events'] or (i==2 and not layers['sound']):continue
  assets.append(name);t=track(i)
  for e in layers['events']:
   a,b=e['a'],e['b'];s,m=item(t,i,a,b)
   m.update(path=str(dest/name),duration=doc['duration'],local_material_id='')
   s.update(source_timerange=rng(a,b),volume=float(i==2),last_nonzero_volume=1.)
   if i==1:m.update(material_name=name,width=720,height=1280,has_audio=False);s['render_index']=2 if dynamic else 1
   else:m.update(name=name,music_id=uid())
 refs={m['id']for v in doc['materials'].values() if isinstance(v,list)for m in v if 'id' in m}
 for t in doc['tracks']:
  prev=0
  for s in t['segments']:
   u=s['target_timerange'];check(prev<=u['start'] and u['duration']>0 and all(k in refs for k in [s['material_id']]+s['extra_material_refs']),'Конфликт на таймлайне.')
   prev=u['start']+u['duration'];check(prev<=doc['duration'],'Клип выходит за монтаж.')
 new=json.dumps(doc,ensure_ascii=False,separators=(',',':')).encode()
 (job/'before.json').write_bytes(buf);(job/'applied.json').write_bytes(new)
 if assets:
  dest.mkdir(parents=True)
  for n in assets:shutil.copyfile(n,dest/n)
 verify(p,files,buf);replace_all(files,buf,new,p)
 save(job/'installed.json',dict(hash=digest(new),resources=str(dest)))
