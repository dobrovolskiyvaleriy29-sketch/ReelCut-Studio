"""Font coverage, backward-compatible defaults, exact-preview/export checks."""
import os,sys,tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
import fonts,render,placement

def test_glyphs():
 assert fonts.selected({})==(None,None)
 assert fonts.selected({'captionFont':'/etc/passwd','accentFont':False})==(None,None)
 for family in fonts.FAMILIES:
  for bold in (False,True):
   p=fonts.resolve(family,100,bold,'Съёмка Ёж 68 м² 120 ₽')
   assert p.getbbox('Съёмка Ёж 68 м² 120 ₽')[2]>100
  a=render.label('Красивый кадр','regular',family,None)
  b=render.label('Красивый кадр','regular')
  assert a.getbbox() and b.getbbox()
 assert render.label('Новый кадр','regular','helvetica').tobytes()!=render.label('Новый кадр','regular','georgia').tobytes()
 assert render.label('Акцент','script',None,'helvetica').tobytes()!=render.label('Акцент','script',None,'georgiaItalic').tobytes()
 default=render.cover_layer('ПРИМЕР | Новый кадр',True)
 assert default.tobytes()==render.cover_layer('ПРИМЕР | Новый кадр',True,(None,None)).tobytes()
 for style in (True,False,'lamp'):
  im=render.cover_layer('ПРИМЕР | Новый кадр',style,('courier','georgia'))
  assert im.getbbox(),style
  x,y,r,b=im.getbbox()
  # Shadow extends outside glyphs slightly, but remains in the safe frame.
  assert x>=placement.SAFE_LEFT and y>=placement.SAFE_TOP and r<=placement.SAFE_RIGHT and b<=placement.SAFE_BOTTOM,(style,im.getbbox())
 print('Font allowlist, Cyrillic and currency fallback, mask changes, title safe bounds — passed',flush=True)

def test_samples():
 # Two short clips from local synthetic video, identical timeline/options except fonts.
 with tempfile.TemporaryDirectory(prefix='reelcut-fonts-test-') as temp:
  job=Path(temp);source=job/'Source.mp4';total=40
  run('ffmpeg','-y','-v','error','-f','lavfi','-i','color=c=0x344050:s=360x640:r=30','-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-t',sec(total),'-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source)
  clips,project=sources([str(source)]);assert clips[0]['n']==total
  clips[0].update(at=0,original=0,offset=0)
  rows=[dict(start=0,end=total,text='Красивый кадр',times=[0,20],accent=2,position='front',uncertain=False)]
  opt=dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,captionStyle='cinematic',cinematicCaptions=True)
  conf=dict(paths=[str(source)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
  plan=dict(project=project,clips=clips,groups=[],total=total,removed=0,rows=rows,config=conf)
  save(job/'config.json',conf);save(job/'plan.json',plan);save(job/'captions.json',rows);save(job/'sample.json',0)
  wav(job/'Voice.wav',np.zeros((total*N,2),dtype='f'))
  def action(name,options):
   save(job/'options.json',options)
   # A uniform synthetic background has no people. Preseed the real
   # face-cache entry so typography tests are independent of Vision/ANE
   # availability; the ordinary face detector is tested separately.
   from cinema_manifest import media_signature
   width=1080 if name=='export' else 540
   window=0 if name=='sample' else None
   actual_clips=clips
   if window is not None:
    actual_clips=[{**c,'at':c['at'],'start':c['start']+0/F,'n':c['n']} for c in clips]
   actual={**options,'cinematic':False,'dynamic':False,'cinema':[]}
   key=digest(json.dumps([actual_clips,None,False,width,False,media_signature(actual),window,actual.get('colorGrade')],sort_keys=True).encode())
   (job/'.faces').mkdir(exist_ok=True);save(job/'.faces'/(key+'.json'),[[] for _ in range(total)])
   sp.run([sys.executable,'-B',str(ROOT/'engine/main.py'),name],cwd=job,check=True,stdout=sp.DEVNULL)
   result=job/('Export' if name=='export' else 'Sample')
   key=(result/'visual.key').read_text()
   info=load(result/'layers.json')
   pix=run('ffmpeg','-v','error','-ss',sec(30),'-i',result/'Reel.mp4','-frames:v',1,'-vf','scale=360:640','-pix_fmt','rgb24','-f','rawvideo','-')
   assert len(pix)==360*640*3 and int(probe(result/'Reel.mp4')['streams'][0]['nb_frames'])==total
   return key,info,pix
  a=action('sample',opt)
  copt={**opt,'captionFont':'courier','accentFont':'georgiaItalic'}
  b=action('sample',copt)
  assert a[0]!=b[0],(a[0],b[0])
  assert b[1]['captionFont']=='courier' and b[1]['accentFont']=='georgiaItalic'
  assert a[2]!=b[2]
  ex=action('export',copt)
  assert ex[1]['captionFont']=='courier' and ex[1]['accentFont']=='georgiaItalic'
  assert load(job/'Export/saved-options.json')==copt
  assert load(job/'captions.json')==rows
  print('Preview invalidated on font change, video pixels changed, 1080p output exact length, options and cues preserved — passed',flush=True)
if __name__=='__main__':
 test_glyphs();test_samples()
