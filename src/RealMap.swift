import SwiftUI
import AVKit
import AppKit
import UniformTypeIdentifiers

private let realMapFrames = 150
private let realMapCredit = "© OpenStreetMap contributors · https://www.openstreetmap.org/copyright"

struct RealMapPlace: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let lat: Double
    let lon: Double
    let maxWidth: Int
    let kind: String
    let match: String
    var coordinates: String {
        String(format: "%.5f, %.5f", locale: Locale(identifier: "en_US_POSIX"), lat, lon)
    }
}

struct RealMapPOI: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let category: String
    let lat: Double
    let lon: Double
}

struct RealMapInspection: Codable {
    let version: Int
    let sha: String
    let bounds: [Double]
    let declared: Bool
    let date: String
    let candidates: [RealMapPlace]
    let pois: [RealMapPOI]
    let nodeCount: Int
    let wayCount: Int
    let attribution: String
    let copyright: String
}

private struct RealMapError: Error {
    let message: String
}

private func invokeRealMap(_ script: URL, arguments: [String], source: URL, timeout: TimeInterval) -> Result<Data, RealMapError> {
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    do {
        let proc = Process()
        let output = Pipe(), errors = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/opt/python@3.13/bin/python3.13")
        proc.arguments = ["-E", "-s", "-B", script.path] + arguments
        proc.environment = ["PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": home.path, "LANG": "en_US.UTF-8"]
        proc.standardOutput = output
        proc.standardError = errors
        try proc.run()
        let kill = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: kill)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        kill.cancel()
        guard proc.terminationStatus == 0 else {
            let explanation = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(RealMapError(message: explanation?.isEmpty == false ? String(explanation!.suffix(1200)) : "Не удалось обработать карту. Проверьте файл и свободное место."))
        }
        guard data.count <= 262144 else { return .failure(RealMapError(message: "Слишком большой ответ локального обработчика.")) }
        return .success(data)
    } catch { return .failure(RealMapError(message: error.localizedDescription)) }
}

struct RealMapPanel: View {
    @ObservedObject var m: Model
    let initialFrame: Int
    let onClose: () -> Void
    var initialLabel: String = ""

    @State private var query = ""
    @State private var manual = ""
    @State private var source: URL?
    @State private var choosingFile = false
    @State private var inspection: RealMapInspection?
    @State private var selectedID = ""
    @State private var chosenPOI: Set<String> = []
    @State private var verified = false
    @State private var width = 800
    @State private var frame = 0
    @State private var working = false
    @State private var status = ""
    @State private var result: URL?
    @State private var player: AVPlayer?
    @State private var committed = false
    @State private var copied = false

