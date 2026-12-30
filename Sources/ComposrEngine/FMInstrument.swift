import Foundation

/// Four-operator FM: electric pianos, bells, metallic basses, glassy pads.
final class FMInstrument: Instrument, @unchecked Sendable {
    static let algorithms = ["4→3→2→1", "(3+4)→2→1", "4→3→1, 2→1", "2→1, 4→3", "4→1, 2, 3", "4→3, 2, 1", "All sound", "3→2→1, 4"]
    static let opFields = 8, base = 8
    static let specs: [ParamSpec] = {
        var o: [ParamSpec] = [
            .pick("algo", "Routing", algorithms, 3, group: "Voice"),
            ParamSpec("feedback", "Feedback", 0, 1, 0, .linear, "%", group: "Voice"),
            ParamSpec("bright", "Brightness", 0, 2, 1, .linear, "%", group: "Voice"),
            ParamSpec("tremRate", "Tremolo rate", 0.1, 20, 5, .log, "Hz", group: "Movement"),
            ParamSpec("trem", "Tremolo", 0, 1, 0, .linear, "%", group: "Movement"),
            ParamSpec("autopan", "Stereo tremolo", 0, 1, 0, .linear, "%", group: "Movement"),
            ParamSpec("vib", "Vibrato", 0, 1, 0, .linear, "st", group: "Movement"),
            ParamSpec("level", "Level", -24, 12, 0, .linear, "dB", group: "Voice"),
        ]
        for i in 1...4 {
            let g = "Operator \(i)"
            o += [
                ParamSpec("ratio\(i)", "Ratio", 0.25, 20, 1, .linear, "×", group: g),
                ParamSpec("fine\(i)", "Detune", -30, 30, 0, .linear, "ct", group: g),
                ParamSpec("lev\(i)", "Level", 0, 1, i == 1 ? 1 : 0, .linear, "%", group: g),
                ParamSpec("att\(i)", "Attack", 0.0005, 4, 0.001, .log, "s", group: g),
                ParamSpec("dec\(i)", "Decay", 0.01, 15, 2, .log, "s", group: g),
                ParamSpec("sus\(i)", "Sustain", 0, 1, 0, .linear, "%", group: g),
                ParamSpec("rel\(i)", "Release", 0.01, 8, 0.3, .log, "s", group: g),
                ParamSpec("vel\(i)", "Velocity", 0, 1, 0.5, .linear, "%", group: g),
            ]
        }
        // Brings the fourth operator in where it's off, so there's something to growl. Behind the others, whose places are counted.
        o.append(ParamSpec("growl", "Growl", 0, 1, 0, .linear, "%", group: "Voice"))
        return o
    }()
    struct Voice {
        var e = (Env(), Env(), Env(), Env()), ph = SIMD4<Float>(repeating: 0), note: Float = 60, vel: Float = 1, fb: Float = 0,
            lfo: Float = 0
    }
    private let vs: UnsafeMutablePointer<Voice>, sine = Wavetable.sine
    init() {
        vs = .allocate(capacity: 24)
        vs.initialize(repeating: Voice(), count: 24)
        super.init(specs: FMInstrument.specs, voices: 24)
    }
    deinit { vs.deallocate() }

