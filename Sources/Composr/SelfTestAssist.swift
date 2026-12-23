import AppKit
import ComposrCore
import ComposrEngine
import ComposrAssist

/// Talks to the running app through the real helper, the way an AI assistant does. Run with COMPOSR_SELFTEST=assist and a COMPOSR_SOCKET of its own.
extension SelfTest {
    @MainActor final class Helper {
        let p = Process(), i = Pipe(), o = Pipe(); private var id = 0, waiting: [Int: CheckedContinuation<JSON, Never>] = [:]
        init() throws {
            p.executableURL = Chat.helper; p.standardInput = i; p.standardOutput = o; p.environment = ProcessInfo.processInfo.environment; try p.run()
            let box = LineBox { l in Task { @MainActor in if let j = JSON.parse(l), let n = j["id"].number { self.waiting.removeValue(forKey: Int(n))?.resume(returning: j) } } }; o.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil } else { box.add(d) } }
        }
        func send(_ m: String, _ a: JSON = .object([:])) async -> JSON { id += 1; let n = id; return await withCheckedContinuation { c in waiting[n] = c; i.fileHandleForWriting.write(JSON.object(["jsonrpc": "2.0", "id": .number(Double(n)), "method": .string(m), "params": a]).data + [10]) } }
        func tool(_ n: String, _ a: JSON = .object([:])) async -> (text: String, failed: Bool) { let r = await send("tools/call", ["name": .string(n), "arguments": a])["result"]; return (r["content"].list?.first?["text"].text ?? "", r["isError"].bool ?? true) }
    }
    /// Asks the real Claude something from inside the app. Uses a little of the signed-in plan, so it only runs when called for.
    static func chat(_ a: AppModel) async {
        print("chat test"); await wait(0.5); a.assistant.chat.checkSignIn(); while a.assistant.chat.signedIn == nil { await wait(0.1) }; guard a.assistant.chat.signedIn == true else { print("Claude Code isn't signed in, so this can't be tried."); exit(2) }; a.create(Starter.all.first { $0.name == "Boom bap" }!, named: "Chat Test"); let was = a.song, c = a.assistant.chat, t0 = Date()
        c.ask("Give me two different hi-hat ideas for the verse."); var seen = ""
        while c.busy, Date().timeIntervalSince(t0) < 170 { if c.doing != seen { seen = c.doing; print("     \(Int(Date().timeIntervalSince(t0))) s: \(seen)"); fflush(stdout) }; await wait(0.2) }
        for l in c.lines { print((l.mine ? "  me: " : "  it: ") + l.text) }; check(!c.busy && c.lines.count == 2, "Claude answers"); check(a.assistant.offer != nil && a.song == was, "with ideas, and leaves the song alone"); if let o = a.assistant.offer { print("      \(o.title): \(o.options.map(\.name).joined(separator: ", "))"); a.assistant.tryOut(0); check(a.song != was, "the first one works") }; a.leave(); exit(failures == 0 ? 0 : 1)
    }
    /// Just stays open, silently and out of the way, for an assistant to connect to.
    static func serve(_ a: AppModel) async { print("ready"); fflush(stdout); await wait(900); a.leave(); exit(0) }
    static func assist(_ a: AppModel) async {
        print("assistant test"); await wait(0.5); guard let h = try? Helper() else { check(false, "the helper starts"); exit(1) }
        let hi = await h.send("initialize", ["protocolVersion": "2025-06-18", "capabilities": .object([:]), "clientInfo": ["name": "test-bot", "version": "1"]]); check(hi["result"]["serverInfo"]["name"].text == "composr", "the helper introduces itself"); check(await h.send("tools/list")["result"]["tools"].list?.count == Tools.all.count, "it lists its tools")
        var r = await h.tool("look"); check(r.failed && r.text.contains("No song is open"), "with no song open it says so", r.text)
        r = await h.tool("songs", ["action": "new", "name": "Robot Beat"]); check(!r.failed && a.isOpen && a.song.name.hasPrefix("Robot Beat") && !a.showStart, "it starts a song")
        r = await h.tool("change", ["why": "Built a beat", "do": [["op": "song", "tempo": 92, "key": "D minor"], ["op": "chords", "chords": "Dm9 | Bbmaj7 | Gm9 | A7"], ["op": "add_track", "name": "Drums", "sound": "Boom Bap Kit"], ["op": "add_track", "name": "Bass", "sound": "Upright Bass"], ["op": "add_track", "name": "Keys", "sound": "Suitcase EP"],
            ["op": "drums", "track": "Drums", "lines": ["Kick": "X..x......X..x..", "Snare": "....X..o....X...", "Closed hat": "X.x.x.x.X.x.x.xo"], "feel": "MPC swing"], ["op": "comp", "track": "Bass", "plays": "root", "rhythm": "x-----x...x-x..."], ["op": "comp", "track": "Keys", "plays": "chords", "voicing": "rootless", "rhythm": "x......x..x.....", "length": "ring"]]])
        check(!r.failed && a.song.parts.count == 3 && a.song.tempo == 92, "one request makes a whole beat", r.text); check(a.undoStack.count == 1 && a.undoName == "Undo Built a beat", "it's one undo step with a name", a.undoName); check(!a.assistant.glow.isEmpty, "the changed parts light up"); check(!a.playing, "nothing starts playing by itself")
        a.trackID = a.song.parts[1].id; a.play(from: 0); await wait(0.6); let at = a.engine.beat(), t = a.trackID, s = a.useID
        r = await h.tool("change", ["why": "Softer hats", "do": [["op": "strength", "track": "Drums", "drum": "hat", "amount": 70]]]); check(!r.failed && a.playing && a.trackID == t && a.useID == s && a.engine.beat() > at, "music and selection carry on through a change")
        r = await h.tool("look"); check(r.text.contains("track Bass") && r.text.contains("playing this section"), "it sees what's open"); r = await h.tool("look", ["track": "drums"]); check(r.text.contains("X..x .... ..X. .x.."), "it reads the beat back", r.text)
        let before = a.song; r = await h.tool("change", ["why": "x", "do": [["op": "song", "tempo": 120], ["op": "drums", "track": "Drums", "lines": ["Kick": "x!"]]]]); check(r.failed && a.song == before, "a mistake changes nothing", r.text)
        r = await h.tool("listen"); check(!r.failed && r.text.contains("LUFS") && r.text.contains("Bass"), "it can listen")
        // Ideas
        r = await h.tool("suggest", ["title": "Hats", "options": [["name": "Busy", "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "xxxxxxxxxxxxxxxx"]]]], ["name": "Sparse", "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "x...x...x...x..."]]]]]]); check(!r.failed && a.song == before && a.assistant.offer?.options.count == 2, "ideas wait without changing anything")
        let steps = a.undoStack.count; a.assistant.tryOut(0); check(a.song != before && a.trackID == a.song.parts[0].id, "trying one puts it in and shows it"); a.assistant.tryOut(1); a.assistant.tryOut(nil); check(a.song == before, "going back is exact"); a.assistant.tryOut(1); check(a.undoStack.count == steps + 1, "however much you flip, it's one undo step"); a.assistant.keep(); let kept = a.song; check(kept != before && a.assistant.offer == nil, "keeping one keeps it")
        r = await h.tool("look"); check(r.text.contains("kept \"Sparse\""), "it learns what was kept"); a.undo(); check(a.song == before, "undo takes a kept idea back"); a.redo(); check(a.song == kept, "and redo returns it")
        _ = await h.tool("suggest", ["title": "More", "options": [["name": "A", "do": [["op": "song", "tempo": 100]]]]]); a.assistant.tryOut(0); a.assistant.dismiss(); check(a.song == kept && a.undoStack.last?.label != "More", "discarding leaves no trace")
        let kept2 = a.undoStack.count; _ = await h.tool("suggest", ["title": "Tempo", "options": [["name": "Fast", "do": [["op": "song", "tempo": 130]]]]]); a.assistant.tryOut(0); a.assistant.keep(); let fast = a.song
        _ = await h.tool("suggest", ["title": "Tempo", "options": [["name": "Slow", "do": [["op": "song", "tempo": 70]]]]]); a.assistant.tryOut(0); a.assistant.dismiss(); check(a.song == fast && a.undoStack.count == kept2 + 1, "discarding an idea never touches one that was kept"); a.undo(); check(a.song == kept, "which can still be undone")
        let one = a.undoStack.count; a.editTrack(a.song.parts[0].id, "vol") { $0.volume = -9 }; a.editTrack(a.song.parts[1].id, "vol") { $0.volume = -9 }; check(a.undoStack.count == one + 2, "two tracks' volumes are two steps"); a.undo(); a.undo()
        // A disk that refuses to be written to
        let song = a.store!.url; try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: song.path); a.edit { $0.tempo = 93 }; await wait(1.4); check(a.saveError != nil, "a failed save is shown", a.saveError ?? ""); try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: song.path); a.retrySave(); check(a.saveError == nil, "and clears once it works"); a.undo()
        // Respecting the musician
        a.edit(label: "Mine") { $0.tempo = 95 }; r = await h.tool("undo"); check(r.failed && a.song.tempo == 95, "it can't undo the musician's work", r.text); a.undo(); r = await h.tool("change", ["why": "Faster", "do": [["op": "song", "tempo": 99]]]); r = await h.tool("undo"); check(!r.failed && a.song == kept, "it can undo its own")
        a.stop(); a.countIn = false; a.trackID = a.song.parts[2].id; a.record(); check(a.recording == .notes, "recording"); let w = Task { await h.tool("change", ["why": "Tempo", "do": [["op": "song", "tempo": 111]]]) }; await wait(1); check(a.song.tempo != 111, "it waits while you record"); a.stop(); r = await w.value; check(!r.failed && a.song.tempo == 111, "and goes ahead afterwards", r.text)
        // The rest
        r = await h.tool("change", ["why": "Arrange", "do": [["op": "build_song"], ["op": "balance"]]]); check(!r.failed && a.song.arrangement.count > 5, "it arranges and balances", r.text); r = await h.tool("versions", ["action": "save", "name": "Robot mix"]); check(!r.failed && a.history.headCommit?.message == "Robot mix", "it saves a version"); _ = await h.tool("change", ["why": "Break it", "do": [["op": "delete_track", "track": "Bass"]]]); r = await h.tool("versions", ["action": "restore", "name": "Robot mix"]); check(!r.failed && a.song.parts.count == 3, "and goes back to it")
        r = await h.tool("export", ["what": "section", "format": "wav"]); let path = r.text.components(separatedBy: "Saved ").last?.components(separatedBy: " (").first ?? ""; check(!r.failed && FileManager.default.fileExists(atPath: path), "it exports a file", r.text); r = await h.tool("export", ["what": "section", "format": "wav"]); check(!r.failed && !r.text.contains(path + " ("), "a second export doesn't replace the first", r.text)
        r = await h.tool("play", ["action": "song"]); await wait(0.4); check(a.playing && !a.loopSection, "it plays when asked"); r = await h.tool("play", ["action": "stop"]); check(!a.playing, "and stops")
        for k in Catalog.kinds { let q = await h.tool("find", ["kind": .string(k), "track": "Keys"]); check(!q.failed && q.text.count > 60, "it finds \(k)") }
        r = await h.tool("songs", ["action": "list"]); check(r.text.contains("Robot Beat"), "it lists songs")
        // How long one change takes, there and back
        let t0 = Date(); for i in 0..<20 { _ = await h.tool("change", ["why": "Tempo", "do": [["op": "song", "tempo": .number(Double(90 + i))]]]) }; let ms = Date().timeIntervalSince(t0) * 50; check(ms < 60, "a change takes \(Int(ms)) ms")
        // Leftovers
        let n = a.recents.count; a.create(Starter.all[0]); a.create(Starter.all[1]); a.findRecents(); check(a.recents.count == n + 1 && !FileManager.default.fileExists(atPath: AppModel.home.appendingPathComponent("Untitled.composr").path), "an untouched song leaves nothing behind", "\(n) \(a.recents.count)"); a.edit { $0.tempo = 101 }; let u = a.store!.url; a.create(Starter.all[0]); check(FileManager.default.fileExists(atPath: u.path), "a changed one stays")
        h.i.fileHandleForWriting.closeFile(); for _ in 0..<20 where h.p.isRunning { await wait(0.1) }; check(!h.p.isRunning, "the helper ends with its assistant"); print(failures == 0 ? "all fine" : "\(failures) failed"); a.leave(); exit(failures == 0 ? 0 : 1)
    }
}
