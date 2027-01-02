import SwiftUI
import AppKit
import Foundation
import CryptoKit

struct HandTrackingRange: Equatable {
    let path:String
    let sourceIndex:Int
    let sourceStart:Double
    let zoom:Double
    let count:Int
}
struct HandTrackingContext: Equatable {
    let timeline:TimelineDocument
    let sources:[TimelineSourceClip]
    let job:URL?
    let baseKey:String
    let allowed:Bool
    let unavailableReason:String?
    init(timeline:TimelineDocument,sources:[TimelineSourceClip],options:Options,captionsOnly:Bool,job:URL?=nil) {
        self.timeline=timeline;self.sources=sources;self.job=job
        var reason:String?
        if !timeline.valid(for:sources) || !sources.allSatisfy({$0.start.isFinite && $0.start>=0 && $0.start<=86400 && ($0.z ?? 1).isFinite && (1...3).contains($0.z ?? 1)}) {
            reason="Основная лента недоступна."
        } else if !captionsOnly,(options.dynamic==true || options.cinematic==true),options.framing ?? true {
            reason="Выключите «Чередовать крупность» для точной привязки."
        } else if !captionsOnly,options.cinematic==true,(options.cinema ?? []).contains(where:{$0.ai && !($0.result ?? "").isEmpty}) {
            reason="Привязка недоступна с заменой исходного видео AI-вставкой."
        }
        unavailableReason=reason;allowed=reason==nil
        if timeline.valid(for:sources),sources.allSatisfy({$0.start.isFinite && $0.start>=0 && $0.start<=86400 && ($0.z ?? 1).isFinite && (1...3).contains($0.z ?? 1)}) {
            func micros(_ v:Double)->String {String(Int64(floor(v*1_000_000+0.5)))}
            let a=sources.map {s in
                [Data(s.path.utf8).base64EncodedString(),micros(s.start),micros(s.z ?? 1),String(s.n),String(s.at)].joined(separator:":")
            }.joined(separator:"\n")
            let b=timeline.clips.map{"\($0.source):\($0.start):\($0.count)"}.joined(separator:"\n")
            baseKey=SHA256.hash(data:Data(("R1\n"+a+"\n--\n"+b).utf8)).map{String(format:"%02x",$0)}.joined()
        }else{baseKey=""}
    }
    func reason(for item:MediaTrackItem)->String? {
        if let unavailableReason{return unavailableReason}
        if !item.isVisual{return "Привязываются только фото и видео."}
        if !(6...HandTrackBinding.maximumFrames).contains(item.count) {return "Укажите слой длиной от 0,2 до 15 с."}
        if item.start<0 || item.end>timeline.total{return "Слой должен целиком помещаться на основной ленте."}
        guard let clip=timeline.clip(at:item.start),item.end<=timeline.position(of:clip)+clip.count else{
            return "Привязка работает в пределах одной непрерывной склейки."
        }
        return nil
    }
    func range(for item:MediaTrackItem)->HandTrackingRange? {
        guard reason(for:item)==nil,let clip=timeline.clip(at:item.start),sources.indices.contains(clip.source) else{return nil}
        let source=sources[clip.source]
        let rel=clip.start+item.start-timeline.position(of:clip)
        return .init(path:source.path,sourceIndex:clip.source,sourceStart:source.start+Double(rel)/30,zoom:source.z ?? 1,count:item.count)
    }
    func stamp(for range:HandTrackingRange)throws->[Int64] {
        guard let job,
            let object=try JSONSerialization.jsonObject(with:Data(contentsOf:job.appendingPathComponent("plan.json"))) as? [String:Any],
            let clips=object["clips"] as? [[String:Any]],clips.indices.contains(range.sourceIndex),
            clips[range.sourceIndex]["path"] as? String == range.path,
            let stamp=clips[range.sourceIndex]["stamp"] as? [NSNumber],stamp.count==2 else{
            throw HandTrackingError("Не удалось проверить исходный файл. Повторите анализ речи.")
        }
        return stamp.map{$0.int64Value}
    }
}
struct HandTrackingError: LocalizedError {
    let message:String
    init(_ message:String){self.message=message}
    var errorDescription:String? {message}
}
struct HandPalm:Codable,Equatable {
    let x:Double,y:Double,confidence:Double
}
struct HandScanFrame:Codable,Equatable {
    let frame:Int
    let palms:[HandPalm]
}
struct HandScan:Decodable {
    let preview:String
    let frames:[HandScanFrame]
    var previewImage:NSImage? {Data(base64Encoded:preview).flatMap(NSImage.init(data:))}
    func validated(count:Int)->Bool {
        let expected=Array(stride(from:0,to:count,by:3))
        let indices=expected.last==count-1 ? expected:expected+[count-1]
        return frames.map(\.frame)==indices && preview.utf8.count<=800_000 && frames.allSatisfy {frame in
            frame.palms.count<=2 && frame.palms.allSatisfy {p in
                [p.x,p.y,p.confidence].allSatisfy{$0.isFinite && (0...1).contains($0)} && p.confidence>=0.45
            }
        }
    }
    /// Keep a conservative identity track: no prediction after loss, no jump
    /// to the other hand when association is ambiguous.
    func binding(selection:Int,key:String,start:Int,count:Int)->HandTrackBinding? {
        guard validated(count:count),let first=frames.first,first.palms.indices.contains(selection) else{return nil}
        var previous=first.palms[selection]
        var points=[HandTrackPoint(frame:0,x:previous.x,y:previous.y)]
        for frame in frames.dropFirst() {
            let pairs=frame.palms.map{(p:$0,d:hypot($0.x-previous.x,$0.y-previous.y))}.sorted{$0.d<$1.d}
            guard let nearest=pairs.first,nearest.d<=0.14 else{break}
            if pairs.count>1 && pairs[1].d-nearest.d<0.045 {break}
            previous=nearest.p
            let last=points.last!
            points.append(.init(frame:frame.frame,x:0.78*previous.x+0.22*last.x,y:0.78*previous.y+0.22*last.y))
        }
        let track=HandTrackBinding(baseKey:key,start:start,count:count,points:points)
        return track.valid(start:start,count:count) ? track:nil
    }
}
private struct HandScanReply:Decodable {let error:String}
private final class HandScanProcess:@unchecked Sendable {
    private let lock=NSLock()
    private var task:Process?
    private var cancelled=false
    func launch(_ p:Process)throws {
        lock.lock();defer{lock.unlock()}
        guard !cancelled else{throw CancellationError()}
        try p.run();task=p
    }
    func cancel(){
        lock.lock();defer{lock.unlock()}
        cancelled=true
        if let task,task.isRunning {task.terminate()}
    }
}
enum LocalHandScanner {
    static func scan(range:HandTrackingRange,stamp:[Int64]) async throws -> HandScan {
        let control=HandScanProcess()
        return try await withTaskCancellationHandler(operation:{
        try await Task.detached(priority:.userInitiated) {
            guard let root=Bundle.main.resourceURL else{throw HandTrackingError("Не найден локальный трекер.")}
            let task=Process(),out=Pipe()
            task.executableURL=URL(fileURLWithPath:"/opt/homebrew/opt/python@3.13/bin/python3.13")
            let sec=String(format:"%.9f",locale:Locale(identifier:"en_US_POSIX"),range.sourceStart)
            let zoom=String(format:"%.9f",locale:Locale(identifier:"en_US_POSIX"),range.zoom)
            task.arguments=["-E","-s","-B",root.appendingPathComponent("engine/hand_tracking.py").path,range.path,sec,zoom,String(range.count),String(stamp[0]),String(stamp[1])]
            task.environment=["PATH":"/opt/homebrew/bin:/usr/bin:/bin","HOME":home.path,"LANG":"en_US.UTF-8"]
            task.standardOutput=out;task.standardError=FileHandle.nullDevice
            try control.launch(task)
            let data=out.fileHandleForReading.readDataToEndOfFile();task.waitUntilExit()
            if task.terminationStatus != 0,let reply=try? JSONDecoder().decode(HandScanReply.self,from:data) {throw HandTrackingError(reply.error)}
            guard task.terminationStatus==0,data.count<=1_200_000,
                  let result=try? JSONDecoder().decode(HandScan.self,from:data),result.validated(count:range.count) else {
                throw HandTrackingError("Не удалось распознать руку в выбранном фрагменте.")
            }
            return result
        }.value
        },onCancel:{control.cancel()})
    }
}

