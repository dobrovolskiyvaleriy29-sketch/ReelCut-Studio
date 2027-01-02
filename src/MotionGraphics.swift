import SwiftUI
import AVKit

enum MotionTemplate:String,CaseIterable,Identifiable {
    case payment,compare,location,headline,price,infographic,split,advantage,perspective
    var id:String {rawValue}
    var title:String {switch self {case .payment:return "Платёж";case .compare:return "Площадь";case .location:return "Локация";case .headline:return "Заголовок";case .price:return "Цена и взнос";case .infographic:return "Инфографика";case .split:return "Сплит-экран";case .advantage:return "Преимущество";case .perspective:return "3D-инфографика"}}
    var icon:String {switch self {case .payment:return "rublesign.circle";case .compare:return "chart.bar.xaxis";case .location:return "mappin.and.ellipse";case .headline:return "textformat.size";case .price:return "banknote";case .infographic:return "chart.bar.fill";case .split:return "rectangle.split.2x1";case .advantage:return "plus.rectangle";case .perspective:return "chart.bar.xaxis.ascending"}}
    var detail:String {switch self {case .payment:return "Анимированный счётчик";case .compare:return "Сравнение двух значений";case .location:return "Схема, не реальная карта";case .headline:return "Акцент двух строк";case .price:return "Стоимость + ПВ";case .infographic:return "Две подписанные шкалы";case .split:return "Видео + список";case .advantage:return "Всплывающая карточка";case .perspective:return "Объёмные столбцы"}}
    var frames:Int {self == .payment ? 90 : 120}
    var fieldA:String {switch self {
        case .payment:return "Платёж, ₽"
        case .compare:return "Первая площадь, м²"
        case .location:return "Название района или места"
        case .headline:return "Основная строка (до 32 символов)"
        case .price:return "Стоимость, ₽"
        case .infographic,.perspective:return "Первое значение"
        case .split:return "Заголовок списка (до 28 символов)"
        case .advantage:return "Категория (до 24 символов)"
    }}
    var fieldB:String? {switch self {
        case .compare:return "Вторая площадь, м²"
        case .headline:return "Акцентная строка (до 32 символов)"
        case .price:return "Первоначальный взнос, ₽ (можно 0)"
        case .infographic,.perspective:return "Второе значение"
        case .split:return "Пункт 1 (до 26 символов)"
        case .advantage:return "Преимущество (до 36 символов)"
        default:return nil
    }}
    var fieldC:String? {switch self {
        case .infographic:return "Подпись первого значения (до 26 символов)"
        case .perspective:return "Подпись первого значения (до 20 символов)"
        case .split:return "Пункт 2 (до 26 символов)"
        case .advantage:return "Пояснение, необязательно (до 60 символов)"
        default:return nil
    }}
    var fieldD:String? {switch self {
        case .infographic:return "Подпись второго значения (до 26 символов)"
        case .perspective:return "Подпись второго значения (до 20 символов)"
        case .split:return "Пункт 3, необязательно (до 26 символов)"
        default:return nil
    }}
}

