"""Original fixed local templates; no arbitrary code, remote images, or API calls."""
import html,json,os,re,shutil,subprocess,sys,tempfile
from pathlib import Path
VERSION='0.10.86'
DURATIONS={'payment':3,'compare':4,'location':4,'headline':4,'price':4,'infographic':4,'split':4,'advantage':4,'perspective':4}
CSS="""html,body{margin:0;background:transparent}#root{position:relative;width:1080px;height:1920px;overflow:hidden;background:transparent;font-family:Arial,Helvetica,sans-serif;color:#f8f6ef}.card{position:absolute;left:110px;top:350px;width:770px;padding:40px;border-radius:26px;background:#17191bf5;border:2px solid #ffffff30;box-sizing:border-box}.eyebrow{font-size:30px;font-weight:700;letter-spacing:4px;color:#f6b83f}.large{font-size:104px;letter-spacing:-4px;font-weight:800;margin:14px 0;white-space:nowrap}.caption{font-size:35px;color:#e1e2e4;overflow-wrap:anywhere}.bar{height:22px;border-radius:15px;background:#ffb632;transform-origin:left center}.row{display:flex;align-items:center;gap:22px;margin-top:35px;font-size:30px}.row b{width:170px;flex-shrink:0}.small{font-size:25px;color:#c7c7c7;margin-top:20px}.headline{font-size:76px;font-weight:800;line-height:1.02;letter-spacing:-2px;overflow-wrap:anywhere}.headline-accent{font-family:Georgia,serif;font-style:italic;color:#ffbf44;font-weight:700;font-size:85px;line-height:1.05;margin-top:12px;overflow-wrap:anywhere}.headcard{top:385px;padding:38px}.money{font-size:66px;font-weight:800;letter-spacing:-2px;white-space:nowrap;margin-top:7px}.price-secondary{border-top:2px solid #ffffff24;padding-top:24px;margin-top:24px}.infrow{margin-top:30px}.infrow .caption{display:flex;justify-content:space-between;align-items:center;gap:10px;font-size:32px}.infrow .caption span{overflow-wrap:anywhere;max-width:77%}.infrow .caption strong{white-space:nowrap;color:#fff}.track{margin-top:14px;background:#ffffff20;border-radius:12px;height:25px;overflow:hidden}.track .bar{height:25px}.splitcard{left:0;top:340px;width:540px;padding:44px 30px 45px 95px;border-radius:0 28px 28px 0;border-left:0;background:#17191bfc}.splitcard .splithead{font-size:55px;line-height:1.05;letter-spacing:-1px;font-weight:800;overflow-wrap:anywhere;color:#f8f6ef;padding-bottom:22px;border-bottom:2px solid #ffffff26}.splitcard .splitrow{display:grid;grid-template-columns:38px 1fr;align-items:start;gap:18px;margin-top:28px;font-size:35px;font-weight:600;line-height:1.2;overflow-wrap:anywhere}.splitcard .splitindex{color:#ffbf44;font-size:28px;line-height:1.42;font-weight:800;letter-spacing:0}.advcard{left:110px;top:755px;width:770px;padding:32px 36px;border-left:7px solid #ffb632}.advheader{display:flex;align-items:center;gap:18px}.advmark{display:grid;place-items:center;width:64px;height:64px;border-radius:20px;background:#ffb63224;color:#ffbf44;flex-shrink:0}.advtag{font-size:29px;font-weight:800;letter-spacing:2px;overflow-wrap:anywhere;color:#ffbf44}.advtitle{font-size:68px;line-height:1.06;font-weight:800;letter-spacing:-2px;margin:24px 0 0;overflow-wrap:anywhere}.advtext{font-size:34px;line-height:1.22;color:#dfe3e3;margin-top:17px;overflow-wrap:anywhere}.perspcard{padding:33px 35px;top:350px}.perspcard .eyebrow{letter-spacing:3px}.perspsvg{display:block;margin-top:12px}.persplabels{display:grid;grid-template-columns:1fr 1fr;gap:18px;padding-top:18px;border-top:2px solid #ffffff24}.persplabel{text-align:center}.persplabels .dimension{font-size:42px;color:#f8f6ef;font-weight:800;white-space:nowrap;letter-spacing:-1px}.persplabels .dimension.accent{color:#ffbf44}.persplabels .caption{margin-top:7px;font-size:30px;line-height:1.1;overflow-wrap:anywhere}.route{stroke:#ffb632;stroke-width:10;fill:none;stroke-linecap:round;stroke-dasharray:720;stroke-dashoffset:720}"""
def num(s,maximum):
    if not re.fullmatch('[0-9]{1,9}',s): raise ValueError('Введите целое число.')
    v=int(s)
    if not 1<=v<=maximum:raise ValueError('Число за пределами допустимого диапазона.')
    return v
