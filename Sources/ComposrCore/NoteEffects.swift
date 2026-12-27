import Foundation

/// Something that changes the notes on their way to an instrument. What's written or recorded stays as it was played.
/// A track has at most one of each, and they always work in the same order: transpose, chord, arpeggiator, velocity.
public struct NoteEffect: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case transpose, chord, arp, velocity
        public var title: String {
            switch self {
            case .transpose: "Transpose"
            case .chord: "Chord Trigger"
            case .arp: "Arpeggiator"
            case .velocity: "Velocity"
            }
        }
        public var about: String {
            switch self {
            case .transpose: "Moves every note up or down, and into the key of the song if you like"
            case .chord: "One key plays a whole chord that fits the key of the song"
            case .arp: "Plays the notes you hold one after the other, in time with the song"
            case .velocity: "Evens out how hard notes are played, or varies it"
            }
        }
        public var defaults: [String: Double] {
            switch self {
            case .transpose: ["semitones": 0, "fit": 0]
            case .chord: ["shape": 0, "inversion": 0]
            case .arp: ["rate": 3, "order": 0, "octaves": 1, "gate": 0.8]
            case .velocity: ["low": 0, "high": 1, "random": 0]
            }
        }
    }
    public var kind: Kind
    public var params: [String: Double]
    public var bypass: Bool
    public var id: String { kind.rawValue }
    public init(_ kind: Kind, _ params: [String: Double] = [:], bypass: Bool = false) {
        self.kind = kind
        self.params = params
        self.bypass = bypass
    }
    public static let rates: [(name: String, beats: Double)] = [
        ("1/4", 1), ("1/8", 0.5), ("1/8 Triplet", 1.0 / 3), ("1/16", 0.25), ("1/16 Triplet", 1.0 / 6), ("1/32", 0.125),
    ]
    public static let orders = ["Up", "Down", "Up & Down", "As Played", "Random", "Chord"]
    public static let shapes = ["Triad", "Seventh", "Ninth", "Add 9", "Sus 2", "Sus 4", "Fifth", "Octave"]
    public static let inversions = ["Root Position", "First Inversion", "Second Inversion"]
}

