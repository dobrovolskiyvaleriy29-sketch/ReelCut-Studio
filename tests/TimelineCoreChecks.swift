import Foundation

@main struct TimelineCoreChecks {
    static func main() throws {
        let sources = [
            TimelineSourceClip(path:"example-a.mov",start:3.2,n:90,at:0),
            TimelineSourceClip(path:"example-b.mov",start:0.5,n:60,at:90,z:1)
        ]
        let original=TimelineDocument(sources:sources)
        precondition(original.valid(for:sources) && original.total==150 && !original.isModified)
        var timeline=original
        let right=timeline.split("source-0",at:35)!
        precondition(timeline.clips.map(\.count)==[35,55,60])
        precondition(timeline.position(of:timeline.clips[1])==35)
        precondition(timeline.clip(at:35)?.id==right)
        precondition(timeline.trim(right,left:5,right:10))
        precondition(timeline.total==135)
        precondition(timeline.move("source-1",by:-1))
        precondition(timeline.clips.map(\.source)==[0,1,0])
        precondition(timeline.delete("source-0"))
        precondition(timeline.total==100 && timeline.valid(for:sources))
        precondition(timeline.mapping(from:original)==[
            .init(oldStart:90,newStart:0,count:60),
            .init(oldStart:40,newStart:60,count:40)
        ])
        let data=try JSONEncoder().encode(timeline)
        let json=try JSONSerialization.jsonObject(with:data) as! [String:Any]
        precondition(json["timescale"] as? Int==30 && json["version"] as? Int==1)
        precondition(!String(decoding:data,as:UTF8.self).contains("example-a.mov"))
        let copy=try JSONDecoder().decode(TimelineDocument.self,from:data)
        precondition(copy==timeline && copy.isModified)
        precondition(!copy.valid(counts:[89,60]))
        var invalid=copy
        invalid.clips.append(invalid.clips[0])
        precondition(!invalid.valid(for:sources))
        var one=TimelineDocument(counts:[4])
        precondition(!one.delete("source-0") && !one.trim("source-0",left:4,right:0))
        one.timingEdited=true
        precondition(one.isModified && !one.videoEdited)
        print("TimelineCore checks passed: portable JSON, source validation, split, trim, reorder, removal, interval map.")
    }
}
