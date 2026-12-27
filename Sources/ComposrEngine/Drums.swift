import ComposrCore
import Foundation

/// How to build one drum hit from scratch. Rendered once, off the audio thread.
public struct DrumHit: Sendable, Hashable {
    public enum Model: String, Sendable, CaseIterable {
        case kick808, kick909, kickAcoustic, kickHard, kickSoft, snareAcoustic, snare808, snare909, snareTrap, snareBrush, rim, clap,
            fingerSnap
        case hatMetal, hatAcoustic, hatPedal, ride, crash, splash, tom808, tomAcoustic, cowbell, conga, bongo, shaker, tambourine, clave,
            triangle, woodblock, guiro, timbale
        case cajonLow, cajonSlap, tabla, taiko, blip, zap, riser, impact, reverseCymbal, vinyl
    }
    var model: Model, tune: Double, decay: Double, tone: Double, snap: Double, drive: Double, level: Double, pan: Double, choke: Int
    init(
        _ m: Model, tune: Double = 0, decay: Double = 1, tone: Double = 0.5, snap: Double = 0.5, drive: Double = 0, level: Double = 0,
        pan: Double = 0, choke: Int = 0
    ) {
        model = m
        self.tune = tune
        self.decay = decay
        self.tone = tone
        self.snap = snap
        self.drive = drive
        self.level = level
        self.pan = pan
        self.choke = choke
    }
}

enum DrumSynth {
    struct Stereo { var l: [Float], r: [Float] }