struct MotionGraphicsPanel:View {
    @ObservedObject var m:Model
    let initialFrame:Int
    let onClose:()->Void
    var initialTemplate:MotionTemplate = .payment
    var initialA:String = ""
    var initialB:String = ""
    var initialC:String = ""
    var initialD:String = ""
    @State private var template:MotionTemplate = .payment
    @State private var a=""
    @State private var b=""
    @State private var c=""
    @State private var d=""
    @State private var frame=0
    @State private var working=false
    @State private var message=""
    @State private var result:URL?
    @State private var rendered:MotionTemplate?
    @State private var player:AVPlayer?
    @State private var committed=false
    private func textOK(_ value:String,_ limit:Int)->Bool {
        let v=value.trimmingCharacters(in:.whitespacesAndNewlines)
        return !v.isEmpty && v.unicodeScalars.count<=limit && !v.unicodeScalars.contains(where:{$0.value<32})
    }
    private func optionalTextOK(_ value:String,_ limit:Int)->Bool {
        value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || textOK(value,limit)
    }
    private func integer(_ value:String,_ maximum:Int,allowZero:Bool=false)->Int? {
        guard !value.isEmpty,value.count<=9,value.utf8.allSatisfy({(48...57).contains($0)}),let n=Int(value),n<=maximum,n>=(allowZero ? 0:1),n != 0 || value=="0" else{return nil}
        return n
    }
    private var valid:Bool {
        switch template {
        case .location:return textOK(a,65)
        case .headline:return textOK(a,32) && textOK(b,32)
        case .payment:return integer(a,99999999) != nil
        case .compare:return integer(a,9999) != nil && integer(b,9999) != nil
        case .price:
            guard let total=integer(a,99999999),let deposit=integer(b,99999999,allowZero:true) else{return false}
            return deposit<=total
        case .infographic:
            return integer(a,999999) != nil && integer(b,999999) != nil && textOK(c,26) && textOK(d,26)
        case .split:
            return textOK(a,28) && textOK(b,26) && textOK(c,26) && optionalTextOK(d,26)
        case .advantage:
            return textOK(a,24) && textOK(b,36) && optionalTextOK(c,60)
        case .perspective:
            guard let first=integer(a,99999999,allowZero:true),let second=integer(b,99999999,allowZero:true) else{return false}
            return max(first,second)>0 && textOK(c,20) && textOK(d,20)
        }
    }
    private var total:Int {m.editTotal}
    private var initial:Int {max(0,min(initialFrame,max(0,total-1)))}
    private var moments:[Int] {Array(Set(m.rows.map(\.start))).sorted().filter{$0>=0 && $0<total && $0 != initial}}
    private func momentLabel(_ t:Int)->String {
        let speech=m.rows.first(where:{$0.start==t})?.text ?? ""
        return seconds(t)+" · "+String(speech.prefix(50))
    }
    private var runtime:Bool {
        let sdk=home.appendingPathComponent("Library/Application Support/ReelCut Studio/HyperFrames-0.10.86/node_modules/.bin/hyperframes")
        return fm.isExecutableFile(atPath:sdk.path) && fm.isExecutableFile(atPath:"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    }
    private func discard() {
        player?.pause();player=nil
        if let result,!committed {
            try? fm.removeItem(at:result)
            try? fm.removeItem(at:result.deletingPathExtension().appendingPathExtension("json"))
        }
        result=nil;rendered=nil
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("Моушн-графика").font(.title2.bold())
                    Text("HyperFrames · локальный слой 1080 × 1920 · без API").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть"){discard();onClose()}.disabled(working)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:3),spacing:8) {
                ForEach(MotionTemplate.allCases) {kind in
                    Button {
                        discard();template=kind;a="";b="";c="";d="";message=""
                    } label:{
                        HStack(spacing:10) {
                            Image(systemName:kind.icon).font(.title2).foregroundStyle(gold).frame(width:30)
                            VStack(alignment:.leading,spacing:3) {
                                Text(kind.title).font(.headline)
                                Text(kind.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }.frame(maxWidth:.infinity,minHeight:37,alignment:.leading).padding(7)
                            .background(RoundedRectangle(cornerRadius:12).fill(kind==template ? gold.opacity(0.12):Color.white.opacity(0.055)))
                            .overlay(RoundedRectangle(cornerRadius:12).stroke(kind==template ? gold : Color.clear,lineWidth:1))
                    }.buttonStyle(.plain).disabled(working)
                }
            }
            HStack(alignment:.top,spacing:18) {
                VStack(alignment:.leading,spacing:11) {
                    ScrollView {
                    VStack(alignment:.leading,spacing:11) {
                    Picker("Начало вставки",selection:$frame) {
                        Text(seconds(initial)+" · текущая позиция").tag(initial)
                        ForEach(moments,id:\.self) {t in
                            Text(momentLabel(t)).tag(t)
                        }
                    }.disabled(working)
                    if let cue=m.rows.first(where:{$0.start==frame}) {
                        Text("Речь: «"+cue.text+"»").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    TextField(template.fieldA,text:$a).textFieldStyle(.roundedBorder).disabled(working)
                    if let placeholder=template.fieldB {TextField(placeholder,text:$b).textFieldStyle(.roundedBorder).disabled(working)}
                    if let placeholder=template.fieldC {TextField(placeholder,text:$c).textFieldStyle(.roundedBorder).disabled(working)}
                    if let placeholder=template.fieldD {TextField(placeholder,text:$d).textFieldStyle(.roundedBorder).disabled(working)}
                    if template == .location {Text("Схема не изображает реальное расположение улиц.").font(.caption).foregroundStyle(.secondary)}
                    else if template == .headline {Text("Два шрифта, контрастная строка, без изменения субтитров.").font(.caption).foregroundStyle(.secondary)}
                    else if template == .price {Text("Укажите фактическую цену и взнос; это не расчёт ипотеки.").font(.caption).foregroundStyle(.secondary)}
                    else if template == .split {Text("Список слева, правая половина остаётся прозрачной. Вводите только фактические пункты.").font(.caption).foregroundStyle(.secondary)}
                    else if template == .advantage {Text("Факт или характеристика из проверенного источника. Без подстановки данных.").font(.caption).foregroundStyle(.secondary)}
                    else if template == .perspective {Text("Сравнивайте значения в одинаковых единицах; при необходимости укажите единицу в подписях.").font(.caption).foregroundStyle(.secondary)}
                    else {Text("Проверьте цифры по исходной речи.").font(.caption).foregroundStyle(.secondary)}
                    Text("Длительность: \(template.frames/30) с · прозрачный MOV · без звука").font(.caption).foregroundStyle(.secondary)
                    if !runtime {Text("Локальный HyperFrames не установлен.").foregroundStyle(.orange)}
                    if !message.isEmpty {Text(message).font(.caption).foregroundStyle(result != nil ? Color.secondary:Color.orange).lineLimit(5)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    if working {ProgressView("Рендерю вставку…").controlSize(.small)}
                    HStack {
                        Button(result == nil ? "Создать пробу":"Пересобрать") {generate()}.buttonStyle(.borderedProminent)
                            .disabled(!valid || !runtime || working || m.busy || m.mediaTracksInvalid || total-frame<template.frames)
                        if result != nil && !working {
                            Button("Добавить на ленту"){insert()}.buttonStyle(.borderedProminent)
                                .disabled(m.busy || rendered != template || !valid || total-frame<template.frames)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).frame(height:340,alignment:.top)
                ZStack {
                    RoundedRectangle(cornerRadius:10).fill(Color.black.opacity(0.6))
                    if let player {VideoPlayer(player:player).clipShape(RoundedRectangle(cornerRadius:10))}
                    else {VStack(spacing:10){Image(systemName:template.icon).font(.largeTitle).foregroundStyle(gold);Text("Проба слоя").font(.caption).foregroundStyle(.secondary)}}
                }.frame(width:191,height:340)
            }
            Text("После добавления слой доступен в «Доп. дорожки»: перемещайте, обрезайте и удаляйте его. Исходное видео не меняется.").font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width:790,height:687)
            .onAppear{frame=max(0,min(initialFrame,max(0,total-1)));template=initialTemplate;a=initialA;b=initialB;c=initialC;d=initialD}
            .onChange(of:a){_,_ in if !working{discard()}}
            .onChange(of:b){_,_ in if !working{discard()}}
            .onChange(of:c){_,_ in if !working{discard()}}
            .onChange(of:d){_,_ in if !working{discard()}}
            .interactiveDismissDisabled(working)
            .onDisappear{if !working{discard()}}
    }
    private func generate(){
        guard !working,!m.busy,valid,let job=m.job,let root=Bundle.main.resourceURL else{return}
        discard()
        let kind=template,first=a,second=b,third=c,fourth=d
        let dir=job.appendingPathComponent("MotionGraphics",isDirectory:true)
        let dest=dir.appendingPathComponent(kind.rawValue+"-"+UUID().uuidString+".mov")
        let script=root.appendingPathComponent("engine/motion_graphics.py")
        m.player?.pause();working=true;m.busy=true;message="";committed=false
        Task {
            let failure=await Task.detached(priority:.userInitiated){()->String? in
                do {
                    let proc=Process();let pipe=Pipe()
                    proc.executableURL=URL(fileURLWithPath:"/opt/homebrew/opt/python@3.13/bin/python3.13")
                    proc.arguments=["-E","-s","-B",script.path,kind.rawValue,first,second,dest.path,third,fourth]
                    proc.environment=["PATH":"/opt/homebrew/bin:/usr/bin:/bin","HOME":home.path,"LANG":"en_US.UTF-8"]
                    proc.standardError=pipe;proc.standardOutput=FileHandle.nullDevice
                    try proc.run();let logs=pipe.fileHandleForReading.readDataToEndOfFile();proc.waitUntilExit()
                    if proc.terminationStatus != 0 {return String(data:logs,encoding:.utf8) ?? "Не удалось выполнить рендер."}
                    return nil
                } catch {return error.localizedDescription}
            }.value
            working=false;m.busy=false
            if let failure {message=failure;return}
            guard m.job == job,fm.fileExists(atPath:dest.path) else{message="Проект изменился.";return}
            result=dest;rendered=kind;message="Проба готова. Прозрачность видна поверх исходного клипа."
            let next=AVPlayer(url:dest);next.isMuted=true;player=next;next.play()
        }
    }
    private func insert() {
        guard let result,let kind=rendered,!m.busy,!m.mediaTracksInvalid,kind==template,frame+kind.frames<=total else{return}
        let item=MediaTrackItem(kind:.video,path:result.path,start:frame,count:kind.frames,sourceCount:kind.frames,scale:1,volume:0)
        guard m.mediaTracks.items.filter({$0.isVisual}).count<16,m.mediaTracks.add(item) else{message="Не удалось добавить слой. Проверьте число дорожек.";return}
        committed=true;m.mediaDidChange();m.seekMedia(frame);onClose()
    }
}
