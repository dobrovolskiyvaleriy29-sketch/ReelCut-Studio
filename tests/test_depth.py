"""Three-layer alpha compositing and style invariants without private footage."""
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from render import depth_overlay,cover_layer,compose,arrange,validate_matte
import placement
# Synthetic silhouette: enough transparent space for text and a moving hand.
scene=Image.new('RGBA',(720,1280),(44,84,121,255))
matte=Image.new('L',scene.size);draw=ImageDraw.Draw(matte)
draw.ellipse((285,252,435,445),fill=255);draw.polygon([(310,401),(470,450),(503,565),(350,670),(270,618)],fill=255)
matte=matte.filter(ImageFilter.GaussianBlur(2))
person=scene.copy();person.putalpha(matte)
text=cover_layer('ЛЮБИМАЯ | ИЛИ КВАРТИРАНТКА?',False,center=300)
three=Image.alpha_composite(Image.alpha_composite(scene,text),person)
flat=Image.alpha_composite(scene,depth_overlay(text,matte))
assert np.max(np.abs(np.asarray(three).astype('int16')-np.asarray(flat).astype('int16')))<=2
orig=np.asarray(text.getchannel('A'));visible=np.asarray(depth_overlay(text,matte).getchannel('A'));m=np.asarray(matte)
assert np.count_nonzero((orig>100)&(m>250))>50
assert np.count_nonzero((orig>100)&(m<5))>300
assert np.max(visible[m==255])==0 and np.array_equal(orig[m==0],visible[m==0])
rows=[dict(start=0,end=40,text='это большое преимущество',times=[0,8,15],accent=3,position='auto')]
events,subs,_=arrange(rows,40)
ev=events[0];ev.update(depth=True,safe=matte.getbbox(),_faces=[])
layer=compose(scene,ev,35,matte)
assert ev['behind'] and ev['_overlap'] and layer.getbbox()
assert np.max(np.asarray(layer.getchannel('A'))[m==255])==0
ev2=dict(events[0]);ev2.pop('top');ev2.update(depth=False,_faces=[])
front=compose(scene,ev2,35,None)
assert not ev2['behind'] and front.getbbox()
# Person mask loss never falls back to a title on a confirmed face.
try:validate_matte(Image.new('L',(720,1280)),[[[130,125,45,55]]],0)
except ValueError:pass
else:raise AssertionError('Missing mask must be detected')
print('Depth composite matches explicit three-layer source-over; opaque foreground and soft edges, actual overlap, front override, invalid mask passed.')
