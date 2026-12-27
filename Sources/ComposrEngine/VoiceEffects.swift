import Accelerate
import ComposrCore
import Foundation

// Effects made for a voice. They run live like all others, so every control can be automated.

/// The effects in their own part of the menu.
enum VoiceEffects {
    /// Half an octave apart, from 100 Hz to 12.8 kHz.
    static let matchBands: [Float] = (0..<15).map { 100 * exp2(Float($0) / 2) }
    static func hz(_ f: Float) -> String { f < 995 ? "\(Int(f.rounded())) Hz" : String(format: "%.1f kHz", f / 1000) }
    static let kinds: [EffectKind] = [
        EffectKind(
            id: "resonance", name: "Resonance control", category: "Voice",
            about: "Turns down nasal, boxy or harsh tones, only while they stick out",
            specs: [
                ParamSpec("amount", "Amount", 0, 1, 0.5, .linear, "%"), ParamSpec("sense", "Sensitivity", 0, 1, 0.5, .linear, "%"),
                ParamSpec("low", "From", 150, 4000, 300, .log, "Hz"), ParamSpec("high", "To", 500, 16000, 9000, .log, "Hz"),
                ParamSpec("speed", "Speed", 0, 1, 0.5, .linear, "%"), .flag("delta", "Hear what's removed"),
            ]
        ) { Resonance($0) },
        EffectKind(
            id: "leveler", name: "Vocal leveler", category: "Voice", about: "Rides the volume, so quiet and loud words come out even",
            specs: [
                ParamSpec("target", "Target", -40, -8, -20, .linear, "dB"), ParamSpec("range", "Range", 0, 18, 8, .linear, "dB"),
                ParamSpec("speed", "Speed", 0, 1, 0.5, .linear, "%"), ParamSpec("gate", "Ignore below", -70, -25, -48, .linear, "dB"),
            ]
        ) { Leveler($0) },
        EffectKind(
            id: "exciter", name: "Exciter", category: "Voice", about: "Makes new highs out of the voice, for a dull microphone",
            specs: [
                ParamSpec("freq", "Frequency", 1500, 9000, 3000, .log, "Hz"), ParamSpec("amount", "Amount", 0, 1, 0.35, .linear, "%"),
                ParamSpec("air", "Air", 0, 12, 0, .linear, "dB"),
            ]
        ) { Exciter($0) },
        EffectKind(
            id: "doubler", name: "Doubler", category: "Voice", about: "Makes one take sound like several, spread to the sides",
            specs: [
                .pick("voices", "Voices", ["2", "4"]), ParamSpec("detune", "Detune", 0, 35, 10, .linear, "ct"),
                ParamSpec("delay", "Delay", 0.004, 0.05, 0.018, .linear, "s"), ParamSpec("width", "Width", 0, 1, 1, .linear, "%"),
                mixed("Amount", 0.5),
            ]
        ) { Doubler($0) },
        EffectKind(
            id: "shifter", name: "Vocal transformer", category: "Voice",
            about: "Deeper, brighter, higher or lower. For one voice at a time",
            specs: [
                ParamSpec("pitch", "Pitch", -12, 12, 0, .linear, "st"), ParamSpec("formant", "Formant", -8, 8, 0, .linear, "st"),
                mixed("Mix", 1),
            ]
        ) { VocalTransformer($0) },
        EffectKind(
            id: "vocoder", name: "Vocoder", category: "Voice", about: "A robot voice that sings the song's chords, or another channel",
            specs: [
                .pick("octave", "Octave", ["Low", "Middle", "High"], 1), ParamSpec("shift", "Formant", -12, 12, 0, .linear, "st"),
                ParamSpec("sib", "Consonants", 0, 1, 0.4, .linear, "%"), ParamSpec("release", "Release", 0.005, 0.4, 0.03, .log, "s"),
                ParamSpec("width", "Width", 0, 1, 0.5, .linear, "%"), mixed("Mix", 1),
            ]
        ) { Vocoder($0) },
        EffectKind(
            id: "match", name: "Match EQ", category: "Voice", about: "Takes on the tone of another voice or a finished record",
            specs: [mixed("Amount", 1)] + matchBands.enumerated().map { ParamSpec("b\($0)", hz($1), -12, 12, 0, .linear, "dB") }
        ) { MatchEQ($0) },
    ]
    private static func mixed(_ n: String, _ d: Float) -> ParamSpec { ParamSpec("mix", n, 0, 1, d, .linear, "%") }
}

