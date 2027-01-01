"""Deterministic cinematic overlays for the 9:16 timeline (30 fps).

No generated property facts: the editor must supply text and still images.
All event ranges in input are half-open absolute timeline frame numbers.
"""
from functools import lru_cache
from pathlib import Path
import math
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont, ImageOps

W, H, F = 720, 1280, 30
SIZE=(W,H)
KINDS={'phone','cards','facade','map','measurement','metric','flash','whip','wall','ai'}
REQUIRE_IMAGE={'phone','cards','facade','map','wall'}
REQUIRE_TEXT={'measurement','metric'}
BEHIND_KINDS={'phone','cards','facade','map','measurement','metric','wall'}
COL=(248,248,246)
ACCENT=(213,47,63)
PANEL=(20,28,35)
FONT_DIR=Path('/System/Library/Fonts/Supplemental')

def clamp(x): return max(0.,min(1.,x))
def smooth(x):
    x=clamp(x)
    return x*x*(3-2*x)
def ease(x): return 1-(1-clamp(x))**3
def blank(): return Image.new('RGBA',SIZE)
def _integer(value): return isinstance(value,int) and not isinstance(value,bool)
def _check(test,msg):
    if not test: raise ValueError(msg)

@lru_cache(maxsize=24)
def _source(path,size,mtime):
    """Decode once, bounded dimensions; never change the user's image."""
    with Image.open(path) as src:
        if src.width*src.height>45_000_000:
            raise ValueError('Слишком большое изображение (до 45 Мп).')
        im=ImageOps.exif_transpose(src).convert('RGBA')
        im.thumbnail((1440,2560),Image.Resampling.LANCZOS)
        return im

def _get_asset(path,validate=False,stamp=None):
    f=Path(path)
    _check(f.is_absolute() and f.is_file(),'Изображение не найдено: '+str(path))
    try:
        stat=f.stat()
        _check(stat.st_size<=50*1024**2,'Изображение слишком большое (до 50 МБ): '+f.name)
        if stamp is not None:
            _check(tuple(stamp)==(stat.st_size,stat.st_mtime_ns),'Изображение изменено; повторите просмотр: '+f.name)
        asset=_source(str(f),stat.st_size,stat.st_mtime_ns)
        return ((stat.st_size,stat.st_mtime_ns) if validate else asset)
    except (OSError,Image.DecompressionBombError,ValueError) as err:
        raise ValueError('Не удалось загрузить изображение '+f.name+': '+str(err)) from err

def prepare(options,total,window=0):
    """Validate options and return only visible events, with their true age preserved.
    Results are JSON-safe; `a,b` are clipped local offsets, `origin,stop` uncut.
    """
    if not options.get('cinematic',False): return []
    _check(_integer(total) and total>=0 and _integer(window) and window>=0,'Некорректный диапазон предпросмотра.')
    rows=options.get('cinema',[])
    _check(isinstance(rows,list) and len(rows)<=200,'До 200 киноэпизодов на ролик.')
    out=[]; seen=set()
    for i,row in enumerate(rows):
        hint=f'Киноэпизод {i+1}: '
        _check(isinstance(row,dict),hint+'неверные настройки.')
        kind=row.get('kind'); start=row.get('start'); end=row.get('end')
        _check(isinstance(kind,str) and kind in KINDS,hint+'неизвестный эффект.')
        _check(_integer(start) and _integer(end) and 0<=start<end and end<=30*60*60,hint+'проверьте начало и конец.')
        uid=row.get('id',str(i))
        _check(isinstance(uid,str) and uid and uid not in seen,hint+'неуникальный идентификатор.')
        seen.add(uid)
        if kind=='ai':
            # AI uses its own validated packet (larger prompt/reference limits).
            # A draft need not have a generated result and never paints graphics.
            continue
        txt=row.get('text','')
        _check(isinstance(txt,str) and len(txt)<=220,hint+'текст не длиннее 220 символов.')
        txt=' '.join(txt.split())
        images=row.get('images',[])
        _check(isinstance(images,list) and len(images)<=8 and all(isinstance(p,str) for p in images),hint+'до восьми изображений.')
        behind=row.get('behind',False)
        _check(isinstance(behind,bool),hint+'неверная настройка глубины.')
        _check(kind not in REQUIRE_IMAGE or images,hint+'выберите реальное изображение.')
        _check(kind not in REQUIRE_TEXT or txt,hint+'введите текст.')
        if end<=window or start>=window+total: continue
        stamps=[list(_get_asset(p,validate=True)) for p in images]
        out.append(dict(id=uid,kind=kind,a=max(0,start-window),b=min(total,end-window),
                        origin=start-window,stop=end-window,text=txt,behind=behind,
                        images=list(images),stamps=stamps))
    return out

