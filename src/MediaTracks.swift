import Foundation

// Platform-independent additional-track model. Desktop currently stores an
// absolute file URL path; a mobile host can resolve an imported-media handle
// in its local project store without changing frame or layout semantics.
public enum MediaTrackKind: String, Codable, CaseIterable, Equatable {
    case image, video, audio
}

public struct MediaTrackItem: Codable, Equatable, Identifiable {
    public var id: String
    public var kind: MediaTrackKind
    public var path: String
    /// Absolute output start, in 30fps frames.
    public var start: Int
    public var count: Int
    /// Source trim, on the same clock. Images have sourceCount=1.
    public var sourceStart: Int
    public var sourceCount: Int
    /// Normalized center, and fraction of the output frame's width.
    public var x: Double
    public var y: Double
    public var scale: Double
    public var opacity: Double
    /// Linear amplitude; an overlay video is muted by default.
    public var volume: Double

    public init(id: String = UUID().uuidString, kind: MediaTrackKind, path: String,
                start: Int, count: Int, sourceStart: Int = 0, sourceCount: Int,
                x: Double = 0.5, y: Double = 0.5, scale: Double = 0.55,
                opacity: Double = 1, volume: Double? = nil) {
        self.id=id;self.kind=kind;self.path=path
        self.start=start;self.count=count;self.sourceStart=sourceStart;self.sourceCount=sourceCount
        self.x=x;self.y=y;self.scale=scale;self.opacity=opacity
        self.volume=volume ?? (kind == .audio ? 0.35:0)
    }

    public var end: Int { start + count }
    public var name: String { URL(fileURLWithPath:path).lastPathComponent }
    public var isVisual: Bool {kind != .audio}

    public func valid() -> Bool {
        guard !id.isEmpty, !path.isEmpty, !path.contains("\0"),
              start>=0,start<MediaTracksDocument.maximumFrames,
              count>0,count<=MediaTracksDocument.maximumFrames-start,
              [x,y,scale,opacity,volume].allSatisfy({$0.isFinite}),
              (0...1).contains(x),(0...1).contains(y),(0.1...1).contains(scale),
              (0...1).contains(opacity),(0...1).contains(volume) else{return false}
        if kind == .image {return sourceCount==1 && sourceStart==0}
        return sourceCount>0 && sourceCount<=MediaTracksDocument.maximumSourceFrames
            && sourceStart>=0 && sourceStart<sourceCount && count<=sourceCount-sourceStart
    }
    public func clipped(to total: Int) -> MediaTrackItem? {
        guard valid(),total>0,start<total else{return nil}
        var copy=self
        copy.count=min(count,total-start)
        return copy
    }
}

public struct MediaTracksDocument: Codable, Equatable {
    public static let maximumItems=48
    public static let maximumFrames=9000
    public static let maximumSourceFrames=2_592_000
    public var version=1
    public let timescale=30
    /// Painter order: later visuals are foreground. Audio entries are mixed
    /// simultaneously; their relative order has no audible significance.
    public var items:[MediaTrackItem]

    enum CodingKeys: String,CodingKey {case version,timescale,items}
    public init(items:[MediaTrackItem]=[]){self.items=items}
    public init(from decoder: Decoder) throws {
        let box=try decoder.container(keyedBy:CodingKeys.self)
        version=try box.decode(Int.self,forKey:.version)
        let rate=try box.decode(Int.self,forKey:.timescale)
        guard version==1 && rate==30 else {
            throw DecodingError.dataCorruptedError(forKey:.version,in:box,debugDescription:"Unsupported media tracks version")
        }
        items=try box.decode([MediaTrackItem].self,forKey:.items)
        guard valid() else {
            throw DecodingError.dataCorruptedError(forKey:.items,in:box,debugDescription:"Invalid media tracks")
        }
    }
    public var isEmpty:Bool {items.isEmpty}
    public var maxEnd:Int {items.map(\.end).max() ?? 0}
    public func valid()->Bool {
        version==1 && items.count<=Self.maximumItems && items.allSatisfy{$0.valid()} && Set(items.map(\.id)).count==items.count
    }
    public func valid(total:Int)->Bool {
        valid() && total>=0 && total<=Self.maximumFrames && items.allSatisfy{$0.end<=total}
    }
    // This is a snapshot operation. Retain the original document in the
    // project so shortening and undoing the primary timeline can restore layers.
    public func clamped(to total:Int)->MediaTracksDocument {
        .init(items:items.compactMap{$0.clipped(to:total)})
    }
    @discardableResult public mutating func add(_ item:MediaTrackItem)->Bool {
        guard item.valid(),items.count<Self.maximumItems,!items.contains(where:{$0.id==item.id}) else{return false}
        items.append(item);return true
    }
    @discardableResult public mutating func update(_ item:MediaTrackItem)->Bool {
        guard item.valid(),let i=items.firstIndex(where:{$0.id==item.id}),items[i] != item else{return false}
        items[i]=item;return true
    }
    @discardableResult public mutating func delete(_ id:String)->Bool {
        guard let i=items.firstIndex(where:{$0.id==id}) else{return false}
        items.remove(at:i);return true
    }
    @discardableResult public mutating func duplicate(_ id:String,at start:Int?=nil)->String? {
        guard var item=items.first(where:{$0.id==id})else{return nil}
        item.id=UUID().uuidString
        if let start=start {item.start=max(0,min(Self.maximumFrames-item.count,start))}
        return add(item) ? item.id:nil
    }
    @discardableResult public mutating func reorder(_ id:String,by step:Int)->Bool {
        guard let i=items.firstIndex(where:{$0.id==id}),items.indices.contains(i+step),step != 0 else{return false}
        items.swapAt(i,i+step);return true
    }
    @discardableResult public mutating func move(_ id:String,to start:Int)->Bool {
        guard var item=items.first(where:{$0.id==id})else{return false}
        item.start=max(0,min(Self.maximumFrames-item.count,start))
        return update(item)
    }

    // Greedy lane allocation: every overlapping element of one kind occupies
    // a distinct row, so no clip is obscured or inaccessible in the editor.
    public func lanes(for kind:MediaTrackKind)->[[MediaTrackItem]] {
        let sorted=items.enumerated().filter{$0.element.kind==kind}.sorted {
            $0.element.start==$1.element.start ? $0.offset<$1.offset : $0.element.start<$1.element.start
        }.map(\.element)
        var lanes=[[MediaTrackItem]]()
        for item in sorted {
            if let i=lanes.firstIndex(where:{($0.last?.end ?? 0)<=item.start}) {
                lanes[i].append(item)
            } else {lanes.append([item])}
        }
        return lanes.isEmpty ? [[]]:lanes
    }
}
