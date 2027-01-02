#!/usr/bin/env python3
"""Render a synthetic, edited timeline through the actual desktop command."""
import sys, os, subprocess as sp, json, tempfile, hashlib, wave
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'engine'))
from core import F,N,R,probe,readwav,wav,np,load,save
from timeline import validate,apply,modified
ENGINE=ROOT/'engine/main.py'

def ff(*args):
    return sp.check_output(['ffmpeg','-v','error','-y',*map(str,args)],stderr=sp.PIPE)

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def clip(path,color,hz):
    ff('-f','lavfi','-i',f'color={color}:s=360x640:r=30:d=1.5',
       '-f','lavfi','-i',f'sine=frequency={hz}:sample_rate=48000:duration=1.5',
       '-shortest','-c:v','libx264','-threads',2,'-pix_fmt','yuv420p',
       '-c:a','aac','-b:a','128k',path)

def frequency(a):
    return float(np.argmax(abs(np.fft.rfft(a[:,0]*np.hanning(len(a))))) * R / len(a))

def pixel(video,t):
    return list(ff('-ss',t,'-i',video,'-an','-vf','crop=10:10:0:0,scale=1:1','-frames:v',1,'-f','rawvideo','-pix_fmt','rgb24','-'))

def main():
    with tempfile.TemporaryDirectory(dir=ROOT/'build',prefix='timeline-test-') as temp:
        j=Path(temp)
        paths=[j/'red.mp4',j/'blue.mp4']
        clip(paths[0],'red',421);clip(paths[1],'blue',773)
        counts=[45,45]
        baseclips=[]
        voices=[]
        for i,path in enumerate(paths):
            n=counts[i];st=path.stat()
            baseclips.append(dict(path=str(path),start=0,n=n,at=i*45,z=1.,gain=1.,index=i,original=i*45,offset=0,stamp=[st.st_size,st.st_mtime_ns]))
            sound=np.frombuffer(ff('-i',path,'-vn','-ar',R,'-ac',2,'-f','f32le','-'),'<f4').reshape(-1,2)[:n*N]
            voices.append(np.pad(sound,((0,n*N-len(sound)),(0,0))))
        wav(j/'Voice.wav',np.concatenate(voices))
        config=dict(paths=list(map(str,paths)),pause=0,level=False,captionsOnly=True)
        rows=[dict(text='текст первый',start=3,end=20,times=[3,11],accent=0,position='front',uncertain=False),
              dict(text='текст второй',start=49,end=75,times=[49,62],accent=0,position='front',uncertain=False)]
        base=dict(total=90,removed=0,rows=rows,clips=baseclips,groups=[],config=config)
        for name,data in [('plan.json',base),('config.json',config)]:save(j/name,data)
        opt=dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,captionStyle='ordinary')
        save(j/'options.json',opt)
        docs=[dict(version=1,timescale=30,sourceCounts=counts,timingEdited=False,clips=[
            dict(id='source-1-trim',source=1,start=10,count=20),dict(id='source-0-trim',source=0,start=0,count=10)]),
            dict(version=1,timescale=30,sourceCounts=counts,timingEdited=True,clips=[
                dict(id='source-0',source=0,start=0,count=45),dict(id='source-1',source=1,start=0,count=45)])]
        edited_rows=[dict(text='второй',start=3,end=13,times=[3],accent=0,position='front',uncertain=False)]
        assert modified(docs[0],base)
        test=apply(base,docs[0],edited_rows,j,j/'derived.wav')
        assert test['total']==30 and test['clips'][0]['path']==str(paths[1])
        assert test['clips'][0]['start']==10/30 and test['clips'][1]['at']==20
        voice=readwav(j/'derived.wav')
        assert len(voice)==30*N and abs(frequency(voice[2*N:15*N])-773)<8 and abs(frequency(voice[21*N:29*N])-421)<8
        invalid={**docs[0],'clips':[{'id':'x','source':0,'start':-1,'count':10}]}
        try:validate(invalid,base)
        except ValueError:pass
        else:raise AssertionError('negative source offsets accepted')
        bad={**docs[0],'clips':[{'id':'x','source':0,'start':0,'count':10},{'id':'y','source':0,'start':5,'count':10}]}
        try:validate(bad,base)
        except ValueError:pass
        else:raise AssertionError('overlap accepted')
        hashes={str(p):sha(p) for p in paths+[j/'Voice.wav',j/'plan.json']}
        save(j/'timeline.json',docs[0]);save(j/'captions.json',edited_rows)
        # Actual full MP4 export, not just a map or model test.
        sp.run([sys.executable,'-B',str(ENGINE),'export'],cwd=j,check=True,env={**os.environ,'PATH':'/opt/homebrew/bin:/usr/bin:/bin'})
        reel=j/'Export/Reel.mp4'
        assert int(probe(reel)['streams'][0]['nb_frames'])==30
        first=pixel(reel,.05);last=pixel(reel,.80)
        assert first[2]>first[0]+90 and last[0]>last[2]+90,(first,last)
        a=np.frombuffer(ff('-i',reel,'-vn','-ar',R,'-ac',2,'-f','f32le','-'),'<f4').reshape(-1,2)
        assert abs(frequency(a[2*N:15*N])-773)<8
        assert abs(frequency(a[21*N:29*N])-421)<8
        assert load(j/'Export/saved-timeline.json')==docs[0]
        assert load(j/'Export/revision.json')==13
        layers=load(j/'Export/layers.json')
        assert layers['rows']==edited_rows
        assert layers['subs'][0][:2]==[3,13]
        # Reject old-handoff/trial actions if a modified timeline exists.
        for task in ['trials','handoff']:
            r=sp.run([sys.executable,'-B',str(ENGINE),task],cwd=j,stdout=sp.PIPE,stderr=sp.PIPE,env={**os.environ,'PATH':'/opt/homebrew/bin:/usr/bin:/bin'})
            assert r.returncode!=0 and b'ERROR|' in r.stdout
        # Caption timing-only edits use unchanged video and sound, even
        # though an arbitrary additional/deleted cue count is permitted.
        save(j/'timeline.json',docs[1]);save(j/'captions.json',[{**rows[0],'start':5,'end':22,'times':[5,12]}])
        sp.run([sys.executable,'-B',str(ENGINE),'preview'],cwd=j,check=True,env={**os.environ,'PATH':'/opt/homebrew/bin:/usr/bin:/bin'})
        assert int(probe(j/'Preview/Reel.mp4')['streams'][0]['nb_frames'])==90
        assert load(j/'Preview/layers.json')['rows'][0]['start']==5
        assert all(sha(Path(p))==v for p,v in hashes.items())
        assert not (j/'.timeline-voice.wav').exists()
    print('Timeline engine tests passed: actual reorder/trim export, audio and caption timing, source integrity, guarded trials.')

if __name__=='__main__': main()
