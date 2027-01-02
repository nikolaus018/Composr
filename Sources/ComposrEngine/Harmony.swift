import Accelerate
import ComposrCore
import Foundation

extension Tuner {
    /// Every note that was sung, with the pitch it should have.
    static func goals(_ t: PitchTrack, tuning: PitchCorrection, key: Key, chords: [ChordEvent], beat: (Double) -> Double) -> [(
        note: SungNote, goal: Double, chord: Chord?
    )] {
        VoiceAnalysis.notes(t, tuning.edits).map { n in
            let c = chords.last { $0.beat <= beat((n.start + n.end) / 2) }?.chord ?? chords.first?.chord
            return (
                n,
                tuning.edits.filter { $0.kind == nil }.min { abs($0.time - n.start) < abs($1.time - n.start) }.flatMap {
                    abs($0.time - n.start) < 0.05 ? $0.pitch : nil
                } ?? target(n.pitch, tuning.target, key, c), c
            )
        }
    }
    /// The note a harmony sings to this one. In a scale it's so many notes up or down; with chords, the chord's note closest to that.
    static func harmony(to p: Double, steps: Int, key: Key, chord: Chord?) -> Double {
        let scale = Set(key.scale.steps.map { mod($0 + key.tonic, 12) }).sorted()
        guard !scale.isEmpty, steps != 0 else { return p }
        let from = Int(p.rounded())
        // Scales with five or eight notes count in their own steps, so an octave stays an octave.
        if steps % 7 == 0 { return Double(from + steps / 7 * 12) }
        var q = from
        var left = abs(steps)
        var up = steps > 0 ? 1 : -1
        let seven = scale.count == 7
        if seven {
            while left > 0 {
                q += up
                if scale.contains(mod(q, 12)) { left -= 1 }
            }
        } else {
            q = from + up * [0, 2, 4, 5, 7, 9, 11][abs(steps) % 7] + up * abs(steps) / 7 * 12
            if !scale.contains(mod(q, 12)) {
                up = scale.contains(mod(q - 1, 12)) ? -1 : 1
                for _ in 0..<3 where !scale.contains(mod(q, 12)) { q += up }
            }
        }
        guard let chord else { return Double(q) }
        let tones = Set(chord.pitchClasses)
        // Never the same note the lead has.
        return Double(
            (q - 4...q + 4).filter { tones.contains(mod($0, 12)) && abs($0 - from) > 1 }.min {
                (abs($0 - q), abs($0 - from)) < (abs($1 - q), abs($1 - from))
            } ?? q)
    }
}

