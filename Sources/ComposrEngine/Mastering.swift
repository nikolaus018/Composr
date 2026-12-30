import Accelerate
import ComposrCore
import Foundation

extension Exporter {
    /// Runs a finished sound through a row of effects, as they'd play in the song, and takes out the time they need to look ahead.
    public static func run(_ slots: [EffectSlot], on x: [[Float]], tempo: Double = 120) -> [[Float]] {
        guard x.count == 2, let n = x.first?.count, n > 0 else { return x }
        let fx = slots.filter { !$0.bypass }.compactMap { s -> Effect? in
            guard let k = EffectKind.find(s.type) else { return nil }
            let e = k.make(k)
            e.params.apply(s.params.mapValues { Float($0) })
            e.ready()
            return e
        }
        let late = fx.reduce(0) { $0 + $1.latency }
        var l = x[0] + [Float](repeating: 0, count: late + maxBlock)
        var r = x[1] + [Float](repeating: 0, count: late + maxBlock)
        l.withUnsafeMutableBufferPointer { a in
            r.withUnsafeMutableBufferPointer { b in
                var at = 0
                while at + maxBlock <= a.count {
                    let cx = FXContext(tempo: Float(tempo), beat: Double(at) / engineRate * tempo / 60, playing: true)
                    for e in fx {
                        e.params.smooth()
                        e.process(a.baseAddress! + at, b.baseAddress! + at, maxBlock, cx)
                    }
                    at += maxBlock
                }
            }
        }
        return [Array(l[late..<late + n]), Array(r[late..<late + n])]
    }
}

/// Listens to the whole song and sets the effects on the master, the way one would finish it for release.
public enum Mastering {
    /// How finished records are balanced from 100 Hz up, in thirds of an octave against their middle. Drawn through the middle of 34 released songs, measured in five bands.
    static let balanced: [Double] = [5, 4.5, 4, 3.5, 3, 2.5, 2, 1, 0.5, 0, -0.5, -1.5, -2.5, -3.5, -4.5, -5.5, -6.5, -7, -7.5, -7.5, -7.5, -8]
    public struct Result: Sendable {
        public var effects: [EffectSlot], volume: Double, before: Loudness, after: Loudness
    }
    /// From the thirds of an octave a voice is measured in to the bands of the Match EQ.
    static func bands(_ d: [Double]) -> [Double] {
        VoiceEffects.matchBands.map { c in
            let x = log2(Double(c) / 100) * 3
            let i = min(d.count - 2, max(0, Int(x)))
            return d[i] + (d[i + 1] - d[i]) * min(1, max(0, x - Double(i)))
        }
    }
    /// - Parameters:
    ///   - loudness: LUFS to reach.
    ///   - like: how another record is balanced, instead of the usual.
    /// - Returns: nil when nothing plays.
    public static func run(_ song: Song, store: AudioStore, loudness: Double, like: [Double]? = nil, amount: Double = 0.5) -> Result? {
        guard let m = song.tracks.firstIndex(where: { $0.kind == .master }) else { return nil }
        var bare = song
        bare.tracks[m].effects = []
        bare.tracks[m].volume = 0
        // As it is now and without anything on the master, both at once.
        let both = [song, bare]
        nonisolated(unsafe) var got = [[[Float]]](repeating: [], count: 2)
        got.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let o = b
            DispatchQueue.concurrentPerform(iterations: 2) { i in o[i] = Exporter.render(both[i], store: store, tail: 2) }
        }
        let before = measured(got[0])
        let x = got[1]
        guard Exporter.measure(x).integrated > -60 else { return nil }
        // Broad and gentle: half of what's off, never more than three decibels. The rest is how this song is meant to sound.
        let tone = VoiceTone.spectrum(vDSP.multiply(0.5, vDSP.add(x[0], x[1])))
        let off = tone.map { t in zip(like ?? balanced, t).map { min(3, max(-3, ($0 - $1) * amount)) } }
        var chain = [EffectSlot("eq", ["lowCut": 25, "lowSlope": 1])]
        if let off {
            var p: [String: Double] = ["mix": 1]
            for (i, v) in bands(off).enumerated() where abs(v) >= 0.3 { p["b\(i)"] = (v * 10).rounded() / 10 }
            if p.count > 1 { chain.append(EffectSlot("match", p)) }
        }
        // Holds the loudest moments together, one or two decibels, no more.
        let levels = stride(from: 0, to: x[0].count - 480, by: 480).map { i -> Float in
            var a: Float = 0
            for k in i..<i + 480 { a = max(a, max(abs(x[0][k]), abs(x[1][k]))) }
            return a
        }.filter { $0 > 0.001 }.sorted()
        let loud = levels.isEmpty ? -12 : Double(gainToDb(levels[levels.count * 9 / 10]))
        chain.append(
            EffectSlot(
                "comp",
                ["threshold": max(-40, min(-2, loud - 4)).rounded(), "ratio": 1.8, "attack": 0.03, "release": 0.15, "model": 3, "scHP": 90])
        )
        let y = Exporter.run(chain, on: x)
        var gain = loudness - Exporter.measure(y).integrated
        var volume = 0.0
        var lim = EffectSlot("limiter", ["ceiling": -1, "release": 0.1, "tp": 1])
        if gain < 0 {
            // Already louder than wanted: the fader does it, and nothing is squeezed.
            volume = gain
            gain = 0
        }
        var z = y
        for _ in 0..<12 {
            lim.params["gain"] = (min(24, max(0, gain)) * 10).rounded() / 10
            z = Exporter.run([lim], on: y)
            let miss = loudness - volume - Exporter.measure(z).integrated
            if gain <= 0 || abs(miss) < 0.15 || gain >= 24 { break }
            // The harder it's pushed, the less comes out of every decibel.
            gain += miss * (gain > 4 ? 1.7 : 1)
        }
        chain.append(lim)
        if volume != 0 { z = z.map { vDSP.multiply(Float(pow(10, volume / 20)), $0) } }
        return Result(effects: chain, volume: (volume * 10).rounded() / 10, before: before, after: measured(z))
    }
    static func measured(_ x: [[Float]]) -> Loudness {
        var m = Exporter.measure(x)
        m.truePeak = Double(gainToDb(x.map(LoudnessMeter.truePeak).max() ?? 0))
        return m
    }
}

