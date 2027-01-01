import SwiftUI
import AVKit

struct PauseSpan:Decodable {
 let start:Int, end:Int, before:String, after:String, file:String
 var length:Int {end-start}
 static func time(_ frames:Int)->String {String(format:"%.2f с",Double(frames)/30).replacingOccurrences(of:".",with:",")}
 var duration:String {Self.time(length)}
 func removal(keeping n:Int,clips:[ReviewClip])->Range<Int> {
  // Match engine/pauses.py. Keep silence closest to speech at clip boundaries.
  let left=clips.contains{$0.at==start} ? 0 : (clips.contains{$0.at+$0.n==end} ? n : n/2)
  return (start+left)..<(end-(n-left))
 }
 var timestamp:String {String(format:"%02d:%05.2f",start/1800,Double(start%1800)/30)}
}
struct ReviewClip:Decodable {
 let at:Int,n:Int,start:Double,z:Double,path:String
}
struct PauseTimeline:Decodable {let clips:[ReviewClip]}

extension Model {
 var pauses:[PauseSpan]{plan?.pauses ?? []}
 var reviewing:Bool{!pauses.isEmpty}
 var cutCount:Int{pauseFrames.filter{$0==0}.count}
 var untouchedCount:Int{zip(pauses,pauseFrames).filter{$0.length==$1}.count}
 var shortenedCount:Int{pauseFrames.count-cutCount-untouchedCount}
 var cutFrames:Int{pauses.reduce(0){$0+$1.length}-pauseFrames.reduce(0,+)}
 func savedPauseFrames(_ j:URL)throws->[Int] {
  let name="pause-choices.json"
  let values:[Int]
  if let legacy=try? read([Bool].self,j,name) {
   guard legacy.count==pauses.count else {throw CocoaError(.fileReadCorruptFile)}
   values=zip(pauses,legacy).map{$1 ? 0:$0.length}
  } else {values=try read([Int].self,j,name)}
  guard values.count==pauses.count,zip(pauses,values).allSatisfy({(0...$0.length).contains($1)}) else {throw CocoaError(.fileReadCorruptFile)}
  return values
 }
 func setFrames(_ n:Int,at i:Int){
  guard pauseFrames.indices.contains(i),pauses.indices.contains(i),n != pauseFrames[i] else{return}
  var values=pauseFrames
  values[i]=min(max(0,n),pauses[i].length)
  saveFrames(values)
 }
 func saveFrames(_ values:[Int]){
  guard let j=job,reviewing,values.count==pauses.count else{return}
  do {try store(values,j,"pause-choices.json");pauseFrames=values;error=""}
  catch {self.error="Не удалось сохранить выбор. "+error.localizedDescription}
 }
 func openProjects(){
  do {
   try fm.createDirectory(at:movies,withIntermediateDirectories:true)
   if !NSWorkspace.shared.open(movies){error="Не удалось открыть "+movies.path}
  } catch {self.error=error.localizedDescription}
 }
}

