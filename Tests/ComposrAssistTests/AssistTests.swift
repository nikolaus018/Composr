import Foundation
import Testing
import ComposrCore
import ComposrEngine
@testable import ComposrAssist

private func beat() -> Song {
    var s = Library.song(Starter.all[0]), f = Focus(); s.key = Key(0, .minor); f.section = s.sections[0].id
    _ = try! Changes.apply([["op": "chords", "chords": "Cm7 | Abmaj7 | Eb | Bb"], ["op": "add_track", "name": "Drums", "sound": "Trap Kit"], ["op": "add_track", "name": "Bass", "sound": "808 Sub"], ["op": "add_track", "name": "Keys", "sound": "Grand Piano"],
        ["op": "drums", "track": "Drums", "lines": ["Kick": "X..x..X.|..x.....", "Snare": "....X.......X...", "Hats": "x.x.x.x3x.x.x.4."]], ["op": "comp", "track": "Bass", "plays": "root", "rhythm": "x-----x---x-----", "length": "mono"], ["op": "notes", "track": "Keys", "notes": "1:1 [C4 Eb4 G4] 2, 1:3.5 Bb4 0.5 v60"]], to: &s, f)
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
        fails(["op": "notes", "track": "Keys", "notes": "9:1 C4 1"], "after the section ends"); fails(["op": "notes", "track": "Keys", "notes": "1:1 H4 1"], "isn't a pitch"); fails(["op": "notes", "track": "Drums", "notes": "1:1 C4 1"], "drums op"); fails(["op": "notes", "track": "Keys", "notes": "1:1 C4"], "no length")
        fails(["op": "edit_track", "track": "Nobody", "volume": 0], "Drums, Bass, Keys"); fails(["op": "song", "tempo": 9000], "20 to 300"); fails(["op": "chords", "chords": "Am | Hx"], "Can't read"); fails(["op": "effect", "track": "Keys", "effect": "Compressor", "set": ["Threshold": "5 dB"]], "takes"); fails(["op": "drums", "track": "Drums", "lines": ["Kick": "x"], "tempo": 3], "doesn't take")
        var s = beat(); let was = s; #expect(throws: AssistError.self) { try Changes.apply([["op": "song", "tempo": 90], ["op": "clear", "track": "Nope"]], to: &s, Focus()) }; #expect(s == was)
    }
    @Test func oneCopyCanDiffer() throws {
        var s = beat(); let id = s.sections[0].id, n = s.sections[0].name; _ = try Changes.apply([["op": "arrange", "order": [.string(n), .string(n)]], ["op": "mute_part", "track": "Drums", "section": .string("\(n)@2")]], to: &s, Focus())
        let d = try s.find(track: "Drums", Focus()).id; #expect(s.effective(s.arrangement[0])!.parts[d]!.muted == false); #expect(s.effective(s.arrangement[1])!.parts[d]!.muted == true); #expect(s.section(id)!.parts[d]!.muted == false)
        _ = try Changes.apply([["op": "arrange", "order": [.string(n), .string(n), .string(n)]]], to: &s, Focus()); #expect(s.effective(s.arrangement[1])!.parts[d]!.muted == true)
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
    @Test func buildsASongAndBalances() throws {
        var s = beat(); _ = try Changes.apply([["op": "build_song"]], to: &s, Focus(section: s.sections[0].id)); #expect(s.arrangement.count >= 8); let names = s.arrangement.compactMap { s.effective($0)?.name }; #expect(names.first == "Intro" && names.last == "Outro")
        for u in s.arrangement { #expect(s.effective(u)!.parts.values.contains { !$0.muted }) }
        let v = Balancer.levels(s, store: AudioStore()); #expect(v.count == 3); for (t, x) in v { s.tracks[s.trackIndex(t)!].volume = x }; let w = Balancer.levels(s, store: AudioStore()); for (t, x) in v where x > -39 && x < 8.9 { #expect(abs(w[t]! - x) < 1.5) }
    }
    @Test func describesEverything() throws {
        for st in Starter.all { let s = Library.song(st), f = Focus(track: s.parts.first?.id, section: s.sections[0].id, use: s.arrangement[0].id); #expect(Describe.overview(s, f).contains(s.name)); for t in s.parts { for x in s.sections { _ = Describe.part(t, Place(x.id), s) }; #expect(!Describe.controls(t, s).isEmpty) } }
        for k in Catalog.kinds where k != "controls" { let r = try Catalog.find(k, nil, track: nil, nil); #expect(!r.isEmpty) }; let r = try Catalog.find("sounds", "808", track: nil, nil); #expect(r.contains("808 Sub"))
        let s = beat(); #expect(Ear.listen(s, store: AudioStore(), scope: .section(s.sections[0].id, use: nil), title: "it").contains("LUFS"))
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
    @Test func guideCoversEveryOp() { for k in Changes.all.keys { #expect(Tools.guide.contains(k), "\(k) isn't explained") } }
    @Test func socketCarriesCalls() {
        let p = NSTemporaryDirectory() + "t\(getpid()).sock", s = Wire.Server(path: p) { t, a, c in Reply("\(t):\(a["n"].text ?? ""):\(c)") }; #expect(Wire.ask("look", .null, client: "x", path: p) == nil); #expect(s.start()); #expect(!Wire.Server(path: p) { _, _, _ in Reply("") }.start())
        var st = stat(); #expect(stat(p, &st) == 0 && st.st_mode & 0o777 == 0o600); let big = String(repeating: "é\n", count: 100_000)
        #expect(Wire.ask("change", ["n": .string(big)], client: "me", path: p)?.text == "change:\(big):me"); s.stop(); #expect(!FileManager.default.fileExists(atPath: p))
    }
}
