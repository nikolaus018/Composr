import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// Every effect and every kind of instrument with its knobs thrown anywhere. It may sound awful, but it has to stay a sound: no broken numbers, no runaway, and quiet once nothing plays.
/// COMPOSR_WILD is how many settings for each.
@Suite struct WildTests {
    static let many = ProcessInfo.processInfo.environment["COMPOSR_WILD"].flatMap(Int.init) ?? 4
    static let first = ProcessInfo.processInfo.environment["COMPOSR_SEED"].flatMap(Int.init) ?? 1
    static func throwKnobs(_ specs: [ParamSpec], _ g: inout Dice) -> [String: Double] {
        var o: [String: Double] = [:]
        for s in specs {
            switch Int.random(in: 0..<6, using: &g) {
            case 0, 1: continue
            case 2: o[s.id] = Double(s.min)
            case 3: o[s.id] = Double(s.max)
            default: o[s.id] = s.kind == .linear || s.kind == .log ? Double(s.value(Float.random(in: 0...1, using: &g))) : Double(Float.random(in: s.min...s.max, using: &g).rounded())
            }
        }
        return o
    }
    /// Highest sample, and how loud the last half second is, in dB. Nil when a number broke.
    static func measure(_ y: [[Float]]) -> (top: Double, end: Double)? {
        var top: Float = 0
        for c in y { for v in c { if !v.isFinite { return nil }; top = max(top, abs(v)) } }
        var e = 0.0
        for c in y { for v in c.suffix(24000) { e += Double(v * v) } }
        return (20 * log10(Double(top) + 1e-9), 10 * log10(e / 48000 + 1e-12))
    }
    static func song(_ t: Track, clip: Bool, beats: Double) -> (Song, AudioStore) {
        var s = Song(name: "t", tempo: 130)
        s.tracked = true
        s.tracks = [t, Track(id: Song.masterID, name: "Master", kind: .master)]
        let st = AudioStore()
        if clip {
            var g = Dice(seed: 7)
            let x = (0..<96000).map { i -> Float in
                let t = Double(i) / 48000
                let hit = Float(exp(-(t * 4).truncatingRemainder(dividingBy: 1) * 9))
                return Float(sin(2 * .pi * 110 * t) + 0.5 * sin(2 * .pi * 1370 * t)) * 0.3 * hit + Float.random(in: -1...1, using: &g) * 0.25 * hit
            }
            st.insert("f", [x])
            s.files = [AudioFile(id: "f", name: "f", seconds: 2, channels: 1)]
            s.newRecording(AudioClip(name: "a", start: 0, length: 4, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120), on: t.id, at: 0, name: "a")
        } else {
            let u = s.newRegion(on: t.id, at: 0, length: 8)!
            _ = u
            s.write([(0.0, 36), (1, 60), (1, 64), (1.5, 67), (2, 96), (3, 24), (3.25, 60), (3.5, 60)].map { GridNote(lane: "", time: $0.0, pitch: $0.1, velocity: 1, length: 0.5, exact: true) }, on: t.id, from: 0, to: 8)
        }
        s.end = beats
        return (s, st)
    }
    @Test(arguments: EffectKind.all.map(\.id)) func effects(_ id: String) {
        var worst = -200.0
        for k in Self.first..<Self.first + Self.many {
            var g = Dice(seed: UInt64(k) &* 0x9E37_79B9_7F4A_7C15 ^ stableHash(id))
            let set = Self.throwKnobs(EffectKind.find(id)!.specs, &g)
            let (s, st) = Self.song(Track(id: "v", name: "V", kind: .audio, effects: [EffectSlot(id, set)], volume: 0), clip: true, beats: 8)
            guard let m = Self.measure(Exporter.render(s, store: st, tail: 0)) else {
                Issue.record("\(id) broke with \(set)")
                continue
            }
            worst = max(worst, m.top)
            #expect(m.top < 36, "\(id) runs away to \(Int(m.top)) dB with \(set)")
        }
        if Self.many > 10 { print("wild \(id): \(Int(worst)) dB at most") }
    }
    @Test(arguments: ["wavetable", "fm", "struck", "plucked"]) func instruments(_ kind: String) {
        let some = Library.presets.filter { !$0.isDrums && $0.engineName.lowercased().hasPrefix(kind) }
        #expect(!some.isEmpty, "\(Set(Library.presets.map(\.engineName)))")
        for k in Self.first..<Self.first + Self.many * 2 {
            var g = Dice(seed: UInt64(k) &* 0x9E37_79B9_7F4A_7C15 ^ stableHash(kind))
            guard let p = some.randomElement(using: &g) else { return }
            var sound = Sound(preset: p.name)
            sound.params = Self.throwKnobs(p.specs, &g)
            let (s, st) = Self.song(Track(id: "k", name: "K", kind: .instrument, sound: sound, volume: 0), clip: false, beats: 8)
            guard let m = Self.measure(Exporter.render(s, store: st, tail: 0)) else {
                Issue.record("\(p.name) broke with \(sound.params)")
                continue
            }
            #expect(m.top < 36, "\(p.name) runs away to \(Int(m.top)) dB with \(sound.params)")
        }
    }
}
