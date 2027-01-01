"""Integration tests: three full-length variants, no original modifications."""
import sys,tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from render import cover_layer,arrange_lamp,compose_lamp
from trials import titles_for
from grade import preset
from trial_sound import track,accent_frames
from handoff import build
from test_caption_styles import go

def main():
 for title in ('ВЫ НЕ | ПОВЕРИТЕ','68 м² для любовницы','КАК КУПИТЬ КВАРТИРУ В КРАСНОДАРЕ БЕЗ ПЕРВОНАЧАЛЬНОГО ВЗНОСА'):
  a=np.asarray(cover_layer(title,'lamp'))
  ys,xs=np.where(a[:,:,3]>100)
  assert xs.min()>=62 and xs.max()<=584 and ys.min()>=212 and ys.max()<=824
  assert np.sum((a[:,:,0]==255)&(a[:,:,1]==80)&(a[:,:,3]>240))>100
 try:titles_for(dict(trialTitles=['same','Same','third']));raise AssertionError('duplicate title accepted')
 except ValueError:pass
 with tempfile.TemporaryDirectory(prefix='reelcut-trial-test-') as tmp:
  job=Path(tmp);source=job/'Source.mp4';total=165
  # Deterministic synthetic visual and test tone: no personal footage.
  run('ffmpeg','-y','-v','error','-f','lavfi','-i','testsrc2=size=540x960:rate=30','-f','lavfi','-i','sine=frequency=440:sample_rate=48000','-t',sec(total),'-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source)
  clips,project=sources([str(source)]);total=clips[0]['n'];clips[0].update(at=0,original=0,offset=0)
  rows=[dict(start=0,end=45,text='Новый ремонт',times=[0,20],accent=2,position='front',uncertain=False),dict(start=46,end=88,text='68 метров',times=[46,65],accent=1,position='front',uncertain=False),dict(start=121,end=total,text='Отличный вариант',times=[121,142],accent=1,position='front',uncertain=False)]
  conf=dict(paths=[str(source)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
  plan=dict(project=project,clips=clips,groups=[],total=total,removed=0,rows=rows,config=conf)
  for file,content in [('config',conf),('plan',plan),('captions',rows)]:save(job/(file+'.json'),content)
  # Source waveform is used for every variant, with no generated music or SFX.
  sig=run('ffmpeg','-v','error','-i',source,'-vn','-ar',R,'-ac',2,'-f','f32le','-')
  x=np.frombuffer(sig,'<f4').reshape(-1,2)[:total*N];x=np.pad(x,((0,total*N-len(x)),(0,0)))
  wav(job/'Voice.wav',x);original=(job/'Voice.wav').read_bytes()
  opt=dict(behind=False,sound=True,strength=.85,enhance=True,captionStyle='lamp',cinematicCaptions=False,cinematic=False,trialMode=True,trialTitles=['68 М² | ДЛЯ ЛЮБОВНИЦЫ','КВАРТИРА | С ВИДОМ','ВЫ НЕ | ПОВЕРИТЕ'],coverSeconds=3,colorGrade='lamp')
  save(job/'options.json',opt);go(job,'trials')
  result=load(job/'trials-result.json');folder=Path(result['folder']);assert len(result['variants'])==3 and len(list(folder.glob('*.mp4')))==3 and not list(folder.rglob('*.jpg'))
  assert load(folder/'.manifest.json')['coverSeconds']==4
  assert (job/'Voice.wav').read_bytes()==original and load(job/'plan.json')==plan and load(job/'captions.json')==rows and load(job/'options.json')==opt
  audio=[];build_path=ROOT/'build'
  for i,v in enumerate(result['variants']):
   video=folder/v['file'];pr=probe(video)
   assert int(pr['streams'][0]['nb_frames'])==total and (int(pr['streams'][0]['width']),int(pr['streams'][0]['height']))==(1080,1920) and 'cover' not in v
   assert v['title']==opt['trialTitles'][i]
   audio.append(run('ffmpeg','-v','error','-i',video,'-vn','-f','s16le','-'))
   run('ffmpeg','-y','-v','error','-ss','3.8','-i',video,'-frames:v','1','-vf','scale=540:960',build_path/f'trial-{i+1}-3.8.png')
   run('ffmpeg','-y','-v','error','-ss','4.2','-i',video,'-frames:v','1','-vf','scale=540:960',build_path/f'trial-{i+1}-4.2.png')
  assert len(set(audio))==3
  assert len(set(map(len,audio)))==1
  # All presets add different subtle accents exactly at marked words; the sound is local.
  assert accent_frames(rows,total)==[20,46,121]
  voice=readwav(job/'Voice.wav');fx=[track(rows,voice,total,style) for style in ('ordinary','cinematic','lamp')]
  for f in fx:
   assert np.max(np.abs(f))<=.07301 and np.any(f)
   assert not np.any(f[:10*N]) and not np.any(f[65*N:110*N])
   assert np.max(np.abs(voice+f))<=1.00001
  assert len({digest(f.tobytes()) for f in fx})==3
  assert not np.any(track(rows,voice,total,'lamp',0))
  assert not np.any(track([dict(r,accent=0,accents=[]) for r in rows],voice,total,'ordinary'))
  assert len(set((folder/v['file']).read_bytes() for v in result['variants']))==3
  # Verify standalone style, separate accents layer, grade baked in editable CapCut background.
  opt.update(sound=False,enhance=False,coverTitle='ВЫ НЕ | ПОВЕРИТЕ');save(job/'options.json',opt);go(job,'export')
  ex=job/'Export';layers=load(ex/'layers.json')
  assert layers['cover']['style']=='lamp' and layers['captionStyle']=='lamp' and layers['colorGrade']=='lamp'
  assert layers['events'] and layers['events'][0]['lampHot']==[0]
  assert (ex/'Accents.mov').is_file() and (ex/'Cover.jpg').is_file()
  assert np.max(np.abs(readwav(ex/'Sound.wav')))==0
  folder=job/'CapCut-test';folder.mkdir();build(job,folder,folder,'test-id')
  doc=load(folder/'draft_info.json');assert any(m.get('material_name')=='Clean.mp4' for m in doc['materials']['videos'])
  for name in ('none','bright','soft','lamp'):
   f=preset({'colorGrade':name})
   if f:run('ffmpeg','-v','error','-i',source,'-an','-vf',f,'-frames:v','1','-f','null','-')
 print('Three 1080p variants, no separate covers, distinct local audio accents, exact frame counts, safe zones, immutable project, lamp standalone, CapCut and color filters passed.')
if __name__=='__main__':main()
