import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// The same numbers every time, so a test that passed once passes again.
struct Dice: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
/// Correcting a voice may move its pitch, and nothing else. It once made every voice rough, even where there was nothing to correct.
struct SlidingTests {
    /// A voice like a real one: harmonics over a pitch that wavers from period to period, with breath in it and an unvoiced gap.
    static func voice(_ midi: Double, seconds: Double = 2) -> [Float] {
        var g = Dice(seed: 7)
        var ph = 0.0
        var drift = 0.0
        return (0..<Int(seconds * engineRate)).map { i in
            let t = Double(i) / engineRate
            if i % 300 == 0 { drift = Double.random(in: -0.12...0.12, using: &g) }
            let breath = Double.random(in: -1...1, using: &g) * 0.012
            if t > 0.9, t < 1.0 { return Float(breath * 3) }
            ph += 440 * pow(2, (midi + drift * 0.5 + 0.2 * sin(2 * .pi * 5.5 * t) - 69) / 12) / engineRate
            return Float((1...18).reduce(0.0) { $0 + sin(2 * .pi * ph * Double($1)) / Double($1) } * 0.12 + breath)
        }
    }
    static func set(_ amount: Double, _ glide: Double) -> PitchCorrection {
        var p = PitchCorrection()
        p.on = true
        p.strength = amount
        p.glide = glide
        return p
    }
    @Test func nothingToCorrectLeavesTheRecording() {
        let x = Self.voice(50.3)
        let y = Tuner.corrected([x], tuning: Self.set(0, 60), key: Key(2, .minor))[0]
        #expect(y.count == x.count && zip(x, y).allSatisfy { abs($0 - $1) < 1e-5 })
    }
    @Test func correctedNotesLandAndStaySmooth() {
        for m in [44.6, 50.4, 57.35] {
            let x = Self.voice(m)
            let y = Tuner.corrected([x], tuning: Self.set(1, 20), key: Key(2, .minor))[0]
            let t = VoiceAnalysis.track(y)
            let v = t.midi[40..<150].filter { $0 > 0 }.sorted()
            #expect(abs(Double(v[v.count / 2]) - Tuner.target(m, .key, Key(2, .minor), nil)) < 0.08, "\(m) \(v[v.count / 2])")
            // No clicks: the steepest step is about as steep as it was.
            func steep(_ z: [Float]) -> Float { zip(z, z.dropFirst()).map { abs($0 - $1) }.max()! }
            #expect(steep(y) < steep(x) * 1.25, "\(m) \(steep(x)) \(steep(y))")
        }
    }
    @Test func stretchingKeepsPitchAndLength() {
        let x = Self.voice(50)
        let t = VoiceAnalysis.track(x)
        for k in [0.7, 1.4] {
            let n = Int(Double(x.count) * k)
            let y = Stretcher.sliding([x], track: t, map: TimeMap(out: [0, 2 * k], src: [0, 2]), length: n, shift: { _ in 0 })[0]
            let v = VoiceAnalysis.track(y).midi.filter { $0 > 0 }.sorted()
            #expect(y.count == n && abs(v[v.count / 2] - 50) < 0.1, "\(k) \(v[v.count / 2])")
        }
    }
    /// A correction carries over into the next note when both are sung in one go.
    @Test func theCorrectionDoesntJumpBetweenNotes() {
        var m = [Float](repeating: 50.4, count: 120)
        m += [Float](repeating: 52.4, count: 120)
        let c = Tuner.curve(PitchTrack(midi: m, level: m.map { _ in 0.1 }), tuning: Self.set(1, 60), key: Key(2, .minor), chords: [], beat: { $0 })
        #expect(zip(c, c.dropFirst()).allSatisfy { abs($0 - $1) < 0.12 }, "\(zip(c, c.dropFirst()).map { abs($0 - $1) }.max()!)")
    }
}
