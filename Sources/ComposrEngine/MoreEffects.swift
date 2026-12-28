import Accelerate
import Foundation
import Synchronization

/// Spaces, time, and the special tools beside the everyday effects.
enum MoreEffects {
    private static func mixed(_ d: Float, _ n: String = "Mix") -> ParamSpec { ParamSpec("mix", n, 0, 1, d, .linear, "%") }
    static let kinds: [EffectKind] = [
        EffectKind(
            id: "convolution", name: "Convolution reverb", category: "Space", about: "Rooms, halls, plates and springs in full detail",
            specs: [
                .pick("space", "Space", Space.all.map(\.name), 3), ParamSpec("size", "Length", 30, 200, 100, .integer, "%"),
                ParamSpec("pre", "Pre-delay", 0, 0.2, 0.01, .linear, "s"), ParamSpec("lowCut", "Low cut", 20, 1000, 120, .log, "Hz"),
                ParamSpec("highCut", "High cut", 1000, 20000, 14000, .log, "Hz"), ParamSpec("width", "Width", 0, 1, 1, .linear, "%"),
                mixed(0.25),
            ]
        ) { Convolution($0) },
        EffectKind(
            id: "tune", name: "Pitch correction", category: "Voice",
            about:
                "Pulls a voice onto the notes of the song as it plays. It answers 40 ms late, so for recorded voices the tuning of the take is better",
            specs: [
                ParamSpec("speed", "Retune time", 0, 0.4, 0.06, .linear, "s"), .pick("to", "Notes", ["Key", "Chords", "All twelve"]),
                ParamSpec("amount", "Amount", 0, 1, 1, .linear, "%"), ParamSpec("formant", "Formant", -8, 8, 0, .linear, "st"),
            ]
        ) { LiveTuner($0) },
        EffectKind(
            id: "clip", name: "Clipper", category: "Dynamics",
            about: "Cuts off peaks for loud drums and 808s, without harsh side effects. A limiter after it catches the last bit",
            specs: [
                ParamSpec("drive", "Drive", 0, 24, 3, .linear, "dB"), ParamSpec("ceiling", "Clip level", -12, 0, -1, .linear, "dB"),
                ParamSpec("soft", "Softness", 0, 1, 0.3, .linear, "%"), mixed(1),
            ]
        ) { Clipper($0) },
        EffectKind(
            id: "expander", name: "Expander", category: "Dynamics", about: "Makes quiet moments quieter, gentler than a gate",
            specs: [
                ParamSpec("threshold", "Threshold", -80, 0, -40, .linear, "dB"), ParamSpec("ratio", "Ratio", 1, 8, 2, .log, ":1"),
                ParamSpec("attack", "Attack", 0.0002, 0.1, 0.002, .log, "s"), ParamSpec("release", "Release", 0.01, 2, 0.15, .log, "s"),
                ParamSpec("range", "Range", -60, 0, -24, .linear, "dB"),
            ]
        ) { Expander($0) },
        EffectKind(
            id: "sub", name: "Sub bass", category: "Colour", about: "Adds a clean octave below the bass or kick",
            specs: [
                ParamSpec("freq", "Below", 40, 250, 110, .log, "Hz"), ParamSpec("amount", "Sub", 0, 1, 0.4, .linear, "%"),
                ParamSpec("warmth", "Warmth", 0, 1, 0.2, .linear, "%"), ParamSpec("dry", "Original", -24, 6, 0, .linear, "dB"),
            ]
        ) { SubBass($0) },
        EffectKind(
            id: "vintage", name: "Vintage EQ", category: "Tone", about: "A broad tube EQ: weight below, air above, hard to get wrong",
            specs: [
                .pick("lowF", "Low freq", ["20 Hz", "30 Hz", "60 Hz", "100 Hz"], 2),
                ParamSpec("lowBoost", "Low boost", 0, 10, 0, .linear, ""),
                ParamSpec("lowCut", "Low attenuate", 0, 10, 0, .linear, ""),
                .pick("highF", "High freq", ["3 kHz", "4 kHz", "5 kHz", "8 kHz", "10 kHz", "12 kHz", "16 kHz"], 4),
                ParamSpec("highBoost", "High boost", 0, 10, 0, .linear, ""), ParamSpec("width", "Bandwidth", 0, 1, 0.5, .linear, "%"),
                ParamSpec("highCut", "High attenuate", 0, 10, 0, .linear, ""), ParamSpec("tube", "Tube", 0, 1, 0.2, .linear, "%"),
            ]
        ) { VintageEQ($0) },
        EffectKind(
            id: "ring", name: "Ring modulator", category: "Colour", about: "Metallic, bell-like and robotic tones",
            specs: [
                ParamSpec("freq", "Frequency", 1, 4000, 220, .log, "Hz"), .pick("shape", "Shape", ["Sine", "Square"]),
                ParamSpec("follow", "Follow level", -1, 1, 0, .linear, "%"), mixed(0.5),
            ]
        ) { RingMod($0) },
        EffectKind(
            id: "halftime", name: "Half time", category: "Movement", about: "Plays each stretch at half speed, or backwards",
            specs: [
                .pick("mode", "Mode", ["Half Speed", "Reverse"]), .pick("every", "Every", syncNames, 12),
                ParamSpec("fade", "Smoothness", 0.001, 0.06, 0.008, .log, "s"), mixed(1),
            ]
        ) { HalfTime($0) },
        EffectKind(
            id: "tapestop", name: "Tape stop", category: "Movement", about: "Slows down until it stands still. Automate Stop to use it",
            specs: [
                ParamSpec("stop", "Stop", 0, 1, 0, .linear, "%"), ParamSpec("time", "Time to stop", 0.05, 4, 0.8, .log, "s"),
                ParamSpec("back", "Time to start", 0.01, 1, 0.08, .log, "s"),
            ]
        ) { TapeStop($0) },
        EffectKind(
            id: "steps", name: "Step gate", category: "Movement", about: "Sixteen steps of volume, in time with the song",
            specs: [
                .pick("rate", "Step", syncNames, 2), ParamSpec("smooth", "Smoothness", 0.001, 0.1, 0.004, .log, "s"), mixed(1, "Depth"),
            ] + (1...16).map { ParamSpec("s\($0)", "Step \($0)", 0, 1, [1, 3, 4, 7, 9, 11, 12, 15].contains($0) ? 1 : 0, .linear, "%") }
        ) { StepGate($0) },
    ]
}

