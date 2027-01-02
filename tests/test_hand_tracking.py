"""Local fixed-crop tracking integration. Synthetic signals/geometry only."""
import sys,os,tempfile,copy
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
import media_tracks as mt
import hand_tracking as ht
from test_media_tracks import color_at,dominant,record
def main():
    cwd=Path.cwd()
    with tempfile.TemporaryDirectory(prefix='reelcut-hand-test-') as tmp:
        job=Path(tmp);os.chdir(job)
        try:
            total=210;src=job/'base.mp4'
            run('ffmpeg','-nostdin','-y','-v','error','-f','lavfi','-i','color=c=blue:s=360x640:r=30',
                '-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-frames:v',total,'-t',sec(total),'-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',src)
            img=job/'red.png';Image.new('RGBA',(120,120),(255,0,0,255)).save(img)
            clips,pr=sources([str(src)]);clips[0].update(at=0,original=0,offset=0)
            conf=dict(paths=[str(src)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
            plan=dict(project=pr,clips=clips,groups=[],total=total,removed=0,rows=[],config=conf)
            save(job/'config.json',conf);save(job/'plan.json',plan);save(job/'captions.json',[])
            wav(job/'Voice.wav',np.zeros((total*N,2),dtype='f'))
            voice=(job/'Voice.wav').read_bytes();origin=src.read_bytes()
            opt=dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,captionStyle='ordinary')
            save(job/'options.json',opt)
            timeline=dict(version=1,timescale=30,sourceCounts=[total],clips=[dict(id='source-0',source=0,start=0,count=total)],timingEdited=False)
            save(job/'timeline.json',timeline)
            key=ht.base_key(plan,timeline)
            assert key==ht.project_context(job)
            track=dict(baseKey=key,start=45,count=75,points=[dict(frame=f,x=.2+.6*f/60,y=.25+.5*f/60) for f in range(0,61,3)])
            item=record(1,'image',img,45,75,scale=.12,x=.2,y=.25,handTrack=track)
            doc=dict(version=1,timescale=30,items=[item]);save(job/'media-tracks.json',doc)
            valid=mt.validate(doc,total)
            assert valid[0]['handTrack']==track
            assert mt.windowed(valid,60,150)[0]['handOffset']==15
            assert ht.visual_duration(mt.windowed(valid,60,150)[0])==46
            # malformed and stale tracks are blocked before any render.
            for change in ('start','count','frame','point','key','audio'):
                invalid=copy.deepcopy(doc);q=invalid['items'][0]
                if change=='start':q['start']+=1
                elif change=='count':q['count']-=1
                elif change=='frame':q['handTrack']['points'][1]['frame']=0
                elif change=='point':q['handTrack']['points'][2]['x']=1.5
                elif change=='key':q['handTrack']['baseKey']='0'*64
                elif change=='audio':q['kind']='audio'
                try:mt.validate(invalid,total)
                except ValueError:pass
                else:raise AssertionError(change)
            def go(action,ok=True):
                p=sp.run([sys.executable,'-B',str(ROOT/'engine/main.py'),action],cwd=job,stdout=sp.PIPE,stderr=sp.PIPE)
                assert (p.returncode==0)==ok,(p.stdout.decode(),p.stderr.decode())
                return p
            go('export')
            ex=job/'Export/Reel.mp4'
            assert probe(ex)['streams'][0]['nb_frames']==str(total)
            for n in [45,46,60,75,90,105]:
                xy=ht.position(track,n-45,.2,.25)
                assert xy is not None
                dominant(color_at(ex,n,*xy),0)
            dominant(color_at(ex,44,.2,.25),2)
            dominant(color_at(ex,106,.8,.75),2)
            dominant(color_at(ex,75,.2,.25),2)
            save(job/'sample.json',150);go('sample')
            preview=job/'Sample/Reel.mp4'
            assert probe(preview)['streams'][0]['nb_frames']=='150'
            for n in [60,61,75,90,105]:
                xy=ht.position(track,n-45,.2,.25);dominant(color_at(preview,n-60,*xy),0)
            dominant(color_at(preview,46,.8,.75),2)
            assert (job/'Voice.wav').read_bytes()==voice and src.read_bytes()==origin and load(job/'media-tracks.json')==doc
            # The generated output has not changed despite a stale recipe.
            old=(job/'Export/Reel.mp4').stat()
            split=copy.deepcopy(timeline);split['clips']=[dict(id='a',source=0,start=0,count=100),dict(id='b',source=0,start=100,count=110)]
            save(job/'timeline.json',split);go('export',False)
            assert (job/'Export/Reel.mp4').stat().st_mtime_ns==old.st_mtime_ns
            save(job/'timeline.json',timeline)
            conf['captionsOnly']=False;plan['config']=conf;save(job/'plan.json',plan)
            opt['dynamic']=True;opt['framing']=True;save(job/'options.json',opt)
            go('export',False)
            opt['framing']=False;save(job/'options.json',opt)
            assert len(mt.validate(doc,total))==1
            os.utime(src,ns=(src.stat().st_atime_ns,src.stat().st_mtime_ns+100_000))
            go('export',False)
            print('PASS: tracking exact preview/export coordinates and time offset; hides on loss; stale cut/framing/source rejected; source speech unchanged.')
        finally:os.chdir(cwd)
if __name__=='__main__':main()
