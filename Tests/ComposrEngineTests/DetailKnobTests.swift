import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// The details under the main controls: every one has to be heard with some sound of its kind, and every pad of every kit has to answer to all of its own.
@Suite struct DetailKnobTests {
    static func change(_ a: [[Float]], _ b: [[Float]]) -> Double { KnobTests.change(a, b) }
    static func play(_ p: Preset, _ set: [String: Double], pads: [Int] = [36]) -> [[Float]] {
        var s = Song(name: "k", tempo: 120, key: Key(0, .minor))
        s.tracks = [
            Track(id: "t", name: "t", kind: p.isDrums ? .drums : .instrument, sound: Sound(preset: p.name, params: set)),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        s.sections = [Section(id: "a", name: "a", bars: 2)]
        s.arrangement = [SectionUse(section: "a")]
        if p.isDrums {
            let r = Rhythm(id: "r", name: "r", length: 4, hits: [Hit(0, velocity: 0.8), Hit(1.5, velocity: 0.4)])
            s.rhythms = [r]
            s.sections[0].parts["t"] = Part(lanes: pads.map { Lane(name: "\($0)", steps: [NoteStep([$0])], rhythm: r.id) })
        } else {
            let low = p.category == "Bass" ? 36 : 60
            let r = Rhythm(
                id: "r", name: "r", length: 8,
                hits: [
                    Hit(0, velocity: 0.4, length: 1.2), Hit(1, velocity: 0.9, length: 0.5), Hit(2, velocity: 0.7, length: 0.04),
                    Hit(3, velocity: 1, length: 3),
                ])
            s.rhythms = [r]
            s.sections[0].parts["t"] = Part(lanes: [
                Lane(
                    steps: [NoteStep([low]), NoteStep([low + 12]), NoteStep([low + 5]), NoteStep([low + 3, low + 7])], rhythm: "r",
                    articulation: Articulation(.played), follow: .off)
            ])
        }
        return Exporter.render(s, store: AudioStore(), tail: 1)
    }
    static func ends(_ s: ParamSpec) -> [Double] {
        if case .choice(let l) = s.kind { return (0..<l.count).map(Double.init) }
        return [s.min, s.max, s.value(0.35), s.value(0.7)].map(Double.init)
    }
    @Test func everyDetailIsHeardSomewhere() async {
        // One group of sounds for each way of making them.
        var kinds: [String: [Preset]] = [:]
        for p in Library.presets where !p.isDrums { kinds[p.engineName, default: []].append(p) }
        let bad = await withTaskGroup(of: String?.self) { g in
            for (k, l) in kinds {
                for s in l[0].specs {
                    g.addTask {
                        var best = -200.0
                        // Only sounds that offer it.
                        let own = l.filter { p in p.shown(Sound(preset: p.name)).contains { $0.id == s.id } }
                        let from = own.isEmpty ? l : own
                        let some = stride(from: 0, to: from.count, by: max(1, from.count / 5)).map { from[$0] }
                        // On its own, then with everything that might switch it on.
                        for more in [
                            [:], ["model": 0],
                            [
                                "unison": 3.0, "bLevel": 0.8, "noise": 0.4, "lfoCut": 0.5, "lfo2Pan": 0.8, "lfo2Pitch": 2, "fEnv": 0.6,
                                "pEnv": 12, "sub": 0.5, "drive": 0.4, "mono": 1, "lfoRate": 6, "trem": 0.8, "vib": 0.6, "autopan": 0.5,
                                "lev4": 0.7, "lev3": 0.7, "lev2": 0.7, "bodyMix": 0.6, "breath": 0.5,
                            ],
                        ] as [[String: Double]] {
                            for p in some {
                                let y = Self.ends(s).map {
                                    Self.play(
                                        p,
                                        more.filter { q in q.key != s.id && p.specs.contains { $0.id == q.key } }.merging([s.id: $0]) { $1 }
                                    )
                                }
                                for i in y.indices { for j in y.indices where j > i { best = max(best, Self.change(y[i], y[j])) } }
                                if best > -45 { return nil }
                            }
                        }
                        return "\(k) · \(s.group) \(s.name) (\(s.id)): \(Int(best)) dB"
                    }
                }
            }
            return await g.reduce(into: [String]()) { if let x = $1 { $0.append(x) } }
        }
        #expect(bad.isEmpty, "\(bad.count):\n\(bad.sorted().joined(separator: "\n"))")
    }
    @Test func everyPadAnswers() async {
        // One kit after the other: only a few are kept ready, and all at once they'd be made anew each time.
        var bad: [String] = []
        for p in Library.presets where p.isDrums {
            guard case .drums(let kit) = p.engine else { continue }
            bad += await withTaskGroup(of: [String].self) { g in
                for pad in kit.pads {
                    g.addTask {
                        let rest = Self.play(p, [:], pads: [pad.pitch])
                        guard rest[0].contains(where: { abs($0) > 0.001 }) else { return ["\(p.name) \(pad.name): silent"] }
                        return ["level", "tune", "decay", "tone", "pan"].compactMap { k in
                            let id = "p\(pad.pitch).\(k)"
                            guard let s = p.specs.first(where: { $0.id == id }) else { return "\(p.name) \(pad.name) \(k): missing" }
                            let d = [Double(s.min), Double(s.max)].map { Self.change(rest, Self.play(p, [id: $0], pads: [pad.pitch])) }
                                .max()!
                            return d > -40 ? nil : "\(p.name) · \(pad.name) \(s.name): \(Int(d)) dB"
                        }
                    }
                }
                return await g.reduce(into: []) { $0 += $1 }
            }
        }
        #expect(bad.isEmpty, "\(bad.count):\n\(bad.sorted().joined(separator: "\n"))")
    }
    @Test func grooveSettingsMoveSomething() {
        func times(_ f: Feel) -> [Double] {
            let r = Rhythm(
                id: "r", name: "r", length: 4, hits: (0..<16).map { Hit(Double($0) / 4 + ($0 % 3 == 1 ? 0.04 : 0), velocity: 0.8) })
            let p = Part(lanes: [Lane(steps: [NoteStep([60])], rhythm: "r", follow: .off)], feel: f.id)
            var s = Song(name: "g", tempo: 120)
            s.sections = [Section(id: "a", name: "a", bars: 2)]
            s.rhythms = [r]
            s.feels = [f]
            let cx = SectionContext(song: s, section: s.sections[0])
            return Resolver.resolve(p, in: cx, rhythms: [r], feels: [f]).flatMap { [$0.start, $0.velocity] }
        }
        func feel(_ g: (inout Feel) -> Void) -> [Double] {
            var f = Feel(id: "f", name: "f", tighten: 1)
            g(&f)
            return times(f)
        }
        let rest = feel { _ in }
        #expect(!rest.isEmpty)
        let some: [(String, [Double])] = [
            ("tighten", feel { $0.tighten = 0 }), ("swing", feel { $0.swing = 66 }),
            ("push", feel { $0.push = 20 }), ("human", feel { $0.human = 20 }), ("humanVelocity", feel { $0.humanVelocity = 0.4 }),
            ("groove", feel { $0.groove = [0, 0.2] }), ("accents", feel { $0.accents = [1, 0.6] }),
        ]
        for (n, x) in some { #expect(x != rest, "\(n)") }
        #expect(
            feel {
                $0.swing = 66
                $0.swingGrid = 0.5
            } != feel { $0.swing = 66 })
    }
}