// Build a comparison in memory, without encoding a preview file or cutting the job.
@MainActor enum PausePreview {
 static func frame(_ n:Int)->CMTime {CMTime(value:Int64(n),timescale:30)}
 static func make(_ gap:PauseSpan,keeping:Int,total:Int,clips:[ReviewClip],job:URL) async throws ->AVPlayerItem {
  let a=max(0,gap.start-48),b=min(total,gap.end+48)
  let removed=gap.removal(keeping:keeping,clips:clips)
  let intervals=removed.isEmpty ? [a..<b] : [a..<removed.lowerBound,removed.upperBound..<b]
  let comp=AVMutableComposition()
  let wav=AVURLAsset(url:job.appendingPathComponent("Original.wav"))
  guard let sound=try await wav.loadTracks(withMediaType:.audio).first,
        let audio=comp.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid),
        let video=comp.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else {throw CocoaError(.fileReadCorruptFile)}
  let size=CGSize(width:432,height:768)
  var instructions=[AVMutableVideoCompositionInstruction]()
  var offset=0
  for range in intervals where !range.isEmpty {
   try audio.insertTimeRange(CMTimeRange(start:frame(range.lowerBound),duration:frame(range.count)),of:sound,at:frame(offset))
   for c in clips {
    let left=max(range.lowerBound,c.at),right=min(range.upperBound,c.at+c.n)
    guard left<right else {continue}
    try Task.checkCancellation()
    let asset=AVURLAsset(url:URL(fileURLWithPath:c.path))
    guard let track=try await asset.loadTracks(withMediaType:.video).first else {throw CocoaError(.fileReadCorruptFile)}
    let (dimensions,rotation,span)=try await track.load(.naturalSize,.preferredTransform,.timeRange)
    let length=frame(right-left)
    let start=CMTime(seconds:c.start,preferredTimescale:60000)+frame(left-c.at)
    let startTime=CMTimeMaximum(start,span.start)
    let available=CMTimeMinimum(length,span.end-startTime)
    guard available > .zero else {throw CocoaError(.fileReadCorruptFile)}
    let at=frame(offset+left-range.lowerBound)
    try video.insertTimeRange(CMTimeRange(start:startTime,duration:available),of:track,at:at)
    if available<length {video.scaleTimeRange(CMTimeRange(start:at,duration:available),toDuration:length)}
    let rect=CGRect(origin:.zero,size:dimensions).applying(rotation)
    let scale=max(size.width/rect.width,size.height/rect.height)*c.z
    let tx=size.width/2-rect.midX*scale,ty=size.height/2-rect.midY*scale
    let transform=rotation.concatenating(CGAffineTransform(scaleX:scale,y:scale)).concatenating(CGAffineTransform(translationX:tx,y:ty))
    let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:video)
    layer.setTransform(transform,at:at)
    let inst=AVMutableVideoCompositionInstruction()
    inst.timeRange=CMTimeRange(start:at,duration:length)
    inst.layerInstructions=[layer]
    instructions.append(inst)
   }
   offset+=range.count
  }
  guard !instructions.isEmpty else {throw CocoaError(.fileReadCorruptFile)}
  let settings=AVMutableVideoComposition()
  settings.instructions=instructions;settings.renderSize=size;settings.frameDuration=frame(1)
  let item=AVPlayerItem(asset:comp)
  item.videoComposition=settings
  return item
 }
}