    static func render(_ h: DrumHit, seed: UInt32) -> Stereo {
        let fs = engineRate
        let tn = pow(2, h.tune / 12)
        let dk = h.decay
        var nz = Noise(seed &* 2_654_435_761 &+ 99)
        for _ in 0..<8 { _ = nz.next() }
        func noise() -> Double { Double(nz.next()) }
        func rnd(_ a: Double, _ b: Double) -> Double { a + (b - a) * Double(nz.unit()) }
        func buf(_ s: Double) -> Stereo {
            let n = Int(s * fs)
            return Stereo(l: .init(repeating: 0, count: n), r: .init(repeating: 0, count: n))
        }
        /// Adds a mono function of time to both channels.
        func add(_ b: inout Stereo, _ g: Double = 1, pan: Double = 0, from: Double = 0, _ f: (Double) -> Double) {
            let gl = Float(g * min(1, 1 - pan))
            let gr = Float(g * min(1, 1 + pan))
            let s0 = Int(from * fs)
            guard s0 < b.l.count else { return }
            for i in s0..<b.l.count {
                let y = Float(f(Double(i - s0) / fs))
                b.l[i] += y * gl
                b.r[i] += y * gr
            }
        }
        /// A sine whose pitch falls from `hi` to `lo`.
        func drop(_ lo: Double, _ hi: Double, _ tau: Double, _ amp: @escaping (Double) -> Double) -> (Double) -> Double {
            { t in sin(2 * .pi * (lo * t + (hi - lo) * tau * (1 - exp(-t / tau)))) * amp(t) }
        }
        func ex(_ tau: Double) -> (Double) -> Double { { exp(-$0 / tau) } }
        /// Filtered noise; `hp`/`lp` in Hz.
        func hiss(_ hp: Double, _ lp: Double, _ amp: @escaping (Double) -> Double, q: Double = 0.7) -> (Double) -> Double {
            var a = SVF()
            var b = SVF()
            var own = Noise(UInt32(truncatingIfNeeded: Int(nz.unit() * 4e9)))
            a.set(Float(hp), Float(q))
            b.set(Float(lp), 0.7)
            return { t in Double(b.tick(a.tick(own.next()).hp).lp) * amp(t) }
        }
        func band(_ hz: Double, _ q: Double, _ amp: @escaping (Double) -> Double) -> (Double) -> Double {
            var a = SVF()
            var own = Noise(UInt32(truncatingIfNeeded: Int(nz.unit() * 4e9)))
            a.set(Float(hz), Float(q))
            return { t in Double(a.tick(own.next()).bp) / q * amp(t) * 2 }
        }
        /// Dense inharmonic modes: cymbal and hat metal.
        func metal(_ b: inout Stereo, _ g: Double, count: Int, lo: Double, hi: Double, tau: Double, tilt: Double) {
            for _ in 0..<count {
                let u = rnd(0, 1)
                let f = lo * pow(hi / lo, u) * tn
                let amp = pow(u + 0.1, tilt) * rnd(0.4, 1)
                let d = tau * dk * rnd(0.5, 1.3) * (1.25 - 0.7 * u)
                let w = 2 * Double.pi * f / fs
                let k = exp(-1 / (d * fs))
                let pan = rnd(-0.6, 0.6)
                let ph = rnd(0, 6.28)
                guard f < 20000 else { continue }
                var x = cos(ph)
                var y = sin(ph)
                let c = cos(w) * k
                let s = sin(w) * k
                let gl = g * amp * (1 - pan) / sqrt(Double(count))
                let gr = g * amp * (1 + pan) / sqrt(Double(count))
                for i in b.l.indices {
                    let nx = x * c - y * s
                    y = x * s + y * c
                    x = nx
                    b.l[i] += Float(y * gl)
                    b.r[i] += Float(y * gr)
                }
            }
        }
        func squares(_ b: inout Stereo, _ g: Double, _ base: Double, hp: Double, _ amp: @escaping (Double) -> Double) {
            let rs = [2.0, 3.0, 4.16, 5.43, 6.79, 8.21]
            var f1 = SVF()
            var f2 = SVF()
            var top = SVF()
            f1.set(Float(hp), 0.9)
            f2.set(Float(hp * 1.05), 0.8)
            top.set(Float(9000 + 3500 * h.tone), 0.6)
            let ph = rs.map { _ in rnd(0, 1) }
            add(&b, g) { t in
                var s = 0.0
                for (i, r) in rs.enumerated() {
                    let p = (t * base * r * tn + ph[i]).truncatingRemainder(dividingBy: 1)
                    s += p < 0.5 ? 1 : -1
                }
                return Double(top.tick(f2.tick(f1.tick(Float(s / 6)).hp).hp).lp) * amp(t)
            }
        }
        var b: Stereo
        switch h.model {
        case .kick808:
            b = buf(0.35 + 1.6 * dk)
            add(&b, 1, drop(48 * tn, 48 * tn * (2.2 + 3 * h.snap), 0.018, { exp(-$0 / (0.42 * dk)) * min(1, $0 / 0.0006) }))
            add(&b, 0.35 * h.snap, hiss(900, 6000, ex(0.0035)))
        case .kick909:
            b = buf(0.3 + 0.55 * dk)
            add(&b, 1, drop(50 * tn, 50 * tn * (4 + 4 * h.snap), 0.026, { exp(-$0 / (0.16 * dk)) * min(1, $0 / 0.0004) }))
            add(&b, 0.32 * h.snap, hiss(1500, 9000, ex(0.006)))
            add(&b, 0.25 * h.tone, drop(100 * tn, 900, 0.008, ex(0.03)))
        case .kickHard:
            b = buf(0.3 + 0.5 * dk)
            add(&b, 1, drop(47 * tn, 620 * tn, 0.021, { exp(-$0 / (0.17 * dk)) }))
            add(&b, 0.5 * h.snap, drop(1200, 4200, 0.004, ex(0.006)))
            add(&b, 0.3 * h.snap, hiss(2500, 12000, ex(0.004)))
        case .kickAcoustic, .kickSoft:
            let soft = h.model == .kickSoft
            b = buf(0.7 * max(0.6, dk))
            add(&b, 0.95, drop(58 * tn, 104 * tn, 0.028, { exp(-$0 / (0.13 * dk)) * min(1, $0 / 0.0012) }))
            add(&b, 0.28, drop(97 * tn, 128 * tn, 0.03, ex(0.075 * dk)))
            add(&b, 0.13, drop(171 * tn, 200 * tn, 0.02, ex(0.05 * dk)))
            add(&b, (soft ? 0.12 : 0.5) * h.snap, band(soft ? 1400 : 3400, 1.1, ex(0.006)))
            add(&b, (soft ? 0.1 : 0.3) * h.snap, drop(700, 1500, 0.004, ex(0.008)))
            add(&b, 0.09 + 0.1 * h.tone, hiss(60, 900, ex(0.05 * dk)))
        case .snareAcoustic:
            b = buf(0.55 * max(0.6, dk))
            for (f, a, d) in [(186.0, 0.4, 0.06), (281, 0.24, 0.045), (331, 0.26, 0.05), (422, 0.15, 0.035), (572, 0.13, 0.025)] {
                add(&b, a, drop(f * tn, f * tn * 1.22, 0.012, ex(d * dk)))
            }
            // Wires respond a moment after the head and outlast it.
            add(
                &b, 0.55 + 0.35 * h.tone, pan: -0.12,
                hiss(1700, 11000, { (1 - exp(-$0 / 0.0012)) * (0.85 * exp(-$0 / (0.036 * dk)) + 0.32 * exp(-$0 / (0.085 * dk))) }))
            add(&b, 0.35, pan: 0.15, band(4800, 0.9, ex(0.085 * dk)))
            add(&b, 0.6 * h.snap, band(2600, 0.7, ex(0.004)))
        case .snare808:
            b = buf(0.4 * max(0.6, dk))
            add(&b, 0.42, drop(178 * tn, 240 * tn, 0.01, ex(0.06 * dk)))
            add(&b, 0.3, drop(331 * tn, 400 * tn, 0.01, ex(0.035 * dk)))
            add(&b, 0.75 * (0.4 + h.snap), hiss(1500, 10000, ex(0.05 * dk)))
        case .snare909:
            b = buf(0.45 * max(0.6, dk))
            add(&b, 0.5, drop(186 * tn, 380 * tn, 0.013, ex(0.055 * dk)))
            add(&b, 0.3, drop(334 * tn, 560 * tn, 0.01, ex(0.035 * dk)))
            add(&b, 0.85, hiss(1100, 11000, ex(0.055 * dk)))
            add(&b, 0.5 * h.snap, hiss(3500, 14000, ex(0.012)))
        case .snareTrap:
            b = buf(0.4 * max(0.6, dk))
            add(&b, 0.4, drop(208 * tn, 450 * tn, 0.008, ex(0.03 * dk)))
            add(&b, 0.16, drop(415 * tn, 700 * tn, 0.006, ex(0.018 * dk)))
            add(&b, 0.85, pan: -0.08, hiss(1500, 11000, { 0.85 * exp(-$0 / (0.02 * dk)) + 0.3 * exp(-$0 / (0.055 * dk)) }))
            add(&b, 0.35, pan: 0.12, band(2300, 0.8, ex(0.022 * dk)))
            add(&b, 0.8 * h.snap, band(3600, 0.8, ex(0.005)))
        case .snareBrush:
            b = buf(0.5 * max(0.6, dk))
            add(&b, 0.6, hiss(900, 7500, { (1 - exp(-$0 / 0.006)) * exp(-$0 / (0.09 * dk)) }))
            add(&b, 0.16, drop(190 * tn, 210 * tn, 0.01, ex(0.05)))
        case .rim:
            b = buf(0.18)
            for (f, a, d) in [(485.0, 0.42, 0.016), (1720, 0.7, 0.017), (2450, 0.4, 0.012), (3900, 0.24, 0.008)] {
                add(&b, a, drop(f * tn, f * tn, 1, ex(d * dk)))
            }
            add(&b, 0.4, hiss(2000, 10000, { exp(-$0 / 0.002) + 0.12 * exp(-$0 / 0.02) }))
        case .clap:
            b = buf(0.5 * max(0.7, dk))
            for (k, at) in [0.0, 0.0095, 0.0185, 0.0275].enumerated() {
                let last = k == 3
                let p = [-0.4, 0.3, -0.2, 0.1][k]
                add(
                    &b, last ? 1 : 0.75, pan: p, from: max(0, at + (k > 0 ? rnd(-0.0015, 0.0015) : 0)),
                    band(1150 * tn, 1.3, last ? { 0.82 * exp(-$0 / (0.032 * dk)) + 0.18 * exp(-$0 / (0.09 * dk)) } : ex(0.0045)))
                add(
                    &b, (last ? 0.35 : 0.3) * (0.5 + h.tone), pan: -p, from: at,
                    hiss(2200, 7000 + 5000 * h.tone, last ? ex(0.03 * dk) : ex(0.004)))
            }
        case .fingerSnap:
            b = buf(0.25)
            add(&b, 0.9, band(2300 * tn, 3, ex(0.016 * dk)))
            add(&b, 0.5, from: 0.009, band(1500 * tn, 2, ex(0.028 * dk)))
            add(&b, 0.3, hiss(4000, 12000, ex(0.004)))
        case .hatMetal:
            b = buf(0.06 + 0.9 * dk)
            squares(&b, 1.9, 42, hp: 5600, ex(0.04 * dk))
            add(&b, 0.3, hiss(6500, 12500, ex(0.026 * dk)))
            add(&b, 0.3 * h.snap, hiss(3500, 11000, ex(0.0022)))
        case .hatAcoustic:
            b = buf(0.08 + 0.75 * dk)
            metal(&b, 1.0, count: 46, lo: 3000, hi: 13500, tau: 0.042, tilt: 0.5)
            add(&b, 0.5, pan: 0.1, hiss(7000, 16000, { 0.8 * exp(-$0 / (0.018 * dk)) + 0.3 * exp(-$0 / (0.06 * dk)) }))
            add(&b, 0.35 * h.snap, band(5200, 0.8, ex(0.003)))
        case .hatPedal:
            b = buf(0.2)
            metal(&b, 0.7, count: 30, lo: 2300, hi: 12000, tau: 0.02, tilt: 0.4)
            add(&b, 0.4, hiss(3000, 11000, { (1 - exp(-$0 / 0.002)) * exp(-$0 / 0.018) }))
        case .ride:
            b = buf(2.6 * dk)
            metal(&b, 0.8, count: 70, lo: 420, hi: 13500, tau: 0.75, tilt: 0.15)
            for f in [3150.0, 4480, 5290] { add(&b, 0.14, drop(f * tn, f * tn, 1, ex(0.16))) }
            add(&b, 0.3 * h.snap, hiss(5000, 14000, ex(0.012)))
        case .crash, .splash:
            let s = h.model == .splash ? 0.42 : 1.0
            b = buf(3.2 * dk * s)
            metal(&b, 0.9, count: 95, lo: h.model == .splash ? 900 : 620, hi: 15500, tau: 0.62 * s, tilt: 0.55)
            // Energy cascades into the high partials just after the strike.
            add(&b, 0.55, pan: 0.2, hiss(3500, 15500, { (1 - exp(-$0 / 0.004)) * exp(-$0 / (0.42 * dk * s)) }))
            add(&b, 0.5, pan: -0.2, hiss(2200, 15000, { (1 - exp(-$0 / 0.003)) * exp(-$0 / (0.3 * dk * s)) }))
        case .reverseCymbal:
            var f = render(DrumHit(.crash, tune: h.tune, decay: 0.6 * dk), seed: seed)
            let n = f.l.count
            f.l.reverse()
            f.r.reverse()
            for i in 0..<n {
                let e = Float(pow(Double(i) / Double(n), 1.6))
                f.l[i] *= e * 1.6
                f.r[i] *= e * 1.6
            }
            b = f
        case .tom808:
            b = buf(0.8 * max(0.6, dk))
            add(&b, 0.95, drop(110 * tn, 165 * tn, 0.04, ex(0.17 * dk)))
            add(&b, 0.12, hiss(500, 4000, ex(0.02)))
        case .tomAcoustic:
            b = buf(1.1 * max(0.6, dk))
            for (r, a, d) in [(1.0, 0.8, 0.2), (1.56, 0.36, 0.12), (2.12, 0.2, 0.08), (2.64, 0.12, 0.05)] {
                add(&b, a, drop(104 * r * tn, 126 * r * tn, 0.03, ex(d * dk)))
            }
            add(&b, 0.45 * h.snap, band(2100, 0.8, ex(0.007)))
            add(&b, 0.07, hiss(200, 2500, ex(0.06)))
        case .cowbell:
            b = buf(0.6 * dk)
            var f = SVF()
            f.set(Float(1500 * tn), 1.2)
            add(&b, 0.9) { t in
                func sq(_ hz: Double) -> Double { (t * hz * tn).truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : -1 }
                return Double(f.tick(Float(sq(562) + sq(845)) * 0.5).bp) * (0.6 * exp(-t / 0.012) + 0.5 * exp(-t / (0.11 * dk)))
            }
        case .conga, .bongo:
            let f = h.model == .conga ? 205.0 : 395.0
            let d = (h.model == .conga ? 0.13 : 0.07) * dk
            b = buf(d * 8)
            for (r, a, k) in [(1.0, 0.85, 1.0), (1.52, 0.3, 0.45), (2.05, 0.2, 0.35), (2.9, 0.1, 0.2)] {
                add(&b, a, drop(f * r * tn, f * r * tn * 1.09, 0.012, ex(d * k)))
            }
            add(&b, 0.55 * h.snap, band(1900 + 1500 * h.tone, 1, ex(0.0045)))
        case .timbale:
            b = buf(0.5 * dk)
            for (f, a, d) in [(330.0, 0.6, 0.09), (511, 0.42, 0.08), (742, 0.33, 0.07), (1130, 0.2, 0.05), (1660, 0.12, 0.04)] {
                add(&b, a, drop(f * tn, f * tn * 1.03, 0.01, ex(d * dk)))
            }
            add(&b, 0.4, hiss(2500, 10000, ex(0.004)))
        case .shaker:
            b = buf(0.18 * max(0.7, dk))
            add(&b, 0.7, hiss(4300 * tn, 12500, { (1 - exp(-$0 / 0.012)) * exp(-$0 / (0.03 * dk)) }))
            add(&b, 0.5, from: 0.018, hiss(6200 * tn, 13500, ex(0.016 * dk)))
        case .tambourine:
            b = buf(0.4 * max(0.6, dk))
            metal(&b, 0.6, count: 26, lo: 5200, hi: 14500, tau: 0.09, tilt: 0.2)
            for at in [0.0, 0.012, 0.027] { add(&b, 0.35, pan: rnd(-0.3, 0.3), from: at, hiss(6500, 15000, ex(0.02 * dk))) }
        case .clave:
            b = buf(0.12)
            add(&b, 0.9, drop(2480 * tn, 2500 * tn, 0.01, ex(0.02 * dk)))
            add(&b, 0.2, drop(3650 * tn, 3650 * tn, 1, ex(0.008)))
        case .woodblock:
            b = buf(0.18)
            for (f, a, d) in [(870.0, 0.8, 0.026), (1390, 0.42, 0.016), (2650, 0.2, 0.008)] {
                add(&b, a, drop(f * tn, f * tn * 1.03, 0.005, ex(d * dk)))
            }
        case .triangle:
            b = buf(2.4 * dk)
            for (f, a, d) in [(1630.0, 0.18, 0.4), (3990, 0.4, 0.55), (5230, 0.3, 0.45), (8110, 0.26, 0.35), (10350, 0.14, 0.2)] {
                add(&b, a, pan: rnd(-0.3, 0.3), drop(f * tn, f * tn, 1, ex(d * dk)))
            }
        case .guiro:
            b = buf(0.42)
            for k in 0..<18 {
                let at = Double(k) * 0.0145 + Double(k * k) * 0.00022
                add(&b, 0.5, from: at, band((2300 + Double(k) * 60) * tn, 3, ex(0.004)))
            }
        case .cajonLow:
            b = buf(0.4)
            add(&b, 0.95, drop(78 * tn, 112 * tn, 0.02, ex(0.075 * dk)))
            add(&b, 0.24, drop(210, 230, 0.02, ex(0.04)))
            add(&b, 0.25, band(900, 0.8, ex(0.01)))
        case .cajonSlap:
            b = buf(0.3)
            add(&b, 0.4, drop(230 * tn, 260 * tn, 0.01, ex(0.04)))
            add(&b, 0.9, hiss(1300, 8500, { 0.7 * exp(-$0 / 0.011) + 0.35 * exp(-$0 / (0.045 * dk)) }))
        case .tabla:
            b = buf(0.8 * dk)
            for (r, a, d) in [(1.0, 0.5, 0.2), (2.0, 0.55, 0.22), (3.01, 0.32, 0.16), (4.02, 0.16, 0.1), (5.0, 0.1, 0.07)] {
                add(&b, a, drop(150 * r * tn, 150 * r * tn * (h.tone > 0.6 ? 0.8 : 1.02), 0.05, ex(d * dk)))
            }
            add(&b, 0.4 * h.snap, band(3100, 1, ex(0.004)))
        case .taiko:
            b = buf(1.8 * dk)
            for (f, a, d) in [(62.0, 0.95, 0.34), (99, 0.42, 0.2), (138, 0.25, 0.14), (190, 0.14, 0.09)] {
                add(&b, a, drop(f * tn, f * tn * 1.25, 0.035, ex(d * dk)))
            }
            add(&b, 0.5 * h.snap, band(1200, 0.7, ex(0.011)))
            add(&b, 0.1, hiss(100, 1500, ex(0.12)))
        case .blip:
            b = buf(0.25)
            add(&b, 0.7, drop(900 * tn, 900 * tn, 1, ex(0.04 * dk)))
            add(&b, 0.25, drop(1800 * tn, 1800 * tn, 1, ex(0.02 * dk)))
        case .zap:
            b = buf(0.5)
            add(&b, 0.8, drop(110 * tn, 5200 * tn, 0.035 * dk, ex(0.12 * dk)))
        case .riser:
            let len = 2.0 * dk
            b = buf(len)
            var f = SVF()
            var g = SVF()
            var n2 = Noise(seed &+ 5)
            for i in b.l.indices {
                let x = Double(i) / Double(b.l.count)
                if i % 16 == 0 {
                    f.set(Float(300 * pow(32, x)), 2)
                    g.set(Float(330 * pow(31, x)), 2)
                }
                let e = Float(pow(x, 1.7) * 0.9)
                b.l[i] = f.tick(nz.next()).bp * e
                b.r[i] = g.tick(n2.next()).bp * e
            }
        case .impact:
            b = buf(3 * dk)
            add(&b, 1, drop(34 * tn, 130 * tn, 0.09, ex(0.7 * dk)))
            add(&b, 0.5, pan: -0.3, hiss(60, 2600, ex(0.35 * dk)))
            add(&b, 0.4, pan: 0.3, hiss(80, 5000, ex(0.22 * dk)))
        case .vinyl:
            b = buf(2 * dk)
            add(&b, 0.05, hiss(400, 7000, { _ in 1 }))
            for _ in 0..<Int(26 * dk) {
                let at = rnd(0, 2 * dk - 0.02)
                add(&b, rnd(0.05, 0.4), pan: rnd(-0.6, 0.6), from: at, band(rnd(1800, 6000), 1.4, ex(rnd(0.0004, 0.0014))))
            }
        }
        let g = Float(pow(10, h.level / 20))
        let dr = Float(1 + h.drive * 7)
        let comp = 1 / (1 + Float(h.drive) * 0.9)
        let n = b.l.count
        let fade = min(n, 480)
        let pl = Float(min(1, 1 - h.pan))
        let pr = Float(min(1, 1 + h.pan))
        for i in 0..<n {
            let e = i > n - fade ? Float(n - i) / Float(fade) : 1
            var x = b.l[i]
            var y = b.r[i]
            if h.drive > 0 {
                x = softclip(x * dr) * comp
                y = softclip(y * dr) * comp
            }
            b.l[i] = x * g * e * pl
            b.r[i] = y * g * e * pr
        }
        return b
    }
}

