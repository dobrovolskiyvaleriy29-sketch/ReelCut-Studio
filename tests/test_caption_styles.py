"""Offline end-to-end checks, with a synthetic 9:16 source and a hand-authored transcript."""
import sys, tempfile, subprocess, os, wave, json
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from render import arrange
from audioedit import probabilities
from handoff import build

def go(job,action):
 return sp.run([sys.executable,'-B',str(ROOT/'engine/main.py'),action],cwd=job,check=True,stdout=sp.DEVNULL)
def main():
 # The exact failing 3,532-frame case was 5,651,200 audio samples. No private media is needed.
 for n in (30,31,32,3532):
  x=np.zeros((n*N,2),dtype='f');p=probabilities(x);assert p.shape==(n,) and np.isfinite(p).all(),n
 print('VAD remainder tests: 30/31/32/3532 frames passed',flush=True)
 with tempfile.TemporaryDirectory(prefix='reelcut-captions-test-') as tmp:
  job=Path(tmp);source=job/'Source.mp4';total=67
  run('ffmpeg','-y','-v','error','-f','lavfi','-i',f'color=c=0x405064:s=360x640:r=30','-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-t',sec(total),'-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac',source)
  clips,project=sources([str(source)]);assert clips[0]['n']==total
  clips[0].update(at=0,original=0,offset=0)
  rows=[dict(start=0,end=24,text='Новый ремонт',times=[0,8],accent=2,position='front',uncertain=False),dict(start=24,end=48,text='68 метров',times=[24,40],accent=1,position='front',uncertain=False),dict(start=48,end=67,text='Есть кухня',times=[48,58],accent=0,position='front',uncertain=False)]
  conf=dict(paths=[str(source)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
  plan=dict(project=project,clips=clips,groups=[],total=total,removed=0,rows=rows,config=conf)
  save(job/'config.json',conf);save(job/'plan.json',plan);save(job/'captions.json',rows)
  # Existing WAV export format with a low-amplitude non-musical signal.
  sig=np.sin(np.arange(total*N)*2*np.pi*470/R).astype('f')*.06
  wav(job/'Voice.wav',np.stack([sig,sig],axis=1)); original=(job/'Voice.wav').read_bytes()
  opt=dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False)
  # Standard preset remains unchanged.
  save(job/'options.json',opt);save(job/'sample.json',0);go(job,'sample')
  ordinary=load(job/'Sample/layers.json');assert ordinary['events'][0]['lines'][1][2] in ('gold','orange'),ordinary
  ordinary_key=(job/'Sample/visual.key').read_text()
  # A stale full-cinema setting plus missing external effect must be ignored when captions-only.
  opt.update(cinematicCaptions=True,cinematic=True,cinema=[dict(kind='ai',result='/missing-not-real-file.mp4')],sound=True,enhance=True)
  save(job/'options.json',opt);go(job,'sample')
  cinematic=load(job/'Sample/layers.json')
  assert cinematic['events'][0]['lines'][1][2]=='script',cinematic
  assert cinematic['events'][1]['lines'][0][2]=='metric',cinematic
  assert not cinematic['cinema'] and not cinematic['cinema_sound']
  assert ordinary_key != (job/'Sample/visual.key').read_text()
  # Normal UI-equivalent options, 1080p full export and editable CapCut draft build.
  opt.update(cinematic=False,dynamic=False,cinema=[],enhance=False,sound=False);save(job/'options.json',opt)
  go(job,'export');ex=job/'Export';layers=load(ex/'layers.json')
  assert layers['cinematic'] and not layers['cinema'] and not layers['sound'] and not layers['enhance']
  assert not (ex/'Cinema.mov').exists() and not (ex/'Dynamic.json').exists() and load(ex/'AI-ranges.json')==[]
  assert (job/'Voice.wav').read_bytes()==original and np.max(np.abs(readwav(ex/'Sound.wav')))==0 and len(readwav(ex/'Mix.wav'))==total*N
  assert np.max(np.abs(readwav(ex/'Mix.wav')-readwav(job/'Voice.wav'))) < 2/32768
  for n in ('Clean.mp4','Reel.mp4','Accents.mov'):
   q=probe(ex/n);assert int(q['streams'][0]['nb_frames'])==total
  assert load(ex/'saved-options.json')==opt
  p=job/'CapCut-test';p.mkdir();build(job,p,p,'test-id')
  d=load(p/'draft_info.json');tracks=[t['name'] for t in d['tracks']]
  assert tracks==['Монтаж','Акценты','Речь','Голос'],tracks
  assert d['duration']==ts(total)
  print('Both caption styles, distinct preview cache, cinematic 1080p export, exact frame count, silent accent track, unchanged source voice, CapCut draft passed',flush=True)
if __name__=='__main__':main()
