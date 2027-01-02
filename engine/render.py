from core import *
import placement
import fonts
from export_format import video_encoder,verify_format
import zlib
from depth_readability import GlyphLine,title_lines,forecast_array,quality,GRID,LETTER_MIN,DIGIT_MIN
from functools import lru_cache
from contextlib import ExitStack
W,H=720,1280
def stamp(k):
 ms=round(k*1000/F);return '%02d:%02d:%02d,%03d'%(ms//3600000,ms//60000%60,ms//1000%60,ms%1000)
def metric_proposals(rows):
 # Literal, confirmed transcript only: no arithmetic, price conversion or guesses.
 out=[]
 pattern=re.compile(r"(?<![а-яa-z0-9])\d+(?:[ ,. ]\d+)*(?:\s*(?:%|₽|руб(?:лей|ля|ль|\.)?|тыс(?:яч[аи]?|\.)?|млн\.?|миллион(?:а|ов)?|м²|кв\.?\s*м\.?|квадрат(?:ов|ных метров)?|комнат(?:а|ы)?|этаж(?:а|ей)?|квартир(?:а|ы)?|метр(?:а|ов)?|лет|год(?:а|ов)?|месяц(?:а|ев)?))?",re.IGNORECASE)
 for r in rows:
  if r.get("uncertain") or r.get("end",0)<=r.get("start",0):continue
  for m in pattern.finditer(r["text"]):
   t=m.group().strip()
   if len(t)<2 and not (r.get("accent") or r.get("accents")):continue
   out.append(dict(kind="metric",start=r["start"],end=r["end"],text=t))
 return out
def arrange(rows,total,cinematic=False):
 events=[];subs=[];fx=np.zeros((total*N,2),dtype='f');rng=np.random.default_rng(84);count=0
 for row in rows:
  a,b=row['start'],row['end'];tokens=row['text'].split();selected={k-1 for k in row.get('accents',[row['accent']]) if 1<=k<=len(tokens)}
  if b<=a or not tokens:continue
  nt=len(tokens);times=row['times']
  if len(times)!=nt:times=[a+round((b-a)*i/nt) for i in range(nt)]
  times=times+[b]
  if not selected:
   i=0
   while i<nt:
    k=i+1
    while k<nt and (times[k]-times[i]<4 or lexical(tokens[k-1]) in ('с','в','у','к','о','на','по','во','из','не','за','со','от','об','под','для','без')):k+=1
    if k<nt and re.match(r'[A-Za-z]',tokens[k-1]) and re.match(r'[A-Za-z]',tokens[k]):k+=1
    if k==nt-1 and b-times[k]<4:k=nt
    if times[k]>times[i]:subs.append([times[i],times[k],' '.join(tokens[i:k])])
    i=k
   continue
  count+=1
  lines=[]
  # Adjacent highlighted words share one punch and a single animation.
  # Keep distinct phrases separated by their white connecting words.
  start=0
  while start<nt:
   hot=start in selected
   stop=start+1
   while stop<nt and (stop in selected)==hot:stop+=1
   kind=('gold' if count%3 else 'orange') if hot else 'white'
   if cinematic and hot:
    kind='metric' if not row.get('uncertain') and re.search(r'\d',' '.join(tokens[start:stop])) else 'script'
   dr=0 if hot else (-1 if start<min(selected) else 1)
   at=a if not start else min(times[start],max(a,b-(8 if hot else 7)))
   first=start
   for k in range(start+1,stop+1):
    if k==stop or len(' '.join(tokens[first:k+1]))>(15 if hot else 21):
     lines.append([at,' '.join(tokens[first:k]),kind,dr])
     first=k
   start=stop
  events.append(dict(a=a,b=b,lines=lines,position=row['position'],index=count))
  triggered=set()
  for k,txt,col,dr in lines:
   if (k,dr) in triggered:continue
   triggered.add((k,dr))
   i=max(0,k*N-2400);end=min(total*N,k*N+15600);t=(np.arange(i,end)-k*N)/R
   noise=rng.normal(size=len(t));noise=np.convolve(noise,np.ones(18)/5,'same')
   swoosh=.034*noise*np.exp(-((t-.052)/.052)**2)
   u=np.maximum(0,t-.088);body=np.sin(2*np.pi*((95+count%4*15)*u+2.4*(1-np.exp(-u*52))))*(1-np.exp(-u*450))*np.exp(-u*21)
   glint=np.sin(2*np.pi*(528+count%3*132)*u)*(1-np.exp(-u*800))*np.exp(-u*26)
   effect=(swoosh+.15*body+.045*glint) if dr==0 else (.68*swoosh+.022*glint)
   fx[i:end]+=effect[:,None]*np.array([1-dr*.16,1+dr*.16])
 return events,subs,fx
def arrange_lamp(rows,total):
 # The reference uses text in short white phrases with individual orange words.
 # Preserve original timestamps and user-selected accents, no musical/SFX track.
 events=[]
 for row in rows:
  a,b=row['start'],row['end'];tokens=row['text'].split()
  if b<=a or not tokens:continue
  nt=len(tokens);times=row['times']
  if len(times)!=nt:times=[a+round((b-a)*i/nt) for i in range(nt)]
  times=[max(a,min(b,int(t))) for t in times]+[b]
  hot={k-1 for k in row.get('accents',[row['accent']]) if 1<=k<=nt}
  i=0
  while i<nt:
   k=i+1
   while k<nt and k-i<4 and len(' '.join(tokens[i:k+1]))<=32:
    if k-i>=2 and times[k]-times[i]>=32:break
    k+=1
   if k==nt-1 and b-times[k]<5 and len(' '.join(tokens[i:]))<=35:k=nt
   if times[k]>times[i]:
    events.append(dict(a=times[i],b=times[k],lines=[[times[i],' '.join(tokens[i:k]),'lamp',0]],lampWords=tokens[i:k],lampHot=[j-i for j in range(i,k) if j in hot],position=row['position'] if any(j in hot for j in range(i,k)) else 'front',index=len(events)+1))
   i=k
 return events,[],np.zeros((total*N,2),dtype='f')

@lru_cache(maxsize=128)
def lamp_phrase(words,hot,caption_font=None,accent_font=None):
 local=[fonts.resolve(accent_font if i in hot and accent_font else caption_font,78,True,w) if ((i in hot and accent_font) or caption_font) else ImageFont.truetype(FONT,78,index=1) for i,w in enumerate(words)]
 gap=ImageFont.truetype(FONT,78,index=1).getlength(' ')
 width=round(sum(f.getlength(w) for f,w in zip(local,words))+gap*max(0,len(words)-1))+8
 canvas=Image.new('RGBA',(max(8,width),110))
 pen=ImageDraw.Draw(canvas);x=4
 for i,word in enumerate(words):
  font=local[i]
  pen.text((round(x),85),word,font=font,fill=(255,80,0,255) if i in hot else (250,250,247,255),anchor='ls')
  x+=font.getlength(word)+gap
 box=canvas.getbbox()
 if not box:return canvas
 canvas=canvas.crop(box)
 z=min(.58,468/canvas.width,36/canvas.height)
 return canvas.resize((max(1,round(canvas.width*z)),max(1,round(canvas.height*z))),Image.Resampling.LANCZOS)

def compose_lamp(ev,n,font_pair=(None,None)):
 layer=Image.new('RGBA',(W,H));caption=lamp_phrase(tuple(ev['lampWords']),tuple(ev['lampHot']),*font_pair)
 if 'top' not in ev:placement.locate(ev,[caption.height])
 z=ev['scale']
 if z<1:caption=caption.resize((max(1,round(caption.width*z)),max(1,round(caption.height*z))),Image.Resampling.LANCZOS)
 x=round(placement.TEXT_X-caption.width/2);y=ev['top']
 # Stable baseline, brief opacity entrance only. No sliding, no bounce.
 fade=min(1.,(n-ev['a']+1)/2)
 a=caption.getchannel('A').point(lambda p:p*fade)
 matte=Image.new('L',(W,H));matte.paste(a,(x,y))
 shadow=Image.new('RGBA',(W,H),(15,11,10,0))
 shadow.putalpha(ImageChops.offset(matte.filter(ImageFilter.GaussianBlur(2.5)),0,2).point(lambda p:p*.75))
 layer.alpha_composite(shadow);caption=caption.copy();caption.putalpha(a);layer.alpha_composite(caption,(x,y))
 return layer

def lamp_cover_glyph(text,family=None):
 font=fonts.resolve(family,320,True,text) if family else ImageFont.truetype('/System/Library/Fonts/Supplemental/DIN Condensed Bold.ttf',320)
 bbox=font.getbbox(text);mask=Image.new('L',(bbox[2]-bbox[0]+16,bbox[3]-bbox[1]+16))
 ImageDraw.Draw(mask).text((8-bbox[0],8-bbox[1]),text,font=font,fill=255)
 box=mask.getbbox()
 if box:mask=mask.crop(box)
 return mask.resize((max(1,round(mask.width*(1.0 if family else .91))),mask.height),Image.Resampling.LANCZOS)

def glyph(word,sz,bold,family=None):
 if family:
  # Use the face's own shaping and actual measured bounds, rather than
  # imposing Helvetica tracking on narrow / serif / italic type.
  f=fonts.resolve(family,sz*2,bold,word)
  b=f.getbbox(word);m=Image.new('L',(max(1,b[2]-b[0]+16),max(1,b[3]-b[1]+16)))
  ImageDraw.Draw(m).text((8-b[0],8-b[1]),word,font=f,fill=255)
  box=m.getbbox();return m.crop(box) if box else m
 f=ImageFont.truetype(FONT,sz*2,index=int(bold))
 spacing=(-.046 if bold else -.004)*f.size
 width=round(sum(f.getlength(c) for c in word))+100
 canvas=Image.new('L',(width,sz*4));d=ImageDraw.Draw(canvas);x=30
 for ch in word:
  d.text((round(x),sz*3),ch,font=f,anchor='ls',fill=255);x+=f.getlength(ch)+spacing
 return canvas.crop(canvas.getbbox())
def classic_glyph(word,heavy=True):
 path=Path.home()/'Library/Fonts/Inter-VariableFont_opsz,wght.ttf'
 try:
  f=ImageFont.truetype(str(path),320)
  axes=f.get_variation_axes()
  f.set_variation_by_axes([min(q['maximum'],max(q['minimum'],850 if q['name']==b'Weight' and heavy else 740 if q['name']==b'Weight' else q['default'])) for q in axes])
 except (OSError,AttributeError,ValueError):return glyph(word,160,True)
 b=f.getbbox(word);m=Image.new('L',(max(1,b[2]-b[0]+16),max(1,b[3]-b[1]+16)))
 ImageDraw.Draw(m).text((8-b[0],8-b[1]),word,font=f,fill=255)
 return m.crop(m.getbbox()) if m.getbbox() else glyph(word,160,True)

def script_glyph(word,family=None):
 # Bella Script CYR is a local user-installed font, never copied into the app.
 # Georgia covers Cyrillic and makes the fallback intentional/legible.
 if family:return glyph(word,160,True,family)
 f=None
 for path in (Path.home()/'Library/Fonts/Bella Script CYR.otf',Path('/System/Library/Fonts/Supplemental/Georgia Bold Italic.ttf')):
  try:f=ImageFont.truetype(str(path),320);break
  except OSError:continue
 if f is None:return glyph(word,160,True)
 b=f.getbbox(word,stroke_width=1)
 m=Image.new('L',(max(1,b[2]-b[0]+16),max(1,b[3]-b[1]+16)))
 ImageDraw.Draw(m).text((8-b[0],8-b[1]),word,font=f,fill=255,stroke_width=1)
 crop=m.getbbox()
 return m.crop(crop) if crop else glyph(word,160,True)
@lru_cache(maxsize=160)
def label(word,kind,caption_font=None,accent_font=None):
 family=accent_font if kind not in ('regular','white') and accent_font else caption_font
 if kind=='script':m=script_glyph(word,accent_font)
 elif kind in ('white','gold','orange') and not family:m=classic_glyph(word,kind!='white')
 else:m=glyph(word,160,kind!='regular',family)
 if kind=='regular':z=min(.224,617/m.width)
 elif kind=='white':z=min(.313,535/m.width,103/m.height)
 elif kind=='script':z=min(.68,595/m.width,136/m.height)
 elif kind=='metric':z=min(.83,618/m.width,186/m.height)
 else:z=min(.73,595/m.width,156/m.height)
 z=min(z,(2*(placement.SAFE_RIGHT-20-placement.TEXT_X) if kind=='regular' else placement.UPPER_RIGHT-placement.UPPER_LEFT-40)/m.width)
 return m.resize((max(1,round(m.width*z)),max(1,round(m.height*z))),Image.Resampling.LANCZOS)
def amber_ink(alpha,kind='gold'):
 box=alpha.getbbox()
 top,bottom=(box[1],box[3]) if box else (0,alpha.height)
 t=np.clip((np.arange(alpha.height,dtype='f')-top)/max(1,bottom-top-1),0,1)
 palette=((255,246,161),(255,209,30),(245,150,4)) if kind=='gold' else ((255,213,120),(255,150,18),(231,81,0))
 rgb=np.stack([np.interp(t,[0,.46,1],[v[c] for v in palette]) for c in range(3)],axis=1).astype('uint8')
 return Image.fromarray(np.broadcast_to(rgb[:,None,:],(alpha.height,alpha.width,3)).copy())

def paint(im,layer,word,kind,x,y,age=9,dr=0,protect=None,scale=1.,travel=184,font_pair=(None,None),anchored=False):
 m=label(word,kind,*font_pair);f=max(0,1-age/.185)**3
 if scale<1:
  m=m.resize((max(1,round(m.width*scale)),max(1,round(m.height*scale))),Image.Resampling.LANCZOS)
 if not anchored:x+=dr*365*f;y+=(0 if dr else travel)*f
 # Clamp the entire glyph including motion into the safe rectangle; do not crop it.
 left,right=placement.horizontal_bounds(y,m.height)
 if m.width>2*(right-20-placement.TEXT_X):
  zz=2*(right-20-placement.TEXT_X)/m.width;m=m.resize((max(1,round(m.width*zz)),max(1,round(m.height*zz))),Image.Resampling.LANCZOS)
 x=max(left+20+m.width/2,min(x,right-20-m.width/2))
 y=max(placement.SAFE_TOP+20+m.height/2,min(y,placement.SAFE_BOTTOM-20-m.height/2))
 if anchored:
  if age<.10:m=m.point(lambda v:round(v*min(1,.42+age*7)))
 elif f>.007:
  w,h=m.size;sm=(max(1,round(w/(1+f*47))),h) if dr else (w,max(1,round(h/(1+f*32))))
  m=m.resize(sm,Image.Resampling.BILINEAR).resize((w,h),Image.Resampling.BILINEAR).point(lambda v:v*min(1,.28+age*15))
 z=Image.new('L',(W,H));z.paste(m,(round(x-m.width/2),round(y-m.height/2)))
 if not z.getbbox():return
 l,t,r,b=z.getbbox();box=(max(0,l-36),max(0,t-36),min(W,r+36),min(H,b+36));z=z.crop(box)
 dark=ImageChops.offset(z.filter(ImageFilter.GaussianBlur(4 if kind=='regular' else 8)),0,4)
 dark=ImageChops.add(dark.point(lambda p:p*.78),z.filter(ImageFilter.GaussianBlur(2)).point(lambda p:p*.34))
 if protect is not None:
  inv=ImageOps.invert(protect.crop(box))
  z=ImageChops.multiply(z,inv);dark=ImageChops.multiply(dark,inv)
 sh=Image.new('RGBA',z.size,(18,11,8,0));sh.putalpha(dark)
 if kind in ('white','regular','metric'):ink=Image.new('RGBA',z.size,(255,254,251,0))
 elif kind=='script':
  rim=z.filter(ImageFilter.MaxFilter(3)).point(lambda p:p*.54)
  if protect is not None:rim=ImageChops.multiply(rim,inv)
  edge=Image.new('RGBA',z.size,(255,239,232,0));edge.putalpha(rim);sh.alpha_composite(edge)
  ink=Image.new('RGBA',z.size,(171,25,37,0))
 else:
  ink=amber_ink(z,kind)
 ink.putalpha(z);sh.alpha_composite(ink);layer.alpha_composite(sh,box[:2])
def segment(person,im):
 person.stdin.write(im.resize((432,768),Image.Resampling.BILINEAR).convert('RGBA').tobytes('raw','BGRA'))
 person.stdin.flush()
 line=person.stdout.readline()
 check(bool(line),'Не удалось построить маску ведущего.')
 w,h=map(int,line.split())
 check(0<w<=1024 and 0<h<=2048,'Неверный размер маски ведущего.')
 data=person.stdout.read(w*h)
 check(len(data)==w*h,'Маска ведущего получена не полностью.')
 # Keep the full 8-bit alpha, with a conservative anti-halo edge. Do
 # not replace the shape with face boxes or remove rectangular areas.
 matte=Image.frombytes('L',(w,h),data).resize((W,H),Image.Resampling.BILINEAR)
 matte=matte.point(lambda p:min(255,max(0,round((p-12)*255/191))))
 return matte.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(.7))

