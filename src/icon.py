from PIL import Image,ImageDraw
from pathlib import Path
out=Path('build/ReelCut.iconset');out.mkdir(exist_ok=True)
im=Image.new('RGBA',(1024,1024));d=ImageDraw.Draw(im)
d.rounded_rectangle((96,96,928,928),radius=185,fill='#24221e',outline='#47443d',width=5)
d.rounded_rectangle((234,252,789,770),radius=54,fill='#ffbd21')
d.polygon([(209,468),(818,319),(818,384),(209,533)],fill='#24221e')
for x in (300,516,732):d.polygon([(x-30,225),(x+40,225),(x-42,427-(x-300)//4),(x-115,447-(x-300)//4)],fill='#24221e')
d.polygon([(445,475),(445,694),(645,583)],fill='#22211d')
for sz in (16,32,128,256,512):
 for scale in [1,2]:im.resize((sz*scale,sz*scale),Image.Resampling.LANCZOS).save(out/(f'icon_{sz}x{sz}'+('@2x' if scale==2 else '')+'.png'))
