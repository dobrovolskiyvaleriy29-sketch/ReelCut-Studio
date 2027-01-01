import SwiftUI

// Adapts the existing analyzed-caption DTO to the platform-independent
// timeline domain. Caption changes remain in captions.json and are already
// understood by the desktop renderer and export formats.
enum TimelineCaptionAdapter {
    static func remap(_ rows: [Cue], from old: TimelineDocument, to new: TimelineDocument) -> [Cue] {
        // Coalesce intervals which still have the same timeline mapping:
        // a pure split should not divide or otherwise alter a caption.
        var mappings = [TimelineDocument.Mapping]()
        for m in new.mapping(from: old) {
            if let last = mappings.last, last.oldStart+last.count == m.oldStart,
               last.newStart+last.count == m.newStart {
                mappings[mappings.count-1] = .init(oldStart:last.oldStart,newStart:last.newStart,count:last.count+m.count)
            } else { mappings.append(m) }
        }
        if mappings.count==1,let m=mappings.first,m.oldStart==0,m.newStart==0,m.count==old.total,new.total==old.total {
            return rows
        }
        var result = [Cue]()
        for m in mappings {
            let left = m.oldStart, right = left + m.count, shift = m.newStart - left
            for cue in rows where cue.end > left && cue.start < right {
                let a = max(left,cue.start), b = min(right,cue.end)
                let tokens = cue.words
                if tokens.isEmpty {
                    var r = cue; r.start=a+shift; r.end=b+shift; r.times=[];r.mark([])
                    result.append(r);continue
                }
                let times = cue.times.count == tokens.count
                    ? cue.times.map { max(cue.start,min(cue.end-1,$0)) }
                    : tokens.indices.map { cue.start + (cue.end-cue.start)*$0/tokens.count }
                let indices = tokens.indices.filter { times[$0]>=a && times[$0]<b }
                guard let first = indices.first else {continue}
                var r = cue
                // Keep only words whose onset survived; when a cut passes
                // through a word do not repeat it after the cut.
                r.text=indices.map{tokens[$0]}.joined(separator:" ")
                r.start = max(a,times[first])+shift
                r.end = b+shift
                r.times = indices.map{times[$0]+shift}
                r.mark(indices.enumerated().filter{cue.selected.contains($0.element+1)}.map{$0.offset+1})
                if r.end>r.start {result.append(r)}
            }
        }
        return result.sorted{$0.start<$1.start}
    }
    static func retime(_ cue: Cue, start: Int, end: Int) -> Cue {
        var r=cue
        r.start=start;r.end=end
        let oldDuration=max(1,cue.end-cue.start)
        r.times=cue.times.map { t in
            min(end-1,max(start,start+Int((Double(t-cue.start)*Double(end-start)/Double(oldDuration)).rounded())))
        }
        return r
    }
}

struct TimelineEditor: View {
    @Binding var document: TimelineDocument
    @Binding var rows: [Cue]
    var busy: Bool
    var playhead: Int? = nil
    var sources: [TimelineSourceClip] = []
    var onSeek: (Int, TimelineClip)->Void
    var onChange: ()->Void
    @State private var localPlayhead=0
    @State private var selectedClip: String?
    @State private var selectedCue: Int?
    @State private var zoom=42.0
    @State private var dragging=false
    @State private var undoStack=[Snapshot]()
    @State private var expectedRows:[Cue]?
    private struct Snapshot {let document:TimelineDocument;let rows:[Cue];let frame:Int;let clip:String?;let cue:Int?}

