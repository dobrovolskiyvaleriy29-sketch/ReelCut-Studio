"""Create a standalone local CapCut project. Never update an existing timeline."""
from core import *
from capcut import uid,rng
from dynamic import geometry
from copy import deepcopy
import tempfile,time,fcntl

LIBRARY=Path.home()/'Movies/CapCut/User Data/Projects/com.lveditor.draft'

def clone(src,dst):
 # APFS copy-on-write avoids duplicating large camera originals on this Mac.
 if sp.run(['/bin/cp','-cX',str(src),str(dst)],stderr=sp.DEVNULL).returncode:
  shutil.copyfile(src,dst)
 check(dst.stat().st_size==src.stat().st_size,'Не удалось скопировать '+src.name)

def build(job,stage,folder,project_id):
 ex=job/'Export';d=load(job/'plan.json');layers=load(ex/'layers.json')
 style=load(ROOT/'engine/styles.json');blank=load(ROOT/'engine/blank.json')
 doc,meta,virtual=blank['document'],blank['meta'],blank['virtual']
 tid=uid();now=time.time_ns()//1000;duration=ts(d['total'])
 doc.update(id=tid,duration=duration)
 res=stage/'Resources'/'ReelCut';res.mkdir(parents=True)
 timeline=stage/'Timelines'/tid;timeline.mkdir(parents=True)
 materials=meta['draft_materials'][0]['value'];media={}
 def register(path,name,width=0,height=0,length=duration):
  source=Path(path)
  if source in media:return media[source]
  clone(source,res/name)
  local=uid().lower()
  m=dict(ai_group_type='',create_time=now//1000000,duration=length,enter_from=0,extra_info=name,file_Path=str(folder/'Resources'/'ReelCut'/name),height=height,id=local,import_time=now//1000000,import_time_ms=now,item_source=1,material_color_tag='',md5='',metetype='video' if width else 'music',roughcut_time_range=dict(start=0,duration=length),sub_time_range=dict(start=-1,duration=-1),type=0,width=width)
  materials.append(m);media[source]=m
  virtual['draft_virtual_store'][1]['value'].append(dict(child_id=local,parent_id=''))
  return m
 def track(kind,name):
  t=deepcopy(style['tracks'][kind]);t.update(id=uid(),segments=[],name=name,is_default_name=False)
  if not doc['tracks']:t['flag']=0
  doc['tracks'].append(t);return t
 def ref(key):
  kind,original=style['materials'][key]
  m=deepcopy(original);m['id']=uid();doc['materials'].setdefault(kind,[]).append(m)
  return m
 def add(t,kind,a,b,source=None,offset=None,volume=0.,order=0):
  s=deepcopy(style['tracks'][kind]['segments'][0]);m=ref(s['material_id'])
  s.update(id=uid(),material_id=m['id'],extra_material_refs=[ref(k)['id'] for k in s['extra_material_refs']],target_timerange=rng(a,b),track_render_index=len(doc['tracks'])-1)
  if source:
   m.update(local_material_id=source['id'],path=source['file_Path'],duration=source['duration'])
   if kind==1:m.update(material_name=source['extra_info'],width=source['width'],height=source['height'],has_audio=order==0)
   else:m.update(name=source['extra_info'],music_id=uid())
   length=ts(b)-ts(a);start=ts(a) if offset is None else offset
   check(start+length<=source['duration']+51000,'Интервал выходит за исходник.')
   s.update(source_timerange=dict(start=max(0,min(start,source['duration']-length)),duration=length),volume=volume,last_nonzero_volume=volume or 1.,render_index=order)
  t['segments'].append(s)
  return s,m
 info('Копирую материалы в новый проект',12)
 main=track(1,'Монтаж')
 ai=load(ex/'AI-ranges.json') if (ex/'AI-ranges.json').exists() else []
 # Split the underlying editable footage only where accepted generated footage replaces it.
 boundaries={n for pair in ai for n in pair}
 reframed_end=(layers.get('cover') or {}).get('b',0) if layers.get('depth_cover_shift') and (ex/'DepthClean.mp4').exists() else 0
 if reframed_end:boundaries.add(reframed_end)
 shots=load(ex/'Dynamic.json')['shots'] if (ex/'Dynamic.json').exists() else [dict(a=c['at'],b=c['at']+c['n'],view=[1.,0.,0.]) for c in d['clips']]
 for c in d['clips']:
  path=Path(c['path'])
  valid=path.is_file() and [path.stat().st_size,path.stat().st_mtime_ns]==c['stamp']
  if valid:
   w,h,*_=geometry(c['path'])
   if path not in media:
    length=round(float(probe(path)['format']['duration'])*1e6)
    register(path,f'{len(media)+1:03} - '+path.name,w,h,length)
   source=media[path]
  else:source=register(ex/'Clean.mp4','Clean.mp4',1080,1920)
  for shot in shots:
   a=max(c['at'],shot['a']);b=min(c['at']+c['n'],shot['b'])
   if a>=b:continue
   split=[a]+sorted(x for x in boundaries if a<x<b)+[b]
   for l,r in zip(split,split[1:]):
    reframed=bool(reframed_end and r<=reframed_end)
    replaced=reframed or layers.get('colorGrade') not in (None,'none') or any(x<=l<r<=y for x,y in ai)
    use=register(ex/'DepthClean.mp4','DepthClean.mp4',1080,1920) if reframed else register(ex/'Clean.mp4','Clean.mp4',1080,1920) if replaced else source
    offset=round(1e6*(c['start']+(l-c['at'])/F)) if valid and not replaced else ts(l)
    s,m=add(main,1,l,r,use,offset)
    if valid and not replaced:
     z,x,y=shot['view'];ratio=w/h*16/9
     scale=z*c['z']*max(ratio,1/ratio)
     s['clip']['scale']=dict(x=scale,y=scale)
     s['clip']['transform']=dict(x=z-1-2*x*z,y=1-z+2*y*z)
 if (ex/'Cinema.mov').exists():
  cinema=track(1,'Кинографика')
  video=register(ex/'Cinema.mov','Cinema.mov',720,1280)
  # Keep continuous transparent layer as editable track independent of text and footage.
  add(cinema,1,0,d['total'],video,order=1)
 if layers['events']:
  accents=track(1,'Акценты')
  video=register(ex/'Accents.mov','Accents.mov',720,1280)
  for e in layers['events']:add(accents,1,e['a'],e['b'],video,order=2 if (ex/'Cinema.mov').exists() else 1)
 if layers.get('cover') and (ex/'Cover.mov').exists():
  cover=layers['cover'];end=cover['b']
  video=register(ex/'Cover.mov','Cover.mov',720,1280,length=ts(end))
  add(track(1,'Обложка'),1,0,end,video,order=3)
 if layers['subs']:
  text=track(0,'Речь');group='ru-RU_'+uid();font=ImageFont.truetype(FONT,100)
  for (a,b,word),y in zip(layers['subs'],layers['sub_y'],strict=True):
   s,m=add(text,0,a,b)
   content=json.loads(m['content']);content['text']=word;content['styles'][0]['range']=[0,len(word.encode('utf-16-le'))//2]
   m.update(content=json.dumps(content,ensure_ascii=False),recognize_text=word,words=dict(text=[word],start_time=[0],end_time=[round((b-a)*1000/F)]),group_id=group)
   z=min(1.2,720/max(1,font.getlength(word))) if layers.get('safe_area') else min(1.2,1032/max(1,font.getlength(word)))
   s['clip']['scale']=dict(x=z,y=z);s['clip']['transform']['y']=1-y/640
   if layers.get('safe_area'):s['clip']['transform']['x']=(layers['sub_x']-360)/360
 info('Разделяю голос, титры и эффекты',72)
 voice=ex/'VoiceClean.wav' if layers.get('enhance') else job/d.get('voice','Voice.wav')
 audio=register(voice,'Voice.wav')
 gain=float(layers.get('gain',1.))
 add(track(2,'Голос'),2,0,d['total'],audio,volume=gain)
 if layers.get('cinematic') and layers.get('sound') and (ex/'Sound.wav').exists():
  sound=register(ex/'Sound.wav','Sound.wav')
  add(track(2,'Звуки эффектов'),2,0,d['total'],sound,volume=gain)
 elif layers['events'] and layers['sound']:
  sounds=track(2,'Звук акцентов');sound=register(ex/'Sound.wav','Sound.wav')
  # Preserve the lead-in and decay of effects, including back-to-back captions.
  events=layers['events']
  for i,e in enumerate(events):
   a=max(0,e['a']-2);b=events[i+1]['a']-2 if i+1<len(events) else d['total']
   b=min(b,e['b']+11)
   if b>a:add(sounds,2,a,b,sound,volume=gain)
 refs={m['id'] for group in doc['materials'].values() for m in group}
 for t in doc['tracks']:
  end=0
  for s in t['segments']:
   r=s['target_timerange'];start=r['start']
   check((end==start if t is main else end<=start) and r['duration']>0 and all(k in refs for k in [s['material_id']]+s['extra_material_refs']),'Конфликт дорожек CapCut.')
   end=start+r['duration']
  check(end==duration if t is main else end<=duration,'Неверная длина таймлайна.')
 meta.update(draft_id=project_id,draft_name=folder.name,draft_fold_path=str(folder),draft_root_path=str(folder.parent),tm_draft_create=now,tm_draft_modified=now,tm_duration=duration,draft_timeline_materials_size_=sum(p.stat().st_size for p in res.iterdir()))
 save(stage/'draft_meta_info.json',meta);save(stage/'draft_virtual_store.json',virtual)
 label='Временная шкала 01'
 project=dict(config=dict(color_space=-1,hdr_vivid=False,mixed_track_mode_on=False,render_index_track_mode_on=False,use_float_render=False),id=uid(),main_timeline_id=tid,version=0,create_time=now,update_time=now,timelines=[dict(create_time=now,update_time=now,id=tid,is_marked_delete=False,name=label)])
 save(stage/'Timelines/project.json',project)
 save(stage/'timeline_layout.json',dict(dockItems=[dict(dockIndex=0,ratio=1,timelineIds=[tid],timelineNames=[label])],layoutOrientation=1))
 save(stage/'draft_biz_config.json',dict(timeline_settings={tid:dict(linkage_enabled=False)}))
 (stage/'draft_settings').write_text(f'[General]\ncloud_last_modify_platform=mac\ndraft_create_time={now//1000000}\ndraft_last_edit_time={now//1000000}\nreal_edit_keys=1\nreal_edit_seconds=0\n')
 run('ffmpeg','-y','-nostdin','-v','error','-i',ex/'Reel.mp4','-vf','scale=360:640','-frames:v',1,'-q:v',3,stage/'draft_cover.jpg')
 shutil.copyfile(stage/'draft_cover.jpg',timeline/'draft_cover.jpg')
 blob=json.dumps(doc,ensure_ascii=False,separators=(',',':')).encode()
 for base in [stage,timeline]:
  for name in ('draft_info.json','template-2.tmp'):(base/name).write_bytes(blob)

def publish(job,root=LIBRARY):
 ex=job/'Export'
 check(root.is_dir() and (root/'root_meta_info.json').is_file(),'Откройте CapCut один раз и повторите перенос.')
 check((ex/'revision.json').is_file() and load(ex/'revision.json')==13 and load(ex/'saved-options.json')==load(job/'options.json') and load(ex/'saved-cues.json')==load(job/'captions.json'),'Повторите экспорт с текущими настройками.')
 from media_tracks import read_document,signature
 current_tracks=read_document(job/'media-tracks.json')
 check(not current_tracks.get('items') and (ex/'saved-media-tracks.json').is_file()
       and load(ex/'saved-media-tracks.json')==current_tracks
       and (ex/'saved-media-tracks-signature.json').is_file() and load(ex/'saved-media-tracks-signature.json')==signature([]),
       'Дополнительные дорожки сохраняются в ReelCut. Используйте экспорт MP4.')
 from cinema_manifest import media_signature
 options=load(job/'options.json');signature=media_signature(options)
 if options.get('cinematic'):
  check((ex/'saved-media.json').exists() and load(ex/'saved-media.json')==signature,'Материалы изменились. Повторите экспорт.')
 parts=[(ex/'visual.key').read_text(),load(ex/'saved-options.json'),load(ex/'saved-cues.json')]
 if options.get('cinematic'):parts.append(signature)
 stamp=digest(json.dumps(parts,sort_keys=True).encode())
 link=job/'capcut.json'
 with (job/'.transfer.lock').open('a') as lock:
  fcntl.flock(lock,fcntl.LOCK_EX)
  previous=load(link) if link.exists() else {}
  if previous.get('stamp')==stamp:
   for meta in root.glob('*/draft_meta_info.json'):
    try:found=load(meta).get('draft_id')==previous['id']
    except (OSError,ValueError):continue
    if found and (meta.parent/'draft_info.json').is_file():
     save(link,dict(previous,name=meta.parent.name));return meta.parent
  check(shutil.disk_usage(root).free>sum(p.stat().st_size for p in ex.iterdir())+150000000,'Недостаточно места для проекта CapCut.')
  name='ReelCut — '+job.name[:72];dest=root/name;num=2
  while dest.exists():
   dest=root/(name+f' ({num})');num+=1
  pid=uid()
  with tempfile.TemporaryDirectory(dir=root.parent,prefix='.reelcut-') as tmp:
   stage=Path(tmp)/'project';stage.mkdir()
   build(job,stage,dest,pid)
   info('Сохраняю новый проект',94)
   check(not dest.exists(),'Имя уже занято. Повторите перенос.')
   stage.rename(dest)
  save(link,dict(name=dest.name,id=pid,stamp=stamp))
  return dest
