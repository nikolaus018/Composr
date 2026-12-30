import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Every setting of every effect has to be heard, at least somewhere in its range and with some sound.
@Suite struct EffectKnobTests {
    /// Drums, a chord, a bass note and something like a voice, loud and quiet, a little different on both sides.
    static let sound: [[Float]] = {
        let n = Int(engineRate * 3)
        var noise = Noise(7)
        var l = [Float](repeating: 0, count: n)
        var r = l
        for i in 0..<n {
            let t = Double(i) / engineRate
            let beat = t.truncatingRemainder(dividingBy: 0.5)
            let kick = sin(2 * .pi * (50 + 90 * exp(-beat * 40)) * beat) * exp(-beat * 14) * 0.6
            let hat = t.truncatingRemainder(dividingBy: 0.25)
            let hiss = Double(noise.next()) * exp(-hat * 60) * 0.25
            var chord = 0.0
            for f in [220.0, 277.2, 329.6] { chord += sin(2 * .pi * f * t) * 0.08 + sin(2 * .pi * f * 3 * t) * 0.02 }
            let on = t > 1 && t < 2.2 ? 1.0 : 0.08
            let say =
                (sin(2 * .pi * 150 * t) + 0.5 * sin(2 * .pi * 300 * t) + 0.3 * sin(2 * .pi * 900 * t) + 0.15 * sin(2 * .pi * 6500 * t))
                * 0.18 * on
            l[i] = Float(kick + hiss + chord * 1.2 + say)
            r[i] = Float(kick + hiss * 0.7 + chord * 0.8 + say)
        }
        return [l, r]
    }()
    /// Words with pauses, fading out: what a gate opens and closes on.
    static let words: [[Float]] = {
        let x = (0..<Int(engineRate * 3)).map { i -> Float in
            let t = Double(i) / engineRate
            let w = t.truncatingRemainder(dividingBy: 0.6)
            return Float(sin(2 * .pi * 200 * t) * 0.5 * min(1, w * 60) * exp(-w * 9))
        }
        return [x, x]
    }()
    static func through(_ type: String, _ set: [String: Double], _ x: [[Float]]) -> [[Float]] {
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: Double(x[0].count) / engineRate, channels: 2)]
        s.tracks = [
            Track(id: "v", name: "V", kind: .audio, effects: [EffectSlot(type, set)], volume: 0),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        let st = AudioStore()
        st.insert("f", x)
        s.newRecording(
            AudioClip(name: "a", start: 0, length: 6, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120), on: "v", at: 0,
            name: "a")
        return Exporter.render(s, store: st, tail: 1)
    }
    static func change(_ a: [[Float]], _ b: [[Float]]) -> Double { KnobTests.change(a, b) }
    @Test func everySettingIsHeard() async {
        let bad = await withTaskGroup(of: [String].self) { g in
            for k in EffectKind.all {
                g.addTask {
                    var o: [String] = []
                    // Starting again is only heard when it's switched off on the way, which its own test does.
                    for s in k.specs where !(k.id == "tapestop" && s.id == "back") {
                        let ends: [Float] =
                            if case .choice(let l) = s.kind { (0..<l.count).map(Float.init) } else {
                                [s.min, s.max, s.value(0.33), s.value(0.7)]
                            }
                        // On its own, and with everything else turned up or down, because some settings wait for another one.
                        var best = -200.0
                        search: for (base, x) in [
                            (Float(-1), Self.sound), (0.75, Self.sound), (0.3, Self.sound), (1, Self.sound), (-1, Self.words),
                            (0.6, Self.words), (0.5, Self.words),
                        ] {
                            var p: [String: Double] = [:]
                            if base >= 0 {
                                for q in k.specs where q.id != s.id {
                                    switch q.kind {
                                    case .linear, .log: p[q.id] = Double(q.value(base))
                                    case .toggle: p[q.id] = base > 0.5 ? 1.0 : 0.0
                                    case .choice(let l): p[q.id] = Double(Int(Float(l.count - 1) * base))
                                    case .integer: p[q.id] = Double(q.value(base).rounded())
                                    }
                                }
                                if p["mix"] != nil { p["mix"] = 1 }
                            }
                            let y = ends.map { v in Self.through(k.id, p.merging([s.id: Double(v)]) { $1 }, x) }
                            for a in y.indices { for b in y.indices where b > a { best = max(best, Self.change(y[a], y[b])) } }
                            if best > -45 { break search }
                        }
                        if best <= -45 { o.append("\(k.name) · \(s.name) (\(s.id)): \(Int(best)) dB") }
                    }
                    return o
                }
            }
            return await g.reduce(into: []) { $0 += $1 }
        }
        #expect(bad.isEmpty, "\(bad.count):\n\(bad.sorted().joined(separator: "\n"))")
    }
}
