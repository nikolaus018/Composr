import Accelerate
import ComposrAssist
import ComposrCore
import ComposrEngine
import Foundation

/// What was heard in a song, in seconds, before anything is put on a grid. Small enough to keep, unlike the audio, which is thrown away.
public struct Heard: Codable, Sendable {
    enum Drum: Int, Codable { case kick, snare, hat, open }
    struct Hit: Codable { var t: Double, drum: Drum, v: Double }
    struct Tone: Codable { var t: Double, end: Double, pitch: Int, v: Double }
    /// How one instrument sounds as a whole. `on` is its level in dB for every half second.
    struct Part: Codable { var loud: Double, bands: [Double], width: Double, bright: Double, hold: Double, on: [Float], tones: [Tone] }
    struct Turn: Codable { var t: Double, kind: String }
    static let current = 1
    var version = Heard.current
    public var title: String, artist: String, link: String?, seconds: Double
    public var loud: Double, peak: Double, cut = false
    var bands: [Double], width: Double, grid: BeatGrid, cents: Double
    var hits: [Hit], clap: Bool, parts: [String: Part], turns: [Turn], glides: Double
    /// How the voice in it is coloured, for a Match EQ. Songs heard before 3.1 don't have it.
    public var voice: [Double]?
    /// How everything between bass and voice sounds together. The separation spreads one instrument over several parts, so they're measured as one. Songs heard before 5.10 don't have it.
    public var tune: Timbre?
    public var sung: Bool { parts["vocals"] != nil }
    /// Whether it's known how what carries the tune sounds.
    public var measured: Bool { tune != nil || !["guitar", "piano", "other"].contains { parts[$0] != nil } }
    public var name: String { artist.isEmpty ? title : "\(title) by \(artist)" }
}

enum Hearing {
    /// Takes a song apart. `say` gets a few words and how far along it is.
    static func hear(
        _ mix: Stereo, title: String, artist: String, link: String?, cut: Bool, say: @escaping @Sendable (String, Double) -> Void
    ) throws -> Heard {
        let seconds = Double(mix.count) / listenRate
        guard seconds > 8 else { throw AssistError("That's too short to be a song.") }
        guard let top = mix.left.map(abs).max(), top > 0.003 else { throw AssistError("That recording is silent.") }
        say("Separating the instruments", 0)
        let stems = try Bench.stems(title) { try StemSplitter().split(mix) { say("Separating the instruments", $0) } }
        say("Writing down what plays", 0)
        let mono = mix.mono
        let one = Dictionary(uniqueKeysWithValues: stems.map { ($0.key, $0.value.mono) })
        let silent = [Float](repeating: 0, count: mix.count)
        func m(_ n: String) -> [Float] { one[n] ?? silent }
        let whole = Exporter.measure([mix.left, mix.right])
        let tuned = ["guitar", "piano", "other"].reduce(into: silent) { vDSP_vadd($0, 1, m($1), 1, &$0, 1, vDSP_Length($0.count)) }
        let names = ["drums", "bass", "guitar", "piano", "other", "vocals"]
        let looks = parallel(names) { n -> Heard.Part in part(stems[n] ?? Stereo(left: silent, right: silent)) }
        var parts = Dictionary(uniqueKeysWithValues: zip(names, looks))
        // What's left of the others in a silent stem isn't an instrument.
        func plays(_ n: String) -> Bool { (parts[n]?.loud ?? -99) > whole.integrated - 26 }
        let cents = tuning(tuned)
        let drums = plays("drums") ? hits(m("drums")) : ([], false)
        let sounds = ["guitar", "piano", "other"].filter(plays)
        let got = parallel(sounds) { chords(m($0), cents: cents) }
        for (n, t) in zip(sounds, got) { parts[n]!.tones = t }
        var glides = 0.0
        if plays("bass") {
            let b = line(m("bass"), low: 27, high: 420, cents: cents)
            parts["bass"]!.tones = b.tones
            glides = b.glides
        }
        if plays("vocals") { parts["vocals"]!.tones = line(m("vocals"), low: 75, high: 1000, cents: cents).tones }
        parts = parts.filter { plays($0.key) }
        say("Finding the beat", 0)
        let beat = try BeatListener.listen(mono)
        let strong = drums.0.filter { $0.drum == .kick || $0.drum == .snare }.map(\.t)
        guard
            let grid = BeatGrid(beats: beat.beats, firsts: beat.firsts, hits: strong.isEmpty ? drums.0.map(\.t) : strong, seconds: seconds)
        else { throw AssistError("No steady beat was found in \(title), so it can't be written down.") }
        if Bench.on {
            print(
                "beats", beat.beats.map { String(format: "%.2f", $0) }.joined(separator: " "), "\nfirsts",
                beat.firsts.map { String(format: "%.2f", $0) }.joined(separator: " "))
        }
        say("Reading the layout", 0)
        let layout = try LayoutListener.listen(bass: m("bass"), drums: m("drums"), other: tuned, voice: m("vocals"))
        return Heard(
            title: title, artist: artist, link: link, seconds: seconds, loud: whole.integrated, peak: whole.peak, cut: cut,
            bands: VoiceAnalysis.bands(mono), width: width(mix), grid: grid, cents: cents, hits: drums.0, clap: drums.1, parts: parts,
            turns: turns(layout, grid, seconds), glides: glides,
            voice: parts["vocals"] == nil ? nil : VoiceTone.spectrum(m("vocals"), rate: listenRate),
            tune: tune(sounds.compactMap { stems[$0] }))
    }

