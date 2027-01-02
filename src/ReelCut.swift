import SwiftUI
import AVKit
import UniformTypeIdentifiers

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
#if PUBLIC_RELEASE
let movies = home.appendingPathComponent("Movies/ReelCut Studio", isDirectory:true)
#else
let movies = home.appendingPathComponent("Movies/ReelCut", isDirectory:true)
#endif
let drafts = home.appendingPathComponent("Movies/CapCut/User Data/Projects/com.lveditor.draft",isDirectory:true)
let gold=Color(red:1,green:0.77,blue:0.23)
struct Cue:Codable,Identifiable,Equatable {
 var text:String;var start:Int;var end:Int;var times:[Int]
 var accent:Int;var position:String;var uncertain:Bool
 var accents:[Int]?=nil
 var selected:[Int] {accents ?? (accent>0 ? [accent]:[])}
 mutating func mark(_ values:[Int]) {
  let count=words.count
  let valid=Set(values.filter{$0>0 && $0<=count}).sorted()
  accent=valid.first ?? 0
  accents=valid.count>1 ? valid:nil
 }
 mutating func toggleWord(_ word:Int){
  mark(selected.contains(word) ? selected.filter{$0 != word}:selected+[word])
 }
 mutating func updateText(_ newValue:String) {
  let before=words
  var keys=selected
  text=newValue
  let after=words
  if before.count != after.count {
   for change in after.difference(from:before){
    switch change {
    case .remove(let n,_,_):keys=keys.filter{$0 != n+1}.map{$0>n+1 ? $0-1:$0}
    case .insert(let n,_,_):keys=keys.map{$0>=n+1 ? $0+1:$0}
    }
   }
  }
  mark(keys)
 }
 var id:Int {start}
 var words:[String] {text.split(whereSeparator:{$0.isWhitespace}).map(String.init)}
}
struct Project:Decodable {let simple:Bool;let folder:String}
struct Take:Decodable {let source:Double;let start:Int;let end:Int;let path:String;let text:String;var scriptMatch:String?=nil;var recommended:Bool?=nil;var sourceEnd:Double?=nil}
struct Plan:Decodable {let pauses:[PauseSpan]?;let groups:[[Take]]?;let voice:String?;let excluded:Int?;let rows:[Cue];let removed:Int;let total:Int;let project:Project?;let clips:[TimelineSourceClip]?}
struct Options:Codable,Equatable {var behind=true;var sound=true;var strength=0.85;var enhance:Bool?=nil
 var dynamic:Bool?=nil
 var framing:Bool?=nil
 var manual:Bool?=nil
 var zoom:Double?=nil
 var interval:Double?=nil
 var cinematic:Bool?=nil
 var cinematicCaptions:Bool?=nil
 var captionStyle:String?=nil
 var colorGrade:String?=nil
 var captionFont:String?=nil
 var accentFont:String?=nil
 var trialMode:Bool?=nil
 var trialTitles:[String]?=nil
 var coverTitle:String?=nil
 var coverSeconds:Int?=nil
 var coverCenter:Int?=nil
 var exportWidth:Int?=nil
 var exportFPS:String?=nil
 var exportResolution:Int {exportWidth==2160 ? 2160:1080}
 var exportResolutionLabel:String {exportResolution==2160 ? "4K":"1080p"}
 var titleStyle:String {captionStyle ?? (cinematicCaptions == true ? "cinematic":"ordinary")}
 var grade:String {colorGrade ?? "none"}
 var trialTexts:[String] {let t=trialTitles ?? [];return (0..<3).map{$0<t.count ? t[$0]:""}}
 var validTrialTitles:Bool {let t=trialTexts.map{$0.replacingOccurrences(of:"|",with:" ").split(whereSeparator:{$0.isWhitespace}).joined(separator:" ").lowercased()};return t.allSatisfy{!$0.isEmpty} && Set(t).count==3}
 var hasCover:Bool { !(coverTitle ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
 var cinema:[CinemaEffect]?=nil
}
struct ExportFormat:Decodable {let width:Int;let height:Int;let fps:String;let fpsLabel:String;let frames:Int}
struct TrialVariant:Decodable,Identifiable {let style:String;let title:String;let file:String;let cover:String?;var id:String{style};var name:String{style=="lamp" ? "Контрастные" : style=="cinematic" ? "Кинематографичные" : "Обычные"}}
struct TrialResult:Decodable {let folder:String;let variants:[TrialVariant]}
struct Transfer:Decodable {let name:String}
struct Config:Codable {var paths:[String];var pause:Double;var level:Bool;var captionsOnly:Bool?=nil;var reviewPauses:Bool?=nil;var scriptText:String?=nil}
func seconds(_ f:Int)->String {String(format:"%02d:%02d.%01d",f/1800,f/30%60,f%30/3)}
@MainActor final class Model:ObservableObject {
 @Published var queue=ClipQueue()
 @Published var readingDates=false
 @Published var choices=[Int]()
 @Published var sampleFrame=0
 var paths:[String]{queue.paths}
 var groups:[[Take]]{plan?.groups ?? []}
 var pending:Bool{reviewing || !groups.isEmpty}
 @Published var reviewPauses=false
 @Published var scriptText=""
 var hasScript:Bool {!scriptText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
 func chooseScript() {
  let p=NSOpenPanel();p.canChooseDirectories=false;p.allowsMultipleSelection=false
  p.allowedContentTypes=[.plainText,UTType(filenameExtension:"md") ?? .plainText]
  p.message="Выберите TXT или Markdown с текстом, который произносится в ролике."
  guard p.runModal() == .OK,let url=p.url else{return}
  do {
   let values=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
   guard values.isRegularFile==true,let size=values.fileSize,size<=240000 else {throw CocoaError(.fileReadTooLarge)}
   let data=try Data(contentsOf:url)
   guard let str=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16),!str.contains("\0"),str.count<=30000 else {throw CocoaError(.fileReadInapplicableStringEncoding)}
   scriptText=str.trimmingCharacters(in:.whitespacesAndNewlines)
   error=""
  } catch {self.error="Не удалось загрузить сценарий. Нужен текст TXT/MD (UTF-8 или UTF-16, до 30 000 символов)."}
 }
 func recommendTakes() {
  for g in groups.indices {
   if let i=groups[g].firstIndex(where:{$0.recommended == true}) {choices[g]=i+1}
  }
 }

 @Published var pauseFrames=[Int]()
 var reviewClips=[ReviewClip]()
 var dateTask:Task<Void,Never>?
 var dateID=UUID()
 func sort(_ mode:Ordering) {
  dateTask?.cancel();dateID=UUID();readingDates=false
  if mode != .date || datesLoaded {queue.change(mode);return}
  readingDates=true
  let ticket=dateID,items=paths
  queue.mode = .date
  dateTask=Task {
   var dates=[String:Date]()
   for i in stride(from:0,to:items.count,by:4) {
    if Task.isCancelled || ticket != dateID{return}
    await withTaskGroup(of:(String,Date?).self) {group in
     for path in items[i..<min(i+4,items.count)] {group.addTask{(path,await ClipQueue.dateFor(path))}}
     for await (path,date) in group {dates[path]=date}
    }
   }
   guard !Task.isCancelled && ticket==dateID else{return}
   queue.dates=dates;datesLoaded=true;queue.change(.date);readingDates=false
  }
 }
 var datesLoaded=false
 func audition(_ t:Take) {
  play(URL(fileURLWithPath:t.path),(t.path as NSString).lastPathComponent)
  let start=CMTime(seconds:t.source,preferredTimescale:600)
  player?.currentItem?.forwardPlaybackEndTime=CMTime(seconds:t.sourceEnd ?? (t.source+Double(t.end-t.start)/30),preferredTimescale:600)
  player?.seek(to:start,toleranceBefore:.zero,toleranceAfter:.zero);player?.play()
 }
 func sample(_ start:Int){sampleFrame=start;go("sample")}
 
 @Published var plan:Plan?
 @Published var timeline:TimelineDocument?
 @Published var mediaTracks=MediaTracksDocument()
 @Published var mediaTracksInvalid=false
 @Published var playhead=0
 @Published var playing=false
 var savedMediaTracks=MediaTracksDocument()
 var savedTrackStamps=[String:MediaFileStamp]()
 var loadedAudioKey=""
 var mediaAudioKey:String {
  mediaTracks.items.filter{$0.kind != .image && $0.volume>0}.map{it in
   "\(it.id)|\(it.path)|\(it.start)|\(it.count)|\(it.sourceStart)|\(it.volume)"
  }.joined(separator:";")
 }
 struct MediaFileStamp:Codable,Equatable {let size:Int;let modified:Double}
 func mediaStamps()->[String:MediaFileStamp] {
  var result=[String:MediaFileStamp]()
  for it in mediaTracks.items {
   if let values=try? URL(fileURLWithPath:it.path).resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey,.isRegularFileKey]),
      values.isRegularFile == true,let size=values.fileSize,let mod=values.contentModificationDate {
    result[it.path]=MediaFileStamp(size:size,modified:mod.timeIntervalSince1970)
   }
  }
  return result
 }
 var hasMediaTracks:Bool {!mediaTracks.items.isEmpty}
 var capCutTemplatesAvailable:Bool {
  guard let root=Bundle.main.resourceURL else{return false}
  return fm.fileExists(atPath:root.appendingPathComponent("engine/styles.json").path) && fm.fileExists(atPath:root.appendingPathComponent("engine/blank.json").path)
 }
 func loadMediaTracks(_ j:URL) {
  let f=j.appendingPathComponent("media-tracks.json")
  if fm.fileExists(atPath:f.path) {
   if let doc=try? read(MediaTracksDocument.self,j,"media-tracks.json"),doc.valid() {
    mediaTracks=doc;mediaTracksInvalid=false
   } else {mediaTracksInvalid=true;error="Не удалось прочитать дополнительные дорожки. Файл проекта сохранён без изменений."}
  } else {mediaTracks=MediaTracksDocument();mediaTracksInvalid=false}
  savedMediaTracks=(try? read(MediaTracksDocument.self,j,"Export/saved-media-tracks.json")) ?? MediaTracksDocument()
  savedTrackStamps=(try? read([String:MediaFileStamp].self,j,"Export/saved-track-stamps.json")) ?? [:]
 }
 func mediaDidChange() {
  guard !mediaTracksInvalid else{return}
  saveEdits()
  if let doc=timeline,doc.total>0 {
   sampleFrame=min(playhead,max(0,doc.total-1))
   if showing != "Монтажная лента" || loadedAudioKey != mediaAudioKey {
    timelinePreview(at:sampleFrame)
   }
  }
  status="Дополнительные дорожки сохранены · проба применяет все слои и звук."
 }
 func seekMedia(_ frame:Int) {
  if let doc=timeline,let clip=doc.clip(at:frame) {seekTimeline(frame,clip)}
 }

