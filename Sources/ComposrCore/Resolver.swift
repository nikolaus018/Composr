import Foundation

/// A note as it will actually sound: the product of notes × rhythm × articulation × feel.
public struct ResolvedNote: Hashable, Sendable {
    public var lane: ID
    /// Index of the hit within the lane across the whole section; the key for tweaks.
    public var ordinal: Int
    public var step: Int
    public var pitch: Int
    public var start: Double
    public var length: Double
    public var velocity: Double
    /// Time before feel and tweaks, for display.
    public var raw: Double
    /// Connects to the previous note without a new attack on mono sounds.
    public var tied: Bool
    /// Stops when its length ends, even on one-shot drum sounds.
    public var gated: Bool
    /// Only there to be seen.
    public var muted = false
    /// The syllable that's sung on it.
    public var lyric: String?
    public var end: Double { start + length }
}

public struct SectionContext: Sendable {
    public var chords: [ChordEvent]
    public var length: Double
    public var bar: Double
    public var tempo: Double
    public var key: Key
    /// A block's transpose. Zero for drums and slices, whose keys pick sounds instead of pitches: see `Song.transposes`.
    public var transpose: Int
    public init(chords: [ChordEvent], length: Double, bar: Double, tempo: Double, key: Key, transpose: Int = 0) {
        self.chords = chords.sorted { $0.beat < $1.beat }
        self.length = length
        self.bar = bar
        self.tempo = tempo
        self.key = key
        self.transpose = transpose
    }
    public init(song: Song, section: Section, transpose: Int = 0) {
        self.init(
            chords: section.chords, length: song.length(of: section), bar: song.barLength, tempo: section.tempo ?? song.tempo,
            key: song.key, transpose: transpose)
    }
    public func chordIndex(at beat: Double) -> Int? {
        guard !chords.isEmpty else { return nil }
        return chords.lastIndex { $0.beat <= beat + 1e-6 } ?? 0
    }
    public func chord(at beat: Double) -> Chord? { chordIndex(at: beat).map { chords[$0].chord } }
}

/// Deterministic noise, so "random" choices repeat exactly on every playback and export.
public func hashUnit(_ parts: UInt64...) -> Double {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for p in parts {
        h ^= p
        h = h &* 0x100_0000_01b3
        h ^= h >> 29
        h = h &* 0xbf58_476d_1ce4_e5b9
        h ^= h >> 32
    }
    return Double(h >> 11) / Double(UInt64(1) << 53)
}
func stableHash(_ s: String) -> UInt64 { s.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } }

extension Feel {
    /// Where a raw time ends up. `seed` picks the humanising offset.
    /// `step` is the rhythm's own grid. `exact` notes were put where they are on purpose and are only swung and pushed.
    public func time(_ raw: Double, tempo: Double, seed: UInt64, step: Double? = nil, exact: Bool = false) -> Double {
        let g = tightenGrid(step)
        let gridded = (raw / g).rounded() * g
        var t = exact ? raw : raw + (gridded - raw) * tighten
        // Swing bends time inside each pair, so notes between grid lines move proportionally.
        if swing != 50, swingGrid > 0, swings(step) {
            let pair = swingGrid * 2
            // Played timing just ahead of a pair belongs to that pair's downbeat, not the previous off-beat.
            let base = ((t + 1e-9) / pair).rounded(.down) * pair
            let x = (t - base) / pair
            let s = min(0.9, max(0.1, swing / 100))
            t = base + (x < 0.5 ? x * 2 * s : s + (x - 0.5) * 2 * (1 - s)) * pair
        }
        if !groove.isEmpty { t += groove[mod(Int((raw / grid).rounded()), groove.count)] * grid }
        var ms = push
        if human > 0 {
            // Sum of two uniforms: mostly small deviations, occasionally larger.
            ms += (hashUnit(seed, 1) + hashUnit(seed, 2) - 1) * human
        }
        return t + ms / 1000 * tempo / 60
    }
    /// Triplets already have their own lilt; bending them again would smear it.
    private func swings(_ step: Double?) -> Bool {
        guard let step, step > 0.01 else { return true }
        let k = max(step, swingGrid) / min(step, swingGrid)
        return abs(k - k.rounded()) < 0.001
    }
    /// What timing is tightened to: the feel's grid, unless the rhythm is written in steps that don't fit it, like triplets or 1/32 notes.
    public func tightenGrid(_ step: Double?) -> Double {
        guard let step, step > 0.01 else { return grid }
        let k = step / grid
        return k > 0.99 && abs(k - k.rounded()) < 0.001 ? grid : step
    }
    public func velocity(_ v: Double, raw: Double, seed: UInt64) -> Double {
        var v = v
        if !accents.isEmpty { v *= accents[mod(Int((raw / grid).rounded()), accents.count)] }
        if humanVelocity > 0 { v *= 1 + (hashUnit(seed, 3) * 2 - 1) * humanVelocity }
        return v
    }
}