// MARK: - Spaces

/// A space described by what one would measure in it. The sound of it is worked out from that, so nothing had to be recorded.
struct Space {
    enum Make { case room, plate, spring }
    var name: String, make = Make.room
    /// Seconds until it has fallen by 60 dB, for each octave from 63 Hz to 16 kHz.
    var decay: [Double]
    /// Width, depth and height in metres.
    var size = (6.0, 8.0, 3.0)
    /// How loud the first reflections are against what follows.
    var early = 1.0
    static let all: [Space] = [
        Space(name: "Vocal Booth", decay: [0.3, 0.26, 0.22, 0.18, 0.16, 0.14, 0.12, 0.1, 0.08], size: (2, 2.4, 2.3), early: 1.6),
        Space(name: "Studio Room", decay: [0.6, 0.5, 0.45, 0.42, 0.4, 0.36, 0.3, 0.24, 0.18], size: (6, 8, 3.4), early: 1.3),
        Space(name: "Drum Room", decay: [1.1, 1, 0.95, 0.9, 0.85, 0.75, 0.6, 0.45, 0.3], size: (9, 12, 5), early: 1.4),
        Space(name: "Chamber", decay: [1.9, 1.8, 1.7, 1.6, 1.5, 1.35, 1.1, 0.8, 0.5], size: (5, 7, 4), early: 0.6),
        Space(name: "Theatre", decay: [1.8, 1.6, 1.4, 1.3, 1.2, 1.05, 0.85, 0.6, 0.4], size: (18, 28, 11), early: 0.9),
        Space(name: "Concert Hall", decay: [2.9, 2.6, 2.3, 2.2, 2.1, 1.8, 1.4, 0.95, 0.6], size: (24, 44, 17), early: 0.7),
        Space(name: "Church", decay: [5, 4.6, 4.2, 3.9, 3.5, 2.8, 2, 1.2, 0.7], size: (22, 60, 24), early: 0.45),
        Space(name: "Stairwell", decay: [2.6, 2.5, 2.4, 2.4, 2.3, 2, 1.6, 1.1, 0.7], size: (3, 5, 14), early: 1.2),
        Space(name: "Tiled Bathroom", decay: [0.7, 0.8, 0.9, 1, 1.05, 1, 0.9, 0.7, 0.5], size: (2.2, 3, 2.5), early: 1.3),
        Space(name: "Bright Plate", make: .plate, decay: [2.4, 2.4, 2.3, 2.2, 2.1, 2, 1.8, 1.4, 1]),
        Space(name: "Dark Plate", make: .plate, decay: [3, 2.9, 2.6, 2.2, 1.7, 1.2, 0.8, 0.5, 0.3]),
        Space(name: "Spring", make: .spring, decay: [2.4, 2.4, 2.3, 2.1, 1.8, 1.4, 0.8, 0.3, 0.2]),
    ]
    /// Both sides of it. The same space always comes out the same.
    func build(length: Double) -> [[Float]] {
        let long = min(6, (decay.max()! * length) * 1.05 + 0.05)
        let n = Int(long * Double(sr))
        var out = [[Float]](repeating: [Float](repeating: 0, count: n), count: 2)
        switch make {
        case .spring:
            for c in 0..<2 {
                for (k, trip) in [0.0331, 0.0392, 0.0447].enumerated() {
                    var x = [Float](repeating: 0, count: min(n, Int(0.9 * Double(sr) * length)))
                    x[0] = 1
                    let gap = Int((trip + Double(c) * 0.0013) * Double(sr))
                    for t in 0..<18 {
                        // Every trip along the wire spreads the pitches out a little more: that's the drip.
                        for _ in 0..<12 {
                            var z: Float = 0
                            for i in x.indices {
                                let y = -0.62 * x[i] + z
                                z = x[i] + 0.62 * y
                                x[i] = y
                            }
                        }
                        let g = Float(pow(0.8, Double(t))) * (k == 1 ? -1 : 1)
                        let at = gap * (t + 1)
                        if at >= n { break }
                        for i in 0..<min(x.count, n - at) { out[c][at + i] += x[i] * g }
                    }
                }
            }
        case .room, .plate:
            for c in 0..<2 {
                var z = Noise(UInt32(truncatingIfNeeded: 0x51F1 &+ name.utf8.reduce(0) { $0 &* 31 &+ Int($1) } &+ c * 7919))
                let white = (0..<n).map { _ in z.next() + z.next() + z.next() }
                // The octaves die away at their own speeds.
                for (b, t60) in decay.enumerated() {
                    var f = Biquad()
                    var g = Biquad()
                    let hz = 62.5 * powf(2, Float(b))
                    f.set(.band, min(hz, 18000), 1.1)
                    g = f
                    let fall = Float(exp(-6.9078 / (max(0.05, t60 * length) * Double(sr))))
                    var e: Float = 1
                    for i in 0..<n {
                        out[c][i] += g.tick(f.tick(white[i])) * e
                        e *= fall
                    }
                }
                // Reflections become dense only after a while, the later the larger the space.
                let v = size.0 * size.1 * size.2
                let dense = make == .plate ? 0.002 : min(0.09, 0.0022 * v.squareRoot())
                let k = Int(dense * Double(sr))
                for i in 0..<min(n, k) { out[c][i] *= powf(Float(i) / Float(max(1, k)), make == .plate ? 1 : 1.5) }
            }
            if make == .room { reflections(&out, length) }
        }
        // As loud as the dry sound for anything that fills the whole range.
        var p: Float = 0
        for c in 0..<2 { p += vDSP.sumOfSquares(out[c]) }
        let g = 1 / max(1e-6, (p / 2).squareRoot())
        return out.map { x in
            var y = vDSP.multiply(g, x)
            let k = min(n, 960)
            for i in 0..<k { y[n - 1 - i] *= Float(i) / Float(k) }
            return y
        }
    }
    /// The first echoes off the walls of a box, each a copy of the sound from behind the wall.
    private func reflections(_ out: inout [[Float]], _ length: Double) {
        let s = (size.0 * 0.36, size.1 * 0.31, 1.5)
        var p: Float = 0
        for c in 0..<2 { p += vDSP.sumOfSquares(out[c]) }
        let level = Float(early) * (p / 2).squareRoot() * 0.28
        let bright = min(0.95, decay[5] / max(0.1, decay[3]) * 0.9)
        for c in 0..<2 {
            let ear = (size.0 * 0.58 + (c == 0 ? -0.1 : 0.1), size.1 * 0.66, 1.6)
            var taps: [(Double, Double, Int)] = []
            for x in -2...2 {
                for y in -2...2 {
                    for h in -1...1 {
                        let walls = abs(x) + abs(y) + abs(h)
                        guard walls > 0, walls < 5 else { continue }
                        let px = Double(x) * size.0 + (x % 2 == 0 ? s.0 : size.0 - s.0)
                        let py = Double(y) * size.1 + (y % 2 == 0 ? s.1 : size.1 - s.1)
                        let pz = Double(h) * size.2 + (h % 2 == 0 ? s.2 : size.2 - s.2)
                        let d = ((px - ear.0) * (px - ear.0) + (py - ear.1) * (py - ear.1) + (pz - ear.2) * (pz - ear.2)).squareRoot()
                        // The side a reflection comes from is a little louder.
                        let side = 1 + (px - ear.0) / max(1, d) * (c == 0 ? -0.35 : 0.35)
                        taps.append((d, side * pow(0.78, Double(walls)), walls))
                    }
                }
            }
            let near = taps.map(\.0).min() ?? 1
            for (d, g, walls) in taps {
                let at = (d - near) / 343 * Double(sr)
                guard Int(at) + 24 < out[c].count, at < 0.12 * Double(sr) * max(1, length) else { continue }
                // Each wall takes away some of the highs.
                let k = Float(pow(bright, Double(walls)))
                var y = Float(near / d * g) * level * k
                let i = Int(at)
                let f = Float(at - Double(i))
                for j in 0..<20 {
                    out[c][i + j] += y * (1 - f)
                    out[c][i + j + 1] += y * f
                    y *= 1 - k
                }
            }
        }
    }
}

