import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Every main control of every sound has to be heard. "Width" on a sound with one voice per note once did nothing, and Claude turned it up for nothing.
@Suite struct KnobTests {
    static func play(_ p: Preset, _ turned: [Int: Double]) -> [[Float]] {
        var s = Song(name: "k", tempo: 120, key: Key(0, .minor))
        var x = Sound(preset: p.name)
        for (i, v) in turned { p.turn(i, to: v, &x) }
        s.tracks = [
            Track(id: "t", name: "t", kind: p.isDrums ? .drums : .instrument, sound: x),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        s.sections = [Section(id: "a", name: "a", bars: 2)]
        s.arrangement = [SectionUse(section: "a")]
        if p.isDrums {
            var k = Part()
            for q in [36, 38, 39, 42, 46] {
                let r = Rhythm(id: "r\(q)", name: "r", length: 4, hits: [Hit(Double(q % 4), velocity: 0.8)])
                s.rhythms.append(r)
                k.lanes.append(Lane(name: "\(q)", steps: [NoteStep([q])], rhythm: r.id))
            }
            s.sections[0].parts["t"] = k
        } else {
            let low = p.category == "Bass" ? 36 : 60
            let r = Rhythm(
                id: "r", name: "r", length: 8,
                hits: [Hit(0, velocity: 0.7, length: 1), Hit(1.5, velocity: 0.7, length: 0.04), Hit(2, velocity: 0.9, length: 3)])
            s.rhythms = [r]
            s.sections[0].parts["t"] = Part(lanes: [
                Lane(
                    steps: [NoteStep([low]), NoteStep([low + 5]), NoteStep([low + 3, low + 7])], rhythm: "r",
                    articulation: Articulation(.played), follow: .off)
            ])
        }
        return Exporter.render(s, store: AudioStore(), tail: 1)
    }
    /// How much of the sound changes, in dB against the sound itself.
    static func change(_ a: [[Float]], _ b: [[Float]]) -> Double {
        var d = 0.0
        var e = 1e-12
        for c in 0..<2 {
            for i in 0..<min(a[c].count, b[c].count) {
                d += pow(Double(a[c][i] - b[c][i]), 2)
                e += pow(Double(a[c][i]), 2)
            }
        }
        return 10 * log10(d / e + 1e-12)
    }
    @Test func everyMainControlIsHeard() async {
        let bad = await withTaskGroup(of: [String].self) { g in
            for p in Library.presets {
                g.addTask {
                    let rest = Self.play(p, [:])
                    guard Self.change(rest, rest.map { $0.map { _ in 0 } }) > -1 else { return ["\(p.name): silent"] }
                    return p.macros.indices.compactMap { i in
                        let d = max(Self.change(rest, Self.play(p, [i: 0])), Self.change(rest, Self.play(p, [i: 1])))
                        return d > -45 ? nil : "\(p.name) (\(p.category)) \(p.macros[i].name): \(Int(d)) dB"
                    }
                }
            }
            return await g.reduce(into: []) { $0 += $1 }
        }
        #expect(bad.isEmpty, "\(bad.count):\n\(bad.sorted().joined(separator: "\n"))")
    }
    /// Width leaves what a single speaker plays as it was, and doesn't touch the bass.
    @Test func widthIsGoneInMono() throws {
        for n in ["Dark Pluck", "Juno Chorus Pad", "Square Lead"] {
            var p = Library.preset(n)
            p.effects = []
            let i = try #require(p.macros.firstIndex { $0.name == "Width" })
            let a = Self.play(p, [:])
            let b = Self.play(p, [i: 1])
            func mono(_ x: [[Float]]) -> [[Float]] {
                let m = zip(x[0], x[1]).map { ($0 + $1) / 2 }
                return [m, m]
            }
            #expect(Self.change(mono(a), mono(b)) < -60, "\(n): \(Self.change(mono(a), mono(b)))")
            let side = zip(b[0], b[1]).reduce(0.0) { $0 + pow(Double($1.0 - $1.1) / 2, 2) }
            let mid = zip(b[0], b[1]).reduce(0.0) { $0 + pow(Double($1.0 + $1.1) / 2, 2) }
            #expect(side / (side + mid) > 0.12, "\(n): \(side / (side + mid))")
        }
    }
    /// Somebody turned Width in vain in an old song. It mustn't sound different one day.
    @Test func whatNeverWorkedStaysQuiet() {
        for (n, k) in [("Dark Pluck", "Width"), ("Super Saw", "Glide"), ("Donk Bass", "Growl")] {
            let p = Library.preset(n)
            let i = p.macros.firstIndex { $0.name == k }!
            let old = p.resolve(Sound(preset: n, macros: [i: 0.9]))
            #expect(old == p.resolve(Sound(preset: n)), "\(n)")
            var s = Sound(preset: n, macros: [i: 0.9])
            #expect(p.level(i, s) == 0)
            p.turn(i, to: 0.6, &s)
            #expect(abs(p.level(i, s) - 0.6) < 0.001 && s.macros.isEmpty && p.resolve(s) != old)
        }
    }
    /// A sound that rests stays exactly as it was before these controls learned something.
    @Test func atRestNothingIsAdded() {
        for p in Library.presets where p.specs.contains(where: { $0.id == "wide" }) {
            let v = p.resolve(Sound(preset: p.name))
            #expect(v["wide"] == 0 && v["chordGlide"] == 0, "\(p.name)")
        }
    }
}