public enum Resolver {
    struct Occurrence { var ordinal: Int, raw: Double, cycle: Int, hit: Hit }

    static func occurrences(_ r: Rhythm, length: Double) -> [Occurrence] {
        guard r.length > 0.01 else { return [] }
        let hits = r.hits.sorted { $0.time < $1.time }
        var out: [Occurrence] = []
        var cycle = 0
        var n = 0
        while Double(cycle) * r.length < length - 1e-6 {
            for h in hits {
                let t = Double(cycle) * r.length + h.time
                // A hit played slightly early or late still belongs here; only the section end cuts it.
                if t < length - 1e-6, h.time < r.length { out.append(Occurrence(ordinal: n, raw: t, cycle: cycle, hit: h)) }
                n += 1
            }
            cycle += 1
        }
        return out
    }

    /// - Parameter silent: also the notes that are muted, for showing them.
    public static func resolve(_ part: Part, in cx: SectionContext, rhythms: [Rhythm], feels: [Feel], silent: Bool = false)
        -> [ResolvedNote]
    {
        if part.muted { return [] }
        var feel = feels.first { $0.id == part.feel } ?? Feel(name: "As played", tighten: 0)
        feel.push += part.push
        var all: [ResolvedNote] = []
        for lane in part.lanes where !lane.muted {
            guard let r = rhythms.first(where: { $0.id == lane.rhythm }) else { continue }
            all += resolve(lane, rhythm: r, feel: feel, in: cx)
        }
        if !silent { all.removeAll { $0.muted } }
        all.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        // The same key can't be held twice: a repeat ends the earlier note.
        var last: [Int: Int] = [:]
        for i in all.indices {
            if let j = last[all[i].pitch], all[j].end > all[i].start { all[j].length = max(0.005, all[i].start - all[j].start) }
            last[all[i].pitch] = i
        }
        return all
    }

