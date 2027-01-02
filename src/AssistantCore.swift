import Foundation

enum AssistantAction:String,Codable {
    case accent, metric, payment, compare, location, stock, pause, repeatPhrase
    var icon:String {
        switch self {
        case .accent:return "textformat.size.larger"
        case .metric:return "number"
        case .payment:return "rublesign.circle"
        case .compare:return "chart.bar.xaxis"
        case .location:return "mappin.and.ellipse"
        case .stock:return "photo.on.rectangle"
        case .pause,.repeatPhrase:return "scissors"
        }
    }
    var cut:Bool {self == .pause || self == .repeatPhrase}
    var externalPanel:Bool {[.payment,.compare,.location,.stock].contains(self)}
}

struct AssistantCandidate:Codable,Equatable,Identifiable {
    var id:Int=0
    let action:AssistantAction
    let start:Int
    let end:Int
    let title:String
    let evidence:String
    var words:[Int]=[]
    var a:String=""
    var b:String=""
    var label:String=""
}
struct AssistantRankRequest:Codable {var goal:String;var candidates:[AssistantCandidate]}
struct AssistantRankResponse:Decodable {var ids:[Int]?;var error:String?}

private func cleanWords(_ s:String)->String {
    s.lowercased().replacingOccurrences(of:"[^\\p{L}\\p{N}]+",with:" ",options:.regularExpression).trimmingCharacters(in:.whitespaces)
}
private func matches(_ pattern:String,_ text:String)->[[String]] {
    guard let re=try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]) else{return []}
    let ns=text as NSString
    return re.matches(in:text,range:NSRange(location:0,length:ns.length)).map{m in
        (0..<m.numberOfRanges).map{let r=m.range(at:$0); return r.location==NSNotFound ? "":ns.substring(with:r)}
    }
}
private func rubleAmount(_ text:String)->Int? {
    if text.range(of:#"\d[,.]\d|\bминус\b|[-−]\s*\d"#,options:[.regularExpression,.caseInsensitive]) != nil{return nil}
    let amount=matches(#"\b(\d{1,3}(?:[ \u00a0\u202f]\d{3})+|\d{1,8})\s*(тысяч[аиу]?|тыс\.?|руб[а-яё]*|₽)"#,text)
    let vals=amount.compactMap{m -> Int? in
        guard let n=Int(m[1].filter{$0.isASCII && $0.isNumber}) else{return nil}
        let v=m[2].lowercased().hasPrefix("тыс") ? n*1000:n
        return (1...99999999).contains(v) ? v:nil
    }
    if Set(vals).count==1 {return vals.first}
    if !vals.isEmpty{return nil}
    // Spoken Russian whole thousands: only explicit "тысяч", no guesses
    // about millions, fractions, currencies or values in another clause.
    let nums:[String:Int]=["одна":1,"один":1,"две":2,"два":2,"три":3,"четыре":4,"пять":5,"шесть":6,"семь":7,"восемь":8,"девять":9,"десять":10,"одиннадцать":11,"двенадцать":12,"тринадцать":13,"четырнадцать":14,"пятнадцать":15,"шестнадцать":16,"семнадцать":17,"восемнадцать":18,"девятнадцать":19,"двадцать":20,"тридцать":30,"сорок":40,"пятьдесят":50,"шестьдесят":60,"семьдесят":70,"восемьдесят":80,"девяносто":90,"сто":100,"двести":200,"триста":300,"четыреста":400,"пятьсот":500,"шестьсот":600,"семьсот":700,"восемьсот":800,"девятьсот":900]
    let w=cleanWords(text).split(separator:" ").map(String.init)
    var found=[Int]()
    for i in w.indices where w[i].hasPrefix("тысяч") {
        var values=[Int](), j=i
        while j>0,values.count<3,let n=nums[w[j-1]] {values.append(n);j-=1}
        guard !values.isEmpty,zip(values,values.dropFirst()).allSatisfy({$0.0 < $0.1}) else{continue}
        if j>0 && (w[j-1].hasPrefix("миллион") || w[j-1].hasPrefix("миллиард")) {continue}
        let v=values.reduce(0,+)*1000
        if (1...99999999).contains(v){found.append(v)}
    }
    return Set(found).count==1 ? found.first:nil
}
private func areaAmounts(_ text:String)->[Int] {
    if text.range(of:#"\d[,.]\d|[-−]\s*\d"#,options:.regularExpression) != nil{return []}
    return matches(#"\b(\d{1,4})\s*(?:м²|м2|кв\.?\s*м\b|квадрат[а-яё]*\s+метр[а-яё]*|квадрат[а-яё]*)"#,text).compactMap{Int($0[1])}.filter{(1...9999).contains($0)}
}

func assistantCandidates(rows:[Cue],total:Int,cinema:Bool,canCut:Bool,allowNative:Bool,existing:[CinemaEffect]=[])->[AssistantCandidate] {
    let all=rows.filter{$0.start>=0 && $0.end>$0.start && $0.end<=total && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.sorted{$0.start<$1.start}
    var accents=[AssistantCandidate](),visuals=[AssistantCandidate](),cuts=[AssistantCandidate]()
    let keyPattern = #"\d|тысяч|миллион|рубл|процент|ипотек|плат[её]ж|квартир|комнат|площад|квадрат|ремонт|бесплат|эконом|выгод|ставк|срок|ключ|дет[ейи]|главн|важн|скидк|доход|результат|стоимост|цена|проблем|решени"#
    func nearVisual(_ frame:Int)->Bool {
        visuals.contains{abs($0.start-frame)<60} || existing.contains{abs($0.start-frame)<60}
    }
    for i in all.indices {
        let r=all[i]
        var indices=r.words.indices.filter{index in
            let word=r.words[index]
            return !r.selected.contains(index+1) && word.range(of:keyPattern,options:[.regularExpression,.caseInsensitive]) != nil
        }.map{$0+1}
        if indices.isEmpty && r.words.count>=3 {
            if let k=r.words.indices.filter({!r.selected.contains($0+1) && r.words[$0].count>=7}).max(by:{r.words[$0].count<r.words[$1].count}) {indices=[k+1]}
        }
        if !indices.isEmpty,accents.count<15 {
            let marked=Array(indices.prefix(2))
            let words=marked.map{r.words[$0-1]}.joined(separator:" · ")
            accents.append(.init(action:.accent,start:r.start,end:r.end,title:"Выделить: "+words,evidence:r.text,words:marked))
        }
        if cinema,visuals.count<10,!nearVisual(r.start) {
            var context=r.text
            var last=r
            for j in (i+1)..<min(all.count,i+4) where all[j].start-last.end<=24 && all[j].start-r.start<=105 {
                context+=" "+all[j].text;last=all[j]
            }
            if total-r.start>=90,context.range(of:#"плат[её]ж|ежемесячн|в месяц"#,options:[.regularExpression,.caseInsensitive]) != nil,let value=rubleAmount(context) {
                visuals.append(.init(action:.payment,start:r.start,end:r.start+90,title:"Анимировать платёж "+String(value)+" ₽",evidence:context,a:String(value)))
            } else if total-r.start>=120 {
                let v=areaAmounts(context)
                if v.count==2 && v[0] != v[1] {
                    visuals.append(.init(action:.compare,start:r.start,end:r.start+120,title:"Сравнить "+String(v[0])+" и "+String(v[1])+" м²",evidence:context,a:String(v[0]),b:String(v[1])))
                } else if context.range(of:#"район|локаци|микрорайон|расположен"#,options:[.regularExpression,.caseInsensitive]) != nil {
                    // Empty text on purpose; user supplies/checks actual place.
                    visuals.append(.init(action:.location,start:r.start,end:r.start+120,title:"Графическая схема локации",evidence:r.text))
                }
            }
            if allowNative,!nearVisual(r.start),r.text.range(of:#"\d|тысяч|миллион|процент|квадрат"#,options:[.regularExpression,.caseInsensitive]) != nil,total-r.start>=18 {
                visuals.append(.init(action:.metric,start:r.start,end:min(total,r.start+75),title:"Крупный факт из речи",evidence:r.text,a:String(r.text.prefix(88))))
            }
        }
        if canCut,i>0,cuts.count<10 {
            let prev=all[i-1],gap=r.start-prev.end
            if gap>=30 {
                // Subtitle gap is not proof of silence: user must listen.
                let a=prev.end+7,b=r.start-7
                if b-a>=15 {cuts.append(.init(action:.pause,start:a,end:b,title:"Сократить промежуток на "+String(format:"%.1f",Double(b-a)/30)+" с",evidence:"Между «"+prev.text+"» и «"+r.text+"». Проверьте звук."))}
            }
            let same=cleanWords(r.text)
            if r.words.count>=3,same==cleanWords(prev.text),gap>=0,gap<=18 {
                cuts.append(.init(action:.repeatPhrase,start:r.start,end:r.end,title:"Убрать точный повтор",evidence:"Повтор: «"+r.text+"». Прослушайте до удаления."))
            }
        }
    }
    let stocks=cinema && allowNative ? stockTopics(rows:all,total:total).filter{t in !existing.contains{abs($0.start-t.start)<30}}.map{
        AssistantCandidate(action:.stock,start:$0.start,end:min(total,$0.start+90),title:"Подобрать фото: "+$0.label,evidence:$0.evidence,a:$0.query,label:$0.label)
    }:[]
    // Interleave categories so the local model sees variety even in a long video.
    var result=[AssistantCandidate]()
    for i in 0..<max(1,max(accents.count,max(visuals.count,max(stocks.count,cuts.count)))) {
        for group in [visuals,accents,stocks,cuts] where group.indices.contains(i) {
            var p=group[i];p.id=result.count+1;result.append(p)
            if result.count>=36{return result}
        }
    }
    return result
}

/// Retain source ranges outside a selected half-open interval. The original
/// source files are untouched; the model never supplies these bounds.
func assistantRemove(_ doc:TimelineDocument,start:Int,end:Int)->TimelineDocument? {
    guard start>=0,end>start,end<=doc.total,doc.total-(end-start)>=15 else{return nil}
    var next=doc;next.clips=[]
    for c in doc.clips {
        let at=doc.position(of:c),last=at+c.count
        if last<=start || at>=end {next.clips.append(c);continue}
        let left=max(0,min(c.count,start-at)),right=max(0,min(c.count,last-end))
        if left>0 {var a=c;a.count=left;next.clips.append(a)}
        if right>0 {var b=c;b.start=c.start+c.count-right;b.count=right;if left>0{b.id=UUID().uuidString};next.clips.append(b)}
    }
    return next.valid(counts:doc.sourceCounts) ? next:nil
}

func assistantScope(goal:String,candidates:[AssistantCandidate])->[AssistantCandidate] {
    let ask=goal.lowercased()
    let accent=ask.range(of:#"выдел|акцент|субтитр|важн[а-яё]* слов"#,options:.regularExpression) != nil
    let visual=ask.range(of:#"график|вставк|фото|инфограф|карточк|сч[её]тчик|карт[ау]|локаци"#,options:.regularExpression) != nil
    let cut=ask.range(of:#"пауз|повтор|сократ|выреж|вырез|обрез"#,options:.regularExpression) != nil
    if !accent && !visual && !cut{return candidates}
    return candidates.filter {p in
        (accent && p.action == .accent) || (cut && p.action.cut) || (visual && (p.action.externalPanel || p.action == .metric))
    }
}

// Chat director: user-entered commands resolve to typed editing operations.
// The language model may rank candidates, but never supplies executable code,
// media paths, amounts, timestamps, or unvalidated mutations.
struct DirectorMotion: Equatable, Identifiable {
    var template: MotionTemplate
    var a = "", b = "", c = "", d = ""
    var frame: Int
    var id: String { template.rawValue+"-"+String(frame)+"-"+a+"-"+b+"-"+c+"-"+d }
}
struct DirectorAppearance: Equatable {
    let options: Options
    let changes: [String]
    let start: Int
}
struct DirectorMap:Equatable {let label:String;let frame:Int}
enum DirectorIntent {
    case appearance(DirectorAppearance)
    case motion(DirectorMotion)
    case realMap(DirectorMap)
    case track
    case styles
    case semantic
    case help(String)
    case undo
}
private func directorMatch(_ pattern:String,_ input:String)->[String]? {
    guard let r=try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]),
          let m=r.firstMatch(in:input,range:NSRange(input.startIndex...,in:input)) else{return nil}
    let ns=input as NSString
    return (0..<m.numberOfRanges).map{let n=m.range(at:$0);return n.location == NSNotFound ? "":ns.substring(with:n)}
}
private func directorAmount(_ raw:String,_ scale:String,max:Int=99_999_999,zero:Bool=false)->Int? {
    let cleaned=raw.filter{$0 != " " && $0 != "\u{00a0}" && $0 != "\u{202f}"}
    guard cleaned.count<=9,cleaned.utf8.allSatisfy({(48...57).contains($0)}),let base=Int(cleaned) else{return nil}
    let multiplier=scale.lowercased().hasPrefix("тыс") ? 1000:1
    guard base<=max/multiplier else{return nil}
    let result=base*multiplier
    return result >= (zero ? 0:1) && result<=max ? result:nil
}
private func directorText(_ raw:String,max:Int)->String? {
    var t=raw.trimmingCharacters(in:.whitespacesAndNewlines)
    if (t.hasPrefix("«") && t.hasSuffix("»")) || (t.hasPrefix("\"") && t.hasSuffix("\"")) {t=String(t.dropFirst().dropLast())}
    guard !t.isEmpty,t.count<=max,!t.unicodeScalars.contains(where:{$0.value<32}) else{return nil}
    return t
}
func directorIntent(_ query:String,options:Options,captionsOnly:Bool,trial:Bool,total:Int,playhead:Int)->DirectorIntent {
    let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !q.isEmpty,q.count<=600 else{return .help("Введите команду длиной до 600 символов.")}
    let normalized=q.lowercased().replacingOccurrences(of:"ё",with:"е")
    let now=Swift.max(0,Swift.min(playhead,total-1))
    if directorMatch(#"^(?:отмени(?:ть)?(?: последнюю правку| последнее изменение)?|назад)[.!]?$"#,normalized) != nil {return .undo}
    if directorMatch(#"^(?:что ты умеешь|помощь|команды)[?!.]?$"#,normalized) != nil {
        return .help("Могу предложить акценты, графику, фото, паузы и повторы по речи; изменить цвет, заголовок, стиль субтитров и звук акцентов; открыть один из девяти шаблонов, реальную карту, библиотеку стилей или привязку слоя к руке. Примеры ниже.")
    }
    if directorMatch(#"^(?:открой|покажи)\s+библиотеку стилей[.!]?$"#,normalized) != nil {return .styles}
    if trial {return .help("В режиме «Пробные Reels» сохранены три независимых варианта. Для чат-режиссёра откройте обычный проект или отключите пробный режим.")}
    // Explicit timestamp at end: no silent clamping of out-of-range requests.
    var command=q,frame=now,explicitTime=false
    if let t=directorMatch(#"^(.+?)\s+на\s+(\d{1,2}):(\d{2})(?:\s*с)?\s*[.!]?$"#,q) {
        guard let mm=Int(t[2]),let ss=Int(t[3]),ss<60,(mm*60+ss)*30<total else{return .help("Указанное время за пределами ролика. Выберите существующий момент.")}
        command=t[1];frame=(mm*60+ss)*30;explicitTime=true
    }
    let norm=command.lowercased().replacingOccurrences(of:"ё",with:"е")
    let number=#"([0-9]{1,3}(?:[ \x{00A0}\x{202F}][0-9]{3})+|[0-9]{1,8})"#
    let unit=#"\s*(тысяч[аиу]?|тыс\.?)?\s*(?:₽|руб(?:лей|ля|ль|\.)?)?"#
    let lead=#"(?:(?:добавь|покажи|анимируй|сделай)\s+(?:карточку\s+|сч[её]тчик\s+|анимацию\s+)?)?"#
    func motion(_ kind:MotionTemplate,_ a:String="",_ b:String="",_ c:String="",_ d:String="")->DirectorIntent {
        guard !captionsOnly else{return .help("В режиме «Только субтитры» графические вставки выключены. Откройте обычный монтаж.")}
        guard total-frame>=kind.frames else{return .help("В этом месте не хватает времени на вставку. Выберите более ранний момент.")}
        return .motion(.init(template:kind,a:a,b:b,c:c,d:d,frame:frame))
    }
    if let parts=directorMatch("^"+lead+#"плат[её]ж\s+"#+number+unit+#"\s*[.!]?$"#,command),
       let n=directorAmount(parts[1],parts[2]) {return motion(.payment,String(n))}
    if let parts=directorMatch("^"+lead+#"(?:цена|цену)\s+"#+number+unit+#"\s*(?:,|и)\s*(?:первоначальный\s+)?взнос\s+"#+number+unit+#"\s*[.!]?$"#,command),
       let p=directorAmount(parts[1],parts[2]),let v=directorAmount(parts[3],parts[4],zero:true),v<=p {
        return motion(.price,String(p),String(v))
    }
    if let parts=directorMatch(#"^(?:сравни|сравнение площадей)\s+"#+number+#"\s*(?:м²|м2|кв\.?\s*м)?\s*(?:и|,|против)\s*"# + number + #"\s*(?:м²|м2|кв\.?\s*м)\s*[.!]?$"#,command),
       let a=directorAmount(parts[1],"",max:9999),let b=directorAmount(parts[2],"",max:9999) {return motion(.compare,String(a),String(b))}
    if let parts=directorMatch(#"^(?:покажи\s+|добавь\s+)?(?:локация|локацию|схема локации)\s*:\s*(.+)$"#,command),let label=directorText(parts[1],max:65) {return motion(.location,label)}
    if let parts=directorMatch(#"^(?:добавь\s+)?(?:моушн-заголовок|графический заголовок)\s*:\s*(.+?)\s*\|\s*(.+)$"#,command),
       let a=directorText(parts[1],max:32),let b=directorText(parts[2],max:32) {return motion(.headline,a,b)}
    if directorMatch(#"^(?:открой|добавь|покажи)\s+(?:шаблон\s+)?инфографику[.!]?$"#,norm) != nil {return motion(.infographic)}
    if directorMatch(#"^(?:открой|покажи)\s+(?:моушн-графику|шаблоны графики)[.!]?$"#,norm) != nil {return motion(.payment)}
    if let p=directorMatch(#"^(?:карта|реальная карта|покажи карту|добавь карту)\s*:\s*(.+)$"#,command),let label=directorText(p[1],max:70) {
        guard !captionsOnly else{return .help("Откройте обычный монтаж для графической карты.")}
        guard total-frame>=150 else{return .help("Для карты нужно пять секунд. Выберите более ранний момент.")}
        return .realMap(.init(label:label,frame:frame))
    }
    if directorMatch(#"^(?:открой|покажи)\s+(?:реальную карту|карту)[.!]?$"#,norm) != nil {
        guard !captionsOnly,total-frame>=150 else{return .help("Для карты выберите обычный монтаж и момент с пятью секундами до конца.")}
        return .realMap(.init(label:"",frame:frame))
    }
    if directorMatch(#"^(?:привяжи|прикрепи)\s+(?:графику|слой|карточку|изображение)\s+к\s+(?:руке|ладони)[.!]?$"#,norm) != nil ||
        directorMatch(#"^(?:открой|покажи)\s+трекинг рук[.!]?$"#,norm) != nil {
        return captionsOnly ? .help("Для привязки графики откройте обычный монтаж."):.track
    }
    if let p=directorMatch(#"^(?:список|раздели экран)\s*:\s*([^|]+)\|([^|]+)\|([^|]+)(?:\|([^|]+))?$"#,command),
       let a=directorText(p[1],max:28),let b=directorText(p[2],max:26),let c=directorText(p[3],max:26),p[4].isEmpty || directorText(p[4],max:26) != nil {
        return motion(.split,a,b,c,directorText(p[4],max:26) ?? "")
    }
    if let p=directorMatch(#"^(?:преимущество|карточка)\s*:\s*([^|]+)\|([^|]+)(?:\|([^|]+))?$"#,command),
       let a=directorText(p[1],max:24),let b=directorText(p[2],max:36),p[3].isEmpty || directorText(p[3],max:60) != nil {
        return motion(.advantage,a,b,directorText(p[3],max:60) ?? "")
    }
    if let p=directorMatch(#"^(?:3d|3д|перспектива)\s*:\s*([^|]+)\|([^|]+)\|([^|]+)\|([^|]+)$"#,command),
       let c=directorText(p[1],max:20),let a=directorAmount(p[2].trimmingCharacters(in:.whitespaces),"",zero:true),
       let d=directorText(p[3],max:20),let b=directorAmount(p[4].trimmingCharacters(in:.whitespaces),"",zero:true),a>0 || b>0 {
        return motion(.perspective,String(a),String(b),c,d)
    }
    // Distinguish impossible/unsupported operations from semantic suggestions.
    if directorMatch(#"(?:на ладон|на рук[еау]|тр[её]кинг руки|3d|глобус|реальн[а-я]* карт|маршрут|раздели экран|замени музыку|смени музыку|фонова[яую] музык|удали видео|перепиши исходник|сгенерируй видео)"#,norm) != nil {
        return .help("Уточните запрос. Например: «Карта: Губернский», «Привяжи графику к руке», «Список: ИНФРАСТРУКТУРА | Школа | Парк», «3D: До | 45 | После | 68». Замена музыки, генерация видео и выдуманные маршруты недоступны.")
    }
    if explicitTime {return .help("Время можно указать для конкретного графического шаблона: «Платёж 25000 на 00:05».")}
    var draft=options, changes=[String](), start=now
    // Each settings clause must resolve explicitly. Unknown multi-command input
    // never causes partial application. Semicolon/newline separates commands.
    let clauses=command.split(whereSeparator:{$0==";" || $0=="\n"}).map{String($0).trimmingCharacters(in:.whitespacesAndNewlines)}
    for part in clauses {
        let l=part.lowercased().replacingOccurrences(of:"ё",with:"е")
        if let p=directorMatch(#"^(?:(?:поставь|сделай|замени|измени|напиши|задай)\s+)?(?:заголовок(?:-обложку)?|обложка|обложку|на обложке)\s*:\s*(.+)$"#,part),
           let title=directorText(p[1],max:80) {
            draft.coverTitle=title;draft.coverSeconds=draft.coverSeconds ?? 4;start=0;changes.append("Заголовок: «"+title+"»")
        } else if directorMatch(#"^(?:убери|выключи|удали)\s+(?:заголовок(?:-обложку)?|обложку)[.!]?$"#,l) != nil {
            draft.coverTitle="";start=0;changes.append("Убрать заголовок из начала ролика")
        } else if let p=directorMatch(#"^(?:заголовок|обложку)(?:\s+на)?\s+([34])\s*(?:секунд[ы]?|с)[.!]?$"#,l) {
            guard draft.hasCover else{return .help("Сначала задайте заголовок: «Заголовок: ваш текст».")}
            draft.coverSeconds=Int(p[1]);start=0;changes.append("Заголовок: "+p[1]+" с")
        } else if directorMatch(#"^(?:(?:сделай|выбери|включи|поставь)\s+)?(?:цветокоррекци[яю]\s*:?\s*)?(?:дома с лампой|теплый цвет|теплее|теплее видео|видео теплее|тени теплее|сделай теплее)[.!]?$"#,l) != nil {
            draft.colorGrade="lamp";changes.append("Цвет: «Дома с лампой»")
        } else if directorMatch(#"^(?:(?:сделай|выбери|включи|поставь)\s+)?(?:цветокоррекци[яю]\s*:?\s*)?(?:светлый интерьер|(?:видео\s+)?(?:чуть(?:-чуть)?\s+)?(?:поярче|светлее))[.!]?$"#,l) != nil {
            draft.colorGrade="bright";changes.append("Цвет: «Светлый интерьер»")
        } else if directorMatch(#"^(?:(?:сделай|выбери|включи|поставь)\s+)?(?:цветокоррекци[яю]\s*:?\s*)?(?:мягкий контраст|контрастнее)[.!]?$"#,l) != nil {
            draft.colorGrade="soft";changes.append("Цвет: «Мягкий контраст»")
        } else if directorMatch(#"^(?:убери цветокоррекцию|верни исходный цвет|без цветокоррекции|исходный цвет)[.!]?$"#,l) != nil {
            draft.colorGrade="none";changes.append("Цвет: исходный")
        } else if let p=directorMatch(#"^(?:(?:сделай|выбери|поставь|переключи на)\s+)?(?:субтитры\s*:?\s*)?(обычные|кинематографичные|кинематографические|контрастные|оранжевые)(?:\s+субтитры)?[.!]?$"#,l) {
            guard captionsOnly else{return .help("Три стиля субтитров доступны в режиме «Только субтитры». В обычном монтаже можно выделять слова по речи.")}
            let style=p[1]=="обычные" ? "ordinary":p[1].hasPrefix("кинематограф") ? "cinematic":"lamp"
            draft.captionStyle=style;draft.cinematicCaptions=style=="cinematic"
            if style != "ordinary" {draft.sound=false;draft.enhance=false}
            changes.append("Субтитры: "+(CaptionPreset.all.first{$0.id==style}?.name ?? p[1]))
        } else if directorMatch(#"^(?:текст за ведущим|титры за ведущим|(?:включи|поставь) (?:текст|титры|субтитры) за (?:ведущим|человеком))[.!]?$"#,l) != nil {
            draft.behind=true;changes.append("Разрешить размещение акцентов за ведущим")
        } else if directorMatch(#"^(?:текст спереди|титры спереди|(?:убери|отключи) текст за ведущим|не ставь титры за ведущим)[.!]?$"#,l) != nil {
            draft.behind=false;changes.append("Акценты только перед ведущим")
        } else if directorMatch(#"^(?:убери|отключи|выключи) (?:звук акцентов|звуковые эффекты|саунд-дизайн)[.!]?$"#,l) != nil {
            draft.sound=false;changes.append("Выключить звук акцентов; исходный звук сохраняется")
        } else if directorMatch(#"^(?:включи|добавь) (?:звук акцентов|звуковые эффекты|саунд-дизайн)[.!]?$"#,l) != nil || directorMatch(#"^(?:сделай )?(?:звук акцентов|эффекты) (?:тише|громче)[.!]?$"#,l) != nil {
            guard !(captionsOnly && draft.titleStyle != "ordinary") else{return .help("Этот стиль в режиме «Только субтитры» сохраняет исходный звук без эффектов.")}
            draft.sound=true
            if l.contains("тише") {draft.strength=max(0.05,draft.strength-0.15)}
            if l.contains("громче") {draft.strength=min(1.25,draft.strength+0.15)}
            changes.append("Звук акцентов: вкл., громкость "+String(Int((draft.strength*100).rounded()))+"%")
        } else if let p=directorMatch(#"^(?:громкость (?:звука )?(?:акцентов|эффектов))\s*:?\s*(\d{1,3})\s*%[.!]?$"#,l),let n=Int(p[1]),n<=125 {
            guard !(captionsOnly && draft.titleStyle != "ordinary") else{return .help("Этот стиль сохраняет исходный звук без эффектов.")}
            draft.sound=n>0;draft.strength=Double(n)/100;changes.append("Громкость акцентов: "+String(n)+"%")
        } else {
            if clauses.count>1 || !changes.isEmpty {return .help("Разделите запрос на отдельные понятные команды. Пока ни одна правка не применена.")}
            // Unknown requests must not fall through to a blanket edit.
            if directorMatch(#"^(?:не\s|без\s|оставь\s|сохрани\s)"#,norm) != nil {return .help("Уточните, что именно изменить. Ничего не изменено.")}
            if directorMatch(#"(?:выдел|акцент|важн[а-я]* слов|предлож[аи]|график|вставк|фото|пауз|повтор|сократ|улучш[иь] монтаж|выразительн|динамичнее)"#,norm) != nil &&
                directorMatch(#"(?:цена|цену|плат[её]ж|сравни)\s+[0-9]"#,norm) == nil &&
                directorMatch(#"(?:не\s+удаляй|не\s+вырезай|не\s+сокращай|без\s+пауз|не\s+меняй)"#,norm) == nil {return .semantic}
            return .help("Не распознал конкретную правку. Например: «Сделай светлее», «Заголовок: КВАРТИРА С РЕМОНТОМ», «Платёж 25000», «Выдели важные цифры».")
        }
    }
    guard draft != options else{return .help("Эти настройки уже выбраны.")}
    return .appearance(.init(options:draft,changes:changes,start:start))
}
