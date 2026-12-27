import Foundation

/// Plucked strings by digital waveguide: guitars, basses, harp, banjo, sitar, koto, clavinet, harpsichord.
final class StringInstrument: Instrument, @unchecked Sendable {
    static let bodies = ["None", "Steel guitar", "Nylon guitar", "Double bass", "Harp", "Banjo", "Electric pickup", "Harpsichord"]
    static let specs: [ParamSpec] = [
        ParamSpec("pick", "Pluck position", 0.02, 0.5, 0.18, .linear, "%", group: "Pluck"),
        ParamSpec("bright", "Brightness", 0, 1, 0.6, .linear, "%", group: "Pluck"),
        ParamSpec("noise", "Pick noise", 0, 1, 0.25, .linear, "%", group: "Pluck"),
        ParamSpec("soft", "Softness", 0, 1, 0.1, .linear, "%", group: "Pluck"),
        ParamSpec("decay", "Ring time", 0.1, 20, 5, .log, "s", group: "String"),
        ParamSpec("damp", "Treble damping", 0, 1, 0.35, .linear, "%", group: "String"),
        ParamSpec("mute", "Palm mute", 0, 1, 0, .linear, "%", group: "String"),
        ParamSpec("stiff", "Stiffness", 0, 1, 0.1, .linear, "%", group: "String"),
        ParamSpec("double", "Second string", 0, 1, 0, .linear, "%", group: "String"),
        ParamSpec("doubleTune", "Second tuning", 0, 12, 0.06, .linear, "st", group: "String"),
        ParamSpec("buzz", "Buzz", 0, 1, 0, .linear, "%", group: "String"),
        ParamSpec("release", "Release", 0.02, 3, 0.12, .log, "s", group: "String"),
        .pick("body", "Body", bodies, 1, group: "Body"), ParamSpec("bodyMix", "Body amount", 0, 1, 0.5, .linear, "%", group: "Body"),
        ParamSpec("vibRate", "Vibrato rate", 1, 10, 5.2, .linear, "Hz", group: "Movement"),
        ParamSpec("vib", "Vibrato", 0, 1, 0, .linear, "st", group: "Movement"),
        .flag("mono", "Mono", group: "Playing"), ParamSpec("glide", "Slide", 0, 0.5, 0.03, .linear, "s", group: "Playing"),
        ParamSpec("velocity", "Velocity to loudness", 0, 1, 0.7, .linear, "%", group: "Playing"),
        ParamSpec("level", "Level", -24, 12, 0, .linear, "dB", group: "Playing"),
    ]
    static let size = 4096, poly = 20
    struct Str {
        var w = 0, lp: Float = 0, ap1: Float = 0, ap2: Float = 0, dc: Float = 0, dcx: Float = 0
    }
    struct Voice {
        var a = Str(), b = Str(), note: Float = 60, target: Float = 60, vel: Float = 1, released = false
        var lfo: Float = 0, fade: Float = 0, energy: Float = 1, age = 0, pan: Float = 0, noise = Noise(), nEnv: Float = 0
        /// What it last put out, and what's left of the note it took over from.
        var last = SIMD2<Float>(), rest = SIMD2<Float>()
    }
    private let vs: UnsafeMutablePointer<Voice>, lines: Buf, sine = Wavetable.sine, scratch = allocate(4096)
    private var seed = Noise(4242)
    private var bqp: UnsafeMutablePointer<Biquad>, lastBody = -1
    init() {
        vs = .allocate(capacity: Self.poly)
        vs.initialize(repeating: Voice(), count: Self.poly)
        lines = allocate(Self.poly * Self.size * 2)
        bqp = .allocate(capacity: 8)
        bqp.initialize(repeating: Biquad(), count: 8)
        super.init(specs: Self.specs, voices: Self.poly)
    }
    deinit {
        vs.deallocate()
        lines.deallocate()
        scratch.deallocate()
        bqp.deallocate()
    }
    override var isMono: Bool { params[16] > 0.5 }