 @Published var timelineLoading=false
 var lastTimeline:TimelineDocument?
 var playbackTask:Task<Void,Never>?
 var playbackTicket=UUID()
 var playbackObserver:Any?
 var playbackRateObservation:NSKeyValueObservation?
 var observedPlayer:AVPlayer?
 var editTotal:Int {timeline?.total ?? plan?.total ?? 0}
 var timelineChanged:Bool {timeline?.isModified == true}
 var customFonts:Bool {[options.captionFont,options.accentFont].compactMap{$0}.contains{$0 != "auto"}}
 var capCutCompatible:Bool {capCutTemplatesAvailable && !timelineChanged && !customFonts && !hasMediaTracks && options.exportResolution==1080 && (options.exportFPS ?? "30")=="30"}
 func cancelPlaybackBuild() {
  playbackTicket=UUID();playbackTask?.cancel();playbackTask=nil;timelineLoading=false
 }
 func observePlayer(_ p:AVPlayer?) {
  if let token=playbackObserver {observedPlayer?.removeTimeObserver(token)}
  playbackRateObservation?.invalidate();playbackRateObservation=nil
  playbackObserver=nil;observedPlayer=p;playing=false
  if let p=p {
   playbackRateObservation=p.observe(\.rate,options:[.initial,.new]){[weak self,weak p] _,_ in
    Task {@MainActor in
     guard let self=self,let p=p,self.player===p else{return}
     self.playing=p.rate != 0
    }
   }
   playbackObserver=p.addPeriodicTimeObserver(forInterval:CMTime(value:2,timescale:30),queue:.main){[weak self] t in
    Task {@MainActor in
     guard let self=self, t.seconds.isFinite else{return}
     self.playing = (self.player?.rate ?? 0) != 0
     if ["Монтажная лента","Экспорт","Проба","Речь"].contains(self.showing) {
      self.playhead=max(0,min(self.editTotal,Int((t.seconds*30).rounded())))
     }
    }
   }
  }
 }
 func timelinePreview(at frame:Int=0,autoplay:Bool=false) {
  guard let doc=timeline,let sources=plan?.clips,doc.valid(for:sources) else{return}
  cancelPlaybackBuild();player?.pause()
  let ticket=playbackTicket
  timelineLoading=true
  playbackTask=Task {
   do {
    let item=try await StudioPlayback.item(for:doc,sources:sources,media:mediaTracks)
    guard ticket==playbackTicket,!Task.isCancelled else{return}
    let new=AVPlayer(playerItem:item);player=new;showing="Монтажная лента";observePlayer(new);loadedAudioKey=mediaAudioKey
    let f=max(0,min(doc.total-1,frame));playhead=f;_ = await new.seek(to:CMTime(value:Int64(f),timescale:30),toleranceBefore:.zero,toleranceAfter:.zero)
    if autoplay {new.play()}
    timelineLoading=false
   } catch {
    guard ticket==playbackTicket,!Task.isCancelled else{return}
    timelineLoading=false
    // Keep an existing export or voice available when media is unavailable.
    if let j=job,let voice=plan?.voice {play(j.appendingPathComponent(voice),"Речь")}
    status="Не удалось открыть исходники в ленте. Проверьте локальные файлы."
   }
  }
 }
 func seekTimeline(_ frame:Int,_ clip:TimelineClip,autoplay:Bool=false) {
  sampleFrame=frame
  if showing=="Монтажная лента",!timelineLoading,let p=player {
   p.seek(to:CMTime(value:Int64(frame),timescale:30),toleranceBefore:.zero,toleranceAfter:.zero);playhead=frame
   if autoplay {p.play()}
  } else {timelinePreview(at:frame,autoplay:autoplay)}
 }
 func timelineDidChange() {
  saveEdits();timelinePreview(at:min(playhead,max(0,editTotal-1)))
  status="Лента изменена · сохранена в проекте. Для титров и цвета запустите пробу."
 }

