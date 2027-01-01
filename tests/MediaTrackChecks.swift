import Foundation

@main struct MediaTrackChecks {
    static func main() throws {
        var doc=MediaTracksDocument()
        let png=MediaTrackItem(id:"photo",kind:.image,path:"/local/overlay.png",start:60,count:90,sourceCount:1)
        let movie=MediaTrackItem(id:"video",kind:.video,path:"/local/overlay.mov",start:30,count:120,sourceStart:30,sourceCount:300)
        let sound=MediaTrackItem(id:"sound",kind:.audio,path:"/local/voice.wav",start:0,count:160,sourceCount:200)
        precondition(png.valid() && movie.valid() && sound.valid())
        precondition(png.volume==0 && movie.volume==0 && sound.volume==0.35)
        precondition(doc.add(png) && doc.add(movie) && doc.add(sound))
        precondition(!doc.add(png) && doc.valid(total:160))
        let cropped=doc.clamped(to:70)
        precondition(cropped.items.count==3 && cropped.items.map(\.count)==[10,40,70])
        precondition(cropped.items[1].sourceStart==30 && doc.items[1].count==120)
        let shortened=doc.clamped(to:30)
        precondition(shortened.items.count==1 && shortened.items[0].id=="sound")
        precondition(doc.items.count==3 && !doc.valid(total:30) && doc.valid())
        let duplicate=doc.duplicate("photo",at:65)!
        precondition(doc.lanes(for:.image).count==2)
        precondition(doc.move(duplicate,to:150))
        precondition(doc.lanes(for:.image).count==1)
        precondition(doc.reorder("photo",by:1))
        precondition(doc.items.map(\.id).prefix(2)==["video","photo"])
        precondition(doc.delete(duplicate) && !doc.delete("missing"))
        var invalid=doc.items[0]
        invalid.sourceStart=280
        precondition(!invalid.valid() && !doc.update(invalid))
        invalid=png;invalid.opacity = .nan
        precondition(!invalid.valid())
        invalid=png;invalid.sourceCount=0
        precondition(!invalid.valid())
        let data=try JSONEncoder().encode(doc)
        let object=try JSONSerialization.jsonObject(with:data) as! [String:Any]
        precondition(object["version"] as? Int==1 && object["timescale"] as? Int==30)
        let items=object["items"] as! [[String:Any]]
        precondition(items[0]["sourceCount"] as? Int==300 && items[0]["kind"] as? String=="video")
        let decoded=try JSONDecoder().decode(MediaTracksDocument.self,from:data)
        precondition(decoded==doc)
        print("Media track model checks passed: frame clock, normalized fields, non-destructive clipping, overlapping lane allocation, reorder, duplicate, validation and JSON.")
    }
}
