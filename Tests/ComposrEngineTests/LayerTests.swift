import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// Layers, the second movement of the synth, and sampler loops.
@Suite struct LayerTests {
    static func render(_ s: Song) -> [[Float]] { Exporter.render(s, store: AudioStore(), tail: 0) }
    static func level(_ x: [Float], _ a: Int, _ hz: Double) -> Double { MoreEffectTests.level(x[a..<a + 19200], hz) }

    @Test func layersPlayAlongOnTheirKeys() {
        // A4 on the organ, and a sine two octaves lower beside it.
        var s = ControllerTests.held([])
        let alone = Self.render(s)[0]
        s.tracks[0].layers = [Layer(Sound(preset: "Pure Sub"), volume: 0, transpose: -24)]
        let both = Self.render(s)[0]
        #expect(Self.level(both, 48000, 110) > Self.level(alone, 48000, 110) + 0.02)
        #expect(abs(Self.level(both, 48000, 440) - Self.level(alone, 48000, 440)) < 0.02)
        // Not on this key, too soft for it, or off: as if it weren't there.
        for l in [
            Layer(Sound(preset: "Pure Sub"), high: 60), Layer(Sound(preset: "Pure Sub"), softest: 0.95),
            Layer(Sound(preset: "Pure Sub"), mute: true),
        ] {
            s.tracks[0].layers = [l]
            let x = Self.render(s)[0]
            #expect(zip(x, alone).allSatisfy { abs($0 - $1) < 1e-4 }, "\(l)")
        }
        // Split: below, only the layer; the track's own sound rests.
        s.tracks[0].layers = [Layer(Sound(preset: "Pure Sub"), volume: 0)]
        s.tracks[0].low = 72
        let split = Self.render(s)[0]
        #expect(Self.level(split, 48000, 880) < 0.002 && split.map(abs).max()! > 0.02)
    }
    /// Editing a layer while it plays moves its level smoothly, and a key let go after its range was changed doesn't hang.
    @Test func layersCanBeChangedWhilePlaying() {
        let c = Compiler(store: AudioStore())
        let r = Renderer()
        var x: [Float] = []
        func run(_ n: Int) {
            var l = [Float](repeating: 0, count: n)
            var q = l
            for i in stride(from: 0, to: n - 255, by: 256) {
                l.withUnsafeMutableBufferPointer { a in
                    q.withUnsafeMutableBufferPointer { b in r.render(a.baseAddress! + i, b.baseAddress! + i, 256) }
                }
            }
            x += l
        }
        func load(_ l: Layer?) {
            var s = ControllerTests.held([], preset: "Pure Sub")
            s.arrangement = []
            s.tracks[0].layers = l.map { [$0] }
            r.publish(c.compile(s, CompileOptions(scope: .song)))
        }
        var l = Layer(id: "x", Sound(preset: "Pure Sub"), volume: 0)
        load(l)
        r.play(live: NoteEvent(kind: .on, pitch: 57, value: 0.8), track: "k", host: 0)
        run(24064)
        l.volume = -20
        load(l)
        run(12032)
        let steps = zip(x.dropFirst(12000), x.dropFirst(12001)).map { abs($0 - $1) }
        #expect(steps.max()! < 0.06, "\(steps.max()!)")
        l.high = 40
        load(l)
        r.play(live: NoteEvent(kind: .off, pitch: 57), track: "k", host: 0)
        run(96000)
        #expect(x.suffix(4000).map(abs).max()! < 0.001)
    }
    static func synth(_ p: [String: Double], tempo: Double = 120) -> [[Float]] {
        var s = ControllerTests.held([], preset: "Sine Lead")
        s.tempo = tempo
        s.tracks[0].effects = []
        s.tracks[0].sound!.params = ["lfoPitch": 0, "lfoCut": 0, "lfoAmp": 0].merging(p) { $1 }
        return render(s)
    }
    /// The level of the sound, a hundred times a second.
    static func shape(_ x: [Float]) -> [Float] { stride(from: 24000, to: 120_000, by: 480).map { i in x[i..<i + 480].map(abs).max()! } }
    @Test func theSecondMovementKeepsTime() {
        // Tremolo in eighths: a quarter of a second at 120, half as long at 240 and never the other way.
        for tempo in [120.0, 60] {
            let e = Self.shape(Self.synth(["lfo2Amp": 1, "lfo2Sync": 6], tempo: tempo)[0])  // 1/8
            let per = Int(60 / tempo / 2 * 100)
            let mean = e.reduce(0, +) / Float(e.count)
            func alike(_ d: Int) -> Float { zip(e, e.dropFirst(d)).reduce(0) { $0 + ($1.0 - mean) * ($1.1 - mean) } }
            #expect(alike(per) > 0.6 * alike(0) && alike(per / 2) < 0, "\(tempo)")
        }
        let p = Self.synth(["lfo2Pan": 1, "lfo2Rate": 2])
        let a = Self.shape(p[0])
        let b = Self.shape(p[1])
        #expect(zip(a, b).contains { $0 > 3 * $1 } && zip(a, b).contains { $1 > 3 * $0 })
        // Drift is heard as a little, never as out of tune.
        let base = ControllerTests.pitch(Self.synth([:])[0], 2)
        for beat in [2.0, 5, 9, 13] { #expect(abs(ControllerTests.pitch(Self.synth(["drift": 1])[0], beat) - base) < 0.3) }
    }
    /// A loop inside a sample goes on for as long as the key is held, without a click where it goes round.
    @Test func sampleLoopsAreSmooth() {
        var n = Noise(2)
        // Half a second of attack in noise, then a tone that doesn't fit the loop.
        let x = (0..<96000).map { i -> Float in i < 24000 ? n.next() * 0.3 : Float(sin(Double(i) * 0.0613)) * 0.3 }
        func hold(_ p: [String: Float]) -> [Float] {
            let s = SamplerInstrument(AudioData(l: x, r: x), root: 60, slices: [])
            s.params.apply(p)
            s.send(NoteEvent(kind: .on, pitch: 60, value: 1))
            var l = [Float](repeating: 0, count: 480_000)
            var r = l
            l.withUnsafeMutableBufferPointer { a in
                r.withUnsafeMutableBufferPointer { b in
                    for i in stride(from: 0, to: 480_000, by: 64) { s.process(a.baseAddress! + i, b.baseAddress! + i, 64) }
                }
            }
            return l
        }
        func jump(_ y: [Float]) -> Float { zip(y[100_000...], y[100_001...]).map { abs($0 - $1) }.max()! }
        let hard = hold(["loop": 1, "loopA": 0.5, "loopB": 0.9])
        let soft = hold(["loop": 1, "loopA": 0.5, "loopB": 0.9, "loopX": 0.1])
        #expect(soft[400_000...].map(abs).max()! > 0.15)
        #expect(jump(soft) < 0.03 && jump(hard) > 0.05, "\(jump(soft)) \(jump(hard))")
        // The noise at its beginning never comes back.
        let rough = zip(soft[100_000...], soft[100_001...]).reduce(Float(0)) { $0 + abs($1.0 - $1.1) } / 380_000
        #expect(rough < 0.02)
        // As it was before, without any of it.
        #expect(hold(["loop": 0])[100_000...].allSatisfy { $0 == 0 })
    }
}
