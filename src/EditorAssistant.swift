import SwiftUI
import AVKit

struct AssistantState:Codable,Equatable {
    let rows:[Cue]
    let options:Options
    let timeline:TimelineDocument?
    let media:MediaTracksDocument
}
struct AssistantUndo:Codable {
    let before:AssistantState
    let after:AssistantState
    var mediaChange:Bool?=nil
}

@MainActor extension Model {
    var assistantCanCut:Bool {
        !captionsOnly && !cinemaEnabled && !hasMediaTracks && !mediaTracksInvalid && timeline != nil && !pending && !installed
    }
    var assistantState:AssistantState {.init(rows:rows,options:options,timeline:timeline,media:mediaTracks)}
    var assistantAvailable:[AssistantCandidate] {
        assistantCandidates(rows:rows,total:editTotal,cinema:cinemaEnabled,canCut:assistantCanCut,allowNative:!timelineChanged,existing:cinemaEffects)
    }
    var assistantCanUndo:Bool {
        guard let job,let history=try? read(AssistantUndo.self,job,"assistant-undo.json") else{return false}
        return history.after==assistantState
    }
    private func writeAssistantState(_ state:AssistantState,folder:URL,includeMedia:Bool=false)throws {
        try store(state.rows,folder,"captions.json")
        try store(state.options,folder,"options.json")
        if let timeline=state.timeline {try store(timeline,folder,"timeline.json")}
        // Only an explicitly reviewed new layer can be undone here.
        if includeMedia {try store(state.media,folder,"media-tracks.json")}
    }
    private func setAssistantState(_ state:AssistantState,includeMedia:Bool=false) {
        rows=state.rows;options=state.options;timeline=state.timeline
        if includeMedia {mediaTracks=state.media}
        saveEdits()
    }
    func applyAssistant(_ selected:[AssistantCandidate])->String {
        guard let job,!busy,!pending,!installed,!mediaTracksInvalid else{return "Проект занят или недоступен."}
        let available=assistantAvailable
        let direct=selected.filter{!$0.action.externalPanel}
        guard !direct.isEmpty,direct.allSatisfy({available.contains($0)}) else{return "Лента или речь изменились. Обновите предложения."}
        let before=assistantState
        var nextRows=rows,nextOptions=options,nextTimeline=timeline,count=0
        for p in direct where p.action == .accent {
            guard let i=nextRows.firstIndex(where:{$0.start==p.start && $0.text==p.evidence})else{continue}
            nextRows[i].mark(nextRows[i].selected+p.words);count+=1
        }
        if cinemaEnabled && !timelineChanged {
            var effects=nextOptions.cinema ?? []
            for p in direct where p.action == .metric && p.end<=editTotal && !p.a.isEmpty {
                if effects.contains(where:{abs($0.start-p.start)<60}) {continue}
                effects.append(CinemaEffect(kind:"metric",start:p.start,end:p.end,text:p.a,behind:true));count+=1
            }
            nextOptions.cinema=effects
        }
        var lastStart=Int.max
        for p in direct.filter({$0.action.cut}).sorted(by:{$0.start>$1.start}) {
            guard assistantCanCut,let old=nextTimeline,p.end<=lastStart,
                  let doc=assistantRemove(old,start:p.start,end:p.end) else{continue}
            nextRows=TimelineCaptionAdapter.remap(nextRows,from:old,to:doc)
            nextTimeline=doc;lastStart=p.start;count+=1
        }
        let after=AssistantState(rows:nextRows,options:nextOptions,timeline:nextTimeline,media:mediaTracks)
        guard count>0,after != before else{return "Подходящих правок для применения нет."}
        do {
            try store(AssistantUndo(before:before,after:after),job,"assistant-undo.json")
            do {try writeAssistantState(after,folder:job)}catch{try? writeAssistantState(before,folder:job);throw error}
            setAssistantState(after)
            if before.timeline != after.timeline {timelineDidChange()}
            status="ИИ-монтажёр: применено правок — "+String(count)
            return status
        } catch {return "Не удалось сохранить: "+error.localizedDescription}
    }
    /// An appearance command is a proposed snapshot, never an implicit edit.
    func applyDirectorAppearance(_ plan:DirectorAppearance,expected:AssistantState)->String {
        guard let job,!busy,!pending,!installed,!mediaTracksInvalid,assistantState==expected,
              plan.options != expected.options else{return "Настройки изменились. Отправьте команду ещё раз."}
        let after=AssistantState(rows:rows,options:plan.options,timeline:timeline,media:mediaTracks)
        do {
            // Only the appearance file is changed; no media, rows or timeline.
            try store(AssistantUndo(before:expected,after:after),job,"assistant-undo.json")
            try store(after.options,job,"options.json")
            options=after.options
            status="Чат-режиссёр: настройки применены"
            return status
        }catch {
            try? store(expected.options,job,"options.json")
            return "Не удалось сохранить настройки."
        }
    }
    /// Called only when the user confirms a generated layer / stock insertion.
    /// Keep the actual media asset; undo just removes its reference from the project.
    func recordDirectorInsertion(before:AssistantState)->Bool {
        guard let job,!busy,!pending,!installed,!mediaTracksInvalid else{return false}
        let after=assistantState
        guard before != after,before.rows==after.rows,before.timeline==after.timeline else{return false}
        let visualAdded=after.media.items.count==before.media.items.count+1 &&
            before.media.items.allSatisfy{after.media.items.contains($0)} &&
            before.options==after.options
        var expectedStockOptions=before.options;expectedStockOptions.cinema=after.options.cinema
        let stockAdded=after.options==expectedStockOptions && after.media==before.media &&
            (after.options.cinema ?? []).count==(before.options.cinema ?? []).count+1 &&
            (before.options.cinema ?? []).allSatisfy{(after.options.cinema ?? []).contains($0)}
        guard visualAdded || stockAdded else{return false}
        do {
            try store(AssistantUndo(before:before,after:after,mediaChange:visualAdded),job,"assistant-undo.json")
            return true
        }catch{return false}
    }
    func undoAssistant()->String {
        guard let job,!busy,!pending,!installed,!mediaTracksInvalid,let h=try? read(AssistantUndo.self,job,"assistant-undo.json"),h.after==assistantState else{return "После применения были другие изменения. Отмена недоступна, чтобы их не потерять."}
        do {
            let includeMedia=h.mediaChange==true
            do {try writeAssistantState(h.before,folder:job,includeMedia:includeMedia)}catch{try? writeAssistantState(h.after,folder:job,includeMedia:includeMedia);throw error}
            setAssistantState(h.before,includeMedia:includeMedia)
            if h.before.timeline != h.after.timeline {timelineDidChange()}
            if includeMedia {mediaDidChange()}
            if h.before.options.cinema != h.after.options.cinema {try? writeStockCredits()}
            status="Последний пакет правок отменён";return status
        }catch{return "Не удалось повторно сохранить проект."}
    }
}