    override func start(_ i: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {
        if tied, reuse, vs[i].energy > 0.001 {
            vs[i].target = tuned(pitch)
            vs[i].released = false
            return
        }
        let keep = isMono && reuse && params[17] > 0.001
        let old = vs[i].note
        let last = vs[i].last
        vs[i] = Voice()
        vs[i].rest = last
        vs[i].note = keep ? old : tuned(pitch)
        vs[i].target = tuned(pitch)
        vs[i].vel = velocity
        vs[i].pan = clampf((Float(pitch) - 55) / 70, -0.3, 0.3)
        vs[i].noise = Noise(seed.s)
        _ = seed.next()
        vs[i].nEnv = 1
        excite(i, 0, tuned(pitch), velocity)
        if params[8] > 0.001 { excite(i, 1, tuned(pitch) + params[9], velocity) }
    }
    /// Fills the string with a plucked shape: low-passed noise and displacement, combed by where it was plucked.
    private func excite(_ i: Int, _ which: Int, _ note: Float, _ vel: Float) {
        let line = lines + (i * 2 + which) * Self.size
        let n = min(Self.size - 8, max(8, Int(sr / (440 * exp2((note - 69) / 12)))))
        line.update(repeating: 0, count: Self.size)
        let bright = clampf(params[1] * (0.45 + 0.65 * vel), 0.02, 1)
        let c = pow(bright, 1.8) * 0.95 + 0.02
        var lp: Float = 0
        var lp2: Float = 0
        var mean: Float = 0
        for k in 0..<n {
            // Triangle displacement gives the body, noise the attack texture.
            let x = Float(k) / Float(n)
            let pk = params[0]
            let tri = x < pk ? x / pk : (1 - x) / (1 - pk)
            let e = seed.next() * (0.35 + 0.65 * params[2]) + (tri - 0.5) * 1.1
            lp += (e - lp) * c
            lp2 += (lp - lp2) * (1 - params[3] * 0.93)
            scratch[k] = lp2
            mean += lp2
        }
        mean /= Float(n)
        let d = max(1, Int(Float(n) * params[0]))
        var peak: Float = 0
        for k in 0..<n {
            let y = (scratch[k] - mean) - (scratch[(k + n - d) % n] - mean) * 0.9
            line[k] = y
            peak = max(peak, abs(y))
        }
        var e: Float = 0
        for k in 0..<n { e += line[k] * line[k] }
        let g = 0.42 / max(0.05, sqrt(e / Float(n)))
        for k in 0..<n { line[k] *= g }
        if which == 0 { vs[i].a.w = n } else { vs[i].b.w = n }
    }
    override func release(_ i: Int) { vs[i].released = true }

    @inline(__always) private func tick(_ st: inout Str, _ line: Buf, _ delay: Float, _ d: Float, _ g: Float, _ ap: Float, _ buzz: Float)
        -> Float
    {
        let mask = Self.size - 1
        let di = Int(delay)
        let f = delay - Float(di)
        @inline(__always) func at(_ k: Int) -> Float { line[(st.w &- k) & mask] }
        let y0 = at(di - 1)
        let y1 = at(di)
        let y2 = at(di + 1)
        let y3 = at(di + 2)
        let c1 = 0.5 * (y2 - y0)
        let c2 = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3
        let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
        var x = ((c3 * f + c2) * f + c1) * f + y1
        let out = x
        st.lp += (x - st.lp) * (1 - d)
        x = st.lp
        // Two allpasses stretch the upper partials like a real, stiff string.
        let a = -ap * x + st.ap1
        st.ap1 = x + ap * a
        let b = -ap * a + st.ap2
        st.ap2 = a + ap * b
        x = b * g
        if buzz > 0 {
            let lim = 0.5 - 0.42 * buzz
            if x > lim { x = lim + (x - lim) * 0.35 }
        }
        line[st.w & mask] = x
        st.w &+= 1
        return out
    }
    override func render(_ i: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        var v = vs[i]
        let gain = dbToGain(params[19]) * 0.5 * (1 - params[18] + params[18] * v.vel * v.vel)
        let gl = gain * (1 - v.pan)
        let gr = gain * (1 + v.pan)
        let mute = params[6]
        let ap = params[7] * 0.55
        let buzz = params[10]
        let lineA = lines + i * 2 * Self.size
        let lineB = lineA + Self.size
        let dbl = params[8]
        let nz = params[2] * 0.12 * v.vel
        var done = 0
        var e: Float = 0
        while done < n {
            let m = min(32, n - done)
            let dt = Float(m) / sr
            if params[17] > 0.001 { v.note += (v.target - v.note) * (1 - exp(-dt * 4 / params[17])) } else { v.note = v.target }
            v.lfo += dt * params[14]
            v.lfo -= v.lfo.rounded(.down)
            v.fade = min(1, v.fade + dt * 2.5)
            let note = v.note + bend * 2 + sinCycles(v.lfo, sine) * (params[15] + mod * 0.4) * v.fade
            let hz = 440 * exp2((note - 69) / 12)
            let t = v.released ? min(params[11], params[4]) : params[4] * exp2(-(note - 52) / 30) * (1 - mute * 0.93)
            let d = clampf(0.02 + params[5] * 0.5 + mute * 0.35 + (v.released ? 0.12 : 0), 0, 0.93)
            // Loop filter loss at the fundamental is compensated so ring time stays what the knob says.
            let w = 2 * Float.pi * hz / sr
            let mag = (1 - d) / sqrt(1 + d * d - 2 * d * cos(w))
            let g = min(0.99995, exp(-6.91 / (t * hz)) / max(mag, 0.5))
            let phase = atan2(d * sin(w), 1 - d * cos(w)) / w
            let apd = 2 * allpassDelay(ap, w)
            let period = sr / hz
            let da = clampf(period - phase - apd, 2, Float(Self.size - 8))
            let pb = sr / (hz * exp2(params[9] / 12))
            let db = clampf(pb - phase - apd, 2, Float(Self.size - 8))
            for k in 0..<m {
                var s = tick(&v.a, lineA, da, d, g, ap, buzz)
                if dbl > 0.001 { s = s * (1 - dbl * 0.35) + tick(&v.b, lineB, db, d, g, ap, buzz) * dbl * 0.7 }
                v.nEnv *= 0.9965
                s += v.noise.next() * v.nEnv * nz
                e = max(e, abs(s))
                let o = SIMD2(s * gl, s * gr) + v.rest
                l[done + k] += o.x
                r[done + k] += o.y
                v.last = o
                v.rest *= 0.99
            }
            done += m
        }
        v.age += n
        v.energy = max(e, v.energy * 0.95)
        let on = v.age < 2400 || v.energy > 0.00015
        if !on { v.last = .zero }
        vs[i] = v
        return on
    }
    /// Phase delay in samples of a first-order allpass (−a + z⁻¹)/(1 − a z⁻¹) at angular frequency `w`.
    @inline(__always) private func allpassDelay(_ a: Float, _ w: Float) -> Float {
        if a < 0.0005 { return 1 }
        return (w + 2 * atan2(a * sin(w), 1 - a * cos(w))) / w
    }
    override func finish(_ l: Buf, _ r: Buf, _ n: Int) {
        let body = Int(params[12])
        let mix = params[13]
        if body != lastBody {
            lastBody = body
            @inline(__always) func set(
                _ a: (Float, Float, Float), _ b: (Float, Float, Float), _ c: (Float, Float, Float), _ d: (Float, Float, Float)
            ) {
                for ch in 0..<2 {
                    let w: Float = ch == 0 ? 1 : 1.02
                    bqp[ch * 4].set(.peak, a.0 * w, a.1, a.2)
                    bqp[ch * 4 + 1].set(.peak, b.0 * w, b.1, b.2)
                    bqp[ch * 4 + 2].set(.peak, c.0 * w, c.1, c.2)
                    bqp[ch * 4 + 3].set(.peak, d.0 * w, d.1, d.2)
                }
            }
            switch body {
            case 1: set((105, 2.5, 7), (205, 3, 6), (420, 2, 3), (2800, 0.8, 3))
            case 2: set((98, 2.5, 7), (190, 3, 6), (380, 2, 3), (3500, 0.7, -5))
            case 3: set((62, 2, 5), (110, 2.5, 6), (240, 2, 3), (2200, 0.6, -5))
            case 4: set((180, 1.2, 4), (340, 2, 3), (900, 1.5, 2), (4000, 0.7, 2))
            case 5: set((260, 1.5, 6), (560, 3, 9), (1100, 2, 7), (150, 1, -9))
            case 6: set((130, 0.8, 2), (700, 0.9, -3), (2900, 1.2, 6), (6500, 0.7, -8))
            case 7: set((220, 1.5, 3), (900, 1.5, -2), (3800, 1, 5), (7500, 0.8, 4))
            default: set((100, 1, 0), (200, 1, 0), (400, 1, 0), (800, 1, 0))
            }
        }
        guard body > 0, mix > 0.001 else { return }
        for k in 0..<n {
            var a = l[k]
            var b = r[k]
            a = bqp[3].tick(bqp[2].tick(bqp[1].tick(bqp[0].tick(a))))
            b = bqp[7].tick(bqp[6].tick(bqp[5].tick(bqp[4].tick(b))))
            l[k] += (a - l[k]) * mix * 1.2
            r[k] += (b - r[k]) * mix * 1.2
        }
    }
}
