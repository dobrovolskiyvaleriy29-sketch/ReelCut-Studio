"""Glyph-wise visibility. The union of person mattes is for layout only.
The actual per-frame person alpha remains the only occlusion layer."""
import numpy as np
from PIL import Image
GRID=3
LETTER_MIN=.80
DIGIT_MIN=.87

def runs(bits):
    x=np.flatnonzero(np.r_[False,bits,False][1:] != np.r_[False,bits,False][:-1])
    return [(int(a),int(b)) for a,b in zip(x[::2],x[1::2])]

def glyph_ranges(ink,nchars=None):
    # Vertical projections separate glyphs (including accents/dots) without
    # counting spaces. When cursive or kerning connects letters, subdivide
    # long components into local glyph-sized windows as a conservative check.
    a=np.asarray(ink,dtype=np.float32)
    mass=a.sum(axis=0)
    regions=runs(mass>max(.16,a.shape[0]*.006))
    if not regions:return []
    typical=(regions[-1][1]-regions[0][0])/max(1,nchars or len(regions))
    out=[]
    for l,r in regions:
        count=max(1,round((r-l)/max(2,typical))) if r-l>typical*1.6 else 1
        boundaries=np.linspace(l,r,count+1).round().astype(int)
        for x,y in zip(boundaries,boundaries[1:]):
            if y>x and mass[x:y].sum()>.18:out.append((x,y))
    return out

class GlyphLine:
    def __init__(self,mask,text='',grid=GRID):
        self.g=np.asarray(mask.resize((max(1,round(mask.width/grid)),max(1,round(mask.height/grid))),Image.Resampling.BILINEAR),dtype=np.float32)/255
        self.spans=glyph_ranges(self.g,len(''.join(c for c in text if not c.isspace())) or None)
        self.text=text
        self.total=self.g.sum()
        self.mass=self.g.sum(axis=0)
        self.threshold=DIGIT_MIN if any(c.isdigit() for c in text) else LETTER_MIN
        cs=np.r_[0,np.cumsum(self.mass)]
        self.starts=np.array([a for a,b in self.spans],dtype=int)
        self.ends=np.array([b for a,b in self.spans],dtype=int)
        self.den=np.maximum(.001,cs[self.ends]-cs[self.starts])
    def score(self,matte,x,y):
        region=matte[y:y+self.g.shape[0],x:x+self.g.shape[1]]
        if region.shape!=self.g.shape:return 0.,0.
        hid=(self.g*region).sum(axis=0)
        cs=np.r_[0,np.cumsum(hid)]
        visible=1-(cs[self.ends]-cs[self.starts])/self.den if len(self.starts) else np.array([1.])
        return float(np.min(visible)),float(1-hid.sum()/max(.001,self.total))

def header_ink(layer):
    # Ignore black shadow when measuring letters. Keep antialiased strokes,
    # white, amber, orange and red; this is not an opacity mask for rendering.
    a=np.asarray(layer,dtype=np.uint8)
    lit=a[:,:,:3].max(2)>90
    return Image.fromarray(np.where(lit,a[:,:,3],0).astype(np.uint8))

def title_lines(img,grid=GRID):
    ink=header_ink(img)
    a=np.asarray(ink)
    spans=runs(a.max(1)>32)
    merged=[]
    for l,r in spans:
        if merged and l-merged[-1][1]<=4:merged[-1]=(merged[-1][0],r)
        else:merged.append((l,r))
    out=[]
    for l,r in merged:
        if r-l<4:continue
        c=ink.crop((0,l,ink.width,r))
        if c.getbbox():out.append((l,GlyphLine(c,grid=grid)))
    return out

def forecast_array(matte):
    return np.asarray(matte.resize((matte.width//GRID,matte.height//GRID),Image.Resampling.BILINEAR),dtype=np.float32)/255

def quality(minimum,mean,scale,overlap,offset=0,larger=1.0,threshold=LETTER_MIN):
    # A hidden letter is not compensated by dozens of visible letters.
    # Prefer 5–15% edge occlusion, then readable typography and size.
    meets=minimum>=threshold
    score=(2.5*scale*larger + 2.1*mean + .65*min(minimum,.94)
           +.48*min(1,max(0,overlap)/.12) - offset)
    return (int(meets), score if meets else 7*minimum+score*.12)
