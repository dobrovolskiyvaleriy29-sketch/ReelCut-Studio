import Foundation
import SwiftUI
@main struct CinemaModelChecks {
 @MainActor static func main() throws {
   let dec=JSONDecoder(),enc=JSONEncoder()
   let old=try dec.decode(Options.self,from:Data(#"{"behind":true,"sound":true,"strength":0.85,"dynamic":true}"#.utf8))
   precondition(old.cinematic == nil && old.cinema == nil)
   var opt=old
   opt.cinematic=true
   let effect=CinemaEffect(kind:"ai",start:300,end:450,text:"Сохрани ведущего",images:["/tmp/ref.jpg"],behind:false,result:"/tmp/result.mp4")
   opt.cinema=[effect]
   let data=try enc.encode(opt)
   let decoded=try dec.decode(Options.self,from:data)
   precondition(decoded==opt)
   let json=try JSONSerialization.jsonObject(with:data) as! [String:Any]
   let encoded=(json["cinema"] as! [[String:Any]])[0]
   precondition(encoded["id"] as! String == effect.id)
   precondition(encoded["start"] as! Int == 300 && encoded["end"] as! Int == 450)
   let cue=Cue(text:"Площадь 55 квадратных метров",start:10,end:90,times:[10],accent:0,position:"auto",uncertain:false)
   let map=Cue(text:"Адрес и расположение района",start:180,end:240,times:[180],accent:0,position:"auto",uncertain:true)
   let unrelated=Cue(text:"Добрый день",start:320,end:350,times:[320],accent:0,position:"auto",uncertain:false)
   let proposals=cinemaProposals(rows:[cue,map,unrelated],total:600)
   precondition(proposals.count==2)
   precondition(proposals[0].kind == .metric && proposals[0].text==cue.text)
   precondition(proposals[1].kind == .map && proposals[1].text.isEmpty)
   let model=Model()
   model.plan=Plan(pauses:nil,groups:nil,voice:nil,excluded:nil,rows:[cue,map],removed:0,total:600,project:nil)
   model.options=opt
   let end=model.makeCinemaEffect(.ai,at:575)
   precondition(end.start==450 && end.end==600 && end.duration==150)
   precondition(model.cinemaEnabled)
   model.captionsOnly=true
   precondition(!model.cinemaEnabled)
   print("Cinema UI model: legacy options, JSON schema, unchanged facts, interval and caption-only guards OK")
 }
}
