"""Final export profile. Project timing remains the portable 30-fps clock.
Output fps is selected by PTS sampling only (no optical flow or generated frames)."""
from pathlib import Path
from fractions import Fraction
import subprocess as sp,json,math
WIDTHS=(1080,2160)
RATES={'24000/1001','24','25','30000/1001','30'}
TIMELINE_RATE='30'
def width_for(options):
    w=options.get('exportWidth',1080)
    if w is None:w=1080
    if type(w) is not int or w not in WIDTHS:raise ValueError('Выберите Full HD или 4K.')
    return w
def nominal_rate(path):
    p=sp.run(['ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=r_frame_rate','-of','json',str(path)],capture_output=True,check=True,timeout=30)
    r=Fraction(json.loads(p.stdout)['streams'][0]['r_frame_rate'])
    # Nominal, not the averaged VFR rate from an iPhone.
    for rate in RATES:
        if abs(float(r-Fraction(rate)))<.002:return rate
    return None
def fps_for(options,clips):
    choice=options.get('exportFPS') or TIMELINE_RATE
    if choice=='source':
        # Multiple incompatible nominal rates or a faster-than-timeline source
        # use 30; explicitly chosen 24/25/30 remains available.
        rates={nominal_rate(p) for p in {c['path'] for c in clips}}
        return next(iter(rates)) if len(rates)==1 and None not in rates else TIMELINE_RATE
    if choice not in RATES:raise ValueError('Выберите поддерживаемую частоту кадров.')
    return choice
def display_rate(rate):
    return {'24000/1001':'23,976','30000/1001':'29,97'}.get(rate,rate)
def video_encoder(width,final=False):
    if width>=2160:
        # Apple Silicon hardware encoder. Explicit bitrate avoids going
        # through an upscaled 1080p master or a memory-heavy software encode.
        return ['-c:v','h264_videotoolbox','-allow_sw','0','-profile:v','high',
                '-b:v','36M' if final else '48M','-g','60','-pix_fmt','yuv420p']
    return ['-c:v','libx264','-threads','5','-preset','veryfast','-crf','17' if final else '16','-pix_fmt','yuv420p']
def expected_frames(total,rate):
    q=Fraction(total,30)*Fraction(rate)
    return max(1,math.floor(q+Fraction(1,2)))
def verify_format(stream,total,width,rate):
    n=int(stream.get('nb_frames',-1))
    if int(stream['width'])!=width or int(stream['height'])!=width*16//9:
        raise ValueError('Размер экспортированного видео не соответствует выбранному.')
    if abs(n-expected_frames(total,rate))>1:
        raise ValueError('Длительность экспортированного видео изменилась.')
    if Fraction(stream.get('r_frame_rate','0'))!=Fraction(rate):
        raise ValueError('Частота экспортированного видео не соответствует выбранной.')
    return dict(width=width,height=width*16//9,fps=rate,fpsLabel=display_rate(rate),frames=n)
def disk_required(total,width):
    duration=total/30
    if width>=2160:
        # Clean, optional overlay/grade/reframe temporary, final H264 and
        # alpha tracks. Streaming raw frames are never persisted to disk.
        return max(650_000_000,round(350_000_000+duration*24_000_000))
    return max(600_000_000,round(duration*(33_000_000 if width==1080 else 19_000_000)))