/// A row of narrow filters, each held against its neighbours. What rises above them is turned down for as long as it does.
final class Resonance: Effect, @unchecked Sendable {
    static let n = 20, hz = (0..<n).map { 160 * exp2(Float($0) / 3) }
    private let f: UnsafeMutablePointer<SVF>, level = allocate(n), cut = allocate(n), dry = allocate(maxBlock * 2)
    override init(_ k: EffectKind) {
        f = .allocate(capacity: Resonance.n * 2)
        f.initialize(repeating: SVF(), count: Resonance.n * 2)
        for i in 0..<Resonance.n * 2 { f[i].set(Resonance.hz[i / 2], 4.3) }
        for i in 0..<Resonance.n { level[i] = -100 }
        super.init(k)
    }
    deinit {
        f.deallocate()
        level.deallocate()
        cut.deallocate()
        dry.deallocate()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let N = Resonance.n
        let dt = Float(n) / sr
        let sp = exp2(1 - p(4) * 2)
        let up = 1 - exp(-dt / (0.012 * sp))
        let down = 1 - exp(-dt / (0.09 * sp))
        let over = 9 - p(1) * 8
        let inv = 1 / Float(n)
        dry.update(from: l, count: n)
        (dry + maxBlock).update(from: r, count: n)
        var most: Float = 0
        for b in 0..<N {
            let on = Resonance.hz[b] >= p(2) * 0.9 && Resonance.hz[b] <= p(3) * 1.1
            // Its own level against what lies two to five filters away on both sides, so a voice's natural slope doesn't count.
            var a: Float = 0
            var c: Float = 0
            var an: Float = 0
            var cn: Float = 0
            for d in 2...5 {
                if b - d >= 0 {
                    a += level[b - d]
                    an += 1
                }
                if b + d < N {
                    c += level[b + d]
                    cn += 1
                }
            }
            let ref = an > 1 && cn > 1 ? (a / an + c / cn) * 0.5 : (a + c) / max(1, an + cn)
            let out = level[b] - ref - over
            let want = on && level[b] > -62 && out > 0 ? min(18, out * p(0) * 1.3) : 0
            most = max(most, want)
            let from = cut[b]
            let to = 1 - dbToGainFine(-want)
            let step = (to - from) * inv
            var c0 = from
            var sum: Float = 0
            let k = f[b * 2].k
            for i in 0..<n {
                let x = f[b * 2].tick(l[i]).bp * k
                let y = f[b * 2 + 1].tick(r[i]).bp * k
                sum += x * x + y * y
                c0 += step
                l[i] -= x * c0
                r[i] -= y * c0
            }
            cut[b] = to
            let now = 10 * log10(sum * 0.5 * inv + 1e-10)
            level[b] += (now - level[b]) * (now > level[b] ? up : down)
        }
        if p(5) > 0.5 {
            for i in 0..<n {
                l[i] = dry[i] - l[i]
                r[i] = dry[maxBlock + i] - r[i]
            }
        }
        meter.value = -most
    }
}

/// A slow hand on the fader. It waits in the gaps, so breaths and noise don't come up.
final class Leveler: Effect, @unchecked Sendable {
    private var a = SVF(), b = SVF(), power: Float = 0, loud: Float = -100, g: Float = 0, now: Float = 1
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        a.set(110, 0.7)
        b.copyCoefs(a)
        let q = pole(0.045)
        let dt = Float(n) / sr
        for i in 0..<n {
            let x = a.tick(l[i]).hp
            let y = b.tick(r[i]).hp
            power += (max(x * x, y * y) - power) * q
        }
        let lv = 10 * log10(power + 1e-10)
        // How loud the singing is as a whole. The end of a word falls away from it, and isn't a quiet word.
        loud = lv > loud ? loud + (lv - loud) * min(1, dt / 0.05) : loud - dt * 5
        if lv > p(3), lv > loud - 14 {
            let want = clampf(p(0) - lv, -p(1), p(1))
            g += (want - g) * (1 - exp(-dt / (0.5 * exp2(-p(2) * 4))))
        }
        g = clampf(g, -p(1), p(1))
        let to = dbToGainFine(g)
        let step = (to - now) / Float(n)
        for i in 0..<n {
            now += step
            l[i] *= now
            r[i] *= now
        }
        now = to
        meter.value = g
    }
}