 @Published var rows=[Cue]()
 @Published var options=Options()
 @Published var captionsOnly=false
 var cinematicCaptionStyle:Bool { captionsOnly && options.titleStyle == "cinematic" }
 var lampCaptionStyle:Bool { captionsOnly && options.titleStyle == "lamp" }
 var styledCaption:Bool {cinematicCaptionStyle || lampCaptionStyle}
 var trialMode:Bool {captionsOnly && options.trialMode == true}
 @Published var trialResult:TrialResult?
 func trialPreview(_ variant:TrialVariant) {guard let t=trialResult else{return};play(URL(fileURLWithPath:t.folder).appendingPathComponent(variant.file),variant.name);player?.play()}
 @Published var pause=0.46
 @Published var level=true
 @Published var status="Выберите видео или откройте сохранённый проект"
 @Published var error=""
 @Published var busy=false
 @Published var progress=0.0
 @Published var job:URL?
 var stockAutoLastJob:URL?
 @Published var player:AVPlayer?
 @Published var exported=false
 @Published var installed=false
 @Published var filtered=false
 @Published var showing=""
 var proc:Process?
 var lastRows=[Cue]()
 var lastOptions=Options()
 var label:String {paths.count>1 ? "Файлов: \(paths.count)" : (paths.first.map{URL(fileURLWithPath:$0).lastPathComponent} ?? "Новый ролик")}
 @Published var currentFormat=false
 var transferAfter=false
 var openAfter=false
 var fresh:Bool {exported && currentFormat && lastRows==rows && lastOptions==options && lastTimeline==timeline && savedMediaTracks==mediaTracks && savedTrackStamps==mediaStamps()}
 func reset(_ list:[String]=[]) {
  if list.isEmpty {captionsOnly=false;reviewPauses=false;pause=0.46};scriptText=""
  cancelPlaybackBuild();observePlayer(nil);timeline=nil;lastTimeline=nil;playhead=0
  mediaTracks=MediaTracksDocument();savedMediaTracks=MediaTracksDocument();savedTrackStamps=[:];mediaTracksInvalid=false;loadedAudioKey=""
  pauseFrames=[];reviewClips=[];trialResult=nil
  player?.pause();player=nil;job=nil;currentFormat=false;plan=nil;rows=[];exported=false;installed=false;queue=ClipQueue();queue.paths=list;dateID=UUID();dateTask?.cancel();readingDates=false;datesLoaded=false;choices=[];sampleFrame=0;options=Options();filtered=false;progress=0;error="";status=list.isEmpty ? "Выберите видео или откройте сохранённый проект" : "Можно начать анализ"
 }
 func choose(_ kind:Int) {
  let p=NSOpenPanel()
  p.canChooseDirectories=kind != 0;p.canChooseFiles=kind==0;p.allowsMultipleSelection=kind==0
  if kind==0 {p.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie];p.message="По умолчанию клипы будут отсортированы по имени файла."}
  if kind==1 {p.directoryURL=drafts;p.message="Выберите папку с проектом CapCut. Для записи нужна одна видеодорожка."}
  if kind==2 {p.directoryURL=movies;p.message="Выберите папку ReelCut с сохранённым разбором."}
  guard p.runModal() == .OK,let url=p.url else{return}
  if kind==2 {openProject(url)}
  else if kind==0 {_ = acceptMedia(p.urls)}
  else {let selected=options,script=scriptText;reset(p.urls.map{$0.path});options=selected;scriptText=script}
 }
 func openProject(_ url:URL) {
  do {
   let saved=try read(Config.self,url,"config.json")
   _=try read(Plan.self,url,"plan.json")
   reset(saved.paths);job=url;if saved.captionsOnly != true {pause=saved.pause;level=saved.level}
   try loadPlan(url)
  } catch {self.error="В этой папке нет готового разбора ReelCut."}
 }
 @discardableResult func acceptMedia(_ urls:[URL])->Bool {
  guard !busy,plan == nil else{return false}
  let valid=urls.filter{u in
   u.isFileURL && (try? u.resourceValues(forKeys:[.contentTypeKey,.isRegularFileKey]))?.isRegularFile == true &&
   ((try? u.resourceValues(forKeys:[.contentTypeKey]))?.contentType?.conforms(to:.movie) == true || ["mp4","mov","m4v","mkv","avi","webm"].contains(u.pathExtension.lowercased()))
  }
  guard !valid.isEmpty else{error="Выберите локальный видеофайл.";return false}
  let selected=options,script=scriptText;reset(valid.map{$0.path});options=selected;scriptText=script;queue.load(paths)
  if paths.count==1 {play(URL(fileURLWithPath:paths[0]),"Исходник")}
  return true
 }
 func read<T:Decodable>(_ type:T.Type,_ folder:URL,_ file:String)throws->T {try JSONDecoder().decode(type,from:Data(contentsOf:folder.appendingPathComponent(file)))}
 func store<T:Encodable>(_ value:T,_ dir:URL,_ name:String)throws {try JSONEncoder().encode(value).write(to:dir.appendingPathComponent(name),options:.atomic)}
 func saveEdits() {
  guard let j=job,plan != nil,!pending else{return}
  do {
   try store(rows,j,"captions.json");try store(options,j,"options.json")
   if let timeline=timeline {try store(timeline,j,"timeline.json")}
   if !mediaTracksInvalid {try store(mediaTracks,j,"media-tracks.json")}
  } catch {self.error=error.localizedDescription}
 }
 func play(_ url:URL,_ title:String) {
  cancelPlaybackBuild();player?.pause();player=AVPlayer(url:url);showing=title;observePlayer(player)
 }
 func loadPlan(_ j:URL)throws {
  let d=try read(Plan.self,j,"plan.json");plan=d;sampleFrame=0
  let config=try? read(Config.self,j,"config.json")
  captionsOnly=config?.captionsOnly == true
  scriptText=config?.scriptText ?? ""
  if reviewing {
   let saved=try savedPauseFrames(j)
   reviewClips=try read(PauseTimeline.self,j,"plan.json").clips
   pauseFrames=saved
   player?.pause();player=nil
   status="Проверьте паузы и нажмите «Применить и продолжить»"
   return
  }
  if pending {
   choices=Array(repeating:-1,count:groups.count)
   options=(try? read(Options.self,j,"options.json")) ?? options
   status=hasScript ? "Дубли сверены со сценарием. Проверьте рекомендуемые варианты." : "Есть похожие дубли. Сравните и выберите, что оставить."
   if let t=groups.first?.first {play(URL(fileURLWithPath:t.path),(t.path as NSString).lastPathComponent);player?.seek(to:CMTime(seconds:t.source,preferredTimescale:600))}
   return
  }
  rows=(try? read([Cue].self,j,"captions.json")) ?? d.rows
  if let sources=d.clips,!sources.isEmpty {
   if let saved=try? read(TimelineDocument.self,j,"timeline.json"),saved.valid(for:sources) {timeline=saved}
   else {timeline=TimelineDocument(sources:sources)}
   lastTimeline=(try? read(TimelineDocument.self,j,"Export/saved-timeline.json")) ?? TimelineDocument(sources:sources)
  } else {timeline=nil;lastTimeline=nil}
  options=(try? read(Options.self,j,"options.json")) ?? Options()
  loadMediaTracks(j)
  if captionsOnly {
   if options.cinematic == true {options.cinematic=false}
   if styledCaption || trialMode {options.sound=false; options.enhance=false}
  }
  installed=fm.fileExists(atPath:j.appendingPathComponent("installed.json").path)
  exported=fm.fileExists(atPath:j.appendingPathComponent("Export/Reel.mp4").path)
  let revision=(try? read(Int.self,j,"Export/revision.json")) ?? 0
  currentFormat=revision==13
  trialResult=(try? read(TrialResult.self,j,"trials-result.json"))
  if exported {
   lastRows=(try? read([Cue].self,j,"Export/saved-cues.json")) ?? []
   lastOptions=(try? read(Options.self,j,"Export/saved-options.json")) ?? Options()
   play(j.appendingPathComponent("Export/Reel.mp4"),"Экспорт")
  } else if fm.fileExists(atPath:j.appendingPathComponent("Preview/Reel.mp4").path) {
   play(j.appendingPathComponent("Preview/Reel.mp4"),"Проба")
  } else {play(j.appendingPathComponent(d.voice ?? "Voice.wav"),"Речь")}
  if timeline != nil && (!exported || !fresh || showing=="Речь") {timelinePreview()}
  status=rows.isEmpty ? "Речь не обнаружена" : (captionsOnly ? "Все паузы сохранены · проверьте слова и акценты" : hasScript ? (d.excluded == nil ? "Сценарий проверен · уверенных повторных дублей нет" : "Дубли по сценарию обработаны · проверьте монтаж") : "Проверьте слова и акценты")
 }
 func listen(_ i:Int) {
  sampleFrame=rows[i].start
  if let doc=timeline,let clip=doc.clip(at:sampleFrame),showing != "Экспорт" && showing != "Проба" {seekTimeline(sampleFrame,clip,autoplay:true);return}
  if showing=="Фрагмент",let j=job {
   if exported {play(j.appendingPathComponent("Export/Reel.mp4"),"Экспорт")}
   else {play(j.appendingPathComponent(plan?.voice ?? "Voice.wav"),"Речь")}
  }
  guard let p=player else{return}
  let t=CMTime(value:Int64(rows[i].start),timescale:30)
  p.seek(to:t,toleranceBefore:.zero,toleranceAfter:.zero);p.play()
 }
 func fullSRT()->String {
  func time(_ frame:Int)->String {
   let ms=(frame*1000+15)/30
   return String(format:"%02d:%02d:%02d,%03d",ms/3600000,ms/60000%60,ms/1000%60,ms%1000)
  }
  var lines=[String]()
  for row in rows where row.end>row.start && !row.words.isEmpty {
   let phrase=row.words.joined(separator:" ")
   lines.append("\(lines.count+1)\n\(time(row.start)) --> \(time(row.end))\n\(phrase)\n\n")
  }
  return lines.joined()
 }
 func saveSRT(){
  let text=fullSRT()
  guard !text.isEmpty else {error="Нет непустых субтитров для сохранения.";return}
  let panel=NSSavePanel()
  if let type=UTType(filenameExtension:"srt"){panel.allowedContentTypes=[type]}
  let name=paths.count==1 ? URL(fileURLWithPath:paths[0]).deletingPathExtension().lastPathComponent:"Субтитры"
  panel.nameFieldStringValue=name+".srt"
  panel.directoryURL=job
  guard panel.runModal() == .OK,let url=panel.url else{return}
  do {
   try ("\u{feff}"+text).write(to:url,atomically:true,encoding:.utf8)
   error="";status="Субтитры сохранены · "+url.lastPathComponent
  } catch {self.error=error.localizedDescription}
 }
 func export(createProject:Bool,open:Bool=false){
  transferAfter=createProject && capCutCompatible;openAfter=open && capCutCompatible
  if openAfter && fresh {go("handoff")} else {go("export")}
 }
 func capcut(_ j:URL)throws{
  let name=try read(Transfer.self,j,"capcut.json").name
  status="Проект CapCut · "+name
  guard openAfter else{return}
  guard let app=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.lemon.lvoverseas") else {
   status="Установите CapCut, чтобы открыть проект «"+name+"»";return
  }
  let active = !NSRunningApplication.runningApplications(withBundleIdentifier:"com.lemon.lvoverseas").isEmpty
  status="В проектах CapCut выберите «"+name+"»"+(active ? ". Если его нет, перезапустите CapCut.":"")
  NSWorkspace.shared.openApplication(at:app,configuration:NSWorkspace.OpenConfiguration()){_,error in
   if error != nil {DispatchQueue.main.async {self.status="Откройте CapCut и выберите «"+name+"»"}}
  }
 }
 func go(_ action:String) {
  guard !busy && !readingDates else{return}
  if mediaTracksInvalid && ["preview","sample","export","trials","handoff","install"].contains(action) {error="Дополнительные дорожки повреждены. Сначала восстановите файл проекта.";return}
  if !capCutTemplatesAvailable && ["handoff","install","restore"].contains(action) {error="Шаблоны совместимости с CapCut не входят в эту сборку.";return}
  if hasMediaTracks && ["trials","handoff","install"].contains(action) {error="Для дополнительных дорожек используйте обычный экспорт ReelCut. Пробные Reels сохраняют исходный ролик.";return}
  if customFonts && ["handoff","install"].contains(action) {error="Пользовательские шрифты сохраняются в MP4 ReelCut; перенос редактируемых титров в CapCut использует стандартный стиль.";return}
  if timelineChanged && ["trials","handoff","install","cinema-prepare"].contains(action) {error="После изменения ленты доступен обычный экспорт ReelCut. Для этого режима требуется исходная лента.";return}
  if action=="trials" && (!captionsOnly || !options.validTrialTitles) {error="Введите три разных заголовка в режиме «Пробные Reels».";return}
  if action=="analyze" && trialMode && !options.validTrialTitles {error="Введите три разных заголовка.";return}
  if action=="install" && (cinemaEnabled || styledCaption || options.hasCover || options.grade != "none") {error="Кинематографичные титры и обложка сохраняются только в новом проекте CapCut.";return}
  do {
   if action=="analyze" {
    let fmt=DateFormatter();fmt.dateFormat="yyyy-MM-dd HH.mm.ss"
    let j=movies.appendingPathComponent(fmt.string(from:Date())+" "+UUID().uuidString.prefix(4))
    try fm.createDirectory(at:j,withIntermediateDirectories:true)
    job=j
    var initial=options
    if captionsOnly {initial.dynamic=false;initial.cinematic=false;initial.cinema=nil;initial.sound=false;initial.enhance=false}
    try store(initial,j,"options.json")
    try store(Config(paths:paths,pause:captionsOnly ? 0:pause,level:!captionsOnly && level,captionsOnly:captionsOnly,reviewPauses:reviewPauses && pause>0 && !captionsOnly,scriptText:!captionsOnly && hasScript ? scriptText:nil),j,"config.json")
   }
   guard let j=job else{return}
   if action=="apply-pauses" {try store(pauseFrames,j,"pause-choices.json")}
   if action=="select" {try store(choices,j,"choices.json")}
   if action=="sample" {try store(sampleFrame,j,"sample.json")}
   if plan != nil && !pending {
    try store(rows,j,"captions.json");try store(options,j,"options.json")
    if let timeline=timeline {try store(timeline,j,"timeline.json")}
    if !mediaTracksInvalid {try store(mediaTracks,j,"media-tracks.json")}
   }
   player?.pause()
   let task=Process(),pipe=Pipe(),root=Bundle.main.resourceURL!
   task.executableURL=URL(fileURLWithPath:"/opt/homebrew/opt/python@3.13/bin/python3.13")
   task.arguments=["-E","-s","-B","-u",root.appendingPathComponent("engine/main.py").path,action]
   task.currentDirectoryURL=j;task.environment=["PATH":"/opt/homebrew/bin:/usr/bin:/bin","HOME":home.path,"LANG":"en_US.UTF-8"]
   task.standardOutput=pipe
   let log=j.appendingPathComponent(action+".log");fm.createFile(atPath:log.path,contents:nil)
   task.standardError=try FileHandle(forWritingTo:log)
   busy=true;progress=0;status="Подготовка…";error="";proc=task
   try task.run()
   DispatchQueue.global(qos:.userInitiated).async {
    let file=pipe.fileHandleForReading
    var tail=""
    while true {
     let b=file.availableData
     if b.isEmpty {break}
     let lines=(tail+String(decoding:b,as:UTF8.self)).components(separatedBy:"\n")
     tail=lines.last ?? ""
     for s in lines.dropLast() {
      let a=s.components(separatedBy:"|")
      if a.count>=2 {DispatchQueue.main.async {
       if let value=Double(a[0]) {self.progress=value/100;self.status=a[1]}
       else if a[0]=="ERROR"{self.error=a[1]}
      }}
     }
    }
    task.waitUntilExit()
    DispatchQueue.main.async {self.finish(action,j,task.terminationStatus)}
   }
  } catch {busy=false;self.error=error.localizedDescription}
 }
 func finish(_ action:String,_ j:URL,_ code:Int32) {
  busy=false;proc=nil
  if code != 0 {
   status=action=="handoff" ? "MP4 готов. Повторите перенос в CapCut.":"Остановлено";progress=0
   if error.isEmpty && code != 15 {error="Проверьте исходники и журнал "+action+".log в папке сборки."}
   return
  }
  do {
   if action=="analyze" || action=="select" || action=="apply-pauses" {
    try loadPlan(j)
    if action=="analyze" && !reviewing && (try? read(Config.self,j,"config.json"))?.reviewPauses==true {
     status="Подходящих пауз нет. "+status
    }
   }
   if action=="trials" {
    let result=try read(TrialResult.self,j,"trials-result.json")
    trialResult=result
    if let first=result.variants.first {trialPreview(first)}
    status="Готовы 3 ролика · 1080 × 1920 · заголовки и звук акцентов"
    NSWorkspace.shared.open(URL(fileURLWithPath:result.folder))
   }
   if action=="sample" {
    play(j.appendingPathComponent("Sample/Reel.mp4"),"Фрагмент");player?.play()
    status="Фрагмент готов · для сравнения измените настройки и запустите снова"
   }
   if action=="preview" || action=="export" {
    let final=action=="export"
    let dir=j.appendingPathComponent(final ? "Export":"Preview")
    play(dir.appendingPathComponent("Reel.mp4"),final ? "Экспорт":"Проба")
    if final {
     currentFormat=true;exported=true;lastRows=rows;lastOptions=options;lastTimeline=timeline;savedMediaTracks=mediaTracks;savedTrackStamps=mediaStamps()
     try store(savedTrackStamps,dir,"saved-track-stamps.json")
     try store(rows,dir,"saved-cues.json");try store(options,dir,"saved-options.json")
    }
    if final,let profile=try? read(ExportFormat.self,dir,"export-format.json") {status="Экспорт готов · \(profile.width) × \(profile.height) · \(profile.fpsLabel) кадр/с"}
    else {status=final ? "Экспорт готов":"Проба готова · 540 × 960"}
   }
   if action=="export" && transferAfter {go("handoff");return}
   if action=="handoff" {try capcut(j)}
   if action=="cinema-prepare" {
    let id=try read(String.self,j,"cinema-request.json")
    status="Пакет HappyWan готов · откройте его в НейроГенераторе"
    openCinemaPacket(id)
   }
   if action=="install" {installed=true;status="Сохранено в CapCut"}
   if action=="restore" {installed=false;status="Исходный монтаж восстановлен"}
  } catch {self.error=error.localizedDescription}
 }
}
struct Studio:View {
 @StateObject var m=Model()
 @AppStorage("studioCapCutOnExport") var projectOnExport=false
 @State var confirm=false
 @State var showHelp=false
 @State var draft=""
 @State var editing:Int?
 @State var search=""
 @State var replacement=""
 @State var replacing=false
 @State var cinemaTab=0
 @State private var capCutAdvanced=false
 @State private var laneTab=0
 @State private var showTimeline=true
 @State private var showEditorAssistant=false
 @State private var showStyleLibrary=false
 @StateObject private var bridge=MCPBridgeController()
 @State private var showMCP=false