/// The spectrum of a space, cut into pieces as long as the blocks it's worked out in.
private final class Pieces: @unchecked Sendable {
    let count: Int
    /// Left and right, real and imaginary, one piece after the other.
    let re: [Buf], im: [Buf]
    init(_ x: [[Float]]) {
        let B = Convolution.B
        count = min(Convolution.most, (x[0].count + B - 1) / B)
        re = [allocate(count * B), allocate(count * B)]
        im = [allocate(count * B), allocate(count * B)]
        let t = allocate(B * 2)
        for c in 0..<2 {
            for k in 0..<count {
                for i in 0..<B * 2 { t[i] = i < B && k * B + i < x[c].count ? x[c][k * B + i] : 0 }
                var s = DSPSplitComplex(realp: re[c] + k * B, imagp: im[c] + k * B)
                t.withMemoryRebound(to: DSPComplex.self, capacity: B) { vDSP_ctoz($0, 2, &s, 1, vDSP_Length(B)) }
                vDSP_fft_zrip(Convolution.setup, &s, 1, Convolution.log, FFTDirection(kFFTDirection_Forward))
            }
        }
        t.deallocate()
    }
    deinit { for b in re + im { b.deallocate() } }
}
/// Every reflection of a space, one for each sample it lasts.
final class Convolution: Effect, @unchecked Sendable {
    static let B = 256, log = vDSP_Length(9), most = 1130
    nonisolated(unsafe) fileprivate static let setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2))!
    private static let made = Mutex<[String: [[Float]]]>([:])
    private let now = [allocate(512), allocate(512)], out = [allocate(256), allocate(256)], other = allocate(256), time = allocate(512)
    private let re = [allocate(256 * Convolution.most), allocate(256 * Convolution.most)],
        im = [allocate(256 * Convolution.most), allocate(256 * Convolution.most)], sumR = allocate(256), sumI = allocate(256)
    private var at = 0, head = 0, pieces: Pieces?, dl = DelayLine(9800), dr = DelayLine(9800), lo = (SVF(), SVF()), hi = (SVF(), SVF())
    private let pending = Atomic<UnsafeRawPointer?>(nil), old = Ring<UnsafeRawPointer>(capacity: 16)
    private var built = ""
    override init(_ k: EffectKind) {
        super.init(k)
        ready()
    }
    deinit {
        for b in now + out + re + im + [other, time, sumR, sumI] { b.deallocate() }
        dl.free()
        dr.free()
        if let p = pending.exchange(nil, ordering: .acquiringAndReleasing) { Unmanaged<Pieces>.fromOpaque(p).release() }
        while let p = old.pop() { Unmanaged<Pieces>.fromOpaque(p).release() }
        if let p = pieces { Unmanaged.passUnretained(p).release() }
    }
    /// Away from the audio thread: works the space out when another one was chosen.
    override func ready() {
        while let p = old.pop() { Unmanaged<Pieces>.fromOpaque(p).release() }
        let i = Int(params.target[0])
        let len = Int(params.target[1])
        let k = "\(i) \(len)"
        guard k != built else { return }
        built = k
        let x =
            Convolution.made.withLock { $0[k] }
            ?? {
                let y = Space.all[i].build(length: Double(len) / 100)
                Convolution.made.withLock {
                    if $0.count > 12 { $0 = [:] }
                    $0[k] = y
                }
                return y
            }()
        let p = Unmanaged.passRetained(Pieces(x)).toOpaque()
        if let q = pending.exchange(UnsafeRawPointer(p), ordering: .acquiringAndReleasing) { Unmanaged<Pieces>.fromOpaque(q).release() }
    }
    private func work(_ p: Pieces, _ c: Int, into o: Buf) {
        let B = Convolution.B
        vDSP_vclr(sumR, 1, vDSP_Length(B))
        vDSP_vclr(sumI, 1, vDSP_Length(B))
        var dc: Float = 0
        var ny: Float = 0
        var s = DSPSplitComplex(realp: sumR, imagp: sumI)
        for k in 0..<p.count {
            let j = head - k < 0 ? head - k + Convolution.most : head - k
            var a = DSPSplitComplex(realp: re[c] + j * B, imagp: im[c] + j * B)
            var b = DSPSplitComplex(realp: p.re[c] + k * B, imagp: p.im[c] + k * B)
            // The lowest and the highest share one place, so they're worked out by themselves.
            dc += a.realp[0] * b.realp[0]
            ny += a.imagp[0] * b.imagp[0]
            vDSP_zvma(&a, 1, &b, 1, &s, 1, &s, 1, vDSP_Length(B))
        }
        sumR[0] = dc
        sumI[0] = ny
        vDSP_fft_zrip(Convolution.setup, &s, 1, Convolution.log, FFTDirection(kFFTDirection_Inverse))
        time.withMemoryRebound(to: DSPComplex.self, capacity: B) { vDSP_ztoc(&s, 1, $0, 2, vDSP_Length(B)) }
        var g: Float = 1 / Float(8 * B)
        vDSP_vsmul(time + B, 1, &g, o, 1, vDSP_Length(B))
    }
    private func block() {
        let B = Convolution.B
        head = (head + 1) % Convolution.most
        for c in 0..<2 {
            var s = DSPSplitComplex(realp: re[c] + head * B, imagp: im[c] + head * B)
            now[c].withMemoryRebound(to: DSPComplex.self, capacity: B) { vDSP_ctoz($0, 2, &s, 1, vDSP_Length(B)) }
            vDSP_fft_zrip(Convolution.setup, &s, 1, Convolution.log, FFTDirection(kFFTDirection_Forward))
            memcpy(now[c], now[c] + B, B * 4)
        }
        var new: Pieces?
        if let raw = pending.exchange(nil, ordering: .acquiringAndReleasing) {
            new = Unmanaged<Pieces>.fromOpaque(raw).takeUnretainedValue()
        }
        for c in 0..<2 {
            if let p = pieces { work(p, c, into: out[c]) } else { vDSP_vclr(out[c], 1, vDSP_Length(B)) }
            if let q = new {
                // The new space fades in over the old one.
                work(q, c, into: other)
                for i in 0..<B { out[c][i] += (other[i] - out[c][i]) * Float(i) / Float(B) }
            }
        }
        if let q = new {
            if let p = pieces { old.push(UnsafeRawPointer(Unmanaged.passUnretained(p).toOpaque())) }
            pieces = q
        }
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let mix = p(6)
        let wide = p(5)
        lo.0.set(p(3), 0.7)
        lo.1.copyCoefs(lo.0)
        hi.0.set(p(4), 0.7)
        hi.1.copyCoefs(hi.0)
        let low = p(3) > 21
        let high = p(4) < 19500
        // The blocks take a little time of their own, which counts towards the pre-delay.
        let pre = max(1, p(2) * sr - Float(Convolution.B))
        for i in 0..<n {
            dl.write(l[i])
            dr.write(r[i])
            now[0][Convolution.B + at] = dl.linear(pre)
            now[1][Convolution.B + at] = dr.linear(pre)
            var a = out[0][at]
            var b = out[1][at]
            // At their ends the cuts are off, not just far away.
            if low {
                a = lo.0.tick(a).hp
                b = lo.1.tick(b).hp
            }
            if high {
                a = hi.0.tick(a).lp
                b = hi.1.tick(b).lp
            }
            at += 1
            if at == Convolution.B {
                at = 0
                block()
            }
            let m = (a + b) * 0.5
            l[i] += (m + (a - m) * wide - l[i]) * mix
            r[i] += (m + (b - m) * wide - r[i]) * mix
        }
    }
}

