import Foundation
import AppKit
@main struct AssistantChecks {
    @MainActor static func main()throws {
        func cue(_ s:String,_ a:Int,_ b:Int)->Cue {
            let n=s.split(separator:" ").count
            return Cue(text:s,start:a,end:b,times:(0..<n).map{a+(b-a)*$0/max(1,n)},accent:0,position:"auto",uncertain:false)
        }
        let payment=assistantCandidates(rows:[cue("Платёж двадцать пять тысяч",0,60)],total:180,cinema:true,canCut:false,allowNative:true)
        precondition(payment.contains{$0.action == .payment && $0.a=="25000"})
        let decimal=assistantCandidates(rows:[cue("Платёж 12,5 тысяч",0,50)],total:180,cinema:true,canCut:false,allowNative:true)
        precondition(!decimal.contains{$0.action == .payment})
        let area=assistantCandidates(rows:[cue("45 м² и 68 м²",0,60)],total:180,cinema:true,canCut:false,allowNative:true)
        precondition(area.contains{$0.action == .compare && $0.a=="45" && $0.b=="68"})
        let rows=[cue("Платёж 25 тысяч рублей",0,30),cue("Новая кухня с ремонтом",60,90),cue("Новая кухня с ремонтом",105,140)]
        let cuts=assistantCandidates(rows:rows,total:180,cinema:false,canCut:true,allowNative:false)
        precondition(cuts.contains{$0.action == .pause} && cuts.contains{$0.action == .repeatPhrase})
        precondition(assistantScope(goal:"Убери паузы и повторы",candidates:cuts).allSatisfy{$0.action.cut})
        let d=TimelineDocument(counts:[90,90])
        let r=assistantRemove(d,start:75,end:105)!
        precondition(r.total==150 && r.valid(counts:[90,90]) && r.clips[0].count==75 && r.clips[1].start==15)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true),m=Model()
        m.openProject(folder)
        precondition(m.assistantCanCut,m.error)
        let before=m.assistantState
        let accepted=m.assistantAvailable.filter{$0.action == .accent || $0.action.cut}
        precondition(!accepted.isEmpty)
        let label=m.applyAssistant(accepted)
        precondition(m.editTotal<before.timeline!.total && m.assistantCanUndo,label)
        let after=m.assistantState
        let reloaded=Model();reloaded.openProject(folder)
        precondition(reloaded.assistantState==after && reloaded.assistantCanUndo)
        _=reloaded.undoAssistant();precondition(reloaded.assistantState==before)
        print("PASS: payment, decimals, comparison, scopes, clipping, apply, reopen and undo")
        let request=AssistantRankRequest(goal:"Предложи графику и фото для речи",candidates:assistantCandidates(rows:[cue("Платёж 25 тысяч рублей",0,40),cue("Кухня с ремонтом",100,130),cue("45 м² и 68 м²",180,220)],total:350,cinema:true,canCut:false,allowNative:true))
        let output=URL(fileURLWithPath:CommandLine.arguments[2]);try JSONEncoder().encode(request).write(to:output)
    }
}