struct PausePanel: View {
 @ObservedObject var m:Model
 @State private var selected=0
 @State private var result=false
 @State private var request=0
 @State private var autoplay=false
 @State private var player:AVPlayer?
 @State private var failure=false
 func preview(_ i:Int,_ edited:Bool,play:Bool=true){
  player?.pause()
  selected=i;result=edited;autoplay=play;request+=1
 }
 func adjust(_ n:Int,at i:Int){
  m.setFrames(n,at:i)
  preview(i,true,play:false)
 }
 func adjustAll(_ keep:Bool){
  m.saveFrames(m.pauses.map{keep ? $0.length:0})
  preview(selected,true,play:false)
 }
 @ViewBuilder func cell(_ i:Int,_ gap:PauseSpan)->some View {
  let current=selected==i
  let n=m.pauseFrames.indices.contains(i) ? m.pauseFrames[i]:0
  let binding=Binding<Int>(get:{m.pauseFrames.indices.contains(i) ? m.pauseFrames[i]:0},set:{adjust($0,at:i)})
  VStack(spacing:9){
   Button {preview(i,false)}label:{
    HStack(spacing:10){
     Image(systemName:"play.circle.fill").font(.title2).foregroundStyle(current ? gold:.secondary)
     VStack(alignment:.leading,spacing:5){
      HStack{
       Text(gap.timestamp).monospacedDigit().fontWeight(.medium)
       Text(gap.file).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
       Spacer(minLength:0)
       Text(gap.duration+" → "+PauseSpan.time(n)).monospacedDigit().foregroundStyle(gold).fixedSize()
      }
      HStack(spacing:5){
       Text(gap.before.isEmpty ? (gap.start==0 ? "Начало":"Тишина") : gap.before).truncationMode(.head)
       Image(systemName:"pause.fill").font(.caption2).foregroundStyle(gold)
       Text(gap.after.isEmpty ? (gap.end==m.plan?.total ? "Конец":"Тишина") : gap.after)
      }.lineLimit(1).foregroundStyle(.secondary)
     }
    }.contentShape(Rectangle())
   }.buttonStyle(.plain).accessibilityLabel("Просмотреть паузу "+gap.timestamp)
   HStack(spacing:9){
    Button("Убрать"){adjust(0,at:i)}.foregroundStyle(n==0 ? gold:Color.primary)
    Slider(value:Binding(get:{Double(binding.wrappedValue)},set:{binding.wrappedValue=Int($0.rounded())}),in:0...Double(gap.length),step:1)
     .accessibilityLabel("Оставить от паузы "+gap.timestamp).accessibilityValue(PauseSpan.time(n))
    Stepper("Длина паузы",value:binding,in:0...gap.length).labelsHidden().help("Изменить на один кадр")
    Button("Оставить целиком"){adjust(gap.length,at:i)}.foregroundStyle(n==gap.length ? gold:Color.primary)
   }.controlSize(.small)
  }.padding(12)
   .background(current ? gold.opacity(0.10):Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
   .overlay(RoundedRectangle(cornerRadius:10).stroke(current ? gold.opacity(0.58):.clear))
 }
 var body:some View {
  HStack(spacing:20){
   VStack(alignment:.leading,spacing:12){
    HStack{
     Text("Проверка пауз").font(.title2.bold())
     Spacer()
     Button("Оставить все"){adjustAll(true)}
     Button("Убрать все"){adjustAll(false)}
    }
    Text("Ползунок задаёт длину паузы после монтажа. Стрелки меняют её на один кадр.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    ScrollView {
     LazyVStack(spacing:8){
      ForEach(Array(m.pauses.enumerated()),id:\.element.start){i,gap in cell(i,gap)}
     }.padding(1)
    }
   }
   if m.pauses.indices.contains(selected),m.pauseFrames.indices.contains(selected) {
    let gap=m.pauses[selected]
    VStack(spacing:12){
     Text("Пауза \(selected+1) из \(m.pauses.count)").font(.headline)
     ZStack{
      Color.black
      if failure {Text("Не удалось открыть фрагмент. Проверьте исходник.").multilineTextAlignment(.center).padding()}
      else if let p=player {VideoPlayer(player:p)}
      else {ProgressView()}
     }.frame(width:234,height:416).clipShape(RoundedRectangle(cornerRadius:12))
     HStack{
      Button {preview(selected,false)}label:{Label("Оригинал",systemImage:"play.fill")}.tint(!result ? gold:.gray)
      Button {preview(selected,true)}label:{Label("Результат",systemImage:"play.fill")}.tint(result ? gold:.gray)
     }.buttonStyle(.borderedProminent).controlSize(.small)
     Text(result ? "Останется · "+PauseSpan.time(m.pauseFrames[selected]) : "Оригинал · "+gap.duration).font(.callout).monospacedDigit().foregroundStyle(.secondary)
    }.frame(width:238)
   }
  }.padding(20)
   .task(id:request) {
    let ticket=request,play=autoplay
    guard let j=m.job,let d=m.plan,m.pauses.indices.contains(selected),m.pauseFrames.indices.contains(selected) else{return}
    player?.pause();player=nil;failure=false
    do {
     let gap=m.pauses[selected],n=result ? m.pauseFrames[selected]:gap.length
     if !play {try await Task.sleep(for:.milliseconds(160))}
     let item=try await PausePreview.make(gap,keeping:n,total:d.total,clips:m.reviewClips,job:j)
     guard !Task.isCancelled,ticket==request else{return}
     let p=AVPlayer(playerItem:item);player=p
     if play && !m.busy {p.play()}
    } catch {if !Task.isCancelled && ticket==request {failure=true}}
   }.onChange(of:m.busy){_,busy in if busy {player?.pause()}}.onDisappear{player?.pause()}
 }
}