// MARK: - Voice

/// Finds the note that's sung and moves it to the nearest one that belongs.
final class LiveTuner: VocalTransformer, @unchecked Sendable {
    private var allowed: UInt16 = 0xFFF, note = -1, moved: Float = 0
    override func turn(_ period: Float, _ dt: Float) -> Float {
        let sung = 69 + 12 * log2(sr / period / 440)
        func ok(_ n: Int) -> Bool { allowed & (1 << UInt16((n % 12 + 12) % 12)) != 0 }
        // Halfway between two notes it stays with the one it had, or it would flutter.
        if note < 0 || !ok(note) || abs(sung - Float(note)) > 0.65 {
            let c = Int(sung.rounded())
            var best = c
            var far = Float.infinity
            for n in c - 6...c + 6 where ok(n) && abs(sung - Float(n)) < far {
                far = abs(sung - Float(n))
                best = n
            }
            note = best
        }
        let want = (Float(note) - sung) * p(2)
        let t = p(0)
        moved += (want - moved) * (t < 0.002 ? 1 : 1 - exp(-dt / t))
        return semis(moved)
    }
    override func rest() { note = -1 }
    override var shape: Float { semis(p(3)) }
    override var amount: Float { p(2) < 0.01 && abs(p(3)) < 0.02 ? 0 : 1 }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let a = p(1) > 1.5 ? 0xFFF : p(1) > 0.5 && cx.chord != 0 ? cx.chord : cx.scale
        allowed = a == 0 ? 0xFFF : a
        super.process(l, r, n, cx)
    }
}

