import Foundation
import SwiftUI
@main struct Stage117Checks {
    @MainActor static func main()throws {
        let options=Options()
        func intent(_ s:String,at:Int=0,cap:Bool=false,trial:Bool=false)->DirectorIntent {
            directorIntent(s,options:options,captionsOnly:cap,trial:trial,total:360,playhead:at)
        }
        func motion(_ s:String)->DirectorMotion {
            guard case .motion(let item)=intent(s) else{fatalError("No motion: "+s)}
            return item
        }
        precondition(MotionTemplate.allCases.count==9)
        let split=motion("Список: ИНФРАСТРУКТУРА | Школа | Парк | Магазины")
        precondition(split.template == .split && split.a=="ИНФРАСТРУКТУРА" && split.c=="Парк" && split.d=="Магазины")
        precondition(motion("Список: ВЫБОР | Первый | Второй").d.isEmpty)
        let card=motion("Преимущество: ДВОР | БЕЗ МАШИН | Детская площадка")
        precondition(card.template == .advantage && card.c=="Детская площадка")
        let bars=motion("3D: До | 45 | После | 68")
        precondition(bars.template == .perspective && bars.a=="45" && bars.b=="68" && bars.c=="До" && bars.d=="После")
        guard case .realMap(let map)=intent("Карта: ЖК Губернский на 00:02") else{fatalError("map command")}
        precondition(map.label=="ЖК Губернский" && map.frame==60)
        guard case .help=intent("Карта: ЖК Губернский на 00:10") else{fatalError("out of range map")}
        guard case .help=intent("Карта: Губернский",cap:true) else{fatalError("caption-only map")}
        guard case .track=intent("Привяжи графику к руке") else{fatalError("hand command")}
        guard case .help=intent("Привяжи графику к руке",cap:true) else{fatalError("caption-only hand")}
        guard case .styles=intent("Открой библиотеку стилей") else{fatalError("style command")}
        guard case .help=intent("3D: До | -45 | После | 68") else{fatalError("negative amount")}
        guard case .help=intent("Список: Только заголовок") else{fatalError("missing facts")}
        guard case .help=intent("Сделай глобус и придумай маршрут") else{fatalError("unsupported route")}
        var old=Options()
        old.cinematic=true;old.dynamic=true;old.manual=true;old.zoom=0.23;old.interval=3
        old.coverTitle="PRIVATE PROJECT TITLE";old.coverSeconds=3
        old.trialTitles=["PRIVATE A","PRIVATE B","PRIVATE C"];old.cinema=[CinemaEffect(kind:"metric",start:10,end:30,text:"PRIVATE CAPTION")]
        old.colorGrade="soft";old.behind=false;old.captionFont="georgia"
        old.sound=true;old.strength=0.3
        let captured=ReelStyle.capture(name:"Мой стиль",options:old,cinema:true)
        precondition(captured.valid && captured.captionStyle=="cinematic" && captured.colorGrade=="soft")
        let serialized=String(data:try JSONEncoder().encode(captured),encoding:.utf8)!
        precondition(!serialized.contains("PRIVATE") && !serialized.contains("coverTitle") && !serialized.contains("\"cinema\""))
        let built=ReelStyle.builtins[1]
        let new=built.apply(to:old,captionsOnly:false,trial:false)
        precondition(new.colorGrade=="bright" && new.accentFont=="din" && new.coverSeconds==4)
        precondition(new.coverTitle==old.coverTitle && new.cinematic==old.cinematic && new.dynamic==old.dynamic && new.manual==old.manual && new.zoom==old.zoom && new.interval==old.interval && new.cinema==old.cinema && new.trialTitles==old.trialTitles)
        let caption=built.apply(to:old,captionsOnly:true,trial:false)
        precondition(caption.titleStyle=="lamp" && !caption.sound && caption.coverTitle==old.coverTitle)
        let trial=built.apply(to:old,captionsOnly:true,trial:true)
        precondition(trial.colorGrade=="bright" && trial.coverSeconds==old.coverSeconds && trial.trialTitles==old.trialTitles && trial.sound==old.sound && trial.strength==old.strength && trial.titleStyle==old.titleStyle)
        let file=URL(fileURLWithPath:CommandLine.arguments[1])
        let store=StyleLibraryStore(url:file)
        let empty=try store.load();precondition(empty.styles.isEmpty)
        let doc=ReelStyleDocument(version:1,styles:[captured])
        try store.save(doc,expected:empty);let loaded=try store.load();precondition(loaded==doc)
        do {try store.save(empty,expected:empty);fatalError("stale library accepted")}catch{}
        let corrupt=Data("{broken".utf8);try corrupt.write(to:file)
        do {_=try store.load();fatalError("corrupt library accepted")}catch{}
        do {try store.save(empty,expected:doc);fatalError("overwrote corrupt library")}catch{}
        let persisted=try Data(contentsOf:file);precondition(persisted==corrupt)
        print("PASS: nine graphics templates, map/hand/style commands and bounds, appearance-only storage/reload/stale/corrupt guards")
    }
}