    private let rulerHeight:CGFloat=24
    private let videoHeight:CGFloat=43
    private let audioHeight:CGFloat=23
    private let captionHeight:CGFloat=36
    private let gap:CGFloat=5
    private var laneHeight:CGFloat {rulerHeight+videoHeight+audioHeight+captionHeight+3*gap}
    private var currentClip: TimelineClip? {document.clips.first{$0.id==selectedClip}}
    private var cueIndex:Int? {rows.firstIndex{$0.start==selectedCue}}
    private var cursor:Int {max(0,min(max(0,document.total-1),localPlayhead))}
    private var isInside: Bool {
        guard let c=currentClip else{return false}
        let at=document.position(of:c)
        return cursor>at && cursor<at+c.count
    }
    private var stepTime:String {seconds(cursor)}
    private func record() {
        undoStack.append(.init(document:document,rows:rows,frame:cursor,clip:selectedClip,cue:selectedCue))
        if undoStack.count>30 {undoStack.removeFirst()}
    }
    private func changed(doc: TimelineDocument, cues: [Cue]) {
        expectedRows=cues
        document=doc;rows=cues
        onChange()
    }
    private func seek(_ frame: Int, selecting: Bool = true) {
        guard !busy, let c=document.clip(at:frame) else{return}
        localPlayhead=max(0,min(document.total-1,frame))
        if selecting {selectedClip=c.id;selectedCue=nil}
        onSeek(localPlayhead,c)
    }
    private func chooseClip(_ c: TimelineClip) {
        selectedClip=c.id;selectedCue=nil
        seek(document.position(of:c),selecting:false)
    }
    private func chooseCue(_ cue: Cue) {
        selectedCue=cue.start;selectedClip=nil
        seek(cue.start,selecting:false)
    }
    private func editVideo(_ edit: (inout TimelineDocument)->Bool, select: String?=nil) {
        let old=document
        var next=old
        guard edit(&next) else{return}
        record()
        let newRows=TimelineCaptionAdapter.remap(rows,from:old,to:next)
        changed(doc:next,cues:newRows)
        selectedCue=nil
        let c=next.clips.first{$0.id==(select ?? selectedClip)} ?? next.clip(at:cursor)
        if let c {selectedClip=c.id;seek(next.position(of:c),selecting:false)}
    }
    private func split() {
        guard isInside,let c=currentClip else{return}
        let old=document;var next=old
        let frame=cursor
        guard let right=next.split(c.id,at:frame) else{return}
        record();changed(doc:next,cues:TimelineCaptionAdapter.remap(rows,from:old,to:next))
        selectedClip=right;selectedCue=nil
        seek(frame,selecting:false)
    }
    private func trimLeft() {
        guard isInside,let c=currentClip else{return}
        let n=cursor-document.position(of:c)
        editVideo({ $0.trim(c.id,left:n,right:0) })
    }
    private func trimRight() {
        guard isInside,let c=currentClip else{return}
        let n=document.position(of:c)+c.count-cursor
        editVideo({$0.trim(c.id,left:0,right:n)})
    }
    private func moveClip(_ offset:Int) {
        guard let c=currentClip else{return}
        editVideo({$0.move(c.id,by:offset)})
    }
    private func removeClip() {
        guard let c=currentClip else{return}
        editVideo({$0.delete(c.id)})
    }
    private func undo() {
        guard let snap=undoStack.popLast() else{return}
        changed(doc:snap.document,cues:snap.rows)
        selectedClip=snap.clip;selectedCue=snap.cue
        seek(snap.frame,selecting:false)
    }
    private func editCue(at index:Int, start:Int, end:Int) {
        guard rows.indices.contains(index) else{return}
        let r=rows[index]
        let prev=index>0 ? rows[index-1].end:0
        let next=index+1<rows.count ? rows[index+1].start:document.total
        guard prev<=start,start<end,end<=next,start != r.start || end != r.end else{return}
        record()
        var edited=rows
        edited[index]=TimelineCaptionAdapter.retime(r,start:start,end:end)
        var nextDoc=document;nextDoc.timingEdited=true
        changed(doc:nextDoc,cues:edited);selectedCue=start
        seek(start,selecting:false)
    }
    private func shiftCue(_ delta:Int) {
        guard let i=cueIndex else{return}
        let cue=rows[i]
        editCue(at:i,start:cue.start+delta,end:cue.end+delta)
    }
    private func clipTitle(_ c:TimelineClip)->String {
        if sources.indices.contains(c.source) {
            return URL(fileURLWithPath:sources[c.source].path).deletingPathExtension().lastPathComponent
        }
        return "Клип \(c.source+1)"
    }
    private func tint(_ source:Int)->Color {
        let palette=[Color(red:0.20,green:0.45,blue:0.54),Color(red:0.26,green:0.42,blue:0.62),Color(red:0.31,green:0.49,blue:0.48)]
        return palette[source % palette.count]
    }
    private func tool(_ title:String,_ icon:String,enabled:Bool=true,help:String,action:@escaping()->Void)->some View {
        Button(action:action) {Label(title,systemImage:icon).font(.caption).lineLimit(1)}
            .buttonStyle(.bordered)
            .disabled(!enabled || busy)
            .help(help)
            .accessibilityLabel(help)
    }
    private var toolbar: some View {
        HStack(spacing:8) {
            Label("Монтажная лента",systemImage:"timeline.selection").font(.system(size:14,weight:.semibold))
            Text("\(document.clips.count) кл.").foregroundStyle(.secondary).font(.caption)
            if document.isModified {Text("Изменено").foregroundStyle(gold).font(.caption.weight(.medium))}
            Spacer(minLength:6)
            Text(stepTime).foregroundStyle(gold).monospacedDigit().font(.system(size:12,weight:.semibold))
            Text("/ "+seconds(document.total)).monospacedDigit().foregroundStyle(.secondary).font(.caption)
            Image(systemName:"minus.magnifyingglass").font(.caption)
            Slider(value:$zoom,in:10...130,step:2).frame(width:85).accessibilityLabel("Масштаб монтажной ленты")
            Image(systemName:"plus.magnifyingglass").font(.caption)
            Button {undo()} label:{Image(systemName:"arrow.uturn.backward").frame(width:17,height:15)}
                .buttonStyle(.bordered).disabled(undoStack.isEmpty || busy)
                .help("Отменить последнее изменение монтажной ленты").accessibilityLabel("Отменить изменение")
        }
    }
    private var controls: some View {
        HStack(spacing:6) {
            if let i=cueIndex {
                let row=rows[i]
                let previous=i>0 ? rows[i-1].end:0
                let next=i+1<rows.count ? rows[i+1].start:document.total
                Text(row.text.isEmpty ? "Субтитр" : row.text).font(.caption.weight(.semibold)).lineLimit(1).frame(maxWidth:140,alignment:.leading)
                tool("−0,1 с","arrow.left",enabled:row.start-3>=previous,help:"Сдвинуть субтитр на 3 кадра раньше"){shiftCue(-3)}
                tool("+0,1 с","arrow.right",enabled:row.end+3<=next,help:"Сдвинуть субтитр на 3 кадра позже"){shiftCue(3)}
                Stepper(value:Binding(get:{row.start},set:{editCue(at:i,start:$0,end:row.end)}),in:previous...max(previous,row.end-1)) {
                    Text("Вход "+seconds(row.start)).font(.caption).monospacedDigit()
                }.fixedSize().disabled(busy).help("Изменить начало на один кадр")
                Stepper(value:Binding(get:{row.end},set:{editCue(at:i,start:row.start,end:$0)}),in:(row.start+1)...max(row.start+1,next)) {
                    Text("Выход "+seconds(row.end)).font(.caption).monospacedDigit()
                }.fixedSize().disabled(busy).help("Изменить конец на один кадр")
            } else {
                tool("Разделить","scissors",enabled:isInside,help:"Разделить клип в позиции указателя"){split()}
                tool("До","arrow.left.to.line",enabled:isInside,help:"Удалить часть выбранного клипа ДО указателя"){trimLeft()}
                tool("После","arrow.right.to.line",enabled:isInside,help:"Удалить часть выбранного клипа ПОСЛЕ указателя"){trimRight()}
                Divider().frame(height:16)
                tool("Левее","arrow.left",enabled:currentClip.map{document.position(of:$0)>0} ?? false,help:"Переместить выбранный клип влево"){moveClip(-1)}
                tool("Правее","arrow.right",enabled:currentClip.map{document.position(of:$0)+$0.count<document.total} ?? false,help:"Переместить выбранный клип вправо"){moveClip(1)}
                tool("Удалить","trash",enabled:currentClip != nil && document.clips.count>1,help:"Удалить выбранный клип из монтажа"){removeClip()}
                Spacer(minLength:0)
                Text(currentClip.map(clipTitle) ?? "Выберите клип или субтитр").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }.controlSize(.small)
    }
    private func laneLabel(_ label:String,_ symbol:String,height:CGFloat)->some View {
        HStack(spacing:5){Image(systemName:symbol).frame(width:14);Text(label).font(.caption).lineLimit(1)}
            .foregroundStyle(.secondary).frame(width:88,height:height,alignment:.leading)
    }
    private func trackBackground(_ height:CGFloat,width:CGFloat,y:CGFloat)->some View {
        RoundedRectangle(cornerRadius:4).fill(.white.opacity(0.035)).frame(width:width,height:height).offset(y:y).allowsHitTesting(false)
    }
    private func ruler(width:CGFloat,scale:CGFloat)->some View {
        Canvas {ctx,size in
            let secondStep=scale*30<32 ? 5 : scale*30<75 ? 2 : 1
            let frames=secondStep*30
            let minor=max(1,frames/5)
            for f in stride(from:0,through:document.total,by:minor) {
                let x=CGFloat(f)*scale
                let major=f%frames == 0
                let top=major ? 12.0 : 17.0
                var p=Path();p.move(to:CGPoint(x:x,y:top));p.addLine(to:CGPoint(x:x,y:24))
                ctx.stroke(p,with:.color(.white.opacity(major ? 0.34:0.14)),lineWidth:1)
                if major,x<=size.width-30 {ctx.draw(Text(String(format:"%02d:%02d",f/1800,f/30%60)).font(.system(size:9,design:.monospaced)).foregroundStyle(.secondary),at:CGPoint(x:x+3,y:5),anchor:.leading)}
            }
        }
        .frame(width:width,height:rulerHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0)
            .onChanged {value in
                guard !busy else{return}
                dragging=true;localPlayhead=max(0,min(document.total-1,Int((value.location.x/scale).rounded())))
                if selectedCue==nil {selectedClip=document.clip(at:localPlayhead)?.id}
            }
            .onEnded {_ in dragging=false;seek(localPlayhead,selecting:selectedCue==nil)})
        .help("Нажмите или перетащите указатель по шкале времени")
        .accessibilityLabel("Шкала времени")
        .accessibilityValue(seconds(cursor))
        .accessibilityAdjustableAction {direction in seek(cursor+(direction == .increment ? 1 : -1),selecting:selectedCue==nil)}
    }
    private func content(width:CGFloat,scale:CGFloat)->some View {
        let videoY=rulerHeight+gap
        let audioY=videoY+videoHeight+gap
        let captionY=audioY+audioHeight+gap
        return ZStack(alignment:.topLeading) {
            trackBackground(videoHeight,width:width,y:videoY)
            trackBackground(audioHeight,width:width,y:audioY)
            trackBackground(captionHeight,width:width,y:captionY)
            ruler(width:width,scale:scale)
            ForEach(document.clips){c in
                let x=CGFloat(document.position(of:c))*scale
                let w=max(1,CGFloat(c.count)*scale)
                let chosen=selectedClip==c.id
                Button {chooseClip(c)} label:{
                    ZStack(alignment:.leading) {
                        RoundedRectangle(cornerRadius:4).fill(tint(c.source).opacity(chosen ? 1:0.72))
                        if w>36{
                            VStack(alignment:.leading,spacing:3){
                                HStack(spacing:4){Image(systemName:"film.fill").font(.system(size:9));Text(clipTitle(c)).font(.caption.weight(.medium)).lineLimit(1)}
                                if w>78 {Text(seconds(c.count)).font(.system(size:9,design:.monospaced)).foregroundStyle(.white.opacity(0.8))}
                            }.foregroundStyle(.white).padding(.horizontal,6)
                        }
                        RoundedRectangle(cornerRadius:4).strokeBorder(chosen ? gold:.white.opacity(0.14),lineWidth:chosen ? 1.5:0.5)
                    }.frame(width:w,height:videoHeight).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(busy).offset(x:x,y:videoY)
                    .help(clipTitle(c)+" · "+seconds(c.count))
                    .accessibilityLabel("Клип "+clipTitle(c)+", "+seconds(c.count))
                ZStack(alignment:.leading) {
                    RoundedRectangle(cornerRadius:3).fill(Color(red:0.20,green:0.43,blue:0.48).opacity(0.52))
                    if w>44 {Label("Голос",systemImage:"waveform").font(.system(size:9)).foregroundStyle(.white.opacity(0.85)).padding(.horizontal,5)}
                }.frame(width:w,height:audioHeight).offset(x:x,y:audioY).allowsHitTesting(false)
            }
            ForEach(rows,id:\.start){cue in
                let x=CGFloat(cue.start)*scale
                let w=max(1,CGFloat(cue.end-cue.start)*scale)
                let chosen=selectedCue==cue.start
                Button {chooseCue(cue)} label:{
                    ZStack(alignment:.leading) {
                        RoundedRectangle(cornerRadius:4).fill(chosen ? gold.opacity(0.32):Color(red:0.44,green:0.31,blue:0.53).opacity(0.8))
                        if w>21 {
                            Text(cue.text.isEmpty ? "…" : cue.text)
                                .foregroundStyle(.white).font(.system(size:10)).lineLimit(1).padding(.horizontal,4)
                        }
                        RoundedRectangle(cornerRadius:4).strokeBorder(chosen ? gold:.white.opacity(0.12),lineWidth:chosen ? 1.5:0.5)
                    }.frame(width:w,height:captionHeight).contentShape(Rectangle())
                }.buttonStyle(.plain).offset(x:x,y:captionY).disabled(busy).help(cue.text)
                    .accessibilityLabel("Субтитр "+cue.text+" с "+seconds(cue.start))
            }
            Rectangle().fill(gold).frame(width:1.5,height:laneHeight)
                .offset(x:CGFloat(cursor)*scale)
                .overlay(alignment:.topLeading){
                    UnevenRoundedRectangle(topLeadingRadius:3,bottomLeadingRadius:1,bottomTrailingRadius:1,topTrailingRadius:3)
                        .fill(gold).frame(width:9,height:10).offset(x:CGFloat(cursor)*scale-3.75)
                }
                .allowsHitTesting(false)
        }
        .frame(width:width,height:laneHeight,alignment:.topLeading)
    }
    private var tracks:some View {
        HStack(alignment:.top,spacing:8) {
            VStack(alignment:.leading,spacing:gap){
                Text("30 кадров/с").font(.system(size:10)).foregroundStyle(.secondary).frame(height:rulerHeight)
                laneLabel("Видео","film",height:videoHeight)
                laneLabel("Голос","waveform",height:audioHeight)
                laneLabel("Субтитры","captions.bubble",height:captionHeight)
            }
            GeometryReader {geo in
                let scale=max(CGFloat(zoom/30),geo.size.width/CGFloat(max(1,document.total)))
                let width=max(geo.size.width,CGFloat(document.total)*scale)
                ScrollView(.horizontal) {content(width:width,scale:scale)}
            }.frame(height:laneHeight+9)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            toolbar
            controls
            tracks
            Text("Шкала — просмотр · До/После — обрезка по указателю · Выбор титров — точный тайминг. Голос связан с видео.")
                .font(.system(size:10)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal,14).padding(.vertical,10)
        .background(Color(red:0.085,green:0.09,blue:0.10))
        .overlay(alignment:.top){Rectangle().fill(.white.opacity(0.10)).frame(height:1)}
        .onAppear{
            localPlayhead=max(0,min(document.total-1,playhead ?? 0))
            selectedClip=document.clip(at:localPlayhead)?.id
            expectedRows=rows
        }
        .onChange(of:playhead) {_,value in
            if !dragging,let v=value {localPlayhead=max(0,min(document.total-1,v))}
        }
        .onChange(of:rows) {_,value in
            // Editing text in the transcript is a separate operation. Never
            // undo a stale snapshot across it and silently lose that text.
            if expectedRows != value {undoStack=[];expectedRows=value}
        }
        .onChange(of:document) {_,_ in
            localPlayhead=max(0,min(document.total-1,localPlayhead))
        }
    }
}