/// Overtones made from the upper part of the voice. They follow how loud it is, so quiet words get as much as loud ones.
final class Exciter: Effect, @unchecked Sendable {
    private let f: UnsafeMutablePointer<Biquad>
    private var env = SIMD2<Float>(repeating: 0), last = SIMD2<Float>(repeating: 0)
    override init(_ k: EffectKind) {
        f = .allocate(capacity: 10)
        f.initialize(repeating: Biquad(), count: 10)
        super.init(k)
    }
    deinit { f.deallocate() }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let at = pole(0.001)
        let rl = pole(0.03)
        let m = p(1) * p(1) * 2.2 + p(1) * 0.4
        let shelf = p(2) > 0.02
        for c in 0..<2 {
            let o = c * 5
            let x = c == 0 ? l : r
            // What goes in is kept low enough that its overtones still fit under what the speakers can carry.
            f[o].set(.high, p(0), 0.7)
            f[o + 1].set(.low, max(7000, p(0) * 1.5), 0.6)
            f[o + 2].set(.high, p(0) * 1.3, 0.6)
            f[o + 3].set(.high, p(0) * 1.3, 0.8)
            f[o + 4].set(.highShelf, 10000, 0.7, p(2))
            for i in 0..<n {
                let s = f[o + 1].tick(f[o].tick(x[i]))
                let a = abs(s)
                env[c] += (a - env[c]) * (a > env[c] ? at : rl)
                let u = s / (env[c] + 1e-4)
                let v = (last[c] + u) * 0.5
                last[c] = u
                let y = (softclip(u * 1.6 + 0.5) + softclip(v * 1.6 + 0.5)) * 0.5 * env[c]
                var out = x[i] + f[o + 3].tick(f[o + 2].tick(y)) * m
                let z = f[o + 4].tick(out)
                if shelf { out = z }
                x[i] = out
            }
        }
    }
}

/// Copies of the voice that drift a little in time and pitch, the way someone never sings a line twice the same.
final class Doubler: Effect, @unchecked Sendable {
    private var dl = DelayLine(8000), ph = SIMD8<Float>(0.0, 0.31, 0.57, 0.83, 0.19, 0.68, 0.44, 0.05), hp = SVF(), lp = SVF(),
        four: Float = 0
    private let sine = Wavetable.sine
    private static let slow = SIMD4<Float>(0.31, 0.37, 0.27, 0.43), quick = SIMD4<Float>(0.83, 0.71, 0.97, 0.62)
    deinit { dl.free() }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let bend = (exp2(p(1) / 1200) - 1) * sr / (2 * .pi) * 0.5
        let m = p(4) * 1.1
        let w = p(3)
        hp.set(160, 0.7)
        lp.set(9500, 0.6)
        var deep = SIMD8<Float>(repeating: 0)
        for k in 0..<4 {
            deep[k] = bend / Doubler.slow[k]
            deep[k + 4] = bend / Doubler.quick[k]
        }
        let want: Float = p(0) > 0.5 ? 1 : 0
        for i in 0..<n {
            dl.write(lp.tick(hp.tick((l[i] + r[i]) * 0.5).hp).lp)
            four += (want - four) * 0.001
            var a: Float = 0
            var b: Float = 0
            for k in 0..<4 {
                ph[k] += Doubler.slow[k] / sr
                if ph[k] >= 1 { ph[k] -= 1 }
                ph[k + 4] += Doubler.quick[k] / sr
                if ph[k + 4] >= 1 { ph[k + 4] -= 1 }
                if k > 1, four < 0.0001 { continue }
                // The delay moves, and its speed is the detune.
                let d =
                    p(2) * sr * (0.8 + 0.23 * Float(k)) + 4 + deep[k] * (1 + sinCycles(ph[k], sine)) + deep[k + 4]
                    * (1 + sinCycles(ph[k + 4], sine))
                let v = dl.read(min(7900, d)) * (k > 1 ? four : 1)
                let near = 0.5 * (1 - w * (k > 1 ? 0.55 : 1))
                if k % 2 == 0 {
                    a += v * (1 - near)
                    b += v * near
                } else {
                    a += v * near
                    b += v * (1 - near)
                }
            }
            let q = m * (1 - four * 0.28)
            l[i] += a * q
            r[i] += b * q
        }
    }
}

