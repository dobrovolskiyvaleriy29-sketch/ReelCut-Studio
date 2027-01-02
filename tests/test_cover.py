"""Cover display, lower subtitles, boundary, optional short clip and CapCut."""
import sys,tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from render import cover_spec,cover_layer,cover_parts,opening_captions,arrange
from handoff import build
from test_caption_styles import go
def main():
 assert cover_spec({'coverTitle':' '},400) is None
 assert cover_parts('68 М² ДЛЯ ЛЮБОВНИЦЫ')==('68 М²','ДЛЯ ЛЮБОВНИЦЫ')
 assert cover_parts('ИСКАЛИ ДВУШКУ | ТРЁШКА')==('ИСКАЛИ ДВУШКУ','ТРЁШКА')
 for cinematic in (True,False):
  img=cover_layer('68 М² ДЛЯ ЛЮБОВНИЦЫ',cinematic)
  a=np.array(img);opaque=a[:,:,3]>240
  if cinematic:assert np.count_nonzero(opaque & (a[:,:,0]==171) & (a[:,:,1]==25))>200
  else:
   amber=opaque & (a[:,:,0]>=240) & (a[:,:,1]>135) & (a[:,:,1]<235) & (a[:,:,2]<100)
   assert np.count_nonzero(amber)>200 and len(np.unique(a[:,:,1][amber]))>25
   assert np.count_nonzero(opaque & (a[:,:,0]==255) & (a[:,:,1]==254))>200
  img.save(ROOT/'build'/('cinematic.png' if cinematic else 'ordinary.png'))

 assert cover_spec({'coverTitle':'Заголовок'},400)['b']==120
 assert cover_spec({'coverTitle':'Заголовок','coverSeconds':3},400)['b']==90
 assert cover_spec({'coverTitle':'Заголовок'},20)['b']==20
 assert cover_spec({'coverTitle':'Заголовок'},100,120) is None
 for title in ['6% НА ВЕСЬ СРОК','ИСКАЛИ ДВУШКУ КУПИЛИ ТРЁШКУ','КАК КУПИТЬ КВАРТИРУ В КРАСНОДАРЕ БЕЗ ПЕРВОНАЧАЛЬНОГО ВЗНОСА']:
  l,t,r,b=cover_layer(title).getbbox();assert 10<=l<r<=710 and 125<=t<b<=540,(l,t,r,b)
 with tempfile.TemporaryDirectory(prefix='reelcut-cover-test-') as tmp:
  job=Path(tmp);source=job/'Source.mp4';total=143
  run('ffmpeg','-y','-v','error','-f','lavfi','-i','color=c=0x405064:s=360x640:r=30','-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-t',sec(total),'-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source)
  clips,project=sources([str(source)]);assert clips[0]['n']==total
  clips[0].update(at=0,original=0,offset=0)
  rows=[dict(start=0,end=40,text='Новый ремонт',times=[0,20],accent=2,position='front',uncertain=False),dict(start=50,end=135,text='68 метров',times=[50,100],accent=1,position='front',uncertain=False),dict(start=135,end=143,text='Кухня',times=[135],accent=0,position='front',uncertain=False)]
  conf=dict(paths=[str(source)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
  plan=dict(project=project,clips=clips,groups=[],total=total,removed=0,rows=rows,config=conf)
  save(job/'config.json',conf);save(job/'plan.json',plan);save(job/'captions.json',rows)
  wav(job/'Voice.wav',np.zeros((total*N,2),'f'))
  opt=dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,cinematicCaptions=True,coverTitle='Искали двушку. Купили трёшку.',coverSeconds=4)
  save(job/'options.json',opt);go(job,'export');ex=job/'Export';layers=load(ex/'layers.json')
  assert layers['cover']['style']=='cinematic' and layers['cover']['b']==120 and layers['events'][0]['a']==120,layers
  assert all(y==720 for (a,b,t),y in zip(layers['subs'],layers['sub_y']) if a<120)
  assert all(b<=120 or a>=120 for a,b,t in layers['subs'])
  assert int(probe(ex/'Cover.mov')['streams'][0]['nb_frames'])==120
  assert int(probe(ex/'Reel.mp4')['streams'][0]['nb_frames'])==total
  assert Image.open(ex/'Cover.jpg').size==(1080,1920)
  shutil.copyfile(ex/'Cover.jpg',ROOT/'build/Cover-test.jpg')
  assert np.max(np.abs(readwav(ex/'Mix.wav')))==0
  p=job/'CapCut-test';p.mkdir();build(job,p,p,'test-id')
  d=load(p/'draft_info.json');tracks=[t['name'] for t in d['tracks']]
  assert tracks==['Монтаж','Акценты','Обложка','Речь','Голос'],tracks
  cover_track=d['tracks'][2];assert cover_track['segments'][0]['target_timerange']['duration']==ts(120)
  opt['coverTitle']='';save(job/'options.json',opt);go(job,'export')
  assert not (ex/'Cover.mov').exists() and not (ex/'Cover.jpg').exists()
  assert load(ex/'layers.json')['cover'] is None
 print('Cover 3/4s, short clip, safe layout, caption split, 1080p JPG, CapCut, disabled cover passed')
if __name__=='__main__':main()
