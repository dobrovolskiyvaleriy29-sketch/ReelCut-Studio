import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import ImageIO

extension MediaTrackKind {
    var title:String {
        switch self {case .image:return "Фото";case .video:return "Видео";case .audio:return "Звук"}
    }
    var icon:String {
        switch self {case .image:return "photo";case .video:return "film";case .audio:return "waveform"}
    }
    var color:Color {
        switch self {
        case .image:return Color(red:0.34,green:0.45,blue:0.64)
        case .video:return Color(red:0.26,green:0.50,blue:0.52)
        case .audio:return Color(red:0.34,green:0.50,blue:0.34)
        }
    }
    var contentTypes:[UTType] {
        switch self {
        case .image:return [.png,.jpeg,.heic,UTType(filenameExtension:"heif") ?? .heic]
        case .video:return [.mpeg4Movie,.quickTimeMovie]
        case .audio:return [.mp3,.wav,.aiff,.mpeg4Audio]
        }
    }
}

// An independent desktop panel for the shared media-track document. The
// preview/export adapter consumes the same normalized coordinates and
// frame intervals, so no UI-only edits or phantom placeholders exist.
struct MediaTrackEditor:View {
    @Binding var document:MediaTracksDocument
    var total:Int
    var playhead:Int
    var busy:Bool
    var onChange:()->Void
    var onSeek:(Int)->Void
    var handContext:HandTrackingContext?=nil
    var onTrackStart:()->Void={}
    @State private var trackingItem:MediaTrackItem?
    @State private var selection:String?
    @State private var zoom=22.0
    @State private var status=""
    @State private var importing=false
    @State private var importTask:Task<Void,Never>?
    @State private var dragID:String?
    @State private var dragFrames=0
    @State private var continuous=false
    @State private var expected:MediaTracksDocument?
    @State private var undo=[Snapshot]()
    @State private var inspectorImage:NSImage?
    private struct Snapshot {let doc:MediaTracksDocument;let selected:String?}
    private struct Lane:Identifiable {
        let kind:MediaTrackKind;let index:Int;let items:[MediaTrackItem]
        var id:String {kind.rawValue+"-"+String(index)}
        var title:String {kind.title+(index>0 ? " \(index+1)":"")}
    }
    private let laneHeight:CGFloat=32
    private let rulerHeight:CGFloat=22
    private let spacing:CGFloat=4
    private var selected:MediaTrackItem? {document.items.first{$0.id==selection}}
    private var extent:Int {max(1,max(total,document.maxEnd))}
    private var lanes:[Lane] {
        [MediaTrackKind.video,.image,.audio].flatMap { k in
            document.lanes(for:k).enumerated().map{Lane(kind:k,index:$0.offset,items:$0.element)}
        }
    }
    private var disabled:Bool {busy || importing}
    private var hiddenCount:Int {document.items.filter{$0.start>=total}.count}
    private var croppedCount:Int {document.items.filter{$0.start<total && $0.end>total}.count}

    private func record() {
        undo.append(.init(doc:document,selected:selection))
        if undo.count>30 {undo.removeFirst()}
    }
    private func write(_ next:MediaTracksDocument,notify:Bool=true) {
        expected=next;document=next
        if notify {onChange()}
    }
    private func mutate(_ action:(inout MediaTracksDocument)->Bool) {
        var next=document
        guard action(&next),next.valid(),next != document else{return}
        if !continuous {record()}
        let dropped=document.items.contains {before in
            guard before.handTrack != nil,let after=next.items.first(where:{$0.id==before.id}),after.handTrack==nil else{return false}
            return before.start != after.start || before.count != after.count || before.sourceStart != after.sourceStart
        }
        write(next,notify:!continuous)
        if dropped {status="Интервал изменён: привязка сброшена. Доступна отмена."}
    }
    private func adjust(_ operation:(inout MediaTrackItem)->Void) {
        guard var item=selected else{return}
        operation(&item)
        mutate{$0.update(item)}
    }
    private func choose(_ item:MediaTrackItem,seek:Bool = true) {
        selection=item.id
        if seek && item.start<total {onSeek(item.start)}
    }
    private func undoLast() {
        guard let last=undo.popLast()else{return}
        selection=last.selected;write(last.doc)
    }
    private func remove() {
        guard let item=selected else{return}
        mutate{$0.delete(item.id)}
        selection=document.items.last?.id
    }
    private func duplicate() {
        guard let item=selected else{return}
        var next=document
        let start=min(max(0,total-1),item.start+item.count)
        guard let id=next.duplicate(item.id,at:start)else{return}
        record();selection=id;write(next)
    }
    private func visualNeighbor(_ item:MediaTrackItem,forward:Bool)->Int? {
        guard let i=document.items.firstIndex(where:{$0.id==item.id}) else{return nil}
        let candidates=document.items.indices.filter{document.items[$0].isVisual && (forward ? $0>i:$0<i)}
        return (forward ? candidates.first:candidates.last).map{$0-i}
    }
    private func layer(_ forward:Bool) {
        guard let item=selected,let step=visualNeighbor(item,forward:forward)else{return}
        mutate{$0.reorder(item.id,by:step)}
    }
    private func beginSlider(_ active:Bool) {
        if active && !continuous {record();continuous=true}
        if !active && continuous {continuous=false;onChange()}
    }

