import Foundation
import SwiftUI
@main struct DirectorChecks {
    @MainActor static func main()throws {
        let o=Options()
        func intent(_ q:String,_ cap:Bool=false,_ trial:Bool=false,_ at:Int=0)->DirectorIntent {directorIntent(q,options:o,captionsOnly:cap,trial:trial,total:360,playhead:at)}
        func appearance(_ q:String,_ cap:Bool=false)->DirectorAppearance {
            guard case .appearance(let p)=intent(q,cap) else{fatalError("Did not recognize appearance: "+q)}
            return p
        }
        func motion(_ q:String,_ at:Int=0)->DirectorMotion {
            guard case .motion(let m)=intent(q,false,false,at) else{fatalError("Did not recognize motion: "+q)}
            return m
        }
        func help(_ q:String,_ cap:Bool=false,_ trial:Bool=false,_ at:Int=0) {
            guard case .help=intent(q,cap,trial,at) else{fatalError("Should reject: "+q)}
        }
        precondition(appearance("Сделай видео чуть-чуть поярче").options.grade=="bright")
        precondition(appearance("Дома с лампой").options.grade=="lamp")
        precondition(appearance("Сделай светлее; Заголовок: ИСКАЛИ ДВУШКУ | КУПИЛИ ТРЁШКУ").changes.count==2)
        precondition(appearance("Заголовок: 68 м²").start==0)
        precondition(appearance("Контрастные субтитры",true).options.titleStyle=="lamp")
        help("Контрастные субтитры");help("Сделай светлее",false,true)
        help("Сделай светлее; Удали видео")
        help("Выдели важные слова и не вырезай паузы")
        help("Поставь надпись на ладони");guard case .realMap=intent("Покажи реальную карту") else{fatalError("real map")}
        help("Сделай светлее на 00:03")
        precondition(appearance("Громкость акцентов 20%").options.strength==0.2)
        precondition(appearance("Убери звук акцентов").options.sound==false)
        precondition(motion("Платёж 25 тысяч на 00:05").frame==150)
        precondition(motion("Платёж 25 000 ₽").a=="25000")
        precondition(motion("Цена 4 250 000, взнос 850 000").b=="850000")
        precondition(motion("Цена 4250000 и первоначальный взнос 0").b=="0")
        precondition(motion("Сравни 45 и 68 м²").template == .compare)
        precondition(motion("Локация: Губернский").a=="Губернский")
        precondition(motion("Графический заголовок: ЕСТЬ | РЕМОНТ").b=="РЕМОНТ")
        precondition(motion("Открой инфографику").template == .infographic)
        precondition(motion("Платёж 25000",120).frame==120)
        help("Платёж 12,5 тысяч");help("Платёж 25000 на 00:13");help("Платёж 25000",false,false,300)
        help("Платёж 25000",true);help("Цена 100, взнос 101")
        guard case .semantic=intent("Выдели важные слова и цифры")else{fatalError("scope")}
        guard case .undo=intent("Отмени последнюю правку")else{fatalError("undo")}
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true),m=Model()
        m.openProject(folder);precondition(m.plan != nil,m.error)
        let before=m.assistantState
        guard case .appearance(let p)=directorIntent("Сделай светлее; Заголовок: ТЕСТ | 25 000 ₽",options:m.options,captionsOnly:m.captionsOnly,trial:false,total:m.editTotal,playhead:0)else{fatalError("project appearance")}
        let status=m.applyDirectorAppearance(p,expected:before)
        precondition(m.options.colorGrade=="bright" && m.options.hasCover && m.assistantCanUndo,status)
        precondition(m.rows==before.rows && m.timeline==before.timeline && m.mediaTracks==before.media)
        let after=m.assistantState
        let reloaded=Model();reloaded.openProject(folder)
        precondition(reloaded.assistantState==after && reloaded.assistantCanUndo)
        _=reloaded.undoAssistant()
        precondition(reloaded.assistantState==before)
        m.options.coverTitle="Новая ручная правка";let notChanged=m.assistantState
        _=m.applyDirectorAppearance(p,expected:before)
        precondition(m.assistantState==notChanged)
        m.options=before.options;m.saveEdits()
        let item=MediaTrackItem(kind:.video,path:CommandLine.arguments[2],start:0,count:120,sourceCount:120,scale:1,volume:0)
        precondition(m.mediaTracks.add(item));m.mediaDidChange()
        precondition(m.recordDirectorInsertion(before:before) && m.assistantCanUndo)
        _=m.undoAssistant();precondition(m.assistantState==before)
        // Prepare a real preview from the confirmed appearance and original speech.
        _=m.applyDirectorAppearance(p,expected:before)
        precondition(m.assistantCanUndo)
        try m.store(0,folder,"sample.json")
        print("PASS: 29 command/guard checks; confirmed option change, stale guard, original tracks and speech, reopen and undo, generated layer undo")
    }
}
