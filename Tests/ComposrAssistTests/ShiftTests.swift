import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

/// Whatever is asked for at bar 1 has to come out just the same 32 bars later, when every place in the request is 32 bars later too. Harmonies and selected notes were counted from the start of their region instead, which nobody notices while a song begins at bar 1.
@Suite struct ShiftTests {
    static let far = 32
    static func song(_ later: Bool, meter: Bool = false) -> Song {
        var s = Song(name: "s", tempo: 120, key: Key(0, .minor))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "808 Kit")), Track(id: "v", name: "Vocals", kind: .audio),
            Track(id: "w", name: "Double", kind: .audio), Track(id: "reverb", name: "Reverb", kind: .bus),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        s.files = [AudioFile(id: "f", name: "f", seconds: 40, channels: 1), AudioFile(id: "g", name: "g", seconds: 40, channels: 1)]
        let b = later ? far : 0
        // 32 bars of 3/4 before the block, which itself is in 4/4.
        if meter {
            s.meterTop = 3
            s.meterTrack = [MeterChange(beat: 96, top: 4, bottom: 4)]
        }
        _ = try! Changes.apply(
            [
                [
                    "op": "notes", "track": "Keys", "bar": .number(Double(1 + b)), "bars": 4,
                    "notes": .string(move("1:1 C4 1, 1:3 Eb4 1.5, 2:1 [C4 G4] 2, 3:2.5 D4 0.5, 4:1 Bb3 3", b)),
                ],
                [
                    "op": "drums", "track": "Drums", "bar": .number(Double(1 + b)), "bars": 4,
                    "lines": ["Kick": "X...x...X.x.....", "Snare": "....X.......X..o"],
                ],
                ["op": "chords", "bar": .number(Double(1 + b)), "chords": "Cm | Ab | Fm | G"],
            ], to: &s, Focus())
        for (t, f) in [("v", "f"), ("w", "g")] {
            var c = AudioClip(
                id: "c\(t)", name: "Take", start: 0, length: 16,
                takes: [Take(id: "1\(t)", name: "Take 1", file: f, offset: 1), Take(id: "2\(t)", name: "Take 2", file: f, offset: 12)],
                tempo: 120, stretch: .voice)
            c.comp = [CompSpan(start: 0, take: "1\(t)")]
            s.newRecording(c, on: t, at: meter ? 96 : Double(b * 4), name: "Take")
        }
        s.lyrics = "eins zwei drei\nvier fünf sechs"
        return s
    }
    /// "3:2.5" and "9-16" moved by so many bars.
    static func move(_ t: String, _ b: Int) -> String {
        var o = t.replacing(#/(^|[^\d.:])(\d+):(\d)/#) { "\($0.1)\(Int($0.2)! + b):\($0.3)" }
        o = o.replacing(#/^(\d+)-(\d+)(, )?(\d+)?-?(\d+)?$/#) { m in
            "\(Int(m.1)! + b)-\(Int(m.2)! + b)" + (m.4.map { ", \(Int($0)! + b)" } ?? "") + (m.5.map { "-\(Int($0)! + b)" } ?? "")
        }
        return o
    }
    static func moved(_ j: JSON, _ b: Int, key: String = "") -> JSON {
        switch j {
        case .object(let o): return .object(Dictionary(uniqueKeysWithValues: o.map { ($0.key, moved($0.value, b, key: $0.key)) }))
        case .array(let l): return .array(l.map { moved($0, b, key: key) })
        case .number(let n):
            return ["bar", "to_bar", "start_bar", "end_bar", "split_at", "loop_to", "land_on", "at", "from", "to"].contains(key)
                ? .number(n + Double(b)) : j
        case .string(let t): return ["track", "op", "do", "name", "mode"].contains(key) ? j : .string(move(t, b))
        default: return j
        }
    }
    /// Everything that lies on the tracks, counted from the first bar of the block.
    static func facts(_ s: Song, _ b: Int) -> [String] {
        let z = s.beat(bar: Double(b + 1))
        var o: [String] = []
        for t in s.tracks {
            for p in s.regions(on: t.id) {
                guard let x = s.section(p.use.section), let q = x.parts[t.id] else { continue }
                o.append("\(t.name) \(p.start - z) \(p.length) skip \(p.skip) mute \(p.use.muted == true)")
                for n in NoteEdit.solid(q, in: SectionContext(song: s, section: x), rhythms: s.rhythms, feels: s.feels) {
                    o.append(String(format: "  %@ %.3f %.3f %.2f", "\(n.pitch)", n.time, n.length ?? -1, n.velocity))
                }
                for var c in q.clips {
                    c.id = ""
                    c.harmonies?.voices.indices.forEach { c.harmonies!.voices[$0].id = "" }
                    o.append("  \(c)".replacing(#/id: "[^"]*"/#, with: ""))
                }
                for c in q.controls ?? [] { o.append("  \(c.kind) \(c.points.map { "\($0.beat) \($0.value)" })") }
            }
            for l in t.automation ?? [] {
                o.append("\(t.name) \(l.target) \(l.points.filter { $0.beat >= z - 0.01 }.map { "\($0.beat - z) \($0.value)" })")
            }
        }
        o.append("chords \((s.harmony ?? []).filter { $0.beat >= z }.map { "\($0.beat - z) \($0.chord.symbol(flats: true))" })")
        o.append("parts \((s.markers ?? []).map { "\($0.name) \($0.at - z) \($0.length)" })")
        o.append("words \(Lyrics.cues(s.lyrics ?? "", s.barLines).map { "\($0.line) \($0.beat - z)" })")
        return o
    }
    static let requests: [JSON] = [
        ["op": "notes", "track": "Keys", "bar": 2, "notes": "2:1 F4 1, 2:3 G4 1", "mode": "add"],
        ["op": "notes", "track": "Keys", "bar": 2, "notes": "2:2 F4 1", "from": "2:1", "to": "3:1"],
        ["op": "notes", "track": "Keys", "bar": 1, "notes": "2:1 C4 2", "mode": "remove"],
        ["op": "hits", "track": "Drums", "bar": 3, "drum": "Snare", "hits": "3:1 v120, 3:2.5 v50, 4:4 r3", "mode": "add"],
        ["op": "drums", "track": "Drums", "bar": 1, "bars": 4, "lines": ["Closed hat": "x.x.x.x."]],
        ["op": "edit_notes", "track": "Keys", "bar": 1, "do": "strum_up", "from": "2:1", "to": "3:1"],
        ["op": "edit_notes", "track": "Keys", "bar": 1, "do": "fit_to_key", "from": "1:1", "to": "3:1"],
        ["op": "edit_notes", "track": "Keys", "bar": 1, "do": "reverse", "from": "2:1", "to": "4:1"],
        ["op": "controllers", "track": "Keys", "bar": 1, "pitch_bend": "1:1 0, 2:2 -2", "sustain": "1:1 down, 3:4 up"],
        ["op": "quantize", "track": "Keys", "bar": 1, "grid": "1/8"], ["op": "velocity", "track": "Keys", "bar": 1, "amount": 80],
        ["op": "move_notes", "track": "Keys", "bar": 1, "semitones": 3, "beats": 1],
        ["op": "groove", "track": "Drums", "bar": 1, "swing": 60],
        ["op": "chords", "bar": 2, "chords": "Eb | Bb"], ["op": "region", "track": "Keys", "bar": 1, "split_at": "3:2"],
        ["op": "region", "track": "Keys", "bar": 1, "to_bar": 6],
        ["op": "region", "track": "Keys", "bar": 1, "to_bar": "6:2.5", "copy": true],
        ["op": "region", "track": "Vocals", "bar": 1, "land_on": "7:2"], ["op": "region", "track": "Drums", "bar": 1, "loop_to": 9],
        ["op": "region", "track": "Vocals", "bar": 1, "start_bar": "1:3", "end_bar": "4:2"],
        ["op": "region", "track": "Vocals", "bar": 2, "mute": true],
        ["op": "time", "from": 2, "to": 3, "tracks": ["Keys", "Vocals"], "do": "copy", "at": [6, "8:3"]],
        ["op": "time", "from": "2:1", "to": "2:3", "tracks": ["Vocals"], "do": "clear"],
        ["op": "time", "from": 2, "to": 4, "do": "delete"],
        ["op": "time", "from": 1, "to": 3, "do": "repeat", "times": 2], ["op": "time", "do": "insert", "at": 3, "bars": 2],
        ["op": "time", "from": 2, "to": 3, "tracks": ["Drums"], "do": "move", "at": 7], ["op": "time", "from": 2, "to": 3, "do": "split"],
        ["op": "parts", "add": [["name": "Hook", "bar": 2, "bars": 2]]],
        ["op": "automate", "track": "Keys", "target": "volume", "points": "1:1 -20, 3:1 0, 4:2 -6"],
        ["op": "automate", "track": "Vocals", "target": "Reverb send", "points": "2:1 10, 3:3 60"],
        ["op": "recording", "track": "Vocals", "bar": 1, "use_takes": [["take": "Take 2", "from": "2:1", "to": "3:3"]]],
        [
            "op": "recording", "track": "Vocals", "bar": 1,
            "level_at": [["from": "2:1", "to": "2:3", "level": -6], ["from": "3:1", "to": "3:2", "level": "silent"]],
        ],
        ["op": "recording", "track": "Vocals", "bar": 1, "tune": ["on": true, "notes": "2:1 C4, 3:2.5 Eb4"]],
        ["op": "recording", "track": "Vocals", "bar": 1, "harmonies": [["steps": 2]], "harmonies_bars": "2-3"],
        ["op": "recording", "track": "Vocals", "bar": "all", "harmonies": [["steps": 2]], "harmonies_bars": "1-1, 3-4"],
        ["op": "recording", "track": "Vocals", "bar": "2:3", "fade_out": "300 ms", "level": -3],
        ["op": "recording", "track": "Vocals", "bar": 1, "bars": 2],
        ["op": "recording", "track": "Vocals", "bar": 1, "reverse": true], ["op": "recording", "track": "Vocals", "bar": 1, "tempo": 100],
        ["op": "recording", "track": "Double", "bar": 1, "align_to": "Vocals", "align_amount": 70],
        ["op": "lyrics", "mode": "cues", "cues": ["1": "1:2", "2": "3:1.5"]],
        ["op": "guide", "lines": ["1": "1:1 E3 0.5, 1:1.5 G3 1, 1:3 A3 1"]],
        ["op": "note_length", "track": "Keys", "bar": 1, "length": "staccato"], ["op": "clear", "track": "Keys", "bar": 1],
        ["op": "drum_row", "track": "Drums", "bar": 1, "drum": "Kick", "muted": true],
    ]
    @Test(arguments: [false, true]) func theSameFurtherOn(_ meter: Bool) {
        for (i, r) in Self.requests.enumerated() {
            var a = Self.song(false)
            var b = Self.song(true, meter: meter)
            #expect(Self.facts(a, 0) == Self.facts(b, Self.far))
            let x = Result { try Changes.apply([r], to: &a, Focus()) }
            let y = Result { try Changes.apply([Self.moved(r, Self.far)], to: &b, Focus()) }
            let what = "\(i) \(r["op"].text ?? "") \(String(decoding: r.data, as: UTF8.self).prefix(150))"
            switch (x, y) {
            case (.success(let p), .success(let q)):
                let (f, g) = (Self.facts(a, 0), Self.facts(b, Self.far))
                #expect(f == g, "\(what)\n- \(f.filter { !g.contains($0) }.prefix(3))\n+ \(g.filter { !f.contains($0) }.prefix(3))")
                #expect(p.count == q.count && f != Self.facts(Self.song(false), 0), "\(what): changed nothing that's compared")
            case (.failure(let e), _): Issue.record("\(what): \(e)")
            case (_, .failure(let e)): Issue.record("only further on: \(what): \(e)")
            }
        }
    }
    /// The same in reading: only the bar numbers may differ.
    @Test(arguments: [false, true]) func readsTheSameFurtherOn(_ meter: Bool) {
        /// Bar numbers counted from the block.
        func plain(_ t: String, _ b: Int) -> String {
            var o = t.replacing(#/(\d+):(\d)/#) { "\(Int($0.1)! - b):\($0.2)" }
            o = o.replacing(#/bars? ([\d., –-]*\d)/#) { m in
                "bars " + m.1.replacing(#/[\d.]+/#) { Notation.short(Double($0.0)! - Double(b), 2) }
            }
            return o
        }
        var read = 0
        for r in Self.requests {
            var a = Self.song(false)
            var b = Self.song(true, meter: meter)
            guard (try? Changes.apply([r], to: &a, Focus())) != nil, (try? Changes.apply([Self.moved(r, Self.far)], to: &b, Focus())) != nil
            else { continue }
            for t in ["k", "d", "v", "w"] {
                func text(_ s: Song, _ from: Int) -> String {
                    guard let k = s.track(t) else { return "" }
                    return plain(Describe.regions(s, track: k, from: s.beat(bar: Double(from + 1)), to: s.beat(bar: Double(from + 1)) + 64), from)
                }
                let (x, y) = (text(a, 0), text(b, Self.far))
                read += x.count
                #expect(
                    x == y,
                    "\(r["op"].text ?? ""): \(zip(x.split(separator: "\n"), y.split(separator: "\n")).filter { $0 != $1 }.prefix(2).map { "\($0.0.prefix(400))\n  \($0.1.prefix(400))" })"
                )
            }
        }
        #expect(read > 20_000, "\(read)")
    }
}
