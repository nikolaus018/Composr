import Foundation

/// Struck and ringing objects as banks of decaying partials: pianos, mallets, bells, bowls.
final class ModalInstrument: Instrument, @unchecked Sendable {
    static let models = [
        "Grand piano", "Upright piano", "Felt piano", "Vibraphone", "Marimba", "Xylophone", "Glockenspiel", "Celesta", "Music box",
        "Kalimba",
        "Tubular bells", "Steel drum", "Handpan", "Timpani", "Singing bowl", "Gamelan", "Toy piano", "Glass", "Wood blocks", "Bell plate",
    ]
    static let specs: [ParamSpec] = [
        .pick("model", "Object", models, 0, group: "Object"),
        ParamSpec("hardness", "Hardness", 0, 1, 0.5, .linear, "%", group: "Object"),
        ParamSpec("bright", "Brightness", 0, 1, 0.5, .linear, "%", group: "Object"),
        ParamSpec("decay", "Ring time", 0.1, 4, 1, .log, "×", group: "Object"),
        ParamSpec("release", "Damping", 0.02, 4, 0.18, .log, "s", group: "Object"),
        ParamSpec("strike", "Strike position", 0.02, 0.5, 0.12, .linear, "%", group: "Object"),
        ParamSpec("detune", "String detune", 0, 1, 0.35, .linear, "%", group: "Object"),
        ParamSpec("stiff", "Stiffness", 0, 3, 1, .linear, "×", group: "Object"),
        ParamSpec("noise", "Strike noise", 0, 1, 0.4, .linear, "%", group: "Object"),
        ParamSpec("width", "Stereo width", 0, 1, 0.6, .linear, "%", group: "Space"),
        ParamSpec("body", "Body resonance", 0, 1, 0.3, .linear, "%", group: "Space"),
        ParamSpec("tremRate", "Tremolo rate", 0.5, 12, 5.5, .log, "Hz", group: "Movement"),
        ParamSpec("trem", "Tremolo", 0, 1, 0, .linear, "%", group: "Movement"),
        ParamSpec("velocity", "Velocity to loudness", 0, 1, 0.8, .linear, "%", group: "Playing"),
        ParamSpec("level", "Level", -24, 12, 0, .linear, "dB", group: "Playing"),
    ]
    static let banks = 16, polyphony = 40
    typealias V = SIMD8<Float>
    struct Voice {
        var banks = 0, vel: Float = 0, ramp: Float = 0, rampC: Float = 1, damp: Float = 1, energy: Float = 1
        var noise = Noise(), nEnv: Float = 0, nDec: Float = 0, nLp: Float = 0, nC: Float = 0.1, nGain: Float = 0
        var knock = SVF(), note: Float = 60, age = 0
    }
    private let vs: UnsafeMutablePointer<Voice>
    // Per voice, per bank: real, imaginary, rotation (with decay folded in), left and right gains.
    private let re, im, c, s, gl, gr: UnsafeMutablePointer<V>
    private var lfo: Float = 0, seed = Noise(777)
    private var board: (DelayLine, DelayLine, DelayLine, DelayLine)
    private var bz = SIMD4<Float>(repeating: 0), bodyIn: Buf = allocate(maxBlock * 2)
    private let sine = Wavetable.sine

    init() {
        let n = ModalInstrument.banks * ModalInstrument.polyphony
        func a() -> UnsafeMutablePointer<V> {
            let p = UnsafeMutablePointer<V>.allocate(capacity: n)
            p.initialize(repeating: .zero, count: n)
            return p
        }
        re = a()
        im = a()
        c = a()
        s = a()
        gl = a()
        gr = a()
        vs = .allocate(capacity: ModalInstrument.polyphony)
        vs.initialize(repeating: Voice(), count: ModalInstrument.polyphony)
        board = (DelayLine(1400), DelayLine(1700), DelayLine(2100), DelayLine(2500))
        super.init(specs: ModalInstrument.specs, voices: ModalInstrument.polyphony)
    }
    deinit {
        for p in [re, im, c, s, gl, gr] { p.deallocate() }
        vs.deallocate()
        bodyIn.deallocate()
        board.0.free()
        board.1.free()
        board.2.free()
        board.3.free()
    }

