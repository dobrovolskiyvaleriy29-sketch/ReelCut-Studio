"""End-to-end native media track timing, geometry, audio and undo checks.

All fixtures are synthetic rectangles/test-frequency tones; no private files.
"""
import os,sys,tempfile,copy
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
import media_tracks as mt

def make_video(path,c1,c2,width,height,frames):
    # Two contrasting equal-length colors in one actual source to verify trims.
    half=(frames//2)/F
    run('ffmpeg','-nostdin','-y','-v','error',
        '-f','lavfi','-i',f'color=c={c1}:s={width}x{height}:r=30:d={half}',
        '-f','lavfi','-i',f'color=c={c2}:s={width}x{height}:r=30:d={half}',
        '-filter_complex','[0:v][1:v]concat=n=2:v=1:a=0[out]',
        '-map','[out]','-frames:v',frames,'-c:v','libx264','-pix_fmt','yuv420p',path)

def color_at(path,frame,x,y):
    raw=run('ffmpeg','-nostdin','-v','error','-ss',sec(frame),'-i',path,'-frames:v','1',
            '-vf','scale=360:640','-pix_fmt','rgb24','-f','rawvideo','-')
    rgb=np.frombuffer(raw,dtype='u1').reshape(640,360,3)
    return rgb[round(y*639),round(x*359)].astype(int)

def dominant(rgb,channel):
    assert rgb[channel]>max(rgb[(channel+1)%3],rgb[(channel+2)%3])+60,rgb

def record(i,kind,path,start,count,source=0,source_count=1,**kw):
    x=dict(id=str(i),kind=kind,path=str(path),start=start,count=count,sourceStart=source,sourceCount=source_count,
           x=.5,y=.5,scale=.45,opacity=1,volume=0)
    x.update(kw);return x

def main():
    with tempfile.TemporaryDirectory(prefix='reelcut-media-test-') as tmp:
        job=Path(tmp);total=210
        source=job/'base.mp4'
        run('ffmpeg','-nostdin','-y','-v','error','-f','lavfi','-i','color=c=blue:s=360x640:r=30',
            '-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-frames:v',total,'-t',sec(total),
            '-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source)
        im=job/'alpha.png';Image.new('RGBA',(120,120),(255,0,0,255)).save(im)
        overlay=job/'overlay.mp4';make_video(overlay,'green','yellow',160,80,100)
        audio=job/'tone.wav'
        t=np.arange(120*N,dtype='f')/R
        sig=np.where(t<1,.03*np.sin(2*np.pi*400*t),.18*np.sin(2*np.pi*1200*t)).astype('f')
        wav(audio,np.stack([sig,sig],axis=1))
        clips,pr=sources([str(source)]);assert clips[0]['n']==total
        clips[0].update(at=0,original=0,offset=0)
        conf=dict(paths=[str(source)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
        save(job/'config.json',conf)
        save(job/'plan.json',dict(project=pr,clips=clips,groups=[],total=total,removed=0,rows=[],config=conf))
        save(job/'captions.json',[])
        base=np.sin(np.arange(total*N)*2*np.pi*250/R).astype('f')*.03
        wav(job/'Voice.wav',np.stack([base,base],axis=1));voice=(job/'Voice.wav').read_bytes()
        opts=dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,captionStyle='ordinary')
        save(job/'options.json',opts)
        doc=dict(version=1,timescale=30,items=[
            record(1,'image',im,20,55,scale=.7),
            record(2,'video',overlay,45,65,10,100,scale=.45,x=.5,y=.5),
            record(3,'audio',audio,65,50,30,120,volume=.5),
            # Outside the edited region; must remain in document, no stat.
            record(4,'image',job/'hidden-missing.png',250,20)
        ])
        save(job/'media-tracks.json',doc)
        v=mt.validate(doc,total);assert len(v)==3 and v[1]['count']==65
        # A shortened timeline clips rather than mutates or rejects.
        short=mt.validate(doc,70);assert short[2]['count']==5 and doc['items'][2]['count']==50
        win=mt.windowed(v,60,150);assert win[0]['start']==0 and win[0]['count']==15 and win[0]['sourceStart']==0
        assert win[1]['start']==0 and win[1]['sourceStart']==25 and win[1]['count']==50
        assert win[2]['start']==5 and win[2]['sourceStart']==30
        for key,val in [('path','https://bad.example/foo.png'),('scale',8),('count',9001),('sourceCount',2)]:
            bad=copy.deepcopy(doc);bad['items'][0][key]=val
            try:mt.validate(bad,total)
            except (ValueError,TypeError):pass
            else:raise AssertionError((key,val))
        def go(action,ok=True):
            p=sp.run([sys.executable,'-B',str(ROOT/'engine/main.py'),action],cwd=job,stdout=sp.PIPE,stderr=sp.PIPE)
            if ok:
                assert p.returncode==0,(p.stdout.decode(),p.stderr.decode())
            else:assert p.returncode!=0
            return p
        go('export');ex=job/'Export';video=ex/'Reel.mp4';assert int(probe(video)['streams'][0]['nb_frames'])==total
        assert load(ex/'revision.json')==10 and load(ex/'saved-media-tracks.json')==doc
        assert load(ex/'saved-media-tracks-signature.json')==mt.signature(v)
        assert (job/'Voice.wav').read_bytes()==voice and load(job/'media-tracks.json')==doc
        # Test half-open transition including exact first/last frames, order and ratio.
        for n in (0,19,110,180):dominant(color_at(video,n,.5,.5),2)
        for n in (20,44):dominant(color_at(video,n,.5,.5),0)
        for n in (45,60,74,84):dominant(color_at(video,n,.5,.5),1)
        # Source frame >=50 switches to yellow at output 85.
        for n in (85,109):
            r,g,b=color_at(video,n,.5,.5);assert min(r,g)>120 and b<70,(n,r,g,b)
        # Wide top overlay at y=.5; its height is derived from actual aspect.
        dominant(color_at(video,60,.5,.61),0)
        # Final PCM mix keeps speech untouched outside the clip, chosen tone inside.
        mix=readwav(ex/'Mix.wav')[:,0]
        assert len(mix)==total*N
        assert np.max(np.abs(mix[:65*N]-base[:65*N]))<3/32768
        assert np.max(np.abs(mix[115*N:]-base[115*N:]))<3/32768
        added=mix[65*N:115*N]-base[65*N:115*N]
        assert .05<np.sqrt(np.mean(added*added))<.08
        # Preview window [60,210) crosses all three items and must see correct offset.
        save(job/'sample.json',150);go('sample')
        sample=job/'Sample/Reel.mp4'
        assert int(probe(sample)['streams'][0]['nb_frames'])==150
        for n in (0,14,24):dominant(color_at(sample,n,.5,.5),1)
        r,g,b=color_at(sample,25,.5,.5);assert min(r,g)>120 and b<70
        dominant(color_at(sample,50,.5,.5),2)
        key=(job/'Sample/visual.key').read_text()
        # File change invalidates render even if layout didn't change.
        Image.new('RGBA',(120,120),(255,0,255,255)).save(im);os.utime(im,None)
        go('sample');assert (job/'Sample/visual.key').read_text()!=key
        go('trials',False);go('handoff',False);go('install',False)
        print('Image/video z order, exact frame windows and source trim, audio mix and unchanged speech outside range, metadata, missing hidden source, cache, safe gates passed',flush=True)
if __name__=='__main__':main()