/// The note effects of a track, worked out for one key. The same numbers serve written notes and playing live.
public struct NoteEffects: Hashable, Sendable {
    public struct Arp: Hashable, Sendable { public var rate: Double, order: Int, octaves: Int, gate: Double }
    /// For each key, the notes it plays.
    public var map: [[Int]]?
    public var arp: Arp?
    public var low = 0.0, high = 1.0, random = 0.0
    /// - Returns: nil when nothing would change.
    public init?(_ all: [NoteEffect]?, key: Key) {
        guard let on = all?.filter({ !$0.bypass }), !on.isEmpty else { return nil }
        func get(_ e: NoteEffect, _ k: String, _ r: ClosedRange<Double>) -> Double {
            let v = e.params[k] ?? e.kind.defaults[k] ?? 0
            return v.isFinite ? min(r.upperBound, max(r.lowerBound, v)) : r.lowerBound
        }
        let tr = on.first { $0.kind == .transpose }
        let ch = on.first { $0.kind == .chord }
        if tr != nil || ch != nil {
            let up = tr.map { Int(get($0, "semitones", -36...36).rounded()) } ?? 0
            let fit = tr.map { get($0, "fit", 0...1) > 0.5 } ?? false
            map = (0..<128).map { p in
                var x = p + up
                if fit { x = key.nearestInScale(x) }
                guard let ch else { return [min(127, max(0, x))] }
                return NoteEffects.chord(
                    on: x, shape: Int(get(ch, "shape", 0...Double(NoteEffect.shapes.count - 1))),
                    inversion: Int(get(ch, "inversion", 0...2)),
                    key: key
                ).map { min(127, max(0, $0)) }
            }
        }
        if let e = on.first(where: { $0.kind == .arp }) {
            arp = Arp(
                rate: NoteEffect.rates[Int(get(e, "rate", 0...Double(NoteEffect.rates.count - 1)))].beats,
                order: Int(get(e, "order", 0...Double(NoteEffect.orders.count - 1))), octaves: Int(get(e, "octaves", 1...4)),
                gate: get(e, "gate", 0.05...1.5))
        }
        if let e = on.first(where: { $0.kind == .velocity }) {
            low = get(e, "low", 0...1)
            high = max(low, get(e, "high", 0...1))
            random = get(e, "random", 0...1)
        }
    }
    /// What one key can stand for, in the order of the chord trigger.
    public static let chordNames = ["Triad", "Seventh", "Ninth", "Added Ninth", "Sus2", "Sus4", "Power Chord", "Octave"]
    public static func chord(on p: Int, shape: Int, inversion: Int = 0, key: Key) -> [Int] {
        let s = key.scale.harmonySteps
        let pc = mod(p - key.tonic, 12)
        // A key outside the scale takes the shape of the step below it.
        let d = s.lastIndex { $0 <= pc } ?? 0
        func step(_ k: Int) -> Int { p + s[(d + k) % s.count] + (d + k) / s.count * 12 - s[d] }
        var o: [Int]
        switch shape {
        case 1: o = [0, 2, 4, 6].map(step)
        case 2: o = [0, 2, 4, 6, 8].map(step)
        case 3: o = [0, 2, 4, 8].map(step)
        case 4: o = [0, 1, 4].map(step)
        case 5: o = [0, 3, 4].map(step)
        case 6: return [p, p + 7]
        case 7: return [p, p + 12]
        default: o = [0, 2, 4].map(step)
        }
        for i in 0..<min(inversion, o.count - 1) { o[i] += 12 }
        return o.sorted()
    }
    public func pitches(_ p: Int) -> [Int] { map.map { $0[min(127, max(0, p))] } ?? [p] }
    public func velocity(_ v: Double, _ seed: UInt64) -> Double {
        let x = low + (high - low) * v + (random > 0 ? (hashUnit(seed, 21) * 2 - 1) * random * 0.5 : 0)
        return min(1, max(0.02, x))
    }
    /// Which of the held notes comes next. `held` is in the order the keys went down.
    /// - Parameter n: how many steps have passed since the first key went down.
    public static func pick(_ held: Int, _ octaves: Int, order: Int, step n: Int, seed: UInt64) -> (note: Int, octave: Int) {
        let all = max(1, held * octaves)
        var i: Int
        switch order {
        case 1: i = all - 1 - n % all
        case 2:
            let round = max(1, 2 * all - 2)
            i = n % round
            if i >= all { i = round - i }
        case 4:
            // Runs on the audio thread too, so without a list of arguments.
            var h = (seed ^ UInt64(truncatingIfNeeded: n) &* 0x9e37_79b9_7f4a_7c15) &* 0xbf58_476d_1ce4_e5b9
            h ^= h >> 31
            h = h &* 0x94d0_49bb_1331_11eb
            i = Int((h >> 33) % UInt64(all))
        default: i = n % all
        }
        return (i % held, i / held)
    }

