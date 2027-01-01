from core import *
import placement
import fonts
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
    events.append(dict(a=times[i],b=times[k],lines=[[times[i],' '.join(tokens[i:k]),'lamp',0]],lampWords=tokens[i:k],lampHot=[j-i for j in range(i,k) if j in hot],position='front',index=len(events)+1))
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
 else:m=glyph(word,160,kind!='regular',family)
 if kind=='regular':z=min(.224,617/m.width)
 elif kind=='white':z=min(.313,535/m.width,103/m.height)
 elif kind=='script':z=min(.68,595/m.width,136/m.height)
 elif kind=='metric':z=min(.83,618/m.width,186/m.height)
 else:z=min(.73,595/m.width,156/m.height)
 z=min(z,(placement.SAFE_RIGHT-placement.SAFE_LEFT-40)/m.width)
 return m.resize((max(1,round(m.width*z)),max(1,round(m.height*z))),Image.Resampling.LANCZOS)
def paint(im,layer,word,kind,x,y,age=9,dr=0,protect=None,scale=1.,travel=184,font_pair=(None,None)):
 m=label(word,kind,*font_pair);f=max(0,1-age/.185)**3
 if scale<1:
  m=m.resize((max(1,round(m.width*scale)),max(1,round(m.height*scale))),Image.Resampling.LANCZOS)
 x+=dr*365*f;y+=(0 if dr else travel)*f
 # Clamp the entire glyph including motion into the safe rectangle; do not crop it.
 x=max(placement.SAFE_LEFT+20+m.width/2,min(x,placement.SAFE_RIGHT-20-m.width/2))
 y=max(placement.SAFE_TOP+20+m.height/2,min(y,placement.SAFE_BOTTOM-20-m.height/2))
 if f>.007:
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
  base=im.crop(box);base.paste(layer.crop(box),mask=layer.crop(box).getchannel('A'))
  g=np.asarray(base.convert('L').filter(ImageFilter.GaussianBlur(1.6)),dtype='f')/255
  tone=np.clip(1-g*1.08+.05*np.cos(np.arange(z.width)*6/z.width+age*3),0,1)
  rgb=np.zeros((*g.shape,3),np.uint8);rgb[:,:,0]=255;rgb[:,:,1]=161+92*tone if kind=='gold' else 101+122*tone;rgb[:,:,2]=2+7*tone
  ink=Image.fromarray(rgb)
 ink.putalpha(z);sh.alpha_composite(ink);layer.alpha_composite(sh,box[:2])
def segment(person,im):
 person.stdin.write(im.resize((432,768)).tobytes('raw','BGRA') if im.mode=='RGBA' else im.resize((432,768)).convert('RGBA').tobytes('raw','BGRA'))
 person.stdin.flush()
 w,h=map(int,person.stdout.readline().split())
 return Image.frombytes('L',(w,h),person.stdout.read(w*h)).point(lambda p:min(255,max(0,(p-18)*2.6))).filter(ImageFilter.MaxFilter(3)).resize((W,H))
def compose(im,ev,n,mask,font_pair=(None,None)):
 if 'lampWords' in ev:return compose_lamp(ev,n,font_pair)
 layer=Image.new('RGBA',(W,H));lines=ev['lines'];pos=ev['position']
 heights=[label(t,c,*font_pair).height for k,t,c,d in lines]
 if 'top' not in ev:placement.locate(ev,heights)
 scale=ev['scale']
 heights=[max(1,round(h*scale)) for h in heights]
 y=ev['top']
 for i,(k,t,c,dr) in enumerate(lines):
  h=heights[i]
  if n>=k:
   x=placement.TEXT_X+dr*22
   paint(im,layer,t,c,x,y+h/2,(n-k+.5)/F,dr,mask if ev['behind'] else None,scale,ev['travel'],font_pair)
  y+=h-(min(12,int(min(h,heights[i+1])*.14)) if i+1<len(lines) else 0)
 return layer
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
  enc=pipe(stack,['-f','rawvideo','-pix_fmt','yuv420p','-s',f'{width}x{h}','-r',F,'-i','-','-i','Voice.wav','-c:v','libx264','-threads','5','-preset','veryfast','-crf','16','-c:a','aac','-b:a','192k','-movflags','+faststart','Clean.mp4'])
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

def cover_layer(title,cinematic=True,font_pair=(None,None)):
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
   items.append((glyph(txt,160,True,caption_font),'white' if cinematic else 'gold',112 if len(display)<15 else 102,470))
  for txt in cover_wrap(sub,26):
   items.append((script_glyph(txt,accent_font) if cinematic else glyph(txt,160,False,accent_font or caption_font),'script' if cinematic else 'regular',91 if cinematic else 78,470))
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
 y=round(349-(sum(h for w,h in sizes)+gap*(len(items)-1))/2)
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
  ink=Image.new('RGBA',(W,H),(*color,0));ink.putalpha(z)
  layer.alpha_composite(ink);y+=h+gap
 return layer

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

