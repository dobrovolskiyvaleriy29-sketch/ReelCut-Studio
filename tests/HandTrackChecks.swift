import Foundation
@main struct HandTrackChecks {
    static func main()throws {
        let key=String(repeating:"a",count:64)
        let t=HandTrackBinding(baseKey:key,start:60,count:12,points:[
            .init(frame:0,x:0.2,y:0.4),.init(frame:3,x:0.35,y:0.5),.init(frame:6,x:0.5,y:0.6)
        ])
        var i=MediaTrackItem(id:"x",kind:.image,path:"/tmp/overlay.png",start:60,count:12,sourceCount:1,x:0.2,y:0.3,handTrack:t)
        precondition(i.valid())
        let at=t.position(frame:64,x:i.x,y:i.y)!
        precondition(abs(at.x-0.4)<0.0001 && abs(at.y-0.433333333)<0.0001)
        precondition(t.position(frame:66,x:i.x,y:i.y) != nil && t.position(frame:67,x:i.x,y:i.y)==nil)
        let old=MediaTracksDocument(items:[i]);var next=old
        i.x=0.4;precondition(next.update(i) && next.items[0].handTrack==t)
        precondition(next.move(i.id,to:90) && next.items[0].handTrack==nil)
        next=old;var trimmed=i;trimmed.count=10
        precondition(next.update(trimmed) && next.items[0].handTrack==nil)
        precondition(old.items[0].handTrack==t)
        let dec=try JSONDecoder().decode(MediaTracksDocument.self,from:JSONEncoder().encode(old))
        precondition(dec==old)
        let legacy=try JSONDecoder().decode(MediaTrackItem.self,from:Data(#"{"id":"x","kind":"image","path":"/tmp/overlay.png","start":60,"count":12,"sourceStart":0,"sourceCount":1,"x":0.2,"y":0.3,"scale":0.55,"opacity":1,"volume":0}"#.utf8))
        precondition(legacy.valid() && legacy.handTrack==nil)
        print("PASS: tracking portable model, interpolation, hide, timing reset and old JSON")
    }
}
