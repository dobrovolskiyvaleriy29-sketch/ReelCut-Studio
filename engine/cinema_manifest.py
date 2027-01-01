"""Stable local media fingerprints and replacement ranges. No network operations."""
from pathlib import Path
from hashlib import sha256

def media_signature(options):
 if not options.get('cinematic'):return []
 paths=set()
 for effect in options.get('cinema') or []:
  paths.update(effect.get('images') or [])
  if effect.get('kind')=='ai' and effect.get('result'):paths.add(effect['result'])
 result=[]
 for name in sorted(paths):
  p=Path(name)
  if not p.is_file():raise ValueError('Файл эффекта недоступен: '+p.name)
  h=sha256()
  with p.open('rb') as f:
   for chunk in iter(lambda:f.read(1024*1024),b''):h.update(chunk)
  result.append([name,p.stat().st_size,h.hexdigest()])
 return result

def ai_ranges(options,total):
 if not options.get('cinematic'):return []
 result=sorted([[int(e['start']),int(e['end'])] for e in options.get('cinema') or [] if e.get('kind')=='ai' and e.get('result')])
 prev=0
 for a,b in result:
  if not 0<=prev<=a<b<=total:raise ValueError('Интервалы HappyWan пересекаются или выходят за монтаж.')
  prev=b
 return result