    /// Partial ratios, relative levels and decay times (seconds at middle C) for the non-piano objects.
    @inline(__always) private func partial(_ m: Int, _ k: Int) -> (ratio: Float, amp: Float, t60: Float)? {
        @inline(__always) func t(_ r: SIMD8<Float>, _ a: SIMD8<Float>, _ d: SIMD8<Float>) -> (Float, Float, Float)? {
            k < 8 && r[k] > 0 ? (r[k], a[k], d[k]) : nil
        }
        switch m {
        case 3: return t([1, 4, 10.1, 17.4, 0, 0, 0, 0], [1, 0.32, 0.1, 0.03, 0, 0, 0, 0], [7, 2.4, 0.9, 0.3, 1, 1, 1, 1])
        case 4: return t([1, 3.93, 9.6, 16.4, 0, 0, 0, 0], [1, 0.42, 0.16, 0.05, 0, 0, 0, 0], [1.3, 0.35, 0.12, 0.05, 1, 1, 1, 1])
        case 5: return t([1, 3, 6.1, 10.2, 14.9, 0, 0, 0], [1, 0.75, 0.4, 0.2, 0.1, 0, 0, 0], [0.55, 0.3, 0.16, 0.08, 0.05, 1, 1, 1])
        case 6: return t([1, 2.76, 5.4, 8.93, 13.3, 0, 0, 0], [1, 0.6, 0.32, 0.16, 0.06, 0, 0, 0], [4.5, 2.4, 1.2, 0.6, 0.3, 1, 1, 1])
        case 7: return t([1, 2, 3.01, 4.8, 7.4, 0, 0, 0], [1, 0.3, 0.16, 0.14, 0.05, 0, 0, 0], [2.6, 1.4, 0.8, 0.4, 0.2, 1, 1, 1])
        case 8: return t([1, 2.01, 5.9, 9.1, 14.2, 0, 0, 0], [1, 0.24, 0.42, 0.14, 0.08, 0, 0, 0], [3.2, 1.8, 0.9, 0.4, 0.2, 1, 1, 1])
        case 9: return t([1, 5.42, 9.6, 14.1, 2.0, 0, 0, 0], [1, 0.26, 0.11, 0.05, 0.09, 0, 0, 0], [1.9, 0.28, 0.13, 0.08, 0.8, 1, 1, 1])
        case 10:
            return t([0.5, 1, 1.5, 2.0, 2.76, 3.67, 4.7, 5.85], [0.3, 0.75, 0.8, 1, 0.6, 0.45, 0.3, 0.18], [9, 9, 8, 7, 4.5, 3, 2, 1.2])
        case 11:
            return t(
                [1, 2.0, 3.01, 4.02, 5.1, 6.3, 8.1, 0], [1, 0.8, 0.5, 0.34, 0.2, 0.14, 0.07, 0], [1.6, 1.4, 1, 0.7, 0.4, 0.3, 0.2, 1])
        case 12:
            return t([1, 2.0, 2.995, 4.1, 5.3, 0.5, 0, 0], [1, 0.62, 0.42, 0.1, 0.06, 0.12, 0, 0], [3.6, 2.6, 2.1, 0.7, 0.4, 2, 1, 1])
        case 13:
            return t(
                [1, 1.5, 1.99, 2.44, 2.89, 3.4, 0.6, 0], [1, 0.72, 0.42, 0.26, 0.16, 0.1, 0.45, 0], [2.4, 2.1, 1.4, 1, 0.8, 0.5, 0.35, 1])
        case 14:
            return t(
                [1, 1.004, 2.71, 2.72, 5.1, 5.13, 8.2, 11.6], [1, 0.8, 0.5, 0.42, 0.24, 0.2, 0.1, 0.05], [16, 15, 10, 9, 5, 5, 2.5, 1.5])
        case 15:
            return t(
                [1, 1.52, 2.32, 2.9, 3.46, 4.8, 6.1, 1.006], [1, 0.4, 0.55, 0.34, 0.3, 0.2, 0.12, 0.7], [5, 3, 2.8, 2, 1.6, 1, 0.7, 5])
        case 16:
            return t(
                [1, 2.76, 5.41, 8.9, 1.002, 13.2, 0, 0], [1, 0.75, 0.48, 0.25, 0.4, 0.12, 0, 0], [1.6, 0.9, 0.5, 0.3, 1.3, 0.2, 1, 1])
        case 17:
            return t([1, 2.32, 4.25, 6.63, 9.38, 1.003, 0, 0], [1, 0.42, 0.24, 0.13, 0.07, 0.5, 0, 0], [3.4, 1.8, 1, 0.6, 0.4, 3, 1, 1])
        case 18: return t([1, 2.7, 4.6, 7.1, 0, 0, 0, 0], [1, 0.42, 0.25, 0.12, 0, 0, 0, 0], [0.16, 0.09, 0.06, 0.03, 1, 1, 1, 1])
        default:
            return t(
                [0.5, 1, 1.18, 1.5, 2, 2.51, 2.66, 4.02], [0.65, 1, 0.75, 0.45, 0.7, 0.35, 0.3, 0.22], [14, 9, 8, 6, 5, 3, 2.6, 1.6])
        }
    }