def active_behind(n,events):
    return any(e['a']<=n<e['b'] and e['behind'] and e['kind'] in BEHIND_KINDS for e in events)
def _asset(e,k=0):
    return _get_asset(e['images'][k],stamp=e['stamps'][k])

@lru_cache(maxsize=96)
def font(size,style='bold'):
    size=max(11,round(size))
    # Helvetica Neue ships on supported macOS and covers Cyrillic and ₽;
    # several legacy Arial/Georgia fonts on macOS lack the ruble sign.
    if style=='italic':
        try: return ImageFont.truetype(str(FONT_DIR/'Georgia Bold Italic.ttf'),size)
        except OSError: pass
    try: return ImageFont.truetype('/System/Library/Fonts/HelveticaNeue.ttc',size,
                                   index={'regular':0,'bold':1,'italic':3,'italic-safe':3}[style])
    except OSError:
        filename='Arial.ttf' if style=='regular' else 'Arial Bold.ttf'
        try: return ImageFont.truetype(str(FONT_DIR/filename),size)
        except OSError: return ImageFont.load_default(size=size)

def _fit_font(text,width,size,style='bold',minsize=14):
    size=round(size)
    while size>minsize:
        f=font(size,style)
        if f.getlength(text)<=width: return f
        size=max(minsize,size-3)
    return font(minsize,style)

def _text_block(draw,text,box,size=25,style='bold',fill=COL,lines=2,align='center'):
    """Wrap labels, reduce type size to fit bounded box; ellipsis if needed."""
    if not text: return
    if style=='italic' and '₽' in text: style='italic-safe'
    x,y,r,b=map(int,box); width=max(1,r-x); height=max(1,b-y)
    for z in range(round(size),13,-2):
        f=font(z,style); wrapped=[]; current=''
        for word in text.split():
            w=word if not current else current+' '+word
            if current and f.getlength(w)>width:
                wrapped.append(current); current=word
            else: current=w
        if current: wrapped.append(current)
        if len(wrapped)<=lines and all(f.getlength(t)<=width for t in wrapped) and len(wrapped)*(z+5)<=height:
            break
    else:
        f=font(13,style); wrapped=[]; current=''
        for word in text.split():
            w=word if not current else current+' '+word
            if current and f.getlength(w)>width:
                wrapped.append(current); current=word
            else: current=w
        if current: wrapped.append(current)
        if len(wrapped)>lines: wrapped=wrapped[:lines]; wrapped[-1]+='…'
        for i,t in enumerate(wrapped):
            while len(t)>1 and f.getlength(t)>width:t=t[:-2]+'…'
            wrapped[i]=t
    step=f.size+5
    yy=y+(height-step*len(wrapped))/2+step/2
    for t in wrapped:
        draw.text((x+width/2 if align=='center' else x,yy),t,font=f,fill=fill,anchor='mm' if align=='center' else 'lm')
        yy+=step

def _round_mask(size,r):
    m=Image.new('L',size);ImageDraw.Draw(m).rounded_rectangle((0,0,size[0]-1,size[1]-1),radius=max(1,r),fill=255);return m

