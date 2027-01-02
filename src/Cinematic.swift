import SwiftUI
import AVKit
import UniformTypeIdentifiers
import ImageIO

/// Timeline positions are absolute post-cut frames, fixed at 30 fps.
/// Store media in the current job rather than depending on the Photos/Downloads folder.
struct CinemaEffect: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var kind: String
    var start: Int
    var end: Int
    var text: String = ""
    var images: [String] = []
    var behind: Bool = true
    var result: String? = nil
    var stockCredit: StockCredit? = nil

    var title: String {
        CinemaKind(rawValue: kind)?.title ?? "Эффект"
    }
    var duration: Int { end - start }
    var ai: Bool { kind == "ai" }
}

enum CinemaKind: String, CaseIterable, Identifiable {
    case phone, cards, facade, map, measurement, metric, flash, whip, wall, ai
    var id: String { rawValue }
    var title: String {
        switch self {
        case .phone: return "Карточка из телефона"
        case .cards: return "Карусель фотографий"
        case .facade: return "Появление здания"
        case .map: return "Карта / локация"
        case .measurement: return "Стрелка замера"
        case .metric: return "Крупная цифра / факт"
        case .flash: return "Световая вспышка"
        case .whip: return "Whip-переход"
        case .wall: return "Раскрытие стены"
        case .ai: return "AI-вставка · HappyWan"
        }
    }
    var glyph: String {
        switch self {
        case .phone: return "iphone"
        case .cards: return "photo.stack"
        case .facade: return "building.2"
        case .map: return "map"
        case .measurement: return "ruler"
        case .metric: return "textformat.size.larger"
        case .flash: return "bolt"
        case .whip: return "wind"
        case .wall: return "rectangle.on.rectangle"
        case .ai: return "wand.and.stars"
        }
    }
    var detail: String {
        switch self {
        case .phone: return "Вертикальное появление фото. Загрузите изображение, которое будет показано."
        case .cards: return "Плавное появление нескольких фото, планировок или рендеров."
        case .facade: return "Постепенно раскрывает официальный рендер здания."
        case .map: return "Показывает вашу настоящую карту. Подпишите только проверенный адрес."
        case .measurement: return "Стрелка и точное значение, указанное вами."
        case .metric: return "Белая типографика и красный акцент; значение берётся из подтверждённой речи."
        case .flash: return "Короткая световая вспышка между планами."
        case .whip: return "Быстрый направленный смаз; заметен на монтажном стыке."
        case .wall: return "Геометрическое раскрытие загруженного фото или официального рендера."
        case .ai: return "Подготовьте 5–10 секунд исходного видео и референсы. Генерацию запускаете отдельно."
        }
    }
    var minimum: Int {
        switch self {
        case .ai: return 150
        case .flash, .whip: return 4
        default: return 18
        }
    }
    var preferred: Int {
        switch self {
        case .flash: return 7
        case .whip: return 12
        case .ai: return 150
        case .cards, .map: return 120
        default: return 75
        }
    }
    var needsImages: Bool {
        [.phone,.cards,.facade,.map,.wall].contains(self)
    }
    var needsText: Bool { [.measurement,.metric,.ai].contains(self) }
    var permitsText: Bool { ![.flash,.whip].contains(self) }
    var permitsImages: Bool { needsImages || self == .ai }
    var permitsBehind: Bool { ![.flash,.whip,.ai].contains(self) }
}

struct CinemaProposal: Identifiable {
    var kind: CinemaKind
    var start: Int
    var text: String
    var evidence: String
    var reason: String
    var id: String { "\(kind.rawValue)-\(start)" }
}