    @MainActor private func selectMedia(_ kind:MediaTrackKind) {
        guard !disabled,total>0,document.items.count<MediaTracksDocument.maximumItems else{return}
        let panel=NSOpenPanel()
        panel.canChooseFiles=true;panel.canChooseDirectories=false
        panel.allowsMultipleSelection=true;panel.allowedContentTypes=kind.contentTypes
        panel.message="Выберите локальные файлы для дополнительной дорожки."
        guard panel.runModal() == .OK else{return}
        let urls=panel.urls,at=min(max(0,playhead),max(0,total-1))
        importing=true;status=""
        importTask=Task { @MainActor in
            var inserted=[MediaTrackItem](),failed=[String]()
            for url in urls.prefix(max(0,MediaTracksDocument.maximumItems-document.items.count)) {
                guard !Task.isCancelled else{break}
                do {
                    let sourceCount:Int
                    if kind == .image {
                        guard let image=CGImageSourceCreateWithURL(url as CFURL,nil),
                              CGImageSourceGetCount(image)>0 else{throw CocoaError(.fileReadCorruptFile)}
                        sourceCount=1
                    } else {
                        let asset=AVURLAsset(url:url)
                        let tracks=try await asset.loadTracks(withMediaType:kind == .video ? .video:.audio)
                        guard let track=tracks.first else{throw CocoaError(.fileReadCorruptFile)}
                        let duration=(try await track.load(.timeRange)).duration.seconds
                        guard duration.isFinite,duration>0 else{throw CocoaError(.fileReadCorruptFile)}
                        sourceCount=max(1,min(MediaTracksDocument.maximumSourceFrames,Int(min(duration,86400)*30)))
                    }
                    let rest=max(1,total-at)
                    let count=kind == .image ? min(90,rest):min(sourceCount,rest)
                    let item=MediaTrackItem(kind:kind,path:url.path,start:at,count:count,sourceCount:sourceCount)
                    if item.valid(){inserted.append(item)}else{failed.append(url.lastPathComponent)}
                } catch {failed.append(url.lastPathComponent)}
            }
            guard !Task.isCancelled else{importing=false;return}
            if !inserted.isEmpty {
                var next=document
                for item in inserted {_=next.add(item)}
                record();selection=inserted.last?.id;write(next)
                onSeek(at)
            }
            if !failed.isEmpty {status="Не удалось прочитать: "+failed.joined(separator:", ")}
            else if !inserted.isEmpty {status="Добавлено: \(inserted.count)"}
            importing=false;importTask=nil
        }
    }