    /// Written notes as they sound. Times are beats of the section, which starts at `at` in the song.
    public func apply(_ notes: [ResolvedNote], at: Double, length: Double, feel: Feel?, tempo: Double) -> [ResolvedNote] {
        var all: [ResolvedNote] = []
        for n in notes {
            for p in pitches(n.pitch) {
                var x = n
                x.pitch = p
                all.append(x)
            }
        }
        if let a = arp, !all.isEmpty { all = arpeggio(all, a, at: at, length: length, feel: feel, tempo: tempo) }
        if low > 0 || high < 1 || random > 0 {
            for i in all.indices {
                all[i].velocity = velocity(
                    all[i].velocity, UInt64(bitPattern: Int64((all[i].start * 960).rounded())) &+ UInt64(all[i].pitch))
            }
        }
        all.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        // The same key can't be held twice: a repeat ends the earlier note, and two at once are one.
        var last: [Int: Int] = [:]
        var gone = Set<Int>()
        for i in all.indices {
            if let j = last[all[i].pitch] {
                if all[i].start - all[j].start < 0.002 {
                    all[j].length = max(all[j].length, all[i].length)
                    all[j].velocity = max(all[j].velocity, all[i].velocity)
                    gone.insert(i)
                    continue
                }
                if all[j].end > all[i].start { all[j].length = max(0.005, all[i].start - all[j].start) }
            }
            last[all[i].pitch] = i
        }
        return gone.isEmpty ? all : all.indices.filter { !gone.contains($0) }.map { all[$0] }
    }
    private func arpeggio(_ all: [ResolvedNote], _ a: Arp, at: Double, length: Double, feel: Feel?, tempo: Double) -> [ResolvedNote] {
        let notes = all.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        let end = min(length, notes.map(\.end).max()!)
        var o: [ResolvedNote] = []
        var n = 0
        var from = 0
        var straight = feel
        straight?.human = 0
        // Steps lie on the beats of the song.
        var k = ((at + notes[0].start) / a.rate - 0.3).rounded(.up)
        while true {
            let t = k * a.rate - at
            k += 1
            if t >= end - 0.001 { break }
            // A key pressed a little late still counts for this step.
            let slack = a.rate * 0.3
            while from < notes.count, notes[from].end <= t + 0.001 { from += 1 }
            var held: [ResolvedNote] = []
            for x in notes[from...] {
                if x.start > t + slack { break }
                if x.end > t + min(slack, 0.02), !held.contains(where: { $0.pitch == x.pitch }) { held.append(x) }
            }
            guard !held.isEmpty else {
                n = 0
                continue
            }
            if a.order != 3 { held.sort { $0.pitch < $1.pitch } }
            let start = max(0, straight?.time(max(0, t), tempo: tempo, seed: 0, step: a.rate, exact: true) ?? t)
            func put(_ x: ResolvedNote, _ up: Int) {
                var y = x
                y.pitch = min(127, x.pitch + 12 * up)
                y.start = start
                y.length = max(0.02, a.rate * a.gate)
                y.raw = max(0, t)
                y.tied = false
                y.gated = true
                o.append(y)
            }
            if a.order == 5 {
                for x in held { put(x, n % a.octaves) }
            } else {
                let c = NoteEffects.pick(held.count, a.octaves, order: a.order, step: n, seed: stableHash(held[0].lane))
                put(held[c.note], c.octave)
            }
            n += 1
        }
        return o
    }
}
extension Track {
    /// Puts one in or takes it out; there's at most one of each.
    public mutating func setNoteEffect(_ k: NoteEffect.Kind, _ e: NoteEffect?) {
        var l = noteEffects ?? []
        if let i = l.firstIndex(where: { $0.kind == k }) {
            if let e { l[i] = e } else { l.remove(at: i) }
        } else if let e {
            l.append(e)
        }
        noteEffects = l.isEmpty ? nil : l
    }
}
extension Song {
    /// Makes what the note effects of a track play into notes that can be changed one by one, and takes the effects off.
    public mutating func writeNoteEffects(_ t: ID) {
        guard let i = trackIndex(t), tracks[i].kind == .instrument, let fx = NoteEffects(tracks[i].noteEffects, key: key) else {
            if let i = trackIndex(t) { tracks[i].noteEffects = nil }
            return
        }
        func written(_ p: Part, _ x: Section, at: Double) -> Part {
            let fx = keyTrack == nil ? fx : NoteEffects(tracks[i].noteEffects, key: key(at: at)) ?? fx
            guard var l = p.lanes.first(where: { !$0.muted }) ?? p.lanes.first else { return p }
            var q = p
            q.push = 0
            let cx = SectionContext(song: self, section: x)
            let raw = Resolver.resolve(q, in: cx, rhythms: rhythms, feels: [])
            let all = fx.apply(raw, at: at, length: cx.length, feel: nil, tempo: cx.tempo)
            l.velocity = 1
            l.muted = false
            let (m, r) = NoteEdit.write(
                all.map { GridNote(lane: l.id, time: $0.start, pitch: $0.pitch, velocity: $0.velocity, length: $0.length, exact: true) },
                to: l,
                in: cx, grid: 0.25)
            q.lanes = [m]
            q.push = p.push
            rhythms.append(r)
            return q
        }
        for k in sections.indices {
            guard let p = sections[k].parts[t], !p.lanes.isEmpty else { continue }
            let use = placed.first { $0.use.section == sections[k].id }
            sections[k].parts[t] = written(p, sections[k], at: use?.origin ?? 0)
        }
        for k in arrangement.indices where arrangement[k].variation.parts[t] != nil {
            guard let x = effective(arrangement[k]), let p = x.parts[t], let b = section(arrangement[k].section)?.parts[t] else { continue }
            let q = written(p, x, at: placed.first { $0.use.id == arrangement[k].id }?.origin ?? 0)
            arrangement[k].variation.setPart(t, base: b, edited: q)
        }
        tracks[i].noteEffects = nil
    }
}
