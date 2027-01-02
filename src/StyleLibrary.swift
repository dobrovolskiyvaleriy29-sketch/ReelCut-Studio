import SwiftUI

/// Portable, appearance-only record. No paths, prompts, titles, source
/// content, API credentials, timing, project settings, or media identifiers.
struct ReelStyle:Codable,Equatable,Identifiable {
    let id:String
    var name:String
    var captionStyle:String
    var colorGrade:String
    var captionFont:String?
    var accentFont:String?
    var coverSeconds:Int
    var behind:Bool
    var sound:Bool
    var strength:Double
    static let grades=["none","lamp","bright","soft"]
    static let gradeTitles=["none":"Исходный","lamp":"Дома с лампой","bright":"Светлый интерьер","soft":"Мягкий контраст"]
    var valid:Bool {
        !id.isEmpty && id.count<=80 && !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        name.count<=40 && !name.unicodeScalars.contains{$0.value<32} &&
        CaptionPreset.all.contains{$0.id==captionStyle} && Self.grades.contains(colorGrade) &&
        [captionFont,accentFont].compactMap{$0}.allSatisfy{f in CaptionFontChoice.all.contains{$0.id==f}} &&
        [3,4].contains(coverSeconds) && strength.isFinite && (0...1.25).contains(strength)
    }
    static let builtins:[ReelStyle]=[
        .init(id:"builtin-cinema",name:"Кино · тёплый свет",captionStyle:"cinematic",colorGrade:"lamp",captionFont:nil,accentFont:nil,coverSeconds:4,behind:true,sound:false,strength:0.4),
        .init(id:"builtin-contrast",name:"Контраст · интерьер",captionStyle:"lamp",colorGrade:"bright",captionFont:nil,accentFont:"din",coverSeconds:4,behind:false,sound:false,strength:0.4),
        .init(id:"builtin-clean",name:"Чистый набор",captionStyle:"ordinary",colorGrade:"none",captionFont:"helvetica",accentFont:"helvetica",coverSeconds:4,behind:false,sound:false,strength:0.4)
    ]
    static func capture(name:String,options:Options,cinema:Bool)->ReelStyle {
        .init(id:UUID().uuidString,name:String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40)),
              captionStyle:cinema ? "cinematic":options.titleStyle,
              colorGrade:options.grade,captionFont:options.captionFont,accentFont:options.accentFont,
              coverSeconds:options.coverSeconds ?? 4,behind:options.behind,sound:options.sound,strength:options.strength)
    }
    func apply(to options:Options,captionsOnly:Bool,trial:Bool)->Options {
        guard valid else{return options}
        var result=options
        result.colorGrade=colorGrade;result.captionFont=captionFont;result.accentFont=accentFont
        if !trial {
            result.coverSeconds=coverSeconds;result.behind=behind
            if captionsOnly {
                result.captionStyle=captionStyle;result.cinematicCaptions=captionStyle=="cinematic"
                // Keep the no-audio-processing contract for styled captions.
                result.sound=captionStyle=="ordinary" && sound
                if captionStyle != "ordinary" {result.enhance=false}
            } else {result.sound=sound}
            result.strength=strength
        }
        return result
    }
    var gradeName:String{Self.gradeTitles[colorGrade] ?? "Исходный"}
    var subtitleName:String{CaptionPreset.all.first{$0.id==captionStyle}?.name ?? "Обычные"}
}
struct ReelStyleDocument:Codable,Equatable {
    let version:Int
    var styles:[ReelStyle]
    var valid:Bool {version==1 && styles.count<=30 && styles.allSatisfy{$0.valid && !$0.id.hasPrefix("builtin-")} && Set(styles.map(\.id)).count==styles.count && Set(styles.map{$0.name.lowercased()}).count==styles.count}
}
struct StyleLibraryStore {
    let url:URL
    init(url:URL=home.appendingPathComponent("Library/Application Support/ReelCut Studio/StylePresets.json")){self.url=url}
    func load()throws->ReelStyleDocument {
        if !fm.fileExists(atPath:url.path){return .init(version:1,styles:[])}
        let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? 999999)<=256000 else{throw CocoaError(.fileReadCorruptFile)}
        let saved=try JSONDecoder().decode(ReelStyleDocument.self,from:Data(contentsOf:url))
        guard saved.valid else{throw CocoaError(.fileReadCorruptFile)}
        return saved
    }
    func save(_ doc:ReelStyleDocument,expected:ReelStyleDocument)throws {
        guard doc.valid,try load()==expected else{throw CocoaError(.fileWriteUnknown)}
        try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
        try encoder.encode(doc).write(to:url,options:.atomic)
    }
}