def depth_overlay(text,matte):
 # Three layers: clean background -> unchanged full text -> identical
 # synchronized clean frame with its person alpha on top. Because the
 # two video layers are pixel-identical, collapse the top foreground
 # into the text's alpha: A_out=A_text*(1-A_person). This is exactly
 # the same source-over composite, including fractional hair/hand edges.
 # Retains a transparent, reusable text track for CapCut handoff.
 result=text.copy()
 result.putalpha(ImageChops.multiply(text.getchannel('A'),ImageOps.invert(matte)))
 return result

def validate_matte(matte,faces,n):
 # Vision can miss a close-up; do not silently render text on a known
 # face. Refuse the unsafe frame rather than paint a rectangle or move
 # the caption and claim that it is behind the person.
 for x,y,w,h in faces[n]:
  if w<12 or h<12:continue
  xx=int((x+w*.5)*W/324);yy=int((y+h*.46)*H/576)
  if 0<=xx<W and 0<=yy<H:
   check(matte.getpixel((xx,yy))>=180,'Маска ведущего потеряла лицо. Сделайте пробу или выберите «Спереди» для этого акцента.')

def apply_depth(layer,ev,mask):
 if ev.get('depth') and mask is not None:
  ev['_overlap']=bool(ImageChops.multiply(layer.getchannel('A'),mask).getbbox())
  return depth_overlay(layer,mask)
 return layer

