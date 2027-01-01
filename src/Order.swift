import Foundation
import AVFoundation

enum Ordering:String,CaseIterable {
 case name="По имени файла", date="По дате съёмки", manual="Вручную"
}
struct ClipQueue {
 var mode:Ordering = .name
 var paths:[String]=[]
 var dates:[String:Date]=[:]
 var manual:[String]?
 static func byName(_ a:String,_ b:String)->Bool {
  let cmp=(a as NSString).lastPathComponent.localizedStandardCompare((b as NSString).lastPathComponent)
  return cmp == .orderedSame ? a<b : cmp == .orderedAscending
 }
 mutating func load(_ list:[String]) {
  self=ClipQueue()
  paths=list.sorted(by:Self.byName)
 }
 mutating func change(_ choice:Ordering) {
  mode=choice
  switch choice {
  case .name:paths.sort(by:Self.byName)
  case .manual:if let saved=manual {paths=saved}
  case .date:
   let d=dates
   paths.sort { a,b in
    let l=d[a] ?? .distantFuture,r=d[b] ?? .distantFuture
    return l==r ? Self.byName(a,b) : l<r
   }
  }
 }
 mutating func remove(_ path:String) {
  paths.removeAll{$0==path};manual?.removeAll{$0==path}
 }
 mutating func move(_ index:Int,_ destination:Int) {
  guard paths.indices.contains(index),paths.indices.contains(destination) else{return}
  let item=paths.remove(at:index);paths.insert(item,at:destination)
  mode = .manual;manual=paths
 }
 static func dateFor(_ path:String) async -> Date? {
  let asset=AVURLAsset(url:URL(fileURLWithPath:path))
  if let tag=try? await asset.load(.creationDate),let date=try? await tag.load(.dateValue) {return date}
  // Some MOV/MP4 files store creation_time only in the container header.
  let p=Process(),pipe=Pipe()
  p.executableURL=URL(fileURLWithPath:"/opt/homebrew/bin/ffprobe")
  p.arguments=["-v","error","-show_entries","format_tags=creation_time,com.apple.quicktime.creationdate:stream_tags=creation_time","-of","json",path]
  p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
  do {try p.run()}catch{return nil}
  let data=pipe.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
  guard let m=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else{return nil}
  let tags=(m["format"] as? [String:Any])?["tags"] as? [String:String]
  let streams=m["streams"] as? [[String:Any]] ?? []
  let candidates=[tags?["com.apple.quicktime.creationdate"],tags?["creation_time"]]+streams.map{($0["tags"] as? [String:String])?["creation_time"]}
  let fmt=ISO8601DateFormatter()
  for str in candidates.compactMap({$0}) {
   for options:ISO8601DateFormatter.Options in [[.withInternetDateTime,.withFractionalSeconds],.withInternetDateTime] {
    fmt.formatOptions=options
    if let result=fmt.date(from:str){return result}
   }
  }
  return nil
 }
}
