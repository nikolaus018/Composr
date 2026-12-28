import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// Whether an effect does what its controls say. That it's stable and sounds of something isn't enough: a De-esser that left every S alone passed for weeks.
struct PromiseTests {
    static func tone(_ hz: Double, _ db: Double, _ seconds: Double = 2) -> [Float] {
        (0..<Int(seconds * engineRate)).map { Float(sin(2 * .pi * hz * Double($0) / engineRate) * pow(10, db / 20)) }
    }
    /// A sound through one effect, at 120 bpm. The master adds nothing.
    static func through(_ type: String, _ set: [String: Double], _ x: [Float]) -> [[Float]] {
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: Double(x.count) / engineRate, channels: 1)]
        s.tracks = [
            Track(id: "v", name: "V", kind: .audio, effects: [EffectSlot(type, set)], volume: 0), Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        let st = AudioStore()
        st.insert("f", [x])
        s.newRecording(
            AudioClip(name: "a", start: 0, length: Double(x.count) / engineRate * 2, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120), on: "v",
            at: 0, name: "a")
        return Exporter.render(s, store: st, tail: 0)
    }
    static func db(_ y: [Float], _ a: Double = 0.5, _ b: Double = 1.9) -> Double {
        let z = y[Int(a * engineRate)..<min(y.count, Int(b * engineRate))]
        return 10 * log10(z.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(1, z.count)) + 1e-12)
    }
    /// What an effect does to the level of a steady tone, against the same tone with the effect at rest.
    static func change(_ type: String, _ set: [String: Double], hz: Double, level: Double, rest: [String: Double]) -> Double {
        let x = tone(hz, level)
        return db(through(type, set, x)[0]) - db(through(type, rest, x)[0])
    }

    @Test func dynamicsMoveTheLevelTheySay() {
        // 20 dB over at 4:1 leaves 5 dB, so 15 go.
        let c = Self.change("comp", ["threshold": -30, "ratio": 4, "knee": 0], hz: 300, level: -10, rest: ["threshold": 0, "ratio": 1])
        #expect(abs(c + 15) < 1.5, "compressor \(c)")
        let g = Self.change("gate", ["threshold": -30, "floor": -40], hz: 300, level: -45, rest: ["threshold": -80])
        #expect(g < -35, "gate \(g)")
        #expect(abs(Self.change("gate", ["threshold": -30, "floor": -40], hz: 300, level: -10, rest: ["threshold": -80])) < 0.2)
        let e = Self.change("expander", ["threshold": -30, "ratio": 3], hz: 300, level: -40, rest: ["threshold": -80])
        #expect(e < -8, "expander \(e)")
        // Turned up, it holds a loud band down more than a quiet one.
        for hz in [80.0, 700, 9000] {
            let loud = Self.change("multiband", ["amount": 1], hz: hz, level: -4, rest: ["amount": 0])
            let quiet = Self.change("multiband", ["amount": 1], hz: hz, level: -44, rest: ["amount": 0])
            #expect(quiet - loud > 5, "multiband at \(hz): \(loud) \(quiet)")
        }
        for (k, hz) in [("low", 60.0), ("mid", 700), ("high", 12000)] {
            let up = Self.change("multiband", ["amount": 0, k: 6], hz: hz, level: -30, rest: ["amount": 0])
            #expect(up > 4 && up < 6.5, "multiband \(k) \(up)")
        }
    }
    @Test func transientsAndTheirTails() {
        // A drum hit every half second.
        let x = (0..<96000).map { i -> Float in
            let t = Double(i % 24000) / engineRate
            return Float(sin(2 * .pi * 180 * t) * exp(-t * 14) * 0.4)
        }
        func shape(_ set: [String: Double]) -> (hit: Double, tail: Double) {
            let y = Self.through("transient", set, x)[0]
            return (Self.db(y, 1.0, 1.012), Self.db(y, 1.12, 1.3))
        }
        let flat = shape(["attack": 0, "sustain": 0])
        #expect(shape(["attack": 1, "sustain": 0]).hit > flat.hit + 1.5 && shape(["attack": -1, "sustain": 0]).hit < flat.hit - 1.5)
        #expect(shape(["attack": 0, "sustain": 1]).tail > flat.tail + 2 && shape(["attack": 0, "sustain": -1]).tail < flat.tail - 2)
    }
    @Test func filtersAndColour() {
        func f(_ t: Double, _ hz: Double) -> Double { Self.change("filter", ["type": t, "cutoff": 1000, "reso": 0], hz: hz, level: -12, rest: ["type": 0, "cutoff": 20000, "reso": 0]) }
        #expect(f(0, 8000) < -25 && abs(f(0, 100)) < 1 && f(1, 100) < -25 && abs(f(1, 8000)) < 1.5 && f(2, 60) < -15 && f(2, 15000) < -15)
        // Louder in, dirtier out: more of a tone lies above its own frequency.
        func dirt(_ type: String, _ set: [String: Double]) -> Double {
            let y = Self.through(type, set, Self.tone(200, -12))[0]
            var h = SVF()
            h.set(900, 0.7)
            var k = SVF()
            k.set(900, 0.7)
            return Self.db(y.map { k.tick(h.tick($0).hp).hp }) - Self.db(y)
        }
        for t in 0..<5 { #expect(dirt("drive", ["type": Double(t), "drive": 0.8]) > dirt("drive", ["type": Double(t), "drive": 0]) + 6, "drive \(t)") }
        #expect(dirt("amp", ["model": 2, "gain": 0.8]) > dirt("amp", ["model": 0, "gain": 0]) + 6)
        #expect(dirt("crush", ["bits": 3, "rate": 48000]) > dirt("crush", ["bits": 16, "rate": 48000]) + 20)
        for (g, hz) in [("treble", 6000.0), ("bass", 70)] {
            #expect(Self.change("amp", [g: 12, "cab": 0, "gain": 0], hz: hz, level: -40, rest: [g: -12, "cab": 0, "gain": 0]) > 10, "amp \(g)")
        }
    }
    @Test func theVintageEQBoostsAndCuts() {
        func v(_ set: [String: Double], _ hz: Double) -> Double { Self.change("vintage", set.merging(["tube": 0]) { a, _ in a }, hz: hz, level: -40, rest: ["tube": 0]) }
        #expect(v(["lowBoost": 10], 40) > 8 && abs(v(["lowBoost": 10], 3000)) < 1.5)
        #expect(v(["lowCut": 10], 40) < -8 && v(["highBoost": 10, "highF": 4], 10000) > 10 && v(["highCut": 10], 16000) < -8)
    }
    @Test func movementMoves() {
        /// How far the level of a tone swings, left, and how alike both sides are.
        func swing(_ type: String, _ set: [String: Double], hz: Double = 900) -> (by: Double, same: Bool) {
            let y = Self.through(type, set, Self.tone(hz, -12, 4))
            let l = stride(from: 0.5, to: 3.8, by: 0.02).map { Self.db(y[0], $0, $0 + 0.02) }
            let d = zip(y[0], y[1]).map { $0 - $1 }
            return (l.max()! - l.min()!, Self.db(d, 0.5, 3.8) < Self.db(y[0], 0.5, 3.8) - 40)
        }
        #expect(swing("tremolo", ["depth": 0]).by < 0.3 && swing("tremolo", ["depth": 0.8]).by > 8)
        #expect(!swing("tremolo", ["depth": 0.8, "pan": 1]).same && swing("tremolo", ["depth": 0.8, "pan": 0]).same)
        #expect(swing("pump", ["depth": 0]).by < 0.3 && swing("pump", ["depth": 0.8]).by > 6)
        #expect(swing("phaser", ["rate": 1, "depth": 1, "mix": 1]).by > 3 && swing("phaser", ["mix": 0]).by < 0.3)
        #expect(swing("flanger", ["rate": 1, "depth": 1, "mix": 1]).by > 3 && swing("flanger", ["mix": 0]).by < 0.3)
        #expect(swing("rotary", ["speed": 1, "depth": 1], hz: 2000).by > 3 && !swing("rotary", ["speed": 1, "depth": 1], hz: 2000).same)
        #expect(!swing("chorus", ["mix": 0.8, "width": 1]).same && swing("chorus", ["mix": 0]).same)
        #expect(swing("lofi", ["hiss": 0, "crackle": 0, "wow": 0, "flutter": 0, "age": 0]).same)
        #expect(Self.change("lofi", ["age": 1, "hiss": 0, "crackle": 0], hz: 12000, level: -20, rest: ["age": 0, "hiss": 0, "crackle": 0]) < -10)
    }
    /// Correcting a voice live may move its pitch, and nothing else. It once roughened every voice, like the correction of takes did.
    @Test func liveVoiceEffectsKeepTheVoiceSmooth() {
        let x = SlidingTests.voice(50.3, seconds: 3)
        /// How alike neighbouring cycles are, below 1 kHz and above 4.
        func alike(_ y: [Float]) -> [Double] {
            Tuner.texture(Array(y[30_000...])).split(separator: " ").compactMap { Double($0.replacingOccurrences(of: ",", with: "")) }
        }
        let own = alike(x)
        for (n, set) in [("tune", ["speed": 0.03]), ("shifter", ["pitch": 3]), ("shifter", ["pitch": -4]), ("shifter", ["formant": -3])] as [(String, [String: Double])] {
            let y = alike(Self.through(n, set, x)[0])
            #expect(y[0] > own[0] - 0.012 && y[1] > own[1] - (set["pitch"] == -4 ? 0.12 : 0.06), "\(n) \(set): \(own) \(y)")
        }
    }
}