// Kept in the editing inspector, alongside the real preview and timeline.
// Message history is project-local, in-memory only, and not sent to a server.
struct DirectorMessage:Identifiable {
    let id=UUID()
    let user:Bool
    let text:String
}
struct DirectorDetail:Identifiable {
    let id=UUID()
    var motion:DirectorMotion?
    var stock:StockTopic?
    var map:DirectorMap?
}
struct EditorAssistantPanel:View {
    @ObservedObject var m:Model
    let onClose:()->Void
    let onMediaAdded:()->Void
    @State private var input=""
    @State private var messages=[DirectorMessage(user:false,text:"Что изменить в ролике? Могу предложить монтаж по речи, настроить оформление и подготовить графику. Сначала покажу, что изменится.")]
    @State private var candidates:[AssistantCandidate]=[]
    @State private var recommended=Set<Int>()
    @State private var selected=Set<Int>()
    @State private var reviewed=Set<Int>()
    @State private var running=false
    @State private var showAll=false
    @State private var appearance:DirectorAppearance?
    @State private var motion:DirectorMotion?
    @State private var mapProposal:DirectorMap?
    @State private var showStyles=false
    @State private var snapshot:AssistantState?
    @State private var panelSnapshot:AssistantState?
    @State private var detail:DirectorDetail?
    @State private var previewPlayer:AVPlayer?
    @State private var previewCandidate:AssistantCandidate?
    @State private var previewTask:Task<Void,Never>?
    @State private var rankTask:Task<Void,Never>?
    @State private var lastFrame:Int?
    @State private var scrollID=UUID()
    private var modelReady:Bool {
        fm.fileExists(atPath:home.appendingPathComponent("Library/Application Support/ReelCut Studio/Models/qwen2.5-1.5b-instruct-q4_k_m.gguf").path) && fm.isExecutableFile(atPath:"/opt/homebrew/bin/llama-completion")
    }
    private var visible:[AssistantCandidate] {showAll ? candidates:candidates.filter{recommended.contains($0.id)}}
    private var direct:[AssistantCandidate] {candidates.filter{selected.contains($0.id) && !$0.action.externalPanel}}
    private var stale:Bool {snapshot != nil && snapshot != m.assistantState}
    private var blocked:Bool {m.busy || m.pending || m.installed || m.mediaTracksInvalid || running}
    private var canApply:Bool {!blocked && !stale && (appearance != nil || !direct.isEmpty)}
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Image(systemName:"sparkles").foregroundStyle(gold)
                VStack(alignment:.leading,spacing:2) {
                    Text("Чат-режиссёр").font(.headline)
                    Text(modelReady ? "На устройстве · Qwen":"На устройстве · команды").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button {stopPreview();onClose()} label:{Image(systemName:"xmark")}.buttonStyle(.plain).help("Вернуться к субтитрам")
            }.padding(.bottom,10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        ForEach(messages){msg in bubble(msg)}
                        if running {
                            HStack(spacing:6){ProgressView().controlSize(.small);Text("Подбираю правки по речи…").font(.caption).foregroundStyle(.secondary)}
                        }
                        if stale {
                            Label("Проект изменился. Отправьте команду повторно.",systemImage:"exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if let plan=appearance {
                            appearanceCard(plan)
                        }
                        if let item=motion {
                            VStack(alignment:.leading,spacing:7) {
                                Label(item.template.title,systemImage:item.template.icon).font(.headline)
                                Text(seconds(item.frame)+" · "+item.template.detail).font(.caption).foregroundStyle(.secondary)
                                if !item.a.isEmpty {Text([item.a,item.b,item.c,item.d].filter{!$0.isEmpty}.joined(separator:" · ")).font(.callout)}
                                Button("Настроить и создать пробу"){openDetail(.init(motion:item))}.buttonStyle(.borderedProminent).disabled(blocked || stale)
                            }.padding(9).frame(maxWidth:.infinity,alignment:.leading).background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
                        }
                        if let map=mapProposal {
                            VStack(alignment:.leading,spacing:7) {
                                Label("Реальная карта",systemImage:"map").font(.headline)
                                Text(seconds(map.frame)+" · "+(map.label.isEmpty ? "Выберите общественное место":map.label)).font(.caption)
                                Text("Проверенные данные OpenStreetMap; импортируйте карту и выберите точку.").font(.caption).foregroundStyle(.secondary)
                                Button("Подготовить карту"){openDetail(.init(map:map))}.buttonStyle(.borderedProminent).disabled(blocked || stale)
                            }.padding(9).frame(maxWidth:.infinity,alignment:.leading).background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
                        }
                        if !candidates.isEmpty {
                            HStack {Text("Правки по речи · \(visible.count)").font(.caption.bold());Spacer();Toggle("Все",isOn:$showAll).toggleStyle(.checkbox).controlSize(.small)}
                            ForEach(visible){card($0)}
                        }
                        if let p=previewCandidate {
                            VStack(alignment:.leading,spacing:7) {
                                Text("Исходный момент · "+seconds(p.start)).font(.caption.bold())
                                if let previewPlayer {VideoPlayer(player:previewPlayer).frame(height:170)}
                                else {ProgressView().frame(height:80)}
                                if p.action.cut {
                                    Button("Прослушал, разрешаю предложить сокращение") {
                                        reviewed.insert(p.id);selected.insert(p.id)
                                    }.font(.caption).disabled(previewPlayer==nil || blocked || stale)
                                }
                                Button("Закрыть просмотр"){stopPreview()}.controlSize(.small)
                            }
                        }
                        Color.clear.frame(height:1).id(scrollID)
                    }.padding(.vertical,12).padding(.trailing,3)
                }.onChange(of:scrollID){_,v in proxy.scrollTo(v,anchor:.bottom)}
            }
            Divider()
            if !messages.isEmpty && !running && appearance==nil && motion==nil && mapProposal==nil && candidates.isEmpty {
                VStack(alignment:.leading,spacing:6) {
                    HStack(spacing:6) {
                        example("Светлее","Сделай видео светлее")
                        example("Акценты","Выдели важные слова и цифры")
                        example("Графика","Предложи графику и фото")
                    }
                    HStack(spacing:6) {
                        example("Паузы","Предложи сокращение пауз и повторов")
                        example("Шаблоны","Открой моушн-графику")
                        example("Команды","Что ты умеешь?")
                    }
                    HStack(spacing:6) {
                        example("Карта","Открой реальную карту")
                        example("Рука","Привяжи графику к руке")
                        example("Стили","Открой библиотеку стилей")
                    }
                }.padding(.top,8)
            }
            if appearance != nil || motion != nil || mapProposal != nil || !candidates.isEmpty {
                HStack(spacing:6) {
                    Button("Сбросить"){clearProposal();append(false,"Предложение отменено. Проект не изменён.")}.disabled(blocked)
                    if canApply {
                        Button {applyPending()} label:{Label(appearance != nil ? "Применить оформление":"Применить (\(direct.count))",systemImage:"checkmark").frame(maxWidth:.infinity)}
                         .buttonStyle(.borderedProminent)
                    } else {Spacer(minLength:0)}
                }.padding(.top,8)
            }
            HStack(spacing:6) {
                Button {undo()} label:{Label("Отменить",systemImage:"arrow.uturn.backward")}.disabled(blocked || !m.assistantCanUndo)
                Button {
                    stopPreview();m.sample(lastFrame ?? min(m.playhead,max(0,m.editTotal-1)))
                } label:{Label("Проба · 5 с",systemImage:"play.rectangle")}.disabled(blocked)
                Spacer(minLength:0)
            }.controlSize(.small).padding(.top,8)
            HStack(alignment:.bottom,spacing:8) {
                TextField("Напишите команду…",text:$input,axis:.vertical).lineLimit(1...3)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Команда чат-режиссёру")
                    .onSubmit {send(input)}
                Button {send(input)} label:{Image(systemName:"arrow.up.circle.fill").font(.title2)}
                    .buttonStyle(.plain).foregroundStyle(gold).help("Отправить запрос")
                    .accessibilityLabel("Отправить запрос")
                    .disabled(blocked || input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(.top,10).disabled(blocked)
            Text("Подтверждайте правки перед применением. Исходники не меняются.").font(.caption2).foregroundStyle(.secondary).padding(.top,6)
        }.padding(12).frame(minWidth:350,maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(studioPanel)
        .sheet(item:$detail,onDismiss:{finishDetail()}){p in
            if let stock=p.stock {
                SmartInsertPanel(m:m,onClose:{detail=nil},initialTopic:stock)
            } else if let map=p.map {
                RealMapPanel(m:m,initialFrame:map.frame,onClose:{detail=nil},initialLabel:map.label)
            } else if let item=p.motion {
                MotionGraphicsPanel(m:m,initialFrame:item.frame,onClose:{detail=nil},initialTemplate:item.template,initialA:item.a,initialB:item.b,initialC:item.c,initialD:item.d)
            }
        }
        .sheet(isPresented:$showStyles){StyleLibraryPanel(m:m,onClose:{showStyles=false})}
        .onDisappear {stopPreview();rankTask?.cancel()}
    }
    private func bubble(_ msg:DirectorMessage)->some View {
        HStack(alignment:.top,spacing:7) {
            if msg.user {Spacer(minLength:26)}
            else {Image(systemName:"sparkles").font(.caption).foregroundStyle(.secondary).frame(width:15).padding(.top,2)}
            Text(msg.text).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                .padding(9).background(msg.user ? gold.opacity(0.13):Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
            if !msg.user {Spacer(minLength:0)}
        }.accessibilityElement(children:.combine)
    }
    private func example(_ label:String,_ command:String)->some View {
        Button(label){send(command)}.controlSize(.small).disabled(blocked).help(command)
    }
    private func appearanceCard(_ plan:DirectorAppearance)->some View {
        VStack(alignment:.leading,spacing:7) {
            Text("Предложенное оформление").font(.caption.bold())
            ForEach(Array(plan.changes.enumerated()),id:\.offset){_,label in
                Label(label,systemImage:"checkmark.circle").font(.callout).foregroundStyle(.primary)
            }
            if plan.options.titleStyle != m.options.titleStyle {
                CaptionDemo(style:plan.options.titleStyle,captionFont:plan.options.captionFont,accentFont:plan.options.accentFont)
                    .frame(width:110,height:126).clipShape(RoundedRectangle(cornerRadius:8))
                    .accessibilityLabel("Пример предложенного стиля")
            }
            Text("До подтверждения ничего не изменится. После применения можно посмотреть фрагмент.").font(.caption).foregroundStyle(.secondary)
        }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(Color.white.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
    }
    private func card(_ p:AssistantCandidate)->some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(alignment:.top,spacing:6) {
                Image(systemName:p.action.icon).foregroundStyle(gold).frame(width:17)
                VStack(alignment:.leading,spacing:3) {
                    Text(seconds(p.start)+" · "+p.title).font(.caption.bold()).fixedSize(horizontal:false,vertical:true)
                    Text("«"+p.evidence+"»").font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    if p.action.cut {Text("Диапазон "+seconds(p.start)+" – "+seconds(p.end)).font(.caption2).foregroundStyle(.orange)}
                }
                Spacer(minLength:0)
                if !p.action.externalPanel {
                    Toggle("Выбрать",isOn:Binding(get:{selected.contains(p.id)},set:{v in if v{selected.insert(p.id)}else{selected.remove(p.id)}}))
                        .labelsHidden().accessibilityLabel("Выбрать "+p.title)
                        .disabled(blocked || stale || (p.action.cut && !reviewed.contains(p.id)))
                }
            }
            HStack(spacing:8) {
                Button {preview(p)} label:{Label("Момент",systemImage:"play.circle")}.controlSize(.small).disabled(blocked || stale)
                if p.action.externalPanel {
                    Button(p.action == .stock ? "Выбрать фото":"Настроить графику") {
                        if p.action == .stock {
                            openDetail(.init(stock:.init(start:p.start,evidence:p.evidence,label:p.label,query:p.a)))
                        } else {
                            let kind:MotionTemplate=p.action == .payment ? .payment:p.action == .compare ? .compare:.location
                            openDetail(.init(motion:.init(template:kind,a:p.a,b:p.b,frame:p.start)))
                        }
                    }.controlSize(.small).disabled(blocked || stale)
                } else if p.action.cut && !reviewed.contains(p.id) {Text("Сначала прослушайте").font(.caption2).foregroundStyle(.secondary)}
                Spacer(minLength:0)
            }
        }.padding(8).background(Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:8))
    }
    private func append(_ user:Bool,_ text:String) {
        messages.append(.init(user:user,text:text))
        if messages.count>24 {messages.removeFirst(messages.count-24)}
        scrollID=UUID()
    }
    private func clearProposal() {
        stopPreview();appearance=nil;motion=nil;mapProposal=nil;snapshot=nil;candidates=[];selected=[];recommended=[];reviewed=[];showAll=false
    }
    private func send(_ raw:String) {
        guard !blocked else{return}
        let q=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !q.isEmpty,q.count<=600 else{append(false,"Введите до 600 символов.");return}
        input="";clearProposal();append(true,q)
        let state=m.assistantState
        switch directorIntent(q,options:m.options,captionsOnly:m.captionsOnly,trial:m.trialMode,total:m.editTotal,playhead:m.playhead) {
        case .appearance(let plan):
            appearance=plan;snapshot=state
            append(false,"Подготовил изменения оформления. Проверьте список.")
        case .motion(let item):
            motion=item;snapshot=state
            append(false,"Подготовил шаблон. Проверьте значения и момент, создайте пробу и добавьте слой на ленту.")
        case .realMap(let map):
            mapProposal=map;snapshot=state
            append(false,"Подготовлю карту подтверждённого места. Откройте панель, выберите данные OpenStreetMap и создайте пробу.")
        case .track:
            if m.hasMediaTracks {onMediaAdded();append(false,"Открыл дополнительные дорожки. Выберите нужный визуальный слой и нажмите «Привязать к руке». Трекинг выполняется локально.")}
            else {append(false,"Сначала добавьте графический, фото- или видеослой. Затем выберите его в дополнительных дорожках и привяжите к руке.")}
        case .styles:
            showStyles=true;append(false,"Выберите готовое оформление или сохраните текущие настройки в библиотеку.")
        case .semantic:
            rank(q,state:state)
        case .help(let response):
            append(false,response)
        case .undo:
            if m.assistantCanUndo {append(false,"Нажмите «Отменить», чтобы вернуть последнюю подтверждённую правку.")}else{append(false,"Нет правки, которую можно безопасно отменить.")}
        }
    }
    private func rank(_ q:String,state:AssistantState) {
        snapshot=state
        candidates=assistantScope(goal:q,candidates:m.assistantAvailable)
        guard !candidates.isEmpty else {
            append(false,m.assistantCanCut ? "Не нашёл подходящих правок в текущей речи. Уточните запрос.":"В этом режиме нет подходящих правок. Вырезание пауз доступно в базовом/динамичном монтаже до добавления слоёв.");return
        }
        let request=AssistantRankRequest(goal:q,candidates:candidates)
        guard modelReady,let script=Bundle.main.resourceURL?.appendingPathComponent("engine/editor_assistant.py"),
              let data=try? JSONEncoder().encode(request) else {
            showAll=true;append(false,"Локальная модель недоступна. Показываю проверяемые варианты, найденные в речи.");return
        }
        running=true
        rankTask=Task {
            let response=await Task.detached(priority:.userInitiated){()->AssistantRankResponse in
                do {
                    let proc=Process(),out=Pipe(),stdin=Pipe()
                    proc.executableURL=URL(fileURLWithPath:"/opt/homebrew/opt/python@3.13/bin/python3.13")
                    proc.arguments=["-E","-s","-B",script.path]
                    proc.environment=["PATH":"/opt/homebrew/bin:/usr/bin:/bin","HOME":home.path,"LANG":"en_US.UTF-8"]
                    proc.standardInput=stdin;proc.standardOutput=out;proc.standardError=FileHandle.nullDevice
                    try proc.run();stdin.fileHandleForWriting.write(data);try stdin.fileHandleForWriting.close()
                    let output=out.fileHandleForReading.readDataToEndOfFile();proc.waitUntilExit()
                    return try JSONDecoder().decode(AssistantRankResponse.self,from:output)
                }catch {return AssistantRankResponse(error:error.localizedDescription)}
            }.value
            guard !Task.isCancelled else{return}
            running=false
            guard m.assistantState==state else{clearProposal();append(false,"Проект изменился во время анализа. Повторите запрос.");return}
            if let ids=response.ids {
                recommended=Set(ids.filter{id in candidates.contains{$0.id==id}})
                showAll=recommended.isEmpty
                append(false,recommended.isEmpty ? "ИИ не выбрал вариантов. Можно вручную проверить найденные моменты.":"Нашёл "+String(recommended.count)+" вариантов. Выберите нужные правки; паузы сначала прослушайте.")
            } else {showAll=true;append(false,"Модель не завершила анализ. Показываю проверяемые варианты из речи.")}
        }
    }
    private func applyPending() {
        guard canApply,let expected=snapshot else{return}
        let label:String
        if let plan=appearance {
            lastFrame=plan.start;label=m.applyDirectorAppearance(plan,expected:expected)
        } else {
            lastFrame=direct.first?.start;label=m.applyAssistant(direct)
        }
        let changed=m.assistantState != expected
        clearProposal();append(false,changed ? label+". Нажмите «Проба · 5 с», чтобы увидеть результат в окне видео.":label)
    }
    private func undo() {
        guard !blocked,m.assistantCanUndo else{return}
        let result=m.undoAssistant();clearProposal();append(false,result)
    }
    private func openDetail(_ d:DirectorDetail) {
        guard !blocked,!stale else{return}
        stopPreview();m.player?.pause();panelSnapshot=m.assistantState;detail=d
    }
    private func finishDetail() {
        guard let before=panelSnapshot else{return}
        panelSnapshot=nil
        if before != m.assistantState {
            let media=before.media != m.mediaTracks
            let tracked=m.recordDirectorInsertion(before:before)
            if media,let added=m.mediaTracks.items.first(where:{!before.media.items.contains($0)}) {lastFrame=added.start}
            else if let added=(m.options.cinema ?? []).first(where:{!(before.options.cinema ?? []).contains($0)}) {lastFrame=added.start}
            else {lastFrame=m.playhead}
            clearProposal()
            if media {onMediaAdded()}
            append(false,tracked ? "Вставка добавлена. Посмотрите её на ленте или запустите пробу; правку можно отменить.":"Вставка сохранена. Посмотрите её на ленте или запустите пробу.")
        }
    }
    private func stopPreview() {previewTask?.cancel();previewTask=nil;previewPlayer?.pause();previewPlayer=nil;previewCandidate=nil}
    private func preview(_ p:AssistantCandidate) {
        stopPreview();m.player?.pause()
        guard let doc=m.timeline,let sources=m.plan?.clips else{return}
        previewCandidate=p
        previewTask=Task {
            do {
                let item=try await StudioPlayback.item(for:doc,sources:sources,media:MediaTracksDocument())
                guard !Task.isCancelled else{return}
                let player=AVPlayer(playerItem:item);previewPlayer=player
                let start=max(0,p.start-(p.action.cut ? 15:0)),end=min(doc.total,p.end+(p.action.cut ? 15:0))
                item.forwardPlaybackEndTime=CMTime(value:Int64(end),timescale:30)
                _=await player.seek(to:CMTime(value:Int64(start),timescale:30),toleranceBefore:.zero,toleranceAfter:.zero)
                if !Task.isCancelled {player.play()}
            }catch {append(false,"Не удалось открыть исходный момент. Проверьте исходники.");stopPreview()}
        }
    }
}