def label(s,limit,description):
    s=s.strip()
    if not s or len(s)>limit or any(ord(c)<32 for c in s):raise ValueError(description)
    return html.escape(s)
def optional_label(s,limit,description):
    return label(s,limit,description) if s.strip() else ''
def count_value(s):
    return 0 if s=='0' else num(s,99999999)
def prism(x,value,hi,front,side,top):
    # The common baseline and shared linear height scale encode only the supplied values.
    if value==0:return ''
    h=240*value/hi
    return f'<g class="tower"><path d="M{x} {275-h:.4f} l104 0 v{h:.4f} h-104 Z" fill="{front}"/><path d="M{x+104} {275-h:.4f} l32 -24 v{h:.4f} l-32 24 Z" fill="{side}"/><path d="M{x} {275-h:.4f} l32 -24 h104 l-32 24 Z" fill="{top}"/></g>'
def composition(kind,a,b,c='',d=''):
    if kind=='payment':
        n=num(a,99999999)
        # Limit large numeric labels to fit the feed and safe zone.
        size=104 if n<1000000 else 78 if n<10000000 else 64
        body=f'<div class="card"><div class="eyebrow">ПЛАТЁЖ В МЕСЯЦ</div><div class="large" style="font-size:{size}px"><span id="n">0</span> ₽</div><div class="caption">Ежемесячный платёж</div><div class="bar" style="margin-top:30px"></div></div>'
        anim=f"const state={{n:0}};tl.to(state,{{n:{n},duration:1.1,ease:'power2.out',onUpdate:()=>document.querySelector('#n').textContent=Math.round(state.n).toLocaleString('ru-RU')}},.3);tl.from('.bar',{{scaleX:0,duration:.8}},.4);"
    elif kind=='compare':
        x,y=num(a,9999),num(b,9999);hi=max(x,y);delta=y-x
        body=f'<div class="card"><div class="eyebrow">СРАВНЕНИЕ ПЛОЩАДИ</div><div class="row"><b>{x} м²</b><div class="bar" style="width:{round(490*x/hi)}px;background:#e2e3e3"></div></div><div class="row"><b>{y} м²</b><div class="bar" style="width:{round(490*y/hi)}px"></div></div><div class="large" style="font-size:78px">{delta:+d} м²</div></div>'
        anim="tl.from('.bar',{scaleX:0,duration:.8,stagger:.2,ease:'power2.out'},.35);tl.from('.large',{opacity:0,y:24,duration:.4},1.15);"
    elif kind=='location':
        a=a.strip()
        if not a or len(a)>65 or any(ord(c)<32 for c in a):raise ValueError('Введите короткое название локации (до 65 символов).')
        body='<div class="card"><div class="eyebrow">ЛОКАЦИЯ</div><svg width="690" height="240" viewBox="0 0 690 240"><path d="M0 45H690M0 155H690M130 0V240M355 0V240M565 0V240" stroke="#676a6b" stroke-width="15" opacity=".35"/><path class="route" d="M70 190 Q150 190 190 130 T340 90 T600 65"/><circle cx="70" cy="190" r="16" fill="#fff"/><g class="destination"><circle cx="600" cy="65" r="38" fill="#ffb632"/><circle cx="600" cy="65" r="12" fill="#17191b"/></g></svg><div class="caption">'+html.escape(a)+'</div><div class="small">Условная схема, не карта района</div></div>'
        anim="tl.to('.route',{strokeDashoffset:0,duration:1.4,ease:'power2.out'},.35);tl.from('.destination',{scale:0,transformOrigin:'600px 65px',duration:.4},1.45);"
    elif kind=='headline':
        first=label(a,32,'Первая строка: от 1 до 32 символов.')
        accent=label(b,32,'Акцентная строка: от 1 до 32 символов.')
        body=f'<div class="card headcard"><div class="headline">{first}</div><div class="headline-accent">{accent}</div><div class="bar" style="width:145px;height:8px;margin-top:30px"></div></div>'
        anim="tl.from('.headline',{opacity:0,y:30,duration:.45,ease:'power2.out'},.1);tl.from('.headline-accent',{opacity:0,y:24,duration:.55,ease:'back.out(1.4)'},.35);tl.from('.bar',{scaleX:0,duration:.5},.6);"
    elif kind=='price':
        x,y=num(a,99999999),0 if b=='0' else num(b,99999999)
        if y>x:raise ValueError('Первоначальный взнос не может превышать стоимость.')
        body='<div class="card"><div class="eyebrow">СТОИМОСТЬ</div><div class="money"><span id="total-price">0</span> ₽</div><div class="price-secondary"><div class="caption">Первоначальный взнос</div><div class="money" style="color:#ffb632"><span id="deposit">0</span> ₽</div></div></div>'
        anim=f"const state={{total:0,deposit:0}};const ru=n=>Math.round(n).toLocaleString('ru-RU');tl.to(state,{{total:{x},duration:1.05,ease:'power2.out',onUpdate:()=>document.querySelector('#total-price').textContent=ru(state.total)}},.2);tl.from('.price-secondary',{{opacity:0,y:18,duration:.35}},.7);tl.to(state,{{deposit:{y},duration:.85,ease:'power2.out',onUpdate:()=>document.querySelector('#deposit').textContent=ru(state.deposit)}},.8);"
    elif kind=='infographic':
        x,y=num(a,999999),num(b,999999);hi=max(x,y)
        l1=label(c,26,'Название первого значения: до 26 символов.')
        l2=label(d,26,'Название второго значения: до 26 символов.')
        fmt=lambda n:f'{n:,}'.replace(',',' ')
        body=f'<div class="card"><div class="eyebrow">СРАВНЕНИЕ</div><div class="infrow"><div class="caption"><span>{l1}</span><strong>{fmt(x)}</strong></div><div class="track"><div class="bar" style="width:{100*x/hi:.5f}%;background:#dfe3e3"></div></div></div><div class="infrow"><div class="caption"><span>{l2}</span><strong>{fmt(y)}</strong></div><div class="track"><div class="bar" style="width:{100*y/hi:.5f}%"></div></div></div></div>'
        anim="tl.from('.infrow',{opacity:0,y:15,duration:.4,stagger:.16},.2);tl.from('.bar',{scaleX:0,duration:.85,stagger:.2,ease:'power2.out'},.4);"
    elif kind=='split':
        head=label(a,28,'Заголовок списка: до 28 символов.')
        parts=[label(b,26,'Первый пункт: до 26 символов.'),label(c,26,'Второй пункт: до 26 символов.')]
        third=optional_label(d,26,'Третий пункт: до 26 символов.')
        if third:parts.append(third)
        rows=''.join(f'<div class="splitrow"><span class="splitindex">{i+1:02d}</span><span>{value}</span></div>' for i,value in enumerate(parts))
        body=f'<section class="card splitcard"><div class="splithead">{head}</div>{rows}</section>'
        anim="tl.from('.splithead',{opacity:0,x:-22,duration:.45,ease:'power2.out'},.08);tl.from('.splitrow',{opacity:0,x:-16,duration:.36,stagger:.18,ease:'power2.out'},.38);"
    elif kind=='advantage':
        tag=label(a,24,'Категория: до 24 символов.')
        title=label(b,36,'Преимущество: до 36 символов.')
        details=optional_label(c,60,'Пояснение: до 60 символов.')
        details_html=f'<div class="advtext">{details}</div>' if details else ''
        body=f'<section class="card advcard"><div class="advheader"><div class="advmark"><svg width="43" height="43" viewBox="0 0 43 43" fill="none"><path d="M21.5 4v35 M4 21.5h35" stroke="currentColor" stroke-width="5" stroke-linecap="round"/><circle cx="21.5" cy="21.5" r="16" stroke="currentColor" stroke-width="2" opacity=".45"/></svg></div><div class="advtag">{tag}</div></div><div class="advtitle">{title}</div>{details_html}</section>'
        anim="tl.from('.advmark',{scale:.4,opacity:0,duration:.38,ease:'back.out(1.5)'},.12);tl.from('.advtag',{opacity:0,x:-14,duration:.4},.25);tl.from('.advtitle',{opacity:0,y:18,duration:.5,ease:'power2.out'},.38);"
        if details:anim+="tl.from('.advtext',{opacity:0,y:12,duration:.35},.65);"
    elif kind=='perspective':
        x,y=count_value(a),count_value(b);hi=max(x,y)
        if hi==0:raise ValueError('Хотя бы одно значение должно быть больше нуля.')
        l1=label(c,20,'Подпись первого значения: до 20 символов.')
        l2=label(d,20,'Подпись второго значения: до 20 символов.')
        fmt=lambda n:f'{n:,}'.replace(',',' ')
        p1=prism(115,x,hi,'#e2e4e5','#878d93','#fafbf8')
        p2=prism(415,y,hi,'#ffb632','#ad6d12','#ffd178')
        body=f'<section class="card perspcard"><div class="eyebrow">СРАВНЕНИЕ</div><svg class="perspsvg" width="700" height="310" viewBox="0 0 700 310" aria-label="Сравнительные столбцы"><path d="M45 276h570l55 -40H100Z" fill="#343940"/><path d="M45 276h570 M45 276l55 -40 M615 276l55 -40 M100 236h570" fill="none" stroke="#ffffff40" stroke-width="2"/>{p1}{p2}</svg><div class="persplabels"><div class="persplabel"><div class="dimension">{fmt(x)}</div><div class="caption">{l1}</div></div><div class="persplabel"><div class="dimension accent">{fmt(y)}</div><div class="caption">{l2}</div></div></div></section>'
        anim="tl.from('.tower',{scaleY:0,transformOrigin:'center bottom',duration:1.0,stagger:.15,ease:'power2.out'},.25);tl.from('.persplabel',{opacity:0,y:14,duration:.4,stagger:.15},.75);"
    else:raise ValueError('Неизвестный шаблон.')
    duration=DURATIONS[kind]
    enter="x:-80" if kind=='split' else "y:45"
    exit_="x:-60" if kind=='split' else "y:-24"
    script="const tl=gsap.timeline({paused:true});tl.from('.card',{opacity:0,"+enter+",duration:.38,ease:'power2.out'},0);"+anim+"tl.to('.card',{opacity:0,"+exit_+",duration:.3}, "+str(duration-.3)+");window.__timelines={root:tl};"
    return '<!doctype html><html lang="ru"><head><meta charset="utf-8"><style>'+CSS+'</style></head><body><div id="root" data-composition-id="root" data-width="1080" data-height="1920" data-duration="'+str(duration)+'" data-fps="30">'+body+'</div><script src="gsap.min.js"></script><script>'+script+'</script></body></html>'
