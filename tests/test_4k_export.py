"""Real Apple Silicon 4K source-only integration, using synthetic pixels."""
import tempfile,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from export_format import *
with tempfile.TemporaryDirectory(prefix='reelcut-4k-public-') as tmp:
 job=Path(tmp);src=job/'synthetic.mp4'
 run('ffmpeg','-nostdin','-v','error','-y','-f','lavfi','-i','testsrc2=s=2160x3840:r=24000/1001',
     '-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-frames:v','12','-t','0.5005',
     *video_encoder(2160),'-c:a','aac',src)
 clips,project=sources([str(src)])
 clips[0].update(at=0,original=0,offset=0);total=clips[0]['n']
 conf=dict(paths=[str(src)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
 rows=[dict(start=0,end=total,text='Тест 4K',times=[0,max(1,total//2)],accent=0,position='front',uncertain=False)]
 save(job/'config.json',conf);save(job/'plan.json',dict(project=project,clips=clips,groups=[],total=total,removed=0,rows=rows,config=conf))
 save(job/'captions.json',rows);wav(job/'Voice.wav',np.zeros((total*N,2),'f'))
 image=job/'fixture.png';Image.new('RGBA',(80,80),(220,55,25,255)).save(image)
 save(job/'media-tracks.json',dict(version=1,timescale=30,items=[dict(id='test',kind='image',path=str(image),start=0,count=total,sourceStart=0,sourceCount=1,x=.5,y=.8,scale=.2,opacity=1,volume=0)]))
 save(job/'options.json',dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,colorGrade='soft',exportWidth=2160,exportFPS='source'))
 p=sp.run([sys.executable,'-B',str(ROOT/'engine/main.py'),'export'],cwd=job,capture_output=True)
 assert p.returncode==0,(p.stdout.decode(),p.stderr.decode())
 e=job/'Export';profile=load(e/'export-format.json')
 assert (profile['width'],profile['height'],profile['fps'],profile['frames'])==(2160,3840,'24000/1001',12),profile
 assert probe(e/'Clean.mp4')['streams'][0]['width']==2160
 run('ffmpeg','-v','error','-xerror','-i',e/'Reel.mp4','-f','null','-')
 print('4K direct source, 23.976 fps, visual overlay, grade, captions and decoding passed')