    private var cleanQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selected: RealMapPlace? { inspection?.candidates.first(where: { $0.id == selectedID }) }
    private var total: Int { m.editTotal }
    private var maxStart: Int { max(0, total - realMapFrames) }
    private var validText: Bool {
        (2...70).contains(cleanQuery.unicodeScalars.count) &&
        !cleanQuery.unicodeScalars.contains(where: { $0.value < 32 }) &&
        manual.utf8.count <= 600
    }
    private var runtime: Bool {
        let cli = home.appendingPathComponent("Library/Application Support/ReelCut Studio/HyperFrames-0.10.86/node_modules/.bin/hyperframes")
        return fm.isExecutableFile(atPath: cli.path) &&
            fm.isExecutableFile(atPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    }
    private var canRender: Bool {
        validText && source != nil && selected != nil && verified &&
        (selected?.maxWidth ?? 0) >= width && chosenPOI.count <= 3 &&
        total - frame >= realMapFrames && runtime && !working && !m.busy && !m.mediaTracksInvalid
    }

    private func mapOffset(_ poi: RealMapPOI, from place: RealMapPlace) -> (Double,Double) {
        let rad = Double.pi / 180
        let factor = 6378137 * cos(place.lat * rad)
        let dx = factor * (poi.lon - place.lon) * rad
        let dy = factor * (asinh(tan(place.lat * rad)) - asinh(tan(poi.lat * rad)))
        return (dx * 740 / Double(width), dy * 740 / Double(width))
    }
    private var eligiblePOI: [RealMapPOI] {
        guard let selected, let inspection else { return [] }
        return Array(inspection.pois.filter { p in
            guard p.id != selected.id else { return false }
            let (x,y) = mapOffset(p,from:selected)
            return abs(x) < 340 && abs(y) < 265 && hypot(x,y) > 44
        }.sorted {
            let a = mapOffset($0,from:selected), b = mapOffset($1,from:selected)
            return hypot(a.0,a.1) < hypot(b.0,b.1)
        }.prefix(12))
    }
    private func poiEnabled(_ poi: RealMapPOI) -> Bool {
        if chosenPOI.contains(poi.id) { return true }
        guard chosenPOI.count < 3, let selected else { return false }
        let a = mapOffset(poi,from:selected)
        return !(inspection?.pois ?? []).filter { chosenPOI.contains($0.id) }.contains { p in
            let b = mapOffset(p,from:selected)
            return hypot(a.0-b.0,a.1-b.1) < 31
        }
    }

    private func openSearch() {
        guard validText else { return }
        var c = URLComponents()
        c.scheme = "https"; c.host = "www.openstreetmap.org"; c.path = "/search"
        c.queryItems = [URLQueryItem(name: "query", value: cleanQuery)]
        if let url=c.url { NSWorkspace.shared.open(url) }
    }
    private func openPoint(_ point: RealMapPlace, export: Bool = false) {
        var c = URLComponents()
        c.scheme = "https"; c.host = "www.openstreetmap.org"; c.path = export ? "/export" : "/"
        let lat=String(format:"%.6f",locale:Locale(identifier:"en_US_POSIX"),point.lat)
        let lon=String(format:"%.6f",locale:Locale(identifier:"en_US_POSIX"),point.lon)
        c.queryItems=[URLQueryItem(name:"mlat",value:lat),URLQueryItem(name:"mlon",value:lon)]
        c.fragment="map=17/\(lat)/\(lon)"
        if let url=c.url { NSWorkspace.shared.open(url) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("Реальная карта").font(.title2.bold())
                    Text("OpenStreetMap · 5 с · прозрачный слой 1080 × 1920 · локальный рендер")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть"){discard();onClose()}.disabled(working)
            }
            HStack(alignment:.top,spacing:18) {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        Text("1 · Найдите общественное место").font(.headline)
                        TextField("Название ЖК или публичный адрес",text:$query)
                            .textFieldStyle(.roundedBorder).disabled(working)
                        HStack {
                            Button("Найти на OpenStreetMap"){openSearch()}
                                .disabled(!validText || working)
                            Link("Как экспортировать",
                                 destination:URL(string:"https://wiki.openstreetmap.org/wiki/Export_tab")!)
                                .font(.caption)
                        }
                        Text("В браузере проверьте место. Приблизьте участок вокруг него, нажмите «Экспорт» → «Экспорт» и сохраните .osm. Для маленького участка это бесплатный ручной экспорт. В поиск отправляется только введённое публичное название; видео и проект не отправляются.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Divider()
                        Text("2 · Загрузите географию района").font(.headline)
                        HStack {
                            Button("Импорт .osm / .xml"){choosingFile=true}.disabled(working)
                            if let source { Text(source.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                        }
                        TextField("Необязательно: ссылка OSM с меткой или координаты",text:$manual).textFieldStyle(.roundedBorder).disabled(working)
                        Text("Если название отсутствует в данных, вставьте координаты или ссылку из «Поделиться». Центр карты считается ручной точкой и требует сверки.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Button("Найти в импортированном файле"){inspect()}.buttonStyle(.borderedProminent)
                            .disabled(source == nil || !validText || working || m.busy)
                        if let inspection {
                            Text("Данные: \(inspection.nodeCount) точек · \(inspection.wayCount) линий")
                                .font(.caption).foregroundStyle(.secondary)
                            if !inspection.declared {
                                Text("Границы определены по данным файла. Покрытие может быть неполным.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if !inspection.date.isEmpty {
                                Text("Дата исходных данных: "+inspection.date).font(.caption).foregroundStyle(.secondary)
                            }
                            if inspection.candidates.isEmpty {
                                Text("Совпадающих названий нет. Проверьте название, экспортируйте нужный участок либо укажите подтверждённую точку.")
                                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                            } else {
                                Text("3 · Выберите и подтвердите точку").font(.headline)
                                Picker("Объект",selection:$selectedID) {
                                    Text("Выберите результат…").tag("")
                                    ForEach(inspection.candidates){ p in
                                        Text(p.title+" · "+p.coordinates+(p.match=="partial" ? " (похожее)":p.match=="manual" ? " (вручную)":"")).tag(p.id)
                                    }
                                }.disabled(working)
                            }
                            if let selected {
                                Text(selected.detail+" · "+selected.coordinates).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                HStack {
                                    Button("Сверить точку"){openPoint(selected)}.disabled(working)
                                    Button("Экспорт участка"){openPoint(selected,export:true)}.disabled(working)
                                }
                                Picker("Ширина охвата",selection:$width) {
                                    ForEach([400,800,1200],id:\.self){w in Text("\(w) м").tag(w)}
                                }.pickerStyle(.segmented).disabled(working)
                                if selected.maxWidth < width {
                                    Text("Участок слишком узкий для охвата. Уменьшите охват или экспортируйте более широкую область.")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                                if !eligiblePOI.isEmpty {
                                    Text("Дополнительно на карте (до 3)").font(.headline)
                                    Text("Точки только из импортированных данных: инфраструктура может измениться. Никаких расчётов маршрута.")
                                        .font(.caption).foregroundStyle(.secondary)
                                    ForEach(eligiblePOI) { poi in
                                        Toggle(isOn:Binding(get:{chosenPOI.contains(poi.id)},set:{yes in
                                            if yes && poiEnabled(poi) { chosenPOI.insert(poi.id) }
                                            else if !yes { chosenPOI.remove(poi.id) }
                                        })) { Text(poi.category+" · "+poi.title).font(.caption) }
                                            .disabled(working || !poiEnabled(poi))
                                    }
                                }
                                Toggle("Я сверил точку на карте и выбранные объекты",isOn:$verified).disabled(working)
                            }
                        }
                        Divider()
                        Text("4 · Момент и проба").font(.headline)
                        if total>=realMapFrames {
                            Slider(value:Binding(get:{Double(frame)},set:{frame=Int($0.rounded())}),in:0...Double(max(1,maxStart)),step:1)
                                .disabled(working || maxStart==0)
                            HStack {
                                Text(seconds(frame)+" · начало вставки").font(.caption.monospacedDigit())
                                Spacer()
                                Button("Текущая позиция"){frame=max(0,min(initialFrame,maxStart))}.disabled(working)
                            }
                        } else {
                            Text("Нужно не менее 5 секунд на основной ленте.").font(.caption).foregroundStyle(.orange)
                        }
                        if !runtime {Text("Локальные HyperFrames / Chrome не найдены.").font(.caption).foregroundStyle(.orange)}
                        if working { ProgressView("Обрабатываю карту локально…").controlSize(.small) }
                        if !status.isEmpty {
                            Text(status).font(.caption).foregroundStyle(result != nil ? Color.secondary:Color.orange).fixedSize(horizontal:false,vertical:true)
                        }
                        HStack {
                            Button(result==nil ? "Создать пробу":"Пересобрать"){generate()}.buttonStyle(.borderedProminent).disabled(!canRender)
                            if result != nil {
                                Button("Добавить на ленту"){insert()}.buttonStyle(.borderedProminent)
                                    .disabled(!canRender || total-frame<realMapFrames)
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,8)
                }.frame(maxWidth:.infinity,alignment:.topLeading)
                VStack(alignment:.leading,spacing:12) {
                    ZStack {
                        RoundedRectangle(cornerRadius:12).fill(Color.black.opacity(0.55))
                        if let player {VideoPlayer(player:player).clipShape(RoundedRectangle(cornerRadius:12))}
                        else {VStack(spacing:12){
                            Image(systemName:"map.fill").font(.largeTitle).foregroundStyle(gold)
                            Text("Проба карты").font(.headline)
                            Text("Точка, реальные улицы, масштаб и выбранные объекты.").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal,24)
                        }}
                    }.frame(width:234,height:416)
                    Text("Источник: OpenStreetMap · ODbL").font(.caption.bold())
                    Link("© OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!).font(.caption)
                    Text("Подпись уже встроена в видеослой. Оставьте её читаемой, добавьте ссылку в описание ролика. Карта для обзора, не для навигации.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Button(copied ? "Скопировано":"Скопировать подпись для описания"){
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(realMapCredit,forType:.string)
                        copied=true
                    }.font(.caption)
                    Spacer()
                }.frame(width:234,alignment:.topLeading)
            }
            Divider()
            Text("Исходный ролик не изменяется. Карта добавляется как отдельная видеодорожка, без звука.")}
        .padding(22).frame(width:860,height:710)
        .fileImporter(isPresented:$choosingFile,allowedContentTypes:[UTType(filenameExtension:"osm") ?? .xml,.xml],allowsMultipleSelection:false){ response in
            switch response {
            case .success(let files):
                source=files.first
                clearInspection()
            case .failure(let e):status=e.localizedDescription
            }
        }
        .onAppear{query=initialLabel;frame=max(0,min(initialFrame,maxStart))}
        .onChange(of:query){_,_ in if !working{clearInspection()}}
        .onChange(of:manual){_,_ in if !working{clearInspection()}}
        .onChange(of:selectedID){_,_ in if !working{
            discard()
            verified=false;chosenPOI=[]
            if let selected,let best=[800,400,1200].first(where:{$0 <= selected.maxWidth}){width=best}
        }}
        .onChange(of:width){_,_ in if !working{discard();chosenPOI=[];verified=false}}
        .onChange(of:chosenPOI){_,_ in if !working{discard();verified=false}}
        .onChange(of:verified){_,yes in if !yes && !working{discard()}}
        .interactiveDismissDisabled(working)
        .onDisappear{if !working{discard()}}
    }

    private func discard() {
        player?.pause();player=nil
        if let result,!committed{
            try? fm.removeItem(at:result)
            try? fm.removeItem(at:result.deletingPathExtension().appendingPathExtension("json"))
        }
        result=nil
    }
    private func clearInspection(){
        discard();inspection=nil;selectedID="";chosenPOI=[];verified=false;status=""
    }
    private func inspect(){
        guard let source,validText,!working,let root=Bundle.main.resourceURL else{return}
        clearInspection()
        let script=root.appendingPathComponent("engine/real_map.py")
        let args=["inspect",source.path,cleanQuery,manual]
        working=true
        Task {
            let response=await Task.detached(priority:.userInitiated){invokeRealMap(script,arguments:args,source:source,timeout:30)}.value
            working=false
            switch response {
            case .failure(let failure):status=failure.message
            case .success(let data):
                do {
                    let value=try JSONDecoder().decode(RealMapInspection.self,from:data)
                    guard value.version==1,value.candidates.count<=13,value.pois.count<=90,value.sha.count==64 else{status="Недопустимый ответ локального обработчика.";return}
                    inspection=value
                    if value.candidates.isEmpty {status="Совпадений нет."}
                } catch{status="Не удалось прочитать результаты проверки."}
            }
        }
    }
    private func generate(){
        guard canRender, let source,let inspection,let selected,let job=m.job,let root=Bundle.main.resourceURL else{return}
        discard();committed=false
        let sorted=eligiblePOI.filter{chosenPOI.contains($0.id)}.map(\.id)
        guard sorted.count==chosenPOI.count,
            let encoded=try? JSONEncoder().encode(sorted),let pois=String(data:encoded,encoding:.utf8) else{status="Проверьте выбранные объекты.";return}
        let dest=job.appendingPathComponent("RealMaps",isDirectory:true).appendingPathComponent("map-"+UUID().uuidString+".mov")
        let script=root.appendingPathComponent("engine/real_map.py")
        let args=["render",source.path,inspection.sha,cleanQuery,manual,selected.id,String(width),pois,dest.path]
        working=true;m.busy=true;status="";m.player?.pause()
        Task {
            let response=await Task.detached(priority:.userInitiated){invokeRealMap(script,arguments:args,source:source,timeout:165)}.value
            working=false;m.busy=false
            switch response {
            case .failure(let failure):status=failure.message
            case .success:
                guard job==m.job,fm.fileExists(atPath:dest.path) else{
                    try? fm.removeItem(at:dest)
                    try? fm.removeItem(at:dest.deletingPathExtension().appendingPathExtension("json"))
                    status="Проект изменился.";return
                }
                result=dest;status="Проба готова: реальные географические данные, без маршрута."
                let p=AVPlayer(url:dest);p.isMuted=true;player=p;p.play()
            }
        }
    }
    private func insert(){
        guard let result,canRender,frame+realMapFrames<=total else{return}
        // Do not exceed the renderer's overlap budget for video layers.
        let overlapping=m.mediaTracks.items.filter{$0.kind == .video && $0.start<frame+realMapFrames && $0.end>frame}
        let times=[frame]+overlapping.flatMap{[$0.start,$0.end]}.filter{$0>=frame && $0<frame+realMapFrames}
        guard m.mediaTracks.items.filter({$0.isVisual}).count<16,
              !times.contains(where:{t in overlapping.filter{$0.start<=t && t<$0.end}.count>=4})
        else{status="Слишком много визуальных слоёв одновременно.";return}
        let item=MediaTrackItem(kind:.video,path:result.path,start:frame,count:realMapFrames,sourceCount:realMapFrames,scale:1,volume:0)
        guard m.mediaTracks.add(item) else{status="Не удалось добавить дорожку.";return}
        committed=true;m.mediaDidChange();m.seekMedia(frame);onClose()
    }
}
