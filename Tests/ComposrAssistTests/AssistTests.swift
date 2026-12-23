import Foundation
import Testing
import ComposrCore
import ComposrEngine
@testable import ComposrAssist

private func beat() -> Song {
    var s = Library.song(Starter.all[0]), f = Focus(); s.key = Key(0, .minor); f.section = s.sections[0].id
    _ = try! Changes.apply([["op": "chords", "chords": "Cm7 | Abmaj7 | Eb | Bb"], ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "Bass", "sound": "808 Sub"], ["op": "add_track", "name": "Keys", "sound": "Grand Piano"],
        ["op": "drums", "track": "Drums", "lines": ["Kick": "X..x..X.|..x.....", "Snare": "....X.......X...", "Hats": "x.x.x.x3x.x.x.4."]], ["op": "notes", "track": "Bass", "notes": "1:1 C2 1.5, 1:2.5 C2 1, 2:1 Ab1 3, 3:1 Eb2 1.5, 4:1 Bb1 2"], ["op": "notes", "track": "Keys", "notes": "1:1 [C4 Eb4 G4] 2, 1:3.5 Bb4 0.5 v60"]], to: &s, f)
    return s
}
private func fails(_ op: JSON, _ says: String, in s: Song = beat()) { var x = s; do { _ = try Changes.apply([op], to: &x, Focus()); Issue.record("worked: \(op)") } catch let e as AssistError { #expect(e.message.contains(says), "\(e.message)"); #expect(x == s) } catch { Issue.record("\(error)") } }

@Suite struct AssistTests {
    @Test func makesABeatFromNothing() throws {
        let s = beat(), d = try s.find(track: "drums", Focus()), at = Place(s.sections[0].id)
        #expect(s.part(d.id, at)!.lanes.map(\.name) == ["Kick", "Snare", "Closed hat"])
        #expect(s.part(d.id, at)!.lanes.compactMap { s.rhythm($0.rhythm)?.pattern }[0] == "X..x ..X. ..x. ....")
        let k = try s.find(track: "keys", Focus()), n = NoteEdit.solid(s.part(k.id, at)!, in: s.context(at)!, rhythms: s.rhythms, feels: s.feels)
        #expect(n.map(\.pitch) == [60, 63, 67, 70]); #expect(n[3].time == 2.5 && abs(n[3].velocity - 0.6) < 0.01 && n[3].length == 0.5)
        #expect(s.rhythms.allSatisfy { s.usage(ofRhythm: $0.id) > 0 })
        #expect(Exporter.measure(Exporter.render(s, store: AudioStore(), tail: 0)).integrated > -40)
    }
    @Test func notationRoundTrips() throws {
        for t in ["1:1 [C2 Eb2] 1.5, 1:2.5 G2 0.5 v60, 4:4.75 Bb3 0.25 v100", "2:1.333 C4 0.333", "1:1 C4 16"] { let n = try Notation.notes(t, lane: "l", bar: 4, length: 16); #expect(Notation.text(n, bar: 4, flats: true) == t) }
        let third = try Notation.notes("1:1.333 C4 0.667", lane: "l", bar: 4, length: 4)[0].time; #expect(third == 1.0 / 3)
        #expect(Notation.beat("2:3", bar: 3) == 5); #expect(Notation.beat("2:4", bar: 3) == nil); #expect(Notation.pitch("Cb4") == 59)
    }
    @Test func whatItReadsItCanWriteBack() throws {
        var s = beat(); let at = Place(s.sections[0].id), k = try s.find(track: "Keys", Focus()), text = Describe.part(k, at, s), body = text.components(separatedBy: "notes: ")[1], before = NoteEdit.solid(s.part(k.id, at)!, in: s.context(at)!, rhythms: s.rhythms, feels: s.feels)
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": .string(body)]], to: &s, Focus(section: at.section)); let after = NoteEdit.solid(s.part(k.id, at)!, in: s.context(at)!, rhythms: s.rhythms, feels: s.feels)
        #expect(before.map { [$0.time, Double($0.pitch), $0.velocity] } == after.map { [$0.time, Double($0.pitch), $0.velocity] })
    }
    @Test func mistakesExplainThemselvesAndChangeNothing() {
        fails(["op": "dance"], "Ops:"); fails(["op": "drums", "track": "Drums", "lines": ["Kick": "x..y"]], "isn't a step"); fails(["op": "drums", "track": "Drums", "lines": ["Banjo": "x"]], "Kick, Snare")
        fails(["op": "notes", "track": "Keys", "notes": "9:1 C4 1"], "after the pattern ends"); fails(["op": "notes", "track": "Keys", "notes": "1:1 H4 1"], "isn't a pitch"); fails(["op": "notes", "track": "Drums", "notes": "1:1 C4 1"], "drums op"); fails(["op": "notes", "track": "Keys", "notes": "1:1 C4"], "no length")
        fails(["op": "edit_track", "track": "Nobody", "volume": 0], "Drums, Bass, Keys"); fails(["op": "song", "tempo": 9000], "20 to 300"); fails(["op": "chords", "chords": "Am | Hx"], "Can't read"); fails(["op": "effect", "track": "Keys", "effect": "Compressor", "set": ["Threshold": "5 dB"]], "takes"); fails(["op": "drums", "track": "Drums", "lines": ["Kick": "x"], "tempo": 3], "doesn't take")
        var s = beat(); let was = s; #expect(throws: AssistError.self) { try Changes.apply([["op": "song", "tempo": 90], ["op": "clear", "track": "Nope"]], to: &s, Focus()) }; #expect(s == was)
    }
    @Test func oneCopyCanDiffer() throws {
        var s = beat(); let id = s.sections[0].id, n = s.sections[0].name; _ = try Changes.apply([["op": "playlist", "blocks": [["pattern": .string(n), "bar": 1], ["pattern": .string(n), "bar": 5]]], ["op": "mute_part", "track": "Drums", "pattern": .string("\(n)@2")]], to: &s, Focus())
        let d = try s.find(track: "Drums", Focus()).id; #expect(s.effective(s.arrangement[0])!.parts[d]!.muted == false); #expect(s.effective(s.arrangement[1])!.parts[d]!.muted == true); #expect(s.section(id)!.parts[d]!.muted == false)
        _ = try Changes.apply([["op": "playlist", "add": true, "blocks": [["pattern": .string(n), "bar": 3, "bars": 10, "row": 2, "transpose": 5]]]], to: &s, Focus()); #expect(s.effective(s.arrangement[1])!.parts[d]!.muted == true && s.arrangement[2].at == 8 && s.arrangement[2].span == 40 && s.arrangement[2].row == 1 && s.totalBeats == 48)
    }
    @Test func barsOfABeatCanDiffer() throws {
        var s = beat(); let f = Focus(section: s.sections[0].id), d = try s.find(track: "Drums", f).id; _ = try Changes.apply([["op": "drums", "track": "Drums", "bars": [4], "lines": ["Kick": "x.x.x.x.x.x.x.x.", "Snare": "", "Crash": "X"]]], to: &s, f)
        let l = s.part(d, Place(f.section!))!.lanes, k = s.rhythm(l[0].rhythm)!, sn = s.rhythm(l[1].rhythm)!; #expect(k.length == 16 && k.hits.filter { $0.time < 4 }.map(\.time) == [0, 0.75, 1.5, 2.5] && k.hits.filter { $0.time >= 12 }.count == 8); #expect(sn.hits.count == 6 && sn.hits.allSatisfy { $0.time < 12 }); #expect(l.last?.name == "Crash")
    }
    @Test func editsKeepTheRest() throws {
        var s = beat(); let f = Focus(section: s.sections[0].id), id = try s.find(track: "Keys", f).id; func notes() -> [String] { NoteEdit.solid(s.part(id, Place(f.section!))!, in: s.context(Place(f.section!))!, rhythms: s.rhythms, feels: s.feels).map { "\($0.time) \($0.pitch)" } }
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": "3:1 C5 1", "mode": "add"]], to: &s, f); #expect(notes() == ["0.0 60", "0.0 63", "0.0 67", "2.5 70", "8.0 72"])
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": "3:2 D5 1", "from": "3:1", "to": "4:1"]], to: &s, f); #expect(notes().last == "9.0 74" && notes().count == 5)
        _ = try Changes.apply([["op": "notes", "track": "Keys", "notes": "1:1 Eb4 1", "mode": "remove"]], to: &s, f); #expect(notes().count == 4 && !notes().contains("0.0 63"))
        _ = try Changes.apply([["op": "drums", "track": "Drums", "lines": ["Snare": "", "Rim": "..x."]]], to: &s, f); let dr = try s.find(track: "Drums", f).id; #expect(s.part(dr, Place(f.section!))!.lanes.map(\.name) == ["Kick", "Closed hat", "Rim"])
    }
    @Test func mixingAndSound() throws {
        var s = beat(); let f = Focus(section: s.sections[0].id)
        let said = try Changes.apply([["op": "edit_track", "track": "Bass", "volume": -4, "pan": 0, "reverb": 0], ["op": "effect", "track": "Bass", "effect": "Compressor", "set": ["Threshold": "-24 dB", "Attack": "5 ms"], "duck_to": "Drums", "add": true], ["op": "sound", "track": "Keys", "set": ["Brightness": 40]], ["op": "effect", "track": "Keys", "effect": "Filter", "set": ["Cutoff": "1.2 kHz"]], ["op": "automate", "track": "Keys", "target": "Filter Cutoff", "points": "1:1 300 Hz, end 8 kHz"], ["op": "automate", "track": "Keys", "target": "volume", "points": "1:1 -20, 3:1 -6"], ["op": "effect", "track": "Master", "effect": "EQ", "set": ["Low": 2]]], to: &s, f)
        #expect(said.count == 7); let b = try s.find(track: "Bass", f), k = try s.find(track: "Keys", f)
        let dr = try s.find(track: "Drums", f).id; #expect(b.volume == -4 && b.effects.last!.sidechain == dr); #expect(abs(b.effects.last!.params["attack"]! - 0.005) < 1e-6)
        let a = s.sections[0].parts[k.id]!.automation; #expect(a.count == 2 && a[0].points.last!.beat == 16 && abs(a[0].points[0].value - 0.392) < 0.01 && abs(a[1].points[0].value - 40.0 / 72) < 0.001); #expect(s.master!.effects.last!.type == "limiter"); #expect(Describe.part(k, Place(f.section!), s).contains("Filter Cutoff changes: 1:1 300 Hz"))
    }
    @Test func automationIsHeard() throws {
        var s = beat(); let f = Focus(section: s.sections[0].id), k = try s.find(track: "Bass", f).id; func loud(_ b: Int) -> Float { let x = Exporter.render(s, store: AudioStore(), stem: k, tail: 0)[0], n = x.count / 4; return x[(b * n)..<((b + 1) * n)].map(abs).max()! }
        let was = loud(3); _ = try Changes.apply([["op": "automate", "track": "Bass", "target": "volume", "points": "1:1 -50, 3:1 -50, 3:1.01 -6, end -6"]], to: &s, f); #expect(loud(0) < was * 0.1 && loud(3) > was * 0.5)
    }
    @Test func balances() throws {
        var s = beat()
        let v = Balancer.levels(s, store: AudioStore()); #expect(v.count == 3); for (t, x) in v { s.tracks[s.trackIndex(t)!].volume = x }; let w = Balancer.levels(s, store: AudioStore()); for (t, x) in v where x > -39 && x < 8.9 { #expect(abs(w[t]! - x) < 1.5) }
    }
    @Test func describesEverything() throws {
        for st in Starter.all { let s = Library.song(st), f = Focus(track: s.parts.first?.id, section: s.sections[0].id, use: s.arrangement[0].id); #expect(Describe.overview(s, f).contains(s.name)); for t in s.parts { for x in s.sections { _ = Describe.part(t, Place(x.id), s) }; #expect(!Describe.controls(t, s).isEmpty) } }
        for k in Catalog.kinds where k != "controls" { let r = try Catalog.find(k, nil, track: nil, nil); #expect(!r.isEmpty) }; let r = try Catalog.find("sounds", "808", track: nil, nil); #expect(r.contains("808 Sub"))
        let s = beat(); #expect(Ear.listen(s, store: AudioStore(), scope: .section(s.sections[0].id, use: nil), title: "it").contains("LUFS"))
    }
}

@Suite struct HandworkTests {
    private func ops(_ l: [JSON], _ s: inout Song) throws { _ = try Changes.apply(l, to: &s, Focus(section: s.sections[0].id)) }
    @Test func singleStepsAndRows() throws {
        var s = beat(); try ops([["op": "hits", "track": "Drums", "drum": "Kick", "hits": "1:1 v100, 1:2.33 v40, 2:4 r3 c50"]], &s); let d = try s.find(track: "Drums", Focus()).id, k = s.rhythm(s.sections[0].parts[d]!.lanes[0].rhythm)!.hits; #expect(k.count == 3 && k[1].velocity == 0.4 && abs(k[1].time - 4.0 / 3) < 0.001 && k[2].roll == 3 && k[2].chance == 0.5)
        try ops([["op": "hits", "track": "Drums", "drum": "Kick", "hits": "1:1", "mode": "remove"], ["op": "drum_row", "track": "Drums", "drum": "Snare", "change_to": "Clap", "muted": true]], &s); let l = s.sections[0].parts[d]!.lanes; #expect(s.rhythm(l[0].rhythm)!.hits.count == 2 && l[1].name == "Clap" && l[1].muted)
        try ops([["op": "edit_pattern", "steps": "1/32", "swing": 60, "color": 3, "double": true]], &s); #expect(s.sections[0].bars == 8 && s.sections[0].color == 3 && s.sections[0].parts.values.allSatisfy { s.feel($0.feel)?.swing == 60 } && s.rhythm(s.sections[0].parts[d]!.lanes[0].rhythm)!.grid == 0.125)
        try ops([["op": "edit_pattern", "clear": true]], &s); #expect(s.sections[0].parts[d]!.lanes.count == 3 && s.sections[0].parts.count == 1)
    }
    @Test func singleBlocks() throws {
        var s = beat(); let n = JSON.string(s.sections[0].name); try ops([["op": "playlist", "blocks": [["pattern": n, "bar": 1], ["pattern": n, "bar": 9]]], ["op": "edit_block", "pattern": n, "bar": 9, "to_bar": 5, "to_row": 2, "bars": 2, "transpose": -12], ["op": "edit_block", "pattern": n, "bar": 1, "copy": true, "to_bar": 20, "muted": true], ["op": "edit_block", "pattern": n, "bar": 5, "unique": true]], &s)
        let p = s.placed.sorted { $0.start < $1.start }; #expect(p.map(\.start) == [0, 16, 76] && p[1].length == 8 && p[1].use.row == 1 && p[1].use.variation.transpose == -12 && p[2].use.muted == true && s.sections.count == 2 && p[1].use.section != p[0].use.section)
        try ops([["op": "edit_block", "pattern": n, "bar": 20, "remove": true]], &s); #expect(s.arrangement.count == 2)
    }
    @Test func recordingsAndWords() throws {
        var s = beat(); let t = Track(name: "Voice", kind: .audio); s.tracks.insert(t, at: 0); s.sections[0].parts[t.id] = Part(clips: [AudioClip(name: "Take", start: 0, length: 16, takes: [Take(name: "Take 1", file: "a", offset: 0), Take(name: "Take 2", file: "a", offset: 8)], tempo: 100)])
        try ops([["op": "recording", "track": "Voice", "level": -3, "fade_in": "200 ms", "use_takes": [["take": "Take 1", "from": "1:1", "to": "3:1"]], "tune": ["to": "chords", "amount": 60, "notes": "2:1 C4"]]], &s); let c = s.sections[0].parts[t.id]!.clips[0]; #expect(c.gain == -3 && c.fadeIn == 0.2 && c.comp.count == 2 && c.comp[0].take == c.takes[0].id && c.tuning.on && c.tuning.strength == 0.6 && c.tuning.edits[0].pitch == 60)
        try ops([["op": "lyrics", "mode": "all", "text": "one\ntwo"], ["op": "lyrics", "line": 1, "text": "and a half"], ["op": "lyrics", "mode": "replace", "line": 3, "text": "three"]], &s); #expect(s.lyrics == "one\nand a half\nthree"); try ops([["op": "note_length", "track": "Keys", "length": "short", "amount": 30], ["op": "song", "key": "find"], ["op": "chords", "read_from": "Keys"]], &s)
    }
}

/// The beat that started this: chords everybody uses, every part on autopilot, bars copied, a bass too low to hear.
@Suite struct CriticTests {
    private func verdict(_ ops: [JSON], bars: Int = 8) throws -> Critic.Verdict { var s = Library.song(Starter.all[0]); s.key = Key(4, .minor); s.tempo = 150; s.sections[0].bars = bars; let was = s; try Changes.apply(ops, to: &s, Focus(section: s.sections[0].id)); return Critic.review(ops, from: was, to: s) }
    @Test func sendsSlopBack() throws {
        func arp(_ b: Int, _ a: String, _ c: String, _ d: String) -> String { (0..<8).map { k in "\(b):\(Notation.short(Double(k) / 2 + 1)) \(k % 2 == 0 ? a : k % 4 == 1 ? c : d) 0.5" }.joined(separator: ", ") }
        let four = [("E4", "G4", "B4"), ("E4", "G4", "C5"), ("D4", "G4", "B4"), ("D4", "F#4", "A4")], guitar = (0..<8).map { arp($0 + 1, four[$0 % 4].0, four[$0 % 4].1, four[$0 % 4].2) }.joined(separator: ", ")
        let v = try verdict([["op": "chords", "chords": "Em | C | G | D"], ["op": "add_track", "name": "Guitar", "sound": "Clean Electric"], ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "808", "sound": "808 Distorted"], ["op": "notes", "track": "Guitar", "notes": .string(guitar)], ["op": "drums", "track": "Drums", "lines": ["Kick": "X.....x...x.....", "Snare": "........X.......", "Closed hat": "x.x.x.x.x.x.x333"]], ["op": "notes", "track": "808", "notes": "1:1 E1 2, 2:1 C1 2, 3:1 G0 2, 4:1 D1 2, 5:1 E1 2, 6:1 C1 2, 7:1 G0 2, 8:1 D1 2"]])
        for w in ["most used loop", "no hook", "never stops for breath", "copy and paste", "same bar 8 times", "too low to hear"] { #expect(v.serious.contains { $0.contains(w) }, "didn't notice: \(w)") }
    }
    @Test func letsAnIdeaThrough() throws {
        let v = try verdict([["op": "chords", "chords": "Em9 | Em9 | Cmaj7 | Am9"], ["op": "add_track", "name": "Guitar", "sound": "Nylon Guitar"], ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "808", "sound": "808 Sub"],
            ["op": "notes", "track": "Guitar", "notes": "1:1 E3 3 v60, 1:1.5 F#4 1 v85, 1:2.5 G4 1.5 v90, 1:4.5 B4 2 v75, 2:3 A4 0.5 v55, 2:3.5 G4 2 v80, 3:1 C3 3 v60, 3:2 E4 1.5 v88, 3:3.5 D4 0.5 v52, 4:1 A2 3 v62, 4:1.5 E4 1 v82, 4:2.5 C4 2.5 v70"], ["op": "drums", "track": "Drums", "lines": ["Kick": "X......... x.....|X..x............", "Snare": "........X.......", "Closed hat": "x.o.x.o.x...x.o."]], ["op": "drums", "track": "Drums", "bars": [4], "lines": ["Closed hat": "x.o.x.3.x.......", "Kick": "X.....x........."]], ["op": "notes", "track": "808", "notes": "1:1 E1 2.5 v90, 1:3.5 E1 1, 2:1 E1 0.75, 2:1.75 B1 1.5, 3:1 C2 2.5, 3:3.5 G1 1, 4:1 A1 1.5, 4:2.5 A1 1.5"]], bars: 4)
        #expect(v.serious.isEmpty, "\(v.serious)")
    }
    @Test func leavesTheMusicianAlone() throws { #expect(try verdict([["op": "song", "tempo": 90]]).isClean); var s = beat(); let was = s; let ops: [JSON] = [["op": "edit_track", "track": "Keys", "volume": -3]]; try Changes.apply(ops, to: &s, Focus(section: s.sections[0].id)); #expect(Critic.review(ops, from: was, to: s).isClean) }
    @Test func craftNotesNameRealSounds() {
        #expect(Craft.find("sad guitar beat").contains("SAD GUITAR TRAP")); #expect(Craft.find("afro").contains("AFROBEATS")); #expect(Craft.find(nil).contains("Trap"))
        for n in ["Nylon Guitar", "Steel Guitar", "Lo-fi Guitar", "Sine Lead", "Flute", "Vocal Chop", "Vinyl Noise", "Lo-fi Piano", "Felt Piano", "Suitcase EP", "Log Drum", "FM Bell", "Detuned Lead"] { #expect(Library.exists(n) && Craft.styles.contains { $0.text.contains(n) }, "\(n)") }
    }
}

@Suite struct ProtocolTests {
    private func send(_ m: MCP, _ s: String) async -> JSON { await m.handle(Data(s.utf8)).flatMap { JSON.parse($0) } ?? .null }
    @Test func speaksMCP() async {
        let m = MCP { t, a, c in Reply("\(t) \(a["x"].text ?? "") \(c)", failed: t == "undo") }
        let i = await send(m, #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"1"}}}"#)
        #expect(i["result"]["protocolVersion"].text == "2025-06-18" && i["id"].number == 0 && i["result"]["instructions"].text?.contains("bandmate") == true)
        #expect(await m.handle(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)) == nil)
        let l = await send(m, #"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#)["result"]["tools"].list!; #expect(l.count == Tools.all.count && l.allSatisfy { $0["inputSchema"]["type"].text == "object" })
        let c = await send(m, #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"look","arguments":{"x":"y"}}}"#); #expect(c["result"]["content"].list?[0]["text"].text == "look y Claude Code" && c["result"]["isError"].bool == false)
        #expect(await send(m, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"undo"}}"#)["result"]["isError"].bool == true); #expect(await send(m, #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"nope"}}"#)["error"]["code"].number == -32602); #expect(await send(m, "{oops")["error"]["code"].number == -32700); #expect(await send(m, #"{"jsonrpc":"2.0","id":5,"method":"x/y"}"#)["error"]["code"].number == -32601)
    }
    @Test func aiCanDoWhatAPersonCan() { for p in Tools.parity { #expect(Tools.exists(p.ai), "\(p.person): \(p.ai)") }; let used = Set(Tools.parity.map(\.ai)); for op in Changes.names where !["add_pattern", "add_track", "clear", "mute_part", "strength", "duplicate_track", "delete_track", "balance"].contains(op) { #expect(used.contains("change \(op)"), "\(op) isn't in the parity list") } }
    @Test func guideCoversEveryOp() { for k in Changes.all.keys { #expect(Tools.guide.contains(k), "\(k) isn't explained") } }
    @Test func socketCarriesCalls() {
        let p = NSTemporaryDirectory() + "t\(getpid()).sock", s = Wire.Server(path: p) { t, a, c in Reply("\(t):\(a["n"].text ?? ""):\(c)") }; #expect(Wire.ask("look", .null, client: "x", path: p) == nil); #expect(s.start()); #expect(!Wire.Server(path: p) { _, _, _ in Reply("") }.start())
        var st = stat(); #expect(stat(p, &st) == 0 && st.st_mode & 0o777 == 0o600); let big = String(repeating: "é\n", count: 100_000)
        #expect(Wire.ask("change", ["n": .string(big)], client: "me", path: p)?.text == "change:\(big):me"); s.stop(); #expect(!FileManager.default.fileExists(atPath: p))
    }
}