def render(kind,a,b,dest,c='',d=''):
    content=composition(kind,a,b,c,d)
    runtime=Path.home()/'Library/Application Support/ReelCut Studio'/('HyperFrames-'+VERSION)
    cli=runtime/'node_modules/.bin/hyperframes'
    vendor=runtime/'node_modules/hyperframes/dist/vendor/npm/gsap@3.15.0/dist/gsap.min.js'
    browser=Path('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
    if not cli.is_file() or not vendor.is_file() or not browser.is_file():raise ValueError('Не найден локальный HyperFrames или Google Chrome.')
    dest=Path(dest)
    if not dest.is_absolute() or dest.suffix!='.mov' or dest.exists():raise ValueError('Некорректный путь экспорта.')
    dest.parent.mkdir(parents=True,exist_ok=True)
    if shutil.disk_usage(dest.parent).free<1024**3:raise ValueError('Для рендера нужен минимум 1 ГБ свободного места.')
    with tempfile.TemporaryDirectory(prefix='.motion-',dir=dest.parent) as tmp:
        work=Path(tmp); (work/'index.html').write_text(content,encoding='utf-8');shutil.copyfile(vendor, work/'gsap.min.js')
        env={'PATH':'/opt/homebrew/bin:/usr/bin:/bin','HOME':str(work),'LANG':'en_US.UTF-8','DO_NOT_TRACK':'1','HYPERFRAMES_NO_TELEMETRY':'1','HYPERFRAMES_NO_UPDATE_CHECK':'1','HYPERFRAMES_NO_AUTO_INSTALL':'1','HYPERFRAMES_NO_OPTIONAL_INSTALL':'1','HYPERFRAMES_NO_ORPHAN_CLEANUP':'1','HYPERFRAMES_NO_CAPTURE_DOTENV':'1','HYPERFRAMES_BROWSER_PATH':str(browser),'HYPERFRAMES_CONFIG_DIR':str(work/'config'),'HYPERFRAMES_CACHE_DIR':str(work/'cache')}
        result=work/'render.mov'
        # Shell-free bounded child. The worker and browser stay in their own process group.
        import signal
        p=subprocess.Popen([str(cli),'render',str(work),'--format','mov','--fps','30','--workers','1','--low-memory-mode','--frames-cache-dir','off','--output',str(result)],cwd=work,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,start_new_session=True)
        try:
            logs,_=p.communicate(timeout=120)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid,signal.SIGKILL);p.communicate();raise ValueError('Превышено время ожидания HyperFrames.')
        if p.returncode:raise ValueError('HyperFrames: '+logs.decode(errors='replace')[-1200:])
        q=json.loads(subprocess.check_output(['/opt/homebrew/bin/ffprobe','-v','error','-show_streams','-of','json',str(result)],timeout=15))
        ss=q['streams']; v=next((s for s in ss if s.get('codec_type')=='video'),{})
        if not(v.get('codec_name')=='prores' and str(v.get('pix_fmt','')).startswith('yuva') and (v.get('width'),v.get('height'))==(1080,1920) and int(v.get('nb_frames',0))==DURATIONS[kind]*30 and not any(s.get('codec_type')=='audio' for s in ss)):raise ValueError('Некорректный прозрачный видеослой.')
        result.replace(dest)
        dest.with_suffix('.json').write_text(json.dumps(dict(version=2,kind=kind,a=a,b=b,c=c,d=d),ensure_ascii=False),encoding='utf-8')
if __name__=='__main__':
    try:render(*sys.argv[1:])
    except Exception as e: print(str(e),file=sys.stderr);sys.exit(1)
