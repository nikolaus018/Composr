import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct EffectTests {
    /// Runs a sound through an effect while a song plays from its first beat. `change` may turn controls on the way.
    static func run(_ id: String, _ v: [String: Float], _ x: [Float], tempo: Float = 120, change: (at: Int, to: [String: Float])? = nil)
        -> [Float]
    {
        let k = EffectKind.find(id)!
        let e = k.make(k)
        e.params.apply(v)
        var l = x
        var r = x
        l.withUnsafeMutableBufferPointer { a in
            r.withUnsafeMutableBufferPointer { b in
                for at in stride(from: 0, to: a.count - 63, by: 64) {
                    if let c = change, at / 64 == c.at / 64 { e.params.apply(c.to) }
                    e.params.smooth()
                    e.process(
                        a.baseAddress! + at, b.baseAddress! + at, 64,
                        FXContext(tempo: tempo, beat: Double(at) / engineRate * Double(tempo) / 60, playing: true))
                }
            }
        }
        return l
    }
    /// How alike two stretches are: 1 is the same, 0 has nothing in common.
    static func alike(_ x: [Float], _ a: Int, _ b: Int, _ n: Int) -> Double {
        var p = 0.0
        var q = 0.0
        var s = 0.0
        for i in 0..<n {
            let u = Double(x[a + i])
            let v = Double(x[b + i])
            p += u * v
            q += u * u
            s += v * v
        }
        return p / max(1e-12, (q * s).squareRoot())
    }
    @Test func beatRepeatKeepsRepeatingTheSliceItCaught() {
        // Noise never repeats by itself. Eighths for the second half of every two bars at 70 bpm: almost three and a half seconds.
        var z = Noise(5)
        let spb = 60 / 70 * engineRate
        let x = (0..<Int(spb * 8)).map { _ in z.next() * 0.3 }
        let slice = Int(spb / 2)
        let start = Int(spb * 4)
        let y = Self.run("repeat", ["slice": 5, "every": 13, "length": 0.5, "decay": 0], x, tempo: 70)
        for k in 1...6 {
            let same = Self.alike(y, start + slice / 4, start + slice / 4 + k * slice, slice / 2)
            #expect(same > 0.98, "repeat \(k): \(same)")
        }
    }
    @Test func pitchShiftAtZeroLeavesTheSoundWhole() {
        // Up a fifth, then back to nothing in the middle: every tone has to come out as loud as it went in.
        for stop in [48_000, 48_700, 49_500, 50_300] {
            for hz in stride(from: 100.0, through: 1000, by: 90) {
                let x = (0..<144_000).map { Float(sin(Double($0) * hz * 2 * .pi / engineRate)) * 0.3 }
                let y = Self.run("pitch", ["semi": 7, "mix": 1], x, change: (stop, ["semi": 0, "mix": 1]))
                let r = (y[96_000..<140_000].reduce(Float(0)) { $0 + $1 * $1 } / x[96_000..<140_000].reduce(Float(0)) { $0 + $1 * $1 })
                    .squareRoot()
                #expect(r > 0.9, "\(hz) Hz, stopped at \(stop): \(r)")
            }
        }
    }
    /// Every effect at the ends of all its controls, with loud and silent sound: nothing that isn't a number, nothing that runs away, nothing that never ends.
    @Test func noEffectBlowsUp() {
        var z = Noise(9)
        let x = (0..<96_000).map { $0 < 48_000 ? z.next() * 0.7 : 0 }
        for k in EffectKind.all {
            var sets: [[String: Float]] = [
                [:], Dictionary(uniqueKeysWithValues: k.specs.map { ($0.id, $0.min) }),
                Dictionary(uniqueKeysWithValues: k.specs.map { ($0.id, $0.max) }),
            ]
            for s in k.specs {
                sets.append([s.id: s.min])
                sets.append([s.id: s.max])
            }
            for v in sets {
                let y = Self.run(k.id, v, x)
                let top = y.reduce(Float(0)) { max($0, $1.isFinite ? abs($1) : .infinity) }
                #expect(top < 60, "\(k.id) \(v): \(top)")
            }
        }
    }
}
