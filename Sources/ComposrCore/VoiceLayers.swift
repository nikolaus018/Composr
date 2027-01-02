import Foundation

/// What somebody sings on top of the lead, and where it goes. Big productions are stacks of real voices: the same line sung again for the sides, a second melody above or below it, and shouts in the gaps.
public struct VoiceLayer: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        case doubleLeft, doubleRight, harmonyAbove, harmonyBelow, adLibs
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .doubleLeft: "Double Left"
            case .doubleRight: "Double Right"
            case .harmonyAbove: "High Harmony"
            case .harmonyBelow: "Low Harmony"
            case .adLibs: "Ad-Libs"
            }
        }
        /// What to do in front of the microphone.
        public var advice: String {
            switch self {
            case .doubleLeft, .doubleRight: "Sing the same words and melody again, as close to the lead as you can."
            case .harmonyAbove: "Sing the same words with the guide melody, which lies above the lead."
            case .harmonyBelow: "Sing the same words with the guide melody, which lies below the lead."
            case .adLibs: "Shout, echo or answer your own words, mostly in the gaps."
            }
        }
        /// Notes of the scale away from the lead.
        public var steps: Int {
            switch self {
            case .harmonyAbove: 2
            case .harmonyBelow: -3
            default: 0
            }
        }
        public var pan: Double {
            switch self {
            case .doubleLeft: -0.7
            case .doubleRight: 0.7
            case .harmonyAbove: -0.35
            case .harmonyBelow: 0.35
            case .adLibs: 0.25
            }
        }
        /// Decibels behind the lead while both sing. Doubles usually sit 4 to 10 dB behind it.
        public var behind: Double {
            switch self {
            case .doubleLeft, .doubleRight: -8
            case .harmonyAbove, .harmonyBelow: -9
            case .adLibs: -8
            }
        }
    }
    /// The track with the lead.
    public var of: ID
    public var kind: Kind
    public init(of: ID, kind: Kind) {
        self.of = of
        self.kind = kind
    }
}

extension Song {
    /// The lead a track belongs to: its own, or the one it was sung for.
    public func lead(of t: ID) -> Track? {
        guard let k = track(t), isVoice(k), k.guide != true else { return nil }
        return k.sings.flatMap { track($0.of) } ?? k
    }
    public func layers(of lead: ID) -> [Track] { tracks.filter { $0.sings?.of == lead } }
    public func layer(_ k: VoiceLayer.Kind, of lead: ID) -> Track? { tracks.first { $0.sings == VoiceLayer(of: lead, kind: k) } }

    public struct Stretch: Hashable, Sendable, Identifiable {
        public var name: String, from: Double, to: Double
        public var id: Double { from }
    }
    /// The parts of the song a lead sings in, each name once: a hook that comes three times is sung for once.
    public func sungParts(of lead: ID) -> [Stretch] {
        let r = regions(on: lead).filter { $0.use.muted != true }
        guard !r.isEmpty else { return [] }
        var out: [Stretch] = []
        for m in (markers ?? []).sorted(by: { $0.at < $1.at }) where !out.contains(where: { $0.name == m.name }) {
            // Somebody breathes in before a part begins, and the last word goes on after it ends.
            let sung = r.reduce(0) { $0 + max(0, min($1.end, m.end) - max($1.start, m.at)) }
            if sung > min(m.length * 0.2, 4) { out.append(Stretch(name: m.name, from: m.at, to: m.end)) }
        }
        return out.isEmpty ? r.map { Stretch(name: "Bar \(Int(bar($0.start + 0.5).rounded(.down)))", from: $0.start, to: $0.end) } : out
    }
    /// From the breath before the first word of a part to the end of its last one.
    public func sungReach(of lead: ID, in s: Stretch) -> ClosedRange<Double>? {
        let bar = barLength(at: s.from)
        let r = regions(on: lead).filter { p in
            p.use.muted != true && min(p.end, s.to) - max(p.start, s.from) > min(p.length * 0.4, bar)
        }
        guard let a = r.map(\.start).min(), let b = r.map(\.end).max() else { return nil }
        let from = max(0, max(a, s.from - bar) - 0.5)
        let to = min(b, s.to + bar) + 0.75
        return to > from + 1 ? from...to : nil
    }
    /// A part whose lead is a copy gets the same copy of what was sung on top of it. What was copied there before goes; what was sung there stays.
    /// - Returns: how many more places have it now.
    @discardableResult public mutating func followCopies(of use: ID) -> Int {
        guard let p = region(use), let t = track(of: p.use), let lead = track(t)?.sings?.of, let mine = clip(in: use) else { return 0 }
        /// Where the beginning of a file would lie in the song.
        func zero(_ q: Placed) -> [ID: Double] {
            guard let c = clip(in: q.use.id) else { return [:] }
            return Dictionary(c.heard.map { ($0.take.file, q.origin + c.start - $0.take.offset * c.tempo / 60) }) { a, _ in a }
        }
        let leads = regions(on: lead).filter { $0.use.muted != true }
        let under = leads.filter { min($0.end, p.end) - max($0.start, p.start) > min($0.length, p.length) * 0.3 }
        var moves: [Double] = []
        for q in under {
            for (f, z) in zero(q) {
                for o in leads where o.use.id != q.use.id {
                    guard let y = zero(o)[f], abs(y - z) > 1, !moves.contains(where: { abs($0 - (y - z)) < 0.1 }) else { continue }
                    moves.append(y - z)
                }
            }
        }
        let files = Set(mine.takes.map(\.file))
        var n = 0
        for d in moves.sorted() {
            let a = p.start + d
            let b = p.end + d
            guard a > -0.01 else { continue }
            let there = regions(on: t).filter { $0.use.id != use && $0.use.muted != true && $0.start < b - 0.05 && $0.end > a + 0.05 }
            let old = there.filter { q in clip(in: q.use.id).map { Set($0.takes.map(\.file)).isSubset(of: files) } == true }
            guard old.count == there.count else { continue }
            delete(regions: old.map(\.use.id))
            n += copy([use], by: d, curves: false).isEmpty ? 0 : 1
        }
        return n
    }
}