def depth_layout(ev,matte,font_pair):
 # The matte is the union over the entire phrase. A single stable
 # layout must preserve every individual glyph even when the head moves.
 lines=ev['lines'];glyphs=[label(t,c,*font_pair) for _,t,c,_ in lines]
 raw=sum(m.height for m in glyphs);base=min(1.,380/max(1,raw))
 box=matte.getbbox();hair=box[1] if box else 390
 small=forecast_array(matte);best=None
 target= DIGIT_MIN if any(any(c.isdigit() for c in t) for _,t,_,_ in lines) else LETTER_MIN
 for scale in ((base,base*.92,base*.82,base*.72,base*.62,base*.52,base*.44,base*.38) if ev.get("hero_only") else (base,base*.92,base*.82,base*.72,base*.62,base*.52)):
  hs=[max(1,round(m.height*scale)) for m in glyphs]
  widths=[max(1,round(m.width*scale)) for m in glyphs]
  total=sum(hs)-sum(min(12,int(min(a,b)*.14)) for a,b in zip(hs,hs[1:]))
  if total>placement.SAFE_BOTTOM-placement.SAFE_TOP-40:continue
  top_min=placement.SAFE_TOP+12;top_max=min(700,placement.SAFE_BOTTOM-total-20)
  top_pref=max(top_min,min(top_max,hair+round(total*.10)-total))
  tops=sorted({top_min,int(top_pref),*(max(top_min,min(top_max,int(y))) for y in range(int(hair-total-80),int(hair+230),12))})
  masks=[GlyphLine(m.resize((w,h),Image.Resampling.LANCZOS),t) for m,w,h,(_,t,_,_) in zip(glyphs,widths,hs,lines)]
  left=max(placement.TEXT_X-32,placement.UPPER_LEFT+20+max(widths)//2);right=min(placement.TEXT_X+32,placement.UPPER_RIGHT-20-max(widths)//2)
  if left>right:continue
  centers=sorted({int(left),int(right),int(max(left,min(right,placement.TEXT_X))),*range(int(left),int(right)+1,16)})
  for top in tops:
   for x in centers:
    y=top;vis=[];means=[]
    for i,((_,_,kind,dr),g,ww,hh) in enumerate(zip(lines,masks,widths,hs)):
     xx=max(placement.UPPER_LEFT+20+ww/2,min(x+dr*22,placement.UPPER_RIGHT-20-ww/2))
     gx=round((xx-ww/2)/GRID);gy=round(y/GRID)
     mn,avg=g.score(small,gx,gy);vis.append(mn);means.append(avg)
     y+=hh-(min(12,int(min(hh,hs[i+1])*.14)) if i+1<len(hs) else 0)
    minimum=min(vis);mean=float(np.mean(means))
    rank=quality(minimum,mean,scale/base,1-minimum,.0012*abs(top-top_pref)+.006*abs(x-placement.TEXT_X),threshold=target)
    choice=(rank,x,top,scale,minimum,mean)
    if best is None or rank>best[0]:best=choice
  if best and best[0][0] and scale<=base*.72:break
 if (best is None or not best[0][0] or best[3]<base*.75) and not ev.get('hero_only'):
  hero=[line for line in lines if line[2] not in ('white','regular')]
  if hero and len(hero)<len(lines):
   sub=dict(a=ev['a'],b=ev['b'],lines=hero,hero_only=True,depth=True,position='auto')
   depth_layout(sub,matte,font_pair)
   if not sub.get('depth_fallback') and sub.get('visibility',0)>=target-.005:
    ev.update(hero_layout=sub,behind=True,visibility=sub['visibility'],top=sub['top'],scale=sub['scale'],x=sub['x'])
    ev.pop('_faces',None);return
 if best is None or not best[0][0]:
  # In a tight shot there may be no readable background behind the host.
  # Keep spoken words as readable white foreground captions, never a
  # large accent over a face. The UI/export explicitly records fallback.
  ev.pop('_faces',None)
  ev.update(depth_fallback=True,behind=False,visibility=round(best[4],3) if best else 0)
  return
 _,x,top,scale,minimum,mean=best
 ev.pop('_faces',None)
 ev.update(x=x,top=top,scale=scale,behind=True,travel=0,visibility=round(minimum,3))

def readable_fallback(im,ev,n,font_pair):
 layer=Image.new('RGBA',(W,H))
 text=' '.join(t for k,t,c,dr in ev['lines'] if k<=n)
 if not text:return layer
 # Place complete fallback speech in lower lane, split long phrases.
 words=text.split();parts=[];line=''
 for word in words:
  if line and len(line+' '+word)>24:parts.append(line);line=word
  else:line=(line+' '+word).strip()
 if line:parts.append(line)
 if len(parts)>3:parts=parts[-3:]
 y=placement.TEXT_Y-(len(parts)-1)*29
 for part in parts:
  paint(im,layer,part,'regular',placement.TEXT_X,y,font_pair=font_pair)
  y+=58
 return layer

def compose(im,ev,n,mask,font_pair=(None,None),forecast=None):
 if 'lampWords' in ev:
  if ev.get('depth') and mask is not None and 'top' not in ev:
   # Compact style also checks its combined line, rather than cutting a word.
   cap=lamp_phrase(tuple(ev['lampWords']),tuple(ev['lampHot']),*font_pair)
   best=readable_header(cap,forecast or mask,compact=True)
   if best is None:ev.update(depth_fallback=True,behind=False)
   else:ev.update(lamp_layer=best,behind=True,top=0,scale=1.)
  if ev.get('depth_fallback'):return readable_fallback(im,ev,n,font_pair)
  layer=ev.get('lamp_layer') if ev.get('depth') and ev.get('lamp_layer') is not None else compose_lamp(ev,n,font_pair)
  return apply_depth(layer,ev,mask)
 layer=Image.new('RGBA',(W,H));lines=ev['lines'];pos=ev['position']
 heights=[label(t,c,*font_pair).height for k,t,c,d in lines]
 if 'top' not in ev and not ev.get('depth_fallback'):
  if ev.get('depth') and mask is not None:depth_layout(ev,forecast or mask,font_pair)
  else:placement.locate(ev,heights)
 if ev.get('depth_fallback'):
  # Retain the original accent typography even where a full-depth
  # composition is physically impossible. Position it at chest level.
  if 'front_layout' not in ev:
   ev['front_layout']=dict(a=ev['a'],b=ev['b'],lines=ev['lines'],position='front',depth=False,_faces=[])
  return compose(im,ev['front_layout'],n,None,font_pair)
 if ev.get('hero_layout'):
  hero=compose(im,ev['hero_layout'],n,mask,font_pair)
  ev['_overlap']=ev['hero_layout'].pop('_overlap',False)
  active_context=[t for k,t,c,dr in ev['lines'] if k<=n and c in ('white','regular')]
  context=active_context[-1] if active_context else ''
  if context:paint(im,hero,context,'regular',placement.TEXT_X,placement.TEXT_Y,font_pair=font_pair)
  return hero
 scale=ev['scale']
 heights=[max(1,round(h*scale)) for h in heights]
 y=ev['top']
 for i,(k,t,c,dr) in enumerate(lines):
  h=heights[i]
  if n>=k:
   x=ev.get('x',placement.TEXT_X)+dr*22
   paint(im,layer,t,c,x,y+h/2,(n-k+.5)/F,dr,None,scale,ev['travel'],font_pair,anchored=ev.get('depth',False))
  y+=h-(min(12,int(min(h,heights[i+1])*.14)) if i+1<len(lines) else 0)
 return apply_depth(layer,ev,mask)
def pipe(stack,args,reading=False):
 p=sp.Popen(['ffmpeg','-v','error','-y','-threads','3','-filter_threads','2',*map(str,args)],stdout=sp.PIPE if reading else None,stdin=None if reading else sp.PIPE)
 stack.callback(lambda: p.terminate() if p.poll() is None else None)
 return p
def clean(d,width):
 if 'motion' in d:
  from dynamic import render_clean
  return render_clean(d,width)
 h=width*16//9
 with ExitStack() as stack:
  enc=pipe(stack,['-f','rawvideo','-pix_fmt','yuv420p','-s',f'{width}x{h}','-r',F,'-i','-','-i','Voice.wav',*video_encoder(width),'-c:a','aac','-b:a','192k','-movflags','+faststart','Clean.mp4'])
  for c in d['clips']:
   info('Собираю монтаж',2+int(21*c['at']/d['total']))
   path=Path(c['path'])
   check([path.stat().st_size,path.stat().st_mtime_ns]==c['stamp'],'Исходник изменён, повторите анализ.')
   w=math.ceil(width*c['z']/2)*2;hh=math.ceil(h*c['z']/2)*2
   vf=f'fps=30,scale={w}:{hh}:force_original_aspect_ratio=increase:force_divisible_by=2,crop={width}:{h},setsar=1,tpad=stop_mode=clone:stop_duration=0.30'
   dec=pipe(stack,['-ss',c['start'],'-i',path,'-an','-vf',vf,'-frames:v',c['n'],'-pix_fmt','yuv420p','-f','rawvideo','-'],True)
   shutil.copyfileobj(dec.stdout,enc.stdin,1024*512);check(dec.wait()==0,'Не удалось прочитать '+str(path))
  enc.stdin.close();check(enc.wait()==0,'Ошибка сборки исходников.')
 check(int(probe('Clean.mp4')['streams'][0]['nb_frames'])==d['total'],'Проверьте исходные интервалы видео.')
def cinema_sounds(events,options,fx,window):
 # Procedural, low-level transient only. No music and no audio from result clips.
 enabled={'phone','cards','facade','map','measurement','metric','flash','whip','wall'}
 applied=False
 for e in events:
  kind=e.get('kind')
  if kind not in enabled:continue
  try:at=int(e.get('origin',e['a']))
  except (TypeError,ValueError,KeyError):continue
  start=at*N;length=int(.32*R);end=start+length
  l=max(0,start);r=min(len(fx),end)
  if r<=l:continue
  rng=np.random.default_rng(int(digest((str(e.get('id',''))+kind+str(at+window)).encode())[:8],16))
  t=np.arange(length)/R
  noise=np.convolve(rng.normal(size=length),np.ones(11)/7,'same')
  whoosh=(.039 if kind in {'whip','wall'} else .025)*noise*np.exp(-((t-.065)/.062)**2)
  thump=.047*np.sin(2*np.pi*(92*t+3*(1-np.exp(-t*25))))*(1-np.exp(-t*240))*np.exp(-t*29)
  if kind=='flash':thump*=.60
  signal=whoosh+thump
  fx[l:r]+=signal[l-start:r-start,None]
  applied=True
 return applied

def cinema_metadata(events):
 # Preserve only public schema. Composer may keep transient PIL/video handles.
 keys=('id','kind','text','images','behind','result')
 return [{**{k:e[k] for k in keys if k in e},'start':e['a'],'end':e['b']} for e in events]

def cinema_layout_faces(faces,events):
 # Reserve the animated lower panels when placing captions. Synthetic boxes
 # influence lane placement only, never the final alpha face guard.
 guards={'phone':600,'cards':600,'map':580,'facade':450,'measurement':780,'metric':725}
 if not any(e['kind'] in guards for e in events):return faces
 tops=[1280]*len(faces)
 for e in events:
  if e['kind'] not in guards:continue
  for n in range(e['a'],e['b']):tops[n]=min(tops[n],guards[e['kind']])
 out=[]
 for n,frame in enumerate(faces):
  if tops[n]>=1280:out.append(frame);continue
  # Invert placement.rects' vertical expansion for a conservative full-width
  # guard through the bottom of the usable subtitle area.
  h=math.ceil((1150-tops[n]-28)*576/1280/1.63)
  y=math.floor((tops[n]+14)*576/1280+.38*h)
  out.append([*frame,[0,y,324,h]])
 return out

def cover_spec(options,total,window=0):
 # Intro is anchored to the final timeline, not the preview window.
 title=' '.join(str(options.get('coverTitle') or '').split())[:80]
 if not title.replace('|','').strip():return None
 duration=options.get('coverSeconds') or 4
 duration=3 if duration==3 else 4
 end=min(total,max(0,duration*F-window))
 return dict(title=title,a=0,b=end) if end else None

def cover_parts(title):
 # Optional | chooses the accent explicitly. Otherwise prefer a number + unit,
 # then a natural sentence split, then a balanced phrase break.
 if '|' in title:
  left,right=title.split('|',1)
  if left.strip() and right.strip(' |'):return left.strip(),right.replace('|',' ').strip()
 title=title.replace('|',' ').strip()
 if not title:return '', ''
 number=re.match(r'^\d+(?:[ ,.\u00a0]\d+)*\s*(?:м[²2]|кв\.?\s*м\.?|%|₽|руб(?:лей|ля|ль|\.)?|тыс\.?|млн\.?|миллион(?:а|ов)?)(?=\s|$)',title,re.IGNORECASE)
 if number and title[number.end():].strip():return number.group().strip(),title[number.end():].strip()
 sentence=re.search(r'[.!?;:]\s+',title)
 if sentence and 0<sentence.end()<len(title):return title[:sentence.end()].strip(),title[sentence.end():].strip()
 words=title.split()
 if len(words)<2:return title,''
 mid=min(range(1,len(words)),key=lambda i:abs(len(' '.join(words[:i]))-len(' '.join(words[i:]))))
 if mid>1 and words[mid-1].lower() in ('в','на','для','с','к','по','не','из','без','и','за','от','у','о','до','со','под'):mid-=1
 return ' '.join(words[:mid]),' '.join(words[mid:])

def cover_wrap(text,limit):
 lines=[];line=''
 for w in text.split():
  if line and len(line+' '+w)>limit:
   lines.append(line);line=w
  else:line=(line+' '+w).strip()
 if line:lines.append(line)
 return lines

def cover_layer(title,cinematic=True,font_pair=(None,None),center=349):
 # The same fonts and colours as the chosen caption preset; a composed headline,
 # not a strip of subtitle-sized lettering. Keep it in the central profile crop.
 caption_font,accent_font=font_pair
 primary,accent=cover_parts(title)
 if not primary:return Image.new('RGBA',(W,H))
 # Uppercase display is intentional; script uses natural case when supplied
 # in uppercase so joined letterforms remain legible.
 display=primary.upper()
 sub=accent.lower() if accent.isupper() else accent
 items=[]
 if cinematic=='lamp':
  for txt in cover_wrap(display,22):items.append((lamp_cover_glyph(txt,caption_font),'white',66 if accent else 105,470))
  for txt in cover_wrap(accent.upper(),22):items.append((lamp_cover_glyph(txt,accent_font or caption_font),'lampAccent',103,470))
 else:
  for txt in cover_wrap(display,22):
   items.append(((classic_glyph(txt,False) if not cinematic and not caption_font else glyph(txt,160,True,caption_font)),'white',112 if len(display)<15 else 102,470))
  for txt in cover_wrap(sub,26):
   items.append((script_glyph(txt,accent_font) if cinematic else (classic_glyph(txt.upper()) if not (accent_font or caption_font) else glyph(txt.upper(),160,True,accent_font or caption_font)),'script' if cinematic else 'gold',91 if cinematic else 106,470))
 # Independently size each line so a short metric can fill the width. Then
 # shrink the block only when a long headline needs extra rows.
 sizes=[]
 for mask,kind,max_h,max_w in items:
  z=min(max_w/mask.width,max_h/mask.height)
  sizes.append((max(1,round(mask.width*z)),max(1,round(mask.height*z))))
 gap=8;available=198
 total=sum(h for w,h in sizes)+gap*(len(items)-1)
 if total>available:
  z=(available-gap*(len(items)-1))/max(1,sum(h for w,h in sizes))
  sizes=[(max(1,round(w*z)),max(1,round(h*z))) for w,h in sizes]
 y=round(max(285,min(380,int(center)))-(sum(h for w,h in sizes)+gap*(len(items)-1))/2)
 layer=Image.new('RGBA',(W,H))
 for (mask,kind,_,_),(w,h) in zip(items,sizes):
  mask=mask.resize((w,h),Image.Resampling.LANCZOS)
  z=Image.new('L',(W,H));z.paste(mask,(round(placement.TEXT_X-w/2),y))
  dark=ImageChops.offset(z.filter(ImageFilter.GaussianBlur(7)),0,4)
  dark=ImageChops.add(dark.point(lambda p:min(255,p*1.10)),z.filter(ImageFilter.GaussianBlur(2)).point(lambda p:p*.42))
  shadow=Image.new('RGBA',(W,H),(12,10,10,0));shadow.putalpha(dark)
  layer.alpha_composite(shadow)
  if kind=='script':
   rim=z.filter(ImageFilter.MaxFilter(5)).point(lambda p:p*.85)
   edge=Image.new('RGBA',(W,H),(255,239,232,0));edge.putalpha(rim);layer.alpha_composite(edge)
  color={'script':(171,25,37),'gold':(255,208,22),'white':(255,254,251),'regular':(255,254,251),'lampAccent':(255,80,0)}[kind]
  ink=amber_ink(z,kind) if kind=='gold' else Image.new('RGBA',(W,H),(*color,0));ink.putalpha(z)
  layer.alpha_composite(ink);y+=h+gap
 return layer

def readable_header(header,matte,compact=False,return_meta=False):
 bb=header.getbbox()
 if not bb:return (header,1.,False,1.) if return_meta else header
 crop=header.crop(bb);cx=(bb[0]+bb[2])/2;cy=(bb[1]+bb[3])/2
 ms=forecast_array(matte);best=None
 # Keep the title in the profile crop and in the upper half. If close-up
 # leaves no space above, a small side shift is preferable to hidden glyphs.
 for z in ((1,.94,.86,.78,.70,.62,.54,.46) if compact else (1,.95,.90,.84,.78,.72)):
  w,h=max(1,round(crop.width*z)),max(1,round(crop.height*z))
  if w>placement.UPPER_RIGHT-placement.UPPER_LEFT-6:continue
  img=crop.resize((w,h),Image.Resampling.LANCZOS);glyphs=title_lines(img)
  if not glyphs:continue
  left=max(placement.UPPER_LEFT+4,round(placement.TEXT_X-w/2-18));right=min(placement.UPPER_RIGHT-w-4,round(placement.TEXT_X-w/2+18))
  if left>right:continue
  xs=sorted({left,right,int(max(left,min(right,placement.TEXT_X-w/2))),*range(left,right+1,9)})
  top=(placement.SAFE_TOP if compact else placement.COVER_TOP)+3
  # Compact caption can use all safe canvas; opening title stays in upper area.
  bottom=(placement.SAFE_BOTTOM if compact else 445)-h-4
  if bottom<top:continue
  ys=sorted({top,bottom,round(max(top,min(bottom,cy-h/2))),*range(top,bottom+1,9)})
  for x in xs:
   for y in ys:
    vis=[];means=[]
    for dy,line in glyphs:
     a,b=line.score(ms,round(x/GRID),round((y+dy)/GRID));vis.append(a);means.append(b)
    mn=min(vis);avg=float(np.mean(means))
    rank=quality(mn,avg,z,1-mn,.0012*abs(y+h/2-cy)+.0055*abs(x+w/2-placement.TEXT_X))
    if best is None or rank>best[0]:best=(rank,x,y,img,mn,z)
  if best and best[0][0] and z<=.70:break
 if best is None or not best[0][0]:
  return (None,best[4] if best else 0.,True,0.) if return_meta else None
 _,x,y,img,mn,z=best;out=Image.new('RGBA',(W,H));out.alpha_composite(img,(x,y))
 return (out,mn,False,z) if return_meta else out

def depth_header_layout(header,matte):
 return readable_header(header,matte)

def shifted_matte(matte,dy):
 if not dy:return matte
 out=Image.new('L',(W,H));out.paste(matte.crop((0,0,W,H-dy)),(0,dy));return out

def cover_choice(header,union,can_reframe=True):
 placed,mn,fallback,z=readable_header(header,union,return_meta=True)
 if placed is not None and z>=.88:return placed,mn,False,0,z
 if can_reframe and union.crop((0,0,W,155)).getextrema()[1]<24:
  for shift in (48,72,96,120,144):
   alt,mn2,bad,z2=readable_header(header,shifted_matte(union,shift),return_meta=True)
   if alt is not None and z2>=.88 and mn2>=LETTER_MIN:return alt,mn2,False,shift,z2
 if placed is not None:return placed,mn,False,0,z
 return None,mn,True,0,0.

def reframing_allowed(d,cover,cinema_events):
 if d.get('config',{}).get('captionsOnly'):return False
 if any(e['a']<cover['b'] for e in cinema_events):return False
 # Explicit other visual layers must not be shifted from their authored positions.
 file=Path.cwd().parent/'media-tracks.json'
 if file.is_file():
  for item in load(file).get('items',[]):
   if item.get('kind') in ('video','image') and item.get('start',0)<d.get('window',0)+cover['b'] and item.get('start',0)+item.get('count',0)>d.get('window',0):return False
 return True

def reframe_cover(width,dy,end):
 # Only the intro is translated, with a mirrored strip of its existing top
 # background. The original frames and other intervals are kept as-is in
 # Clean.mp4. Export and CapCut handoff use the reframed base on this range.
 height=width*16//9;s=round(dy*width/720/2)*2
 filt=f"[0:v]split=2[a][b];[b]pad={width}:{height+s}:0:{s},fillborders=top={s}:mode=mirror,crop={width}:{height}:0:0[c];[a][c]overlay=enable='lt(t,{end/30:.9f})':shortest=1[v]"
 run('ffmpeg','-nostdin','-v','error','-y','-threads','3','-i','Clean.mp4','-filter_complex_threads','2','-filter_complex',filt,'-map','[v]','-map','0:a',*video_encoder(width),'-c:a','copy','DepthClean.mp4')
 check(int(probe('DepthClean.mp4')['streams'][0]['nb_frames'])==int(probe('Clean.mp4')['streams'][0]['nb_frames']),'Ошибка длины кадрирования обложки.')

def depth_forecasts(d,indices,cover,options,faces):
 # Decode once in a prepass. Lossless compressed mattes keep RAM bounded;
 # the maximum union over each event guarantees visibility on all frames.
 if not options.get('behind') or not (cover or any(e['position']!='front' for e in indices.values())):return {},{},None
 masks={};unions={};title_union=None
 with ExitStack() as stack:
  dec=pipe(stack,['-i','Clean.mp4','-an','-vf','scale=720:1280','-pix_fmt','rgb24','-f','rawvideo','-'],True)
  person=sp.Popen([AS/'mask'],stdin=sp.PIPE,stdout=sp.PIPE)
  stack.callback(lambda:person.terminate() if person.poll() is None else None)
  for n in range(d['total']):
   buf=dec.stdout.read(W*H*3);check(len(buf)==W*H*3,'Ошибка чтения кадра для маски.')
   ev=indices.get(n);is_cover=cover is not None and n<cover['b']
   if not is_cover and not (ev is not None and ev['position']!='front'):continue
   im=Image.frombytes('RGB',(W,H),buf);matte=segment(person,im);validate_matte(matte,faces,n)
   masks[n]=zlib.compress(matte.tobytes(),1)
   if is_cover:title_union=matte if title_union is None else ImageChops.lighter(title_union,matte)
   elif ev is not None:
    k=ev['a'];unions[k]=matte if k not in unions else ImageChops.lighter(unions[k],matte)
   if n%15==0:info('Проверяю видимость букв по всей фразе',66+int(9*n/max(1,d['total'])))
  person.stdin.close();check(person.wait()==0 and dec.wait()==0,'Ошибка прохода по маскам.')
 return masks,unions,title_union

def opening_captions(rows,events,subs,full,window,length,cover):
 # Selected words remain styled after the intro. Inside it, use compact,
 # timed bottom speech captions, not large animated accents.
 if not cover:return events,subs
 end=cover['b']
 plain_rows=[dict(r,accent=0,accents=[]) for r in rows if r['end']>window and r['start']<window+end]
 _,plain,_=arrange(plain_rows,min(full,window+end))
 lower=[[max(0,a-window),min(end,b-window),t] for a,b,t in plain if b>window and a<window+end]
 later=[[max(a,end),b,t] for a,b,t in subs if b>end]
 return [{**e,'a':max(e['a'],end)} for e in events if e['b']>end],lower+later

def output(d,options,width,cached=None,trial=False,media_audio=None,final_fps='30'):
 font_pair=fonts.selected(options)
 full_cinema=bool(options.get('cinematic')) and not d.get('config',{}).get('captionsOnly')
 caption_only=bool(d.get('config',{}).get('captionsOnly'))
 caption_lamp=options.get('captionStyle')=='lamp'
 caption_cinema=not caption_lamp and (options.get('captionStyle')=='cinematic' or (caption_only and options.get('cinematicCaptions')) or (full_cinema and options.get('captionStyle') in (None,'ordinary')))
 style='lamp' if caption_lamp else caption_cinema
 if caption_only and (caption_cinema or caption_lamp):options={**options,'sound':False,'enhance':False}
 window=d.get('window',0)
 cinema_events=[];cinema_module=None
 if full_cinema:
  import cinematic as cinema_module
  cinema_events=cinema_module.prepare(options,d['total'],window=window)
  cached=None # Cinematic media has external inputs; never reuse stale visual samples.
 Path('Cinema.mov').unlink(missing_ok=True)
 Path('Cover.mov').unlink(missing_ok=True);Path('Cover.jpg').unlink(missing_ok=True)
 cover=cover_spec(options,d['total'],window)
 if cover:cover['style']='lamp' if caption_lamp else ('cinematic' if style else 'ordinary')
 events,subs,fx=(arrange_lamp(d['rows'],d.get('full',d['total'])) if caption_lamp else arrange(d['rows'],d.get('full',d['total']),style))
 if 'window' in d:
  a=window;b=a+d['total']
  fx=fx[a*N:b*N]
  events=[{**e,'a':max(0,e['a']-a),'b':min(b,e['b'])-a,'lines':[[k-a,t,c,dr]for k,t,c,dr in e['lines']]} for e in events if e['b']>a and e['a']<b]
  subs=[[max(0,l-a),min(r,b)-a,t]for l,r,t in subs if r>a and l<b]
 events,subs=opening_captions(d['rows'],events,subs,d.get('full',d['total']),window,d['total'],cover)
 if cover:fx[:cover['b']*N]=0
 has_cinema_sound=cinema_sounds(cinema_events,options,fx,window) if full_cinema and options['sound'] else False
 if not options['sound']:fx*=0
 fx*=options['strength']
 has_cinema_sound=has_cinema_sound and bool(options['strength'])
 voice=readwav('Voice.wav')
 if trial:
  from trial_sound import track
  fx=track(d['rows'],voice,d['total'],options.get('captionStyle','ordinary'),options.get('strength',.85))
 mix=voice+fx
 keep_level=trial or (d.get('config',{}).get('captionsOnly') and not np.any(fx))
 gain=1. if keep_level else 1/max(1,float(abs(mix).max())/.95)
 if media_audio is None:
  final_mix=mix*gain
 else:
  from media_tracks import add_without_clipping
  final_mix=add_without_clipping(mix,media_audio,gain)
 wav('Sound.wav',fx);wav('Mix.wav',final_mix)
 del final_mix
 cinema_info=cinema_metadata(cinema_events)
 if cached is not None and not cover:
  run('ffmpeg','-y','-v','error','-i',cached,'-i','Mix.wav','-map','0:v','-map','1:a','-c:v','copy','-c:a','aac','-b:a','192k','-movflags','+faststart','Reel.mp4')
  save('layers.json',dict(events=events,subs=subs,cinema=cinema_info,cinematic=style,captionFont=font_pair[0],accentFont=font_pair[1],cinema_sound=has_cinema_sound))
  return
 Path('Speech.srt').write_text(''.join(f'{i+1}\n{stamp(a)} --> {stamp(b)}\n{t}\n\n' for i,(a,b,t) in enumerate(subs)),encoding='utf-8-sig')
 first=54 if 'motion' in d else 24
 start=first+12
 faces=placement.detect(d['total'],first,start) if events or subs or cinema_events else [[]]*d['total']
 layout_faces=cinema_layout_faces(faces,cinema_events)
 for ev in events:ev['_faces']=placement.rects(layout_faces,ev['a'],ev['b'])
 sub_y=placement.regular_positions(subs,layout_faces)
 if cover:sub_y=[placement.TEXT_Y if a<cover['b'] else y for (a,b,t),y in zip(subs,sub_y)]
 indices={i:x for x in events for i in range(x['a'],x['b'])}
 plain={i:(t,y) for (a,b,t),y in zip(subs,sub_y) for i in range(a,b)}
 cached_masks,depth_unions,title_union=depth_forecasts(d,indices,cover,options,faces)
 header=cover_layer(cover['title'],style,font_pair,options.get('coverCenter') or 349) if cover else None
 title_visibility=1.;header_fallback=False;cover_shift=0;title_scale=1.;base_video='Clean.mp4'
 Path('DepthClean.mp4').unlink(missing_ok=True)
 if header is not None and title_union is not None:
  placed,title_visibility,header_fallback,cover_shift,title_scale=cover_choice(header,title_union,reframing_allowed(d,cover,cinema_events))
  if placed is not None:header=placed
  else:
   # No space for a fully readable masked cover: keep full title below
   # the face, and put the speech lower. Report fallback explicitly.
   box=header.getbbox()
   if box:
    crop=header.crop(box);gap=Image.new('RGBA',(W,H))
    gap.alpha_composite(crop,(round(placement.TEXT_X-crop.width/2),max(placement.COVER_TOP,placement.TEXT_Y-crop.height-100)))
    header=gap
  if cover_shift:
   info('Оставляю место над головой для читаемой обложки',75)
   reframe_cover(width,cover_shift,cover['b']);base_video='DepthClean.mp4'
   for n in range(cover['b']):
    if n in cached_masks:
     m=Image.frombytes('L',(W,H),zlib.decompress(cached_masks[n]));cached_masks[n]=zlib.compress(shifted_matte(m,cover_shift).tobytes(),1)
   # Validation after translation sees the same translated face coordinates.
   for n in range(cover['b']):
    faces[n]=[[x,y+cover_shift*576/H,w,h] for x,y,w,h in faces[n]]
 with ExitStack() as stack:
  dec=pipe(stack,['-i',base_video,'-an','-vf','scale=720:1280','-pix_fmt','rgb24','-f','rawvideo','-'],True)
  raw=['-f','rawvideo','-s','720x1280','-pix_fmt','rgba','-r',F,'-i','-']
  h=width*16//9
  fps_tail='' if final_fps=='30' else f',fps=fps={final_fps}:round=near:eof_action=round'
  graph=f'[0:v]scale={width}:{h}:flags=lanczos,format=yuva420p[fg];[1:v][fg]overlay=shortest=1{fps_tail}[out]'
  enc=pipe(stack,raw+['-i',base_video,'-i','Mix.wav','-filter_complex_threads','2','-filter_complex',graph,'-map','[out]','-map','2:a',*video_encoder(width,final=True),'-c:a','aac','-b:a','192k','-movflags','+faststart','Reel.mp4'])
  mov_args=['-an','-c:v','prores_ks','-profile:v','4','-pix_fmt','yuva444p10le','-alpha_bits','16','-threads','4','-vendor','apl0']
  mov=pipe(stack,raw+mov_args+['Accents.mov']) if events and width>=1080 and not trial else None
  cinema_mov=pipe(stack,raw+mov_args+['Cinema.mov']) if cinema_events and width>=1080 and not trial else None
  cover_mov=pipe(stack,raw+mov_args+['Cover.mov']) if cover and width>=1080 and not trial else None
  blank=bytes(W*H*4);last='';cache=blank;masker=None
  depth_frames=0;depth_overlap=0;accent_overlap=0
  def read_frame():
   buf=dec.stdout.read(W*H*3);check(len(buf)==W*H*3,'Ошибка чтения кадра.');return buf
  def mask_frame(im):
   nonlocal masker
   if masker is None:
    masker=sp.Popen([AS/'mask'],stdin=sp.PIPE,stdout=sp.PIPE)
    stack.callback(lambda:masker.terminate() if masker.poll() is None else None)
   return segment(masker,im)
  render_start=max(start,76) if options.get('behind') and (cover or any(e.get('position')!='front' for e in events)) else start
  for n in range(d['total']):
   if n%15==0:info('Рисую кинематографичные субтитры' if caption_cinema else ('Рисую cinematic-графику, титры и свожу звук' if full_cinema else 'Рисую титры и свожу звук'),render_start+int(n*(96-render_start)/d['total']))
   buf=read_frame()
   ev=indices.get(n)
   active_cinema=[e for e in cinema_events if e['a']<=n<e['b']]
   behind_event=bool(ev is not None and options['behind'] and ev['position']!='front')
   behind_header=bool(cover and n<cover['b'] and options['behind'])
   needs_mask=behind_event or behind_header or bool(active_cinema and cinema_module.active_behind(n,active_cinema))
   im=Image.frombytes('RGB',(W,H),buf) if ev is not None or active_cinema or needs_mask else None
   mask=Image.frombytes('L',(W,H),zlib.decompress(cached_masks.pop(n))) if n in cached_masks else (mask_frame(im) if needs_mask else None)
   if behind_event or behind_header:
    validate_matte(mask,faces,n)
    depth_frames+=1
   cap=None
   if ev is not None:
    ev['depth']=behind_event
    if behind_event and 'top' not in ev:
     ev['safe']=mask.getbbox()
    cap=compose(im,ev,n,mask,font_pair,forecast=depth_unions.get(ev['a']))
    if not behind_event or ev.get('depth_fallback'):cap=placement.protect(cap,faces,n)
    else:
     # Compare to original unoccluded text on each frame. A true
     # overlapping silhouette reduces the text alpha; no rectangular crop.
     if ev.pop('_overlap',False):accent_overlap+=1
    data=cap.tobytes()
    if mov:mov.stdin.write(data)
   else:
    if mov:mov.stdin.write(blank)
    cue=plain.get(n)
    if cue!=last:
     layer=Image.new('RGBA',(W,H))
     if cue:paint(None,layer,cue[0],'regular',placement.TEXT_X,cue[1],font_pair=font_pair)
     cache=layer.tobytes();last=cue
    cap=placement.protect(layer.copy(),faces,n) if cue and faces[n] and not (cover and n<cover['b']) else None
    data=cap.tobytes() if cap is not None else cache
   if active_cinema:
    if cinema_module.active_behind(n,active_cinema) and mask is None:mask=mask_frame(im)
    # Keep full-frame AI/transition pixels intact; only graphic overlays get the
    # hard face guard. Each behind event already receives a person silhouette.
    full=[e for e in active_cinema if e['kind'] in {'ai','flash','whip','wall'}]
    graphics=[e for e in active_cinema if e['kind'] not in {'ai','flash','whip','wall'}]
    cine=cinema_module.compose(im,n,full,mask=mask) if full else Image.new('RGBA',(W,H))
    if graphics:cine.alpha_composite(placement.protect(cinema_module.compose(im,n,graphics,mask=mask),faces,n))
    if cinema_mov:cinema_mov.stdin.write(cine.tobytes())
    cine.alpha_composite(cap if cap is not None else Image.frombytes('RGBA',(W,H),data))
    data=cine.tobytes()
   elif cinema_mov:cinema_mov.stdin.write(blank)
   if cover and n<cover['b']:
    visible_header=depth_overlay(header,mask) if behind_header and not header_fallback else header
    if behind_header and not header_fallback and ImageChops.multiply(header.getchannel('A'),mask).getbbox():depth_overlap+=1
    if cover_mov:cover_mov.stdin.write(visible_header.tobytes())
    merged=Image.frombytes('RGBA',(W,H),data);merged.alpha_composite(visible_header);data=merged.tobytes()
   enc.stdin.write(data)
  if masker:
   masker.stdin.close();check(masker.wait()==0,'Не удалось завершить маскирование ведущего.')
  enc.stdin.close()
  if mov:mov.stdin.close();check(mov.wait()==0,'Не удалось сохранить слой акцентов.')
  if cover_mov:cover_mov.stdin.close();check(cover_mov.wait()==0,'Не удалось сохранить слой обложки.')
  if cinema_mov:cinema_mov.stdin.close();check(cinema_mov.wait()==0,'Не удалось сохранить слой cinematic-графики.')
  check(enc.wait()==0 and dec.wait()==0,'Не удалось сохранить видео.')
 if cover and width>=1080 and not trial:
  v=probe('Cover.mov')['streams'][0]
  check(int(v['nb_frames'])==cover['b'] and v['pix_fmt'].startswith('yuva'),'Ошибка проверки обложки.')
  run('ffmpeg','-y','-v','error','-ss',sec(min(15,cover['b']-1)),'-i','Reel.mp4','-frames:v','1','-q:v','2','Cover.jpg')
 info('Проверяю файлы',98)
 for path in ['Reel.mp4']+(['Accents.mov'] if mov else [])+(['Cinema.mov'] if cinema_mov else []):
  s=probe(path)['streams'][0]
  if path=='Reel.mp4':verify_format(s,d['total'],width,final_fps)
  else:check(int(s['nb_frames'])==d['total'] and s['pix_fmt'].startswith('yuva'),'Ошибка проверки длительности или прозрачности.')
 for e in events:
  e.pop('lamp_layer',None);e.pop('front_layout',None);e.pop('hero_layout',None)
 save('layers.json',dict(events=events,subs=subs,sub_y=sub_y,gain=gain,enhance=options.get('enhance',False),sound=bool(np.any(fx)) if trial else options['sound'],behind=sum(e.get('behind',False) for e in events),finalFPS=final_fps,exportWidth=width,depth_frames=depth_frames,depth_cover_overlap_frames=depth_overlap,depth_accent_overlap_frames=accent_overlap,depth_cover_visibility=round(title_visibility,3),depth_cover_scale=round(title_scale,3),depth_cover_shift=cover_shift,depth_cover_fallback=header_fallback,depth_fallbacks=sum(bool(e.get('depth_fallback')) for e in events),rows=d['rows'],cover=cover,sub_x=placement.TEXT_X,safe_area=[placement.SAFE_LEFT,placement.SAFE_TOP,placement.SAFE_RIGHT,placement.SAFE_BOTTOM],cinematic=bool(style),captionStyle='lamp' if caption_lamp else ('cinematic' if style else 'ordinary'),colorGrade=options.get('colorGrade') or 'none',captionFont=font_pair[0],accentFont=font_pair[1],cinema=cinema_info,cinema_sound=has_cinema_sound,metric_proposals=metric_proposals(d['rows']) if style else []))