/// Matches the timing of one voice to another by comparing what they sound like, moment by moment.
enum Aligner {
    static let step = 0.01
    /// Six numbers for every hundredth of a second: how loud five parts of the sound are, and how fast it rises.
    static func features(_ x: [Float]) -> [SIMD8<Float>] {
        let hop = Int(engineRate * step)
        let n = x.count / hop
        guard n > 0 else { return [] }
        var f = (0..<4).map { i in
            var a = SVF()
            a.set([350, 900, 2200, 5000][i], 0.7)
            return a
        }
        var o = [SIMD8<Float>](repeating: .zero, count: n)
        var hp = SVF()
        hp.set(90, 0.7)
        for t in 0..<n {
            var e = SIMD8<Float>.zero
            for i in 0..<hop {
                var r = hp.tick(x[t * hop + i]).hp
                for k in 0..<4 {
                    let q = f[k].tick(r)
                    e[k] += q.lp * q.lp
                    r = q.hp
                }
                e[4] += r * r
            }
            for k in 0..<5 { o[t][k] = 10 * log10(e[k] / Float(hop) + 1e-10) }
        }
        // Each part against how loud it gets at all, so two microphones or two people don't matter.
        for k in 0..<5 {
            let top = o.map { $0[k] }.sorted()[n * 95 / 100]
            for t in 0..<n { o[t][k] = max(-1.6, (o[t][k] - top) / 20) }
        }
        for t in 2..<max(2, n) {
            o[t][5] = clampf(((o[t][1] + o[t][2] + o[t][3]) - (o[t - 2][1] + o[t - 2][2] + o[t - 2][3])) * 0.5, -0.4, 1.2)
        }
        return o
    }
    /// Where each moment of `a` belongs so it falls together with `b`: pairs of seconds, now and then. `reach` is how far apart the two may be.
    static func map(_ a: [SIMD8<Float>], onto b: [SIMD8<Float>], reach: Double = 0.35) -> [(at: Double, to: Double)] {
        let n = min(a.count, b.count + Int(reach / step))
        let R = Int(reach / step)
        let W = 2 * R + 1
        guard n > 20, b.count > 20 else { return [] }
        var cost = [Float](repeating: .infinity, count: W)
        var way = [UInt8](repeating: 0, count: n * W)
        let far: Float = 40
        func gap(_ i: Int, _ j: Int) -> Float {
            let d = a[i] - (b.indices.contains(j) ? b[j] : SIMD8(-1.6, -1.6, -1.6, -1.6, -1.6, 0, 0, 0))
            return (d * d).sum()
        }
        for k in 0..<W { cost[k] = Float(abs(k - R)) * 0.02 }
        for i in 0..<n {
            // Column k is the moment i + k − R of the other voice. Straight on is free, waiting or hurrying costs a little.
            var next = [Float](repeating: .infinity, count: W)
            for k in 0..<W {
                let j = i + k - R
                guard j >= 0 else {
                    next[k] = far * Float(R)
                    continue
                }
                let g = min(far, gap(i, j))
                var best = cost[k]
                var w: UInt8 = 0
                if k + 1 < W, cost[k + 1] + 0.12 < best {
                    best = cost[k + 1] + 0.12
                    w = 1
                }  // the other voice stood still
                if k > 0, cost[k - 1] + 0.12 < best {
                    best = cost[k - 1] + 0.12
                    w = 2
                }  // it went twice as fast
                next[k] = best + g
                way[i * W + k] = w
            }
            cost = next
        }
        var k = cost.indices.min { cost[$0] < cost[$1] }!
        var off = [Float](repeating: 0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            off[i] = Float(k - R)
            switch way[i * W + k] {
            case 1: k += 1
            case 2: k -= 1
            default: break
            }
        }
        // Only what's sung says anything about time. Between the words the shift goes over from one to the next.
        let on = (0..<n).map { i in max(a[i][1], a[i][2], a[i][0]) > -1.15 }
        var pts: [(at: Double, to: Double)] = [(0, 0)]
        var i = 0
        while i < n {
            guard on[i] else {
                i += 1
                continue
            }
            var j = i
            while j < n, on[j] { j += 1 }
            if j - i >= 5 {
                var t = i
                while t < j {
                    let lo = max(i, t - 6)
                    let hi = min(j - 1, t + 6)
                    let w = off[lo...hi].sorted()
                    let s = Double(w[w.count / 2]) * step
                    let at = Double(t) * step
                    if let l = pts.last, at > l.at + 0.03 {
                        pts.append((at, max(l.to + (at - l.at) * 0.45, min(l.to + (at - l.at) * 2.2, at + s))))
                    }
                    t += 8
                }
            }
            i = j
        }
        return pts
    }
}

