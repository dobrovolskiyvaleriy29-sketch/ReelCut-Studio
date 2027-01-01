"""Versioned, frame-based timeline adapter. Never writes source footage or plan.json."""
from core import F, N, check, readwav, wav
from copy import deepcopy

VERSION = 1

def validate(doc, base):
    check(isinstance(doc, dict) and doc.get('version') == VERSION and doc.get('timescale') == F, 'Неподдерживаемый формат монтажной ленты.')
    counts = [c['n'] for c in base['clips']]
    check(counts and doc.get('sourceCounts') == counts and all(type(n) is int and n > 0 for n in counts)
          and sum(counts) == base['total'] and base['total'] <= 9000, 'Исходная разметка изменилась. Откройте новый монтаж.')
    clips = doc.get('clips')
    check(isinstance(clips, list) and 0 < len(clips) <= 9000, 'Монтажная лента пуста.')
    check(type(doc.get('timingEdited', False)) is bool, 'Повреждены настройки монтажной ленты.')
    ids = set()
    ranges = [[] for _ in counts]
    for c in clips:
        check(isinstance(c, dict) and isinstance(c.get('id'), str) and c['id'] and c['id'] not in ids
              and all(type(c.get(k)) is int for k in ('source', 'start', 'count')), 'Повреждён клип монтажной ленты.')
        i, s, n = c['source'], c['start'], c['count']
        check(0 <= i < len(counts) and 0 <= s < counts[i] and 0 < n <= counts[i]-s, 'Интервал клипа выходит за границы исходника.')
        ids.add(c['id']); ranges[i].append((s,s+n))
    for spans in ranges:
        spans.sort()
        check(all(a[1] <= b[0] for a,b in zip(spans, spans[1:])), 'Наложение исходных диапазонов в монтажной ленте.')
    return clips

def video_modified(doc, base):
    clips = validate(doc, base)
    return len(clips) != len(base['clips']) or any(c['source'] != i or c['start'] != 0 or c['count'] != base['clips'][i]['n'] for i,c in enumerate(clips))

def modified(doc, base):
    return video_modified(doc, base) or doc.get('timingEdited', False)

def apply(base, doc, rows, job, voice_out):
    """Return derived plan with output-frame timestamps and original voice slices."""
    import numpy as np
    changed = video_modified(doc, base)
    result = deepcopy(base)
    total = sum(c['count'] for c in doc['clips'])
    check(0 < total <= base['total'], 'Некорректная длительность монтажной ленты.')
    if changed:
        clips = []
        at = 0
        raw = readwav(job / base.get('voice','Voice.wav'))
        check(len(raw) >= base['total']*N, 'Исходный голосовой файл неполный.')
        pieces = []
        for c in doc['clips']:
            src = base['clips'][c['source']]
            s,n = c['start'],c['count']
            old_at = src['at'] + s
            pieces.append(raw[old_at*N:(old_at+n)*N])
            # start is seconds within the physical clip. offset/original keep
            # the existing source mapping coherent for downstream helpers.
            edit = {**src, 'at': at, 'start': src['start']+s/F, 'n':n}
            if 'offset' in edit: edit['offset'] += s
            if 'original' in edit: edit['original'] += s
            clips.append(edit)
            at += n
        wav(voice_out, np.concatenate(pieces))
        result.update(clips=clips,total=total,removed=base.get('removed',0)+base['total']-total,voice=str(voice_out))
    clean = []
    end = 0
    check(isinstance(rows,list) and len(rows) <= 9000,'Повреждены субтитры монтажной ленты.')
    for row in rows:
        check(isinstance(row,dict) and isinstance(row.get('text'),str) and len(row['text'])<160
              and type(row.get('start')) is int and type(row.get('end')) is int
              and end <= row['start'] < row['end'] <= total
              and isinstance(row.get('times'),list), 'Некорректные интервалы субтитров. Проверьте монтажную ленту.')
        r=deepcopy(row)
        # A text replacement may change word count; use proportional word
        # positions, never invalid/out-of-range timestamps.
        tokens = r['text'].split()
        a,b = r['start'],r['end']
        duration = b-a
        if len(r['times']) != len(tokens) or any(type(t) is not int for t in r['times']):
            r['times'] = [a+int(duration*i/len(tokens)) for i in range(len(tokens))]
        else:
            r['times'] = sorted(max(a,min(b-1,t)) for t in r['times'])
        if r['times']:r['times'][0]=a
        r.setdefault('accent',0);r.setdefault('position','auto');r.setdefault('uncertain',False)
        clean.append(r);end=b
    result['rows']=clean
    return result
