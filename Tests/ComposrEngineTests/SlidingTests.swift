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
    /// Moved by a third, a fifth or an octave, it's the same singer: the notes move, the vowel stays. And `formant` does it the other way round.
    @Test func aTransposedVoiceKeepsItsColour() {
        let tune = [57.0, 60, 62, 57, 64, 60]
        func colour(_ x: [Float]) -> [Double] { VoiceTone.spectrum(x)! }
        func far(_ a: [Double], _ b: [Double]) -> Double {
            // The bands a voice lives in, without the overall level.
            let d = zip(a, b).map { $0 - $1 }[4..<14]
            let m = d.reduce(0, +) / Double(d.count)
            return (d.map { pow($0 - m, 2) }.reduce(0, +) / Double(d.count)).squareRoot()
        }
        let x = singer(tune)
        for up in [4.0, -5, 7, 12] {
            var set = Self.set(0, 60)
            set.on = false
            set.transpose = up
            let y = Tuner.corrected([x], tuning: set, key: Key(0, .major))[0]
            let real = colour(singer(tune.map { $0 + up }))
            let wrong = colour(singer(tune.map { $0 + up }, formants: [620, 1180, 2600].map { $0 * Float(pow(2, up / 12)) }))
            #expect(far(colour(y), real) < far(colour(y), wrong) * 0.7, "\(up): \(far(colour(y), real)) \(far(colour(y), wrong))")
            let v = VoiceAnalysis.notes(VoiceAnalysis.track(y)).filter { $0.end - $0.start > 0.2 }.map(\.pitch)
            #expect(v.count == tune.count && zip(v, tune).allSatisfy { abs($0 - $1 - up) < 0.15 }, "\(up): \(v)")
        }
        var set = Self.set(0, 60)
        set.formant = -4
        let y = Tuner.corrected([x], tuning: set, key: Key(0, .major))[0]
        let big = colour(singer(tune, formants: [620, 1180, 2600].map { $0 * Float(pow(2, -4.0 / 12)) }))
        #expect(far(colour(y), big) < far(colour(y), colour(x)), "\(far(colour(y), big)) \(far(colour(y), colour(x)))")
    }
}
struct SibilanceTests {
    /// A sung note with two S sounds after it, one as loud as the singing and one that's fine.
    static func words() -> [Float] {
        var g = Dice(seed: 3)
        var hp = SVF()
        hp.set(6500, 0.7)
        let v = singer([57, 57, 57, 57, 57, 57], gap: 0.2)
        return v.indices.map { i in
            let t = Double(i) / engineRate
            let n = hp.tick(Float.random(in: -1...1, using: &g)).hp
            let s: Float = (0.33..<0.46).contains(t) ? 0.35 : (0.83..<0.96).contains(t) ? 0.012 : 0
            return v[i] + n * s
        }
    }
    static func top(_ x: [Float], _ a: Double, _ b: Double) -> Float {
        var f = SVF()
        f.set(5000, 0.7)
        let y = x.map { f.tick($0).hp }[Int(a * engineRate)..<Int(b * engineRate)]
        return 10 * log10(y.reduce(0) { $0 + $1 * $1 } / Float(y.count) + 1e-12)
    }
    @Test func onlyTheSharpSGoesDown() {
        let x = Self.words()
        let y = Repair.ess(x, 0.6)
        #expect(Self.top(y, 0.35, 0.44) < Self.top(x, 0.35, 0.44) - 8, "\(Self.top(x, 0.35, 0.44)) \(Self.top(y, 0.35, 0.44))")
        #expect(Self.top(y, 0.35, 0.44) > -60, "still an S")
        #expect(abs(Self.top(y, 0.85, 0.94) - Self.top(x, 0.85, 0.94)) < 0.5, "the soft one stays")
        for i in Int(1.02 * engineRate)..<Int(1.25 * engineRate) { #expect(abs(x[i] - y[i]) < 1e-4) }
        #expect(Repair.ess(x, 0) == x)
    }
    /// A miss of nearly a semitone is no character. At 60% it once stayed 40 cents off.
    @Test func bigMissesArePulledIn() {
        #expect(abs(Tuner.pull(0.98, 0.6)) > 0.77 && abs(Tuner.pull(0.1, 0.6) - 0.06) < 1e-9)
        #expect(Tuner.pull(0.9, 0) == 0 && Tuner.pull(-0.9, 1) == -0.9)
        for d in stride(from: -1.0, through: 1, by: 0.05) {
            var last = 0.0
            for s in stride(from: 0.0, through: 1, by: 0.05) {
                let v = abs(Tuner.pull(d, s))
                #expect(v >= last - 1e-9 && v <= abs(d) + 1e-9, "\(d) \(s)")
                last = v
            }
        }
        // Halfway between A and B: over an A minor chord it's an A, over E minor a B.
        let am = Chord(root: 9, suffix: "m")
        let em = Chord(root: 4, suffix: "m")
        #expect(Tuner.target(46.01, .key, Key(9, .minor), am) == 45 && Tuner.target(45.95, .key, Key(9, .minor), em) == 47)
        #expect(Tuner.target(46.6, .key, Key(9, .minor), am) == 47, "clearly a B stays one")
    }
}
struct DeEsserTests {
    /// How much a tone goes down, in decibels, once the effect has settled.
    static func down(_ hz: Double, level: Double, _ set: [String: Double]) -> Double {
        let e = EffectKind.all.first { $0.id == "deess" }!
        let n = 48000
        let x = (0..<n).map { Float(sin(2 * .pi * hz * Double($0) / engineRate) * pow(10, level / 20)) }
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: 1, channels: 1)]
        s.tracks = [
            Track(id: "v", name: "V", kind: .audio, effects: [EffectSlot(e.id, set)], volume: 0), Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        let st = AudioStore()
        st.insert("f", [x])
        s.newRecording(AudioClip(name: "a", start: 0, length: 2, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120), on: "v", at: 0, name: "a")
        func loud(_ s: Song) -> Double {
            let y = Exporter.render(s, store: st, tail: 0)[0][24_000..<44_000]
            return 10 * log10(y.reduce(0.0) { $0 + Double($1 * $1) } / Double(y.count) + 1e-12)
        }
        let with = loud(s)
        s.tracks[0].effects = []
        return loud(s) - with
    }
    /// It used to leave an S at the frequency it was set to exactly as loud as before, however far it was turned up.
    @Test func anSGoesDownWhereItIs() {
        for (f, hz) in [(8000.0, 8000.0), (8000, 6500), (8000, 11000), (6200, 6200), (6200, 9000)] {
            let d = Self.down(hz, level: -10, ["freq": f, "threshold": -30, "amount": 0.6])
            #expect(d > 5 && d < 14.5, "set to \(f), at \(hz): \(d)")
        }
        #expect(Self.down(8000, level: -10, ["freq": 8000, "threshold": -30, "amount": 0.9]) > Self.down(8000, level: -10, ["freq": 8000, "threshold": -30, "amount": 0.3]) + 3)
        #expect(abs(Self.down(400, level: -10, ["freq": 6200, "threshold": -30, "amount": 1])) < 0.3, "the body of the voice stays")
        #expect(abs(Self.down(8000, level: -45, ["freq": 8000, "threshold": -30, "amount": 1])) < 0.1, "a soft one stays")
    }
    /// A click of the mouth is over in a few thousandths of a second, and has to be gone, not half as loud.
    @Test func mouthClicksGoAway() {
        var x = singer([57, 0, 57, 0, 57])
        let clean = x
        let at = Int(0.75 * engineRate)
        for i in 0..<90 { x[at + i] += Float(sin(Double(i) * 0.9) * exp(-Double(i) / 25)) * 0.12 }
        let y = Repair.smooth(x, 1)
        func peak(_ v: [Float]) -> Float { v[at - 100..<at + 300].map(abs).max()! }
        #expect(peak(x) > 0.06 && peak(y) < peak(x) * 0.2, "\(peak(x)) \(peak(y)) \(peak(clean))")
    }
}