/// Audio held for playback. Memory lives as long as any plan or instrument refers to it.
public final class AudioData: @unchecked Sendable {
    /// With one channel both sides are the same memory. A voice held twice was most of what a song with many takes needed.
    public let l: Buf, r: Buf, count: Int
    public init(l a: [Float], r b: [Float]) {
        count = a.count
        l = allocate(count + 8)
        r = allocate(count + 8)
        a.withUnsafeBufferPointer { if count > 0 { l.update(from: $0.baseAddress!, count: count) } }
        b.withUnsafeBufferPointer { if count > 0 { r.update(from: $0.baseAddress!, count: min(count, b.count)) } }
    }
    public init(mono a: [Float]) {
        count = a.count
        l = allocate(count + 8)
        r = l
        a.withUnsafeBufferPointer { if count > 0 { l.update(from: $0.baseAddress!, count: count) } }
    }
    /// One channel or two.
    public convenience init(_ c: [[Float]]) { if c.count > 1 { self.init(l: c[0], r: c[1]) } else { self.init(mono: c.first ?? []) } }
    public var channels: Int { l == r ? 1 : 2 }
    public var bytes: Int { count * 4 * channels }
    /// The same sound as arrays, for work that needs them. They're gone again when that's done.
    public var arrays: [[Float]] { (channels == 1 ? [l] : [l, r]).map { Array(UnsafeBufferPointer(start: $0, count: count)) } }
    deinit {
        if r != l { r.deallocate() }
        l.deallocate()
    }
    public var seconds: Double { Double(count) / engineRate }
}