    override func start(_ i: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {
        let base = i * ModalInstrument.banks
        let note = tuned(pitch)
        let f0 = 440 * exp2((note - 69) / 12)
        let m = Int(params[0])
        let hard = params[1]
        let bright = params[2]
        let ring = params[3]
        let strike = params[5]
        let det = params[6]
        let stiff = params[7]
        let width = params[9]
        let vel = max(0.02, velocity)
        let cap = ModalInstrument.banks * 8
        for b in 0..<ModalInstrument.banks {
            re[base + b] = .zero
            im[base + b] = .zero
            c[base + b] = .zero
            s[base + b] = .zero
            gl[base + b] = .zero
            gr[base + b] = .zero
        }
        var count = 0
        let keyPan = clampf((note - 62) / 60, -0.7, 0.7) * width

        @inline(__always) func add(_ f: Float, _ amp: Float, _ t60: Float, _ pan: Float, _ phase: Float) {
            guard count < cap, f < 18500, amp > 0.00002 else { return }
            let b = base + count / 8
            let k = count % 8
            let w = 2 * Float.pi * f / sr
            let d = exp(-6.91 / (max(0.01, t60) * sr))
            c[b][k] = cos(w) * d
            s[b][k] = sin(w) * d
            re[b][k] = cos(phase)
            im[b][k] = sin(phase)
            let p = clampf(pan, -1, 1)
            gl[b][k] = amp * sqrt(0.5 * (1 - p))
            gr[b][k] = amp * sqrt(0.5 * (1 + p))
            count += 1
        }

        var v = Voice()
        if m <= 2 {
            // Stiff strings, two or three per note, struck by a felt hammer.
            let x = Float(pitch)
            let B = stiff * (1e-4 * exp((x - 45) * 0.075) + 2.2e-4 * exp(-(x - 21) * 0.13)) * (m == 1 ? 1.7 : 1)
            let t0 = 15 * exp2(-(x - 21) / 21) * ring * (m == 0 ? 1 : m == 1 ? 0.62 : 0.72)
            // Louder strikes compress the felt: more treble, not just more level.
            let felt: Float = m == 2 ? 0.45 : m == 1 ? 1.15 : 1
            let fc = (420 + 5200 * pow(vel, 1.7) * (0.35 + 1.3 * hard)) * felt * exp2((x - 60) / 34) * (0.55 + 0.9 * bright)
            let nMax = min(110, Int(17500 / f0))
            var sum: Float = 0
            for n in 1...max(1, nMax) {
                let N = Float(n)
                let f = N * f0 * sqrt(1 + B * N * N)
                let comb = abs(sin(.pi * N * strike)) * 0.94 + 0.06
                // Soundboards radiate little below ~70 Hz, so the lowest fundamentals are quiet.
                let radiate = 1 / (1 + pow(70 / f, 2))
                let amp = comb * pow(N, -0.55) * exp(-pow(f / fc, 0.9)) * radiate * (0.85 + 0.3 * seed.unit())
                sum += amp * amp
                let loss = 6.91 / t0 + 0.75 * pow(f / 1000, 1.25) * (m == 2 ? 1.5 : 1)
                let slow = 6.91 / loss
                let pan = keyPan + seed.next() * 0.35 * width
                if n <= 26, pitch > 27 {
                    // Coupled strings: a fast initial decay, then a quieter, slightly detuned aftersound.
                    let cents = det * (0.5 + 0.9 * seed.unit()) * (m == 1 ? 2.6 : 1)
                    add(f, amp * 0.72, slow * 0.55, pan, 0)
                    add(f * exp2(cents / 1200), amp * 0.36, slow * 1.7, -pan * 0.6 + keyPan, 0.5)
                } else {
                    add(f, amp, slow, pan, 0)
                }
            }
            let norm = 0.30 / sqrt(max(sum, 1e-6)) * (1 - 0.25 * clampf((x - 72) / 36, 0, 1))
            for b in 0..<ModalInstrument.banks {
                gl[base + b] *= norm
                gr[base + b] *= norm
            }
            v.rampC = 1 - exp(-1 / ((0.0004 + 0.0022 * (1 - vel) * (1.4 - hard)) * sr))
            v.nEnv = 1
            v.nDec = exp(-1 / (0.018 * sr))
            v.nC = 0.05 + 0.2 * hard * vel
            v.nGain = params[8] * (0.05 + 0.10 * vel) * (m == 2 ? 1.8 : 1)
            v.knock.set(110 + x * 1.4, 2.2)
        } else {
            let t = exp2(-(note - 60) / 26) * ring
            let edge = (1.2 + 9 * (0.3 + hard) * (0.35 + 0.65 * vel)) * (0.5 + bright)
            for k in 0..<8 {
                guard let q = partial(m, k) else { continue }
                let soft = exp(-pow(q.ratio / edge, 1.4) * 0.9)
                let pan = keyPan + (k % 2 == 0 ? 0.18 : -0.18) * width * Float(k) / 3
                add(f0 * q.ratio, q.amp * soft, q.t60 * t, pan, 0)
                if det > 0.02, k < 3, m != 5, m != 18 {
                    add(f0 * q.ratio * exp2(det * (2 + Float(k)) / 1200), q.amp * soft * 0.4, q.t60 * t * 0.9, -pan, 0.4)
                }
            }
            for b in 0..<ModalInstrument.banks {
                gl[base + b] *= 0.26
                gr[base + b] *= 0.26
            }
            v.rampC = 1 - exp(-1 / ((0.0002 + 0.0018 * (1 - hard)) * sr))
            v.nEnv = 1
            v.nDec = exp(-1 / ((0.004 + 0.012 * (1 - hard)) * sr))
            v.nC = 0.08 + 0.7 * hard
            v.nGain = params[8] * 0.28 * vel
            v.knock.set(min(9000, f0 * 2.3), 1.1)
        }
        v.banks = (count + 7) / 8
        v.vel = 1 - params[13] + params[13] * pow(vel, 1.5)
        v.note = note
        v.noise = Noise(seed.s)
        _ = seed.next()
        vs[i] = v
    }
    override func release(_ i: Int) {
        // The top octave and a half of a piano has no dampers.
        if Int(params[0]) <= 2, vs[i].note >= 90 { return }
        vs[i].damp = exp(-6.9 / (params[4] * (1 + max(0, 48 - vs[i].note) * 0.02) * sr))
    }
    override func render(_ i: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        var v = vs[i]
        let base = i * ModalInstrument.banks
        let nb = v.banks
        let gain = v.vel * dbToGain(params[14])
        let damp = V(repeating: v.damp)
        let bending = abs(bend) > 0.001
        var cb = Float(1)
        var sb = Float(0)
        if bending {
            let w = 2 * Float.pi * 440 * exp2((v.note - 69) / 12) / sr * (exp2(bend / 6) - 1)
            cb = cos(w)
            sb = sin(w)
        }
        var e: Float = 0
        for k in 0..<n {
            var al = V.zero
            var ar = V.zero
            for b in base..<base + nb {
                let x = re[b]
                let y = im[b]
                var nr = x * c[b] - y * s[b]
                var ni = x * s[b] + y * c[b]
                if bending {
                    let t = nr * cb - ni * sb
                    ni = nr * sb + ni * cb
                    nr = t
                }
                nr *= damp
                ni *= damp
                re[b] = nr
                im[b] = ni
                al += ni * gl[b]
                ar += ni * gr[b]
            }
            v.ramp += (1 - v.ramp) * v.rampC
            var hl: Float = 0
            if v.nEnv > 0.0005 {
                v.nLp += (v.noise.next() - v.nLp) * v.nC
                hl = v.knock.tick(v.nLp * v.nEnv).lp * v.nGain
                v.nEnv *= v.nDec
            }
            let L = (al.sum() * v.ramp + hl) * gain
            let R = (ar.sum() * v.ramp + hl) * gain
            l[k] += L
            r[k] += R
            e = max(e, abs(L) + abs(R))
        }
        v.age += n
        v.energy = max(e, v.energy * 0.9)
        vs[i] = v
        return v.age < 2400 || v.energy > 0.00004
    }
    override func finish(_ l: Buf, _ r: Buf, _ n: Int) {
        // A small diffuse network stands in for the soundboard or resonating body.
        let amt = params[10]
        if amt > 0.001 {
            let fb = 0.55 + 0.33 * amt + (pedal ? 0.08 : 0)
            let wet = amt * 0.42
            for k in 0..<n {
                let a = board.0.at(1123)
                let b = board.1.at(1429)
                let c = board.2.at(1867)
                let d = board.3.at(2203)
                bz += (SIMD4(a, b, c, d) - bz) * 0.34
                let h = (bz.x + bz.y + bz.z + bz.w) * 0.5
                let inL = l[k] * 0.35
                let inR = r[k] * 0.35
                board.0.write(inL + (bz.x - h) * fb)
                board.1.write(inR + (bz.y - h) * fb)
                board.2.write(inL + (bz.z - h) * fb)
                board.3.write(inR + (bz.w - h) * fb)
                l[k] += (a + c) * wet
                r[k] += (b + d) * wet
            }
        }
        if params[12] > 0.001 {
            lfo += Float(n) / sr * params[11]
            lfo -= lfo.rounded(.down)
            let w = sinCycles(lfo, sine)
            let step = (sinCycles(lfo + params[11] * Float(n) / sr, sine) - w) / Float(n)
            for k in 0..<n {
                let x = (w + step * Float(k)) * params[12] * 0.45
                l[k] *= 1 - params[12] * 0.45 + x
                r[k] *= 1 - params[12] * 0.45 + x * 0.6
            }
        }
    }
}