/// Moves the pitch and the size of the throat separately, one cycle of the voice at a time.
/// It has to know a little of what comes next, so it runs late, and the other channels wait for it.
class VocalTransformer: Effect, @unchecked Sendable {
    static let late = 1920
    private struct Mark { var at = 0, period: Float = 240, voiced = false }
    private var inL = DelayLine(8192), inR = DelayLine(8192), now = 0, outAt = 0.0
    private let sumL = allocate(8192), sumR = allocate(8192), marks = UnsafeMutablePointer<Mark>.allocate(capacity: 128),
        low = allocate(1024), d = allocate(260), periods = allocate(64)
    private var count = 0, fill = 0, lp = Biquad(), lp2 = Biquad(), wet: Float = 0, held: Float = 0, lost = 0
    final override var latency: Int { VocalTransformer.late }
    /// How far to move a cycle this long, as a ratio.
    func turn(_ period: Float) -> Float { semis(p(0)) }
    /// The voice stopped, or has no pitch.
    func rest() {}
    var shape: Float { semis(p(1)) }
    var amount: Float { abs(p(0)) < 0.02 && abs(p(1)) < 0.02 ? 0 : p(2) }
    override init(_ k: EffectKind) {
        marks.initialize(repeating: Mark(), count: 128)
        super.init(k)
        lp.set(.low, 3200, 0.6)
        lp2.set(.low, 3200, 0.8)
    }
    deinit {
        inL.free()
        inR.free()
        for b in [sumL, sumR, low, d, periods] { b.deallocate() }
        marks.deallocate()
    }
    // The pitch is read on every third sample, from windows this long.
    private static let W = 360, most = 229, hop = 256, span = W + most + 2
    /// The period around the moment `span` samples back, in samples, or 0 where there's no pitch.
    private func listen() -> Float {
        let W = VocalTransformer.W
        let most = VocalTransformer.most
        let s = low + (fill - VocalTransformer.span)
        var rms: Float = 0
        vDSP_rmsqv(s, 1, &rms, vDSP_Length(VocalTransformer.span))
        guard rms > 0.0015 else { return 0 }
        var run: Float = 0
        d[0] = 1
        for t in 1...most + 1 {
            var e: Float = 0
            vDSP_distancesq(s, 1, s + t, 1, &e, vDSP_Length(W))
            run += e
            d[t] = run > 0 ? e * Float(t) / run : 1
        }
        var best = -1
        var t = 15
        while t < most {
            if d[t] < 0.15 {
                while t + 1 < most, d[t + 1] < d[t] { t += 1 }
                best = t
                break
            }
            t += 1
        }
        if best < 0 {
            var least: Float = 0.3
            for t in 15..<most where d[t] < least {
                least = d[t]
                best = t
            }
        }
        guard best > 1 else { return 0 }
        let a = d[best - 1]
        let b = d[best]
        let c = d[best + 1]
        let q = a - 2 * b + c
        return (Float(best) + (abs(q) > 1e-9 ? clampf(0.5 * (a - c) / q, -0.5, 0.5) : 0)) * 3
    }
    private func period(_ at: Int) -> Float {
        let last = now / VocalTransformer.hop
        let h = min(last, (at + 884) / VocalTransformer.hop)
        return h < 0 || h < last - 60 ? 0 : periods[h & 63]
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let L = VocalTransformer.late
        for i in 0..<n {
            inL.write(l[i])
            inR.write(r[i])
            let y = lp2.tick(lp.tick((l[i] + r[i]) * 0.5))
            now += 1
            if now % 3 == 0 {
                if fill == 1024 {
                    memmove(low, low + 512, 512 * 4)
                    fill = 512
                }
                low[fill] = y
                fill += 1
            }
            if now % VocalTransformer.hop == 0 {
                var q = fill >= VocalTransformer.span ? listen() : 0
                // A leap of an octave for a single moment is a mistake, not a melody.
                if q > 0, held > 0, abs(log2(q / held)) > 0.45, lost < 2 {
                    lost += 1
                    q = held
                } else {
                    lost = 0
                    held = q
                }
                periods[(now / VocalTransformer.hop) & 63] = q
            }
        }
        let first = now - n - L
        let end = first + n
        let size = shape
        // Marks on the strongest point of every cycle, a little further than the grains reach.
        while true {
            let last = count > 0 ? marks[(count - 1) & 127] : Mark(at: max(0, first - 800))
            let t = last.at + Int(last.period)
            guard t < end + 760 else { break }
            let q = period(t)
            let v = q > 0
            let per = v ? q : 240
            var at = t
            if v {
                let w = Int(per * (last.voiced ? 0.18 : 0.5))
                var best = -Float.infinity
                for k in (t - w)...(t + w) where k < now && k > last.at {
                    let x = inL.at(now - k) + inR.at(now - k)
                    if x > best {
                        best = x
                        at = k
                    }
                }
            }
            marks[count & 127] = Mark(at: max(last.at + 8, at), period: per, voiced: v)
            count += 1
        }
        if outAt < Double(first - 800) { outAt = Double(first) }
        while count > 0 {
            // The cycle nearest to where the next one is due.
            var j = count - 1
            while j > max(0, count - 120), abs(marks[(j - 1) & 127].at - Int(outAt)) <= abs(marks[j & 127].at - Int(outAt)) { j -= 1 }
            let m = marks[j & 127]
            let half = Int(m.period)
            let o = Int(outAt)
            guard o - half < end else { break }
            if !m.voiced { rest() }
            let ratio = m.voiced ? turn(m.period) : 1
            let step = m.period / ratio
            let fr = m.voiced ? size : 1
            let g = min(1.4, max(0.7, step / m.period))
            for k in -half...half where o + k >= first {
                let pos = Float(now - m.at) - Float(k) * fr
                guard pos >= 2, pos < 8000 else { continue }
                let w = (0.5 + 0.5 * cos(Float(k) / Float(half + 1) * .pi)) * g
                let i = (o + k) & 8191
                sumL[i] += inL.linear(pos) * w
                sumR[i] += inR.linear(pos) * w
            }
            outAt += Double(max(8, step))
        }
        let on = amount
        for i in 0..<n {
            let k = (first + i) & 8191
            let back = L + n - i
            wet += (on - wet) * 0.003
            let a = inL.at(back)
            let b = inR.at(back)
            l[i] = a + (sumL[k] - a) * wet
            r[i] = b + (sumR[k] - b) * wet
            sumL[k] = 0
            sumR[k] = 0
        }
    }
}