public struct DrumKit: Sendable {
    public struct Pad: Sendable {
        public var pitch: Int, name: String
        var hit: DrumHit
    }
    public var name: String, tags: [String], pads: [Pad]
    /// Use recorded drums where there are some.
    var recorded = false
    public static let slots: [(Int, String)] = [
        (36, "Kick"), (38, "Snare"), (39, "Clap"), (42, "Closed hat"), (46, "Open hat"), (37, "Rim"), (40, "Snare 2"), (44, "Pedal hat"),
        (41, "Low tom"), (45, "Mid tom"), (48, "High tom"), (49, "Crash"), (51, "Ride"), (54, "Tambourine"), (70, "Shaker"),
        (56, "Cowbell"),
        (63, "Perc high"), (64, "Perc low"), (75, "Clave"), (52, "Riser"), (55, "Impact"), (57, "Reverse"),
    ]
}

/// Rendered kits, shared by every track that uses them.
final class KitCache: @unchecked Sendable {
    struct Rendered { var layers: [Int: [[AudioData]]] }
    static let shared = KitCache()
    private let lock = NSLock()
    private var done: [String: Rendered] = [:], recent: [String] = []
    /// Recorded hits, shared by every kit that uses them.
    private var recorded: [Int: [[AudioData]]] = [:]
    /// Every pad there's a recording for, once that's known.
    private var pads: Set<Int>?
    func get(_ kit: DrumKit) -> Rendered {
        lock.lock()
        defer { lock.unlock() }
        recent.removeAll { $0 == kit.name }
        recent.append(kit.name)
        if let r = done[kit.name] { return r }
        // Three takes of each hit so repeats aren't identical.
        let jobs = kit.pads.flatMap { p in (0..<3).map { (p, $0) } }
        let out = UnsafeMutablePointer<AudioData?>.allocate(capacity: jobs.count)
        out.initialize(repeating: nil, count: jobs.count)
        defer {
            out.deinitialize(count: jobs.count)
            out.deallocate()
        }
        nonisolated(unsafe) let o = out
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let (p, v) = jobs[i]
            let s = DrumSynth.render(p.hit, seed: UInt32(p.pitch * 31 + v * 977 + 1))
            o[i] = AudioData(l: s.l, r: s.r)
        }
        var one: [Int: [AudioData]] = [:]
        for (i, j) in jobs.enumerated() { one[j.0.pitch, default: []].append(out[i]!) }
        var r = Rendered(layers: one.mapValues { [$0] })
        // Unpacking the recordings takes a while, so it only happens for hits that aren't ready yet.
        if kit.recorded, let known = pads, case let need = known.intersection(kit.pads.map(\.pitch)), need.isSubset(of: recorded.keys) {
            for pad in need { r.layers[pad] = recorded[pad] }
        } else if kit.recorded, let p = SamplePack.get("kit") {
            pads = Set(p.index.zones.compactMap(\.pad))
            for (pad, zs) in Dictionary(grouping: p.index.zones.filter { $0.pad != nil }, by: { $0.pad! })
            where kit.pads.contains(where: { $0.pitch == pad }) {
                if let ready = recorded[pad] {
                    r.layers[pad] = ready
                    continue
                }
                let trims: [Int: Double] = [36: 0, 38: -1, 40: -1, 37: -6, 42: -11, 46: -10, 44: -12, 41: -2, 48: -3, 49: -7, 51: -11]
                let level = Float(pow(10.0, (trims[pad] ?? -6) / 20.0)) / 32768
                func copy(_ z: PackIndex.Zone) -> AudioData {
                    AudioData(
                        l: (0..<z.length).map { Float(p.l[z.start + $0]) * level },
                        r: (0..<z.length).map { Float(p.r[z.start + $0]) * level })
                }
                var ls: [[AudioData]] = []
                for l in Set(zs.map(\.layer)).sorted() { ls.append(zs.filter { $0.layer == l }.prefix(3).map(copy)) }
                r.layers[pad] = ls
                recorded[pad] = ls
            }
        }
        done[kit.name] = r
        // Kits in use are held by their instruments; beyond those, only the last few stay ready.
        while recent.count > 3 { done[recent.removeFirst()] = nil }
        return r
    }
}

