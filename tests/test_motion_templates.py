"""ReelCut split, benefit and isometric bar templates: real local render + export."""
import io,sys,tempfile,subprocess as sp
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'engine'))
from core import *
from motion_graphics import composition,render,DURATIONS,prism

def verify_inputs():
    assert set(DURATIONS)=={'payment','compare','location','headline','price','infographic','split','advantage','perspective'}
    for args in [('payment','25000',''),('compare','45','68'),('location','Краснодар',''),('headline','Главное','факт'),('price','1000000','0'),('infographic','10','20','Первое','Второе')]:
        assert 'data-composition-id="root"' in composition(*args)
    for args in [('split','<a>','&','Свет',''),('advantage','<a>','&','Детали',''),('perspective','10','20','<a>','&')]:
        text=composition(*args)
        assert '&lt;a&gt;' in text and '&amp;' in text and '<a>' not in text
    for args in [('split','x'*29,'a','b',''),('split','a','b','',''),('split','a','b','c','x'*27),('advantage','a','b','x'*61),('advantage','a','b\nc'),('perspective','0','0','А','Б'),('perspective','-1','2','А','Б'),('perspective','1','2','a','x'*21)]:
        try:composition(*args)
        except ValueError:pass
        else:raise AssertionError(args)
    assert '<g class="tower">' in prism(10,10,20,'a','b','c')
    assert 'v120.0000' in prism(10,10,20,'a','b','c') and prism(10,0,20,'a','b','c')==''
    assert composition('split','Список','Пункт 1','Пункт 2','').count('class="splitrow"')==2
    assert 'class="advtext"' not in composition('advantage','Категория','Преимущество')

def main(job):
    verify_inputs()
    job.mkdir(parents=True,exist_ok=False)
    cases=[('split','Три детали','Большая кухня','Отдельная спальня','Место для хранения'),
           ('advantage','Инфраструктура','Школа рядом','Расстояние уточняйте по фактическому маршруту',''),
           ('perspective','68','45','Площадь A, м²','Площадь Б, м²')]
    items=[]
    for i,(kind,a,b,c,d) in enumerate(cases):
        dest=job/(kind+'.mov')
        render(kind,a,b,dest,c,d)
        v=probe(dest)['streams'][0]
        assert int(v['nb_frames'])==120 and v['pix_fmt'].startswith('yuva')
        data=run('ffmpeg','-v','error','-ss','2','-i',dest,'-vf','alphaextract,scale=360:640,format=gray','-frames:v',1,'-f','rawvideo','-')
        alpha=np.frombuffer(data,'u1').reshape(640,360)
        ys,xs=np.where(alpha>70)
        assert alpha[10,10]==0 and alpha.max()>200 and ys.max()<475,(kind,ys.max())
        if kind=='split':
            assert xs.min()==0 and 170<=xs.max()<=181 and alpha[:,182:].max()==0
        elif kind=='advantage':
            assert 250<=ys.min()<=252 and xs.max()<320
        else:
            assert 115<=ys.min()<=118 and 30<=xs.min()<=40 and xs.max()<320
        print(kind,'alpha bounds',xs.min(),ys.min(),xs.max(),ys.max(),flush=True)
        # The sampled first frame should be wholly transparent so fade-in has no flash.
        z=np.frombuffer(run('ffmpeg','-v','error','-i',dest,'-vf','alphaextract,scale=36:64,format=gray','-frames:v',1,'-f','rawvideo','-'),'u1')
        assert z.max()<20,(kind,z.max())
        items.append(dict(id=kind,kind='video',path=str(dest),start=i*120,count=120,sourceStart=0,sourceCount=120,x=.5,y=.5,scale=1,opacity=1,volume=0))
    total=360
    source=job/'synthetic.mp4'
    run('ffmpeg','-nostdin','-y','-v','error','-f','lavfi','-i','color=c=blue:s=360x640:r=30','-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-frames:v',total,'-t',sec(total),'-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source)
    clips,pr=sources([str(source)]);assert clips[0]['n']==total
    clips[0].update(at=0,original=0,offset=0)
    conf=dict(paths=[str(source)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
    save(job/'config.json',conf);save(job/'plan.json',dict(project=pr,clips=clips,groups=[],total=total,removed=0,rows=[],config=conf))
    save(job/'captions.json',[])
    wav(job/'Voice.wav',np.zeros((total*N,2),'f'));voice=(job/'Voice.wav').read_bytes()
    save(job/'options.json',dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,captionStyle='ordinary'))
    doc=dict(version=1,timescale=30,items=items);save(job/'media-tracks.json',doc)
    p=sp.run([sys.executable,'-B',str(ROOT/'engine/main.py'),'export'],cwd=job,capture_output=True)
    assert p.returncode==0,(p.stdout.decode(),p.stderr.decode())
    v=job/'Export/Reel.mp4';data=probe(v)['streams'][0]
    assert (data['width'],data['height'])==(1080,1920) and int(data['nb_frames'])==total
    assert (job/'Voice.wav').read_bytes()==voice and load(job/'media-tracks.json')==doc
    sheet=Image.new('RGB',(360*len(cases),640))
    for i,(kind,*_) in enumerate(cases):
        im=Image.open(io.BytesIO(run('ffmpeg','-v','error','-ss',str(i*4+2),'-i',v,'-vf','scale=360:640','-frames:v',1,'-f','image2pipe','-c:v','png','-'))).convert('RGB')
        rgb=np.array(im)
        assert rgb[5,5,2]>180 and rgb[5,5,0]<40
        if kind=='split':
            assert rgb[220,240,2]>180 and rgb[220,240,0]<40
            assert rgb[220,75,2]<100
        sheet.paste(im,(360*i,0))
    sheet.save(job/'contact.png')
    print('Three new templates: input validation, fade-in and alpha, real 1080x1920 export 360 frames, unchanged original audio/project',flush=True)
if __name__=='__main__':
    if len(sys.argv)==2:main(Path(sys.argv[1]))
    else:
        with tempfile.TemporaryDirectory(prefix='reelcut-motion3-test-') as tmp:main(Path(tmp)/'project')
