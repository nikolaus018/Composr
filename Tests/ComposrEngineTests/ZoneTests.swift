import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct ZoneTests {
    static func note(_ midi: Double, _ level: Double, _ seconds: Double = 1.2) -> [Float] {
        let hz = 440 * pow(2, (midi - 69) / 12)
        return (0..<Int(seconds * engineRate)).map { i in
            let t = Double(i) / engineRate
            return Float((sin(t * hz * 2 * .pi) + 0.4 * sin(t * hz * 4 * .pi)) * level * min(1, t * 200) * exp(-t))
        }
    }
    @Test func recordingsAreLaidOutByWhatTheyPlay() {
        let z = SampleZones.map([
            .init(file: "c3soft", name: "Keys C3 soft", x: Self.note(48, 0.08)),
            .init(file: "c3hard", name: "Keys C3 hard", x: Self.note(48, 0.5)),
            .init(file: "c4", name: "one", x: Self.note(60, 0.3)), .init(file: "g4", name: "two", x: Self.note(67, 0.3)),
            // Alike, so they take turns.
            .init(file: "g4b", name: "three", x: Self.note(67, 0.31)),
        ])
        #expect(z.map(\.file) == ["c3soft", "c3hard", "c4", "g4", "g4b"], "\(z.map(\.file))")
        #expect(z.map(\.root) == [48, 48, 60, 67, 67], "\(z.map(\.root))")
        #expect(z[0].low == 0 && z[0].high == 54 && z[2].low == 55 && z[2].high == 63 && z[3].low == 64 && z[4].high == 127)
        #expect(z[0].soft == 1 && z[0].loud == 63 && z[1].soft == 64 && z[1].loud == 127)
        #expect(z[3].soft == 1 && z[3].loud == 127 && z[4].soft == 1 && z[4].loud == 127)
        // Every key has something at every strength.
        for k in 0...127 {
            for v in [1, 63, 64, 127] { #expect(z.contains { $0.low <= k && k <= $0.high && $0.soft <= v && v <= $0.loud }) }
        }
    }
    @Test func namesSettleTheNote() {
        #expect(SampleZones.named("Rhodes_C#3_v2")?.pitch == 1)
        #expect(SampleZones.named("Bb2 loud")?.octave == 46)
        #expect(SampleZones.named("Drum Loop") == nil && SampleZones.named("E Piano") == nil)
        // Written with C3 as middle C: what's heard decides the octave.
        #expect(SampleZones.root(.init(file: "x", name: "Piano C3", x: Self.note(60, 0.3))) == 60)
    }
    /// The right recording plays for the key and how hard it's hit, in tune.
    @Test func theRightRecordingPlays() {
        func tone(_ hz: Double) -> AudioData {
            let x = (0..<96000).map { Float(sin(Double($0) * hz * 2 * .pi / 48000) * 0.5) }
            return AudioData(l: x, r: x)
        }
        let z = [
            (SampleZone(file: "a", root: 48, low: 0, high: 54, soft: 1, loud: 63), tone(200)),
            (SampleZone(file: "b", root: 48, low: 0, high: 54, soft: 64, loud: 127), tone(900)),
            (SampleZone(file: "c", root: 60, low: 55, high: 100, soft: 1, loud: 127), tone(3000)),
        ]
        func heard(_ pitch: Int32, _ v: Float) -> Double {
            let s = SamplerInstrument(tone(50), root: 60, slices: [], zones: z)
            var l = [Float](repeating: 0, count: 24000)
            var r = l
            s.send(NoteEvent(kind: .on, pitch: pitch, value: v))
            l.withUnsafeMutableBufferPointer { a in
                r.withUnsafeMutableBufferPointer { b in
                    for i in stride(from: 0, to: 24000 - 255, by: 256) { s.process(a.baseAddress! + i, b.baseAddress! + i, 256) }
                }
            }
            let hz = [200.0, 400, 900, 1800, 3000, 6000]
            return hz.max { MoreEffectTests.level(l[4000..<20000], $0) < MoreEffectTests.level(l[4000..<20000], $1) }!
        }
        #expect(heard(48, 0.3) == 200 && heard(48, 0.9) == 900 && heard(60, 0.5) == 3000)
        // An octave up is twice the pitch, and a key beyond all zones still plays the nearest.
        #expect(heard(72, 0.5) == 6000 && heard(110, 0.5) != 200)
    }
    /// Grains: a half-second recording holds for three seconds at its own pitch, and an octave up it's an octave higher without being shorter.
    @Test func grainsHoldAShortRecordingAtAnyPitch() {
        let x = (0..<24000).map { Float(sin(Double($0) * 300 * 2 * .pi / 48000) * 0.5) }
        func play(_ pitch: Int32, _ more: [String: Float] = [:]) -> [Float] {
            let s = SamplerInstrument(AudioData(l: x, r: x), root: 60, slices: [])
            s.params.apply(["grain": 1, "gPitch": 0].merging(more) { $1 })
            var l = [Float](repeating: 0, count: 48000 * 4)
            var r = l
            s.send(NoteEvent(kind: .on, pitch: pitch, value: 0.8))
            l.withUnsafeMutableBufferPointer { a in
                r.withUnsafeMutableBufferPointer { b in
                    for i in stride(from: 0, to: 48000 * 4 - 255, by: 256) {
                        if i == 256 * 562 { s.send(NoteEvent(kind: .off, pitch: pitch)) }
                        s.params.smooth()
                        s.process(a.baseAddress! + i, b.baseAddress! + i, 256)
                    }
                }
            }
            return l
        }
        for (pitch, hz) in [(Int32(60), 300.0), (72, 600)] {
            let y = play(pitch)
            for at in stride(from: 24000, to: 130000, by: 24000) {
                let part = y[at..<(at + 12000)]
                #expect(MoreEffectTests.rms(part) > 0.02, "\(at)")
                #expect(MoreEffectTests.level(part, hz) > MoreEffectTests.level(part, hz * 1.5) * 4)
            }
            #expect(y.allSatisfy { $0.isFinite && abs($0) < 1.5 } && y[180000...].allSatisfy { abs($0) < 1e-3 })
        }
        // Everything turned up as far as it goes stays in bounds too.
        let wild = play(96, ["gSize": 0.6, "gMany": 8, "gSpray": 1, "gPitch": 12, "gSpeed": -2, "gWide": 1])
        #expect(wild.allSatisfy { $0.isFinite && abs($0) < 4 })
    }
}
