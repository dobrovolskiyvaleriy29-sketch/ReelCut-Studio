"""Original local GSAP templates, alpha, and actual ReelCut export test."""
from pathlib import Path
import sys,json,tempfile,subprocess as sp
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'engine'))
from core import *
from motion_graphics import composition,render,DURATIONS
def main(job):
    job.mkdir(parents=True,exist_ok=False)
    for args in [('headline','<script>','& текст'),('infographic','100','200','<b>','&')]:
        result=composition(*args)
        assert '&lt;' in result and '&amp;' in result
        assert '<script>&' not in result
    assert '0 ₽' not in composition('price','10000','0') # counters safely built from numeric state
    for args in [('headline','x'*33,'y'),('headline','x','y\nz'),('price','10000','10001'),('price','1;alert(1)','0'),('infographic','0','2','a','b'),('infographic','2','3','','b')]:
        try:composition(*args)
        except ValueError:pass
        else:raise AssertionError(args)
    cases=[('headline','ПОЧЕМУ НЕ СТОИТ','ждать снижения цен','',''),('price','99999999','0','',''),('infographic','999999','468000','Срок (месяцев)','Альтернатива')]
    items=[]
    for i,(kind,a,b,c,d) in enumerate(cases):
        dest=job/(kind+'.mov')
        render(kind,a,b,dest,c,d)
        v=probe(dest)['streams'][0];assert int(v['nb_frames'])==120 and v['pix_fmt'].startswith('yuva')
        raw=run('ffmpeg','-v','error','-ss','2','-i',dest,'-vf','alphaextract,scale=360:640,format=gray','-frames:v',1,'-f','rawvideo','-')
        alpha=np.frombuffer(raw,'u1').reshape(640,360)
        ys,xs=np.where(alpha>70)
        assert alpha[10,10]==0 and alpha.max()>200
        assert 22<xs.min()<65 and xs.max()<320 and 100<ys.min()<160 and ys.max()<485
        print(kind,'alpha bounds',xs.min(),ys.min(),xs.max(),ys.max(),flush=True)
        items.append(dict(id=kind,kind='video',path=str(dest),start=i*120,count=120,sourceStart=0,sourceCount=120,x=.5,y=.5,scale=1,opacity=1,volume=0))
    total=360
    source=job/'synthetic.mp4'
    run('ffmpeg','-nostdin','-y','-v','error','-f','lavfi','-i','color=c=blue:s=360x640:r=30','-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-frames:v',total,'-t',sec(total),'-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source)
    clips,pr=sources([str(source)]); assert clips[0]['n']==total
    clips[0].update(at=0,original=0,offset=0)
    conf=dict(paths=[str(source)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
    save(job/'config.json',conf)
    save(job/'plan.json',dict(project=pr,clips=clips,groups=[],total=total,removed=0,rows=[],config=conf))
    save(job/'captions.json',[])
    wav(job/'Voice.wav',np.zeros((total*N,2),'f'))
    voice=(job/'Voice.wav').read_bytes()
    save(job/'options.json',dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,captionStyle='ordinary'))
    doc=dict(version=1,timescale=30,items=items)
    save(job/'media-tracks.json',doc)
    p=sp.run([sys.executable,'-B',str(ROOT/'engine/main.py'),'export'],cwd=job,capture_output=True)
    assert p.returncode==0,(p.stdout.decode(),p.stderr.decode())
    v=job/'Export/Reel.mp4';data=probe(v)['streams'][0]
    assert (data['width'],data['height'])==(1080,1920) and int(data['nb_frames'])==total
    assert (job/'Voice.wav').read_bytes()==voice and load(job/'media-tracks.json')==doc
    images=[]
    for i,(kind,*_) in enumerate(cases):
        png=run('ffmpeg','-v','error','-ss',str(i*4+2),'-i',v,'-vf','scale=360:640','-frames:v',1,'-f','image2pipe','-c:v','png','-')
        import io
        im=Image.open(io.BytesIO(png)).convert('RGB')
        a=np.array(im).astype(int);assert a[5,5,2]>180 and a[5,5,0]<40
        assert a[150:220,40:280,2].mean()<180
        images.append(im)
    sheet=Image.new('RGB',(360*len(images),640))
    for i,im in enumerate(images):sheet.paste(im,(360*i,0))
    sheet.save(job/'contact.png')
    print('Validated all three originals, alpha and exact 360 frames 1080x1920; source voice/doc unchanged',flush=True)
if __name__=='__main__':
    if len(sys.argv)==2:main(Path(sys.argv[1]))
    else:
        with tempfile.TemporaryDirectory(prefix='reelcut-motion-test-') as tmp:main(Path(tmp)/'project')