/// The colour of a voice as a whole: how loud it is in every third of an octave while it sings.
public enum VoiceTone {
    public static let hz: [Double] = (0..<22).map { 100 * pow(2, Double($0) / 3) }
    /// Decibels against the middle of the voice, or nil when there's too little to hear. `rate` is for sound that isn't at the engine's own.
    public static func spectrum(_ x: [Float], rate: Double = engineRate) -> [Double]? {
        let size = 4096
        let half = size / 2
        let hop = 2048
        let frames = (x.count - size) / hop
        guard frames > 12, let fft = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(fft) }
        let lv = (0..<frames).map { t in
            var r: Float = 0
            x.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + t * hop, 1, &r, vDSP_Length(size)) }
            return r
        }
        // Judged only where there's sound. A voice that comes in for a few bars of a long song was called silent.
        let loud = (lv.max() ?? 0) * 0.004
        let sounding = lv.filter { $0 > loud }.sorted()
        guard let top = sounding.isEmpty ? nil : sounding[sounding.count * 95 / 100], top > 1e-4 else { return nil }
        var w = [Float](repeating: 0, count: size)
        var f = w
        var re = [Float](repeating: 0, count: half)
        var im = re
        var sum = [Double](repeating: 0, count: half)
        vDSP_hann_window(&w, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        var used = 0
        for t in 0..<frames where lv[t] > top * 0.1 {
            used += 1
            x.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + t * hop, 1, w, 1, &f, 1, vDSP_Length(size)) }
            // Every moment counts the same, or the loudest words would decide alone.
            let q = 1 / Double(lv[t] * lv[t])
            re.withUnsafeMutableBufferPointer { a in
                im.withUnsafeMutableBufferPointer { b in
                    var s = DSPSplitComplex(realp: a.baseAddress!, imagp: b.baseAddress!)
                    f.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(half)) }
                    vDSP_fft_zrip(fft, &s, 1, 12, FFTDirection(FFT_FORWARD))
                }
            }
            for k in 1..<half { sum[k] += Double(re[k] * re[k] + im[k] * im[k]) * q }
        }
        guard used > 8 else { return nil }
        let bin = rate / Double(size)
        let o = hz.map { c -> Double in
            let a = c * pow(2, -1.0 / 6) / bin
            let b = min(Double(half - 1), c * pow(2, 1.0 / 6) / bin)
            var s = 0.0
            var k = Int(a)
            while Double(k) < b {
                let part = min(b, Double(k + 1)) - max(a, Double(k))
                s += sum[min(half - 1, max(1, k))] * max(0, part)
                k += 1
            }
            return 10 * log10(s / Double(used) + 1e-12)
        }
        let mid = o[3...16].reduce(0, +) / 14
        return o.map { $0 - mid }
    }
    /// A sung voice as it sits in a finished song: full below, open on top, nothing sticking out. Speech averaged over many people, with the lift at the top that mixing adds.
    /// The middle of 23 released songs, mostly rap and pop in German, with the voice split out. It was a guess once, up to 10 dB too dark on top:
    /// nearly all of those songs counted as sharp, and voices were made dull to please it. The limits below let every one of them pass, or all but one.
    public static let balanced: [Double] = [
        -4.5, -1.5, 0, 0.5, 2.5, 4, 4, 3.5, 1.5, 0.5, 0.5, -0.5, -1.5, -2.5, -3, -3.5, -3.5, -3.5, -2, -1, -1.5, -2,
    ]
    /// What's off about the colour, each with how much and where.
    public struct Trait: Sendable, Equatable { public var name: String, db: Double, hz: Double, fix: String }
    public static func traits(_ s: [Double]) -> [Trait] {
        let d = zip(s, balanced).map { max(-15, $0 - $1) }
        var o: [Trait] = []
        func avg(_ r: ClosedRange<Int>) -> Double { d[r].reduce(0, +) / Double(r.count) }
        // Tones that stick out are held against what lies around them, the rest against the whole voice.
        func bump(_ r: ClosedRange<Int>, _ n: String, _ most: Double, _ fix: String) {
            guard let k = r.max(by: { d[$0] < d[$1] }) else { return }
            let near = [k - 4, k - 3, k + 3, k + 4].filter(d.indices.contains).map { d[$0] }
            let over = d[k] - near.reduce(0, +) / Double(near.count)
            if over > most, d[k] > 1.5 { o.append(Trait(name: n, db: over, hz: hz[k], fix: fix)) }
        }
        bump(5...8, "boxy", 6, "Resonance control, or a narrow EQ cut there")
        bump(9...12, "nasal", 6, "Resonance control, or a narrow EQ cut there")
        bump(13...16, "harsh", 7.5, "Resonance control, From 2 kHz")
        // Too little between the body of a voice and its edge. Of 56 released voices one goes lower than this; a take that sounded like a tin can did, and was called balanced.
        let dip = avg(12...14) - (avg(5...8) + avg(15...17)) / 2
        if dip < -3.6 { o.append(Trait(name: "hollow", db: dip, hz: 2000, fix: "A vocal preset fills it, or EQ: Mid 4 up at 2 kHz")) }
        let low = avg(1...4)
        let high = avg(13...17)
        let air = avg(18...21)
        let body = avg(5...11)
        if low - body > 5 {
            o.append(Trait(name: "boomy", db: low - body, hz: 200, fix: "EQ: Low cut 100 Hz, and about \(Int((low - body - 3).rounded())) dB less around 200 Hz"))
        } else if low - body < -9 {
            o.append(Trait(name: "thin", db: low - body, hz: 200, fix: "EQ: Low up at 180 Hz"))
        }
        if high - body < -5 {
            o.append(Trait(name: "muffled", db: high - body, hz: 4000, fix: "EQ: Mid 2 up at 3.5 kHz, then the Exciter"))
        }
        if air - high > 7.5 {
            o.append(Trait(name: "sharp on S sounds", db: air - high, hz: 8000, fix: "De-esser, Amount 30–60"))
        } else if air - body < -10 {
            o.append(
                Trait(name: "dull on top", db: air - body, hz: 10000, fix: "Exciter: an EQ can't lift what the microphone never picked up"))
        }
        return o
    }
    public static func describe(_ t: [Trait]) -> String {
        t.isEmpty
            ? "balanced, nothing sticks out"
            : t.map { "\($0.name) (\(String(format: "%+.0f", $0.db)) dB around \(VoiceEffects.hz(Float($0.hz)))). \($0.fix)" }.joined(
                separator: "; ")
    }

    /// How much more a voice has below 250 Hz than voices in released songs, against its middle, in decibels.
    public static func boom(_ s: [Double]) -> Double {
        func over(_ r: ClosedRange<Int>) -> Double {
            var sum = 0.0
            for i in r { sum += max(-15.0, s[i] - balanced[i]) }
            return sum / Double(r.count)
        }
        return over(1...4) - over(5...11)
    }
    /// The colour of what was sung on a track, as it was recorded and mended, without its effects.
    public static func sung(_ t: ID, in s: Song, store: AudioStore) -> [Double]? {
        var c: [AudioClip] = s.sections.flatMap { x -> [AudioClip] in x.parts[t]?.clips ?? [] }
        c = c.filter { q in q.stretch == .voice }
        c.sort { a, b in a.length > b.length }
        var x: [Float] = []
        for q in c.prefix(3) { x += store.flatten(q)[0] }
        return spectrum(x)
    }
    /// The settings of a Match EQ that bring one colour to another. Gentle on purpose: a voice keeps its character, and nothing moves by more than 9 dB.
    public static func match(_ from: [Double], to: [Double]) -> [String: Double] {
        guard from.count == hz.count, to.count == hz.count else { return [:] }
        let raw = zip(to, from).map { $0 - $1 }
        let soft = raw.indices.map { i in
            let r = max(0, i - 1)...min(raw.count - 1, i + 1)
            return raw[r].reduce(0, +) / Double(r.count)
        }
        let mid = soft[3...16].reduce(0, +) / 14
        let want = VoiceEffects.matchBands.map { f -> Double in
            let p = min(Double(hz.count - 1), max(0, log2(Double(f) / 100) * 3))
            let i = min(hz.count - 2, Int(p))
            let v = soft[i] + (soft[i + 1] - soft[i]) * (p - Double(i)) - mid
            let w = min(9, max(-9, v))
            // Gentler where a voice is easily spoiled: the body of it stays, and the nose and the edge aren't pushed.
            return switch f {
            case 150...350: max(-4, w)
            case 600...1700: min(3, w)
            case 1700...5000: min(4, w)
            default: w
            }
        }
        // Neighbouring bells add up, so the settings are found by trying.
        var g = want
        for _ in 0..<24 {
            let v = Dictionary(uniqueKeysWithValues: g.enumerated().map { ("b\($0)", $1) })
            let r = matchResponse(v, at: VoiceEffects.matchBands)
            for i in g.indices { g[i] = min(12, max(-12, g[i] + (want[i] - Double(r[i])) * 0.5)) }
        }
        // Another singer's colour can leave this voice nasal or thin. Then less of it is taken.
        var much = 1.0
        while much > 0.2, spoils(from, g.map { $0 * much }) { much -= 0.15 }
        return Dictionary(uniqueKeysWithValues: g.enumerated().map { ("b\($0)", ($1 * much * 10).rounded() / 10) })
    }
    /// Whether these settings would leave a voice more nasal, boxy, harsh, thin or muffled than it was.
    static func spoils(_ from: [Double], _ gains: [Double]) -> Bool {
        let v = Dictionary(uniqueKeysWithValues: gains.enumerated().map { ("b\($0)", $1) })
        let r = matchResponse(v, at: hz.map { Float($0) })
        var after = zip(from, r).map { $0 + Double($1) }
        let mid = after[3...16].reduce(0, +) / 14
        after = after.map { $0 - mid }
        let before = traits(from)
        return traits(after).contains { t in
            ["boxy", "nasal", "harsh", "thin", "muffled"].contains(t.name)
                && t.db.magnitude > (before.first { $0.name == t.name }?.db.magnitude ?? 0) + 1
        }
    }
    /// The colour of a channel as it reaches one of its effects, or as it leaves the last one. Renders the song, so call it off the main thread.
    public static func of(_ t: ID, in song: Song, store: AudioStore, before effect: ID? = nil) -> [Double]? {
        var s = song
        guard let i = s.trackIndex(t) else { return nil }
        s.tracks[i].sends = [:]
        s.tracks[i].output = nil
        s.tracks[i].volume = 0
        s.tracks[i].pan = 0
        s.tracks[i].mute = false
        // Echoes and copies would blur the picture.
        if let k = s.tracks[i].effects.firstIndex(where: { $0.id == effect }) { s.tracks[i].effects.removeSubrange(k...) }
        s.tracks[i].effects.removeAll { ["reverb", "delay", "doubler", "chorus"].contains($0.type) }
        let only = s.arrangement.contains { u in s.section(u.section)?.parts[t]?.isEmpty == false }
        if only { return spectrum(Exporter.render(s, store: store, stem: t, tail: 0)[0]) }
        guard let x = s.sections.first(where: { $0.parts[t]?.isEmpty == false }) else { return nil }
        return spectrum(Exporter.render(s, store: store, scope: .section(x.id, use: nil), stem: t, tail: 0)[0])
    }
}
