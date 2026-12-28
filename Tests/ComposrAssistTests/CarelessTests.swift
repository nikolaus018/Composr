import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

/// An assistant that gets everything wrong. It may be told so, but it must never take the app down, and the song it leaves has to play.
/// COMPOSR_CARELESS sets how many requests, COMPOSR_SEED where they start; the last one is in the file COMPOSR_LAST, for when it does crash.
@Suite struct CarelessTests {
    struct Dice {
        var s: UInt64
        init(_ n: Int) { s = UInt64(n) &* 0x9E37_79B9_7F4A_7C15 }
        /// From 0 up to 1.
        mutating func next() -> Double {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / 9_007_199_254_740_992
        }
    }
    static func value(_ d: inout Dice, _ s: Song, _ key: String, _ deep: Int = 0) -> JSON {
        func one<T>(_ l: [T]) -> T { l[min(l.count - 1, Int(d.next() * Double(l.count)))] }
        let words =
            s.tracks.map(\.name) + (s.markers ?? []).map(\.name) + s.sections.map(\.name) + EffectKind.all.map(\.id)
            + [
                "", " ", "all", "1", "4", "0", "-3", "2:3.5", "9:1", "1-4", "1–999999999999999999999", "bar 3", "C#m7", "Am | F | C | G", "|", "| | |", "Hm", "1:1 C4 1",
                "1:1 [C4 Eb4 G4] 2 v76", "0:0 C-9 0", "1:1 C99 1e99", "x...x...", "X.9.?.oo", "🎹", "volume", "pan", "send.reverb", "macro.9", "macro.-1", "fx.x.y", "sine",
                "1:1 -20, 20:1 0", "5:1 off", "copy", "delete", "repeat", "insert", "soften", "up", "none", "minor", "D dorian", "7/8", "0/0", "3/0", "-4/4",
                "99999999999999999999", "NaN", "inf", "1/0", "true", "null", "a\nb\nc", String(repeating: "la ", count: 400),
            ]
        let numbers: [Double] = [
            0, 1, 2, 3, 4, 5, 8, 9, 16, 17, 33, 0.5, 0.25, 1.5, 2.75, -1, -2, -0.5, 60, 120, 127, 128, 440, 1000, 20000, 1e6, 1e12, 1e19, 1e300, -1e19, 0.0001, 1e-12, .infinity,
            -.infinity, .nan, 2147483648, 4294967296, 9_007_199_254_740_993,
        ]
        switch Int(d.next() * (deep > 2 ? 6 : 10)) {
        case 0, 1: return .number(one(numbers))
        case 2: return .number((d.next() * 200 - 50).rounded() / 4)
        case 3, 4: return .string(one(words))
        case 5: return one([.bool(true), .bool(false), .null])
        case 6, 7: return .array((0..<Int(d.next() * 4)).map { _ in value(&d, s, key, deep + 1) })
        default:
            let keys = [
                "bar", "beat", "at", "name", "tempo", "time", "pitch", "length", "velocity", "from", "to", "level", "key", "chord", "glide", "value", "bars", "text", "line", "track",
                "sound", "low", "high", "file", "gain", "Kick", "Snare", "amount", "mode", "meter",
            ]
            return .object(Dictionary((0..<Int(d.next() * 4)).map { _ in (one(keys), value(&d, s, key, deep + 1)) }) { a, _ in a })
        }
    }
    /// Something that could be meant.
    static func likely(_ d: inout Dice, _ s: Song, _ key: String) -> JSON {
        func one<T>(_ l: [T]) -> T { l[min(l.count - 1, Int(d.next() * Double(l.count)))] }
        func n(_ a: Double, _ b: Double) -> JSON { .number(((a + d.next() * (b - a)) * 4).rounded() / 4) }
        func place() -> JSON { d.next() < 0.6 ? n(1, 12) : .string("\(1 + Int(d.next() * 10)):\(1 + Int(d.next() * 4))") }
        switch key {
        case "track", "to_track", "like", "tracks", "sidechain", "output": return .string(one(s.tracks).name)
        case "bar", "to_bar", "end_bar", "start_bar", "split_at", "loop_to", "from", "to", "at": return place()
        case "notes": return .string(one(["1:1 C2 1.5, 1:2.5 Eb2 0.5 v76, 2:1 [C4 Eb4 G4] 2", "3:1 F2 4", "1:1 C4 0.25, 1:1 C4 9", "9:1 A3 1"]))
        case "chords": return .string(one(["Am | F | C | G", "Cm7", "Dm7 G7 | Cmaj7", "N.C."]))
        case "lines": return .object(["Kick": .string(one(["X...x...", "x", "X..o x3.2", "?.?."])), "Snare": .string("....X...")])
        case "tempo", "bpm": return n(50, 200)
        case "key": return .string(one(["C minor", "F# major", "D dorian"]))
        case "meter": return .string(one(["3/4", "7/8", "4/4", "12/8"]))
        case "sound": return .string(one(["Grand Piano", "808 Kit", "Trap Kit", "808 Sub"]))
        case "effect", "type", "add": return .string(one(EffectKind.all).id)
        case "volume", "level", "gain": return n(-40, 8)
        case "bars", "times", "repeat": return .number(Double(1 + Int(d.next() * 8)))
        case "copy", "linked", "mute", "solo", "replace", "on": return .bool(d.next() < 0.7)
        case "do": return .string(one(["copy", "move", "delete", "insert", "repeat", "clear"]))
        case "name", "part", "move": return .string(one(["Verse", "Hook", "Bass", "New"]))
        case "set": return .array([["name": "Verse", "bar": n(1, 8), "bars": n(1, 8)]])
        case "changes": return .array([["bar": n(1, 8), "tempo": n(60, 180), "glide": true]])
        case "points": return .string(one(["1:1 -20, 9:1 0", "1:1 0, 3:1 off", "5:1 -6"]))
        case "target": return .string(one(["volume", "pan", "send.reverb", "macro.0"]))
        default: return d.next() < 0.5 ? n(-10, 40) : .string(one(["1:1", "all", "up", "straight", "Verse", "swing"]))
        }
    }
    @Test func nothingItAsksForStopsTheApp() throws {
        let env = ProcessInfo.processInfo.environment
        let n = env["COMPOSR_CARELESS"].flatMap(Int.init) ?? 1500
        let start = env["COMPOSR_SEED"].flatMap(Int.init) ?? 1
        let last = env["COMPOSR_LAST"].map { URL(fileURLWithPath: $0) }
        let only = env["COMPOSR_OP"]
        let ops = Changes.all.keys.sorted().filter { only == nil || $0 == only }
        var (voice, st) = SungNoteTests.song()
        voice = voice.toTracks()
        let songs = [TrackAssistTests.song(), voice]
        var done = 0
        for k in start..<start + n {
            var d = Dice(k)
            for _ in 0..<5 { _ = d.next() }
            var s = songs[k % 2]
            var f = Focus()
            f.track = s.tracks[Int(d.next() * Double(s.tracks.count))].id
            f.section = s.sections.first?.id
            for _ in 0..<2 {
                let name = ops[Int(d.next() * Double(ops.count))]
                var o: [String: JSON] = ["op": .string(name)]
                for key in Changes.all[name]!.keys where d.next() < 0.45 { o[key] = d.next() < 0.6 ? Self.likely(&d, s, key) : Self.value(&d, s, key) }
                // Often enough it at least means a real track and place.
                if Changes.all[name]!.keys.contains("track"), d.next() < 0.7 { o["track"] = .string(s.tracks[Int(d.next() * Double(s.tracks.count))].name) }
                if Changes.all[name]!.keys.contains("bar"), d.next() < 0.6 { o["bar"] = .number(Double(1 + Int(d.next() * 8))) }
                if let last { try? "seed \(k): \(JSON.object(o))".write(to: last, atomically: false, encoding: .utf8) }
                var t = s
                do {
                    _ = try Changes.apply([.object(o)], to: &t, f, store: st)
                    t.absorb()
                    t.prune()
                    done += 1
                } catch { continue }
                #expect(t.tempo.isFinite && t.tempo > 0 && t.totalBeats.isFinite && t.totalBeats < 1e7, "seed \(k): \(JSON.object(o)) → \(t.tempo) \(t.totalBeats)")
                #expect(t.tracks.allSatisfy { $0.volume.isFinite && $0.pan.isFinite && $0.sends.values.allSatisfy(\.isFinite) && $0.effects.allSatisfy { $0.params.values.allSatisfy(\.isFinite) } },
                    "seed \(k): \(JSON.object(o))")
                #expect((try? JSONEncoder().encode(t)) != nil, "can't be saved, seed \(k): \(JSON.object(o))")
                guard t.totalBeats < 5000 else { continue }
                if k % 3 == 0 {
                    _ = Compiler(store: st).compile(t, CompileOptions())
                    _ = MIDIFile.data(t)
                    _ = Describe.overview(t, f)
                }
                s = t
            }
        }
        #expect(done > n / 20, "\(done) of \(2 * n) did something")
        print("careless: \(done) of \(2 * n) did something")
    }
}
