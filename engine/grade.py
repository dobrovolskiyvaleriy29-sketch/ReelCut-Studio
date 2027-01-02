"""Non-destructive color presets, applied to clean footage before typography."""
from core import *
from export_format import video_encoder
PRESETS={
 'none':'',
 'bright':'eq=contrast=1.015:brightness=0.025:gamma=1.06:saturation=1.015',
 'soft':'eq=contrast=1.055:brightness=0.005:gamma=1.01:saturation=0.98',
 "lamp":"curves=master='0/0 0.12/0.065 0.35/0.28 0.65/0.62 0.9/0.90 1/1',colorbalance=rs=.004:gs=-.006:bs=-.002:rm=.032:gm=-.018:bm=-.013:rh=.027:gh=-.014:bh=-.015:pl=1"
}
def preset(options):
 key=options.get('colorGrade') or 'none'
 check(key in PRESETS,'Неизвестный режим цветокоррекции.')
 return PRESETS[key]

def apply_grade(options,path):
 f=preset(options)
 if not f:return
 info('Цветокоррекция',23)
 dest=Path(path).with_name('Clean-grade.mp4')
 try:
  run('ffmpeg','-y','-nostdin','-v','error','-threads','3','-filter_threads','2','-i',path,'-vf',f,'-map','0:v:0','-map','0:a?',*video_encoder(int(probe(path)['streams'][0]['width'])),'-c:a','copy','-movflags','+faststart',dest)
  check(probe(path)['streams'][0]['nb_frames']==probe(dest)['streams'][0]['nb_frames'],'Цветокоррекция изменила длину видео.')
  dest.replace(path)
 finally:dest.unlink(missing_ok=True)
