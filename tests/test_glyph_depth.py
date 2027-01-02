import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from depth_readability import GlyphLine,forecast_array,LETTER_MIN,DIGIT_MIN
from render import label,depth_layout,depth_overlay,cover_layer,readable_header,arrange
# One covered character must fail even when most of a long line remains.
m=label('КВАРТИРАНТКА','gold')
g=GlyphLine(m,'КВАРТИРАНТКА')
assert len(g.spans)>=8,g.spans
shape=g.g.shape
a=np.zeros(shape,dtype='f')
l,r=g.spans[len(g.spans)//2];a[:,l:r]=1
mn,mean=g.score(a,0,0)
assert mn<.01 and mean>.8,(mn,mean)
a[:]=0;a[-1:,:]=1
mn,mean=g.score(a,0,0)
assert mn>.8
# A moving synthetic silhouette: union of two positions covers the central
# word. The layout must either retain the threshold or explicitly fallback.
union=Image.new('L',(720,1280));pen=ImageDraw.Draw(union)
pen.ellipse((270,240,480,500),fill=255);pen.ellipse((295,230,515,500),fill=255)
pen.rectangle((200,510,620,1100),fill=255)
rows=[dict(start=0,end=40,text='за 35 тысяч',times=[0,8,15],accent=2,position='auto')]
ev=arrange(rows,40)[0][0];ev['depth']=True;depth_layout(ev,union,(None,None))
assert ev.get('depth_fallback') or ev.get('visibility',0)>=DIGIT_MIN-.001,ev
top=cover_layer('ЛЮБИМАЯ | ИЛИ КВАРТИРАНТКА?',False,center=285)
placed,mn,fb,z=readable_header(top,union,return_meta=True)
assert fb or (placed is not None and mn>=LETTER_MIN)
if placed:
  cut=depth_overlay(placed,union)
  assert np.max(np.asarray(cut.getchannel('A'))[np.asarray(union)==255])==0
print('Glyph visibility: hidden middle character detected even when 80%+ of line survives; digit, title and moving union validated.')
