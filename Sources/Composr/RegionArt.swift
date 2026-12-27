import AppKit
import ComposrCore
import ComposrEngine

extension Array {
    /// The very same storage, so nothing in it can differ. Much quicker than comparing.
    func same(_ o: [Element]) -> Bool {
        count == o.count && withUnsafeBufferPointer { a in o.withUnsafeBufferPointer { a.baseAddress == $0.baseAddress } }
    }
}
/// A pattern small enough for a block: dots for hits, lines for notes, a wave where there's a recording.
struct PatternArt: Equatable {
    struct Mark: Equatable { var x: Double, w: Double, y: Double, hue: Int }
    /// A stretch of a recording: which file, from where in it (seconds), at which tempo, how loud, and its place from top to bottom.
    struct Wave: Equatable {
        var x: Double, w: Double, file: ID, from: Double, tempo: Double, gain: Double, y: Double, h: Double, hue: Int, back = false
    }
    var marks: [Mark] = [], waves: [Wave] = []
    @MainActor private static var memo: [ID: (section: SongSection, rhythms: [Rhythm], hues: [Int], art: PatternArt)] = [:]
    /// What drawing a region needs to know about the song, gathered once when many are drawn.
    struct Known {
        let rhythms: [ID: Rhythm], parts: [Track], hues: [Int]
        init(_ s: Song) {
            rhythms = Dictionary(s.rhythms.map { ($0.id, $0) }) { a, _ in a }
            parts = s.parts
            hues = parts.map(\.color)
        }
    }
    @MainActor static func of(_ x: SongSection, _ s: Song, _ known: Known? = nil) -> PatternArt {
        let used = x.parts.sorted { $0.key < $1.key }.flatMap { $0.value.lanes.map(\.rhythm) }
        let k = known ?? Known(s)
        let rs = used.compactMap { k.rhythms[$0] }
        let hues = k.hues
        if let m = memo[x.id],
            m.section == x && m.rhythms == rs && m.hues == hues
                || NSEvent.pressedMouseButtons != 0 && AppModel.shared?.surface is NoteCanvas && x.id == AppModel.shared?.sectionID
        {
            return m.art
        }
        let cx = SectionContext(song: s, section: x)
        var o: [Mark] = []
        let on = k.parts.filter { x.parts[$0.id]?.isEmpty == false }
        let drums = on.filter { $0.kind == .drums }
        let rest = on.filter { $0.kind != .drums }
        let split = rest.isEmpty ? 0.0 : drums.isEmpty ? 1.0 : 0.6
        var waves: [Wave] = []
        var lanes: [ID: Int] = [:]
        var busy: [[ClosedRange<Double>]] = []
        // Voices that take turns share the height; only those that sing at once are drawn above each other.
        for t in on {
            let c = (x.parts[t.id]?.clips ?? []).map { $0.start...($0.start + max(0.01, $0.length)) }
            guard !c.isEmpty else { continue }
            let i = busy.firstIndex { b in !b.contains { r in c.contains { $0.overlaps(r) } } } ?? busy.count
            if i == busy.count { busy.append([]) }
            busy[i] += c
            lanes[t.id] = i
        }
        // With notes in the same pattern, recordings get the upper part and the notes the rest.
        let room = rest.contains { x.parts[$0.id]?.lanes.contains { !$0.steps.isEmpty } == true } ? split * 0.45 : split
        let rows = drums.flatMap { t in (x.parts[t.id]?.lanes ?? []).map { (t, $0.id) } }
        for t in on {
            guard let p = x.parts[t.id], !p.muted else { continue }
            let n = Resolver.resolve(p, in: cx, rhythms: rs, feels: [])
            let up = busy.isEmpty ? 0 : room
            if t.kind == .drums {
                for h in n {
                    if let i = rows.firstIndex(where: { $0.1 == h.lane }) {
                        o.append(
                            Mark(x: h.start, w: 0.12, y: split + (1 - split) * (Double(i) + 0.5) / Double(max(1, rows.count)), hue: t.color)
                        )
                    }
                }
            } else if let a = n.map(\.pitch).min(), let b = n.map(\.pitch).max() {
                let span = Double(max(14, b - a))
                for h in n {
                    o.append(
                        Mark(
                            x: h.start, w: max(0.1, h.length * 0.94), y: up + (split - up) * (0.94 - 0.88 * (Double(h.pitch - a) / span)),
                            hue: t.color))
                }
            }
            if !p.clips.isEmpty, let i = lanes[t.id] {
                let one = room / Double(max(1, busy.count))
                for c in p.clips {
                    for r in c.heard {
                        let back = c.backwards == true
                        waves.append(
                            Wave(
                                x: c.start + (back ? c.length - r.end : r.start), w: r.end - r.start, file: r.take.file,
                                from: r.take.offset + (back ? r.end : r.start) * 60 / c.tempo,
                                tempo: c.tempo, gain: c.gain + (r.take.gain ?? 0), y: one * Double(i), h: one, hue: t.color, back: back))
                    }
                }
            }
        }
        let a = PatternArt(marks: Array(o.prefix(1200)), waves: waves)
        memo[x.id] = (x, rs, hues, a)
        if memo.count > 8000 { memo = [:] }
        return a
    }
}