 var cleanup:some View {
  Toggle("Улучшить качество звука",isOn:Binding(get:{m.options.enhance ?? false},set:{m.options.enhance=$0})).help("Уменьшить шум вокруг голоса с помощью RNNoise").font(.callout)
 }
 var rhythm:some View {
  VStack(alignment:.leading,spacing:7) {
   Picker("Крупность",selection:Binding(get:{m.options.manual ?? false},set:{m.options.manual=$0})){
    Text("Авто").tag(false)
    Text("Вручную").tag(true)
   }.pickerStyle(.segmented).labelsHidden()
   if m.options.manual==true {
    VStack(spacing:2) {
     HStack {Text("Приближение");Spacer();Text("+\(Int(((m.options.zoom ?? 0.20)*100).rounded()))%").monospacedDigit().foregroundStyle(gold)}
     Slider(value:Binding(get:{m.options.zoom ?? 0.20},set:{m.options.zoom=$0}),in:0.05...0.50,step:0.01).accessibilityLabel("Приближение").help("Приближение уменьшается, если лицо у края кадра. Сильный зум может снизить резкость.")
     HStack {Text("Смена плана");Spacer();Text(String(format:"≈ %.1f с",m.options.interval ?? 2.5)).monospacedDigit().foregroundStyle(gold)}
     Slider(value:Binding(get:{m.options.interval ?? 2.5},set:{m.options.interval=$0}),in:1...8,step:0.5).accessibilityLabel("Интервал смены плана").help("Меньше секунд — чаще меняется план. Привязка к ближайшей склейке или фразе.")
    }.font(.callout)
   }
  }
 }
 var mode:some View {
  VStack(alignment:.leading,spacing:9) {
   Text("Монтаж").font(.subheadline.weight(.semibold))
   ForEach(0..<3,id:\.self){value in
    StudioChoice(icon:["film","viewfinder","film.stack"][value],title:["Базовый","Динамичный","Кинематографичный"][value],detail:["Паузы и точные склейки","Чередование крупности","Акценты и графические вставки"][value],selected:(m.cinemaEnabled ? 2 : (m.options.dynamic == true ? 1 : 0))==value){
     if value==2 && m.timelineChanged {m.error="Кинематографические вставки требуют исходной ленты. Верните изменения или используйте базовый режим.";return}
     let wasCinema=m.cinemaEnabled
     m.options.dynamic=value != 0;m.options.cinematic=value == 2
     if value == 2 {m.options.captionStyle="cinematic"} else if wasCinema || m.options.captionStyle == nil {m.options.captionStyle="ordinary";m.options.cinematicCaptions=false}
     if value==2 {cinemaTab=1}
    }
   }
   if m.cinemaEnabled {
    Label("Премиум недвижимость",systemImage:"film.stack").font(.headline).foregroundStyle(gold)
    Text("Фото, карты и AI-вставки. После разбора откройте «Эффекты» → «Умные вставки».").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
   }
   if m.options.dynamic==true {
    Toggle("Чередовать крупность",isOn:Binding(get:{m.options.framing ?? true},set:{m.options.framing=$0})).help("Приближение на смене фраз с учётом положения лица и разрешения видео")
    if m.options.framing ?? true {rhythm}

   }
  }
 }
 var panel:some View {
  ScrollView {
  VStack(alignment:.leading,spacing:9) {
   Text("Настройки").font(.title3.weight(.semibold))
   Text(m.plan == nil ? "Режим и оформление" : "Оформление и экспорт").font(.caption).foregroundStyle(.secondary)
   Divider()
   if m.plan == nil {
    Toggle("Только субтитры",isOn:Binding(get:{m.captionsOnly},set:{value in m.captionsOnly=value;if !value {m.options.trialMode=false}})).toggleStyle(.switch).font(.headline)
   }
   if m.plan == nil || m.captionsOnly {
    Toggle("Пробные Reels",isOn:Binding(get:{m.trialMode},set:{value in
     m.options.trialMode=value
     if value {m.captionsOnly=true;m.options.sound=false;m.options.enhance=false}
    })).toggleStyle(.switch).font(.headline).disabled(m.timelineChanged || m.hasMediaTracks)
   }
   if m.captionsOnly {
    if m.plan != nil {Label("Только субтитры",systemImage:"captions.bubble").font(.headline).foregroundStyle(gold)}
    if !m.trialMode {
    CaptionStyleGallery(selection:Binding(get:{m.options.titleStyle},set:{value in
     m.options.captionStyle=value;m.options.cinematicCaptions=value=="cinematic"
     if value != "ordinary" {m.options.sound=false;m.options.enhance=false}
    }),captionFont:m.options.captionFont,accentFont:m.options.accentFont)
    CaptionFontPicker(captionFont:$m.options.captionFont,accentFont:$m.options.accentFont,style:m.options.titleStyle)
    if m.lampCaptionStyle {
     Label("Белый / оранжевый",systemImage:"textformat.size.larger").font(.headline).foregroundStyle(gold)
     Text("Короткие фразы, оранжевые акценты и высокий шрифт обложки.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
    if m.cinematicCaptionStyle {
     Label("Белый / красный",systemImage:"textformat.size.larger").font(.headline).foregroundStyle(gold)
     Text("Крупные акценты, рукописный шрифт, цифры и анимация. Без графических вставок и изменения звука.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
    }
    Text(m.timelineChanged ? "Ручные изменения ленты сохранены." : "Автоматическая обрезка выключена. Крупность планов не меняется.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
   } else if !m.pending {
    mode
    if !m.cinemaEnabled {CaptionStyleGallery(selection:Binding(get:{m.options.titleStyle},set:{value in
     m.options.captionStyle=value;m.options.cinematicCaptions=value=="cinematic"
    }),captionFont:m.options.captionFont,accentFont:m.options.accentFont)}
    CaptionFontPicker(captionFont:$m.options.captionFont,accentFont:$m.options.accentFont,style:m.cinemaEnabled ? "cinematic":m.options.titleStyle)
   }
   if !m.pending && !m.reviewing {
    Divider()
    GradeGallery(selected:Binding(get:{m.options.grade},set:{m.options.colorGrade=$0}))
    Button {showStyleLibrary=true} label:{Label("Библиотека стилей",systemImage:"books.vertical").frame(maxWidth:.infinity)}.disabled(m.installed)
    Divider()
    if m.trialMode {
     Label("Три заголовка",systemImage:"rectangle.stack").font(.headline).foregroundStyle(gold)
     ForEach(0..<3,id:\.self){i in
      Text(["01 · Обычные","02 · Кинематографичные","03 · Контрастные"][i]).font(.caption).foregroundStyle(.secondary)
      TextField("Заголовок \(i+1)",text:Binding(get:{m.options.trialTexts[i]},set:{value in var t=m.options.trialTexts;t[i]=String(value.prefix(80));m.options.trialTitles=t}),axis:.vertical).lineLimit(2...3).textFieldStyle(.roundedBorder)
     }
     Label("Заголовок в видео · первые 4 с",systemImage:"timer").font(.caption).foregroundStyle(gold)
     Text("Три полных видео с разными стилями и заголовками. Готовые MP4, без отдельных обложек и склеек. Цвет общий для всех.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
     HStack{Text("Звук акцентов");Spacer();Text("\(Int((m.options.strength*100).rounded()))%").monospacedDigit().foregroundStyle(gold)}.font(.callout)
     Slider(value:$m.options.strength,in:0...1.25,step:0.05).accessibilityLabel("Громкость акцентов в пробных Reels")
     Text("Лёгкое касание · мягкий свип · короткий щелчок. Голос без изменения громкости.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    } else {
    Label("Заголовок-обложка",systemImage:"textformat.size").font(.headline).foregroundStyle(gold)
    TextField("Например: ИСКАЛИ ДВУШКУ",text:Binding(get:{m.options.coverTitle ?? ""},set:{m.options.coverTitle=String($0.prefix(80))}),axis:.vertical)
     .lineLimit(2...3).textFieldStyle(.roundedBorder).accessibilityLabel("Текст заголовка")
    if m.options.hasCover {
     Picker("Первые секунды",selection:Binding(get:{m.options.coverSeconds ?? 4},set:{m.options.coverSeconds=$0})){
      Text("3 с").tag(3);Text("4 с").tag(4)
     }.pickerStyle(.segmented)
     HStack {Text("Высота заголовка");Spacer();Text("Выше / ниже").font(.caption).foregroundStyle(.secondary)}
     Slider(value:Binding(get:{Double(m.options.coverCenter ?? 349)},set:{m.options.coverCenter=Int($0.rounded())}),in:285...380,step:1).accessibilityLabel("Высота заголовка-обложки")
     Text("Безопасная зона Instagram · 9:16, 3:4, 4:5 и Reels. Текст по центру; маска защищает читаемость букв. Раздели заголовок знаком | для ручного акцента.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
     if m.plan != nil {Button {m.sample(0)} label:{Label("Проба начала · 5 с",systemImage:"play.rectangle")}}
    } else {Text("Необязательно. Оставьте пустым, если обложка не нужна.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
    }
   }
   Divider()
   if m.plan == nil {
    Button {m.choose(0)} label:{Label("Выбрать видео",systemImage:"film").frame(maxWidth:.infinity)}
    if m.capCutTemplatesAvailable {Button {m.choose(1)} label:{Label("Проект CapCut",systemImage:"folder").frame(maxWidth:.infinity)}}
    Button("Продолжить сборку…"){m.choose(2)}.buttonStyle(.link)
    if m.paths.count==1 {Text(m.label).lineLimit(2).truncationMode(.middle)}
    if m.paths.count>1 {Text(m.label).font(.headline)}
    Divider()
    if !m.captionsOnly {
    ScriptInputPanel(m:m)
    Picker("Паузы",selection:Binding(get:{m.pause==0 ? 2 : (m.reviewPauses ? 1:0)},set:{mode in
     m.reviewPauses=mode==1
     if mode==2 {m.pause=0} else if m.pause==0 {m.pause=0.46}
    })){
     Text("Автоматически").tag(0)
     Text("Проверить вручную").tag(1)
     Text("Оставить все").tag(2)
    }
    if m.pause>0 {
     Picker("Порог",selection:$m.pause){
      Text("От 0,35 с").tag(0.35);Text("От 0,46 с").tag(0.46);Text("От 0,7 с").tag(0.7)
     }
     Text(m.reviewPauses ? "После анализа можно просмотреть каждую паузу и настроить её длину.":"Паузы удаляются автоматически с запасом на границах слов.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
    Toggle("Выровнять громкость",isOn:$m.level)
    cleanup
    }
    Button(m.captionsOnly ? "Создать субтитры":"Разобрать речь"){m.go("analyze")}.buttonStyle(.borderedProminent).disabled(m.paths.isEmpty || m.readingDates || (m.trialMode && !m.options.validTrialTitles))
   } else {
    Button("Новый монтаж"){m.saveEdits();search="";m.reset()}
    if let d=m.plan {
     Text(m.label).font(.headline).lineLimit(1)
     Text("Длина  "+seconds(m.editTotal)+(m.reviewing ? "" : m.captionsOnly ? (m.timelineChanged ? "   ·   своя лента":"   ·   без обрезки"):"   ·   −"+String(format:"%.1f",Double(d.removed+(d.excluded ?? 0))/30)+" с")).monospacedDigit().foregroundStyle(.secondary)
     if d.project != nil {Text((m.cinemaEnabled || m.styledCaption || m.options.hasCover || m.options.grade != "none") ? "Титры и обложка · только новый проект" : (d.project!.simple ? "Одна дорожка · можно записать после экспорта" : "Только основная дорожка · без эффектов и других слоёв")).font(.caption).foregroundStyle(gold)}
    }
    Divider()
    if m.reviewing {
     Text("Найдено пауз · \(m.pauses.count)").font(.headline)
     VStack(alignment:.leading,spacing:5){
      Text("Без изменений · \(m.untouchedCount)")
      Text("Сократить · \(m.shortenedCount)")
      Text("Убрать · \(m.cutCount)")
     }.monospacedDigit()
     Text("После склеек  "+seconds((m.plan?.total ?? 0)-m.cutFrames)).foregroundStyle(gold).monospacedDigit()
     Text("По умолчанию паузы удаляются. Ползунок задаёт, сколько времени оставить. Выбор сохраняется автоматически.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
     Button("Применить и продолжить"){m.go("apply-pauses")}.buttonStyle(.borderedProminent).disabled(m.pauseFrames.count != m.pauses.count)
    } else if m.pending {
     Text(m.hasScript ? "Дубли по сценарию":"Похожие дубли").font(.headline).foregroundStyle(gold)
     Text("Выберите один вариант в каждой группе или оставьте все. Исходные файлы сохранятся.").fixedSize(horizontal:false,vertical:true)
     if m.hasScript {Button("Выбрать рекомендованные"){m.recommendTakes()}.buttonStyle(.bordered)}
     Button("Применить выбор"){m.go("select")}.buttonStyle(.borderedProminent).disabled(m.choices.contains(-1))
    } else {
    if m.trialMode {
     Button {m.go("trials")} label:{Label("Создать 3 пробных Reels",systemImage:"rectangle.stack.badge.play").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).disabled(!m.options.validTrialTitles)
     if let result=m.trialResult {
      Text("Последний комплект").font(.caption).foregroundStyle(.secondary)
      ForEach(result.variants){v in Button {m.trialPreview(v)} label:{Label(v.name,systemImage:"play.rectangle")}}
      Button {NSWorkspace.shared.open(URL(fileURLWithPath:result.folder))} label:{Label("Открыть 3 ролика",systemImage:"folder")}.buttonStyle(.link)
     }
    } else {
    if !m.styledCaption {cleanup}
    Toggle("За ведущим",isOn:$m.options.behind).help("Послойная маска человека: исходник → крупный текст → синхронная копия человека без фона. Обычные белые субтитры остаются читаемыми спереди.")
    if !m.styledCaption {Toggle("Звук акцентов",isOn:$m.options.sound)}
    if m.options.sound && !m.styledCaption {
     VStack(alignment:.leading,spacing:3){
      HStack{Text("Громкость эффектов");Spacer();Text("\(Int((m.options.strength*100).rounded()))%").monospacedDigit()}.font(.callout)
      Slider(value:$m.options.strength,in:0...1.5,step:0.01).accessibilityLabel("Громкость звуковых эффектов")
     }
    }
    Button {m.sample(m.sampleFrame)}label:{Label("Фрагмент · 5 с",systemImage:"play.fill").frame(maxWidth:.infinity)}.help("Проверить монтаж, звук и титры около выбранной фразы")
    if m.captionsOnly {
     Button {m.saveSRT()} label:{Label("Сохранить SRT…",systemImage:"text.bubble").frame(maxWidth:.infinity)}.help("Все фразы, включая акценты, без рендера видео").disabled(m.rows.isEmpty)
    } else {Text(m.cinemaEnabled ? "Премиум · белый / красный" : "Helvetica Neue   Regular / Bold").font(.caption).foregroundStyle(.secondary)}
    Button {m.go("preview")} label:{Label("Проба 540p",systemImage:"play.rectangle").frame(maxWidth:.infinity)}
    VStack(alignment:.leading,spacing:5) {
     Text("Качество экспорта").font(.subheadline.weight(.semibold))
     Picker("Разрешение",selection:Binding(get:{m.options.exportResolution},set:{v in
      m.options.exportWidth=v
      if v==2160 && m.options.exportFPS==nil {m.options.exportFPS="source"}
     })){Text("Full HD").tag(1080);Text("4K").tag(2160)}
      .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Разрешение экспорта")
     Picker("Частота кадров",selection:Binding(get:{m.options.exportFPS ?? "30"},set:{m.options.exportFPS=$0})) {
      Text("Как в исходнике").tag("source");Text("23,976").tag("24000/1001");Text("24").tag("24");Text("25").tag("25");Text("29,97").tag("30000/1001");Text("30").tag("30")
     }.accessibilityLabel("Частота кадров экспорта")
     Text(m.options.exportResolution==2160 ? "2160 × 3840 · напрямую из исходников. Проба остаётся 540p.":"1080 × 1920 · вертикальный MP4.").font(.caption).foregroundStyle(.secondary)
     Text("Исходная частота до 30 fps; при разных частотах — 30. Без интерполяции кадров.").font(.caption2).foregroundStyle(.secondary)
    }
    Button {m.export(createProject:projectOnExport)} label:{Label("Экспорт \(m.options.exportResolutionLabel)",systemImage:"square.and.arrow.down").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).disabled(m.installed)
    if m.capCutTemplatesAvailable {DisclosureGroup("Совместимость с CapCut",isExpanded:$capCutAdvanced){
     Button {m.export(createProject:true,open:true)} label:{Label("Продолжить в CapCut",systemImage:"arrow.up.forward.app").frame(maxWidth:.infinity)}.disabled(m.installed && !m.fresh)
     Toggle("Проект при экспорте",isOn:$projectOnExport).font(.callout)
     if m.installed || (!m.cinemaEnabled && !m.styledCaption && !m.options.hasCover && m.options.grade=="none" && m.fresh && m.plan?.project?.simple==true) {
      Button(m.installed ? "Отменить запись" : "Записать в исходный проект…"){confirm=true}
     }
    }.font(.caption).disabled(!m.capCutCompatible)}
    if m.hasMediaTracks {Text("Дополнительные дорожки сохраняются в MP4 ReelCut.").font(.caption).foregroundStyle(.secondary)}
    if m.customFonts {Text("Свои шрифты сохраняются в MP4 ReelCut.").font(.caption).foregroundStyle(.secondary)}
    if m.timelineChanged {Text("Монтажная лента изменена. Экспорт выполняется прямо в ReelCut.").font(.caption).foregroundStyle(.secondary)}
    if m.exported && !m.fresh {Text(m.currentFormat ? "Есть изменения. Повторите экспорт.":"Экспорт из старой версии. Соберите заново.").font(.caption).foregroundStyle(gold)}
    }
   }
   }
   Spacer(minLength:0)
   if let j=m.job {Button {if m.exported {NSWorkspace.shared.activateFileViewerSelecting([j.appendingPathComponent("Export/Reel.mp4")])} else {NSWorkspace.shared.open(j)}} label:{Label("Показать файлы",systemImage:"folder")}.buttonStyle(.link)}
  }.controlSize(.regular).padding(17)
  }.frame(width:272).background(studioPanel)
 }
 var welcome:some View {StudioWelcome(m:m)}
 @ViewBuilder func row(_ i:Int)->some View {
  let r=m.rows[i]
  if (!m.filtered || r.uncertain) && (search.isEmpty || r.text.localizedCaseInsensitiveContains(search)) {
   VStack(alignment:.leading,spacing:7) {
    HStack {
     Button {m.listen(i)} label:{Label(seconds(r.start),systemImage:"play.fill").font(.caption.monospacedDigit())}.buttonStyle(.plain).foregroundStyle(.secondary)
     if r.uncertain {Image(systemName:"exclamationmark.circle").foregroundStyle(gold).help("Сверьте распознанный текст с голосом")}
     TextField("Пропустить",text:Binding(get:{r.text},set:{m.rows[i].updateText($0)})).textFieldStyle(.roundedBorder).font(.system(size:16,weight:.medium))
     Button {draft=r.text;editing=i}label:{Image(systemName:"pencil")}.help("Исправить субтитр").accessibilityLabel("Исправить субтитр")
     Button {m.sample(r.start)}label:{Image(systemName:"film")}.help("Посмотреть 5 секунд с этим титром и звуком").accessibilityLabel("Показать фрагмент")
    }
    HStack {
     ScrollView(.horizontal,showsIndicators:false){HStack(spacing:4){
      ForEach(r.words.indices,id:\.self){k in
       Button(r.words[k]){m.rows[i].toggleWord(k+1)}.buttonStyle(.plain).padding(.horizontal,7).padding(.vertical,4).background(r.selected.contains(k+1) ? gold:Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:6)).foregroundStyle(r.selected.contains(k+1) ? Color.black:Color.white).accessibilityValue(r.selected.contains(k+1) ? "Выделено":"Обычное")
      }
     }}
     if r.accent>0 && m.options.behind {Picker("",selection:$m.rows[i].position){Text("Авто").tag("auto");Text("Спереди").tag("front")}.labelsHidden().frame(width:92)}
    }
   }.padding(12).background(Color.white.opacity(0.048),in:RoundedRectangle(cornerRadius:10))
  }
 }
 @State private var instagramCrop=0
 @ViewBuilder func cropOverlay() -> some View {
  if instagramCrop == 3 {
   GeometryReader { g in
    let w=g.size.width;let h=g.size.height
    let icon=max(9,w*0.053)
    ZStack {
     HStack(spacing:w*0.045) {
      Image(systemName:"chevron.left")
      Text("Reels").fontWeight(.bold)
      Text("Друзья").opacity(0.60)
     }.font(.system(size:max(9,w*0.062))).foregroundStyle(.white)
      .position(x:w*0.40,y:h*0.10)
     ForEach(Array(zip(["heart","bubble","arrow.2.squarepath","paperplane","bookmark","ellipsis"],[0.57,0.65,0.73,0.80,0.88,0.94])),id:\.0) { item in
      Image(systemName:item.0).font(.system(size:icon,weight:.medium))
       .foregroundStyle(.white).position(x:w*0.93,y:h*item.1)
     }
     VStack(alignment:.leading,spacing:3) {
      Text("●  Автор  ·  Подписаться").fontWeight(.semibold)
      Text("♫  Аудио ролика").opacity(0.8)
      Text("Описание ролика…").opacity(0.8)
     }.font(.system(size:max(7,w*0.037))).foregroundStyle(.white)
      .frame(width:w*0.78,alignment:.leading)
      .position(x:w*0.43,y:h*0.924)
    }.shadow(color:.black.opacity(0.8),radius:2,x:0,y:1)
   }.allowsHitTesting(false).accessibilityHidden(true)
  } else if instagramCrop != 0 {
   GeometryReader { g in
    let cropHeight=g.size.width*(instagramCrop == 1 ? 4.0/3.0 : 5.0/4.0)
    let inset=max(0,(g.size.height-cropHeight)/2)
    VStack(spacing:0) {
     Color.black.opacity(0.63).frame(height:inset)
     Rectangle().strokeBorder(gold.opacity(0.85),style:StrokeStyle(lineWidth:1,dash:[5,4])).frame(height:min(g.size.height,cropHeight))
     Color.black.opacity(0.63).frame(height:inset)
    }
   }.allowsHitTesting(false)
  }
 }
 var speechInspector:some View {
  VStack(alignment:.leading,spacing:10) {
   if m.cinemaEnabled {
    Picker("Редактор",selection:$cinemaTab){Text("Речь").tag(0);Text("Эффекты").tag(1)}
     .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Редактор")
   }
   if m.cinemaEnabled && cinemaTab==1 {
    CinemaPlannerPanel(m:m)
   } else {
    HStack {Text("Субтитры").font(.headline);Spacer();Text("\(m.rows.count) фраз").font(.caption).foregroundStyle(.secondary);Toggle("Проверить",isOn:$m.filtered).toggleStyle(.button).controlSize(.small)}
    HStack {TextField("Найти текст",text:$search).textFieldStyle(.roundedBorder);Button("Заменить…"){replacement="";replacing=true}.disabled(search.isEmpty);if !search.isEmpty{Button {search=""} label:{Image(systemName:"xmark.circle")}.help("Сбросить поиск")}}
    Text("Нажмите слово для акцента; время — для прослушивания.").font(.caption2).foregroundStyle(.secondary)
    ScrollView {LazyVStack(spacing:6){ForEach(m.rows.indices,id:\.self){i in row(i)}}}
   }
  }.padding(12).frame(minWidth:350,maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(studioPanel)
 }
 var monitor:some View {
  VStack(spacing:6) {
   HStack {
    Label(m.showing.isEmpty ? "Предпросмотр":m.showing,systemImage:"play.rectangle").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    Spacer()
    if m.timelineLoading {ProgressView().controlSize(.small)}
    if m.timeline != nil {Button {m.timelinePreview(at:m.playhead)} label:{Image(systemName:"film")}.help("Открыть живой предпросмотр ленты")}
   }
   GeometryReader {g in
    if let p=m.player {
     if m.showing=="Речь" {
      VStack {Image(systemName:"waveform").font(.system(size:44)).foregroundStyle(gold);VideoPlayer(player:p).frame(height:64);Text("Прослушивание речи").font(.caption).foregroundStyle(.secondary)}.frame(maxWidth:.infinity,maxHeight:.infinity)
     } else {
      let h=min(g.size.height,g.size.width*16/9)
      ZStack {
       VideoPlayer(player:p).frame(width:h*9/16,height:h)
       if m.showing=="Монтажная лента",m.hasMediaTracks {
        MediaCanvas(document:m.mediaTracks,frame:m.playhead,playing:m.playing,canvas:CGSize(width:h*9/16,height:h),handContext:m.timeline.map{HandTrackingContext(timeline:$0,sources:m.plan?.clips ?? [],options:m.options,captionsOnly:m.captionsOnly,job:m.job)})
       }
      }.frame(width:h*9/16,height:h)
       .overlay {cropOverlay()}.clipShape(RoundedRectangle(cornerRadius:8))
       .frame(maxWidth:.infinity,maxHeight:.infinity)
     }
    } else {
     VStack(spacing:8){Image(systemName:"film").font(.largeTitle).foregroundStyle(.secondary);Text("Готовим предпросмотр").font(.caption).foregroundStyle(.secondary)}
      .frame(maxWidth:.infinity,maxHeight:.infinity)
    }
   }.background(Color.black.opacity(0.42),in:RoundedRectangle(cornerRadius:8))
   HStack(spacing:8) {
    if let p=m.player {
     Button {if p.rate == 0 {p.play();m.playing=true}else{p.pause();m.playing=false}} label:{Image(systemName:m.playing ? "pause.fill":"play.fill")}.help("Воспроизведение / пауза")
    }
    Text(seconds(m.playhead)+" / "+seconds(m.editTotal)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
    Spacer(minLength:2)
    Picker("Рамка Instagram",selection:$instagramCrop){Text("9:16").tag(0);Text("3:4").tag(1);Text("4:5").tag(2);Text("Reels").tag(3)}
     .pickerStyle(.segmented).labelsHidden().frame(maxWidth:195).accessibilityLabel("Рамка Instagram").help("Reels показывает расположение кнопок и подписи; не попадает в MP4.")
   }
   Text(m.showing=="Монтажная лента" ? "Живая лента · точные титры, звук и цвет в пробе":"Предпросмотр результата · рамки не попадают в видео")
    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
  }.padding(12).frame(minWidth:238,idealWidth:285,maxWidth:340,maxHeight:.infinity)
 }
 @ViewBuilder var timelinePane:some View {
  if let doc=m.timeline,!m.trialMode {
   VStack(alignment:.leading,spacing:0) {
    HStack(spacing:9) {
     Picker("Дорожки",selection:$laneTab) {
      Text("Основная лента").tag(0)
      Text(m.hasMediaTracks ? "Доп. дорожки · \(m.mediaTracks.items.count)":"Доп. дорожки").tag(1)
     }.pickerStyle(.segmented).labelsHidden().frame(width:285)
     Spacer(minLength:8)
     if laneTab==1 {
      Text("Видео · изображения · аудио").font(.caption).foregroundStyle(.secondary)
     } else if m.hasMediaTracks {
      Button {laneTab=1} label:{Label("Слои: \(m.mediaTracks.items.count)",systemImage:"square.3.layers.3d")}.font(.caption).buttonStyle(.borderless)
     }
    }.padding(.horizontal,13).padding(.top,8).padding(.bottom,5)
    Divider()
    ZStack {
     VStack(spacing:0) {
     if m.cinemaEnabled {
      Text("Для ручной нарезки основной ленты перейдите в базовый режим.").font(.caption).foregroundStyle(.secondary).padding(.horizontal,14)
     }
     TimelineEditor(document:Binding(get:{m.timeline ?? doc},set:{m.timeline=$0}),rows:$m.rows,busy:m.busy || m.installed || m.cinemaEnabled,playhead:m.playhead,sources:m.plan?.clips ?? [],onSeek:{frame,clip in m.seekTimeline(frame,clip)},onChange:{m.timelineDidChange()})
     }.opacity(laneTab==0 ? 1:0).allowsHitTesting(laneTab==0).accessibilityHidden(laneTab != 0)
     VStack(spacing:0) {
     if m.mediaTracksInvalid {
      Label("Файл дополнительных дорожек повреждён; исходный проект сохранён.",systemImage:"exclamationmark.triangle").font(.callout).padding()
     } else {
      MediaTrackEditor(document:$m.mediaTracks,total:m.editTotal,playhead:m.playhead,busy:m.busy || m.installed,onChange:{m.mediaDidChange()},onSeek:{m.seekMedia($0)},handContext:HandTrackingContext(timeline:doc,sources:m.plan?.clips ?? [],options:m.options,captionsOnly:m.captionsOnly,job:m.job),onTrackStart:{m.player?.pause()})
     }
     }.opacity(laneTab==1 ? 1:0).allowsHitTesting(laneTab==1).accessibilityHidden(laneTab != 1)
    }
   }.frame(height:laneTab==0 ? 270:310).background(studioPanel)
  } else if m.trialMode {
   Label("Пробные Reels: исходная длина и монтаж сохраняются.",systemImage:"rectangle.stack").font(.caption).foregroundStyle(.secondary).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(studioPanel)
  }
 }
 var editor:some View {
  VStack(spacing:0) {
   HStack(spacing:0){
    monitor;Divider()
    if showEditorAssistant {
     EditorAssistantPanel(m:m,onClose:{showEditorAssistant=false},onMediaAdded:{laneTab=1;showTimeline=true})
      .id(m.job)
    } else {speechInspector}
   }
    .frame(maxHeight:.infinity)
   if showTimeline {Divider();timelinePane}
  }.frame(maxWidth:.infinity,maxHeight:.infinity)
 }
 var header:some View {
  HStack(spacing:12) {
   Image(systemName:"rectangle.stack.badge.play.fill").font(.system(size:23,weight:.semibold)).foregroundStyle(gold)
   VStack(alignment:.leading,spacing:1) {
    Text("ReelCut").font(.system(size:18,weight:.bold))
    Text("STUDIO").font(.system(size:9,weight:.semibold)).tracking(2).foregroundStyle(.secondary)
   }
   Divider().frame(height:24)
   Text(m.label).font(.system(size:12,weight:.medium)).lineLimit(1).foregroundStyle(.secondary)
   Spacer()
   if m.plan != nil && !m.pending {
    Button {showMCP=true} label:{Label(bridge.pending != nil ? "MCP •" : bridge.enabled ? "MCP ✓":"MCP",systemImage:"link")}.buttonStyle(.bordered).disabled(m.busy)
    Button {showEditorAssistant.toggle()} label:{Label(showEditorAssistant ? "К речи":"Чат-режиссёр",systemImage:"sparkles")}.buttonStyle(.bordered).disabled(m.busy || m.installed)
    Button {showTimeline.toggle()} label:{Label(showTimeline ? "Скрыть ленту":"Показать ленту",systemImage:"timeline.selection")}.help("Увеличить область предпросмотра")
    Button { m.saveEdits(); m.reset() } label:{Label("Новый проект",systemImage:"plus")}.disabled(m.busy)
    if m.trialMode {
     Button {m.go("trials")} label:{Label("3 пробных Reels",systemImage:"rectangle.stack")}.buttonStyle(.borderedProminent).disabled(m.busy || !m.options.validTrialTitles)
    } else {
     Button {m.go("preview")} label:{Label("Проба",systemImage:"play.rectangle")}.disabled(m.busy)
     Button {m.export(createProject:projectOnExport)} label:{Label("Экспорт \(m.options.exportResolutionLabel)",systemImage:"square.and.arrow.down")}.buttonStyle(.borderedProminent).disabled(m.busy || m.installed)
    }
   }
   Button {showHelp=true} label:{Image(systemName:"questionmark.circle").font(.title3)}.buttonStyle(.plain).help("Справка")
  }.padding(.horizontal,15).frame(height:48).background(studioPanel)
 }
 var body:some View {
  VStack(spacing:0) {
   header;Divider()
   HStack(spacing:0){panel;Divider();if m.plan==nil{if m.paths.count>1{QueuePanel(m:m)}else{welcome}}else if m.reviewing{PausePanel(m:m)}else if m.pending{TakesPanel(m:m)}else{editor}}.disabled(m.busy)
   Divider()
   HStack {if m.busy {ProgressView(value:m.progress).frame(width:140)};Text(m.error.isEmpty ? m.status:m.error).foregroundStyle(m.error.isEmpty ? Color.primary:.orange).textSelection(.enabled).lineLimit(3);Spacer()
    if m.busy {Button("Стоп"){m.proc?.terminate()}.disabled(m.proc?.arguments?.last=="install" || m.proc?.arguments?.last=="restore" || m.proc?.arguments?.last=="handoff")}
    Button {m.openProjects()} label:{Label("Папка всех проектов",systemImage:"folder")}.help("Открыть в Finder все сборки ReelCut · "+movies.path)
   }.padding(12)
  }.frame(minWidth:1020,minHeight:680).background(studioBackground).preferredColorScheme(.dark).tint(gold)
  .onChange(of:m.rows){_,_ in m.saveEdits()}.onChange(of:m.options){_,_ in m.saveEdits()}
  .onReceive(Timer.publish(every:2,on:.main,in:.common).autoconnect()){_ in bridge.tick(m)}
  .onDisappear{bridge.revoke()}
  .onChange(of:m.job){_,_ in bridge.revoke();showEditorAssistant=false;cinemaTab=m.cinemaEnabled ? 1 : 0;laneTab=0;showTimeline=true}
  .onChange(of:m.plan?.total){_,_ in if m.hasMediaTracks {laneTab=1}}
  .onChange(of:m.plan?.total){_,_ in if m.cinemaEnabled {cinemaTab=1}}
  .sheet(isPresented:Binding(get:{editing != nil},set:{if !$0{editing=nil}})){
   VStack(alignment:.leading,spacing:16){
    Text("Исправить субтитр").font(.title2.bold())
    TextField("Введите текст реплики",text:$draft,axis:.vertical).lineLimit(1...4).font(.title3).textFieldStyle(.roundedBorder)
    Text("Можно вводить латиницу и кириллицу, например Black Croc.").foregroundStyle(.secondary)
    HStack{Spacer();Button("Отмена"){editing=nil}.keyboardShortcut(.cancelAction)
     Button("Сохранить"){if let i=editing{m.rows[i].updateText(draft);m.rows[i].uncertain=false;m.sampleFrame=m.rows[i].start;m.saveEdits()};editing=nil}.keyboardShortcut(.defaultAction)}
   }.padding(24).frame(width:470)
  }
  .sheet(isPresented:$showStyleLibrary){StyleLibraryPanel(m:m,onClose:{showStyleLibrary=false})}
  .sheet(isPresented:$showMCP){MCPBridgePanel(m:m,bridge:bridge,onClose:{showMCP=false})}
  .sheet(isPresented:$replacing){
   VStack(alignment:.leading,spacing:16){
    Text("Замена во всех субтитрах").font(.title2.bold())
    TextField("Найти",text:$search);TextField("Заменить на",text:$replacement)
    Text("Совпавших реплик: \(m.rows.filter{$0.text.localizedCaseInsensitiveContains(search)}.count)").foregroundStyle(.secondary)
    HStack{Spacer();Button("Отмена"){replacing=false}.keyboardShortcut(.cancelAction)
     Button("Заменить все"){for i in m.rows.indices {let result=m.rows[i].text.replacingOccurrences(of:search,with:replacement,options:.caseInsensitive);m.rows[i].updateText(result)};m.saveEdits();search="";replacing=false}.disabled(search.isEmpty || replacement.isEmpty).keyboardShortcut(.defaultAction)}
   }.padding(24).frame(width:450)
  }
  .alert(m.installed ? "Вернуть исходный проект?" : "Записать монтаж в «"+m.label+"»?",isPresented:$confirm){
   Button("Отмена",role:.cancel){};Button(m.installed ? "Восстановить":"Записать"){m.go(m.installed ? "restore":"install")}
  }message:{Text("Закройте проект в CapCut. Перед записью ReelCut сохранит копию. Если монтаж уже изменился, операция остановится.")}
  .sheet(isPresented:$showHelp){VStack(alignment:.leading,spacing:16){Text("Как работать с ReelCut").font(.title2.bold());Text("В меню «Паузы» выберите «Проверить вручную», чтобы настроить длину каждой паузы. Ползунок задаёт оставшееся время, стрелки меняют его на один кадр. Сравните «Оригинал» и «Результат». Выбор сохраняется автоматически. «Папка всех проектов» открывает сборки ReelCut в Finder.\n\nВключите «Только субтитры» перед разбором речи, чтобы оставить паузы, повторы и громкость исходника. Можно сохранить все фразы в SRT без рендера видео.\n\nДля точной сборки начните с вертикальных исходников или простой видеодорожки CapCut без переходов. Другие дорожки, фильтры и ключи в просмотр не входят. В базовом режиме кадр обрезается по центру.\n\nВ режиме «Динамичный» выберите «Авто» или задайте приближение и примерный интервал смены плана. Программа защищает края лица. Титры учитывают положение лиц на протяжении фразы.\n\nНовые клипы сортируются по имени. Дубли можно сравнить до монтажа. Для смены названия нажмите карандаш или используйте поиск и замену. Кнопка с плёнкой собирает фрагмент со звуком. «Громкость эффектов» меняет только звук акцентов. После изменения настроек снова нажмите «Фрагмент». Строка без выделения показывается по словам. Нажмите несколько слов, чтобы выделить их вместе. Повторное нажатие снимает выделение. Режим «Авто» ставит его за ведущим, если есть место.\n\nReel.mp4 — готовый ролик. Для ручного монтажа положите с нуля Clean.mp4, Accents.mov, Speech.srt и Sound.wav. Встроенный звук Clean уже содержит голос.\n\n«Продолжить в CapCut» создаёт отдельный проект и запускает CapCut. Выберите проект с именем, указанным внизу. Обычные титры можно редактировать, крупные акценты остаются прозрачными видеоклипами. Запись в исходный проект доступна для совместимого закрытого проекта. Копия before.json остаётся в папке сборки. Отмена доступна до изменения проекта в редакторе.");Button("Понятно"){showHelp=false}}.padding(28).frame(width:500)}
 }
}
#if !CINEMA_MODEL_TEST
@main struct ReelCut:App {
 var body:some Scene {Window("ReelCut",id:"main"){Studio()}.defaultSize(width:1220,height:800).windowResizability(.contentMinSize)}
}

#endif
