import sys,tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from export_format import *
assert width_for({})==1080 and width_for({'exportWidth':2160})==2160
assert expected_frames(300,'24000/1001')==240
assert expected_frames(300,'24')==240 and expected_frames(300,'30')==300
for wrong in (720,2160.0,'2160'):
 try:width_for({'exportWidth':wrong})
 except ValueError:pass
 else:raise AssertionError(wrong)
with tempfile.TemporaryDirectory() as tmp:
 q=Path(tmp);source=q/'source.mp4'
 run('ffmpeg','-y','-v','error','-f','lavfi','-i','testsrc2=s=120x216:r=24000/1001','-frames:v','48','-c:v','libx264','-preset','ultrafast',source)
 assert fps_for({'exportFPS':'source'},[{'path':source}])=='24000/1001'
 assert fps_for({'exportFPS':'24'},[{'path':source}])=='24'
 assert fps_for({},[{'path':source}])=='30'
 # No optical flow, native-time roundtrip selects source pictures.
 def hashes(vf=None):
  args=['ffmpeg','-v','error','-i',source,'-an']
  if vf:args+=['-vf',vf]
  return [l.split(',')[-1].strip() for l in run(*args,'-f','framemd5','-').decode().splitlines() if l and not l.startswith('#')]
 original=hashes();restored=hashes('fps=30,fps=24000/1001:round=near:eof_action=round')
 assert len(original)==len(restored)
 assert set(restored)<=set(original)
 print('Nominal source fps, validated format settings and non-interpolated frame selection passed;',sum(a==b for a,b in zip(original,restored)),'/',len(original),'matching synthetic source pictures.')
