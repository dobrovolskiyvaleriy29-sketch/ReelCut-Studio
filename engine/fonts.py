"""Whitelisted, platform-local font choices. No personal fonts are copied.

Stable IDs are portable; each renderer can map them to local equivalents.
The macOS renderer falls back to Helvetica Neue for unsupported characters.
"""
from functools import lru_cache
from pathlib import Path
from PIL import ImageFont

SYS=Path('/System/Library/Fonts')
SUP=SYS/'Supplemental'
H=SYS/'HelveticaNeue.ttc'
# (regular path, index), (bold path, index)
FAMILIES={
 'helvetica': ((H,0),(H,1)),
 'avenir': ((SYS/'Avenir Next.ttc',7),(SYS/'Avenir Next.ttc',0)),
 'narrow': ((SUP/'Arial Narrow.ttf',0),(SUP/'Arial Narrow Bold.ttf',0)),
 'din': ((SUP/'DIN Condensed Bold.ttf',0),(SUP/'DIN Condensed Bold.ttf',0)),
 'georgia': ((SUP/'Georgia.ttf',0),(SUP/'Georgia Bold.ttf',0)),
 'times': ((SUP/'Times New Roman.ttf',0),(SUP/'Times New Roman Bold.ttf',0)),
 'verdana': ((SUP/'Verdana.ttf',0),(SUP/'Verdana Bold.ttf',0)),
 'courier': ((SUP/'Courier New.ttf',0),(SUP/'Courier New Bold.ttf',0)),
 'georgiaItalic': ((SUP/'Georgia Italic.ttf',0),(SUP/'Georgia Bold Italic.ttf',0)),
}

def family(value):
 return value if isinstance(value,str) and value in FAMILIES else None

@lru_cache(maxsize=96)
def _font(key,size,bold):
 path,index=FAMILIES[key][int(bool(bold))]
 try:return ImageFont.truetype(str(path),size,index=index)
 except OSError:return ImageFont.truetype(str(H),size,index=int(bool(bold)))

@lru_cache(maxsize=1024)
def _supports(key,bold,char):
 if char.isspace():return True
 font=_font(key,70,bold)
 # A real glyph must not be the font's .notdef glyph.
 return bytes(font.getmask(char))!=bytes(font.getmask(chr(0x10FFFF)))

def resolve(key,size,bold=False,text=''):
 """Fonts are allowlisted; the original content is always rendered as text."""
 key=family(key) or 'helvetica'
 if key!='helvetica' and not all(_supports(key,bool(bold),c) for c in text):
  key='helvetica'
 return _font(key,max(10,int(size)),bool(bold))

def selected(options):
 return (family(options.get('captionFont')),family(options.get('accentFont')))