    override func start(_ i: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {
        vs[i] = Voice()
        vs[i].note = tuned(pitch)
        vs[i].vel = velocity
        vs[i].e.0.start()
        vs[i].e.1.start()
        vs[i].e.2.start()
        vs[i].e.3.start()
    }
    override func release(_ i: Int) {
        vs[i].e.0.release()
        vs[i].e.1.release()
        vs[i].e.2.release()
        vs[i].e.3.release()
    }
    @inline(__always) private func op(_ i: Int, _ f: Int) -> Float { params[FMInstrument.base + i * FMInstrument.opFields + f] }

    /// Bit masks: which operators modulate each operator, and which are heard.
    @inline(__always) private static func routing(_ a: Int) -> (m1: SIMD4<Float>, m2: SIMD4<Float>, m3: SIMD4<Float>, out: SIMD4<Float>) {
        switch a {
        case 0: ([0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1], [1, 0, 0, 0])
        case 1: ([0, 1, 0, 0], [0, 0, 1, 1], [0, 0, 0, 0], [1, 0, 0, 0])
        case 2: ([0, 1, 1, 0], [0, 0, 0, 0], [0, 0, 0, 1], [1, 0, 0, 0])
        case 3: ([0, 1, 0, 0], [0, 0, 0, 0], [0, 0, 0, 1], [1, 0, 1, 0])
        case 4: ([0, 0, 0, 1], [0, 0, 0, 1], [0, 0, 0, 1], [1, 1, 1, 0])
        case 5: ([0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 1], [1, 1, 1, 0])
        case 6: ([0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0], [1, 1, 1, 1])
        default: ([0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 0], [1, 0, 0, 1])
        }
    }
    override func render(_ i: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        var v = vs[i]
        let rt = FMInstrument.routing(Int(params[0]))
        let growl = params[FMInstrument.base + 4 * FMInstrument.opFields]
        let feedback = max(params[1], growl * 0.8) * 0.35
        let bright = params[2]
        v.e.0.set(op(0, 3), op(0, 4), op(0, 5), op(0, 6))
        v.e.1.set(op(1, 3), op(1, 4), op(1, 5), op(1, 6))
        v.e.2.set(op(2, 3), op(2, 4), op(2, 5), op(2, 6))
        v.e.3.set(op(3, 3), op(3, 4), op(3, 5), op(3, 6))
        v.lfo += Float(n) / sr * params[3]
        v.lfo -= v.lfo.rounded(.down)
        let w = sinCycles(v.lfo, sine)
        let hz = 440 * exp2((v.note + bend * 2 + w * (params[6] + mod * 0.4) - 69) / 12)
        var inc = SIMD4<Float>()
        var lev = SIMD4<Float>()
        var depth = SIMD4<Float>()
        for k in 0..<4 {
            inc[k] = min(0.48, hz * op(k, 0) * exp2(op(k, 1) / 1200) / sr)
            let vs = op(k, 7)
            let g = min(1, op(k, 2) + (k == 3 ? growl * 0.8 : 0)) * (1 - vs + vs * v.vel)
            // High modulators on high notes would fold over; ease them off instead.
            lev[k] = rt.out[k] > 0 ? g : 0
            depth[k] = rt.out[k] > 0 ? 0 : g * g * 1.6 * bright * min(1, 0.32 / max(0.02, inc[k]))
        }
        let carriers = rt.out.sum()
        let gain = dbToGain(params[7]) * 0.32 / sqrt(max(1, carriers))
        let t1 = params[4] * 0.5
        let pan = w * params[5] * 0.7
        let gl = gain * (1 - t1 * (1 + w)) * (1 - pan)
        let gr = gain * (1 - t1 * (1 + w)) * (1 + pan)
        for k in 0..<n {
            let e = SIMD4<Float>(v.e.0.tick(), v.e.1.tick(), v.e.2.tick(), v.e.3.tick())
            let o4 = sinCycles(v.ph[3] + v.fb * feedback, sine)
            v.fb = (v.fb + o4) * 0.5
            var m = SIMD4<Float>(0, 0, 0, o4) * e * depth
            let o3 = sinCycles(v.ph[2] + (rt.m3 * m).sum(), sine)
            m[2] = o3 * e[2] * depth[2]
            let o2 = sinCycles(v.ph[1] + (rt.m2 * m).sum(), sine)
            m[1] = o2 * e[1] * depth[1]
            let o1 = sinCycles(v.ph[0] + (rt.m1 * m).sum(), sine)
            let s = (SIMD4<Float>(o1, o2, o3, o4) * e * lev).sum()
            l[k] += s * gl
            r[k] += s * gr
            v.ph += inc
            v.ph -= v.ph.rounded(.down)
        }
        vs[i] = v
        // Alive while any audible operator still has an envelope running.
        func live(_ e: Env, _ k: Int) -> Bool {
            rt.out[k] > 0 && lev[k] > 0 && e.stage != .off && !(e.stage == .decay && e.level < 0.00003)
        }
        return live(v.e.0, 0) || live(v.e.1, 1) || live(v.e.2, 2) || live(v.e.3, 3)
    }
}