/// Rules propose visual forms, not new property facts. Verbatim recognized text is editable
/// and requires approval. No address, cost, date, or measurement is invented.
func cinemaProposals(rows: [Cue], total: Int) -> [CinemaProposal] {
    let rules: [(CinemaKind,String,String)] = [
        (.measurement, #"(потол|высот|ширин|длин[аыу]|глубин)"#, "Схема замера"),
        (.metric, #"(\d|цен[аыу]|стоимост|миллион|тысяч|рубл|площад|квадрат|квартал|метр|лет|год[ау]?)"#, "Цена, площадь или срок"),
        (.map, #"(локаци|адрес|улиц|район|минут|набережн|центра|располож)"#, "Расположение"),
        (.facade, #"(фасад|корпус|строительств|сдач|здани[ея]|архитектур)"#, "Внешний вид здания"),
        (.cards, #"(интерьер|планиров|кухн|отделк|балкон|двор|фото|изображени)"#, "Фото или планировка")
    ]
    let filled = rows.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var choices: [CinemaProposal] = []
    for cue in filled {
        guard cue.start < total else { continue }
        for (kind,pattern,reason) in rules where cue.text.lowercased().range(of: pattern, options: .regularExpression) != nil {
            // Space visual accents roughly three seconds apart; prefer specificity.
            if let prev = choices.last, cue.start - prev.start < 80 { break }
            if total - cue.start < kind.minimum { continue }
            // Avoid guessing an isolated number from a fragment; show the transcript itself.
            let label = kind.needsText ? cue.text : ""
            choices.append(CinemaProposal(kind:kind, start:cue.start, text:label, evidence:cue.text, reason:reason))
            break
        }
        if choices.count >= 12 { break }
    }
    return choices
}

@MainActor extension Model {
    var cinemaEnabled: Bool { options.cinematic == true && !captionsOnly }
    var cinemaEffects: [CinemaEffect] { options.cinema ?? [] }

    func makeCinemaEffect(_ kind: CinemaKind, at frame: Int, text: String = "") -> CinemaEffect {
        let total = plan?.total ?? 0
        let length = min(total,kind.preferred)
        let start = max(0,min(frame,total-length))
        return CinemaEffect(kind:kind.rawValue,start:start,end:start+length,text:text,
                            behind:kind.permitsBehind)
    }

    private func managedCinemaAsset(_ path: String, _ effect: String) throws -> String {
        guard let job else { throw CocoaError(.fileNoSuchFile) }
        let source = URL(fileURLWithPath:path).standardizedFileURL
        let directory = job.appendingPathComponent("CinemaAssets",isDirectory:true)
        if source.path.hasPrefix(directory.standardizedFileURL.path + "/") {
            guard fm.isReadableFile(atPath:source.path) else { throw CocoaError(.fileReadNoSuchFile) }
            return source.path
        }
        guard fm.isReadableFile(atPath:source.path) else { throw CocoaError(.fileReadNoSuchFile) }
        let destDir=directory.appendingPathComponent(effect,isDirectory:true)
        try fm.createDirectory(at:destDir,withIntermediateDirectories:true)
        let dest=destDir.appendingPathComponent(UUID().uuidString.prefix(8)+"-"+source.lastPathComponent)
        try fm.copyItem(at:source,to:dest)
        return dest.path
    }

    /// Return false on errors, keeping the effect editor open and existing options intact.
    func commitCinema(_ item: CinemaEffect) -> Bool {
        guard cinemaEnabled, !busy else { return false }
        do {
            var e=item
            e.images=try item.images.map{try managedCinemaAsset($0,item.id)}
            if let result=item.result {e.result=try managedCinemaAsset(result,item.id)}
            if var credit=e.stockCredit {
                let source=URL(fileURLWithPath:credit.assetPath).standardizedFileURL.resolvingSymlinksInPath()
                if let i=item.images.firstIndex(where:{URL(fileURLWithPath:$0).standardizedFileURL.resolvingSymlinksInPath()==source}),i<e.images.count {
                    credit.assetPath=e.images[i]; e.stockCredit=credit
                } else {e.stockCredit=nil}
            }
            var current=cinemaEffects
            if let i=current.firstIndex(where:{$0.id==e.id}){current[i]=e}
            else{current.append(e)}
            options.cinema=current.sorted{$0.start != $1.start ? $0.start < $1.start : $0.id < $1.id}
            sampleFrame=e.start
            saveEdits()
            status="Эффект сохранён · "+seconds(e.start)
            error=""
            do {try writeStockCredits()} catch {self.error="Эффект сохранён, но файл авторства не создан: "+error.localizedDescription}
            return true
        } catch {
            self.error="Не удалось скопировать выбранный материал в сборку: "+error.localizedDescription
            return false
        }
    }
    func deleteCinema(_ id: String) {
        options.cinema=cinemaEffects.filter{$0.id != id}
        saveEdits()
        do {try writeStockCredits()} catch {self.error=error.localizedDescription}
    }
    func cinemaDirectory(_ effectID:String) -> URL? {
        job?.appendingPathComponent("AI",isDirectory:true).appendingPathComponent(effectID,isDirectory:true)
    }
    func prepareCinema(_ item: CinemaEffect) {
        guard cinemaEnabled, !busy, item.ai,let job else{return}
        do {
            try store(item.id,job,"cinema-request.json")
            go("cinema-prepare")
        } catch { self.error=error.localizedDescription }
    }
    func openCinemaPacket(_ id: String) {
        if let dir=cinemaDirectory(id),fm.fileExists(atPath:dir.path) {
            NSWorkspace.shared.open(dir)
        } else { error="Сначала подготовьте пакет HappyWan." }
    }
    func openNeuroGenerator() {
        guard let app=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"local.neurogenerator.mac") else {
            error="НейроГенератор не найден. Откройте его вручную и загрузите файлы из папки пакета.";return
        }
        NSWorkspace.shared.openApplication(at:app,configuration:NSWorkspace.OpenConfiguration()) { _, err in
            if let err { DispatchQueue.main.async {self.error="Не удалось открыть НейроГенератор: "+err.localizedDescription} }
        }
    }
}

struct CinemaPlannerPanel: View {
    @ObservedObject var m: Model
    @State private var edit: CinemaEffect?
    @State private var selectedCue: Int = -1
    @State private var showProposals=true
    @State private var showSmart=false
    @State private var showMotion=false
    @State private var showRealMap=false
    @AppStorage("smartStockAuto") private var smartAuto=false
    private var total: Int { m.plan?.total ?? 0 }
    private var proposals: [CinemaProposal] {
        cinemaProposals(rows:m.rows,total:total).filter { p in
            !m.cinemaEffects.contains { $0.kind==p.kind.rawValue && abs($0.start-p.start)<30 }
        }
    }
    private var at: Int {
        selectedCue >= 0 ? selectedCue : min(max(0,m.sampleFrame),max(0,total-1))
    }
    private func new(_ kind:CinemaKind) {
        let text=(kind == .metric || kind == .measurement) ? (m.rows.first(where:{$0.start==selectedCue})?.text ?? "") : ""
        edit=m.makeCinemaEffect(kind,at:at,text:text)
    }
    private var toolbar: some View {
        VStack(alignment:.leading,spacing:9) {
            Text("Режиссура кадра").font(.title2.bold())
            Text("Подберите визуальные акценты к речи. Все эффекты применяются только после сохранения; AI запускается отдельно в НейроГенераторе.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button {m.stockAutoLastJob=m.job;showSmart=true} label:{Label("Умные вставки",systemImage:"photo.on.rectangle.angled")}.buttonStyle(.borderedProminent)
                    .help("Подобрать изображения Openverse и Pexels по общим темам речи")
                Button {showMotion=true} label:{Label("Моушн-графика",systemImage:"sparkles.tv")}.buttonStyle(.bordered).disabled(m.busy || total<90)
                if !m.stockCredits.isEmpty {Button("Авторство"){m.copyStockCredits()}.controlSize(.small)}
                Spacer(minLength:0)
            }
            Button {showRealMap=true} label:{Label("Реальная карта",systemImage:"map")}.buttonStyle(.bordered).disabled(m.busy || m.editTotal<150)
            HStack(spacing:10) {
                Picker("Момент",selection:$selectedCue) {
                    Text("Позиция просмотра · "+seconds(m.sampleFrame)).tag(-1)
                    ForEach(m.rows.indices,id:\.self){ index in
                        let cue=m.rows[index]
                        Text(seconds(cue.start)+" · "+String(cue.text.prefix(44))).tag(cue.start)
                    }
                }.labelsHidden().accessibilityLabel("Момент эффекта").frame(maxWidth:.infinity)
                Menu {
                    Section("Инфографика") {
                        ForEach(CinemaKind.allCases.filter{![.flash,.whip,.wall,.ai].contains($0)}){k in
                            Button{new(k)}label:{Label(k.title,systemImage:k.glyph)}
                        }
                    }
                    Section("Переходы") {
                        ForEach([CinemaKind.flash,.whip,.wall]){k in
                            Button{new(k)}label:{Label(k.title,systemImage:k.glyph)}
                        }
                    }
                    Section("Генеративная вставка") {
                        Button{new(.ai)}label:{Label(CinemaKind.ai.title,systemImage:CinemaKind.ai.glyph)}.disabled(total<150)
                    }
                } label: {Label("Добавить",systemImage:"plus")}.menuStyle(.borderlessButton)
                    .fixedSize()
            }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            toolbar
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        Text("Таймлайн эффектов").font(.headline)
                        Text("\(m.cinemaEffects.count)").monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                    }
                    if m.cinemaEffects.isEmpty {
                        Text("Пока нет эффектов. Выберите реплику выше или возьмите подсказку из речи ниже.")
                            .font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                            .padding(.vertical,9)
                    } else {
                        ForEach(m.cinemaEffects){e in effectRow(e)}
                    }
                    Divider()
                    DisclosureGroup(isExpanded:$showProposals) {
                        if proposals.isEmpty {
                            Text("Новых подсказок нет. Добавьте эффект вручную или уточните распознанный текст во вкладке «Речь».")
                                .font(.callout).foregroundStyle(.secondary).padding(.vertical,7)
                        } else {
                            VStack(alignment:.leading,spacing:10) {
                                Text("Из распознанной речи. Сверьте написание, цифры и фото перед сохранением.").font(.caption).foregroundStyle(.secondary)
                                ForEach(proposals){p in
                                    HStack(alignment:.top,spacing:9) {
                                        Image(systemName:p.kind.glyph).foregroundStyle(gold).frame(width:20).padding(.top,3)
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(seconds(p.start)+" · "+p.reason).font(.callout.bold())
                                            Text("«"+p.evidence+"»").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                        }
                                        Spacer(minLength:4)
                                        Button("Настроить"){
                                            edit=m.makeCinemaEffect(p.kind,at:p.start,text:p.text)
                                        }.controlSize(.small)
                                    }.padding(.vertical,4)
                                }
                            }.padding(.top,8)
                        }
                    }label:{Text("Подсказки из речи").font(.headline)}
                }.padding(.trailing,4)
            }
        }
        .sheet(item:$edit) { e in
            CinemaEffectEditor(m:m,initial:e,total:total){edit=nil}
        }
        .sheet(isPresented:$showSmart){SmartInsertPanel(m:m){showSmart=false}}
        .sheet(isPresented:$showMotion){MotionGraphicsPanel(m:m,initialFrame:at){showMotion=false}}
        .sheet(isPresented:$showRealMap){RealMapPanel(m:m,initialFrame:at,onClose:{showRealMap=false})}
        .task(id:m.job){if smartAuto && m.plan != nil && !m.busy && !m.rows.isEmpty && m.job != m.stockAutoLastJob {m.stockAutoLastJob=m.job;showSmart=true}}
    }

    private func effectRow(_ e:CinemaEffect)->some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(alignment:.center,spacing:9) {
                Image(systemName:CinemaKind(rawValue:e.kind)?.glyph ?? "sparkles")
                    .font(.title3).foregroundStyle(gold).frame(width:25)
                VStack(alignment:.leading,spacing:3) {
                    Text(e.title).font(.callout.bold())
                    Text(seconds(e.start)+" — "+seconds(e.end)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                Button{m.sample(e.start)}label:{Image(systemName:"play.circle")}.help("Проба эффекта · 5 с").accessibilityLabel("Показать фрагмент")
                Button{edit=e}label:{Image(systemName:"slider.horizontal.3")}.help("Настроить эффект").accessibilityLabel("Настроить эффект")
                Button{m.deleteCinema(e.id)}label:{Image(systemName:"xmark.circle")}.help("Убрать эффект с таймлайна").accessibilityLabel("Убрать эффект")
            }
            if !e.text.isEmpty {
                Text(e.text).lineLimit(2).font(.caption).foregroundStyle(.secondary)
            }
            if !e.images.isEmpty {Label("\(e.images.count) изображений",systemImage:"photo").font(.caption).foregroundStyle(.secondary)}
            if e.ai {
                HStack(spacing:6) {
                    if e.result != nil {
                        Label("Видео выбрано",systemImage:"checkmark.circle").font(.caption).foregroundStyle(.green)
                        Spacer(minLength:2)
                        Button("Заменить"){edit=e}.controlSize(.small)
                    } else {
                        Text("Не сгенерировано").font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength:2)
                    }
                }
                HStack(spacing:7) {
                    Button("Подготовить пакет"){m.prepareCinema(e)}
                    if let dir=m.cinemaDirectory(e.id),fm.fileExists(atPath:dir.path) {
                        Button{m.openCinemaPacket(e.id)}label:{Image(systemName:"folder")}.help("Открыть пакет")
                        Button{m.openNeuroGenerator()}label:{Image(systemName:"arrow.up.forward.app")}.help("Открыть НейроГенератор")
                    }
                }.controlSize(.small)
            }
        }.padding(10).background(Color.white.opacity(0.048),in:RoundedRectangle(cornerRadius:10))
    }
}