    static func resolve(_ lane: Lane, rhythm: Rhythm, feel: Feel, in cx: SectionContext) -> [ResolvedNote] {
        let laneSeed = stableHash(lane.id)
        let occ = occurrences(rhythm, length: cx.length)
        let voicings: [[Int]]
        switch lane.source {
        case .chords(let v): voicings = v.voice(cx.chords.map(\.chord), center: lane.center)
        case .arp: voicings = Voicing.close.voice(cx.chords.map(\.chord), center: lane.center)
        default: voicings = []
        }

        struct Pending {
            var o: Occurrence, time: Double, pitches: [StepNote], step: Int, art: Articulation, velocity: Double, tweak: Tweak?,
                chordIndex: Int?
        }
        var pending: [Pending] = []
        var counter = 0
        var lastKey = -1
        for o in occ {
            let fg = feel.tightenGrid(rhythm.grid)
            let grid = (o.raw / fg).rounded() * fg
            // Chords are looked up at the intended time, so a pushed downbeat still gets the new chord.
            let nominal = o.hit.exact != true && abs(grid - o.raw) < fg * 0.5 ? grid : o.raw
            let ci = cx.chordIndex(at: min(nominal, cx.length - 1e-3))
            let restartKey: Int
            switch lane.restart {
            case .flow: restartKey = 0
            case .rhythm: restartKey = o.cycle
            case .bar: restartKey = Int((nominal / cx.bar + 1e-6).rounded(.down))
            case .chord: restartKey = ci ?? 0
            }
            if restartKey != lastKey {
                counter = 0
                lastKey = restartKey
            }
            let index = counter
            counter += 1
            let seed = laneSeed &+ UInt64(o.ordinal) &* 0x9e37_79b9_7f4a_7c15
            if o.hit.chance < 1, hashUnit(seed, 7) >= o.hit.chance { continue }

            var notes: [StepNote] = []
            var art = lane.articulation
            var stepIndex = index
            var accent = 1.0
            switch lane.source {
            case .written:
                guard !lane.steps.isEmpty else { continue }
                stepIndex = index % lane.steps.count
                let s = lane.steps[stepIndex]
                if let a = s.articulation { art = a }
                if s.accent { accent = 1.25 }
                notes = s.notes
                if lane.follow != .off, let ci, let from = s.over ?? cx.chords.first?.chord {
                    let to = cx.chords[ci].chord
                    if from != to {
                        if lane.follow == .smooth {
                            let moved = Chord.followSmooth(notes.map(\.pitch), to: to)
                            for i in notes.indices { notes[i].pitch = moved[i] }
                        } else {
                            for i in notes.indices { notes[i].pitch = Chord.follow(notes[i].pitch, from: from, to: to, key: cx.key) }
                        }
                    }
                }
            case .chords:
                guard let ci else { continue }
                notes = voicings[ci].map { StepNote($0) }
            case .root:
                guard let ci else { continue }
                notes = [StepNote(lane.center - mod(lane.center - cx.chords[ci].chord.bassNote, 12))]
            case .arp(let style, let octaves):
                guard let ci else { continue }
                let base = voicings[ci]
                var line = (0..<max(1, octaves)).flatMap { o in base.map { $0 + 12 * o } }
                switch style {
                case .up: break
                case .down: line.reverse()
                case .upDown: if line.count > 2 { line += line[1..<line.count - 1].reversed() }
                case .thumb: line = line.dropFirst().flatMap { [line[0], $0] }
                case .random: line = [line[Int(hashUnit(seed, 11) * Double(line.count)) % line.count]]
                }
                notes = [StepNote(line[index % line.count])]
            }
            let tw = lane.tweaks[o.ordinal]
            if tw?.muted == true { continue }
            if let a = tw?.articulation { art = a }
            let t = feel.time(o.raw, tempo: cx.tempo, seed: seed, step: rhythm.grid, exact: o.hit.exact == true) + (tw?.shift ?? 0)
            let v = tw?.velocity ?? feel.velocity(o.hit.velocity * accent, raw: o.raw, seed: seed)
            pending.append(
                Pending(
                    o: o, time: max(0, t), pitches: notes, step: stepIndex, art: art, velocity: v * lane.velocity, tweak: tw, chordIndex: ci
                ))
        }
        pending.sort { $0.time < $1.time }

        var out: [ResolvedNote] = []
        for (i, p) in pending.enumerated() where !p.pitches.isEmpty {
            let next = i + 1 < pending.count ? pending[i + 1].time : max(cx.length, p.time + 0.05)
            let gap = max(0.02, next - p.time)
            var length: Double
            switch p.art.style {
            case .legato, .cut: length = gap
            case .short: length = max(0.03, min(gap, 1) * p.art.amount)
            case .ring:
                let change = p.chordIndex.flatMap { $0 + 1 < cx.chords.count ? cx.chords[$0 + 1].beat : nil } ?? cx.length
                // A note already ahead of the change belongs to the chord it was given.
                length = max(gap, change - p.time)
            case .played:
                length = p.o.hit.length ?? gap
                // Tiny gaps and small overlaps in playing are accidents: join them up. Real overlaps are kept.
                if abs(length - gap) < 0.16 { length = gap }
            }
            if let l = p.tweak?.length { length = max(0.02, l) }
            let gated = p.art.style != .ring
            // Notes given a length of their own are struck anew. They only slide where they really overlap, and the instrument sees that by itself. Otherwise an 808 would be hit once and fade through the whole line.
            let drawn = i > 0 && (pending[i - 1].tweak?.length != nil || pending[i - 1].pitches.contains { $0.length != nil })
            let previousConnects = i > 0 && !drawn && pending[i - 1].art.style == .legato && !pending[i - 1].pitches.isEmpty
            let rolls = max(1, p.o.hit.roll)
            let slot = rhythm.grid / Double(rolls)
            for k in 0..<rolls {
                let kt = Double(k) * slot
                let len = rolls > 1 ? min(k == rolls - 1 ? max(0.02, length - kt) : slot, length) : length
                for n in p.pitches {
                    let start = p.time + kt + n.offset
                    out.append(
                        ResolvedNote(
                            lane: lane.id, ordinal: p.o.ordinal, step: p.step,
                            pitch: min(127, max(0, n.pitch + (p.tweak?.pitch ?? 0) + cx.transpose)),
                            start: start, length: max(0.02, n.length ?? (len - n.offset)),
                            velocity: min(
                                1, max(0.02, p.velocity * n.velocity * (rolls > 1 ? 0.75 + 0.25 * Double(k + 1) / Double(rolls) : 1))),
                            raw: p.o.raw, tied: previousConnects && p.art.style == .legato && k == 0, gated: gated, muted: n.muted == true,
                            lyric: k == 0 ? n.lyric : nil))
                }
            }
        }
        return out
    }
}
