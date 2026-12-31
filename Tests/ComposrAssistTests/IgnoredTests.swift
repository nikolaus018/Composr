import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

/// A field that's accepted and then ignored is worse than an error: the assistant tells the musician that it's done. An effect's values were dropped that way, and a bounce of one bar took sixteen.
@Suite struct IgnoredTests {
    static let good: [JSON] =
        ShiftTests.requests + [
            ["op": "song", "tempo": 100], ["op": "add_track", "name": "New", "sound": "Grand Piano"],
            ["op": "edit_track", "track": "Keys", "volume": -5],
            ["op": "duplicate_track", "track": "Keys"], ["op": "sound", "track": "Keys", "set": ["Brightness": 30]],
            ["op": "layer", "track": "Keys", "sound": "Dark Pad"],
            ["op": "effect", "track": "Keys", "effect": "Reverb", "set": ["Mix": 20]],
            ["op": "note_effect", "track": "Keys", "effect": "Arpeggiator"], ["op": "tempo_track", "changes": [["bar": 3, "tempo": 90]]],
            ["op": "key_track", "changes": [["bar": 3, "key": "D minor"]]],
            ["op": "meter_track", "changes": [["bar": 3, "meter": "3/4"]]],
            ["op": "alternative", "track": "Keys", "do": "new", "name": "B"], ["op": "vocal_preset", "track": "Vocals", "preset": "Clean"],
            ["op": "drum_track", "track": "Drums", "drum": "Snare"], ["op": "lyrics", "mode": "insert", "line": 1, "text": "neu"],
            ["op": "add_pattern", "name": "New", "bars": 2], ["op": "edit_pattern", "pattern": "Loop", "bars": 4],
            ["op": "delete_pattern", "pattern": "Other"], ["op": "copy_part", "track": "Keys", "from": "Loop", "to": "Other"],
            ["op": "mute_part", "track": "Keys", "pattern": "Loop", "muted": true],
            ["op": "playlist", "blocks": [["pattern": "Loop", "bar": 11, "bars": 2]]],
            ["op": "edit_block", "pattern": "Loop", "bar": 9, "to_bar": 13], ["op": "delete_track", "track": "Keys"],
            ["op": "chain", "track": "Keys", "from": "Vocals"],
        ]
    /// Patterns only live inside the request that makes them.
    static func before(_ op: String) -> [JSON] {
        guard ["add_pattern", "edit_pattern", "delete_pattern", "copy_part", "mute_part", "playlist", "edit_block"].contains(op) else {
            return []
        }
        let made: [JSON] = [
            ["op": "add_pattern", "name": "Loop", "bars": 2],
            ["op": "notes", "track": "Keys", "pattern": "Loop", "notes": "1:1 C4 1, 2:1 D4 1"],
            ["op": "add_pattern", "name": "Other", "bars": 2], ["op": "notes", "track": "Keys", "pattern": "Other", "notes": "1:1 E4 1"],
        ]
        return op == "edit_block" ? made + [["op": "playlist", "blocks": [["pattern": "Loop", "bar": 9, "bars": 2]]]] : made
    }
    @Test func nonsenseIsNeverIgnored() {
        var silent: [String: Set<String>] = [:]
        var tried = 0
        for r in Self.good {
            guard let o = r.object, let op = o["op"]?.text, let keys = Changes.all[op]?.keys else { continue }
            var plain = ShiftTests.song(false)
            do { try Changes.apply(Self.before(op) + [r], to: &plain, Focus()) } catch {
                Issue.record("\(op) doesn't work by itself: \(error)")
                continue
            }
            func all(_ s: Song) -> String {
                var l = ShiftTests.facts(s, 0)
                for t in s.tracks {
                    l.append("\(t.name) \(t.group ?? "") \(t.notes ?? "") \(t.volume) \(t.pan) \(t.mute) \(t.solo) \(t.sends)")
                    for e in t.effects { l.append("\(e.type) \(e.params) \(e.bypass)") }
                    l.append(String(describing: t.sound?.params) + String(describing: t.sound?.macros))
                    for n in t.noteEffects ?? [] { l.append("\(n.params)") }
                }
                for x in s.sections {
                    l.append(x.name)
                    for p in x.parts.values { l.append("\(p.lanes.map(\.name))") }
                }
                l.append("\(s.tempo) \(s.key) \(s.lyrics ?? "") \(s.notes)")
                l.append(String(describing: s.tempoTrack) + String(describing: s.keyTrack) + String(describing: s.meterTrack))
                return l.joined(separator: "\n")
            }
            // A name for saved settings lands on the shelf and not in the song.
            for k in keys where o[k] == nil && !(op == "effect" && ["save_settings", "add"].contains(k)) {
                for (name, v) in [
                    ("words", "complete nonsense"), ("an object", ["zzz": 1]), ("a huge number", -987_654), ("a list", ["zzz", "yyy"]),
                ] as [(String, JSON)] {
                    var q = o
                    q[k] = v
                    var s = ShiftTests.song(false)
                    tried += 1
                    if let said = try? Changes.apply(Self.before(op) + [.object(q)], to: &s, Focus()), all(s) == all(plain),
                        !said.joined().contains("\"\(k)\"")
                    {
                        silent["\(op) · \(k)", default: []].insert(name)
                    }
                }
            }
        }
        #expect(tried > 1500, "\(tried)")
        for (k, v) in silent.sorted(by: { $0.key < $1.key }) { Issue.record("ignored: \(k): \(v.sorted().joined(separator: ", "))") }
    }
    /// What did nothing is said, and what did something isn't called useless.
    @Test func tellsWhatDidNothing() throws {
        for r in Self.good {
            var s = ShiftTests.song(false)
            let said = try Changes.apply(Self.before(r["op"].text ?? "") + [r], to: &s, Focus()).joined()
            #expect(!said.contains("did nothing here"), "\(r["op"].text ?? ""): \(said)")
        }
        var s = ShiftTests.song(false)
        let r: JSON = ["op": "parts", "add": [["name": "Hook", "bar": 2, "bars": 2]], "to": "Refrain", "move": "", "to_bar": .null]
        let said = try Changes.apply([r], to: &s, Focus()).joined()
        #expect(said.contains("\"to\" did nothing here"), "\(said)")
    }
    /// False isn't a wish to empty the notepad, and tuning that should go off isn't passed over.
    @Test func falseIsNotAValue() throws {
        var s = ShiftTests.song(false)
        try Changes.apply([["op": "song", "notes": ["one", "two"]]], to: &s, Focus())
        _ = try? Changes.apply([["op": "song", "tempo": 99, "notes": false]], to: &s, Focus())
        #expect(s.notes == "one\ntwo" && s.tempo == 99)
        try Changes.apply([["op": "song", "notes": ""]], to: &s, Focus())
        #expect(s.notes == "")
        #expect(throws: AssistError.self) {
            try Changes.apply([["op": "recording", "track": "Vocals", "bar": 1, "tune": false]], to: &s, Focus())
        }
    }
    /// Half the strength was asked for on a recording, and it got all of it.
    @Test func quantizeOnARecordingIsYesOrNo() {
        var s = ShiftTests.song(false)
        #expect(throws: AssistError.self) {
            try Changes.apply([["op": "recording", "track": "Vocals", "bar": 1, "quantize": 50]], to: &s, Focus())
        }
        for v in [true, "off", 1, 0, "yes"] as [JSON] {
            #expect(throws: Never.self) {
                try Changes.apply([["op": "recording", "track": "Vocals", "bar": 1, "quantize": v]], to: &s, Focus())
            }
        }
    }
    /// Told one at a time, three slips cost three rounds.
    @Test func tellsAllOfThemAtOnce() {
        var s = ShiftTests.song(false)
        do {
            try Changes.apply(
                [["op": "edit_track", "track": "Keys", "mute": "maybe", "sends": "a lot", "name": ["a": 1]]], to: &s, Focus())
            Issue.record("accepted")
        } catch {
            let t = error.localizedDescription
            #expect(t.contains("\"mute\"") && t.contains("\"sends\"") && t.contains("\"name\" is a word"), "\(t)")
        }
    }
}