    private func iconButton(_ symbol:String,help:String,enabled:Bool=true,action:@escaping()->Void)->some View {
        Button(action:action){Image(systemName:symbol).frame(width:16,height:15)}
            .buttonStyle(.bordered).disabled(!enabled || disabled).help(help).accessibilityLabel(help)
    }
    private func addButton(_ kind:MediaTrackKind)->some View {
        Button {selectMedia(kind)} label:{Label("+ "+kind.title,systemImage:kind.icon).font(.caption.weight(.medium))}
            .buttonStyle(.bordered).disabled(disabled || total<=0 || document.items.count>=MediaTracksDocument.maximumItems)
            .help("Добавить файл: "+kind.title)
    }
    private var toolbar:some View {
        HStack(spacing:7) {
            addButton(.video);addButton(.image);addButton(.audio)
            if importing {ProgressView().controlSize(.mini)}
            if !status.isEmpty {Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
            Spacer(minLength:4)
            if hiddenCount+croppedCount>0 {
                Label("Вне кадра: \(hiddenCount), обрезано: \(croppedCount)",systemImage:"exclamationmark.triangle.fill")
                    .foregroundStyle(gold).font(.caption).lineLimit(1)
                    .help("Исходные диапазоны сохранены. При удлинении основной ленты снова станут доступны.")
            }
            Text(seconds(max(0,min(total,playhead)))).foregroundStyle(gold).font(.caption.monospacedDigit())
            Image(systemName:"minus.magnifyingglass").font(.system(size:10))
            Slider(value:$zoom,in:8...100,step:2).frame(width:65).accessibilityLabel("Масштаб дополнительных дорожек")
            Image(systemName:"plus.magnifyingglass").font(.system(size:10))
            iconButton("arrow.uturn.backward",help:"Отменить правку дополнительных дорожек",enabled:!undo.isEmpty){undoLast()}
        }.controlSize(.small)
    }
    private func label(_ lane:Lane)->some View {
        HStack(spacing:5){Image(systemName:lane.kind.icon).foregroundStyle(lane.kind.color);Text(lane.title).lineLimit(1)}
            .font(.caption).foregroundStyle(.secondary).frame(width:73,height:laneHeight,alignment:.leading)
    }
    private func ruler(width:CGFloat,scale:CGFloat)->some View {
        Canvas {ctx,size in
            let ds=scale*30 < 20 ? 10:scale*30 < 45 ? 5:scale*30 < 95 ? 2:1
            for f in stride(from:0,through:extent,by:ds*30) {
                let x=CGFloat(f)*scale
                var p=Path();p.move(to:CGPoint(x:x,y:12));p.addLine(to:CGPoint(x:x,y:22))
                ctx.stroke(p,with:.color(.white.opacity(0.22)),lineWidth:1)
                if x<size.width-25 {ctx.draw(Text(String(format:"%02d:%02d",f/1800,f/30%60)).font(.system(size:9,design:.monospaced)).foregroundStyle(.secondary),at:CGPoint(x:x+3,y:6),anchor:.leading)}
            }
        }
        .frame(width:width,height:rulerHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0).onEnded {v in
            guard !disabled,total>0 else{return}
            onSeek(max(0,min(total-1,Int((v.location.x/scale).rounded()))))
        })
        .accessibilityLabel("Шкала времени дополнительных дорожек").accessibilityValue(seconds(playhead))
    }
    private func tile(_ item:MediaTrackItem,scale:CGFloat)->some View {
        let x=CGFloat(item.start+(dragID==item.id ? dragFrames:0))*scale
        let w=max(1,CGFloat(item.count)*scale)
        let active=selection==item.id
        return Button {choose(item)} label:{
            ZStack(alignment:.leading) {
                RoundedRectangle(cornerRadius:4).fill(item.kind.color.opacity(item.start>=total ? 0.32:0.9))
                if w>28 {
                    HStack(spacing:5){Image(systemName:item.kind.icon);Text(item.name).lineLimit(1).truncationMode(.middle)}
                        .font(.system(size:10,weight:.medium)).padding(.horizontal,6)
                }
                RoundedRectangle(cornerRadius:4).strokeBorder(active ? gold:.white.opacity(0.14),lineWidth:active ? 1.5:0.5)
            }
            .frame(width:w,height:laneHeight-2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.white).disabled(disabled)
        .offset(x:x,y:1)
        .simultaneousGesture(DragGesture(minimumDistance:5,coordinateSpace:.global)
            .onChanged {v in
                guard !disabled else{return}
                selection=item.id;dragID=item.id
                let newStart=max(0,min(MediaTracksDocument.maximumFrames-item.count,item.start+Int((v.translation.width/scale).rounded())))
                dragFrames=newStart-item.start
            }
            .onEnded {_ in
                guard dragID==item.id else{return}
                let newStart=item.start+dragFrames
                dragID=nil;dragFrames=0
                mutate{$0.move(item.id,to:newStart)}
                if newStart<total {onSeek(newStart)}
            })
        .help(item.name+" · "+seconds(item.start)+" → "+seconds(item.end)+" · Перетащите для перемещения")
        .accessibilityLabel(item.kind.title+" "+item.name+" с "+seconds(item.start))
    }
    private func laneView(_ lane:Lane,width:CGFloat,scale:CGFloat)->some View {
        ZStack(alignment:.topLeading) {
            RoundedRectangle(cornerRadius:4).fill(.white.opacity(0.045)).frame(width:width,height:laneHeight)
            if lane.items.isEmpty {
                Text("Добавьте "+(lane.kind == .image ? "фотографию":lane.kind == .video ? "видео":"аудиофайл"))
                    .font(.system(size:10)).foregroundStyle(.secondary).padding(.leading,9).frame(height:laneHeight)
            }
            ForEach(lane.items){tile($0,scale:scale)}
            if extent>total {
                Rectangle().fill(.black.opacity(0.33)).frame(width:max(0,CGFloat(extent-total)*scale),height:laneHeight)
                    .offset(x:CGFloat(total)*scale).allowsHitTesting(false)
            }
            Rectangle().fill(gold).frame(width:1,height:laneHeight)
                .offset(x:CGFloat(max(0,min(total,playhead)))*scale).allowsHitTesting(false)
        }
        .frame(width:width,height:laneHeight,alignment:.leading)
    }
    private var trackArea:some View {
        GeometryReader {geo in
            let timelineWidth=max(150,geo.size.width-82)
            let scale=max(CGFloat(zoom/30),timelineWidth/CGFloat(extent))
            let width=max(timelineWidth,CGFloat(extent)*scale)
            // The enclosing vertical scroll keeps row labels and the
            // horizontal timeline synchronized, including overlapping items.
            ScrollView(.vertical) {
                HStack(alignment:.top,spacing:8) {
                    VStack(alignment:.leading,spacing:spacing) {
                        Text("30 кадров/с").font(.system(size:9)).foregroundStyle(.secondary).frame(height:rulerHeight)
                        ForEach(lanes){label($0)}
                    }
                    ScrollView(.horizontal) {
                        VStack(alignment:.leading,spacing:spacing) {
                            ZStack(alignment:.topLeading) {
                                ruler(width:width,scale:scale)
                                Rectangle().fill(gold).frame(width:1,height:rulerHeight)
                                    .offset(x:CGFloat(max(0,min(total,playhead)))*scale).allowsHitTesting(false)
                            }
                            ForEach(lanes){laneView($0,width:width,scale:scale)}
                        }
                    }
                }
            }
        }
    }

    // Fine timing: editable seconds plus one-frame steppers. The setter
    // always enforces source bounds and maximum timeline clock.
    private func timing(_ title:String,value:Int,range:ClosedRange<Int>,set:@escaping(Int)->Void)->some View {
        Stepper(value:Binding(get:{value},set:set),in:range) {
            HStack(spacing:4){
                Text(title).font(.caption).lineLimit(1)
                Spacer(minLength:2)
                TextField("0.00",value:Binding(get:{Double(value)/30},set:{v in
                    guard v.isFinite else{return}
                    let frame=Int(max(Double(range.lowerBound),min(Double(range.upperBound),v*30)).rounded())
                    set(frame)
                }),format:.number.precision(.fractionLength(2)))
                    .font(.caption.monospacedDigit()).multilineTextAlignment(.trailing).frame(width:51)
                    .textFieldStyle(.roundedBorder).accessibilityLabel(title+" в секундах")
                Text("с").font(.caption2).foregroundStyle(.secondary)
            }
        }.controlSize(.small).disabled(disabled).help("Введите секунды или измените на один кадр")
    }

    private func propertySlider(_ title:String,value:Double,range:ClosedRange<Double>,set:@escaping(Double)->Void)->some View {
        HStack(spacing:4) {
            Text(title).font(.caption).frame(width:72,alignment:.leading)
            Slider(value:Binding(get:{value},set:set),in:range,step:0.01,onEditingChanged:beginSlider)
                .accessibilityLabel(title).disabled(disabled)
            Text("\(Int((value*100).rounded()))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width:32,alignment:.trailing)
        }
    }
    private func updateStart(_ v:Int) {
        adjust{$0.start=max(0,min(MediaTracksDocument.maximumFrames-$0.count,v))}
    }
    private func updateCount(_ v:Int) {
        adjust { item in
            let maxCount=min(MediaTracksDocument.maximumFrames-item.start,item.kind == .image ? MediaTracksDocument.maximumFrames:item.sourceCount-item.sourceStart)
            item.count=max(1,min(maxCount,v))
        }
    }
    private func updateSourceStart(_ v:Int) {
        adjust {item in
            guard item.kind != .image else{return}
            item.sourceStart=max(0,min(item.sourceCount-1,v))
            item.count=min(item.count,item.sourceCount-item.sourceStart)
        }
    }
    private func thumbnail(_ item:MediaTrackItem)->some View {
        ZStack {
            RoundedRectangle(cornerRadius:5).fill(.white.opacity(0.055))
            if let img=inspectorImage {Image(nsImage:img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:4))}
            else {Image(systemName:item.kind.icon).foregroundStyle(item.kind.color).font(.system(size:22))}
        }
        .frame(width:45,height:43)
        .task(id:item.id+"-"+String(item.sourceStart)) {
            inspectorImage=nil
            if item.kind == .image {inspectorImage=NSImage(contentsOfFile:item.path)}
            else if item.kind == .video {
                let generator=AVAssetImageGenerator(asset:AVURLAsset(url:URL(fileURLWithPath:item.path)))
                generator.appliesPreferredTrackTransform=true;generator.maximumSize=CGSize(width:140,height:140)
                if let cg=try? await generator.image(at:CMTime(value:Int64(item.sourceStart),timescale:30)).image,!Task.isCancelled {
                    inspectorImage=NSImage(cgImage:cg,size:.zero)
                }
            }
        }
    }
    private func handControls(_ item:MediaTrackItem)->some View {
        let reason=handContext?.reason(for:item) ?? (handContext==nil ? "Основная лента недоступна.":nil)
        let stale=item.handTrack != nil && (handContext?.allowed != true || handContext?.baseKey != item.handTrack?.baseKey)
        return VStack(alignment:.leading,spacing:4) {
            HStack {
                Button(item.handTrack == nil ? "Привязать к руке":"Пересчитать привязку") {
                    guard reason==nil,!disabled else{return}
                    onTrackStart();trackingItem=item
                }.controlSize(.small).disabled(disabled || reason != nil)
                if item.handTrack != nil {
                    Button("Сбросить"){adjust{$0.handTrack=nil};status="Привязка сброшена. Доступна отмена."}
                        .controlSize(.small).disabled(disabled)
                }
            }
            if stale {
                Label("Лента изменилась. Сбросьте или пересчитайте привязку.",systemImage:"exclamationmark.triangle")
                    .font(.caption2).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            } else if let track=item.handTrack {
                Label("Рука · \(seconds(track.visibleCount)) / \(seconds(item.count))",systemImage:"hand.raised.fill")
                    .font(.caption2).foregroundStyle(gold)
                if track.visibleCount<item.count {Text("После потери руки слой скрыт.").font(.caption2).foregroundStyle(.secondary)}
                Text("X/Y — смещение относительно ладони.").font(.caption2).foregroundStyle(.secondary)
            }
            if let reason {Text(reason).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
        }
    }
    private func inspector(_ item:MediaTrackItem)->some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:6) {
                thumbnail(item)
                VStack(alignment:.leading,spacing:3) {
                    Text(item.name).font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    if item.start>=total {Text("Вне основной ленты").font(.caption2).foregroundStyle(gold)}
                    else if item.end>total {Text("До конца будет обрезан").font(.caption2).foregroundStyle(gold)}
                    else {Text(item.kind.title+" · "+seconds(item.count)).font(.caption2).foregroundStyle(.secondary)}
                }
                Spacer(minLength:2)
                iconButton("plus.square.on.square",help:"Дублировать выбранный элемент",enabled:document.items.count<MediaTracksDocument.maximumItems){duplicate()}
                iconButton("trash",help:"Удалить выбранный элемент"){remove()}
            }
            if item.isVisual {
                HStack(spacing:5) {
                    Text("Слой").font(.caption).foregroundStyle(.secondary)
                    iconButton("arrow.down",help:"На слой назад",enabled:visualNeighbor(item,forward:false) != nil){layer(false)}
                    iconButton("arrow.up",help:"На слой вперёд",enabled:visualNeighbor(item,forward:true) != nil){layer(true)}
                    Spacer()
                    Text("Настройте положение ползунками").font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if item.isVisual {handControls(item)}
            Divider()
            timing("Начало",value:item.start,range:0...max(0,MediaTracksDocument.maximumFrames-item.count),set:updateStart)
            timing("Длительность",value:item.count,range:1...max(1,min(MediaTracksDocument.maximumFrames-item.start,item.kind == .image ? MediaTracksDocument.maximumFrames:item.sourceCount-item.sourceStart)),set:updateCount)
            if item.kind != .image {
                timing("Источник: вход",value:item.sourceStart,range:0...max(0,item.sourceCount-1),set:updateSourceStart)
                timing("Источник: выход",value:item.sourceStart+item.count,range:(item.sourceStart+1)...max(item.sourceStart+1,min(item.sourceCount,item.sourceStart+MediaTracksDocument.maximumFrames-item.start))){updateCount($0-item.sourceStart)}
            }
            if item.isVisual {
                Divider()
                propertySlider("По X",value:item.x,range:0...1){v in adjust{$0.x=v}}
                propertySlider("По Y",value:item.y,range:0...1){v in adjust{$0.y=v}}
                propertySlider("Масштаб",value:item.scale,range:0.1...1){v in adjust{$0.scale=v}}
                propertySlider("Прозрачн.",value:item.opacity,range:0...1){v in adjust{$0.opacity=v}}
                Button("По центру"){adjust{$0.x=0.5;$0.y=0.5}}.controlSize(.small).disabled(disabled)
            }
            if item.kind != .image {
                propertySlider("Громкость",value:item.volume,range:0...1){v in adjust{$0.volume=v}}
                if item.kind == .video {Text("Звук видео, если есть аудиопоток").font(.caption2).foregroundStyle(.secondary)}
            }
        }.padding(.trailing,5)
    }
    private var inspectorPanel:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:5) {
                Text("Материал").font(.caption.weight(.semibold))
                Spacer(minLength:4)
                Menu {
                    ForEach(document.items){item in Button(item.name){choose(item)}}
                }label:{Image(systemName:"list.bullet").font(.caption)}
                    .menuStyle(.borderlessButton).fixedSize().disabled(document.isEmpty)
                    .help("Выбрать любой добавленный материал")
            }
            if let item=selected {
                ScrollView(.vertical){inspector(item)}
            } else {
                Spacer(minLength:5)
                Label("Выберите элемент дорожки",systemImage:"cursorarrow.click")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer(minLength:5)
            }
        }.frame(width:245)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            toolbar
            HStack(alignment:.top,spacing:12) {
                trackArea
                Divider()
                inspectorPanel
            }.frame(maxHeight:.infinity)
            Text("Слои закреплены по времени ролика · перетаскивание меняет начало · обрезанные слои можно вернуть, удлинив основную ленту.")
                .font(.system(size:10)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal,14).padding(.vertical,7)
        .background(Color(red:0.085,green:0.09,blue:0.10))
        .onAppear {expected=document;if selection==nil {selection=document.items.first?.id}}
        .onChange(of:document) {_,value in
            if expected != value {undo=[];expected=value;trackingItem=nil}
            if !value.items.contains(where:{$0.id==selection}) {selection=value.items.first?.id}
        }
        .onChange(of:handContext){_,_ in trackingItem=nil}
        .sheet(item:$trackingItem){item in
            if let context=handContext {
                HandTrackingPanel(item:item,context:context,onConfirm:{track in
                    guard let current=document.items.first(where:{$0.id==item.id}),current==item,
                          handContext?.baseKey==track.baseKey,handContext?.allowed==true,
                          let first=track.points.first else{trackingItem=nil;status="Проект изменился. Повторите трекинг.";return}
                    var next=current
                    next.handTrack=track
                    next.x=first.x;next.y=max(0,min(1,first.y-0.10))
                    mutate{$0.update(next)}
                    status="Привязка сохранена. Посмотрите движение в мониторе."
                    onSeek(item.start);trackingItem=nil
                },onClose:{trackingItem=nil})
            }
        }
        .onDisappear {importTask?.cancel();importTask=nil;importing=false;trackingItem=nil}
    }
}
