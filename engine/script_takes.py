"""Conservative, local script-aware retake suggestions on existing frame edits.
The script is plain reference data; never replaces actual speech or creates cuts
without the editor's explicit choice. Unmatched/improvised speech stays intact.
"""
import re, math
from collections import defaultdict
from difflib import SequenceMatcher

F=30
NUMBERS={'0':'ноль','1':'один','2':'два','3':'три','4':'четыре','5':'пять','6':'шесть','7':'семь','8':'восемь','9':'девять','10':'десять','11':'одиннадцать','12':'двенадцать','13':'тринадцать','14':'четырнадцать','15':'пятнадцать','16':'шестнадцать','17':'семнадцать','18':'восемнадцать','19':'девятнадцать','20':'двадцать','30':'тридцать','40':'сорок','50':'пятьдесят','60':'шестьдесят','70':'семьдесят','80':'восемьдесят','90':'девяносто','100':'сто','200':'двести','300':'триста','400':'четыреста','500':'пятьсот','600':'шестьсот','700':'семьсот','800':'восемьсот','900':'девятьсот'}
def number_words(t):
    if t in NUMBERS:return NUMBERS[t].split()
    if t.isdigit() and 20<int(t)<100 and not t.startswith('0'):
        n=int(t);return [NUMBERS[str(n//10*10)],NUMBERS[str(n%10)]]
    return [t]
def tokens(text):
    return [w for t in re.findall(r'[а-яa-z0-9]+',text.lower().replace('ё','е')) for w in number_words(t)]

def reference(text):
    # The author can paste spoken text; bracketed stage directions aren't speech.
    text=re.sub(r'\[[^\]\n]{0,240}\]|\([^()\n]{0,240}\)',' ',text[:30000])
    words=tokens(text)[:4000]
    index=defaultdict(list)
    for i in range(len(words)-2):
        index[tuple(words[i:i+3])].append(i)
    return words,index

def norm(w):
    return ''.join(tokens(w.get('word','')))

def script_groups(edits,words,script):
    ref,index=reference(script)
    if len(ref)<3:return []
    # Boundaries are real source frames, never synthesized script timestamps.
    parts=[]
    for c in edits:
        a,b=c['original'],c['original']+c['n']
        ww=[w for w in words if a<=round(w['start']*F)<b and norm(w)]
        if not ww:continue
        starts=[0]
        for k in range(1,len(ww)):
            if ww[k]['start']-ww[k-1]['end']>=.50:
                starts.append(k)
        starts.append(len(ww))
        for i,(l,r) in enumerate(zip(starts,starts[1:])):
            spoken=[t for w in ww[l:r] for t in tokens(w['word'])]
            left=a if l==0 else min(round(ww[l]['start']*F)-1,round((ww[l-1]['end']+ww[l]['start'])*F/2))
            right=b if r==len(ww) else max(round(ww[r-1]['end']*F)+1,round((ww[r-1]['end']+ww[r]['start'])*F/2))
            left=max(a,left);right=min(b,right)
            if right<=left:continue
            part=dict(start=c['at']+left-a,end=c['at']+right-a,source=c['start']+(left-a)/F,sourceEnd=c['start']+(right-a)/F,
                      path=c['path'],text=' '.join(w['word'] for w in ww[l:r]),index=c['index'])
            anchor=index.get(tuple(spoken[:3]),[])
            if len(spoken)<3 or len(anchor)!=1:
                parts.append(dict(part,unknown=spoken));continue
            p=anchor[0]
            best=None
            for n in range(max(3,len(spoken)-2),min(len(ref)-p,len(spoken)+2)+1):
                matcher=SequenceMatcher(None,spoken,ref[p:p+n],autojunk=False)
                matched=sum(m.size for m in matcher.get_matching_blocks())
                score=(matcher.ratio(),matched,-abs(n-len(spoken)),n)
                if best is None or score>best:best=score
            if best is None or best[0]<.45 or best[1]<3:
                parts.append(dict(part,unknown=spoken));continue
            parts.append(dict(part,anchor=p,coverage=best[1],quality=best[0],span=best[3],
                confidence=sum(w.get('conf',.55) for w in ww[l:r])/(r-l),scriptMatch=' '.join(ref[p:p+best[3]])))
    result=[];i=0
    while i<len(parts):
        t=parts[i]
        if 'unknown' in t:i+=1;continue
        j=i+1;seq=[t]
        while j<len(parts):
            nxt=parts[j]
            if 'unknown' in nxt:
                previous=seq[-1];spoken=nxt['unknown']
                nearby=ref[t['anchor']:t['anchor']+max(14,previous['span']+6)]
                overlap=sum(w in nearby for w in spoken)/max(1,len(spoken))
                # A related short continuation after hesitation is part of
                # the same attempt, not a separate script paragraph.
                if 2<=len(spoken)<=10 and overlap>=.70 and nxt['index']==previous['index'] and nxt['path']==previous['path'] and 0<=nxt['source']-previous['sourceEnd']<=1.5 and 0<=nxt['start']-previous['end']<=5:
                    previous['end']=nxt['end'];previous['sourceEnd']=nxt['sourceEnd'];previous['text']+=' '+nxt['text'];j+=1;continue
                if len(spoken)<=2 and nxt['end']-nxt['start']<=60:j+=1;continue
                break
            if nxt['anchor']!=t['anchor'] or nxt['start']<seq[-1]['end']:break
            seq.append(nxt);j+=1
        if len(seq)>1:
            # Prefer completeness, match quality, then ASR confidence; latest
            # wins exact ties. Selection remains a suggestion, not an edit.
            best=max(range(len(seq)),key=lambda k:(seq[k]['coverage'],seq[k]['quality'],seq[k]['confidence'],k))
            if seq[best]['coverage']>=3 and seq[best]['quality']>=.82:
                for k,item in enumerate(seq):
                    item['recommended']=k==best
                    for field in ('anchor','coverage','quality','span','confidence'):item.pop(field)
                result.append(seq)
        i=j
    return result

def preserve_sentence_pauses(keep,words,script):
    """Retain a modest extra breathing interval at uniquely matched sentence
    boundaries, but never alter speech or add frames to source."""
    ref,index=reference(script)
    # Locate ends in the actual spoken-only reference. Ignore stage directions.
    plain=re.sub(r'\[[^\]\n]{0,240}\]|\([^()\n]{0,240}\)',' ',script[:30000]).lower().replace('ё','е')
    sentence_ends=set();n=0
    for part in re.split(r'([.!?…]+)',plain):
        if re.fullmatch(r'[.!?…]+',part or ''):
            if n>=3:sentence_ends.add(n)
        else:n+=len(tokens(part))
    for i in range(2,len(words)-1):
        anchor=index.get(tuple(t for w in words[i-2:i+1] for t in tokens(w['word']))[-3:],[])
        if len(anchor)!=1 or anchor[0]+3 not in sentence_ends:continue
        a=max(0,math.ceil(words[i]['end']*F));b=min(len(keep),int(words[i+1]['start']*F))
        if b-a<10:continue
        # Existing VAD retains boundary padding; retain up to .13s more
        # at the end of the sentence when this silence would be trimmed.
        removed=[k for k in range(a,b) if not keep[k]]
        for k in removed[:4]:keep[k]=True
    return keep