/// The voice opens and closes twenty bands of a synth. The synth plays the song's chords by itself, or another channel takes its place.
final class Vocoder: Effect, @unchecked Sendable {
    static let n = 20, hz = (0..<n).map { 120 * pow(Float(9000.0 / 120), Float($0) / Float(n - 1)) }
    private let f: UnsafeMutablePointer<SVF>, env = allocate(n), own = allocate(n), phase = allocate(24), level = allocate(24),
        car = allocate(maxBlock), voice = allocate(maxBlock), sumL = allocate(maxBlock), sumR = allocate(maxBlock)
    private var hiss = Noise(77), hs = (SVF(), SVF()), shift: Float = 99
    override init(_ k: EffectKind) {
        f = .allocate(capacity: Vocoder.n * 4)
        f.initialize(repeating: SVF(), count: Vocoder.n * 4)
        for b in 0..<Vocoder.n {
            f[b * 4].set(Vocoder.hz[b], 4.5)
            f[b * 4 + 1].copyCoefs(f[b * 4])
        }
        for i in 0..<24 { phase[i] = Float(i * 7 % 24) / 24 }
        super.init(k)
    }
    deinit {
        f.deallocate()
        for b in [env, own, phase, level, car, voice, sumL, sumR] { b.deallocate() }
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        for i in 0..<n {
            voice[i] = (l[i] + r[i]) * 0.5
            sumL[i] = 0
            sumR[i] = 0
        }
        if let a = cx.sideL, let b = cx.sideR {
            for i in 0..<n { car[i] = (a[i] + b[i]) * 0.5 + hiss.next() * 0.00002 }
        } else {
            for i in 0..<n { car[i] = hiss.next() * 0.02 }
            // Every note of the chord in two octaves. A new chord fades in while the old one leaves.
            let base = 36 + Int(p(0)) * 12
            for k in 0..<24 {
                let pc = (base + k) % 12
                let want: Float = cx.chord & (1 << UInt16(pc)) != 0 ? (k < 12 ? 0.22 : 0.14) : 0
                if want == 0, level[k] < 0.0005 {
                    level[k] = 0
                    continue
                }
                let inc = 440 * exp2((Float(base + k) - 69 + Float(k % 3 - 1) * 0.04) / 12) / sr
                for i in 0..<n {
                    level[k] += (want - level[k]) * 0.0008
                    phase[k] += inc
                    if phase[k] >= 1 { phase[k] -= 1 }
                    var s = phase[k] * 2 - 1
                    // Rounds off the corner of the saw, which would alias otherwise.
                    if phase[k] < inc {
                        let t = phase[k] / inc
                        s -= t + t - t * t - 1
                    } else if phase[k] > 1 - inc {
                        let t = (phase[k] - 1) / inc
                        s -= t * t + t + t + 1
                    }
                    car[i] += s * level[k]
                }
            }
        }
        if shift != p(1) {
            shift = p(1)
            for b in 0..<Vocoder.n {
                f[b * 4 + 2].set(min(16000, Vocoder.hz[b] * semis(shift)), 4.5)
                f[b * 4 + 3].copyCoefs(f[b * 4 + 2])
            }
        }
        let at = pole(0.003)
        let rl = pole(p(3))
        let slow = pole(0.03)
        let m = p(5)
        for b in 0..<Vocoder.n {
            let q = b * 4
            let k = f[q].k
            let k2 = f[q + 2].k
            let side = p(4) * 0.8 * (b % 2 == 0 ? 1 : -1) * (b > 3 ? 1 : 0)
            let gl = 1 + side
            let gr = 1 - side
            for i in 0..<n {
                let x = f[q + 1].tick(f[q].tick(voice[i]).bp * k).bp * k
                let a = abs(x)
                let c = f[q + 3].tick(f[q + 2].tick(car[i]).bp * k2).bp * k2
                env[b] += (a - env[b]) * (a > env[b] ? at : rl)
                own[b] += (abs(c) - own[b]) * slow
                // The synth's own tone is evened out first, so every band has something to say.
                let y = c * env[b] / (own[b] + 0.0006) * 1.5
                sumL[i] += y * gl
                sumR[i] += y * gr
            }
        }
        hs.0.set(5200, 0.7)
        hs.1.copyCoefs(hs.0)
        for i in 0..<n {
            let s = hs.0.tick(voice[i]).hp * p(2) * 1.4
            l[i] += (sumL[i] + s - l[i]) * m
            r[i] += (sumR[i] + s - r[i]) * m
        }
    }
}

