import Foundation
import SwiftUI
@main struct HandTrackingModelChecks {
    @MainActor static func main()throws {
        let job=URL(fileURLWithPath:CommandLine.arguments[1]),m=Model()
        m.openProject(job);precondition(m.plan != nil,m.error)
        let doc=m.timeline!,sources=m.plan!.clips!
        var options=Options();options.dynamic=false;options.cinematic=false
        let context=HandTrackingContext(timeline:doc,sources:sources,options:options,captionsOnly:false,job:job)
        precondition(context.allowed && context.baseKey==CommandLine.arguments[2],context.baseKey)
        let item=MediaTrackItem(id:"test",kind:.image,path:"/tmp/overlay.png",start:4,count:9,sourceCount:1)
        let range=context.range(for:item)!
        precondition(range.count==9 && range.sourceIndex==0 && (try! context.stamp(for:range)).count==2)
        options.dynamic=true;options.framing=true
        let disabled=HandTrackingContext(timeline:doc,sources:sources,options:options,captionsOnly:false,job:job)
        precondition(!disabled.allowed && disabled.range(for:item)==nil)
        options.framing=false
        let fixed=HandTrackingContext(timeline:doc,sources:sources,options:options,captionsOnly:false,job:job)
        precondition(fixed.allowed && fixed.baseKey==context.baseKey)
        var crossing=item;crossing.start=88;crossing.count=10
        precondition(context.range(for:crossing)==nil)
        let scan=HandScan(preview:"",frames:[
            .init(frame:0,palms:[.init(x:0.2,y:0.3,confidence:0.8),.init(x:0.8,y:0.3,confidence:0.8)]),
            .init(frame:3,palms:[.init(x:0.25,y:0.3,confidence:0.8),.init(x:0.78,y:0.3,confidence:0.8)]),
            .init(frame:6,palms:[]),
            .init(frame:8,palms:[.init(x:0.3,y:0.3,confidence:0.8)])
        ])
        let tracked=scan.binding(selection:0,key:context.baseKey,start:item.start,count:item.count)!
        precondition(tracked.visibleCount==4 && tracked.points.count==2 && tracked.position(frame:7,x:0.2,y:0.3) != nil && tracked.position(frame:8,x:0.2,y:0.3)==nil)
        let ambiguous=HandScan(preview:"",frames:[
            .init(frame:0,palms:[.init(x:0.2,y:0.3,confidence:0.8)]),
            .init(frame:3,palms:[.init(x:0.25,y:0.3,confidence:0.8),.init(x:0.26,y:0.3,confidence:0.8)]),
            .init(frame:6,palms:[.init(x:0.3,y:0.3,confidence:0.8)]),
            .init(frame:8,palms:[.init(x:0.3,y:0.3,confidence:0.8)])
        ])
        precondition(ambiguous.binding(selection:0,key:context.baseKey,start:item.start,count:item.count)==nil)
        print("PASS: Swift/Python base signature, source stamp, fixed crop guard, cut guard, hand association and loss; no source file changed")
    }
}