def _still(source,size,cover=True):
    """Letterbox when exact visual dimensions matter (e.g. map, façade)."""
    if cover: return ImageOps.fit(source,size,method=Image.Resampling.LANCZOS)
    inner=ImageOps.contain(source,size,method=Image.Resampling.LANCZOS)
    im=Image.new('RGBA',size,(26,34,42,255));im.alpha_composite(inner,((size[0]-inner.width)//2,(size[1]-inner.height)//2));return im

def _card(src,w,h,label='',cover=True):
    w=max(30,int(w));h=max(30,int(h));r=max(12,round(min(w,h)*.065))
    card=Image.new('RGBA',(w,h),(22,31,38,235));d=ImageDraw.Draw(card)
    pad=max(5,round(w*.021)); label_h=min(68,max(42,round(h*.24))) if label else 0
    iw=max(2,w-pad*2);ih=max(2,h-pad*2-label_h)
    pic=_still(src,(iw,ih),cover)
    pic.putalpha(ImageChops.multiply(pic.getchannel('A'),_round_mask(pic.size,max(6,r-pad))))
    card.alpha_composite(pic,(pad,pad))
    if label:
        _text_block(d,label,(pad+7,h-pad-label_h,w-pad-7,h-pad),size=min(27,max(16,w//19)),lines=2)
    d.rounded_rectangle((1,1,w-2,h-2),radius=r,outline=(255,255,255,205),width=2)
    card.putalpha(ImageChops.multiply(card.getchannel('A'),_round_mask(card.size,r)))
    return card

def _fade(im,opacity):
    if opacity>=.999:return im
    im=im.copy();im.putalpha(im.getchannel('A').point(lambda a:round(a*clamp(opacity))));return im

def _place(layer,im,x,y,scale=1.,angle=0.,opacity=1.,glow=False):
    """Centre position, optional shadow/glow. Clip every composite to canvas safely."""
    if opacity<=0 or scale<=0:return
    if abs(scale-1)>.001:
        im=im.resize((max(1,round(im.width*scale)),max(1,round(im.height*scale))),Image.Resampling.LANCZOS)
    if angle:im=im.rotate(angle,resample=Image.Resampling.BICUBIC,expand=True)
    im=_fade(im,opacity)
    l=round(x-im.width/2);t=round(y-im.height/2)
    # Shadow in a small local padded region, no full-frame blur per card.
    p=32; shadow=Image.new('L',(im.width+p*2,im.height+p*2))
    shadow.paste(im.getchannel('A'),(p,p))
    sh=Image.new('RGBA',shadow.size,(0,0,0,0));sh.putalpha(shadow.filter(ImageFilter.GaussianBlur(10)).point(lambda a:round(a*.52)))
    layer.alpha_composite(sh,(l-p,t-p+8))
    if glow:
        gl=Image.new('RGBA',shadow.size,(190,229,255,0));gl.putalpha(shadow.filter(ImageFilter.GaussianBlur(13)).point(lambda a:round(a*.32)))
        layer.alpha_composite(gl,(l-p,t-p))
    layer.alpha_composite(im,(l,t))

def _timing(e,n):
    length=max(1,e['stop']-e['origin']); age=n-e['origin']+.5
    # Fade-in/out are shorter for brief effects; clip preview never restarts animation.
    edge=min(12,max(1,length*.22)); enter=ease(age/edge); leave=smooth((length-age)/edge)
    return clamp(age/length),enter,leave,age,length

def _phone(layer,e,t,enter,leave):
    src=_asset(e)
    c=_card(src,338,455,e['text'],cover=False) if src.width/src.height<.86 else _card(src,448,316,e['text'],cover=False)
    # Tiny source object becomes a readable glass image with a light bloom.
    x=360; y=827+144*(1-enter)
    _place(layer,c,x,y,scale=.18+.82*enter,opacity=leave*min(1,enter*1.7),glow=True)
    peak=max(0.,1-abs(enter-.65)*3.0)*leave
    if peak>.025:
        gl=Image.new('RGBA',(144,44),(0,0,0,0)); d=ImageDraw.Draw(gl)
        d.ellipse((8,10,136,34),fill=(255,255,255,int(peak*130)))
        layer.alpha_composite(gl.filter(ImageFilter.GaussianBlur(8)),(288,round(y-22)))

def _cards(layer,e,t,enter,leave,age,length):
    imgs=e['images']; count=len(imgs)
    if count==1:
        return _phone(layer,e,t,enter,leave)
    # Each real photo gets a turn as the centre card; two sides travel in/out.
    progress=clamp((age-min(10,length*.15))/max(1,length-min(20,length*.3)))*(count-1)
    center=int(math.floor(progress)); frac=progress-center
    # Smooth each change; hold middle panel briefly while reading it.
    progress=center+smooth(clamp((frac-.12)/.76))
    candidates=[]
    for i in range(count):
        delta=i-progress
        if abs(delta)<1.45:
            candidates.append((abs(delta),i,delta))
    for _,i,delta in sorted(candidates,reverse=True):
        weight=min(1,abs(delta));x=360+delta*420
        src=_asset(e,i)
        w,h=(326,407) if src.width/src.height<.86 else (424,286)
        im=_card(src,w,h,e['text'] if weight<.24 else '',cover=False)
        _place(layer,im,x,825+52*weight+90*(1-enter),
               scale=(1-.23*weight)*(.78+.22*enter),angle=-11*delta,
               opacity=leave*enter*(1-.45*weight),glow=weight<.24)

def _facade(layer,e,t,enter,leave):
    src=_asset(e)
    w,h=(385,550) if src.width/src.height<.86 else (544,410)
    pic=_card(src,w,h,e['text'],cover=False)
    # Keep façade geometry exact: 3×4 reveal of supplied still, no fake windows.
    panel=Image.new('RGBA',pic.size);cols,rows=3,4
    for iy in range(rows):
        for ix in range(cols):
            j=iy*cols+ix; x0=round(ix*pic.width/cols);x1=round((ix+1)*pic.width/cols)
            y0=round(iy*pic.height/rows);y1=round((iy+1)*pic.height/rows)
            # Slight vertical entrance per tile, continuous panel once settled.
            local=ease((enter-j*.027)/.56)
            if local<=0:continue
            tile=_fade(pic.crop((x0,y0,x1,y1)),local)
            panel.alpha_composite(tile,(x0,y0-round(65*(1-local))))
    _place(layer,panel,360,752,opacity=leave,glow=True)

def _map(layer,e,t,enter,leave):
    im=_card(_asset(e),576,395,e['text'],cover=False)
    # Use supplied map only; no inferred pins, routes or distances.
    _place(layer,im,360,817+90*(1-enter),scale=.83+.17*enter,opacity=enter*leave)

def _measurement(layer,e,t,enter,leave):
    # Neutral graphic ruler; exact measured values only from editor text.
    panel=Image.new('RGBA',(580,205));d=ImageDraw.Draw(panel)
    d.rounded_rectangle((45,8,535,91),radius=20,fill=(16,25,32,220),outline=(255,255,255,100),width=2)
    _text_block(d,e['text'],(60,12,520,88),size=45,lines=2)
    y=151;left,right=50,530; now=round(left+(right-left)*enter); line=(255,255,255,238)
    d.line((left,y,now,y),fill=line,width=4)
    d.line((left,y-26,left,y+26),fill=line,width=4)
    d.polygon([(left,y),(left+15,y-10),(left+15,y+10)],fill=line)
    if enter>.75:
        d.line((right,y-26,right,y+26),fill=line,width=4)
        d.polygon([(right,y),(right-15,y-10),(right-15,y+10)],fill=line)
    _place(layer,panel,360,936,opacity=leave*min(1,enter*1.6))

def _metric(layer,e,t,enter,leave):
    # Leading headline white, remainder red italic. Do not invent or split numbers.
    txt=e['text']; segments=txt.split(' | ',1)
    if len(segments)==1:
        words=txt.split()
        cut=0
        # Currency, number, unit and decimal parts stay in one headline.
        for i,w in enumerate(words):
            if any(c.isdigit() for c in w) or w in ('₽','руб.','м²','%','м','тыс.','млн'):
                cut=i+1
            elif cut:break
        if 0<cut<len(words):
            segments=[' '.join(words[:cut]),' '.join(words[cut:])]
        elif len(words)>3:
            segments=[' '.join(words[:max(1,len(words)//2)]),' '.join(words[max(1,len(words)//2):])]
        else:segments=[txt,'']
    main,sub=segments
    im=Image.new('RGBA',(624,266));d=ImageDraw.Draw(im)
    if not e['behind']:
        # Faint dark gradient under the white headline, not a bulky UI card.
        shade=Image.new('L',im.size);sd=ImageDraw.Draw(shade)
        sd.rounded_rectangle((24,34,600,233),radius=44,fill=110)
        shade=shade.filter(ImageFilter.GaussianBlur(24))
        bg=Image.new('RGBA',im.size,(10,18,24,0));bg.putalpha(shade);im.alpha_composite(bg)
    d.rounded_rectangle((40,33,102,39),radius=3,fill=ACCENT+(255,))
    _text_block(d,main,(45,43,579,164 if sub else 235),size=79 if len(main)<=16 else 54,lines=2)
    if sub:
        _text_block(d,sub,(43,160,581,233),size=38,style='italic',fill=(255,91,99,255),lines=2)
    y=370 if e['behind'] else 900
    _place(layer,im,360,y+80*(1-enter),scale=.88+.12*enter,opacity=enter*leave)

def _flash(layer,age,length):
    duration=min(12,length)
    peak=max(0.,1-abs(age/duration-.27)/.73)
    f=peak**2 if age<=duration else 0
    if f>0: layer.alpha_composite(Image.new('RGBA',SIZE,(255,254,246,round(245*f))))

def _whip(layer,frame,age,length):
    if not isinstance(frame,Image.Image):return
    span=min(15,length); q=clamp(age/span)
    f=math.sin(math.pi*q)**1.5 if age<span else 0
    if f<=.005:return
    # Render streaks from the actual frame instead of arbitrary stock content.
    small=frame.convert('RGBA').resize((max(10,round(160-130*f)),320),Image.Resampling.BILINEAR)
    streak=small.resize(SIZE,Image.Resampling.BILINEAR).filter(ImageFilter.GaussianBlur(2.5))
    layer.alpha_composite(_fade(streak,f*.85))
    d=ImageDraw.Draw(layer)
    for i in range(4):
        y=round(H*(.24+.17*i));off=round(110*(q-.5))
        d.line((off-240,y,W+off+240,y),fill=(235,244,251,round(18*f)),width=2+i)

def _wall(layer,e,t,enter,leave):
    # A wipe from an actual still; softly feather its edge. Transparent at exit.
    pic=_still(_asset(e),SIZE,cover=True)
    progress=ease(t/.48) if t<.48 else 1
    width=round(W*progress); cut=Image.new('L',SIZE)
    d=ImageDraw.Draw(cut)
    if width>0:d.rectangle((0,0,width-1,H),fill=round(255*leave))
    cut=cut.filter(ImageFilter.GaussianBlur(16))
    pic.putalpha(ImageChops.multiply(pic.getchannel('A'),cut))
    layer.alpha_composite(pic)
    if e['text'] and progress>.8:
        im=Image.new('RGBA',(620,120));dr=ImageDraw.Draw(im)
        dr.rounded_rectangle((0,0,619,119),radius=18,fill=(12,20,29,210))
        _text_block(dr,e['text'],(18,8,602,112),size=32,lines=2)
        _place(layer,im,360,1050,opacity=leave)

def compose(frame,n,events,mask=None):
    """Draw a transparent overlay. The optional mask has white where the person is.
    When behind=True, remove only that event's alpha in the silhouette (not other
    foreground graphics or source footage). Original video remains unchanged.
    """
    layer=blank()
    for e in events:
        if not e['a']<=n<e['b']:continue
        fx=blank();t,enter,leave,age,length=_timing(e,n);kind=e['kind']
        if kind=='phone':_phone(fx,e,t,enter,leave)
        elif kind=='cards':_cards(fx,e,t,enter,leave,age,length)
        elif kind=='facade':_facade(fx,e,t,enter,leave)
        elif kind=='map':_map(fx,e,t,enter,leave)
        elif kind=='measurement':_measurement(fx,e,t,enter,leave)
        elif kind=='metric':_metric(fx,e,t,enter,leave)
        elif kind=='flash':_flash(fx,age,length)
        elif kind=='whip':_whip(fx,frame,age,length)
        elif kind=='wall':_wall(fx,e,t,enter,leave)
        else:continue
        if mask is not None and e['behind'] and kind in BEHIND_KINDS:
            m=mask.convert('L') if mask.mode!='L' else mask
            if m.size!=SIZE:m=m.resize(SIZE,Image.Resampling.LANCZOS)
            fx.putalpha(ImageChops.multiply(fx.getchannel('A'),ImageOps.invert(m)))
        layer.alpha_composite(fx)
    return layer