struct StyleLibraryPanel:View {
    @ObservedObject var m:Model
    var onClose:()->Void
    @State private var doc=ReelStyleDocument(version:1,styles:[])
    @State private var selected=ReelStyle.builtins.first!.id
    @State private var name=""
    @State private var error=""
    @State private var canWrite=true
    @State private var removeConfirm=false
    private let store=StyleLibraryStore()
    private var all:[ReelStyle]{ReelStyle.builtins+doc.styles}
    private var chosen:ReelStyle?{all.first{$0.id==selected}}
    private var availableName:Bool {
        let value=name.trimmingCharacters(in:.whitespacesAndNewlines)
        return !value.isEmpty && value.count<=40 && !all.contains{$0.name.localizedCaseInsensitiveCompare(value) == .orderedSame} && doc.styles.count<30
    }
    private func sampleStyle(_ p:ReelStyle)->String {
        m.captionsOnly && !m.trialMode ? p.captionStyle:(m.cinemaEnabled ? "cinematic":"ordinary")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("Библиотека стилей").font(.title2.bold())
                    Text("Сохраняйте оформление и используйте его в новых роликах.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть",action:onClose)
            }
            HStack(alignment:.top,spacing:18) {
                ScrollView {
                    VStack(alignment:.leading,spacing:7) {
                        Text("Готовые").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(ReelStyle.builtins){style in row(style)}
                        Text("Мои стили").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top,10)
                        if doc.styles.isEmpty {Text("Сохраните текущие настройки ниже.").font(.caption).foregroundStyle(.secondary).padding(.vertical,8)}
                        ForEach(doc.styles){style in row(style)}
                    }.padding(2)
                }.frame(width:280,height:340)
                Divider()
                if let p=chosen {
                    VStack(alignment:.leading,spacing:10) {
                        Text(p.name).font(.headline)
                        CaptionDemo(style:sampleStyle(p),captionFont:p.captionFont,accentFont:p.accentFont)
                            .frame(width:156,height:194).clipShape(RoundedRectangle(cornerRadius:8))
                            .accessibilityLabel("Предпросмотр титров: "+p.subtitleName)
                        Text(p.gradeName).font(.caption.weight(.medium));swatches(p.colorGrade)
                        Text("Шрифты · цвет · обложка · акценты").font(.caption2).foregroundStyle(.secondary)
                        if m.trialMode {Text("Пробные Reels: только общий цвет и шрифты.").font(.caption).foregroundStyle(.secondary)}
                        else if !m.captionsOnly {Text("Режим монтажа не меняется. Стиль субтитров используется в режиме «Только субтитры».").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            Divider()
            HStack {
                TextField("Название своего стиля",text:$name).textFieldStyle(.roundedBorder)
                Button("Сохранить текущий"){saveCurrent()}.disabled(!canWrite || !availableName || m.busy)
            }
            if !error.isEmpty {Text(error).font(.caption).foregroundStyle(.orange)}
            Text("Текст заголовка, речь, клипы, маршруты и графика остаются в проекте, не входят в стиль.").font(.caption).foregroundStyle(.secondary)
            HStack {
                if let p=chosen,!p.id.hasPrefix("builtin-") {
                    Button("Удалить из библиотеки",role:.destructive){removeConfirm=true}.disabled(!canWrite)
                }
                Spacer()
                Button("Применить стиль") {apply()}.buttonStyle(.borderedProminent)
                    .disabled(chosen==nil || m.busy || m.pending || m.installed)
            }
        }.padding(22).frame(width:635,height:555).onAppear{reload()}
        .alert("Удалить этот сохранённый стиль?",isPresented:$removeConfirm){
            Button("Отмена",role:.cancel){}
            Button("Удалить",role:.destructive){deleteChosen()}
        }message:{Text("Оформление ранее созданных проектов не меняется.")}
    }
    private func row(_ p:ReelStyle)->some View {
        Button {selected=p.id} label:{
            HStack(spacing:9) {
                CaptionDemo(style:sampleStyle(p),captionFont:p.captionFont,accentFont:p.accentFont)
                    .frame(width:40,height:50).clipShape(RoundedRectangle(cornerRadius:5))
                VStack(alignment:.leading,spacing:4) {
                    Text(p.name).font(.callout.weight(.medium)).lineLimit(2)
                    Text(p.gradeName).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if selected==p.id {Image(systemName:"checkmark.circle.fill").foregroundStyle(gold)}
            }.padding(7).frame(maxWidth:.infinity,alignment:.leading)
             .background(selected==p.id ? gold.opacity(0.1):Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:8))
             .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(selected==p.id ? gold.opacity(0.65):studioLine,lineWidth:1))
        }.buttonStyle(.plain).accessibilityValue(selected==p.id ? "Выбрано":"Не выбрано")
    }
    private func swatches(_ grade:String)->some View {
        let hues:[Color] = grade=="lamp" ? [Color(red:0.18,green:0.1,blue:0.07),Color(red:0.62,green:0.35,blue:0.2),Color(red:0.96,green:0.82,blue:0.62)] : grade=="bright" ? [Color(red:0.30,green:0.35,blue:0.36),Color(red:0.7,green:0.74,blue:0.73),Color(red:0.97,green:0.96,blue:0.91)] : grade=="soft" ? [Color(red:0.13,green:0.17,blue:0.18),Color(red:0.56,green:0.60,blue:0.61),Color(red:0.91,green:0.91,blue:0.87)] : [Color(red:0.23,green:0.29,blue:0.31),Color(red:0.53,green:0.56,blue:0.57),Color(red:0.86,green:0.85,blue:0.82)]
        return HStack(spacing:0){ForEach(Array(hues.enumerated()),id:\.offset){_,c in Rectangle().fill(c)}}.frame(width:156,height:19).clipShape(RoundedRectangle(cornerRadius:4))
    }
    private func reload() {
        do {doc=try store.load();canWrite=true;error=""}
        catch {canWrite=false;self.error="Не удалось прочитать сохранённые стили. Файл не перезаписывается."}
    }
    private func saveCurrent() {
        guard canWrite,availableName else{return}
        let style=ReelStyle.capture(name:name,options:m.options,cinema:m.cinemaEnabled)
        guard style.valid else{error="Некорректные настройки стиля.";return}
        var next=doc;next.styles.append(style)
        do {try store.save(next,expected:doc);doc=next;selected=style.id;name="";error=""}
        catch {reload();self.error="Не удалось сохранить. Попробуйте ещё раз."}
    }
    private func deleteChosen() {
        guard canWrite,let p=chosen,!p.id.hasPrefix("builtin-") else{return}
        var next=doc;next.styles.removeAll{$0.id==p.id}
        do {try store.save(next,expected:doc);doc=next;selected=ReelStyle.builtins[0].id;error=""}
        catch {reload();self.error="Не удалось удалить стиль. Файл сохранён."}
    }
    private func apply() {
        guard let p=chosen,!m.busy,!m.pending,!m.installed else{return}
        let next=p.apply(to:m.options,captionsOnly:m.captionsOnly,trial:m.trialMode)
        if next==m.options {error="Это оформление уже выбрано.";return}
        if m.plan != nil,let _=m.job {
            let before=m.assistantState
            let result=m.applyDirectorAppearance(.init(options:next,changes:[p.name],start:0),expected:before)
            guard m.options==next else{error=result;return}
        } else {m.options=next}
        m.status="Выбран стиль: "+p.name;m.saveEdits();onClose()
    }
}
