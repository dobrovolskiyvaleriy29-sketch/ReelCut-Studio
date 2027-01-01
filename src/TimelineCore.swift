import Foundation

// Portable project format. The desktop/media adapter resolves sources by ordinal;
// paths and platform-specific handles are deliberately not serialized here.
public struct TimelineSourceClip: Codable, Equatable {
    public let path: String
    public let start: Double
    public let n: Int
    public let at: Int
    public let z: Double?
    public init(path: String,start: Double,n: Int,at: Int,z: Double? = nil) {
        self.path=path; self.start=start; self.n=n; self.at=at; self.z=z
    }
}

public struct TimelineClip: Codable, Equatable, Identifiable {
    public var id: String
    public var source: Int
    public var start: Int
    public var count: Int
    public init(source: Int, start: Int, count: Int, id: String = UUID().uuidString) {
        self.id = id; self.source = source; self.start = start; self.count = count
    }
}

public struct TimelineDocument: Codable, Equatable {
    public var version = 1
    public let timescale = 30
    public var sourceCounts: [Int]
    public var clips: [TimelineClip]
    public var timingEdited = false
    // Explicit coding keys let future platforms read the version and clock.
    enum CodingKeys: String, CodingKey { case version, timescale, sourceCounts, clips, timingEdited }
    public init(sources: [TimelineSourceClip]) {
        self.init(counts: sources.map(\.n))
    }
    public init(counts: [Int]) {
        sourceCounts = counts
        clips = counts.enumerated().map { TimelineClip(source: $0.offset, start: 0, count: $0.element, id: "source-\($0.offset)") }
    }
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        version = try box.decode(Int.self, forKey: .version)
        let scale = try box.decode(Int.self, forKey: .timescale)
        guard version == 1, scale == 30 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: box, debugDescription: "Unsupported timeline version")
        }
        sourceCounts = try box.decode([Int].self, forKey: .sourceCounts)
        clips = try box.decode([TimelineClip].self, forKey: .clips)
        timingEdited = try box.decodeIfPresent(Bool.self, forKey: .timingEdited) ?? false
    }
    public var total: Int { clips.reduce(0) { $0 + $1.count } }
    public var videoEdited: Bool {
        clips.count != sourceCounts.count || clips.enumerated().contains { i, c in
            i >= sourceCounts.count || c.source != i || c.start != 0 || c.count != sourceCounts[i]
        }
    }
    public var isModified: Bool { timingEdited || videoEdited }
    public func valid(for sources: [TimelineSourceClip]) -> Bool { valid(counts: sources.map(\.n)) }
    public func valid(counts: [Int]) -> Bool {
        guard version == 1, sourceCounts == counts, !counts.isEmpty,
              counts.allSatisfy({ $0 > 0 && $0 <= 9000 }), counts.reduce(0,+) <= 9000,
              !clips.isEmpty, clips.count <= 9000, clips.allSatisfy({ !$0.id.isEmpty }), Set(clips.map(\.id)).count == clips.count else { return false }
        guard clips.allSatisfy({ c in
            counts.indices.contains(c.source) && c.start >= 0 && c.start < counts[c.source]
            && c.count > 0 && c.count <= counts[c.source] - c.start
        }) else { return false }
        // No overlapping reuse of a source range; this editor only removes,
        // splits, and rearranges analyzed footage. Imported clip identities
        // have different ordinals even if they refer to the same media file.
        for source in counts.indices {
            let ordered = clips.filter { $0.source == source }.sorted { $0.start < $1.start }
            for (a,b) in zip(ordered,ordered.dropFirst()) where a.start + a.count > b.start { return false }
        }
        return true
    }
    public func position(of clip: TimelineClip) -> Int {
        var at = 0
        for c in clips {
            if c.id == clip.id { return at }
            at += c.count
        }
        return at
    }
    public func clip(at frame: Int) -> TimelineClip? {
        guard total > 0 else { return nil }
        let target = max(0, min(total - 1, frame))
        var at = 0
        for c in clips {
            if target < at + c.count { return c }
            at += c.count
        }
        return nil
    }
    @discardableResult public mutating func split(_ id: String, at frame: Int) -> String? {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return nil }
        let c = clips[i], rel = frame - position(of: c)
        guard rel > 0, rel < c.count else { return nil }
        clips[i].count = rel
        let right = TimelineClip(source: c.source, start: c.start + rel, count: c.count - rel)
        clips.insert(right, at: i + 1)
        return right.id
    }
    @discardableResult public mutating func trim(_ id: String, left: Int, right: Int) -> Bool {
        guard let i = clips.firstIndex(where: { $0.id == id }),
              left >= 0, right >= 0, left + right > 0,
              left + right < clips[i].count else { return false }
        clips[i].start += left
        clips[i].count -= left + right
        return true
    }
    @discardableResult public mutating func delete(_ id: String) -> Bool {
        guard clips.count > 1, let i = clips.firstIndex(where: { $0.id == id }) else { return false }
        clips.remove(at: i); return true
    }
    @discardableResult public mutating func move(_ id: String, by offset: Int) -> Bool {
        guard let i = clips.firstIndex(where: { $0.id == id }), clips.indices.contains(i + offset), offset != 0 else { return false }
        clips.swapAt(i, i + offset); return true
    }
    // Every output interval has a matching ancestral interval. This permits
    // the desktop caption adapter to retain text/accent timing on the new
    // cut, without re-transcribing or changing the base analysis.
    public struct Mapping: Equatable {
        public let oldStart: Int; public let newStart: Int; public let count: Int
        public init(oldStart: Int,newStart: Int,count: Int) {self.oldStart=oldStart;self.newStart=newStart;self.count=count}
    }
    public func mapping(from old: TimelineDocument) -> [Mapping] {
        var result = [Mapping]()
        for c in clips {
            for previous in old.clips where previous.source == c.source {
                let l = max(c.start, previous.start), r = min(c.start + c.count, previous.start + previous.count)
                if r > l {
                    result.append(Mapping(oldStart: old.position(of: previous) + l - previous.start,
                                          newStart: position(of: c) + l - c.start, count: r-l))
                }
            }
        }
        return result.sorted { $0.newStart < $1.newStart }
    }
}
