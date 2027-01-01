"""Local HappyWan exchange. Frame ranges are half-open on the FULL 30-fps edit.
Nothing here calls a service, uploads media, creates music, or triggers billing.
"""
from pathlib import Path
import hashlib
import json
import math
import os
import re
import shutil
import subprocess as sp
import tempfile
from fractions import Fraction

F = 30
W, H = 720, 1280
MAX_DRIFT = .15  # seconds, only a few boundary frames may be trimmed/cloned
ID = re.compile(r"[A-Za-z0-9_-]{1,80}\Z")
IMAGE_EXT = {'.png', '.jpg', '.jpeg', '.webp', '.heic', '.heif', '.tiff', '.bmp'}


def _check(ok, message):
    if not ok:
        raise ValueError(message)


def _run(*args):
    p = sp.run([str(v) for v in args], stdout=sp.PIPE, stderr=sp.PIPE)
    if p.returncode:
        raise ValueError('Ошибка FFmpeg: ' + p.stderr.decode(errors='replace')[-700:].replace('\n', ' '))
    return p.stdout


def _probe(path, count=False):
    cmd = ['ffprobe', '-v', 'error']
    if count:
        cmd += ['-count_frames']
    cmd += ['-show_entries',
            'stream=codec_type,width,height,nb_frames,nb_read_frames,r_frame_rate,avg_frame_rate,duration,sample_aspect_ratio:stream_side_data=rotation:format=duration',
            '-of', 'json', path]
    data = json.loads(_run(*cmd))
    stream = next((s for s in data.get('streams', []) if s.get('codec_type') == 'video'), None)
    _check(stream is not None, f'Нет видео: {Path(path).name}')
    return stream, data


def _frame_count(path):
    stream, _ = _probe(path)
    n = stream.get('nb_frames')
    if not n or n == 'N/A':
        n = _probe(path, count=True)[0].get('nb_read_frames')
    _check(n and n != 'N/A', f'Не удалось проверить число кадров: {Path(path).name}')
    return int(n)