struct HandTrackingPanel:View {
    let item:MediaTrackItem
    let context:HandTrackingContext
    let onConfirm:(HandTrackBinding)->Void
    let onClose:()->Void
    @State private var working=false
    @State private var result:HandScan?
    @State private var selected:Int?
    @State private var error=""
    @State private var task:Task<Void,Never>?
    private var binding:HandTrackBinding? {
        guard let selected,let result else{return nil}
        return result.binding(selection:selected,key:context.baseKey,start:item.start,count:item.count)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text("Привязать к руке").font(.title2.bold())
                    Text("Vision · локально · 10 измерений в секунду").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть"){task?.cancel();onClose()}
            }
            Divider()
            HStack(alignment:.top,spacing:20) {
                ZStack {
                    RoundedRectangle(cornerRadius:10).fill(.black.opacity(0.45))
                    if let result,let image=result.previewImage {
                        Image(nsImage:image).resizable().frame(width:216,height:384).clipShape(RoundedRectangle(cornerRadius:10))
                        if let binding {
                            Path {p in
                                for (i,v) in binding.points.enumerated() {
                                    let pt=CGPoint(x:v.x*216,y:v.y*384)
                                    if i==0 {p.move(to:pt)}else{p.addLine(to:pt)}
                                }
                            }.stroke(gold.opacity(0.9),style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round)).allowsHitTesting(false)
                        }
                        ForEach(Array((result.frames.first?.palms ?? []).enumerated()),id:\.offset){i,palm in
                            Button {selected=i} label:{
                                Text(String(i+1)).font(.callout.bold()).foregroundStyle(selected==i ? .black:.white)
                                    .frame(width:29,height:29).background(selected==i ? gold:.black.opacity(0.78),in:Circle())
                                    .overlay(Circle().strokeBorder(.white.opacity(0.8),lineWidth:1))
                            }.buttonStyle(.plain).position(x:max(18,min(198,palm.x*216)),y:max(18,min(366,palm.y*384)))
                            .accessibilityLabel("Рука \(i+1)")
                        }
                    } else {
                        VStack(spacing:10){if working {ProgressView()}else{Image(systemName:"hand.raised").font(.system(size:36)).foregroundStyle(.secondary)}
                            Text(working ? "Проверяю кадры…":"Первый кадр фрагмента").font(.caption).foregroundStyle(.secondary)}
                    }
                }.frame(width:216,height:384)
                VStack(alignment:.leading,spacing:12) {
                    Text(item.name).font(.headline).lineLimit(2)
                    Text("\(seconds(item.start)) — \(seconds(item.end)) · \(seconds(item.count))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text("Выберите руку на первом кадре. Графика последует за центром ладони. При исчезновении руки или неоднозначности слой скроется, исходное видео и звук останутся без изменений.").font(.callout)
                    if let result {
                        if (result.frames.first?.palms ?? []).isEmpty {
                            Label("На первом кадре рука не найдена. Сместите начало слоя на момент видимого жеста.",systemImage:"exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                        } else {
                            HStack {ForEach(Array((result.frames.first?.palms ?? []).enumerated()),id:\.offset){i,_ in
                                Button(selected==i ? "Рука \(i+1) ✓":"Рука \(i+1)") {selected=i}.tint(selected==i ? gold:nil)
                            }}
                            if let binding {
                                Label("Проверено \(seconds(binding.visibleCount)) из \(seconds(item.count))",systemImage:"checkmark.circle.fill").font(.callout).foregroundStyle(gold)
                                if binding.visibleCount<item.count {
                                    Text("После \(seconds(item.start+binding.visibleCount)) рука потеряна, слой будет скрыт.").font(.caption).foregroundStyle(.secondary)
                                }
                                Text("Линия на фото — измеренная траектория. После привязки проверьте движение на монтажной ленте; X/Y меняют смещение относительно ладони.").font(.caption).foregroundStyle(.secondary)
                            } else if selected != nil {
                                Text("Надёжная траектория слишком короткая. Выберите другую руку или измените начало фрагмента.").font(.callout).foregroundStyle(.orange)
                            } else {Text("Выберите номер руки.").font(.caption).foregroundStyle(.secondary)}
                        }
                    }
                    if !error.isEmpty {Text(error).font(.caption).foregroundStyle(.orange)}
                    Spacer(minLength:0)
                    HStack {
                        Button(result==nil ? "Найти руки":"Повторить"){begin()}.disabled(working)
                        Button("Подтвердить привязку"){
                            if let binding {onConfirm(binding)}
                        }.buttonStyle(.borderedProminent).disabled(working || binding==nil)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Divider()
            Text("Привязка относится к текущей склейке. Изменение начала/длительности слоя сбросит её с возможностью отмены; изменение основной ленты требует нового трекинга.").font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(width:650,height:520)
        .onDisappear{task?.cancel()}
    }
    private func begin() {
        guard let range=context.range(for:item) else{error=context.reason(for:item) ?? "Выберите непрерывный фрагмент.";return}
        do {
            let stamp=try context.stamp(for:range)
            selected=nil;result=nil;error="";working=true
            task=Task {
                do {
                    let reply=try await LocalHandScanner.scan(range:range,stamp:stamp)
                    if !Task.isCancelled{result=reply;working=false}
                } catch {if !Task.isCancelled{self.error=error.localizedDescription;working=false}}
            }
        }catch{self.error=error.localizedDescription}
    }
}