final class DrumInstrument: Instrument, @unchecked Sendable {
    static let global = 3, perPad = 5
    static func specs(_ kit: DrumKit) -> [ParamSpec] {
        var o: [ParamSpec] = [
            ParamSpec("level", "Level", -24, 12, 0, .linear, "dB", group: "Kit"),
            ParamSpec("allDecay", "Length", 0.05, 1, 1, .linear, "%", group: "Kit"),
            ParamSpec("allTune", "Tune", -12, 12, 0, .linear, "st", group: "Kit"),
        ]
        for p in kit.pads {
            let g = p.name
            let k = "p\(p.pitch)."
            o += [
                ParamSpec(k + "level", "Level", -40, 12, 0, .linear, "dB", group: g),
                ParamSpec(k + "tune", "Tune", -24, 24, 0, .linear, "st", group: g),
                ParamSpec(k + "decay", "Length", 0.03, 1, 1, .linear, "%", group: g),
                ParamSpec(k + "tone", "Tone", -1, 1, 0, .linear, "", group: g),
                ParamSpec(k + "pan", "Pan", -1, 1, 0, .linear, "", group: g),
            ]
        }
        return o
    }
    struct Voice {
        var pos = 0.0, pad = 0, slot = 0, vel: Float = 0, env: Float = 1, rel: Float = 1, lowL: Float = 0, lowR: Float = 0, count = 0,
            many = false
    }
    private let vs: UnsafeMutablePointer<Voice>
    private let keep: KitCache.Rendered, own: [Int: AudioData]
    private let dataL, dataR: UnsafeMutablePointer<Buf?>, lens: UnsafeMutablePointer<Int>, slotOf, chokeOf, turn, layersOf,
        turnsOf: UnsafeMutablePointer<Int>
    init(_ kit: DrumKit, own mine: [Int: AudioData] = [:]) {
        keep = KitCache.shared.get(kit)
        own = mine
        vs = .allocate(capacity: 32)
        vs.initialize(repeating: Voice(), count: 32)
        dataL = .allocate(capacity: 2304)
        dataL.initialize(repeating: nil, count: 2304)
        dataR = .allocate(capacity: 2304)
        dataR.initialize(repeating: nil, count: 2304)
        layersOf = .allocate(capacity: 128)
        layersOf.initialize(repeating: 1, count: 128)
        turnsOf = .allocate(capacity: 768)
        turnsOf.initialize(repeating: 1, count: 768)
        lens = .allocate(capacity: 2304)
        lens.initialize(repeating: 0, count: 2304)
        slotOf = .allocate(capacity: 128)
        slotOf.initialize(repeating: -1, count: 128)
        chokeOf = .allocate(capacity: 128)
        chokeOf.initialize(repeating: 0, count: 128)
        turn = .allocate(capacity: 128)
        turn.initialize(repeating: 0, count: 128)
        for (i, p) in kit.pads.enumerated() {
            slotOf[p.pitch] = i
            chokeOf[p.pitch] = p.hit.choke
            let ls = own[p.pitch].map { [[$0]] } ?? keep.layers[p.pitch]!
            layersOf[p.pitch] = min(6, ls.count)
            for (k, vs) in ls.prefix(6).enumerated() {
                turnsOf[p.pitch * 6 + k] = max(1, vs.count)
                for (v, d) in vs.prefix(3).enumerated() {
                    let i = p.pitch * 18 + k * 3 + v
                    dataL[i] = d.l
                    dataR[i] = d.r
                    lens[i] = d.count
                }
            }
        }
        super.init(specs: DrumInstrument.specs(kit), voices: 32)
    }
    deinit {
        vs.deallocate()
        dataL.deallocate()
        dataR.deallocate()
        lens.deallocate()
        slotOf.deallocate()
        chokeOf.deallocate()
        turn.deallocate()
        layersOf.deallocate()
        turnsOf.deallocate()
    }
    override var isOneShot: Bool { true }
    override func start(_ i: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {
        guard slotOf[pitch] >= 0 else {
            vs[i] = Voice()
            vs[i].count = 0
            return
        }
        if chokeOf[pitch] > 0 {
            for j in 0..<voices where j != i && st[j].active && chokeOf[Int(st[j].pitch)] == chokeOf[pitch] { vs[j].rel = 0.997 }
        }
        turn[pitch] &+= 1
        let k = min(layersOf[pitch] - 1, Int(velocity * Float(layersOf[pitch])))
        let at = pitch * 18 + k * 3 + turn[pitch] % turnsOf[pitch * 6 + k]
        vs[i] = Voice(pad: at, slot: slotOf[pitch], vel: velocity, count: lens[at], many: layersOf[pitch] > 1)
    }
    override func release(_ i: Int) { vs[i].rel = min(vs[i].rel, 0.9975) }
    override func render(_ i: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        var v = vs[i]
        guard v.count > 0, let a = dataL[v.pad], let b = dataR[v.pad] else { return false }
        let q = DrumInstrument.global + v.slot * DrumInstrument.perPad
        // Softer hits are darker as well as quieter.
        let tone = clampf(params[q + 3] + (v.many ? 0 : (v.vel - 0.8) * 0.5), -1, 1)
        let hi = 1 + max(-0.95, tone)
        let lo = 1 - max(0, tone) * 0.8
        let rate = Double(exp2((params[q + 1] + params[2]) / 12 + bend / 6))
        let dec = params[q + 2] * params[1]
        let pan = params[q + 4]
        let g = dbToGain(params[q]) * dbToGain(params[0]) * v.vel * v.vel * 0.85
        let gl = g * min(1, 1 - pan)
        let gr = g * min(1, 1 + pan)
        let fall = dec > 0.995 ? Float(1) : exp(-6.9 / (dec * dec * Float(v.count)))
        let end = Double(v.count - 2)
        for k in 0..<n {
            if v.pos >= end { return false }
            let j = Int(v.pos)
            let f = Float(v.pos - Double(j))
            let x = a[j] + (a[j + 1] - a[j]) * f
            let y = b[j] + (b[j + 1] - b[j]) * f
            v.lowL += (x - v.lowL) * 0.14
            v.lowR += (y - v.lowR) * 0.14
            l[k] += (v.lowL * lo + (x - v.lowL) * hi) * gl * v.env
            r[k] += (v.lowR * lo + (y - v.lowR) * hi) * gr * v.env
            v.env *= fall * v.rel
            v.pos += rate
        }
        vs[i] = v
        return v.env > 0.0001
    }
}

/// Plays the user's own recordings: pitched across the keyboard, or sliced onto keys from C1 (36) up.
final class SamplerInstrument: Instrument, @unchecked Sendable {
    static let specs: [ParamSpec] = [
        ParamSpec("start", "Start", 0, 0.99, 0, .linear, "%", group: "Sample"),
        ParamSpec("tune", "Tune", -24, 24, 0, .linear, "st", group: "Sample"),
        .flag("reverse", "Reverse", group: "Sample"), .flag("loop", "Loop", group: "Sample"),
        .flag("oneShot", "Play to end", group: "Sample"),
        ParamSpec("ampA", "Attack", 0.0005, 3, 0.002, .log, "s", group: "Loudness"),
        ParamSpec("ampD", "Decay", 0.01, 12, 12, .log, "s", group: "Loudness"),
        ParamSpec("ampS", "Sustain", 0, 1, 1, .linear, "%", group: "Loudness"),
        ParamSpec("ampR", "Release", 0.005, 8, 0.06, .log, "s", group: "Loudness"),
        ParamSpec("cutoff", "Cutoff", 30, 20000, 20000, .log, "Hz", group: "Filter"),
        ParamSpec("reso", "Resonance", 0, 1, 0, .linear, "%", group: "Filter"),
        ParamSpec("crush", "Lo-fi", 0, 1, 0, .linear, "%", group: "Filter"), .flag("mono", "Mono", group: "Playing"),
        ParamSpec("velocity", "Velocity to loudness", 0, 1, 0.6, .linear, "%", group: "Playing"),
        ParamSpec("level", "Level", -24, 12, 0, .linear, "dB", group: "Playing"),
        ParamSpec("loopA", "Loop start", 0, 0.99, 0, .linear, "%", group: "Sample"),
        ParamSpec("loopB", "Loop end", 0.01, 1, 1, .linear, "%", group: "Sample"),
        ParamSpec("loopX", "Loop crossfade", 0, 1, 0, .linear, "s", group: "Sample"),
        ParamSpec("fEnv", "Envelope", -1, 1, 0, .linear, "%", group: "Filter"),
        ParamSpec("fDecay", "Envelope decay", 0.01, 8, 0.4, .log, "s", group: "Filter"),
        ParamSpec("fVel", "Velocity", 0, 1, 0, .linear, "%", group: "Filter"),
        .flag("grain", "Granular", group: "Grains"),
        ParamSpec("gSize", "Size", 0.01, 0.6, 0.12, .log, "s", group: "Grains"),
        ParamSpec("gMany", "Overlap", 1, 8, 4, .linear, "", group: "Grains"),
        ParamSpec("gSpeed", "Speed", -2, 2, 0.25, .linear, "x", group: "Grains"),
        ParamSpec("gSpray", "Scatter", 0, 1, 0.1, .linear, "%", group: "Grains"),
        ParamSpec("gPitch", "Pitch Scatter", 0, 12, 0, .linear, "st", group: "Grains"),
        ParamSpec("gWide", "Spread", 0, 1, 0.5, .linear, "%", group: "Grains"),
    ]
    /// A short piece of the recording, faded in and out.
    private struct Grain { var at = 0.0, step = 0.0, age: Float = 0, long: Float = 0, l: Float = 0, r: Float = 0 }
    private static let most = 16
    struct Voice {
        var bright: Float = 1
        var pos = 0.0, lo = 0.0, hi = 0.0, rate = 1.0, vel: Float = 1, env = Env(), fl = SVF(), fr = SVF(), holdL: Float = 0,
            holdR: Float = 0, hold: Float = 1, zone = 0, gain: Float = 1,
            /// Samples until the next grain begins.
            wait: Float = 0
        /// What it last put out, and what's left of the note it took over from.
        var last = SIMD2<Float>(), rest = SIMD2<Float>()
    }
    private struct Zone { var data: AudioData, low: Int, high: Int, soft: Float, loud: Float, note: Double, gain: Float }
    private let vs: UnsafeMutablePointer<Voice>, root: Int, slices: UnsafeMutablePointer<Double>, sliceCount: Int
    /// All recordings it plays. Without zones it's the one, on every key.
    private let zones: UnsafeMutablePointer<Zone>, zoneCount: Int
    private var turn = 0
    private let grains: UnsafeMutablePointer<Grain>
    private var seed: UInt32 = 0x9e37_79b9
    init(_ d: AudioData, root: Int, slices s: [Double], zones z: [(SampleZone, AudioData)] = []) {
        self.root = root
        var all: [Zone] = []
        for (q, x) in s.isEmpty ? z : [] {
            let note = Double(q.root) - (q.tune ?? 0) / 100
            let gain = Float(pow(10, (q.gain ?? 0) / 20))
            all.append(
                Zone(
                    data: x, low: q.low, high: q.high, soft: (Float(q.soft) - 0.5) / 127, loud: (Float(q.loud) + 0.5) / 127, note: note,
                    gain: gain))
        }
        if all.isEmpty { all = [Zone(data: d, low: 0, high: 127, soft: 0, loud: 2, note: Double(root), gain: 1)] }
        zones = .allocate(capacity: all.count)
        zones.initialize(from: all, count: all.count)
        zoneCount = all.count
        sliceCount = s.count
        slices = .allocate(capacity: s.count + 1)
        for (i, x) in s.enumerated() { slices[i] = x * engineRate }
        slices[s.count] = Double(d.count)
        vs = .allocate(capacity: 24)
        vs.initialize(repeating: Voice(), count: 24)
        grains = .allocate(capacity: 24 * Self.most)
        grains.initialize(repeating: Grain(), count: 24 * Self.most)
        super.init(specs: Self.specs, voices: 24)
    }
    deinit {
        vs.deallocate()
        grains.deallocate()
        slices.deallocate()
        zones.deinitialize(count: zoneCount)
        zones.deallocate()
    }
    /// The recording for a key and how hard it's played. Several that fit take turns. Outside all of them the nearest key's plays, so no key is silent.
    private func zone(_ pitch: Int, _ v: Float) -> Int {
        guard zoneCount > 1 else { return 0 }
        var fits = 0
        for i in 0..<zoneCount where pitch >= zones[i].low && pitch <= zones[i].high && v >= zones[i].soft && v < zones[i].loud {
            fits += 1
        }
        if fits > 0 {
            turn += 1
            var k = turn % fits
            for i in 0..<zoneCount where pitch >= zones[i].low && pitch <= zones[i].high && v >= zones[i].soft && v < zones[i].loud {
                if k == 0 { return i }
                k -= 1
            }
        }
        var best = 0
        var far = Float.greatestFiniteMagnitude
        for i in 0..<zoneCount {
            let keys = Float(max(0, zones[i].low - pitch, pitch - zones[i].high))
            let d = keys * 4 + max(0, zones[i].soft - v, v - zones[i].loud)
            if d < far {
                far = d
                best = i
            }
        }
        return best
    }
    override var isMono: Bool { params[12] > 0.5 }
    override func start(_ i: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {
        var v = Voice()
        v.vel = velocity
        v.env.start()
        // A note that's cut off by the next one, as in every bass that plays one at a time, slides over within a few milliseconds instead of clicking.
        v.rest = vs[i].last
        if sliceCount > 0 {
            let k = pitch - 36
            guard k >= 0, k < sliceCount else {
                v.env.stage = .off
                vs[i] = v
                return
            }
            v.lo = slices[k]
            v.hi = slices[k + 1]
        } else {
            v.zone = zone(pitch, velocity)
            v.gain = zones[v.zone].gain
            v.lo = 0
            v.hi = Double(zones[v.zone].data.count)
            v.rate = exp2((Double(tuned(pitch)) - zones[v.zone].note) / 12)
        }
        v.lo += (v.hi - v.lo) * Double(params[0])
        v.pos = params[2] > 0.5 ? v.hi - 3 : v.lo
        for k in 0..<Self.most { grains[i * Self.most + k].long = 0 }
        vs[i] = v
    }
    @inline(__always) private func dice() -> Float {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return Float(seed >> 8) / 16_777_216
    }
    /// Many short grains around a place that wanders through the recording at a speed of its own, so a second of sound can last for minutes at any pitch.
    private func cloud(_ i: Int, _ v: inout Voice, _ data: AudioData, step: Double, _ g: Float, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        let own = grains + i * Self.most
        let size = params[22] * sr
        let many = params[23]
        let gap = size / many
        let loud = g / sqrtf(max(1, many * 0.4))
        let long = v.hi - v.lo
        for k in 0..<n {
            v.wait -= 1
            if v.wait <= 0 {
                // Not quite evenly, or the grains would hum at a pitch of their own.
                v.wait += gap * (0.75 + 0.5 * dice())
                var free = -1
                for q in 0..<Self.most where own[q].long == 0 {
                    free = q
                    break
                }
                if free >= 0 {
                    let s = step * exp2(Double((dice() * 2 - 1) * params[26]) / 12)
                    let reach = Double(size) * s
                    var at = v.pos + Double((dice() * 2 - 1) * params[25]) * long * 0.25
                    at = min(max(v.lo, at), max(v.lo, v.hi - 3 - reach))
                    let p = (dice() * 2 - 1) * params[27]
                    // Recordings shorter than a grain play what there is.
                    let fits = Float(min(Double(size), (v.hi - 3 - at) / max(0.001, s)))
                    if fits > 32 { own[free] = Grain(at: at, step: s, age: 0, long: fits, l: min(1, 1 - p), r: min(1, 1 + p)) }
                }
            }
            v.pos += Double(params[24])
            // Round and round: held as long as the key is.
            if v.pos >= v.hi - 3 { v.pos -= max(1, long - 4) } else if v.pos < v.lo { v.pos += max(1, long - 4) }
            var x: Float = 0
            var y: Float = 0
            for q in 0..<Self.most where own[q].long > 0 {
                let j = Int(own[q].at)
                let f = Float(own[q].at - Double(j))
                let u = own[q].age / own[q].long
                let w = 4 * u * (1 - u)
                let e = w * w * (3 - 2 * w)
                x += (data.l[j] + (data.l[j + 1] - data.l[j]) * f) * e * own[q].l
                y += (data.r[j] + (data.r[j + 1] - data.r[j]) * f) * e * own[q].r
                own[q].at += own[q].step
                own[q].age += 1
                if own[q].age >= own[q].long { own[q].long = 0 }
            }
            let e = v.env.tick() * loud
            let o = SIMD2(v.fl.tick(x).lp * e, v.fr.tick(y).lp * e) + v.rest
            l[k] += o.x
            r[k] += o.y
            v.last = o
            v.rest *= 0.99
        }
        if v.env.stage == .off { v.last = .zero }
        vs[i] = v
        return v.env.stage != .off
    }
    override func release(_ i: Int) { if params[4] < 0.5 { vs[i].env.release() } }
    override func render(_ i: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        var v = vs[i]
        if v.env.stage == .off { return false }
        let data = zones[v.zone].data
        v.env.set(params[5], params[6], params[7], params[8])
        let sweep = params[18] * 6 * v.bright + params[20] * (v.vel - 0.7) * 3
        v.bright *= exp(-Float(n) / sr * 5 / params[19])
        v.fl.set(min(20000, params[9] * exp2(sweep)), 0.6 + params[10] * params[10] * 10)
        v.fr.copyCoefs(v.fl)
        let dir: Double = params[2] > 0.5 ? -1 : 1
        let step = v.rate * exp2(Double(params[1]) / 12 + Double(bend) / 6) * dir
        let g = dbToGain(params[14]) * (1 - params[13] + params[13] * v.vel * v.vel) * v.gain
        let crush = params[11]
        if params[21] > 0.5 { return cloud(i, &v, data, step: v.rate * exp2(Double(params[1]) / 12 + Double(bend) / 6), g, l, r, n) }
        let loop = params[3] > 0.5
        // The stretch that goes round while a key is held. As it always was, that's all of it, with no crossfade.
        let la = v.lo + (v.hi - v.lo) * Double(min(params[15], params[16] - 0.005))
        let lb = params[16] >= 0.999 ? v.hi : v.lo + (v.hi - v.lo) * Double(params[16])
        let inner = loop && dir > 0 && (params[15] > 0.0005 || params[16] < 0.999 || params[17] > 0.0005)
        let cross = inner ? min(Double(params[17] * sr), (lb - la) * 0.5, max(0, la - v.lo)) : 0
        let hs = 1 / (1 + crush * crush * 14)
        let lv = exp2(16 - crush * 11)
        for k in 0..<n {
            if inner, v.pos >= lb - 2 { v.pos = la + max(0, v.pos - (lb - 2)) }
            if v.pos >= v.hi - 2 || v.pos < v.lo {
                if loop {
                    v.pos = dir > 0 ? v.lo : v.hi - 3
                } else {
                    vs[i].last = .zero
                    return false
                }
            }
            let j = Int(v.pos)
            let f = Float(v.pos - Double(j))
            var x = data.l[j] + (data.l[j + 1] - data.l[j]) * f
            var y = data.r[j] + (data.r[j + 1] - data.r[j]) * f
            if cross > 1, v.pos > lb - 2 - cross {
                // What comes before the loop fades in over its end, so going round isn't heard.
                let u = Float((v.pos - (lb - 2 - cross)) / cross)
                let q = v.pos - (lb - 2 - la)
                if q >= 0 {
                    let a = Int(q)
                    let h = Float(q - Double(a))
                    let c = cos(u * .pi / 2)
                    let d = sin(u * .pi / 2)
                    x = x * c + (data.l[a] + (data.l[a + 1] - data.l[a]) * h) * d
                    y = y * c + (data.r[a] + (data.r[a + 1] - data.r[a]) * h) * d
                }
            }
            if crush > 0.001 {
                v.hold += hs
                if v.hold >= 1 {
                    v.hold -= 1
                    v.holdL = (x * lv).rounded() / lv
                    v.holdR = (y * lv).rounded() / lv
                }
                x = v.holdL
                y = v.holdR
            }
            // Short ramps at slice edges keep chopped audio free of clicks.
            let edge = Float(min(1, min(abs(v.pos - v.lo), v.hi - v.pos) / 96 + (dir > 0 && v.pos - v.lo < 96 ? 0.02 : 0)))
            let e = v.env.tick() * g * (loop ? 1 : edge)
            let o = SIMD2(v.fl.tick(x).lp * e, v.fr.tick(y).lp * e) + v.rest
            l[k] += o.x
            r[k] += o.y
            v.last = o
            v.rest *= 0.99
            v.pos += step
        }
        if v.env.stage == .off { v.last = .zero }
        vs[i] = v
        return v.env.stage != .off
    }
}
