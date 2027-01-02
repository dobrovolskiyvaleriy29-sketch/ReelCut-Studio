from core import *
from export_format import width_for,fps_for,disk_required,verify_format,display_rate
import traceback
def main():
 action=sys.argv[1];job=Path.cwd()
 check(all(shutil.which(x) for x in ['ffmpeg','ffprobe']),'Необходим FFmpeg.')
 if action=='analyze':return analyze(load('config.json'))
 d=load('plan.json')
 if action=='apply-pauses':
  from pauses import apply
  return apply(d)
 check(not d.get('pauses'),'Сначала подтвердите выбор пауз.')
 if action=='select':
  from takes import select
  select(d,load('choices.json'));info('Дубли выбраны',100);return
 check(not d.get('groups'),'Сначала выберите дубли.')
 from timeline import modified as timeline_modified
 timeline=load('timeline.json') if (job/'timeline.json').is_file() else None
 edited=timeline is not None and timeline_modified(timeline,d)
 import media_tracks
 media_doc=media_tracks.read_document(job/'media-tracks.json')
 check(isinstance(media_doc,dict) and media_doc.get('version')==1 and media_doc.get('timescale')==F and isinstance(media_doc.get('items'),list),'Повреждены дополнительные дорожки.')
 has_media=bool(media_doc['items'])
 if has_media and action in ('handoff','install'):
  check(False,'Дополнительные дорожки сохраняются в ReelCut. Используйте экспорт MP4.')
 if has_media and action=='trials':
  check(False,'Пробные Reels сохраняют исходный ролик. Уберите дополнительные дорожки, чтобы создать пробные ролики.')
 if action in ('handoff','install'):
  ex=job/'Export'
  profile=load('options.json')
  check(width_for(profile)==1080 and (profile.get('exportFPS') or '30')=='30','Для переноса редактируемого проекта CapCut выберите Full HD / 30 fps. MP4 поддерживает 4K и исходную частоту.')
  check((ex/'revision.json').is_file() and load(ex/'revision.json')==13 and (ex/'saved-media-tracks.json').is_file()
        and load(ex/'saved-media-tracks.json')==media_doc and load(ex/'saved-media-tracks-signature.json')==media_tracks.signature([]),
        'Повторите экспорт MP4 с текущими дорожками.')
 if edited and action in ('handoff','install','cinema-prepare'):
  check(False,'После изменения монтажной ленты используйте экспорт MP4.')
 if edited and action=='trials':
  check(False,'Пробные Reels сохраняют исходную длительность. Отмените настройки монтажной ленты для этой функции.')
 if action=='handoff':
  from handoff import publish
  publish(job);info('Проект CapCut готов',100);return
 if action in ('install','restore'):
  from capcut import install
  check(action=='restore' or not ((load('options.json').get('coverTitle') or '').strip() or load('options.json').get('cinematic') or (d.get('config',{}).get('captionsOnly') and (load('options.json').get('cinematicCaptions') or load('options.json').get('captionStyle')=='lamp')) or load('options.json').get('colorGrade') not in (None,'none')),'Кинематографичные титры переносятся только в новый проект CapCut.')
  os.chdir(job/'Export');install(d,job,action=='restore');info('Готово',100);return
 from render import clean,output
 opt=load('options.json')
 for obsolete in ('grade','balance'):opt.pop(obsolete,None)
 requested_opt=opt.copy()
 if d.get('config',{}).get('captionsOnly'):
  opt.update(cinematic=False,dynamic=False,cinema=[])
  if opt.get('cinematicCaptions') or opt.get('captionStyle')=='lamp':opt.update(sound=False,enhance=False)
 rows=load('captions.json')
 if edited:
  from timeline import apply
  # Source audio remains untouched. The derived voice is regenerated from
  # validated frame intervals each render, independent of old preview data.
  d=apply(d,timeline,rows,job,job/'.timeline-voice.wav')
  if opt.get('cinematic'):
   # Explicit effects on the former time axis cannot be safely reused.
   opt['cinema']=[]
 else:
  check(len(rows)==len(d['rows']),'Повторите анализ.')
  for row,edit in zip(d['rows'],rows):
   check(len(edit['text'])<160,'Слишком длинная строка.')
   for k in ['text','accent','position']:row[k]=edit[k]
   if 'accents' in edit:row['accents']=edit['accents']
   else:row.pop('accents',None)
 records=media_tracks.validate(media_doc,d['total'])
 tracks_signature=media_tracks.signature(records)
 if action=='trials':
  from trials import export
  return export(job,d,opt)
 width=width_for(opt) if action=='export' else 540
 rate=fps_for(opt,d['clips']) if action=='export' else '30'
 needed=disk_required(d['total'],width);free=shutil.disk_usage('.').free
 check(free>needed,f'Недостаточно свободного места: нужно {needed/1e9:.1f} ГБ, доступно {free/1e9:.1f} ГБ.')
 name='Export' if action=='export' else 'Preview'
 if action=='export':info(f'Экспорт {width} × {width*16//9} · {display_rate(rate)} кадр/с',1)
 if not d.get('config',{}).get('captionsOnly') and (opt.get('dynamic') or opt.get('cinematic')) and opt.get('framing',True):
  from dynamic import plan
  d['motion']=plan(d,opt,job)
 if action=='cinema-prepare':
  check(opt.get('cinematic'),'Выберите кинематографичный режим.')
  from cinema_ai import prepare_packet
  folder=prepare_packet(job,d,opt,load('cinema-request.json'))
  info('Пакет HappyWan готов · '+folder.name,100)
  return
 from cinema_manifest import media_signature, ai_ranges
 signature=media_signature(opt)
 if action=='sample':
  name='Sample'
  a=max(0,min(int(load('sample.json'))-18,d['total']-150));b=min(d['total'],a+150)
  sliced=[]
  for c in d['clips']:
   start=max(a,c['at']);end=min(b,c['at']+c['n'])
   if start<end:sliced.append({**c,'at':start-a,'start':c['start']+(start-c['at'])/F,'n':end-start})
  d.update(clips=sliced,window=a,full=d['total'],total=b-a)
 active_media=media_tracks.windowed(records,d.get('window',0),d['total'])
 tmp=job/('.'+name+'-render')
 tmp.mkdir(exist_ok=True);os.chdir(tmp)
 voice=job/d.get('voice','Voice.wav')
 effect=opt.get('enhance',False)
 if effect:
  from audioedit import enhance
  info('Очищаю голос',25 if 'motion' in d else 1)
  cached=job/('clean-'+digest(voice.read_bytes())[:16]+'.wav')
  if not cached.exists():
   pending=cached.with_suffix('.partial')
   wav(pending,enhance(readwav(voice)));pending.replace(cached)
  voice=cached
 if action=='sample':
  wav('Voice.wav',readwav(voice)[a*N:b*N])
 else:shutil.copyfile(voice,'Voice.wav')
 if 'motion' in d:save('Dynamic.json',d['motion'])
 else:Path('Dynamic.json').unlink(missing_ok=True)
 key_parts=[d['clips'],d.get('motion'),effect if name!='Sample' else False,width,opt.get('cinematic'),signature,d.get('window'),opt.get('colorGrade')]
 if has_media:key_parts.append(tracks_signature)
 key=digest(json.dumps(key_parts,sort_keys=True).encode())
 visual=digest(json.dumps(['4k-export-v13',key,rate,d['rows'],opt['behind'],d.get('window'),opt.get('cinematic'),opt.get('cinematicCaptions'),opt.get('captionStyle'),opt.get('cinema'),opt.get('coverTitle'),opt.get('coverSeconds'),opt.get('coverCenter'),opt.get('captionFont'),opt.get('accentFont'),signature],sort_keys=True).encode())
 old=job/name
 Path('Clean.mp4').unlink(missing_ok=True)
 if (old/'source.key').exists() and (old/'source.key').read_text()==key and (old/'Clean.mp4').exists():
  os.link(old/'Clean.mp4','Clean.mp4')
 else:
  clean(d,width)
  if opt.get('cinematic'):
   from cinema_ai import apply_results
   if apply_results(d,opt,Path('Clean.mp4'),Path('Clean-AI.mp4'),width):
    Path('Clean-AI.mp4').replace('Clean.mp4')
  media_tracks.apply_visuals(active_media,Path('Clean.mp4'),width,d['total'])
  from grade import apply_grade
  apply_grade(opt,Path('Clean.mp4'))
 Path('source.key').write_text(key)
 preview=old/'Reel.mp4'
 reuse=name=='Sample' and (old/'visual.key').exists() and (old/'visual.key').read_text()==visual and preview.is_file()
 extra_audio=media_tracks.audio_track(active_media,d['total'])
 output(d,opt,width,preview if reuse else None,media_audio=extra_audio,final_fps=rate)
 media_tracks.confirm_sources(records)
 del extra_audio
 Path('visual.key').write_text(visual)
 Path('VoiceClean.wav').unlink(missing_ok=True)
 if action=='export' and effect:Path('Voice.wav').rename('VoiceClean.wav')
 else:Path('Voice.wav').unlink()
 if not load('layers.json')['events']:Path('Accents.mov').unlink(missing_ok=True)
 if not opt.get('cinematic'):Path('Cinema.mov').unlink(missing_ok=True)
 if action=='export':
  save('saved-media.json',signature)
  save('AI-ranges.json',ai_ranges(opt,d['total']))
 if action=='export':
  save('revision.json',13);save('saved-options.json',requested_opt);save('saved-cues.json',rows)
  save('export-format.json',verify_format(probe('Reel.mp4')['streams'][0],d['total'],width,rate))
  save('saved-media-tracks.json',media_doc);save('saved-media-tracks-signature.json',tracks_signature)
  if timeline is not None:save('saved-timeline.json',timeline)
  else:Path('saved-timeline.json').unlink(missing_ok=True)
 if width==540:
  for f in ('Sound.wav','Mix.wav','Accents.mov','Cinema.mov','Speech.srt'):Path(f).unlink(missing_ok=True)
 os.chdir(job)
 if (job/name).exists():
  old=job/('.'+name+'-old')
  if old.exists():shutil.rmtree(old)
  (job/name).rename(old)
  try:tmp.rename(job/name)
  except:old.rename(job/name);raise
  shutil.rmtree(old)
 else:tmp.rename(job/name)
 if edited:(job/'.timeline-voice.wav').unlink(missing_ok=True)
 info('Готово',100)
if __name__=='__main__':
 try:main()
 except Exception as e:
  # Keep prior successful exports. Clean only this job's disposable
  # render staging tree; never delete media paths from the document.
  here=Path.cwd()
  if here.name in ('.Export-render','.Preview-render','.Sample-render') and (here.parent/'plan.json').is_file():
   os.chdir(here.parent)
   shutil.rmtree(here,ignore_errors=True)
  for folder in (Path.cwd(),Path.cwd().parent):
   if (folder/'plan.json').is_file():(folder/'.timeline-voice.wav').unlink(missing_ok=True)
  traceback.print_exc(file=sys.stderr)
  if isinstance(e,sp.CalledProcessError) and e.stderr:print(e.stderr.decode(errors='replace'),file=sys.stderr)
  print('ERROR|'+str(e).replace('\n',' ')[:360],flush=True);sys.exit(1)