def output(d,options,width,cached=None,trial=False,media_audio=None):
 font_pair=fonts.selected(options)
 full_cinema=bool(options.get('cinematic')) and not d.get('config',{}).get('captionsOnly')
 caption_only=bool(d.get('config',{}).get('captionsOnly'))
 caption_lamp=caption_only and options.get('captionStyle')=='lamp'
 caption_cinema=caption_only and not caption_lamp and (options.get('captionStyle')=='cinematic' or options.get('cinematicCaptions'))
 style='lamp' if caption_lamp else (full_cinema or caption_cinema)
 if caption_cinema or caption_lamp:options={**options,'sound':False,'enhance':False}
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
 with ExitStack() as stack:
  dec=pipe(stack,['-i','Clean.mp4','-an','-vf','scale=720:1280','-pix_fmt','rgb24','-f','rawvideo','-'],True)
  raw=['-f','rawvideo','-s','720x1280','-pix_fmt','rgba','-r',F,'-i','-']
  h=width*16//9
  enc=pipe(stack,raw+['-i','Clean.mp4','-i','Mix.wav','-filter_complex_threads','2','-filter_complex',f'[0:v]scale={width}:{h}:flags=lanczos,format=yuva420p[fg];[1:v][fg]overlay=shortest=1[out]','-map','[out]','-map','2:a','-c:v','libx264','-threads','5','-crf','17','-preset','veryfast','-c:a','aac','-b:a','192k','-movflags','+faststart','Reel.mp4'])
  mov_args=['-an','-c:v','prores_ks','-profile:v','4','-pix_fmt','yuva444p10le','-alpha_bits','16','-threads','4','-vendor','apl0']
  mov=pipe(stack,raw+mov_args+['Accents.mov']) if events and width==1080 and not trial else None
  cinema_mov=pipe(stack,raw+mov_args+['Cinema.mov']) if cinema_events and width==1080 and not trial else None
  cover_mov=pipe(stack,raw+mov_args+['Cover.mov']) if cover and width==1080 and not trial else None
  header=cover_layer(cover['title'],style,font_pair) if cover else None
  header_bytes=header.tobytes() if header is not None else None
  blank=bytes(W*H*4);last='';cache=blank;masker=None;prefetch={};mask_cache={}
  def read_frame():
   buf=dec.stdout.read(W*H*3);check(len(buf)==W*H*3,'Ошибка чтения кадра.');return buf
  def mask_frame(im):
   nonlocal masker
   if masker is None:
    masker=sp.Popen([AS/'mask'],stdin=sp.PIPE,stdout=sp.PIPE)
    stack.callback(lambda:masker.terminate() if masker.poll() is None else None)
   return segment(masker,im)
  for n in range(d['total']):
   if n%15==0:info('Рисую кинематографичные субтитры' if caption_cinema else ('Рисую cinematic-графику, титры и свожу звук' if full_cinema else 'Рисую титры и свожу звук'),start+int(n*(96-start)/d['total']))
   # Every decoded frame is consumed exactly once, including sample boundaries.
   buf=prefetch.pop(n) if n in prefetch else read_frame()
   ev=indices.get(n)
   active_cinema=[e for e in cinema_events if e['a']<=n<e['b']]
   im=Image.frombytes('RGB',(W,H),buf) if ev is not None or active_cinema else None
   if ev is not None and n==ev['a'] and options['behind'] and ev['position']!='front':
    # Match the previous caption lane calculation based on the entire event.
    samples={n:buf}
    for i in range(n+1,ev['b']):
     if i not in prefetch:prefetch[i]=read_frame()
     samples[i]=prefetch[i]
    boxes=[]
    for i,frame in samples.items():
     if i not in mask_cache:mask_cache[i]=mask_frame(Image.frombytes('RGB',(W,H),frame))
     boxes.append(mask_cache[i].getbbox())
    if all(boxes):ev['safe']=min(boxes,key=lambda box:box[1])
   mask=mask_cache.pop(n,None)
   cap=None
   if ev is not None:
    cap=placement.protect(compose(im,ev,n,mask,font_pair),faces,n)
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
    if cover_mov:cover_mov.stdin.write(header_bytes)
    merged=Image.frombytes('RGBA',(W,H),data);merged.alpha_composite(header);data=merged.tobytes()
   enc.stdin.write(data)
  if masker:masker.stdin.close();masker.wait()
  enc.stdin.close()
  if mov:mov.stdin.close();check(mov.wait()==0,'Не удалось сохранить слой акцентов.')
  if cover_mov:cover_mov.stdin.close();check(cover_mov.wait()==0,'Не удалось сохранить слой обложки.')
  if cinema_mov:cinema_mov.stdin.close();check(cinema_mov.wait()==0,'Не удалось сохранить слой cinematic-графики.')
  check(enc.wait()==0 and dec.wait()==0,'Не удалось сохранить видео.')
 if cover and width==1080 and not trial:
  v=probe('Cover.mov')['streams'][0]
  check(int(v['nb_frames'])==cover['b'] and v['pix_fmt'].startswith('yuva'),'Ошибка проверки обложки.')
  run('ffmpeg','-y','-v','error','-ss',sec(min(15,cover['b']-1)),'-i','Reel.mp4','-frames:v','1','-q:v','2','Cover.jpg')
 info('Проверяю файлы',98)
 for path in ['Reel.mp4']+(['Accents.mov'] if mov else [])+(['Cinema.mov'] if cinema_mov else []):
  s=probe(path)['streams'][0]
  check(int(s['nb_frames'])==d['total'] and (path.endswith('mp4') or s['pix_fmt'].startswith('yuva')),'Ошибка проверки длительности или прозрачности.')
 save('layers.json',dict(events=events,subs=subs,sub_y=sub_y,gain=gain,enhance=options.get('enhance',False),sound=bool(np.any(fx)) if trial else options['sound'],behind=sum(e.get('behind',False) for e in events),rows=d['rows'],cover=cover,sub_x=placement.TEXT_X,safe_area=[placement.SAFE_LEFT,placement.SAFE_TOP,placement.SAFE_RIGHT,placement.SAFE_BOTTOM],cinematic=bool(style),captionStyle='lamp' if caption_lamp else ('cinematic' if style else 'ordinary'),colorGrade=options.get('colorGrade') or 'none',captionFont=font_pair[0],accentFont=font_pair[1],cinema=cinema_info,cinema_sound=has_cinema_sound,metric_proposals=metric_proposals(d['rows']) if style else []))