// MARK: - Dynamics and tone

/// Four times the samples while something bends the wave, so what it adds above hearing doesn't fold back down.
struct Oversampler {
    static let taps = 65, late = 16
    static let h: [Float] = {
        let c = Double(taps - 1) / 2
        let x = (0..<taps).map { i -> Double in
            let t = (Double(i) - c) / 4
            let w = 0.42 + 0.5 * cos(.pi * (Double(i) - c) / (c + 1)) + 0.08 * cos(2 * .pi * (Double(i) - c) / (c + 1))
            return (abs(t) < 1e-9 ? 1 : sin(.pi * t) / (.pi * t)) * w
        }
        let s = x.reduce(0, +)
        return x.map { Float($0 / s) }
    }()
    private let h = allocate(taps), a = allocate(64), b = allocate(128)
    private var i = 0, j = 0
    init() { for k in 0..<Oversampler.taps { h[k] = Oversampler.h[k] } }
    func free() { for x in [h, a, b] { x.deallocate() } }
    @inline(__always) mutating func run(_ x: Float, _ f: (Float) -> Float) -> Float {
        a[i & 63] = x
        i &+= 1
        for p in 0..<4 {
            var s: Float = 0
            var k = p
            var d = 1
            while k < Oversampler.taps {
                s += h[k] * a[(i &- d) & 63]
                k += 4
                d += 1
            }
            b[j & 127] = f(s * 4)
            j &+= 1
        }
        var y: Float = 0
        // The newest of the four belongs to three quarters of a sample later.
        for k in 0..<Oversampler.taps { y += h[k] * b[(j &- 4 &- k) & 127] }
        return y
    }
}
final class Clipper: Effect, @unchecked Sendable {
    private var a = Oversampler(), b = Oversampler(), dl = DelayLine(64), dr = DelayLine(64)
    override var latency: Int { Oversampler.late }
    deinit {
        a.free()
        b.free()
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let g = dbToGainFine(p(0))
        let c = dbToGainFine(p(1))
        // From here on it bends. Never quite a sharp corner: that alone would need endless harmonics.
        let k = 0.94 - p(2) * 0.64
        let mix = p(3)
        func clip(_ x: Float) -> Float {
            let y = abs(x) / c
            if y <= k { return x }
            let z = k + (1 - k) * min(1, softclip((y - k) / (1 - k)))
            return x < 0 ? -z * c : z * c
        }
        var low: Float = 1
        for i in 0..<n {
            dl.write(l[i])
            dr.write(r[i])
            let x = l[i] * g
            let y = r[i] * g
            low = min(low, c / max(c, max(abs(x), abs(y))))
            let u = a.run(x, clip)
            let v = b.run(y, clip)
            let s = dl.at(Oversampler.late + 1)
            let t = dr.at(Oversampler.late + 1)
            l[i] = s + (u - s) * mix
            r[i] = t + (v - t) * mix
        }
        meter.value = gainToDb(low)
    }
}
final class Expander: Effect, @unchecked Sendable {
    private var env: Float = 0, gr: Float = 0
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let at = pole(p(2))
        let rl = pole(p(3))
        let sl = cx.sideL ?? l
        let srr = cx.sideR ?? r
        let slope = p(1) - 1
        for i in 0..<n {
            let x = max(abs(sl[i]), abs(srr[i]))
            env += (x - env) * (x > env ? 0.2 : 0.002)
            let under = p(0) - gainToDb(max(env, 1e-6))
            let want = under > 0 ? max(p(4), -under * slope) : 0
            gr += (want - gr) * (want > gr ? at : rl)
            let g = dbToGainFine(gr)
            l[i] *= g
            r[i] *= g
        }
        meter.value = gr
    }
}
final class SubBass: Effect, @unchecked Sendable {
    private var f = (SVF(), SVF()), g = (SVF(), SVF()), was: Float = 0, flip: Float = 1
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        f.0.set(p(0), 0.7)
        f.1.copyCoefs(f.0)
        g.0.set(p(0) * 0.75, 0.7)
        g.1.copyCoefs(g.0)
        let dry = dbToGainFine(p(3))
        let w = p(2) * 4
        for i in 0..<n {
            let x = f.1.tick(f.0.tick((l[i] + r[i]) * 0.5).lp).lp
            // The wave turns over once for every two of its cycles, and is an octave lower.
            if was <= 0, x > 0 { flip = -flip }
            was = x
            var s = g.1.tick(g.0.tick(x * flip).lp).lp * 1.9
            if w > 0.01 { s = softclip(s * (1 + w)) / (1 + w * 0.6) }
            s *= p(1) * 2
            l[i] = l[i] * dry + s
            r[i] = r[i] * dry + s
        }
    }
}
final class VintageEQ: Effect, @unchecked Sendable {
    private let f = UnsafeMutablePointer<Biquad>.allocate(capacity: 8)
    private static let low: [Float] = [20, 30, 60, 100], high: [Float] = [3000, 4000, 5000, 8000, 10000, 12000, 16000]
    override init(_ k: EffectKind) {
        f.initialize(repeating: Biquad(), count: 8)
        super.init(k)
    }
    deinit { f.deallocate() }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let lf = VintageEQ.low[min(3, Int(p(0)))]
        let hf = VintageEQ.high[min(6, Int(p(3)))]
        for c in 0..<2 {
            // Boosting and attenuating at once isn't nothing: the cut sits a little higher, which is what people love about it.
            f[c * 4].set(.lowShelf, lf * 2.2, 0.55, p(1) * 1.35)
            f[c * 4 + 1].set(.lowShelf, lf * 5, 0.5, -p(2) * 1.6)
            f[c * 4 + 2].set(.peak, hf, 1.6 - p(5) * 1.2, p(4) * 1.5)
            f[c * 4 + 3].set(.highShelf, 12000, 0.6, -p(6) * 1.6)
        }
        let t = p(7)
        for i in 0..<n {
            var a = l[i]
            var b = r[i]
            for k in 0..<4 {
                a = f[k].tick(a)
                b = f[k + 4].tick(b)
            }
            if t > 0.001 {
                // Mostly the second harmonic, as from one tube.
                a = a + t * 0.18 * (a * a - 0.33 * a * a * a) * (abs(a) < 2 ? 1 : 0)
                b = b + t * 0.18 * (b * b - 0.33 * b * b * b) * (abs(b) < 2 ? 1 : 0)
            }
            l[i] = a
            r[i] = b
        }
    }
}
final class RingMod: Effect, @unchecked Sendable {
    private var ph: Float = 0, env: Float = 0
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        for i in 0..<n {
            env += (max(abs(l[i]), abs(r[i])) - env) * 0.004
            ph += min(0.4, p(0) * exp2(p(2) * min(1, env * 3) * 3) / sr)
            if ph >= 1 { ph -= 1 }
            let s = sin(2 * .pi * ph)
            // Not quite square, so it doesn't rattle.
            let c = p(1) > 0.5 ? softclip(s * 8) : s
            l[i] += (l[i] * c - l[i]) * p(3)
            r[i] += (r[i] * c - r[i]) * p(3)
        }
    }
}