/// Fifteen gentle bells that are set by comparing two sounds, and can be moved by hand afterwards.
final class MatchEQ: Effect, @unchecked Sendable {
    static let q: Float = 1.9
    private let f: UnsafeMutablePointer<Biquad>
    override init(_ k: EffectKind) {
        f = .allocate(capacity: 30)
        f.initialize(repeating: Biquad(), count: 30)
        super.init(k)
    }
    deinit { f.deallocate() }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        for b in 0..<15 {
            let g = p(b + 1) * p(0)
            guard abs(g) > 0.03 || abs(f[b].z1) > 1e-6 || abs(f[b + 15].z1) > 1e-6 else { continue }
            f[b].set(.peak, VoiceEffects.matchBands[b], MatchEQ.q, g)
            f[b + 15].b0 = f[b].b0
            f[b + 15].b1 = f[b].b1
            f[b + 15].b2 = f[b].b2
            f[b + 15].a1 = f[b].a1
            f[b + 15].a2 = f[b].a2
            for i in 0..<n {
                l[i] = f[b].tick(l[i])
                r[i] = f[b + 15].tick(r[i])
            }
        }
    }
}
/// The curve a Match EQ draws.
public func matchResponse(_ values: [String: Double], at hz: [Float]) -> [Float] {
    let a = Float(values["mix"] ?? 1)
    var o = [Float](repeating: 0, count: hz.count)
    for (b, c) in VoiceEffects.matchBands.enumerated() {
        let g = Float(values["b\(b)"] ?? 0) * a
        if abs(g) > 0.01 {
            var q = Biquad()
            q.set(.peak, c, MatchEQ.q, g)
            for i in hz.indices { o[i] += q.response(hz[i]) }
        }
    }
    return o
}
