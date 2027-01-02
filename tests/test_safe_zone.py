import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
import placement
from render import cover_layer,paint,compose,label
def bounds(layer):
 a=np.asarray(layer); ys,xs=np.where(a[:,:,3]>100)
 return (xs.min(),ys.min(),xs.max()+1,ys.max()+1) if len(xs) else None
def safe(layer):
 b=bounds(layer)
 if b:
  x,y,r,d=b
  left,right=placement.horizontal_bounds((y+d)/2,d-y)
  assert left<=x<r<=right and placement.SAFE_TOP<=y<d<=placement.SAFE_BOTTOM,b
for title in ('68 М² ДЛЯ ЛЮБОВНИЦЫ','6% НА ВЕСЬ СРОК','ИСКАЛИ ДВУШКУ. КУПИЛИ ТРЁШКУ.','КАК КУПИТЬ КВАРТИРУ В КРАСНОДАРЕ БЕЗ ПЕРВОНАЧАЛЬНОГО ВЗНОСА'):
 for cinema in (True,False):
  layer=cover_layer(title,cinema);safe(layer)
  b=bounds(layer);assert b[2]-b[0]<=510 and b[1]>=220 and b[3]<=470,b
for kind in ['regular','white','script','metric','gold','orange']:
 for age in (0.017,.08,.15,2):
  layer=Image.new('RGBA',(720,1280));paint(Image.new('RGB',(720,1280),'#666666'),layer,'ПЕРВОНАЧАЛЬНЫЙ ВЗНОС',kind,660,990,age,1);safe(layer)
 assert label('ПЕРВОНАЧАЛЬНЫЙ ВЗНОС',kind).width<=placement.UPPER_RIGHT-placement.UPPER_LEFT-40
for faces in ([[]]*80,[[[60,40,180,430]]]*80):
 y=placement.regular_positions([[0,80,'слово']],faces)[0]
 assert placement.SAFE_TOP+40<=y<=placement.SAFE_BOTTOM-40
print('Safe zone: title, accents, movement, lower captions and 3:4 / 4:5 crop passed.')
