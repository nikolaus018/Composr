import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

@Suite struct MeterTests {
    /// The running meter ends up where the export's own does, whatever size the pieces come in.
    @Test func loudnessAgreesWithTheExport() {
        var n = Noise(3)
        var x: [SIMD2<Float>] = []
        for i in 0..<48000 * 6 {
            let e: Float = i < 48000 * 3 ? 0.1 : 0.3
            x.append(SIMD2(n.next() * e, n.next() * e * 0.7))
        }
        let whole = Exporter.measure([x.map { $0[0] }, x.map { $0[1] }])
        let m = LoudnessMeter()
        var i = 0
        for k in [777, 2400, 1, 4999].cycled(200) where i < x.count {
            m.feed(Array(x[i..<min(x.count, i + k)]))
            i += k
        }
        while i < x.count {
            m.feed(Array(x[i..<min(x.count, i + 4800)]))
            i += 4800
        }
        #expect(abs(m.integrated - whole.integrated) < 0.1, "\(m.integrated) \(whole.integrated)")
        #expect(m.short > m.integrated && abs(m.correlation) < 0.05)
        m.reset()
        #expect(m.integrated == -120 && m.truePeak == -120)
    }
    /// A tone at a quarter of the sample rate, caught beside its peaks: the samples say −3 dB, the sound reaches 0.
    @Test func peaksBetweenSamplesAreFound() {
        let m = LoudnessMeter()
        m.feed((0..<48000).map { i in SIMD2(repeating: Float(sin(.pi / 2 * Double(i) + .pi / 4))) })
        #expect(abs(m.truePeak) < 0.25, "\(m.truePeak)")
        #expect(m.correlation > 0.99)
        m.reset()
        m.feed((0..<48000).map { i in SIMD2(Float(sin(Double(i) * 0.05)), -Float(sin(Double(i) * 0.05))) })
        #expect(m.correlation < -0.99)
    }
    @Test func theSpectrumShowsWhereTheSoundIs() {
        let m = SpectrumMeter(count: 121)
        m.feed((0..<4096).map { Float(sin(2 * .pi * 1000 * Double($0) / 48000)) * 0.5 })
        let top = m.levels.indices.max { m.levels[$0] < m.levels[$1] }!
        let hz = 20 * pow(1000, Double(top) / 120)
        #expect(abs(hz - 1000) < 60 && abs(m.levels[top] + 6) < 1.5, "\(hz) \(m.levels[top])")
        #expect(m.levels[20] < -60)
    }
    /// A send before the fader stays when the fader goes down, and goes with a mute.
    @Test func sendsBeforeTheFader() {
        var s = ControllerTests.held([])
        s.tracks.insert(Track(id: "b", name: "Bus", kind: .bus), at: s.tracks.count - 1)
        s.tracks[0].sends = ["b": 0]
        func loud(_ s: Song) -> Float { Exporter.render(s, store: AudioStore(), tail: 0)[0].map(abs).max()! }
        s.tracks[0].volume = -60
        #expect(loud(s) < 0.001)
        s.tracks[0].preSends = ["b"]
        #expect(loud(s) > 0.02)
        s.tracks[0].mute = true
        #expect(loud(s) < 0.001)
    }
}
extension Array {
    fileprivate func cycled(_ n: Int) -> [Element] { (0..<n).map { self[$0 % count] } }
}
