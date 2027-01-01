"""Three complete Reels from one unchanged caption-only plan."""
from core import *
from copy import deepcopy
from datetime import datetime
import uuid

STYLES=(('ordinary','01-Обычные'),('cinematic','02-Кинематографичные'),('lamp','03-Контрастные'))

def titles_for(options):
 titles=options.get('trialTitles') or []
 check(isinstance(titles,list) and len(titles)==3,'Введите три разных заголовка.')
 titles=[' '.join(str(t).split()) for t in titles]
 check(all(t.replace('|','').strip() and len(t)<=80 for t in titles) and len({t.replace('|',' ').strip().casefold() for t in titles})==3,'Введите три разных заголовка (до 80 символов).')
 return titles

def export(job,d,opt):
 import render,placement
 from grade import apply_grade
 check(d.get('config',{}).get('captionsOnly') and d.get('removed',0)==0 and not d.get('groups'),'Для пробных Reels сначала сделайте разбор в режиме «Только субтитры».')
 titles=titles_for(opt)
 check(shutil.disk_usage(job).free>max(500_000_000,d['total']/F*16_000_000),'Недостаточно места для трёх видео.')
 root=job/'Пробные Reels';root.mkdir(exist_ok=True)
 name=datetime.now().strftime('%Y-%m-%d %H.%M.%S')+' '+uuid.uuid4().hex[:4]
 tmp=root/('.'+name+'-render');tmp.mkdir()
 original_info=render.info;original_placement=placement.info
 try:
  os.chdir(tmp)
  voice=job/d.get('voice','Voice.wav')
  os.link(voice,'Voice.wav')
  render.info=lambda msg,pct:info('Общий монтаж · '+msg,int(pct*.35))
  render.clean(d,1080)
  apply_grade(opt,Path('Clean.mp4'))
  key=digest(json.dumps([d['clips'],opt.get('colorGrade'),1080],sort_keys=True).encode())
  results=[]
  for idx,((style,label),title) in enumerate(zip(STYLES,titles)):
   folder=tmp/label;folder.mkdir();os.chdir(folder)
   os.link(tmp/'Clean.mp4','Clean.mp4');os.link(voice,'Voice.wav')
   Path('source.key').write_text('trial-'+key)
   variant={**opt,'captionStyle':style,'cinematicCaptions':style=='cinematic','coverTitle':title,'coverSeconds':4,'sound':False,'enhance':False,'dynamic':False,'cinematic':False,'cinema':[],'behind':False}
   render.info=placement.info=lambda msg,pct,i=idx:info(f'{i+1}/3 · {STYLES[i][1][3:]} · '+msg,10+int(i*30+pct*.29))
   render.output(deepcopy(d),variant,1080,trial=True)
   for f in ('Clean.mp4','Voice.wav','Sound.wav','Mix.wav','Speech.srt','source.key','layers.json'):Path(f).unlink(missing_ok=True)
   video=folder/'Reel.mp4'
   s=probe(video)['streams'][0]
   check(int(s['nb_frames'])==d['total'] and (int(s['width']),int(s['height']))==(1080,1920) and any(a.get('codec_type')=='audio' for a in probe(video)['streams']) and not (folder/'Cover.jpg').exists(),'Не удалось подтвердить полную сборку.')
   target=label+'.mp4'
   video.rename(tmp/target);os.chdir(tmp);folder.rmdir()
   results.append(dict(style=style,title=title,file=target))
  os.chdir(tmp)
  for f in ('Clean.mp4','Voice.wav'):Path(f).unlink()
  if (tmp/'.faces').exists():shutil.rmtree(tmp/'.faces')
  save('.manifest.json',dict(total=d['total'],coverSeconds=4,grade=opt.get('colorGrade') or 'none',variants=results))
  os.chdir(job);dest=root/name;tmp.rename(dest)
  save(job/'trials-result.json',dict(folder=str(dest),variants=results))
  info('Три пробных Reels готовы',100)
 finally:
  os.chdir(job);render.info=original_info;placement.info=original_placement
  if tmp.exists():shutil.rmtree(tmp)