def _sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as f:
        for block in iter(lambda: f.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def _local(value, what):
    _check(isinstance(value, str) and Path(value).is_absolute(), f'{what}: выберите локальный файл.')
    path = Path(value)
    _check(path.is_file(), f'{what}: файл не найден ({path.name}).')
    return path


def _verify_source(c):
    p = _local(c['path'], 'Исходник')
    if 'stamp' in c:
        st = p.stat()
        _check([st.st_size, st.st_mtime_ns] == c['stamp'], f'Исходник изменён: {p.name}. Повторите анализ.')
    return p


def _effects(d, opt):
    if not opt.get('cinematic', False):
        return []
    items = opt.get('cinema', [])
    _check(isinstance(items, list), 'Неверный список кинематографических эффектов.')
    full = d.get('full', d['total'])
    result, seen = [], set()
    for e in items:
        _check(isinstance(e, dict), 'Неверное описание эффекта.')
        if e.get('kind') != 'ai':
            continue
        ident, a, b = e.get('id'), e.get('start'), e.get('end')
        _check(isinstance(ident, str) and ID.fullmatch(ident), 'Неверный идентификатор AI-вставки.')
        _check(ident not in seen, f'Повтор идентификатора AI-вставки: {ident}.')
        seen.add(ident)
        _check(type(a) is int and type(b) is int and 0 <= a < b <= full,
               f'AI-вставка {ident}: выберите интервал внутри монтажа.')
        _check(5 * F <= b - a <= 10 * F, f'AI-вставка {ident}: нужен фрагмент от 5 до 10 секунд.')
        result.append(e)
    result.sort(key=lambda e: e['start'])
    for a, b in zip(result, result[1:]):
        _check(a['end'] <= b['start'], 'AI-вставки не должны перекрываться. Сдвиньте границу.')
    return result


def _spans(d, a, b):
    """Yield precisely the same crop and source offsets as the clean render."""
    window = d.get('window', 0)
    motion = d.get('motion', {}).get('shots')
    next_frame = a
    for c in d['clips']:
        base = window + c['at']
        ca, cb = max(base, a), min(base + c['n'], b)
        if cb <= ca:
            continue
        _verify_source(c)
        cuts = [(ca, cb, None)] if motion is None else [
            (max(ca, s['a']), min(cb, s['b']), s['view']) for s in motion
            if min(cb, s['b']) > max(ca, s['a'])]
        for l, r, view in cuts:
            _check(l == next_frame, 'AI-фрагмент имеет разрыв в исходном монтаже. Перестройте план.')
            next_frame = r
            yield c, c['start'] + (l - base) / F, r - l, view
    _check(next_frame == b, 'AI-фрагмент выходит за пределы доступного монтажа.')


def _vf(c, view):
    if view is not None:
        from dynamic import filter_for
        filt = filter_for(c, W, view)
    else:
        z = c.get('z', 1.)
        w, h = math.ceil(W * z / 2) * 2, math.ceil(H * z / 2) * 2
        filt = f'scale={w}:{h}:force_original_aspect_ratio=increase:force_divisible_by=2,crop={W}:{H},setsar=1'
    return 'fps=30,' + filt + ',tpad=stop_mode=clone:stop_duration=0.30'


def _render_packet(path, spans, n):
    # Stream bounded raw frames, matching render.clean/dynamic.render_clean without voice.
    with tempfile.TemporaryFile() as enc_err:
        enc = sp.Popen(['ffmpeg', '-nostdin', '-v', 'error', '-y', '-threads', '3',
                        '-f', 'rawvideo', '-pix_fmt', 'yuv420p', '-s', f'{W}x{H}', '-r', str(F),
                        '-i', '-', '-an', '-c:v', 'libx264', '-threads', '4', '-preset', 'veryfast',
                        '-crf', '16', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', str(path)],
                       stdin=sp.PIPE, stderr=enc_err)
        try:
            for c, start, count, view in spans:
                with tempfile.TemporaryFile() as dec_err:
                    dec = sp.Popen(['ffmpeg', '-nostdin', '-v', 'error', '-threads', '3', '-filter_threads', '2',
                                    '-ss', str(start), '-i', str(c['path']), '-an', '-vf', _vf(c, view),
                                    '-frames:v', str(count), '-pix_fmt', 'yuv420p', '-f', 'rawvideo', '-'],
                                   stdout=sp.PIPE, stderr=dec_err)
                    try:
                        shutil.copyfileobj(dec.stdout, enc.stdin, 512 * 1024)
                        if dec.wait():
                            dec_err.seek(0)
                            raise ValueError('Не удалось прочитать AI-фрагмент: ' + dec_err.read().decode(errors='replace')[-350:])
                    finally:
                        if dec.poll() is None:
                            dec.kill(); dec.wait()
                        dec.stdout.close()
                    _verify_source(c)
            enc.stdin.close()
            if enc.wait():
                enc_err.seek(0)
                raise ValueError('Не удалось сохранить AI-фрагмент: ' + enc_err.read().decode(errors='replace')[-350:])
        finally:
            if enc.poll() is None:
                enc.kill(); enc.wait()
            if not enc.stdin.closed:
                enc.stdin.close()
    _check(_frame_count(path) == n, 'Нарушена длительность подготовленного AI-фрагмента.')


def prepare_packet(job, d, opt, effect_id):
    """Create AI/<effect_id>/source.mp4, prompt.txt, refs, manifest.json. Return Path."""
    effects = [e for e in _effects(d, opt) if e['id'] == effect_id]
    _check(len(effects) == 1, 'Выберите AI-вставку в кинематографическом режиме.')
    e = effects[0]
    a, b = e['start'], e['end']
    spans = list(_spans(d, a, b))
    text = e.get('text', '')
    _check(isinstance(text, str) and text.strip(), 'Напишите инструкцию для кадра HappyWan.')
    _check(len(text) <= 10000, 'Инструкция для HappyWan слишком длинная.')
    refs = e.get('images', [])
    _check(isinstance(refs, list) and len(refs) <= 10, 'Выберите не более десяти изображений-референсов.')
    refs = [_local(r, 'Референс') for r in refs]
    for p in refs:
        _check(p.suffix.lower() in IMAGE_EXT, f'Референс {p.name}: нужен файл изображения.')
        _check(0 < p.stat().st_size <= 50 * 1024 * 1024, f'Референс {p.name}: допустимо до 50 МБ.')
    job = Path(job).resolve()
    root = job / 'AI'
    _check(not root.is_symlink(), 'Папка AI должна быть локальной папкой проекта.')
    root.mkdir(exist_ok=True)
    target = root / e['id']
    _check(not target.is_symlink(), 'Папка AI-вставки не должна быть ссылкой.')
    target.mkdir(exist_ok=True)
    # Stage generated files and replace only files that we own. Other content (e.g. the
    # user's returned generation) is not touched. Manifest is published last.
    with tempfile.TemporaryDirectory(prefix='.' + e['id'] + '-', dir=root) as folder:
        temp = Path(folder)
        src = temp / 'source.mp4'
        _render_packet(src, spans, b - a)
        references = []
        for i, p in enumerate(refs, 1):
            h = _sha(p)
            name = f'reference_{i:02d}_{h[:12]}{p.suffix.lower()}'
            shutil.copyfile(p, temp / name)
            _check(_sha(temp / name) == h, f'Референс изменился при копировании: {p.name}.')
            references.append({'file': name, 'sha256': h, 'bytes': (temp / name).stat().st_size})
        prompt = ('Отредактируй приложенный исходный видеоклип по инструкции пользователя. '
                  'Сохраняй движение и положение камеры, композицию, пропорции, перспективу, '
                  'ведущего (если присутствует), его внешность и действия, а также всё, '
                  'что не требуется менять по инструкции. Не добавляй неподтверждённые характеристики '
                  'недвижимости, адреса, цены или текст. Не генерируй звук: исходный звук сохраняется '
                  'при монтаже. Не меняй длительность и вертикальный формат 9:16.\n\n'
                  'Инструкция пользователя:\n' + text.strip())
        if references:
            prompt += '\n\nВизуальные референсы: ' + ', '.join(x['file'] for x in references) + '.'
        (temp / 'prompt.txt').write_text(prompt + '\n', encoding='utf-8')
        manifest = {'version': 1, 'effect_id': e['id'], 'start_frame': a, 'end_frame': b,
                    'frames': b - a, 'fps': F, 'duration_seconds': (b - a) / F,
                    'width': W, 'height': H, 'aspect_ratio': '9:16', 'source': 'source.mp4',
                    'source_sha256': _sha(src), 'source_audio': False,
                    'prompt': 'prompt.txt', 'prompt_sha256': _sha(temp / 'prompt.txt'),
                    'references': references, 'result_policy': 'Local accepted clip; original audio retained; no network call.'}
        (temp / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
        for path in sorted(temp.iterdir(), key=lambda p: (p.name == 'manifest.json', p.name)):
            os.replace(path, target / path.name)
    return target


def _duration(s, data):
    for duration in (s.get('duration'), data.get('format', {}).get('duration')):
        if duration and duration != 'N/A':
            t = float(duration)
            if math.isfinite(t) and t > 0:
                return t
    if s.get('nb_frames') not in (None, 'N/A'):
        rate = Fraction(s.get('avg_frame_rate', '0/1'))
        if rate > 0:
            return int(s['nb_frames']) / float(rate)
    raise ValueError('Не удалось определить длительность видео.')


def _validate_result(e):
    path = _local(e['result'], 'Генерация')
    s, data = _probe(path)
    w, h = int(s['width']), int(s['height'])
    if any(abs(meta.get('rotation', 0)) % 180 == 90 for meta in s.get('side_data_list', [])):
        w, h = h, w
    _check(w > 0 and h > 0 and abs(w / h / (9 / 16) - 1) <= .025,
           f'AI-вставка {e["id"]}: верните вертикальное видео 9:16 без полей.')
    wanted = (e['end'] - e['start']) / F
    actual = _duration(s, data)
    _check(abs(actual - wanted) <= MAX_DRIFT + 1e-6,
           f'AI-вставка {e["id"]}: длительность {actual:.2f} с вместо {wanted:.2f} с. '
           'В NeuroGenerator выберите нужную длительность, повторно экспортируйте или уточните интервал в ReelCut.')
    return path


def apply_results(d, opt, sourcefile, outputfile, width):
    """Replace accepted local AI intervals in the clean montage. Audio is stream-copied.

    Result is True only when one or more accepted inserts intersect the current window.
    A non-overlap/sample without accepted results leaves outputfile untouched.
    """
    effects = _effects(d, opt)
    window = d.get('window', 0)
    total = d['total']
    end = window + total
    used = [e for e in effects if e.get('result') and e['start'] < end and e['end'] > window]
    if not used:
        return False
    sourcefile = Path(sourcefile).resolve()
    outputfile = Path(outputfile).resolve()
    _check(sourcefile.is_file(), 'Сначала соберите чистый монтаж для AI-вставок.')
    _check(sourcefile != outputfile, 'Исходный монтаж нельзя перезаписывать при AI-вставке.')
    _check(_frame_count(sourcefile) == total, 'Чистый монтаж не совпадает с текущим интервалом.')
    _check(width > 0 and width % 2 == 0 and (width * 16 // 9) % 2 == 0, 'Неверное разрешение экспорта.')
    height = width * 16 // 9
    paths = [_validate_result(e) for e in used]
    _check(outputfile not in [p.resolve() for p in paths], 'Нельзя перезаписывать возвращённую генерацию.')
    cmd = ['ffmpeg', '-nostdin', '-v', 'error', '-y', '-threads', '3', '-i', str(sourcefile)]
    for path in paths:
        cmd += ['-threads', '2', '-i', str(path)]
    filters, labels = [], []
    cursor = 0

    def append_clip(a, b, input_label='0:v', prefix=''):
        if b <= a:
            return
        label = f'p{len(labels)}'
        filters.append(f'[{input_label}]{prefix}trim=start_frame={a}:end_frame={b},setpts=PTS-STARTPTS[{label}]')
        labels.append(f'[{label}]')

    for i, e in enumerate(used, 1):
        a, b = max(window, e['start']) - window, min(end, e['end']) - window
        append_clip(cursor, a)
        n = e['end'] - e['start']
        offset = window + a - e['start']
        # Convert the generation to the full 30fps timeline before cropping a sample.
        # Tolerance admits only a few missing terminal frames; no speed changes or audio regeneration.
        prefix = (f'fps={F},scale={width}:{height}:force_original_aspect_ratio=increase:force_divisible_by=2,'
                  f'crop={width}:{height},setsar=1,format=yuv420p,tpad=stop_mode=clone:stop_duration={MAX_DRIFT + .04},'
                  f'trim=end_frame={n},setpts=PTS-STARTPTS,')
        append_clip(offset, offset + b - a, f'{i}:v', prefix)
        cursor = b
    append_clip(cursor, total)
    _check(labels, 'Нет кадров для AI-вставок.')
    if len(labels) > 1:
        filters.append(''.join(labels) + f'concat=n={len(labels)}:v=1:a=0[out]')
        mapping = '[out]'
    else:
        mapping = labels[0]
    cmd += ['-filter_complex_threads', '2', '-filter_complex', ';'.join(filters), '-map', mapping,
            '-map', '0:a?', '-c:a', 'copy', '-c:v', 'libx264', '-threads', '4', '-preset', 'veryfast',
            '-crf', '16', '-pix_fmt', 'yuv420p', '-r', str(F), '-movflags', '+faststart']
    with tempfile.TemporaryDirectory(prefix='.cinema-ai-', dir=outputfile.parent) as folder:
        temp = Path(folder) / 'montage.mp4'
        _run(*cmd, temp)
        _check(_frame_count(temp) == total, 'Нарушена длина AI-монтажа. Исходник не изменён.')
        os.replace(temp, outputfile)
    return True