// MARK: - Time

final class HalfTime: Effect, @unchecked Sendable {
    private static let size = 1 << 19
    private var dl = DelayLine(HalfTime.size - 16), dr = DelayLine(HalfTime.size - 16)
    private var round = -1, since = 0, before: Float = 1, step: Float = 0, wet: Float = 0
    deinit {
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let beats = Double(syncBeats(Int(p(1)), cx.bar))
        let per = Double(cx.tempo) / 60 / Double(sr)
        let back = p(0) > 0.5
        let fade = max(16, p(2) * sr)
        let on: Float = cx.playing ? p(3) : 0
        for i in 0..<n {
            dl.write(l[i])
            dr.write(r[i])
            let k = Int(((cx.beat + Double(i) * per) / beats + 1e-9).rounded(.down))
            if k != round {
                // Where the last stretch was, for the crossfade.
                before = lag(back)
                round = k
                since = 0
            }
            let now = min(Float(HalfTime.size - 32), lag(back))
            var a = dl.linear(now)
            var b = dr.linear(now)
            if Float(since) < fade {
                let w = Float(since) / fade
                let o = min(Float(HalfTime.size - 32), before + Float(since) * (back ? 2 : 0.5))
                a = dl.linear(o) * (1 - w) + a * w
                b = dr.linear(o) * (1 - w) + b * w
            }
            since += 1
            wet += (on - wet) * 0.003
            l[i] += (a - l[i]) * wet
            r[i] += (b - r[i]) * wet
        }
    }
    /// How far back it's reading: half speed falls behind by half, backwards by twice.
    private func lag(_ back: Bool) -> Float { 1 + Float(since) * (back ? 2 : 0.5) }
}
final class TapeStop: Effect, @unchecked Sendable {
    private static let size = 1 << 19
    private var dl = DelayLine(TapeStop.size - 16), dr = DelayLine(TapeStop.size - 16), lag: Float = 1, speed: Float = 1, wet: Float = 0,
        level: Float = 1
    deinit {
        dl.free()
        dr.free()
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let stop = p(0) > 0.5
        let down = 1 / (p(1) * sr)
        let up = 1 / (p(2) * sr)
        for i in 0..<n {
            dl.write(l[i])
            dr.write(r[i])
            if stop {
                speed = max(0, speed - down)
                wet = 1
            } else if wet > 0 {
                // Spins up again and slides over to where the song is by now.
                speed = min(1, speed + up)
                wet = max(0, wet - up)
                if wet == 0 {
                    lag = 1
                    speed = 1
                }
            }
            guard wet > 0 else { continue }
            lag = min(Float(TapeStop.size - 32), lag + 1 - speed)
            // A tape that stands still is silent.
            let want = min(1, speed * 12)
            level += (want - level) * 0.01
            l[i] = l[i] * (1 - wet) + dl.linear(lag) * level * wet
            r[i] = r[i] * (1 - wet) + dr.linear(lag) * level * wet
        }
        if wet == 0 { level = 1 }
    }
}
final class StepGate: Effect, @unchecked Sendable {
    private var g: Float = 1
    override func process(_ l: Buf, _ r: Buf, _ n: Int, _ cx: FXContext) {
        let beats = Double(syncBeats(Int(p(0)), cx.bar))
        let per = Double(cx.tempo) / 60 / Double(sr)
        let k = pole(p(1))
        for i in 0..<n {
            let s = Int(((cx.beat + Double(i) * per) / beats + 1e-9).rounded(.down))
            let want = cx.playing ? 1 - p(2) * (1 - p(3 + (s % 16 + 16) % 16)) : 1
            g += (want - g) * k
            l[i] *= g
            r[i] *= g
        }
    }
}