/// Makes takes that were sung at other distances, on other days or into other microphones sound like one recording: equally loud, and with the same colour. The room around a voice stays what it was.
public enum TakeMatch {
    public struct Setting: Sendable, Equatable {
        public var gain: Double, tone: [Double]?
        public init(gain: Double, tone: [Double]?) {
            self.gain = gain
            self.tone = tone
        }
    }
    /// - Parameter like: the take the others follow; without one they meet in the middle.
    /// - Returns: what to set, by take, or nil when there are fewer than two to compare.
    public static func run(_ clips: [AudioClip], store: AudioStore, like: ID? = nil) -> [ID: Setting]? {
        var seen = Set<ID>()
        let takes = clips.flatMap { c in c.takes.map { (c, $0) } }.filter { seen.insert($0.1.id).inserted }
        struct Heard { var id: ID, x: [Float], tone: [Double], loud: Double, secs: Double }
        let all = takes.compactMap { c, t -> Heard? in
            guard let f = store.channels(t.file), let n = f.first?.count else { return nil }
            let a = max(0, Int((t.sung?.from ?? t.offset) * engineRate))
            let b = min(n, Int((t.sung?.to ?? t.offset + c.length * 60 / c.tempo) * engineRate))
            guard b - a > 48000 else { return nil }
            let x = Array(f[0][a..<b])
            guard let s = VoiceTone.spectrum(x) else { return nil }
            let m = Exporter.measure([x, x]).integrated
            return m < -65 ? nil : Heard(id: t.id, x: x, tone: s, loud: m, secs: Double(b - a) / engineRate)
        }
        guard all.count > 1 else { return nil }
        let lead = all.first { $0.id == like }
        let sum = all.reduce(0) { $0 + $1.secs }
        let want = lead?.tone ?? all[0].tone.indices.map { i in all.reduce(0) { $0 + $1.tone[i] * $1.secs } / sum }
        let gains = Dictionary(takes.map { ($0.1.id, $0.1.gain ?? 0) }) { a, _ in a }
        let level =
            lead.map { $0.loud + (gains[$0.id] ?? 0) }
            ?? {
                let l = all.map { $0.loud + (gains[$0.id] ?? 0) }.sorted()
                return l[l.count / 2]
            }()
        return Dictionary(
            uniqueKeysWithValues: all.map { h in
                // The bands overlap, so what's still missing is looked at again a few times. Neighbours are averaged: a single sung note mustn't bend the curve.
                var b = [Double](repeating: 0, count: VoiceEffects.matchBands.count)
                if h.id != lead?.id {
                    for _ in 0..<4 {
                        let now = VoiceTone.spectrum(AudioStore.toned([h.x], b)[0]) ?? h.tone
                        let raw = zip(want, now).map { $0 - $1 }
                        let smooth = raw.indices.map { i in
                            let r = max(0, i - 1)...min(raw.count - 1, i + 1)
                            return r.reduce(0) { $0 + raw[$1] } / Double(r.count)
                        }
                        b = zip(b, Mastering.bands(smooth)).map { min(9, max(-9, $0 + $1 * 0.7)) }
                    }
                }
                b = b.map { ($0 * 10).rounded() / 10 }
                let tone = b.allSatisfy { abs($0) < 0.8 } ? nil : b
                let y = tone.map { AudioStore.toned([h.x], $0)[0] } ?? h.x
                let g = level - Exporter.measure([y, y]).integrated
                return (h.id, Setting(gain: (min(24, max(-24, g)) * 10).rounded() / 10, tone: tone))
            })
    }
}
extension EffectKind {
    /// What an effect is called on its track. The second of a kind has its number, "EQ 2", so either EQ of a voice can be automated.
    public func name(of e: EffectSlot, on t: Track) -> String {
        let same: [EffectSlot] = t.effects.filter { $0.type == e.type }
        guard let i = same.firstIndex(where: { $0.id == e.id }), i > 0 else { return name }
        return "\(name) \(i + 1)"
    }
}
extension Song {
    public func clips(of t: ID) -> [AudioClip] { sections.flatMap { $0.parts[t]?.clips ?? [] } }
    /// What lies somewhere in the song and isn't muted. A pattern can be left over from a region that was deleted.
    public var heardSections: Set<ID> { Set(placed.filter { $0.use.muted != true }.map(\.use.section)) }
    /// The recordings of a track that are heard in the song. A deleted take was once called noisy for ever, whatever was done to the others.
    public func heardClips(of t: ID) -> [AudioClip] {
        let on = heardSections
        return sections.filter { on.contains($0.id) }.flatMap { $0.parts[t]?.clips ?? [] }
    }
    public mutating func set(takes: [ID: TakeMatch.Setting], on t: ID) {
        for i in sections.indices {
            guard var p = sections[i].parts[t], !p.clips.isEmpty else { continue }
            for c in p.clips.indices {
                for k in p.clips[c].takes.indices {
                    guard let s = takes[p.clips[c].takes[k].id] else { continue }
                    p.clips[c].takes[k].gain = s.gain
                    p.clips[c].takes[k].tone = s.tone
                }
            }
            sections[i].parts[t] = p
        }
    }
}
