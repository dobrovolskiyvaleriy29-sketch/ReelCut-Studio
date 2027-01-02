import SwiftUI
import AppKit

struct StockTopic: Identifiable, Equatable {
    let start:Int
    let evidence:String
    let label:String
    var query:String
    var id:String { "\(start)-\(label)" }
}
/// Only safe, curated generic search terms leave the Mac automatically. The transcript,
/// property addresses, names, numbers and IDs are never sent to stock providers.
func stockTopics(rows:[Cue],total:Int)->[StockTopic] {
    let rules:[(String,String,String)] = [
        (#"(кухн|кухон)"#,"Кухня","modern apartment kitchen interior"),
        (#"(гостин|диван)"#,"Гостиная","living room interior"),
        (#"(спальн|кроват)"#,"Спальня","modern bedroom interior"),
        (#"(ванн|сануз|душев)"#,"Санузел","modern bathroom interior"),
        (#"(детск|реб[её]нок|детей|ребят|деток)"#,"Семья и дети","family home children playing"),
        (#"(парков|машиномест|гараж)"#,"Парковка","underground parking garage"),
        (#"(балкон|лоджи|террас)"#,"Балкон","apartment balcony"),
        (#"(панорам|вид из окна|окн[аоуе])"#,"Вид из окна","city view apartment window"),
        (#"(школ|детсад|детский сад|садик)"#,"Образование","school building classroom"),
        (#"(парк|сквер|двор|озелен|прогул)"#,"Двор и благоустройство","urban park landscaped courtyard"),
        (#"(ипотек|кредит|банк|ставк|первоначальн|плат[её]ж)"#,"Ипотека","mortgage home loan papers"),
        (#"(договор|документ|подпис|сделк|нотариус)"#,"Документы","contract papers signing"),
        (#"(ремонт|отделк|строительств|стройк)"#,"Ремонт и стройка","apartment renovation construction"),
        (#"(фасад|жилой комплекс|новостро|корпус|здание|застройщи)"#,"Жилые здания","modern residential apartment building"),
        (#"(планиров|квадрат|площад|потол|высот)"#,"Планировка и пространство","architecture floor plan"),
        (#"(район|локаци|центр города|улиц|транспорт|дорог)"#,"Городская среда","city street urban neighborhood"),
        (#"(мебел|интерьер|дизайн|отделк)"#,"Интерьер","apartment interior furniture"),
        (#"(квартира|квартир[уыае]|жиль[её]|недвижим)"#,"Жильё","apartment building interior"),
        (#"(деньг|финанс|бюджет|эконом|доход|инвест)"#,"Финансы","personal finance calculator"),
        (#"(спорт|трениров|фитнес|зал|кардио)"#,"Спорт","gym fitness workout"),
        (#"(работ|бизнес|предприним|коллег|офис)"#,"Работа и бизнес","business office workspace"),
        (#"(путешеств|самол[её]т|поездк|отдых)"#,"Путешествия","travel landscape"),
        (#"(кофе|ресторан|кафе)"#,"Кафе","coffee cafe interior"),
        (#"(технолог|нейросет|искусственный интеллект|компьютер|программ)"#,"Технологии","computer technology workspace"),
        (#"(автомоб|машин[ауы]|вожд)"#,"Автомобили","car urban street"),
        (#"(природ|гор[ыау]|море|лес)"#,"Природа","natural landscape")
    ]
    var seen=Set<String>(), output:[StockTopic]=[]
    // Prioritize more specific phrases. Keep a little spacing to avoid visual clutter.
    for row in rows where row.start >= 0 && row.start < total-18 {
        if let last=output.last,row.start-last.start<90 {continue}
        let text=row.text.lowercased()
        if let match=rules.first(where:{!seen.contains($0.1) && text.range(of:$0.0,options:.regularExpression) != nil}) {
            seen.insert(match.1)
            output.append(.init(start:row.start,evidence:row.text,label:match.1,query:match.2))
        }
        if output.count>=6 {break}
    }
    return output
}

@MainActor extension Model {
    var stockCredits:[StockCredit] {
        cinemaEffects.compactMap(\.stockCredit).filter{ credit in
            cinemaEffects.contains{$0.stockCredit?.id==credit.id && $0.images.contains(credit.assetPath)}
        }
    }
    func writeStockCredits() throws {
        guard let job else {return}
        let unique=Dictionary(grouping:stockCredits,by:\.id).values.compactMap(\.first).sorted{$0.id<$1.id}
        let file=job.appendingPathComponent("Источники иллюстраций.txt")
        if unique.isEmpty && !fm.fileExists(atPath:file.path) {return}
        let text=unique.isEmpty ? "В проекте нет сетевых иллюстраций." : "Источники иллюстраций ReelCut\nДобавьте эти сведения в описание публикации, если лицензия требует указания авторства.\n\n"+unique.map(\.creditLine).joined(separator:"\n\n")
        try text.write(to:file,atomically:true,encoding:.utf8)
    }
    func insertStock(_ stock:StockImage,topic:StockTopic,data:Data) throws {
        guard let job,cinemaEnabled,!busy,!pending,(plan?.total ?? 0)>18 else {throw CocoaError(.fileWriteNoPermission)}
        var e=makeCinemaEffect(.cards,at:topic.start,text:stock.credit.imageLabel)
        // A generic stock picture is labelled illustrative, never an actual property.
        // Keep the label in front of the presenter so attribution remains readable.
        e.behind=false
        e.start=max(0,min(topic.start,(plan?.total ?? 18)-18))
        e.end=min(e.start+90,plan?.total ?? e.end)
        let dir=job.appendingPathComponent("CinemaAssets",isDirectory:true).appendingPathComponent(e.id,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let file=dir.appendingPathComponent("stock.jpg")
        try data.write(to:file,options:.atomic)
        var credit=stock.credit;credit.assetPath=file.path;e.stockCredit=credit;e.images=[file.path]
        guard commitCinema(e) else {throw CocoaError(.fileWriteUnknown)}
    }
    func copyStockCredits() {
        let lines=Dictionary(grouping:stockCredits,by:\.id).values.compactMap(\.first).sorted{$0.id<$1.id}.map(\.creditLine)
        guard !lines.isEmpty else {return}
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(lines.joined(separator:"\n\n"),forType:.string)
        status="Источники иллюстраций скопированы"
    }
}

struct SmartInsertPanel:View {
    @ObservedObject var m:Model
    let onClose:()->Void
    var initialTopic:StockTopic?=nil
    @AppStorage("smartStockAuto") private var auto=false
    @State private var provider:StockProvider = .both
    @State private var topics:[StockTopic]=[]
    @State private var selected:String?
    @State private var results:[String:[StockImage]]=[:]
    @State private var errors:[String:String]=[:]
    @State private var searched=Set<String>()
    @State private var loading=Set<String>()
    @State private var chosen=Set<String>()
    @State private var importing:String?
    @State private var key=""
    @State private var keyInput=""
    @State private var showSettings=false
    @State private var status=""
    @State private var customText=""
    @State private var showCustom=false
    @State private var task:Task<Void,Never>?
    @State private var insertTask:Task<Void,Never>?
    private let cols=[GridItem(.adaptive(minimum:174,maximum:260),spacing:12)]
    private var current:StockTopic? {topics.first{$0.id==selected}}
    private var selectedResults:[StockImage] {selected.flatMap{results[$0]} ?? []}
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.top) {
                VStack(alignment:.leading,spacing:4) {
                    Text("Умные вставки").font(.title2.bold())
                    Text("Изображения под смысл речи · выбирайте, что показать в кадре").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button{showSettings.toggle()}label:{Label("Источники",systemImage:"slider.horizontal.3")}
                Button(action:onClose){Image(systemName:"xmark.circle.fill").font(.title3)}.buttonStyle(.borderless).keyboardShortcut(.cancelAction).help("Закрыть")
            }
            HStack(spacing:12) {
                Picker("Поиск",selection:$provider){ForEach(StockProvider.allCases){Text($0.rawValue).tag($0)}}.pickerStyle(.segmented).frame(maxWidth:320)
                Spacer()
                Toggle("Автопоиск после разбора",isOn:$auto).toggleStyle(.switch).controlSize(.small)
            }
            HStack(alignment:.top,spacing:6){
                Text("Поиск по общим темам, не всему тексту или видео. Стоковые фото — иллюстрации, не фото конкретного объекта.").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength:6)
                Link("Openverse",destination:URL(string:"https://openverse.org")!).font(.caption)
                Text("·").foregroundStyle(.secondary)
                Link("Pexels",destination:URL(string:"https://www.pexels.com")!).font(.caption)
            }
            if showSettings { settings }
            Divider()
            HStack(alignment:.top,spacing:12) {
                VStack(alignment:.leading,spacing:7) {
                    HStack{Text("Темы речи").font(.headline);Spacer();Button{showCustom.toggle()}label:{Image(systemName:"plus")}.help("Добавить свою тему")}
                    if showCustom {
                        TextField("Например, office workspace",text:$customText).textFieldStyle(.roundedBorder)
                        Button("Добавить тему"){addCustom()}.disabled(customText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                    if topics.isEmpty {Text("Готовых тем нет. Добавьте свою тему и выберите момент на таймлайне.").font(.caption).foregroundStyle(.secondary)}
                    ScrollView {
                        VStack(alignment:.leading,spacing:5) {
                            ForEach(topics) { t in
                                Button {
                                    selected=t.id
                                    if !searched.contains(t.id) && !loading.contains(t.id) {searchOne(t)}
                                } label: {
                                    HStack(alignment:.top,spacing:8) {
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(seconds(t.start)).font(.caption.monospacedDigit()).foregroundStyle(selected==t.id ? gold:.secondary)
                                            Text(t.label).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                                            Text(t.evidence).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                        Spacer(minLength:2)
                                        if loading.contains(t.id){ProgressView().controlSize(.small)}
                                        else if chosen.contains(t.id){Image(systemName:"checkmark.circle.fill").foregroundStyle(.green)}
                                        else if searched.contains(t.id){Text("\(results[t.id]?.count ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)}
                                    }.padding(8).frame(maxWidth:.infinity,alignment:.leading)
                                        .background(selected==t.id ? gold.opacity(0.12):Color.clear,in:RoundedRectangle(cornerRadius:8))
                                }.buttonStyle(.plain).accessibilityLabel("\(seconds(t.start)) \(t.label)")
                            }
                        }
                    }
                    Button{searchAll()}label:{Label("Найти для всех тем",systemImage:"magnifyingglass")}.disabled(topics.isEmpty || !loading.isEmpty).frame(maxWidth:.infinity)
                }.frame(width:195)
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    if let t=current {
                        Text(t.label+" · "+seconds(t.start)).font(.headline)
                        HStack {
                            TextField("Поисковая тема",text:Binding(get:{topics.first{$0.id==t.id}?.query ?? t.query},set:{v in
                                if let i=topics.firstIndex(where:{$0.id==t.id}){topics[i].query=v}
                            })).textFieldStyle(.roundedBorder)
                            Button("Найти"){if let q=current{searchOne(q)}}.disabled(loading.contains(t.id)||t.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        }
                        if provider != .openverse && key.isEmpty {
                            Label("Pexels: добавьте бесплатный API-ключ в «Источники». Пока работает Openverse.",systemImage:"info.circle").font(.caption).foregroundStyle(.secondary)
                        }
                        if let error=errors[t.id],!error.isEmpty {Text(error).font(.caption).foregroundStyle(.orange)}
                        if loading.contains(t.id) && selectedResults.isEmpty {
                            VStack(spacing:9){ProgressView();Text("Ищем иллюстрации…").foregroundStyle(.secondary)}.frame(maxWidth:.infinity,maxHeight:.infinity)
                        } else if selectedResults.isEmpty {
                            VStack(spacing:9){Image(systemName:"photo.on.rectangle.angled").font(.system(size:30)).foregroundStyle(.secondary);Text(searched.contains(t.id) ? "Нет подходящих изображений" :"Выберите поиск").font(.headline);Text("Попробуйте более общий запрос или другой источник.").font(.caption).foregroundStyle(.secondary)}
                                .frame(maxWidth:.infinity,maxHeight:.infinity)
                        } else {
                            ScrollView {
                                LazyVGrid(columns:cols,alignment:.leading,spacing:12) {
                                    ForEach(selectedResults){image in
                                        StockResultTile(image:image,working:importing==image.id,disabled:importing != nil || m.busy || chosen.contains(t.id)) { insert(image,topic:t) }
                                    }
                                }.padding(.trailing,4)
                            }
                        }
                    } else {Text("Выберите тему слева.").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
            Divider()
            HStack {
                Text(status.isEmpty ? "Сверяйте фото и лицензию по ссылке источника. Для CC BY скопируйте авторство в описание Reels." : status).font(.caption).foregroundStyle(status.isEmpty ? .secondary : gold).lineLimit(3)
                Spacer()
                Button("Скопировать авторство"){m.copyStockCredits();status="Авторство скопировано в буфер обмена."}.disabled(m.stockCredits.isEmpty)
                Button("Готово",action:onClose).buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width:880,height:610)
            .task {
                if topics.isEmpty {
                    topics=initialTopic.map{[$0]} ?? stockTopics(rows:m.rows,total:m.plan?.total ?? 0)
                    selected=topics.first?.id
                    key=StockKey.load()
                    if !topics.isEmpty { searchAll() }
                }
            }
            .onDisappear {task?.cancel();insertTask?.cancel()}
            .onChange(of:provider){_,_ in results=[:];searched=[];errors=[:];task?.cancel();loading=[];searchAll()}
    }
    private var settings:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack{
                Text("Openverse").font(.callout.weight(.semibold))
                Link("Сайт",destination:URL(string:"https://openverse.org")!)
                Text("Открытые лицензии · без ключа").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            Text("Поиск создан с использованием Openverse; проект не сертифицирован и не одобрен Openverse. Лицензия проверяется на оригинальной странице.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Pexels").font(.callout.weight(.semibold))
                Link("Получить бесплатный API-ключ",destination:URL(string:"https://www.pexels.com/api/")!)
                Spacer()
                Label(key.isEmpty ? "Не подключён":"Ключ сохранён",systemImage:key.isEmpty ? "key":"checkmark.circle").font(.caption)
            }
            HStack {
                SecureField(key.isEmpty ? "API-ключ Pexels":"Новый ключ (не отображается)",text:$keyInput).textFieldStyle(.roundedBorder)
                Button("Сохранить"){
                    do{try StockKey.save(keyInput);key=StockKey.load();keyInput="";status="Ключ сохранён. Обновите поиск."}
                    catch{status=error.localizedDescription}
                }.disabled(keyInput.isEmpty)
                Button("Удалить ключ"){
                    do{try StockKey.save("");key="";keyInput="";status="Ключ удалён."}catch{status=error.localizedDescription}
                }.disabled(key.isEmpty)
            }
        }.padding(10).background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
    }
    private func addCustom(){
        let q=String(customText.trimmingCharacters(in:.whitespacesAndNewlines).prefix(120))
        guard !q.isEmpty,topics.count<12 else {return}
        let start=max(0,min(m.sampleFrame,(m.plan?.total ?? 0)-18))
        let t=StockTopic(start:start,evidence:"Ручной запрос",label:"Своя тема \(topics.count+1)",query:q)
        topics.append(t);selected=t.id;customText="";showCustom=false
        searchOne(t)
    }
    private func searchOne(_ t:StockTopic) {
        // Serialize searches to keep anonymous rate limits and state consistent.
        guard loading.isEmpty else {status="Дождитесь текущего поиска.";return}
        run([t])
    }
    private func searchAll(){
        guard loading.isEmpty else{return}
        run(topics.filter{!searched.contains($0.id)})
    }
    private func run(_ queue:[StockTopic]){
        guard !queue.isEmpty else{return}
        let source=provider, apiKey=key
        let ids=Set(queue.map(\.id));loading=ids;status=""
        task?.cancel()
        task=Task {
            for topic in queue {
                guard !Task.isCancelled else{return}
                var images:[StockImage]=[], problems:[String]=[]
                if source != .pexels {
                    do {images += try await StockSearch.openverse(topic.query)}
                    catch{problems.append("Openverse: "+error.localizedDescription)}
                }
                if source != .openverse && !apiKey.isEmpty {
                    do {
                        let px=try await StockSearch.pexels(topic.query,key:apiKey)
                        if !images.isEmpty {images=Array(images.prefix(3))+Array(px.prefix(3))}else{images=px}
                    } catch{problems.append("Pexels: "+error.localizedDescription)}
                }
                if source == .pexels && apiKey.isEmpty {problems.append("Нужен API-ключ Pexels.")}
                guard !Task.isCancelled else{return}
                results[topic.id]=Array(images.prefix(6))
                errors[topic.id]=problems.joined(separator:" · ")
                searched.insert(topic.id);loading.remove(topic.id)
            }
        }
    }
    private func insert(_ image:StockImage,topic:StockTopic) {
        guard importing==nil,let project=m.job else{return}
        importing=image.id;status="Загружаю выбранное изображение…"
        insertTask=Task {
            defer {importing=nil}
            do {
                let data=try await StockSearch.imageData(image.original,preview:false)
                guard !Task.isCancelled,m.job==project else{return}
                try m.insertStock(image,topic:topic,data:data)
                chosen.insert(topic.id);status="Вставка добавлена · "+seconds(topic.start)+". Источник сохранён."
            } catch {if !Task.isCancelled{status="Не удалось добавить: "+error.localizedDescription}}
        }
    }
}

private struct StockResultTile:View {
    let image:StockImage
    let working:Bool
    let disabled:Bool
    let action:()->Void
    @State private var thumbnail:NSImage?
    @State private var failed=false
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            ZStack {
                RoundedRectangle(cornerRadius:7).fill(Color.white.opacity(0.065))
                if let thumbnail {
                    Image(nsImage:thumbnail).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if failed {Image(systemName:"photo").foregroundStyle(.secondary)}
                else {ProgressView().controlSize(.small)}
            }.frame(height:108).clipped().clipShape(RoundedRectangle(cornerRadius:7))
            Text(image.credit.title).font(.caption.weight(.semibold)).lineLimit(2).frame(height:34,alignment:.topLeading)
            if let url=URL(string:image.credit.landing) {
                Link(destination:url){Text(image.credit.creator.isEmpty ? image.credit.source : image.credit.creator+" · "+image.credit.source).font(.caption).lineLimit(1)}
            }
            if let url=URL(string:image.credit.licenseURL) {
                Link(image.credit.license,destination:url).font(.caption2)
            }
            Button(working ? "Загрузка…" : "Вставить",action:action).buttonStyle(.bordered).disabled(disabled||failed||thumbnail==nil).frame(maxWidth:.infinity)
        }.padding(8).background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
            .task(id:image.id) {
                do {let data=try await StockSearch.imageData(image.preview,preview:true);guard !Task.isCancelled else{return};thumbnail=NSImage(data:data);failed=thumbnail==nil}
                catch {if !Task.isCancelled{failed=true}}
            }
    }
}
