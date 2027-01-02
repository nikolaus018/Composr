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
        voice.arrangement = [SectionUse(section: "p", at: 0)]
        voice.files = [AudioFile(id: "f", name: "f", seconds: 3, channels: 1)]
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
                // What new tracks start with is there for the other tests as well.
                for own in ["new_voices", "new_tracks"] { o[own] = nil }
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
    static let right: [String: [JSON]] = [
        "clear": [["kind": "instrument"], ["kind": "drums"]],
        "controllers": [["kind": "instrument", "pitch_bend": "1:1 0, 1:3 1, 2:1 0"], ["kind": "instrument", "sustain": "1:1 on, 2:1 off"]],
        "copy_part": [["kind": "instrument", "from": 1, "to": 9], ["kind": "drums", "from": 1, "to": 9]],
        "drum_row": [["kind": "drums", "drum": "Kick", "muted": true], ["kind": "drums", "drum": "Snare", "change_to": "Clap"], ["kind": "drums", "drum": "Snare", "remove": true]],
        "drum_track": [["kind": "drums", "drum": "Snare"]],
        "drums": [["kind": "drums", "lines": ["Kick": "x...x..."]], ["kind": "drums", "lines": ["Snare": "....X.x."], "bars": [2]], ["kind": "drums", "lines": ["Clap": "....x..."], "replace": true]],
        "edit_notes": [["kind": "instrument", "do": "legato"], ["kind": "instrument", "do": "reverse"], ["kind": "instrument", "do": "humanize"], ["kind": "instrument", "do": "half_speed"]],
        "groove": [["kind": "any", "swing": 60], ["kind": "any", "humanize": 40], ["kind": "any", "delay": 12]],
        "hits": [["kind": "drums", "drum": "Kick", "hits": "1:1 X, 1:3 x"], ["kind": "drums", "drum": "Snare", "hits": "2:2 r4", "mode": "add"]],
        "move_notes": [["kind": "instrument", "semitones": 12], ["kind": "instrument", "beats": 0.5], ["kind": "drums", "beats": 0.25]],
        "note_effect": [["kind": "instrument", "effect": "arpeggiator"], ["kind": "instrument", "effect": "transpose", "write_notes": true]],
        "note_length": [["kind": "instrument", "length": "staccato"], ["kind": "instrument", "length": "legato"]],
        "notes": [["kind": "instrument", "notes": "1:1 C3 1, 2:1 G3 2"], ["kind": "instrument", "notes": "3:1 C3 1", "mode": "add"], ["kind": "instrument", "notes": "1:1 A3 1", "from": "1:1", "to": "2:1"]],
        "quantize": [["kind": "any", "grid": "1/8"], ["kind": "any", "grid": "1/16", "strength": 50]],
        "recording": [["kind": "audio", "drop_silent_takes": true, "level": -2], ["kind": "audio", "level": -3], ["kind": "audio", "reverse": true], ["kind": "audio", "tune": "hard"], ["kind": "audio", "normalize": true], ["kind": "audio", "harmonies": "third up"], ["kind": "audio", "stretch": "tape"], ["kind": "audio", "phrases": true], ["kind": "audio", "noise_reduction": 40], ["kind": "audio", "level_at": [["from": "1:1", "to": "1:2", "level": -6]]], ["kind": "audio", "fade_in": 0.2]],
        "velocity": [["kind": "any", "amount": 60], ["kind": "drums", "amount": 130, "drum": "Kick"]],
        "vocal_preset": [["kind": "audio", "preset": "Clean"], ["kind": "audio", "preset": "Dark Trap"]],
        "vocal_layer": [["kind": "audio", "layer": "double_left"], ["kind": "audio", "layer": "ad_libs"]],
        "sound": [["kind": "instrument", "sound": "808 Sub"], ["kind": "drums", "sound": "808 Kit"]],
        "channel_preset": [["kind": "audio", "save": "Mine"], ["kind": "audio", "use": "Mine"]],
        "region": [["kind": "any", "bar": 9, "land_on": 25], ["kind": "any", "bar": 1, "loop_to": 8.5, "unloop": true], ["kind": "any", "bar": 9, "to_bar": 20, "automation": false], ["kind": "any", "bar": 9, "mute": true], ["kind": "any", "bar": 1, "transpose": 5], ["kind": "any", "bar": 9, "to_bar": 20], ["kind": "any", "bar": 1, "to_bar": 30, "copy": true], ["kind": "any", "bar": 9, "split_at": 11]],
    ]
    /// What's asked for on one track is done there and nowhere else.
    @Test func aChangeToOneTrackLeavesTheOthersAlone() throws {
        let n = ProcessInfo.processInfo.environment["COMPOSR_CARELESS"].flatMap(Int.init) ?? 3000
        // These are meant to reach further.
        let wide: Set<String> = ["delete_track", "copy_to", "time", "song", "parts", "tempo_track", "chords", "key_track", "meter_track", "playlist", "balance"]
        let ops = Changes.all.filter { $0.value.keys.contains("track") && !wide.contains($0.key) }.keys.sorted()
        var (voice, st) = SungNoteTests.song()
        voice.arrangement = [SectionUse(section: "p", at: 0)]
        voice.files = [AudioFile(id: "f", name: "f", seconds: 3, channels: 1)]
        voice = voice.toTracks()
        let songs = [TrackAssistTests.song(), voice]
        var odd: [String: String] = [:]
        var did: [String: Int] = [:]
        var why: [String: [String: Int]] = [:]
        for k in 0..<n {
            var d = Dice(k + 77_000)
            for _ in 0..<5 { _ = d.next() }
            let s = songs[k % 2]
            let op = ops[Int(d.next() * Double(ops.count))]
            var t = s.tracks[Int(d.next() * Double(s.tracks.count))]
            var o: [String: JSON] = ["op": .string(op), "track": .string(t.name)]
            for key in Changes.all[op]!.keys where key != "track" && d.next() < 0.35 { o[key] = d.next() < 0.85 ? Self.likely(&d, s, key) : Self.value(&d, s, key) }
            // Half of the time it's something that works, on a track it works on.
            if let l = Self.right[op], d.next() < 0.8, let v = l[Int(d.next() * Double(l.count))].object, let kind = v["kind"]?.text {
                let fit = s.tracks.filter { kind == "any" ? $0.kind != .master && $0.kind != .bus : "\($0.kind)" == kind }
                guard !fit.isEmpty else { continue }
                t = fit[Int(d.next() * Double(fit.count))]
                o = v
                o["kind"] = nil
                o["op"] = .string(op)
                o["track"] = .string(t.name)
                if Changes.all[op]!.keys.contains("pattern"), d.next() < 0.9 { o["bar"] = .number(d.next() < 0.5 || t.kind == .audio ? 1 : 9) }
            }
            // Asked to reach another track, it may.
            for far in ["to_track", "sidechain", "output", "tracks", "like", "group", "align", "lead", "new_voices", "new_tracks"] { o[far] = nil }
            if Changes.all[op]!.keys.contains("bar"), o["bar"] == nil, d.next() < 0.7 { o["bar"] = .number(Double(1 + Int(d.next() * 8))) }
            var f = Focus()
            f.track = s.tracks[0].id
            var u = s
            do { _ = try Changes.apply([.object(o)], to: &u, f, store: st) } catch {
                if let e = error as? AssistError { why[op, default: [:]][String(e.message.dropFirst(e.message.hasPrefix("One change") ? 0 : 0).suffix(150)), default: 0] += 1 }
                continue
            }
            u.absorb()
            u.prune()
            guard u != s else { continue }
            did[op, default: 0] += 1
            func music(_ s: Song, _ t: ID) -> [String] {
                s.regions(on: t).map { p in
                    let x = s.effective(p.use)!.parts[t]!
                    let notes = Resolver.resolve(x, in: s.regionContext(p.use.id)!, rhythms: s.rhythms, feels: s.feels)
                    return "\(p.start) \(p.length) \(p.use.muted == true) \(x.clips) " + notes.map { "\($0.pitch) \($0.start) \($0.length) \($0.velocity)" }.joined(separator: ",")
                }
            }
            for other in s.tracks where other.id != t.id {
                guard let now = u.track(other.id) else {
                    odd[op + " removes a track"] = "seed \(k): \(JSON.object(o))"
                    continue
                }
                if now != other { odd[op + " changes another track's settings"] = "\(other.name) for \(t.name), seed \(k): \(JSON.object(o))" }
                if music(u, other.id) != music(s, other.id) { odd[op + " changes another track's music"] = "\(other.name) for \(t.name), seed \(k): \(JSON.object(o))" }
            }
            if u.tempo != s.tempo || u.key != s.key || (u.markers ?? []) != (s.markers ?? []) || u.barLines != s.barLines { odd[op + " changes the song"] = "seed \(k): \(JSON.object(o))" }
        }
        print("careless: did \(did.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        if ProcessInfo.processInfo.environment["COMPOSR_WHY"] != nil {
            for op in ops where did[op] == nil { print("careless: \(op) \(Changes.all[op]!.keys) never, because: \(why[op]?.max { $0.value < $1.value }?.key.replacingOccurrences(of: "\n", with: " ") ?? "")") }
        }
        for (k, v) in odd.sorted(by: { $0.key < $1.key }) { Issue.record("\(k): \(v.replacingOccurrences(of: "ComposrAssist.JSON.", with: ""))") }
    }
}
