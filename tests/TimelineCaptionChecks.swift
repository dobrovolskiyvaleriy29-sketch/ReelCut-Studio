import Foundation

@main struct TimelineCaptionChecks {
    static func main() {
        let base=TimelineDocument(counts:[90,60])
        var docs=base
        let rows=[
            Cue(text:"Первая фраза здесь",start:5,end:40,times:[5,15,25],accent:2,position:"auto",uncertain:false),
            Cue(text:"Следующий клип",start:95,end:125,times:[95,110],accent:2,position:"front",uncertain:false)
        ]
        let right=docs.split("source-0",at:20)!
        precondition(TimelineCaptionAdapter.remap(rows,from:base,to:docs)==rows)
        precondition(docs.delete("source-0"))
        precondition(docs.move("source-1",by:-1))
        precondition(docs.trim(right,left:0,right:4))
        let edited=TimelineCaptionAdapter.remap(rows,from:base,to:docs)
        precondition(edited.count==2)
        precondition(edited[0].text=="Следующий клип" && edited[0].start==5 && edited[0].end==35 && edited[0].selected==[2])
        precondition(edited[1].text=="здесь" && edited[1].start==65 && edited[1].end==80 && edited[1].selected.isEmpty)
        let timed=TimelineCaptionAdapter.retime(rows[1],start:10,end:26)
        precondition(timed.start==10 && timed.end==26 && timed.times==[10,18] && timed.selected==[2])
        print("Timeline caption adapter checks passed: split preserves cues, cut/reorder moves words, retime scales times.")
    }
}