struct CinemaEffectEditor: View {
    @ObservedObject var m:Model
    let initial:CinemaEffect
    let total:Int
    let onClose:()->Void
    @State private var effect:CinemaEffect
    @State private var localError=""
    @State private var checkingResult=false
    init(m:Model,initial:CinemaEffect,total:Int,onClose:@escaping()->Void){
        self.m=m;self.initial=initial;self.total=total;self.onClose=onClose
        _effect=State(initialValue:initial)
    }
    private var kind: CinemaKind { CinemaKind(rawValue:effect.kind) ?? .metric }
    private var maxLen: Int { min(kind == .ai ? 300 : total,total) }
    private var imageLimit: Int { kind == .ai ? 10 : 8 }
    private var minimum: Int { kind.minimum }
    private var startBinding: Binding<Double> {
        Binding(get:{Double(effect.start)/30},set:{
            let length=effect.duration
            let start=min(max(0,Int(($0*30).rounded())),max(0,total-length))
            if start != effect.start {effect.start=start;effect.end=start+length;clearResult()}
        })
    }
    private var durationBinding: Binding<Double> {
        Binding(get:{Double(effect.duration)/30},set:{
            let duration=max(minimum,min(maxLen,Int(($0*30).rounded())))
            let start=min(effect.start,max(0,total-duration))
            if duration != effect.duration || start != effect.start {effect.start=start;effect.end=start+duration;clearResult()}
        })
    }
    private func clearResult(){if effect.ai {effect.result=nil}}
    private var validation:String? {
        if effect.start<0 || effect.end>total || effect.duration<minimum || effect.duration>maxLen {
            return kind == .ai ? "Выберите 5–10 секунд внутри ролика." : "Выберите допустимый отрезок внутри ролика."
        }
        if kind.needsImages && effect.images.isEmpty {return "Добавьте хотя бы одно реальное изображение."}
        if kind.needsText && effect.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return "Введите текст или инструкцию."}
        let textLimit=kind == .ai ? 2000 : 220
        if effect.text.count>textLimit {return "Текст ограничен \(textLimit) символами."}
        if effect.images.count>imageLimit {return "Добавьте не более \(imageLimit) изображений."}
        if effect.ai {
            let overlaps=m.cinemaEffects.contains{$0.id != effect.id && $0.ai && $0.start<effect.end && effect.start<$0.end}
            if overlaps {return "AI-вставки не должны пересекаться на таймлайне."}
        }
        return nil
    }
    private func pickImages() {
        let p=NSOpenPanel()
        p.allowedContentTypes=[.png,.jpeg]
        p.allowsMultipleSelection=true
        p.canChooseDirectories=false
        p.message="Выберите официальные фотографии, планировки или визуализации в PNG/JPEG."
        guard p.runModal() == .OK else{return}
        localError=""
        var valid:[String]=[]
        for url in p.urls {
            let size=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
            let source=CGImageSourceCreateWithURL(url as CFURL,nil)
            let props=source.flatMap{CGImageSourceCopyPropertiesAtIndex($0,0,nil) as? [CFString:Any]}
            let w=(props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
            let h=(props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
            if size<1 || size>50*1024*1024 || w<=0 || h<=0 || w*h>45_000_000 {
                localError="Пропущены нечитаемые изображения или фото больше 50 МБ / 45 МП."
            } else if !effect.images.contains(url.path) { valid.append(url.path) }
        }
        let selected=Array((effect.images+valid).prefix(imageLimit))
        if selected != effect.images {effect.images=selected;clearResult()}
    }
    private func pickResult() {
        let p=NSOpenPanel()
        p.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie]
        p.allowsMultipleSelection=false
        p.canChooseDirectories=false
        p.message="Выберите готовый фрагмент HappyWan. Оригинальный звук ролика будет сохранён."
        if let dir=m.cinemaDirectory(effect.id),fm.fileExists(atPath:dir.path) {p.directoryURL=dir}
        guard p.runModal() == .OK,let url=p.url else{return}
        localError=""
        checkingResult=true
        let expected=Double(effect.duration)/30
        Task {
            defer { checkingResult=false }
            do {
                let asset=AVURLAsset(url:url)
                let tracks=try await asset.loadTracks(withMediaType:.video)
                guard let track=tracks.first else {throw CocoaError(.fileReadCorruptFile)}
                let duration=try await asset.load(.duration).seconds
                let size=try await track.load(.naturalSize)
                let transform=try await track.load(.preferredTransform)
                let display=CGRect(origin:.zero,size:size).applying(transform)
                let ratio=abs(display.width/display.height)
                guard duration.isFinite && abs(duration-expected)<=0.151 else {
                    localError=String(format:"Длительность %.2f с, требуется %.2f с (допуск 0,15 с).",duration,expected);return
                }
                guard ratio.isFinite && abs(ratio/(9.0/16.0)-1)<=0.025 else {
                    localError="Нужен вертикальный результат 9:16.";return
                }
                // If the user changed duration during validation, require choosing again.
                guard abs(Double(effect.duration)/30-expected)<0.001 else {
                    localError="Тайминг изменился. Выберите результат заново.";return
                }
                effect.result=url.path
            } catch {localError="Не удалось прочитать выбранное видео: "+error.localizedDescription}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:10) {
                Image(systemName:kind.glyph).font(.title2).foregroundStyle(gold)
                Text(kind.title).font(.title2.bold())
                Spacer()
            }
            Text(kind.detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:13) {
                    timingControls
                    if kind.permitsText {
                        VStack(alignment:.leading,spacing:5){
                            Text(kind == .ai ? "Инструкция для HappyWan" : "Подпись в кадре").font(.headline)
                            TextField(kind == .ai ? "Например: плавно показать визуализацию ремонта, сохранив ведущего" : "Текст, только проверенные данные",
                                      text:Binding(get:{effect.text},set:{if $0 != effect.text {effect.text=$0;clearResult()}}),
                                      axis:.vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
                            if kind == .ai {Text("Укажите, что меняется; геометрию объекта, ведущего и камеру нужно сохранить. Результат не загружается автоматически.").font(.caption).foregroundStyle(.secondary)}
                            if kind == .metric {Text("Разделите крупный текст и небольшой красный акцент знаком |, например: 55 м² | площадь.").font(.caption).foregroundStyle(.secondary)}
                        }
                    }
                    if kind.permitsImages {imageControls}
                    if kind.permitsBehind {
                        Toggle("За ведущим (маска силуэта)",isOn:$effect.behind)
                    }
                    if effect.ai {resultControls}
                }.padding(.trailing,4)
            }.frame(maxHeight:415)
            Divider()
            if let warning=validation {Text(warning).font(.caption).foregroundStyle(.secondary)}
            if !localError.isEmpty {Text(localError).font(.caption).foregroundStyle(.orange)}
            HStack {
                Button("Отмена",action:onClose).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Сохранить эффект"){
                    if m.commitCinema(effect) {onClose()}
                    else {localError=m.error.isEmpty ? "Не удалось сохранить эффект.":m.error}
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(validation != nil || checkingResult)
            }
        }.padding(24).frame(width:540)
    }
    private var timingControls:some View {
        VStack(alignment:.leading,spacing:6) {
            Text("Интервал на таймлайне").font(.headline)
            HStack {
                Text("Начало");Spacer()
                TextField("Начало, с",value:startBinding,format:.number.precision(.fractionLength(1)))
                    .textFieldStyle(.roundedBorder).frame(width:88).accessibilityLabel("Начало, секунды")
                Text("с").foregroundStyle(.secondary)
            }
            if total>effect.duration {
                Slider(value:startBinding,in:0...Double(max(1,total-effect.duration))/30,step:1.0/30).accessibilityLabel("Сдвиг эффекта")
            }
            HStack {
                Text("Длительность");Spacer()
                TextField("Длительность, с",value:durationBinding,format:.number.precision(.fractionLength(1...2)))
                    .textFieldStyle(.roundedBorder).frame(width:88).accessibilityLabel("Длительность, секунды")
                Text("с").foregroundStyle(.secondary)
            }
            if maxLen>minimum {
                Slider(value:durationBinding,in:Double(minimum)/30...Double(maxLen)/30,step:1.0/30).accessibilityLabel("Длина эффекта")
            }
            Text(seconds(effect.start)+" → "+seconds(effect.end)).font(.caption.monospacedDigit()).foregroundStyle(gold)
        }
    }
    private var imageControls:some View {
        VStack(alignment:.leading,spacing:7){
            HStack {
                Text(kind == .ai ? "Референсы (необязательно)" : "Изображения").font(.headline)
                Spacer()
                Button{pickImages()}label:{Label("Добавить",systemImage:"plus")}.disabled(effect.images.count>=imageLimit)
            }
            if effect.images.isEmpty {Text("PNG / JPEG. Загрузите реальные материалы; ReelCut не придумывает фото и карты.").font(.caption).foregroundStyle(.secondary)}
            ForEach(Array(effect.images.enumerated()),id:\.offset){i,p in
                HStack(spacing:9){
                    CinemaThumbnail(path:p)
                    Text((p as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).font(.callout).help(p)
                    Spacer(minLength:2)
                    Button{effect.images.remove(at:i);clearResult()}label:{Image(systemName:"xmark.circle")}.buttonStyle(.borderless).accessibilityLabel("Убрать изображение")
                }
            }
        }
    }
    private var resultControls:some View {
        VStack(alignment:.leading,spacing:7) {
            Divider()
            Text("Готовая генерация").font(.headline)
            HStack {
                if let result=effect.result {
                    Label((result as NSString).lastPathComponent,systemImage:"checkmark.circle").lineLimit(1).truncationMode(.middle).foregroundStyle(.green)
                    Button{effect.result=nil}label:{Image(systemName:"xmark.circle")}.buttonStyle(.borderless).help("Отменить выбор генерации")
                } else {Text("Видео ещё не выбрано").foregroundStyle(.secondary)}
                Spacer()
                Button(checkingResult ? "Проверяю…" : "Выбрать MP4…"){pickResult()}.disabled(checkingResult)
            }
            Text("После сохранения подготовьте пакет в списке эффектов. Загрузите его в НейроГенератор, затем выберите результат здесь. При смене тайминга, инструкции или референсов прежний результат снимается.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct CinemaThumbnail: View {
    let path:String
    @State private var thumbnail:NSImage?
    var body:some View {
        Group {
            if let thumbnail {
                Image(nsImage:thumbnail).resizable().aspectRatio(contentMode:.fill).clipped()
            } else {
                Image(systemName:"photo").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(width:42,height:33).clipped().clipShape(RoundedRectangle(cornerRadius:4))
        .task(id:path) {
            thumbnail=nil
            if let source=CGImageSourceCreateWithURL(URL(fileURLWithPath:path) as CFURL,nil),
               let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[
                 kCGImageSourceCreateThumbnailFromImageAlways:true,
                 kCGImageSourceCreateThumbnailWithTransform:true,
                 kCGImageSourceThumbnailMaxPixelSize:120
               ] as CFDictionary) {
                thumbnail=NSImage(cgImage:cg,size:NSZeroSize)
            }
        }
    }
}