    // MARK: How it sounds

    private static func width(_ x: Stereo) -> Double { Timbre.width(x.left, x.right) }
    private static func tune(_ x: [Stereo]) -> Timbre? {
        guard var l = x.first?.left, var r = x.first?.right else { return nil }
        for y in x.dropFirst() {
            vDSP_vadd(l, 1, y.left, 1, &l, 1, vDSP_Length(l.count))
            vDSP_vadd(r, 1, y.right, 1, &r, 1, vDSP_Length(r.count))
        }
        return Timbre([l, r], rate: listenRate)
    }
    private static func part(_ x: Stereo) -> Heard.Part {
        let y = x.mono
        let hop = Int(listenRate / 2)
        var on: [Float] = []
        for a in stride(from: 0, to: y.count, by: hop) {
            var r: Float = 0
            let n = min(hop, y.count - a)
            y.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + a, 1, &r, vDSP_Length(n)) }
            on.append(20 * log10(max(r, 1e-6)))
        }
        // Brightness from how fast the wave moves, and how much of a note is left a third of a second after its attack.
        var up = 0.0
        var e = 0.0
        var l: Float = 0
        for v in y {
            let d = Double(v - l)
            up += d * d
            e += Double(v * v)
            l = v
        }
        let h = 441
        let env = stride(from: 0, to: y.count - h, by: h).map { a -> Float in
            var r: Float = 0
            y.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + a, 1, &r, vDSP_Length(h)) }
            return r
        }
        let top = env.max() ?? 0
        var left: [Double] = []
        for i in 4..<max(5, env.count - 40) where env.count > 60 && env[i] > top * 0.2 && env[i] > env[i - 4] * 2 && env[i] >= env[i + 1] {
            left.append(20 * log10(Double(max(env[i + 33], 1e-6) / env[i])))
        }
        return Heard.Part(
            loud: Exporter.measure([x.left, x.right]).integrated, bands: VoiceAnalysis.bands(y), width: width(x),
            bright: (up / max(1e-12, e)).squareRoot() * listenRate / (2 * .pi), hold: left.isEmpty ? 0 : left.sorted()[left.count / 2],
            on: on, tones: [])
    }
    /// How far the instruments are from concert pitch, −50 to 50 cents. Slowed-down songs often sit between two keys.
    static func tuning(_ x: [Float]) -> Double {
        let y = thinned(x, by: 4)
        let sp = Spectrum(size: 8192)
        let hz = listenRate / 4 / 8192
        var votes = [Double](repeating: 0, count: 100)
        y.withUnsafeBufferPointer { p in
            for c in stride(from: 4096, to: max(4097, p.count - 4096), by: 8192) where p.count > 8192 {
                sp.look(p, at: c)
                let m = sp.mags
                let r = Int(110 / hz)...Int(1500 / hz)
                let top = r.reduce(Float(0)) { max($0, m[$1]) }
                guard top > 1e-3 else { continue }
                for k in r where m[k] > m[k - 1] && m[k] >= m[k + 1] && m[k] > top * 0.05 {
                    let n = 69 + 12 * log2(peak(m, k) * hz / 440)
                    let c = (n - n.rounded()) * 100
                    votes[min(99, max(0, Int(c + 50)))] += Double(m[k])
                }
            }
        }
        guard votes.reduce(0, +) > 0 else { return 0 }
        func near(_ i: Int, _ r: Int) -> Double { (-r...r).reduce(0) { $0 + votes[(i + $1 + 100) % 100] } }
        let best = (0..<100).max { near($0, 3) < near($1, 3) }!
        let w = near(best, 15)
        let d = (-15...15).reduce(0.0) { $0 + Double($1) * votes[(best + $1 + 100) % 100] } / max(1e-9, w)
        var c = Double(best) + 0.5 + d - 50
        if c > 50 { c -= 100 } else if c < -50 { c += 100 }
        return c
    }
    /// Where between the bins a peak really is.
    private static func peak(_ m: [Float], _ k: Int) -> Double {
        let a = log(Double(m[k - 1]) + 1e-9)
        let b = log(Double(m[k]) + 1e-9)
        let c = log(Double(m[k + 1]) + 1e-9)
        let d = a - 2 * b + c
        return Double(k) + (d < 0 ? max(-0.5, min(0.5, 0.5 * (a - c) / d)) : 0)
    }

    // MARK: Drums

    /// Every hit, and whether the backbeat is more of a clap than a snare.
    /// - Parameter close: also finds a kick that comes while the last one still rings, by its click. For drums on their own; in a whole song a bass note would be taken for one.
    static func hits(_ x: [Float], close: Bool = false) -> ([Heard.Hit], Bool) {
        let hop = 256
        let n = x.count / hop
        let sp = Spectrum(size: 2048)
        let hz = listenRate / 2048
        let dt = Double(hop) / listenRate
        guard n > 100 else { return ([], false) }
        // Kick, body of the snare, its crack, and the hats; the last two tell a clap from a snare.
        let edges: [(Double, Double)] = [(35, 115), (180, 2500), (2500, 6000), (7500, 16000), (160, 330), (900, 2200)]
        var b = edges.map { _ in [Float](repeating: -100, count: n) }
        x.withUnsafeBufferPointer { p in
            for f in 0..<n {
                sp.look(p, at: f * hop)
                for (i, e) in edges.enumerated() {
                    var s: Float = 0
                    for k in Int(e.0 / hz)...Int(e.1 / hz) { s += sp.mags[k] * sp.mags[k] }
                    b[i][f] = 10 * log10(s + 1e-9)
                }
            }
        }
        func top(_ i: Int, _ q: Double) -> Float { b[i].sorted()[min(n - 1, Int(Double(n) * q))] }
        /// Attacks in one band: where it jumps up, how loud it gets.
        func attacks(_ i: Int, rise: Float, depth: Float) -> [(f: Int, level: Float, up: Float)] {
            let peak = top(i, 0.998)
            let floor = peak - depth - 6
            let y = b[i].map { max($0, floor) }
            var up = [Float](repeating: 0, count: n)
            for f in 4..<n { up[f] = y[f] - min(y[f - 4], y[f - 3]) }
            var o: [(Int, Float, Float)] = []
            for f in 5..<n - 8 where up[f] > rise && up[f] >= up[f - 1] && up[f] > up[f + 1] {
                let l = y[f...f + 6].max()!
                guard l > peak - depth else { continue }
                if let p = o.last, f - p.0 < 7 {
                    if l > p.1 + 3 { o[o.count - 1] = (f, l, up[f]) }
                    continue
                }
                o.append((f, l, up[f]))
            }
            return o
        }
        var out: [Heard.Hit] = []
        let kp = top(0, 0.998)
        let sp1 = top(1, 0.998)
        let hp = top(3, 0.998)
        func v(_ l: Float, _ p: Float) -> Double { Double(max(0.15, min(1, pow(10, (l - p) / 28)))) }
        var kicks = attacks(0, rise: 9, depth: 15)
        if close {
            let body = top(4, 0.998)
            for k in attacks(4, rise: 7, depth: 22) where !kicks.contains(where: { abs($0.f - k.f) < 12 }) {
                // Low and loud right after it, and no crack above: that's another kick.
                let low = b[0][k.f...min(n - 1, k.f + 8)].max()!
                let crack = b[2][k.f...min(n - 1, k.f + 6)].max()!
                guard low > kp - 8, crack - top(2, 0.998) < k.level - body - 3 else { continue }
                kicks.append((k.f, low, k.up))
            }
            kicks.sort { $0.f < $1.f }
        }
        for k in kicks { out.append(Heard.Hit(t: Double(k.f) * dt, drum: .kick, v: v(k.level, kp))) }
        var bodies: [Float] = []
        let cp = top(2, 0.998)
        for s in attacks(1, rise: 8, depth: 14) {
            let crack = b[2][s.f...min(n - 1, s.f + 6)].max()!
            guard crack > cp - 15 else { continue }
            // A kick's click reaches into this range as well, but its crack stays far behind its body. A snare's doesn't.
            guard crack - cp > s.level - sp1 - 6 else { continue }
            out.append(Heard.Hit(t: Double(s.f) * dt, drum: .snare, v: v(s.level, sp1)))
            let r = s.f...min(n - 1, s.f + 8)
            bodies.append(b[4][r].max()! - b[5][r].max()!)
        }
        let snares = out.filter { $0.drum == .snare }.map(\.t)
        for h in attacks(3, rise: 5, depth: 30) {
            let t = Double(h.f) * dt
            let later = b[3][min(n - 1, h.f + 20)]
            if snares.contains(where: { abs($0 - t) < 0.03 }) { continue }
            out.append(Heard.Hit(t: t, drum: later > h.level - 9 ? .open : .hat, v: v(h.level, hp + 0)))
        }
        // Loudness of the hats among themselves, since the snare is louder up there than they are.
        let hats = out.indices.filter { out[$0].drum == .hat || out[$0].drum == .open }
        if let m = hats.map({ out[$0].v }).sorted().dropLast(hats.count / 20).last { for i in hats { out[i].v = min(1, out[i].v / m) } }
        return (out.sorted { $0.t < $1.t }, !bodies.isEmpty && bodies.sorted()[bodies.count / 2] < -4)
    }

    // MARK: One note at a time

    /// Follows a bass or a voice. `glides` is how often a note slides into the next instead of starting anew.
    static func line(_ x: [Float], low: Double, high: Double, cents: Double) -> (tones: [Heard.Tone], glides: Double) {
        let by = low < 60 ? 12 : 5
        let y = thinned(x, by: by)
        let fs = listenRate / Double(by)
        let hop = fs * 0.01
        let tmax = Int(fs / low)
        let tmin = max(2, Int(fs / high))
        let W = Int(fs * (low < 60 ? 0.05 : 0.025))
        let n = Int(Double(y.count) / hop)
        guard n > 30 else { return ([], 0) }
        var midi = [Double](repeating: 0, count: n)
        var level = [Float](repeating: -100, count: n)
        y.withUnsafeBufferPointer { p in
            midi.withUnsafeMutableBufferPointer { m in
                level.withUnsafeMutableBufferPointer { l in
                    nonisolated(unsafe) let p = p
                    nonisolated(unsafe) let m = m
                    nonisolated(unsafe) let l = l
                    DispatchQueue.concurrentPerform(iterations: (n + 127) / 128) { c in
                        var d = [Float](repeating: 1, count: tmax + 2)
                        for f in c * 128..<min(n, c * 128 + 128) {
                            let mid = Int(Double(f) * hop)
                            let e0 = max(0, mid - Int(fs * 0.012))
                            let e1 = min(p.count, mid + Int(fs * 0.012))
                            var r: Float = 0
                            if e1 > e0 { vDSP_rmsqv(p.baseAddress! + e0, 1, &r, vDSP_Length(e1 - e0)) }
                            l[f] = 20 * log10(max(r, 1e-5))
                            let a = mid - (W + tmax) / 2
                            guard a >= 0, a + W + tmax + 2 < p.count, l[f] > -60 else { continue }
                            let q = p.baseAddress! + a
                            var run: Float = 0
                            for t in 1...tmax + 1 {
                                var s: Float = 0
                                vDSP_distancesq(q, 1, q + t, 1, &s, vDSP_Length(W))
                                run += s
                                d[t] = run > 0 ? s * Float(t) / run : 1
                            }
                            var t = tmin
                            var best = -1
                            while t < tmax {
                                if d[t] < 0.16 {
                                    while t + 1 < tmax, d[t + 1] < d[t] { t += 1 }
                                    best = t
                                    break
                                }
                                t += 1
                            }
                            if best < 0 {
                                var lo: Float = 0.35
                                for t in tmin..<tmax where d[t] < lo {
                                    lo = d[t]
                                    best = t
                                }
                            }
                            guard best > 1 else { continue }
                            let a0 = d[best - 1]
                            let b0 = d[best]
                            let c0 = d[best + 1]
                            let den = a0 - 2 * b0 + c0
                            m[f] =
                                69 + 12
                                * log2(
                                    fs / (Double(best) + (abs(den) > 1e-9 ? Double(max(-0.5, min(0.5, 0.5 * (a0 - c0) / den))) : 0)) / 440)
                                - cents / 100
                        }
                    }
                }
            }
        }
        let peak = level.sorted()[n * 98 / 100]
        let quiet = peak - 28
        var out: [Heard.Tone] = []
        var start: Int?
        var slid = 0
        var slides = 0
        func close(_ s: Int, _ e: Int) {
            // The first moments of an 808 or a plucked string slide. The note is what it settles on.
            guard e - s >= 5 else { return }
            let v = midi[min(e - 2, s + min(5, (e - s) / 3))..<e].filter { $0 > 0 }.sorted()
            guard v.count >= 3 else { return }
            let p = v[v.count / 2]
            if slid == s, s > 0 { slides += 1 }
            out.append(
                Heard.Tone(
                    t: Double(s) * 0.01, end: Double(e) * 0.01, pitch: Int(p.rounded()),
                    v: Double(max(0.15, min(1, pow(10, (level[s..<min(e, s + 8)].max()! - peak) / 24))))))
        }
        func steady(_ f: Int) -> Double? {
            let w = midi[f..<min(n, f + 6)].filter { $0 > 0 }.sorted()
            return w.count >= 5 && w.last! - w.first! < 0.8 ? w[w.count / 2] : nil
        }
        var now: Double?
        for f in 3..<n - 8 {
            guard level[f] > quiet else {
                if let s = start {
                    close(s, f)
                    start = nil
                }
                continue
            }
            let jump = level[f + 1] - min(level[f - 2], level[f - 1])
            let attack =
                jump > 4.5 && jump >= level[f] - min(level[f - 3], level[f - 2])
                && jump > level[min(n - 1, f + 2)] - min(level[f - 1], level[f])
            if start == nil {
                start = f
                now = nil
                continue
            }
            if attack, f - start! > 6 {
                close(start!, f)
                start = f
                now = nil
                continue
            }
            if let p = steady(f) {
                if let q = now, abs(p - q) > 0.7, f - start! > 5 {
                    close(start!, f)
                    start = f
                    slid = f
                    now = p
                } else if now == nil, f - start! > 4 {
                    now = p
                }
            }
        }
        if let s = start { close(s, n - 8) }
        return (out, out.isEmpty ? 0 : Double(slides) / Double(out.count))
    }

    // MARK: Many notes at once

    /// Notes of a guitar, piano or synth. Every moment is explained as a mix of notes with their overtones, so an overtone isn't taken for a note.
    static func chords(_ x: [Float], cents: Double) -> [Heard.Tone] {
        let y = thinned(x, by: 4)
        let fs = listenRate / 4
        let hop = 256
        let size = 8192
        let wide = 2048
        let dt = Double(hop) / fs
        let low = 36
        let high = 92
        let T = y.count / hop
        let K = high - low + 1
        let per = 3
        let F = (108 - low + 1) * per
        let hz = fs / Double(size)
        guard T > 20 else { return [] }
        // Frequencies a third of a semitone apart, each the strongest of what lies around it.
        let rows = (0..<F).map { i -> ClosedRange<Int> in
            let c = 440 * pow(2, (Double(low) + Double(i - 1) / Double(per) + cents / 100 - 69) / 12)
            let k = Int((c / hz).rounded())
            let a = Int((c * pow(2, -1.0 / 72) / hz).rounded(.up))
            let b = Int(c * pow(2, 1.0 / 72) / hz)
            return min(a, k)...max(b, k)
        }
        func look(_ p: UnsafeBufferPointer<Float>, _ at: Int, _ sp: Spectrum) -> [Float] {
            sp.look(p, at: at)
            return rows.map { r in r.lowerBound < sp.mags.count ? sp.mags[r.clamped(to: 0...size / 2)].max()! : 0 }
        }
        // Two shapes for every note, dull and bright, made the same way the song is looked at.
        let shapes = parallel((0..<K * 2).map { $0 }) { j -> [Float] in
            let f = 440 * pow(2, (Double(low + j / 2) + cents / 100 - 69) / 12)
            let roll = j % 2 == 0 ? 0.45 : 0.8
            let tone = (0..<wide).map { i -> Float in
                var s = 0.0
                for h in 1...12 where f * Double(h) < fs * 0.48 {
                    s += pow(roll, Double(h - 1)) * cos(2 * .pi * f * Double(h) * Double(i - wide / 2) / fs)
                }
                return Float(s)
            }
            let v = tone.withUnsafeBufferPointer { look($0, wide / 2, Spectrum(size: size, width: wide)) }
            let s = v.reduce(0, +)
            return v.map { $0 / s }
        }
        let N = K * 2
        var W = [Float](repeating: 0, count: F * N)
        for k in 0..<N { for f in 0..<F { W[f * N + k] = shapes[k][f] } }
        var Wt = [Float](repeating: 0, count: F * N)
        vDSP_mtrans(W, 1, &Wt, 1, vDSP_Length(N), vDSP_Length(F))
        let blocks = stride(from: 0, to: T, by: 256).map { $0 }
        let seen = parallel(blocks) { a -> [[Float]] in
            let sp = Spectrum(size: size, width: wide)
            return y.withUnsafeBufferPointer { p in (a..<min(T, a + 256)).map { look(p, $0 * hop, sp) } }
        }.flatMap { $0 }
        let loud = seen.map { $0.max()! }.sorted()[T * 98 / 100]
        guard loud > 1e-4 else { return [] }
        let H = parallel(blocks) { a -> [Float] in
            let t = min(T, a + 256) - a
            var V = [Float](repeating: 0, count: F * t)
            for i in 0..<t { for f in 0..<F { V[f * t + i] = seen[a + i][f] / loud + 1e-6 } }
            var h = [Float](repeating: 0.1, count: N * t)
            var wh = V
            var r = V
            var u = h
            var lean: Float = 1.03
            var tiny: Float = 1e-7
            for _ in 0..<40 {
                vDSP_mmul(W, 1, h, 1, &wh, 1, vDSP_Length(F), vDSP_Length(t), vDSP_Length(N))
                vDSP_vsadd(wh, 1, &tiny, &wh, 1, vDSP_Length(F * t))
                vDSP_vdiv(wh, 1, V, 1, &r, 1, vDSP_Length(F * t))
                vDSP_mmul(Wt, 1, r, 1, &u, 1, vDSP_Length(N), vDSP_Length(t), vDSP_Length(F))
                vDSP_vmul(h, 1, u, 1, &h, 1, vDSP_Length(N * t))
                vDSP_vsdiv(h, 1, &lean, &h, 1, vDSP_Length(N * t))
            }
            return (0..<K).flatMap { k in (0..<t).map { h[2 * k * t + $0] + h[(2 * k + 1) * t + $0] } }
        }
        func row(_ k: Int) -> [Float] {
            blocks.indices.flatMap { b -> ArraySlice<Float> in
                let t = H[b].count / K
                return H[b][k * t..<(k + 1) * t]
            }
        }
        let all = (0..<K).map(row)
        let most = (0..<T).map { t in all.reduce(Float(0)) { max($0, $1[t]) } }
        let top = most.sorted()[T * 97 / 100]
        guard top > 0 else { return [] }
        let y2 = y
        let slow = stride(from: 0, to: y.count - 128, by: 128).map { a -> Float in
            var r: Float = 0
            y2.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + a, 1, &r, 128) }
            return r
        }
        /// The attack nearby, since a long look at the sound blurs when a note began.
        func attack(_ t: Double) -> Double {
            let c = Int(t * fs / 128)
            var best = t
            var up: Float = 1.25
            for i in max(3, c - 5)...max(3, min(slow.count - 2, c + 5)) where i + 1 < slow.count {
                let r = slow[i + 1] / max(1e-5, slow[i - 2])
                if r > up {
                    up = r
                    best = Double(i) * 128 / fs
                }
            }
            return best
        }
        var out: [Heard.Tone] = []
        for k in 0..<K {
            let h = all[k]
            var t = 1
            while t < T - 1 {
                // A note begins where it's clearly there, next to everything else at that moment.
                guard h[t] > top * 0.1, h[t] > most[t] * 0.16, h[t] >= h[t - 1] else {
                    t += 1
                    continue
                }
                var p = t
                while p + 1 < T, h[p + 1] > h[p] { p += 1 }
                let peak = h[p]
                var s = p
                while s > 0, h[s - 1] > peak * 0.5, h[s - 1] <= h[s] { s -= 1 }
                var e = p
                var low = peak
                while e + 1 < T, h[e + 1] > max(peak * 0.22, top * 0.04) {
                    e += 1
                    low = min(low, h[e])
                    if h[e] > low * 1.6, h[e] > peak * 0.45, e - p > 3 {
                        while e > p, h[e] > low * 1.05 { e -= 1 }
                        break
                    }
                }
                if e - s >= 2 {
                    let a = attack(Double(s) * dt)
                    out.append(Heard.Tone(t: a, end: max(a + 0.05, Double(e) * dt), pitch: low36(k), v: Double(min(1, peak / top))))
                }
                t = max(e, p) + 1
            }
        }
        func low36(_ k: Int) -> Int { low + k }
        return out.sorted { ($0.t, $0.pitch) < ($1.t, $1.pitch) }
    }

    // MARK: Layout

    private static func turns(_ l: (turn: [Float], kind: [[Float]]), _ g: BeatGrid, _ seconds: Double) -> [Heard.Turn] {
        let bar = Double(g.meter)
        let bars = max(1, Int((g.beat(seconds) / bar).rounded(.up)))
        let n = l.turn.count
        func f(_ t: Double) -> Int { max(0, min(n - 1, Int(t * 100))) }
        let turn = (0..<bars).map { b in l.turn[f(g.time((Double(b) - 0.25) * bar))...f(g.time((Double(b) + 0.25) * bar))].max()! }
        let top = max(0.05, turn.max()!)
        let kind = (0..<bars).map { b -> [Float] in
            let r = f(g.time(Double(b) * bar))...f(g.time(Double(b + 1) * bar))
            return l.kind.map { $0[r].reduce(0, +) / Float(r.count) }
        }
        var cuts = [0]
        for b in 4..<max(4, bars) {
            let v = turn[b] / top
            if v >= 0.28, (max(0, b - 2)...min(bars - 1, b + 2)).allSatisfy({ turn[$0] <= turn[b] }), b - cuts.last! >= 4 { cuts.append(b) }
        }
        return cuts.enumerated().map { i, a in
            let z = i + 1 < cuts.count ? cuts[i + 1] : bars
            let s = LayoutListener.labels.indices.dropFirst(2).max { x, y in
                (a..<z).reduce(Float(0)) { $0 + kind[$1][x] } < (a..<z).reduce(Float(0)) { $0 + kind[$1][y] }
            }!
            return Heard.Turn(t: g.time(Double(a) * bar), kind: LayoutListener.labels[s])
        }
    }
}

/// For working on this code: COMPOSR_BENCH names a folder that keeps separated instruments, so a change can be tried without separating them again.
private enum Bench {
    static let folder = ProcessInfo.processInfo.environment["COMPOSR_BENCH"].map { URL(fileURLWithPath: $0) }
    static var on: Bool { folder != nil }
    static func stems(_ n: String, _ f: () throws -> [String: Stereo]) throws -> [String: Stereo] {
        guard let d = folder?.appendingPathComponent(n) else { return try f() }
        let fm = FileManager.default
        var o: [String: Stereo] = [:]
        for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] {
            let v = try Data(contentsOf: u).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            o[u.lastPathComponent] = Stereo(left: Array(v[..<(v.count / 2)]), right: Array(v[(v.count / 2)...]))
        }
        if !o.isEmpty { return o }
        o = try f()
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        for (k, x) in o { try (x.left + x.right).withUnsafeBytes { Data($0) }.write(to: d.appendingPathComponent(k)) }
        return o
    }
}
