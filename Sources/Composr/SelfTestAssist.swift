import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference

/// Talks to the running app through the real helper, the way an AI assistant does. Run with COMPOSR_SELFTEST=assist and a COMPOSR_SOCKET of its own.
extension SelfTest {
    @MainActor final class Helper {
        let p = Process(), i = Pipe(), o = Pipe()
        private var id = 0, waiting: [Int: CheckedContinuation<JSON, Never>] = [:]
        init() throws {
            p.executableURL = Chat.helper
            p.standardInput = i
            p.standardOutput = o
            p.environment = ProcessInfo.processInfo.environment
            try p.run()
            let box = LineBox { l in
                Task { @MainActor in
                    if let j = JSON.parse(l), let n = j["id"].number { self.waiting.removeValue(forKey: Int(n))?.resume(returning: j) }
                }
            }
            o.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil } else { box.add(d) }
            }
        }
        func send(_ m: String, _ a: JSON = .object([:])) async -> JSON {
            id += 1
            let n = id
            return await withCheckedContinuation { c in
                waiting[n] = c
                i.fileHandleForWriting.write(
                    JSON.object(["jsonrpc": "2.0", "id": .number(Double(n)), "method": .string(m), "params": a]).data + [10])
            }
        }
        func tool(_ n: String, _ a: JSON = .object([:])) async -> (text: String, failed: Bool) {
            let r = await send("tools/call", ["name": .string(n), "arguments": a])["result"]
            return (r["content"].list?.first?["text"].text ?? "", r["isError"].bool ?? true)
        }
    }
    /// What Claude puts in needs the musician's words, can be switched off beside the message, and Claude hears about that.
    private static func holdsBack(_ a: AppModel, _ done: (Double) async -> Void) async {
        let h = a.assistant
        let c = h.chat
        func keys(_ more: [String: JSON] = [:]) -> JSON {
            var o: [String: JSON] = [
                "why": "Keys",
                "do": [
                    ["op": "add_track", "name": "Extra Keys", "sound": "Grand Piano"],
                    ["op": "notes", "track": "Extra Keys", "bar": 1, "bars": 2, "notes": "1:1 C3 1, 1:3 Eb3 1"],
                ],
            ]
            for (k, v) in more { o[k] = v }
            return .object(o)
        }
        _ = await h.handle(
            "change",
            [
                "why": "Lead",
                "do": [
                    ["op": "add_track", "name": "Old Lead", "sound": "Dark Pluck"],
                    ["op": "notes", "track": "Old Lead", "bar": 1, "bars": 2, "notes": "1:1 C3 1, 1:3 Eb3 1"],
                ], "sure": true,
            ], "Claude")
        check(a.song.parts.contains { $0.name == "Old Lead" }, "a song with something in it")
        c.ask("slow, the lead is weak, you decide")
        let no = await h.handle("change", keys(), "Claude")
        check(
            no.failed && no.text.contains("Extra Keys") && !a.song.parts.contains { $0.name == "Extra Keys" },
            "something extra is sent back", no.text)
        let lie = await h.handle("change", ["why": "Keys", "do": [], "fix": true, "asked": ["add a piano"]], "Claude")
        check(lie.failed, "also with words nobody said", lie.text)
        let yes = await h.handle("change", ["why": "Keys", "do": [], "fix": true, "asked": ["you decide"]], "Claude")
        check(!yes.failed && a.song.parts.contains { $0.name == "Extra Keys" }, "with the musician's own words it goes in", yes.text)
        let e = h.log.last
        check(e?.added.count == 1 && e?.added.first?.plays(in: a.song) == true, "and has a switch in the chat", "\(e?.added ?? [])")
        await done(15)
        if let x = e?.added.first {
            a.edit(label: "Switched Off") { x.turn(false, in: &$0) }
            let g = h.glance
            check(
                g.contains("the musician: muted Extra Keys") && g.contains("Extra Keys (Grand Piano) (they switched it off)"),
                "Claude is told what was switched off", String(g.suffix(400)))
            a.undo()
            check(!h.glance.contains("they switched it off"), "and that it's back on", String(h.glance.suffix(300)))
        }
    }
    /// The Claude window with a stand-in for Claude: streaming, waiting, stopping, crashing and coming back.
    static func window(_ a: AppModel) async {
        a.singing = false
        print("window test")
        await wait(0.5)
        let as_ = a.assistant
        let c = as_.chat
        func done(_ s: Double = 15) async {
            let t = Date()
            while c.busy, Date().timeIntervalSince(t) < s { await wait(0.02) }
        }
        a.newSong(named: "Talk")
        let first = a.store!.url
        as_.open = true
        for _ in 0..<250 where c.signedIn == nil { await wait(0.1) }
        check(c.signedIn == true, "it knows Claude is signed in")
        c.ask("hello")
        check(c.busy && c.lines.count == 1, "asking shows at once")
        var partial = false
        while c.busy {
            if !c.writing.isEmpty, c.writing.count < 20 { partial = true }
            await wait(0.01)
        }
        check(partial, "the answer appears word by word")
        check(
            c.lines.last?.text == "turn 1, new, sees the song: hello", "Claude gets the song along with the question",
            c.lines.last?.text ?? "")
        as_.point(at: "the kick")
        c.ask("louder")
        await done()
        check(
            c.lines.last?.text.contains("turn 2") == true && c.lines.last?.text.contains("About the kick: louder") == true
                && c.about == nil, "the same Claude answers again, about what was pointed at", c.lines.last?.text ?? "")
        c.ask("one")
        c.ask("two")
        c.ask("three")
        check(c.waiting.count == 2, "you can type ahead")
        c.unqueue(0)
        await done()
        await wait(0.1)
        await done()
        check(
            c.lines.last?.text.hasSuffix("three") == true && !c.lines.contains { $0.text == "two" }, "and take it back",
            c.lines.last?.text ?? "")
        c.ask("slow")
        // Stopped once half of it is there, however long that takes on a busy Mac.
        for _ in 0..<50 where c.writing != "half an ans" { await wait(0.1) }
        c.cancel()
        check(!c.busy && c.lines.last?.text == "half an ans", "stopping keeps what was said")
        c.ask("next")
        await done()
        check(
            c.lines.last?.text.hasSuffix("next") == true && !c.lines.contains { $0.text.contains("LATE") },
            "a stopped answer never turns up later", c.lines.last?.text ?? "")
        await holdsBack(a, done)
        c.ask("crash")
        await done()
        check(c.lines.last?.failed == true, "a crash is said plainly", c.lines.last?.text ?? "")
        let n = c.lines.count
        c.ask("back")
        await done()
        check(
            c.lines.last?.text.contains("resumed") == true && c.lines.count == n + 2, "and the conversation goes on",
            c.lines.last?.text ?? "")
        // What was typed ahead isn't lost with an answer that fails, nor by pressing Stop.
        c.ask("crash")
        c.ask("typed ahead")
        await done()
        check(
            c.lines.last?.failed == true && c.waiting.map(\.q) == ["typed ahead"], "a failed answer leaves what was typed ahead",
            "\(c.waiting)")
        c.ask("on we go")
        await done()
        await wait(0.1)
        await done()
        check(
            c.lines.last?.text.hasSuffix("typed ahead") == true && c.waiting.isEmpty, "which goes out after the next one",
            c.lines.last?.text ?? "")
        c.ask("slow")
        c.ask("this too")
        await wait(0.2)
        c.cancel()
        check(c.draft == "this too" && c.waiting.isEmpty, "Stop puts it back into the box", c.draft)
        c.draft = ""
        a.edit { $0.tempo = 99 }
        a.saveNow()
        let had = c.lines.map(\.text)
        a.newSong(named: "Other")
        check(c.lines.isEmpty, "another song starts with an empty conversation")
        a.open(first)
        check(c.lines.map(\.text) == had, "and coming back brings yours back")
        c.ask("again")
        await done()
        check(
            c.lines.last?.text.contains("resumed") == true, "Claude remembers it too",
            c.busy ? "still busy" : c.lines.last?.text ?? "nothing")
        // Try Again works in a song that was closed since.
        c.ask("crash")
        await done()
        a.newSong(named: "Between")
        check(c.draft.isEmpty, "another song has a box of its own")
        a.open(first)
        let tried = c.lines.count
        c.retry()
        check(c.busy && c.lines.count == tried - 1, "Try Again works after reopening the song", "\(c.lines.count) of \(tried)")
        await done()
        try? Data(#"{"session":"gone","lines":[]}"#.utf8).write(to: first.appendingPathComponent("chat.json"))
        c.open(first)
        c.ask("old")
        await done()
        check(
            c.lines.last?.text.contains("new, sees") == true && c.lines.filter { $0.mine }.count == 1,
            "a forgotten conversation starts afresh by itself", c.lines.last?.text ?? "")
        // Words typed by hand stay, whatever happens around them.
        func words() -> NSTextView? {
            func go(_ v: NSView) -> NSTextView? {
                (v as? NSTextView).flatMap { $0.isFieldEditor ? nil : $0 } ?? v.subviews.lazy.compactMap(go).first
            }
            return main?.contentView.flatMap(go)
        }
        a.writing = true
        await wait(0.6)
        if let v = words() {
            main?.makeFirstResponder(v)
            v.insertText("She said wait for me\nWhen she go, she never come back", replacementRange: NSRange(location: 0, length: 0))
            await wait(0.2)
            let all = "She said wait for me\nWhen she go, she never come back"
            check(a.song.lyrics == all, "typed words are in the song at once", a.song.lyrics ?? "none")
            a.panelOpen = false
            await wait(0.4)
            a.writing = false
            // Opened again while it still slides away, it's the same text with its own undo. Here it's gone first.
            for _ in 0..<60 where words() != nil { await wait(0.05) }
            check(words() == nil, "the lyrics close")
            a.writing = true
            await wait(0.5)
            check(a.song.lyrics == all && words()?.string == all, "they survive closing the lyrics", words()?.string ?? "no text")
            if let v = words() {
                v.undoManager?.undo()
                await wait(0.2)
                check(a.song.lyrics == all, "an old undo step can't eat them", a.song.lyrics ?? "none")
                main?.makeFirstResponder(v)
                v.setSelectedRange(NSRange(location: (all as NSString).length, length: 0))
                v.insertText("\nnow", replacementRange: v.selectedRange())
                await wait(0.2)
                v.undoManager?.undo()
                await wait(0.2)
                check(a.song.lyrics == all, "undo takes back what was just typed", a.song.lyrics ?? "none")
            }
            a.edit { $0.lyrics = all + "\nBut I stay" }
            await wait(0.3)
            words()?.undoManager?.undo()
            await wait(0.2)
            check(a.song.lyrics == all + "\nBut I stay", "a line put in by Claude isn't torn apart by undo", a.song.lyrics ?? "none")
            a.saveNow()
            let u = a.store!.url
            a.newSong(named: "Elsewhere")
            a.open(u)
            await wait(0.4)
            check(a.song.lyrics == all + "\nBut I stay" && words()?.string == a.song.lyrics, "and they're there tomorrow")
            a.undo()
            a.assistant.open = true
            await wait(0.3)
        } else {
            check(false, "there's a place to write lyrics")
        }
        // Chats from before are kept, and Claude remembers them when you go back.
        c.ask("remember this")
        await done()
        let old = c.lines.map(\.text)
        let n0 = c.past.count
        c.startOver()
        check(
            c.lines.isEmpty && c.past.count == n0 + 1 && c.past[0].title == "old", "a new chat keeps the one before",
            c.past.first?.title ?? "")
        c.ask("fresh")
        await done()
        check(c.lines.last?.text.contains("new, sees") == true, "and starts from nothing", c.lines.last?.text ?? "")
        _ = await as_.handle("change", ["why": "Faster", "do": [["op": "song", "tempo": 131]]], "Claude")
        check(as_.log.contains { $0.at >= c.since }, "a change shows up in the chat it was made in")
        c.startOver()
        check(!as_.log.contains { $0.at >= c.since }, "and not in the next one")
        c.goBack(to: c.past[0].id)
        a.undo()
        c.goBack(to: c.past.first { $0.title == "old" }!.id)
        check(c.lines.map(\.text) == old && c.past.count == n0 + 1 && c.past[0].title == "fresh", "an earlier chat comes back whole")
        c.ask("still there?")
        await done()
        check(c.lines.last?.text.contains("resumed") == true, "and Claude remembers it", c.lines.last?.text ?? "")
        let u = a.store!.url
        a.saveNow()
        c.open(u)
        check(c.past.count == n0 + 1, "earlier chats are saved with the song")
        c.startOver()
        c.startOver()
        check(c.past.count == n0 + 2, "an empty chat isn't kept")
        // A Claude Code that's too old for the newest model says so, updates when asked, and the conversation goes on.
        do {
            let h = AppModel.home
            let note = h.appendingPathComponent("claude.json")
            let fails = h.appendingPathComponent("update-fails")
            for f in ["claude.json", "update-fails", "claude-version"] {
                try? FileManager.default.removeItem(at: h.appendingPathComponent(f))
            }
            UserDefaults.standard.removeObject(forKey: "skippedModel")
            func soon(_ ok: () -> Bool) async { for _ in 0..<60 where !ok() { await wait(0.05) } }
            c.checkVersion()
            await wait(0.4)
            check(c.newer == nil, "nothing is said while nothing is missing")
            try? Data(
                #"{"additionalModelOptionsCache":[{"value":"cc-update-required-1","label":"Opus 9.9 (disabled)","description":"Update to 2.1.354+ to use Opus 9.9","disabled":true}]}"#
                    .utf8
            ).write(to: note)
            c.checkVersion()
            await soon { c.newer != nil }
            check(
                c.newer?.model == "Opus 9.9" && c.newer?.needs == "2.1.354", "a model that needs a newer Claude Code is announced",
                "\(String(describing: c.newer))")
            try? Data().write(to: fails)
            c.update()
            check(c.updating, "it shows that it's updating")
            await soon { !c.updating }
            check(c.stuck && c.newer != nil, "an update that didn't work is said")
            try? FileManager.default.removeItem(at: fails)
            c.ask("slow")
            await wait(0.2)
            c.update()
            await soon { !c.updating }
            check(c.newer == nil && !c.stuck && c.busy, "once updated it's gone, and the answer under way isn't cut off")
            c.cancel()
            await done()
            c.ask("after the update")
            await done()
            check(c.lines.last?.text.contains("resumed") == true, "the new Claude goes on where the old one was", c.lines.last?.text ?? "")
            try? FileManager.default.removeItem(at: h.appendingPathComponent("claude-version"))
            c.checkVersion()
            await soon { c.newer != nil }
            c.skipVersion()
            c.checkVersion()
            await wait(0.4)
            check(c.newer == nil, "whoever doesn't want it isn't asked again")
            UserDefaults.standard.removeObject(forKey: "skippedModel")
            try? FileManager.default.removeItem(at: note)
        }
        // Claude opening a song keeps talking
        c.ask("slow")
        await wait(0.2)
        _ = await as_.handle("songs", ["action": "new", "name": "By Claude"], "Claude")
        check(a.song.name == "By Claude" && c.busy && !c.lines.isEmpty, "when Claude opens a song, the conversation comes along")
        c.cancel()
        // Afterwards each song has a Claude of its own, and no chat is lost on the way.
        a.newSong(named: "Here")
        c.ask("make this one")
        await done()
        let here = a.store!.url
        let before = c.lines.map(\.text)
        let long = "start another " + String(repeating: "and go on with it ", count: 20)
        c.ask(long)
        await wait(0.15)
        _ = await as_.handle("songs", ["action": "new", "name": "Next"], "Claude")
        await done()
        check(
            a.song.name == "Next" && c.lines.count == 2 && c.lines[0].mine && c.past.isEmpty,
            "a new song starts with what was asked for it", "\(c.lines.count) \(c.past.count)")
        c.ask("and now?")
        await done()
        check(
            c.lines.last?.text.contains("turn 1, new") == true && c.lines.last?.text.contains("what came before") == true,
            "with a Claude that starts fresh and knows how it came about", c.lines.last?.text ?? "")
        a.saveNow()
        c.ask(long)
        await wait(0.15)
        _ = await as_.handle("songs", ["action": "open", "name": "Here"], "Claude")
        await done()
        check(
            a.store?.url.lastPathComponent == here.lastPathComponent && c.past.contains { $0.lines.map(\.text).starts(with: before) },
            "opening a song with a chat keeps that chat", "\(c.past.count)")
        // One Claude opens to work on is the song it is. It once counted as empty, and a small fix to it as a new beat that's far too long.
        a.newSong(named: "Full")
        _ = await as_.handle(
            "change",
            [
                "why": "Beat",
                "do": [
                    ["op": "add_track", "name": "Keys", "sound": "Grand Piano"],
                    [
                        "op": "notes", "track": "Keys", "bar": 1, "bars": 24,
                        "notes": "1:1 C3 4, 5:1 Eb3 4, 9:1 G3 4, 13:1 C3 4, 17:1 Ab3 4, 21:1 G3 4",
                    ],
                ],
            ], "Claude")
        let full = a.song.totalBeats
        a.newSong(named: "Other")
        c.ask(long)
        await wait(0.15)
        _ = await as_.handle("songs", ["action": "open", "name": "Full"], "Claude")
        let fix = await as_.handle("change", ["why": "Softer", "do": [["op": "edit_track", "track": "Keys", "volume": -9]]], "Claude")
        check(full >= 90 && !fix.failed, "a song Claude opens itself can be worked on at once", "\(full) \(fix.text.prefix(200))")
        c.cancel()
        await done()
        _ = await as_.handle(
            "suggest", ["title": "Tempo", "options": [["name": "Fast", "do": [["op": "song", "tempo": 150]]]]], "Claude")
        await wait(0.3)
        check(as_.offer != nil, "ideas show up in the conversation")
        as_.dismiss()
        a.leave()
        print(failures == 0 ? "all fine" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
    /// Asks the real Claude something from inside the app. Uses a little of the signed-in plan, so it only runs when called for.
    static func chat(_ a: AppModel) async {
        print("chat test")
        await wait(0.5)
        a.assistant.chat.checkSignIn()
        while a.assistant.chat.signedIn == nil { await wait(0.1) }
        guard a.assistant.chat.signedIn == true else {
            print("Claude Code isn't signed in, so this can't be tried.")
            exit(2)
        }
        a.newSong(named: "Words")
        a.edit {
            $0.lyrics =
                "[Verse]\nwalking home alone at night\ncity's cold but I'm alright\nevery window's got a face\nnone of them know my name"
        }
        let was = a.song.lyrics
        let c = a.assistant.chat
        for (k, q) in [
            (
                "next",
                "Offer 4 possible next lines after line 5 of my lyrics (\"none of them know my name\"). Match my voice, language and the syllable count nearby. Each should take the thought somewhere different. Use the lyrics tool with kind next."
            ),
            (
                "words",
                "Offer 8 to 12 words or short phrases that rhyme with the end of line 4 of my lyrics (\"every window's got a face\") and fit what the song is about. Mix clean and near rhymes, no obvious ones first. Use the lyrics tool with kind words."
            ),
        ] {
            a.assistant.words = []
            let t0 = Date()
            c.ask(q)
            while c.busy, Date().timeIntervalSince(t0) < 120 { await wait(0.3) }
            print("took \(Int(Date().timeIntervalSince(t0))) s; it: \(c.lines.last?.text ?? "")")
            for w in a.assistant.words.first?.items ?? [] { print("   \(w)  (\(Lyrics.syllables(w)))") }
            check(a.assistant.words.first?.kind == k && a.song.lyrics == was, "lyrics: \(k) are offered, and the words stay yours")
        }
        a.saveNow()
        exit(failures == 0 ? 0 : 1)
    }
    /// The whole way from an empty song: asks for a beat, and prints what came back so it can be judged. COMPOSR_ASK says for what.
    static func beat(_ a: AppModel) async {
        let q = ProcessInfo.processInfo.environment["COMPOSR_ASK"] ?? "make a sad guitar trap beat"
        print("beat test: \(q)")
        await wait(0.5)
        if let p = ProcessInfo.processInfo.environment["COMPOSR_OPEN"] {
            a.open(URL(fileURLWithPath: p))
            a.assistant.chat.startOver()
        } else {
            a.newSong(named: "Asked")
        }
        let c = a.assistant.chat
        let t0 = Date()
        c.ask(q)
        while c.busy, Date().timeIntervalSince(t0) < 420 { await wait(0.5) }
        print("took \(Int(Date().timeIntervalSince(t0))) s")
        if let q2 = ProcessInfo.processInfo.environment["COMPOSR_THEN"] {
            let t1 = Date()
            let n = a.assistant.log.count
            c.ask(q2)
            var first: Double?
            while c.busy, Date().timeIntervalSince(t1) < 200 {
                if first == nil, !c.writing.isEmpty || c.doing != "Thinking…" { first = Date().timeIntervalSince(t1) }
                await wait(0.05)
            }
            print(
                String(
                    format: "follow-up took %.0f s, first sign of life after %.1f s, %d changes", Date().timeIntervalSince(t1), first ?? -1,
                    a.assistant.log.count - n))
        }
        for l in c.lines { print((l.mine ? "me: " : "it: ") + l.text) }
        for e in a.assistant.log { print("did: \(e.what)") }
        if a.assistant.offer != nil {
            print("offered: \(a.assistant.offer!.options.map(\.name))")
            a.assistant.tryOut(0)
        }
        let f = a.assistant.focus
        print(Describe.overview(a.song, f))
        for x in a.song.sections {
            for t in a.song.parts where x.parts[t.id]?.isEmpty == false { print(Describe.part(t, Place(x.id), a.song)) }
        }
        let s = a.song
        let st = a.engine.store
        print(
            await Task.detached {
                Ear.listen(s, store: st, scope: .section(s.sections.max { $0.parts.count < $1.parts.count }!.id, use: nil), title: "it")
            }.value)
        let u = AppModel.home.appendingPathComponent("asked.m4a")
        try? AudioFiles.write(await Task.detached { Exporter.render(s, store: st, tail: 2) }.value, to: u, format: .m4a)
        a.saveNow()
        exit(0)
    }
    /// Someone who sings: a pattern for the voice, takes over takes, words that follow. A made-up voice stands in for the microphone.
    static func voice(_ a: AppModel) async {
        print("voice test")
        await wait(0.5)
        a.newSong(named: "Singer")
        func sing(_ from: Double, _ beats: Double, gain: Double = 0.3, after quiet: Double = 0) -> Recording {
            let perBeat: Double = 60 / a.song.tempo * engineRate
            let n = Int(beats * perBeat)
            let tune: [Double] = [59, 60, 57, 55, 59, 62, 59, 54]
            var ph = 0.0
            var x = [Float]()
            x.reserveCapacity(n)
            for i in 0..<n {
                let b = Double(i) / perBeat
                let k = Int(b)
                let f = b - Double(k)
                let hz = 440 * pow(2, (tune[k % 8] - 69) / 12)
                ph += 2 * .pi * hz / engineRate
                if b < quiet {
                    x.append(0.0002 * Float.random(in: -1...1))
                    continue
                }
                let y: Double = sin(ph) + 0.5 * sin(2 * ph) + 0.25 * sin(3 * ph)
                let e: Double = min(1, f * 30) * min(1, max(0, (0.85 - f) * 30))
                x.append(Float(y * gain * e))
            }
            return Recording(channels: [x], passes: [0], passLength: Double(n) / engineRate, startBeat: from, dropped: 0)
        }
        /// A song with a beat in it, that long.
        func beat(_ name: String, bars: Int) async {
            _ = await a.assistant.handle("songs", ["action": "new", "name": .string(name)], "Claude")
            let r = await a.assistant.handle(
                "change",
                [
                    "sure": true, "why": "Beat",
                    "do": [
                        ["op": "song", "tempo": 120, "key": "E minor"],
                        ["op": "drums", "track": "Drums", "bar": 1, "bars": .number(Double(bars)), "lines": ["Kick": "X...x...X...x..."]],
                    ],
                ], "Claude")
            if r.failed || a.song.parts[0].kind != .drums || a.song.totalBeats != Double(bars) * 4 {
                check(false, "a beat to sing over", r.text)
            }
        }
        /// The recordings of a track, from the first on.
        func sung(_ t: ID) -> [(p: Song.Placed, c: AudioClip)] {
            a.song.regions(on: t).compactMap { p in a.song.clip(in: p.use.id).map { (p, $0) } }
        }
        func told(_ t: ID) -> String {
            sung(t).map { "\($0.p.start)–\(String(format: "%.1f", $0.p.end)) takes \($0.c.takes.count)" }.joined(separator: ", ")
        }
        await beat("Singer", bars: 100)
        _ = await a.assistant.handle(
            "change",
            [
                "why": "Voice",
                "do": [
                    ["op": "add_track", "kind": "audio", "name": "Vocals"],
                    ["op": "lyrics", "mode": "all", "text": "[Verse]\nfirst line here\nsecond line there\nlast one"],
                ],
            ], "Claude")
        let voc = a.song.parts.first { $0.name == "Vocals" }!.id
        let drums = a.song.parts[0].id
        a.trackID = voc
        a.seek(0)
        var from = a.readyVoice()
        check(from == 0, "recording begins at the playhead")
        a.keepVoice(sing(from, 32))
        a.stop()
        check(
            sung(voc).count == 1 && sung(voc)[0].p.start == 0 && a.useID == sung(voc)[0].p.use.id, "it lands there, as a region", told(voc))
        for k in 0..<4 {
            a.trackID = voc
            a.seek(Double(k * 8))
            await wait(0.1)
            from = a.readyVoice()
            a.keepVoice(sing(from, 16, gain: k == 1 ? 0.03 : 0.3))
            a.stop()
        }
        check(
            sung(voc).count == 1 && sung(voc)[0].c.takes.count == 5, "singing it again adds takes, never regions on top of each other",
            told(voc))
        // The same with the beat selected before.
        a.open(region: a.song.regions(on: drums)[0].use.id)
        a.trackID = voc
        a.seek(4)
        await wait(0.1)
        from = a.readyVoice()
        a.keepVoice(sing(from, 16))
        a.stop()
        check(sung(voc).count == 1 && sung(voc)[0].c.takes.count == 6, "also with another region selected", told(voc))
        let c = sung(voc)[0].c
        let loud = c.takes.map { t -> Double in
            var one = c
            one.takes = [t]
            one.comp = [CompSpan(start: 0, take: t.id)]
            let x = a.engine.store.flatten(one)[0]
            return Exporter.measure([x, x]).integrated
        }
        check(
            loud.max()! - loud.min()! < 1.5, "every take is equally loud, also the quiet one",
            loud.map { String(format: "%.1f", $0) }.joined(separator: " "))
        let n0 = a.undoStack.count
        a.undo()
        check(
            sung(voc)[0].c.takes.count == 5 && a.undoStack.count == n0 - 1, "a take is one undo step")
        // Deleted to sing it again: the new one has the mix of the old one.
        do {
            _ = await a.assistant.handle(
                "change",
                [
                    "why": "Mix",
                    "do": [
                        [
                            "op": "recording", "track": "Vocals", "bar": "all", "level": -5.5,
                            "tune": ["on": true, "to": "scale", "amount": 90, "retune": 20],
                        ]
                    ],
                ], "Claude")
            let was = sung(voc)[0].c
            a.regionsPicked = Set(sung(voc).map(\.p.use.id))
            a.deleteSelection()
            check(sung(voc).isEmpty && was.tuning.on && abs(was.gain + 5.5) < 0.01, "the old recording is tuned, and gone", told(voc))
            let r = await a.assistant.handle("look", ["track": "Vocals"], "Claude")
            check(
                r.text.contains("next recording on it starts with -5.5 dB, pitch corrected 90%"),
                "Claude is told what the next one starts with", r.text)
            a.trackID = voc
            a.seek(0)
            await wait(0.1)
            from = a.readyVoice()
            a.keepVoice(sing(from, 16))
            a.stop()
            await wait(0.3)
            for _ in 0..<200 where a.placings > 0 { await wait(0.1) }
            let c = sung(voc).first?.c
            check(
                c?.tuning.on == true && abs((c?.tuning.strength ?? 0) - 0.9) < 0.01 && abs((c?.gain ?? 0) + 5.5) < 0.01,
                "singing it again after deleting it keeps the tuning and the level", "\(c?.tuning.strength ?? -1), \(c?.gain ?? 99) dB")
        }
        // Record and Stop as a singer presses them, with the beat turned down meanwhile. Only the microphone is made up.
        do {
            let was = (a.beatWhileRecording, a.song.track(drums)?.volume)
            func lower(_ t: ID) -> Float { a.engine.currentPlan()?.lower(t) ?? -1 }
            a.madeUpTake = { sing($0, 16) }
            for (db, monitor) in [(-6.0, false), (-6, true), (0, false)] {
                a.beatWhileRecording = db
                a.edit { s in if let i = s.trackIndex(voc) { s.tracks[i].monitor = monitor } }
                a.regionsPicked = Set(sung(voc).map(\.p.use.id))
                a.deleteSelection()
                a.trackID = voc
                a.seek(32)
                await wait(0.1)
                let steps = a.stepMark
                a.record()
                await wait(0.6)
                let down = Float(pow(10, db / 20))
                let how = "\(Int(db)) dB\(monitor ? ", hearing yourself" : "")"
                check(
                    a.recording == .audio && a.playing && abs(lower(drums) - down) < 0.01 && lower(voc) == 1 && a.direct == monitor,
                    "while you sing, only the beat steps back (\(how))", "drums \(lower(drums)), voice \(lower(voc))")
                a.record()
                a.engine.flush()
                await wait(0.3)
                check(
                    a.recording == nil && a.playing && lower(drums) == 1 && lower(voc) == 1 && !a.direct && a.singingOn.isEmpty,
                    "after Stop the beat is back, and the take plays (\(how))", "drums \(lower(drums))")
                check(
                    sung(voc).count == 1 && sung(voc)[0].p.start == 32 && sung(voc)[0].c.takes.count == 1 && sung(voc)[0].c.tuning.on
                        && a.stepMark == steps + 1 && a.song.track(drums)?.volume == was.1,
                    "the take lies where it was sung, in one step, and no fader moved (\(how))", "\(told(voc)), \(a.stepMark - steps) steps"
                )
                a.stop()
            }
            a.madeUpTake = nil
            a.beatWhileRecording = was.0
        }
        let singer = a.store!.url
        // A session as with a producer: the lead, then real doubles behind it, then the mix. Only the microphone is made up.
        do {
            await beat("Session", bars: 24)
            a.addTrack(.audio)
            a.editTrack { $0.name = "Lead" }
            let v = a.trackID!
            a.edit { s in
                s.markers = [Marker(name: "Verse", at: 0, length: 32), Marker(name: "Hook", at: 32, length: 16), Marker(name: "Hook", at: 64, length: 16)]
            }
            a.seek(32)
            await wait(0.1)
            a.keepVoice(sing(a.readyVoice(), 15))
            a.stop()
            await wait(0.3)
            for _ in 0..<200 where a.placings > 0 { await wait(0.1) }
            a.edit { s in _ = s.copy(s.regions(on: v).map(\.use.id), by: 32) }
            check(a.layerPart(of: v)?.name == "Hook" && a.nextLayer(of: v) == .doubleLeft, "the hook is what gets doubled first", told(v))
            func layer(_ k: VoiceLayer.Kind) async -> ID? {
                a.trackID = v
                a.madeUpTake = { from in sing(from, 32 + 15 - from, gain: 0.2, after: 32 - from) }
                a.recordLayer(k)
                for _ in 0..<100 where a.recording == nil { await wait(0.1) }
                let on = a.recording == .audio && a.trackID != v && a.track?.sings?.kind == k
                let steps = a.stepMark
                await wait(0.3)
                a.record()
                await wait(0.3)
                a.stop()
                a.madeUpTake = nil
                check(on && a.stepMark == steps + 1, "\(k.title) records on a track of its own, in one step", "\(a.track?.name ?? "") \(a.stepMark - steps)")
                return a.song.layer(k, of: v)?.id
            }
            for k in [VoiceLayer.Kind.doubleLeft, .doubleRight, .harmonyAbove] {
                guard let t = await layer(k) else {
                    check(false, "\(k.title) is there")
                    continue
                }
                check(
                    sung(t).count == 2 && abs(sung(t)[1].p.start - sung(t)[0].p.start - 32) < 0.01 && sung(t)[0].c.align?.to == v && a.hasLayer(k, of: v)
                        && a.span == nil,
                    "\(k.title) lies in both hooks and follows the lead", told(t))
            }
            check(a.song.guides.count == 1 && a.song.guides[0].mute && a.song.melody(on: a.song.guides[0].id).count > 4, "the harmony had a melody to sing to, silent afterwards")
            check(a.nextLayer(of: v) == .harmonyBelow && a.notice?.contains("Low Harmony") == true, "what comes next is said", a.notice ?? "")
            let was = a.song
            a.mixVocals("Emo Rap")
            check(a.finishing != nil, "mixing goes on in the background")
            for _ in 0..<600 where a.finishing != nil { await wait(0.1) }
            let m = a.song.track(v)
            check(
                m?.automation?.contains { $0.target == "send.echo" } == true && m?.effects.contains { $0.type == "drive" } == true
                    && m?.effects.contains { $0.type == "doubler" } == false && a.song.sections.count == was.sections.count, "the vocals are mixed, with real doubles", a.notice ?? "")
            a.undo()
            check(a.song == was, "one undo brings back the mix before")
            // Three times round a loop: the best lines are put together by themselves.
            a.edit { s in s.delete(regions: s.regions(on: v).map(\.use.id)) }
            a.trackID = v
            var r = sing(32, 24)
            r.passes = [0, 4, 8]
            r.passLength = 4
            a.keepVoice(r, play: false)
            for _ in 0..<200 where a.finishing != nil { await wait(0.1) }
            check(sung(v).count == 1 && sung(v)[0].c.takes.count == 3 && a.notice?.hasPrefix("Kept 3 takes.") == true, "takes from a loop are compared right away", a.notice ?? "")
            // From the lowest note to the highest.
            var ph = 0.0
            a.voiceRange.madeUp = { at in
                (0..<7200).map { i in
                    let t = at + Double(i) / engineRate
                    ph += Pitch.frequency(43 + (t / 0.5).rounded(.down).truncatingRemainder(dividingBy: 18)) / engineRate
                    let on = t.truncatingRemainder(dividingBy: 0.5) < 0.42
                    return on ? Float(0.2 * (sin(ph * 2 * .pi) + 0.5 * sin(ph * 4 * .pi) + 0.3 * sin(ph * 6 * .pi))) : 0
                }
            }
            a.voiceRange.start(a)
            for _ in 0..<90 {
                a.voiceRange.tick(a)
                await wait(0.03)
            }
            let g = a.voiceRange.range
            check(g.map { abs($0.low - 43) < 2 && abs($0.high - 60) < 3 } == true, "the range is heard", "\(String(describing: g))")
            if let g {
                let key = a.song.key
                let f = VoiceRange.fit([(37, 1), (40, 1), (42, 1), (44, 2)], key: key, comfort: g.comfort)
                a.use(f, g)
                check(f.shift != 0 && a.song.key == f.key && Remembered.you.contains("Voice range, measured:"), "the song moves to the key that suits it", "\(f)")
                a.use(f, g)
                check(Remembered.you.components(separatedBy: "Voice range, measured:").count == 2, "the range is kept once")
            }
            a.voiceRange.madeUp = nil
        }
        // Part by part, the way songs are really recorded: listen to the first part, then sing the next.
        do {
            await beat("Parts", bars: 40)
            a.addTrack(.audio)
            a.editTrack { $0.name = "Voice" }
            let v = a.trackID!
            a.seek(17.2)
            await wait(0.1)
            var at = a.readyVoice()
            check(at == 16, "recording begins on a bar line", "\(at)")
            a.keepVoice(sing(at, 17))
            await wait(0.7)
            at = a.readyVoice()
            check(at == 16, "trying again begins at the same spot", "\(at)")
            a.keepVoice(sing(at, 32, after: 16))
            a.stop()
            let one = sung(v)[0]
            check(
                sung(v).count == 2 && one.p.start == 16 && one.p.end <= sung(v)[1].p.start && sung(v)[1].p.start < 32.5
                    && abs(sung(v)[1].p.end - 48) < 0.6, "listening first and singing later keeps the first part",
                "\(told(v)) \(one.c.compRegions.map { "\($0.take.name) \(String(format: "%.1f", $0.start))" })")
            // What's worked out about a take in the background is done first, so later changes can only come from singing.
            await wait(0.3)
            for _ in 0..<200 where a.placings > 0 { await wait(0.1) }
            let one2 = sung(v)[0].c
            // The next part further on is a region of its own, and only as long as what was sung.
            a.seek(64)
            await wait(0.1)
            at = a.readyVoice()
            a.keepVoice(sing(at, 24, after: 7))
            a.stop()
            check(
                sung(v).count == 3 && sung(v)[2].p.start >= 70 && sung(v)[2].p.start < 71.5 && sung(v)[0].c == one2,
                "a new part sits where it's sung, and the first stays as it is", told(v))
            // A second voice over the first is left alone.
            a.addVoice()
            let two = a.trackID!
            a.seek(16)
            await wait(0.1)
            at = a.readyVoice()
            a.keepVoice(sing(at, 24))
            a.stop()
            check(two != v && sung(two).count == 1 && sung(v)[0].c == one2, "a second voice over it leaves the first alone", told(two))
        }
        // Recording over a loop, a take nobody can hear, and a crash in the middle of one.
        do {
            await beat("Rounds", bars: 16)
            a.addVoice()
            a.loop(16...32)
            var r = sing(a.readyVoice(), 48)
            r.passes = [0, 8, 16]
            r.passLength = 8
            let steps = a.stepMark
            check(r.startBeat == 16, "recording in a loop begins where it begins", "\(r.startBeat)")
            a.keepVoice(r)
            a.stop()
            check(
                a.part?.clips.count == 1 && a.part?.clips.first?.takes.count == 3 && a.stepMark == steps + 1 && a.song.files.count == 1,
                "every time round is a take, in one step", "\(a.part?.clips.first?.takes.count ?? 0) takes, \(a.stepMark - steps) steps")
            check(a.trackID.map { abs(sung($0)[0].p.start - 16) < 0.5 } == true, "where the loop is", told(a.trackID!))
            let used = a.part?.clips.first?.comp
            var hush = sing(16, 16)
            hush.channels = [hush.channels[0].map { $0 * 0.002 }]
            _ = a.readyVoice()
            a.keepVoice(hush)
            a.stop()
            check(
                a.part?.clips.first?.takes.count == 4 && a.part?.clips.first?.comp == used && a.notice?.contains("almost silent") == true,
                "a take that's nearly silent is kept, and replaces nothing", a.notice ?? "")
            a.loop(nil)
            a.saveNow()
            let u = a.store!.url
            let t = a.trackID!
            let half = sing(0, 24).channels
            let note: [String: Any] = ["track": t, "beat": 40.0, "lead": 1.0]
            try? AudioFiles.write(half, to: u.appendingPathComponent("unfinished.caf"))
            try? JSONSerialization.data(withJSONObject: note).write(to: u.appendingPathComponent("unfinished.json"))
            let n = a.song.files.count
            a.newSong(named: "Between")
            a.open(u)
            await wait(0.2)
            let back = a.song.placed.contains { p in
                (a.song.section(p.use.section)?.parts[t]?.clips ?? []).contains { c in
                    c.takes.contains { k in k.file == a.song.files.last?.id && abs(p.origin + c.start - (40 + (k.offset - 1) * 2)) < 0.01 }
                }
            }
            check(
                a.song.files.count == n + 1 && back && !a.playing
                    && !FileManager.default.fileExists(atPath: u.appendingPathComponent("unfinished.caf").path),
                "a take cut off by a crash comes back", a.notice ?? "")
            let m = a.song.files.count
            a.saveNow()
            try? AudioFiles.write(half, to: u.appendingPathComponent("unfinished.caf"))
            a.newSong(named: "Between")
            a.open(u)
            await wait(0.2)
            check(a.song.files.count == m + 1 && a.part?.clips.isEmpty == false, "even when nobody knows where it belonged", a.notice ?? "")
            // Two tracks recorded from inputs 3 and 4: both come back, each with its own sound.
            a.addVoice()
            let v2 = a.trackID!
            a.editTrack(t) { $0.input = 2 }
            a.editTrack(v2) { $0.input = 3 }
            a.saveNow()
            let two = [half[0], half[0].map { $0 * 0.5 }]
            let both: [String: Any] = ["track": t, "beat": 0.0, "lead": 0.0, "others": [v2], "first": 2]
            try? AudioFiles.write(two, to: u.appendingPathComponent("unfinished.caf"))
            try? JSONSerialization.data(withJSONObject: both).write(to: u.appendingPathComponent("unfinished.json"))
            let had = a.song.files.count
            a.newSong(named: "Between")
            a.open(u)
            await wait(0.2)
            check(
                a.song.files.count == had + 2 && a.trackID == t && a.notice?.contains(" and ") == true,
                "all tracks that recorded together come back", "\(a.song.files.count - had) \(a.notice ?? "")")
            // The song's own file is broken: its newest version opens, and what was broken stays.
            a.saveVersion("Before the damage")
            a.saveNow()
            let good = a.song.tracks.count
            try? Data("{ broken".utf8).write(to: u.appendingPathComponent("song.json"))
            a.newSong(named: "Between")
            a.open(u)
            await wait(0.2)
            check(
                a.store?.url == u && a.song.tracks.count == good && a.notice?.contains("damaged") == true
                    && FileManager.default.fileExists(atPath: u.appendingPathComponent("song-damaged.json").path),
                "a damaged song opens as its newest version", a.notice ?? "")
            // One that can't be read is set aside, never deleted: someone sang it.
            let took = a.song.files.count
            a.saveNow()
            try? Data(repeating: 7, count: 400_000).write(to: u.appendingPathComponent("unfinished.caf"))
            a.newSong(named: "Between")
            a.open(u)
            await wait(0.2)
            let aside = ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).filter { $0.hasPrefix("damaged take") }
            check(
                aside.count == 1 && a.song.files.count == took
                    && !FileManager.default.fileExists(atPath: u.appendingPathComponent("unfinished.caf").path),
                "a take that can't be read is kept", a.notice ?? "")
            a.newSong()
            let still = a.store!.url
            a.open(u.deletingLastPathComponent().appendingPathComponent("Gone.composr"))
            check(
                a.store?.url == still && FileManager.default.fileExists(atPath: still.path) && a.notice != nil,
                "a song that can't be opened leaves the open one alone", a.notice ?? "")
            a.open(u)
            try? FileManager.default.removeItem(at: u)
            a.open(singer)
        }
        // Sung at three quarters of the speed, it's a take of what's there, on the same beats, and at full speed it fits.
        do {
            await beat("Slowly", bars: 16)
            a.addVoice()
            a.seek(16)
            await wait(0.1)
            var at = a.readyVoice()
            a.keepVoice(sing(at, 16), play: false)
            a.pace = 0.75
            at = a.readyVoice()
            let slow = sing(at, 16)
            // The same beats take a third longer.
            var long = slow
            long.channels = [
                (0..<Int(Double(slow.channels[0].count) / 0.75)).map { i in
                    let q = Double(i) * 0.75
                    let k = Int(q)
                    return k + 1 < slow.channels[0].count ? slow.channels[0][k] : 0
                }
            ]
            long.passLength = slow.passLength / 0.75
            a.keepVoice(long, play: false)
            let c = a.part?.clips.first
            check(
                a.part?.clips.count == 1 && c?.takes.count == 2 && a.song.regions(on: a.trackID!).count == 1
                    && abs((c?.length ?? 0) - 16) < 0.8,
                "sung slowly, it's a take of the same bars", "\(c?.takes.count ?? 0) takes, \(c?.length ?? 0) beats")
            let was = a.song
            a.pace = 1
            check(a.song == was, "and the speed changes nothing in the song")
            check(
                a.song.position("5") == 16 && a.song.position("5.3") == 18 && a.song.position("nowhere") == nil, "a position can be typed")
            a.seek(17)
            await wait(0.1)
            a.step(bars: -1)
            await wait(0.1)
            let one = a.engine.beat()
            a.step(bars: -1)
            await wait(0.1)
            check(
                abs(one - 16) < 0.01 && abs(a.engine.beat() - 12) < 0.01, "back goes to the start of the bar, then to the one before",
                "\(one) \(a.engine.beat())")
            let u = a.store!.url
            a.open(singer)
            try? FileManager.default.removeItem(at: u)
        }
        // What takes a while belongs to the song it was started in, also when another one is opened meanwhile.
        do {
            await beat("Slow", bars: 8)
            let u = a.store!.url
            a.master(to: -14)
            a.newSong(named: "Quick")
            a.addTrack(.instrument, preset: "Grand Piano")
            let was = a.song
            let quick = a.store!.url
            var n = 0
            while a.finishing != nil, n < 300 {
                n += 1
                await wait(0.05)
            }
            await wait(0.2)
            check(a.song == was, "mastering doesn't reach into a song that was opened meanwhile", a.notice ?? "")
            a.open(u)
            async let r = a.assistant.handle("change", ["do": [["op": "balance"]], "why": "Balance", "sure": true], "Claude")
            await Task.yield()
            a.open(quick)
            let said = await r
            check(
                a.store?.url == quick && a.song.tracks == was.tracks, "and neither does what Claude was working on",
                "\(a.store?.url.lastPathComponent ?? "") \(SongDiff.changes(from: was, to: a.song).map { "\($0.what) \($0.detail)" }) \(said.text)"
            )
            a.open(singer)
            for d in [u, quick] { try? FileManager.default.removeItem(at: d) }
        }
        // A MIDI file made here comes back in with the same notes, and a sound can be renamed or a song's file moved without confusing anyone.
        do {
            a.newSong(named: "Keys")
            a.addTrack(.instrument, preset: "Grand Piano")
            a.newRegion(on: a.trackID!, at: 0)
            a.setNotes([(0, 60), (1.5, 64), (2, 67)].map { GridNote(lane: "l", time: $0.0, pitch: $0.1, length: 0.5, exact: true) })
            let f = AppModel.home.appendingPathComponent("tune.mid")
            try? MIDIFile.data(a.song).write(to: f)
            let was = a.gridNotes.map(\.pitch)
            let n = a.stepMark
            let r = await a.assistant.handle("samples", ["action": "use", "path": .string(f.path)], "Claude")
            check(!r.failed && a.song.parts.count == 3 && a.stepMark == n + 1, "a MIDI file becomes a track, in one step", r.text)
            if let t = a.song.parts.last?.id, let p = a.song.regions(on: t).first {
                a.open(region: p.use.id)
                check(
                    a.trackID == t && a.gridNotes.map(\.pitch) == was && a.gridNotes.map(\.time) == [0, 1.5, 2], "with the same notes",
                    "\(a.gridNotes.map(\.pitch))")
            }
            let u = a.store!.url
            a.newSong(named: "Else")
            a.rename(file: u, to: "keys")
            let v = u.deletingLastPathComponent().appendingPathComponent("keys.composr")
            check(
                a.recents.contains { $0.lastPathComponent == "keys.composr" },
                "a song can be renamed without opening it, also only its capitals")
            a.open(v)
            check(a.song.name == "keys", "and is called what its file is called", a.song.name)
            for d in [v, f] { try? FileManager.default.removeItem(at: d) }
            a.open(singer)
        }
        // Several voices, each on its own track, and a new one sounds like the first.
        do {
            await beat("Voices", bars: 40)
            a.seek(17)
            await wait(0.1)
            a.addVoice()
            check(a.track?.name == "Voice" && a.track.map(a.song.isVoice) == true, "one click makes a track to sing on")
            check(a.voiceStart == 16, "it begins where you clicked", "\(a.voiceStart)")
            var at = a.readyVoice()
            a.keepVoice(sing(at, 32))
            a.stop()
            a.editTrack {
                $0.volume = -3
                $0.pan = 10
            }
            let lead = a.trackID!
            let was = a.song.regions(on: lead)
            a.addVoice()
            let two = a.trackID!
            check(
                a.track?.name == "Voice 2" && a.track?.volume == -3 && sung(two).isEmpty
                    && a.song.tracks.count == Set(a.song.tracks.map(\.id)).count, "another voice sounds like the first and starts empty")
            for k in 0..<3 {
                a.trackID = [two, lead, two][k]
                a.seek(16)
                at = a.readyVoice()
                a.keepVoice(sing(at, 16))
                a.stop()
            }
            check(
                sung(lead)[0].c.takes.count == 2 && sung(two)[0].c.takes.count == 2, "each voice keeps its own takes",
                told(lead) + " | " + told(two))
            // Coming in earlier moves nobody.
            a.addVoice()
            let three = a.trackID!
            a.seek(4)
            await wait(0.1)
            a.keepVoice(sing(a.readyVoice(), 24))
            a.stop()
            check(
                sung(three).count == 1 && sung(three)[0].p.start == 4 && a.song.regions(on: lead).map(\.start) == was.map(\.start),
                "an earlier entry moves nobody else", told(three))
            let r = await a.assistant.handle(
                "change", ["why": "Ad-libs", "do": [["op": "add_track", "name": "Ad-libs", "like": "Voice"]]], "Claude")
            check(
                !r.failed && a.song.parts.contains { $0.name == "Ad-libs" && $0.kind == .audio && $0.volume == -3 },
                "Claude can add a voice too", r.text)
        }
        // A second take over the first: the new one, the one before, or both, all in the recording's own undo step.
        do {
            await beat("Canon", bars: 24)
            a.addVoice()
            let lead = a.trackID!
            check(a.track?.effects.map(\.type) == ["eq", "comp", "deess"], "a new voice has a clean basic chain")
            a.seek(0)
            await wait(0.1)
            a.keepVoice(sing(a.readyVoice(), 48))
            a.stop()
            check(a.overlap == nil, "a first take asks nothing")
            for _ in 0..<60 where a.part?.clips.first?.gain == 0 { await wait(0.25) }
            let level = a.part?.clips.first?.gain ?? 0
            let placed = Exporter.placing(voice: lead, from: 0, to: 48, in: a.song, store: a.engine.store)
            check(level != 0, "it's brought to the level of the beat by itself", "\(level) dB, \(placed ?? -99) to go")
            a.editPart { p, _ in
                p.clips[0].tuning.on = true
                p.clips[0].tuning.strength = 0.55
            }
            a.seek(32)
            await wait(0.1)
            let before = a.song
            let steps = a.stepMark
            a.keepVoice(sing(a.readyVoice(), 24))
            a.stop()
            func spans() -> [String] {
                sung(lead).first?.c.compRegions.map {
                    "\($0.take.name) \(Int($0.start.rounded()))-\(Int($0.end.rounded()))"
                } ?? []
            }
            check(
                a.overlap?.from == 9 && a.overlap?.keep == .new && spans() == ["Take 1 0-32", "Take 2 32-56"],
                "singing over an earlier take asks which one to hear",
                "\(a.overlap.map { "bars \($0.from) to \($0.to)" } ?? "nothing asked") \(spans())")
            func both() -> AudioClip? { sung(lead).first?.c }
            a.keep(.both)
            let two = both()
            let first = two?.voices.first?.first
            let whole = two.map { c in c.takes.allSatisfy { c.heard($0.id) == .all } } ?? false
            let alone = a.song.parts.filter { $0.kind == .audio }.count == 1
            check(
                two?.voices.count == 2 && first?.take.name == "Take 1" && abs((first?.end ?? 0) - 48) < 0.5 && whole && alone
                    && a.stepMark == steps + 2, "both play together, on the same channel",
                "\(two?.voices.map { $0.map { "\($0.take.name) \($0.start)-\($0.end)" } } ?? [])")
            check(two?.gain == level && two?.tuning.on == true && two?.tuning.strength == 0.55, "with the same level and tuning")
            a.keep(.old)
            check(
                spans() == ["Take 1 0-48"] && a.song.parts.filter { $0.kind == .audio }.count == 1, "or only the earlier one", "\(spans())")
            a.keep(.new)
            check(spans() == ["Take 1 0-32", "Take 2 32-56"], "or the new one after all")
            // The choice is taken back first, and the recording stays. Only then does it go.
            a.undo()
            check(spans() == ["Take 1 0-32", "Take 2 32-56"] && a.overlap == nil, "undo takes back the choice first", "\(spans())")
            a.undo()
            check(a.song == before && a.overlap == nil, "and undo takes back the recording")
            a.redo()
            let r = await a.assistant.handle(
                "change",
                [
                    "why": "Canon",
                    "do": [
                        [
                            "op": "recording", "track": .string(a.song.track(lead)!.name), "bar": 1, "hear": "all",
                        ]
                    ],
                ], "Claude")
            check(
                !r.failed && both()?.voices.count == 2 && a.song.parts.filter { $0.kind == .audio }.count == 1, "Claude can do that too",
                r.text)
            // Any take can be silenced or heard later, moved in time, cleaned, and taken to a channel of its own and back without anything falling silent.
            func claude(_ o: [String: JSON]) async -> Reply {
                var o = o
                o["op"] = "recording"
                o["track"] = .string(a.song.track(lead)!.name)
                o["bar"] = 1
                return await a.assistant.handle("change", ["why": "Takes", "do": .array([.object(o)])], "Claude")
            }
            var q = await claude(["silence": ["Take 1"]])
            check(
                !q.failed && both().map { $0.heard($0.takes[0].id) == .none && $0.heard($0.takes[1].id) == .all } == true,
                "one take can be silenced", q.text)
            let off0 = both()!.takes[1].offset
            q = await claude(["hear": ["Take 1"], "nudge": ["take": "Take 2", "ms": -40], "noise_reduction": 60])
            check(
                !q.failed && abs(both()!.takes[1].offset - off0 - 0.04) < 1e-9 && both()!.denoise == 0.6
                    && both()!.heard(both()!.takes[0].id) == .all, "moved in time and cleaned", q.text)
            q = await claude(["layer": "Take 2"])
            let away = a.song.parts.first { $0.kind == .audio && $0.id != lead }
            check(
                !q.failed && away != nil && both()?.takes.count == 1 && sung(away!.id).first?.c.denoise == 0.6,
                "moved to its own channel, sounding the same", q.text)
            if let away {
                let op: [String: JSON] = [
                    "op": "recording", "track": .string(away.name), "bar": 9,
                    "into": .string(a.song.track(lead)!.name),
                ]
                let back = await a.assistant.handle("change", ["why": "Back", "do": .array([.object(op)])], "Claude")
                let all = both().map { c in c.takes.count == 2 && c.takes.allSatisfy { c.heard($0.id) == .all } } ?? false
                check(!back.failed && all && a.song.track(away.id) == nil, "and back again, with both still heard", back.text)
            }
            a.addVoice()
            // Repairs, harmonies, presets and tone, the way Claude asks for them, and all of it undone at once.
            do {
                let was = a.song
                let name = a.song.track(lead)!.name
                q = await claude([
                    "isolate": 80, "room": 40, "breaths": 50, "pops": 60,
                    "harmonies": [["steps": 2, "pan": -50], ["steps": -3, "level": -9, "pan": 50]], "harmonies_bars": "2-4",
                    "harmonies_follow": "chords",
                ])
                let c = both()
                check(
                    !q.failed && c?.repair == VoiceRepair(isolate: 0.8, room: 0.4, breaths: 0.5, pops: 0.6)
                        && c?.harmonies?.voices.map(\.steps) == [2, -3] && c?.harmonies?.chords == true
                        && c.map { $0.harmonies!.bars(start: $0.start, bar: 4) } == "2–4", "a voice is mended and gets harmonies", q.text)
                let t0 = Date()
                for _ in 0..<400 where a.engine.store.working { await wait(0.1) }
                check(
                    !a.engine.store.working, "and it's ready soon after", String(format: "%.1f s for two takes", -t0.timeIntervalSinceNow))
                var r = await a.assistant.handle(
                    "change",
                    [
                        "why": "Chain",
                        "do": [
                            ["op": "vocal_preset", "track": .string(name), "preset": "Emo Rap"],
                            ["op": "match_tone", "track": .string(name), "to": "balanced", "amount": 60],
                        ],
                    ], "Claude")
                let fx = a.song.track(lead)?.effects ?? []
                check(
                    !r.failed && fx.contains { $0.type == "resonance" }
                        && fx.first { $0.type == "match" }.map { $0.params["mix"] == 0.6 && $0.params.values.contains { abs($0) > 0.7 } }
                            == true,
                    "a whole chain, and a tone to match", r.text)
                r = await a.assistant.handle("look", ["track": .string(name), "bars": "1-14"], "Claude")
                check(
                    r.text.contains("voice isolated 80%") && r.text.contains("only in bars 2–4") && r.text.contains("Third Above"),
                    "Claude sees all of it", String(r.text.prefix(700)))
                r = await a.assistant.handle("listen", ["track": .string(name), "bars": "1-14"], "Claude")
                check(
                    r.text.contains("as it's heard now") && r.text.contains("Sound of the recording itself"),
                    "and hears what the voice sounds like", String(r.text.prefix(900)))
                for bad in [
                    ["harmonies": [["steps": 0]]], ["harmonies": "third"], ["align_to": "Drums"], ["isolate": 300],
                    ["harmonies_bars": "soon"],
                ] as [[String: JSON]] {
                    q = await claude(bad)
                    check(q.failed && q.text.count > 20, "what makes no sense is explained", q.text)
                }
                a.undo()
                a.undo()
                check(a.song == was, "undone in two steps")
            }
            // The next part on the same track keeps what was set for the first.
            a.trackID = lead
            a.seek(64)
            await wait(0.1)
            a.keepVoice(sing(a.readyVoice(), 16))
            a.stop()
            let new = sung(lead).last
            check(
                sung(lead).count == 2 && new?.c.gain == level && new?.c.tuning.on == true,
                "the next part keeps the voice's level and tuning",
                "\(told(lead)) \(new?.c.gain ?? -99)")
            // A tag for every song. What an earlier run left in the test's own folder goes first.
            for n in ["My Tag", "My Tag 2"] {
                try? FileManager.default.removeItem(at: AppModel.mySamples.appendingPathComponent(n + ".wav"))
            }
            if let u = new?.p.use.id {
                a.edit(label: "Mute") { s in for i in s.arrangement.indices where s.arrangement[i].id == u { s.arrangement[i].muted = true }
                }
                let f = await a.saveSample(block: u, named: "My Tag")
                let x = f.flatMap { try? AudioFiles.read($0) }
                let short = x.map { $0.seconds > 6 && $0.seconds < 11 } == true
                let loud = x?.channels[0].prefix(4800).contains { abs($0) > 0.01 } == true
                check(
                    f?.lastPathComponent == "My Tag.wav"
                        && short && loud
                        && a.sampleRoots.first == AppModel.mySamples.path, "a region is saved as a sample, without the silence around it",
                    "\(f?.lastPathComponent ?? "nothing") \(x?.seconds ?? 0) s")
            }
            let t = await a.assistant.handle(
                "samples", ["action": "save", "track": .string(a.song.track(lead)!.name), "bar": 17, "name": "My Tag"], "Claude")
            check(!t.failed && t.text.contains("My Tag 2"), "by Claude too, never over an older one", t.text)
            // Several offers beside the lyrics at once, and lines that move.
            a.edit("seed") { $0.lyrics = "one line here\nanother one there\nthe last of them" }
            for n in [1, 3] {
                _ = await a.assistant.handle(
                    "lyrics",
                    [
                        "action": "offer", "kind": "replace", "line": .number(Double(n)),
                        "items": [.string("new words \(n)"), "other words"],
                    ], "Claude")
            }
            check(
                a.assistant.words.count == 2 && a.assistant.words.map(\.about) == ["one line here", "the last of them"],
                "ideas for two lines stand side by side")
            // What came before is still there after coming back.
            let u = a.store!.url
            let was = a.song
            a.newSong(named: "Between")
            a.open(u)
            let n = a.history.commits.count
            a.edit { $0.tempo = 121 }
            check(
                a.history.commits.count == n + 1 && a.history.headCommit?.message.hasPrefix("Where you left off") == true
                    && (try? a.history.song(at: a.history.headCommit!.id))?.sections == was.sections, "the way it was is kept as a version",
                a.history.headCommit?.message ?? "")
            a.edit { $0.tempo = 122 }
            check(a.history.commits.count == n + 1, "once, not at every change")
        }
        a.leave()
        a.open(singer)
        a.keepVoice(Recording(channels: [[Float](repeating: 0, count: 96000)], passes: [0], passLength: 2, startBeat: 0, dropped: 0))
        check(a.song.arrangement.count == 2 && a.notice != nil, "silence isn't kept", a.notice ?? "")
        a.open(region: sung(voc)[0].p.use.id)
        a.editPart { p, _ in for i in p.clips.indices { p.clips[i].tuning.on = true } }
        await wait(1.5)
        let n1 = a.engine.store.renders
        await wait(1.5)
        check(
            a.engine.store.renders == n1, "tuned vocals leave the Mac alone once they're ready",
            "\(a.engine.store.renders - n1) more in 1.5 s")
        // Hearing it, and words that follow
        var r = await a.assistant.handle("listen", ["track": "Vocals"], "Claude")
        check(r.text.contains("on the note") && r.text.contains("Notes held"), "Claude hears what was sung", String(r.text.suffix(500)))
        r = await a.assistant.handle("listen", [:], "Claude")
        check(r.text.contains("while singing"), "and how it sits in the beat")
        r = await a.assistant.handle(
            "change", ["why": "Timed", "do": "[{\"op\": \"lyrics\", \"mode\": \"cues\", \"cues\": {\"2\": \"2:1\", \"3\": \"4:1\"}}]"],
            "Claude")
        check(!r.failed && a.cues.map(\.beat) == [4, 12], "Claude times the lyrics", r.text)
        a.writing = true
        a.singing = true
        a.sing(from: 12)
        await wait(0.5)
        check(
            a.playing && a.prompt(at: a.songBeat).now == 1 && a.prompt(at: a.songBeat).next == 2,
            "the words follow the song", "\(a.songBeat)")
        a.stop()
        a.startTiming()
        await wait(0.6)
        for _ in 0..<3 {
            a.tapLine()
            await wait(0.6)
        }
        check(
            a.timingLines == nil && a.cues.count == 3 && a.cues.map(\.beat) == a.cues.map(\.beat).sorted(), "lines can be tapped in",
            "\(a.cues.map(\.beat))")
        // What was undone doesn't keep its tick.
        a.edit { $0.tempo = a.song.tempo }
        for t in [101, 103] {
            _ = await a.assistant.handle(
                "change", ["why": .string("Tempo \(t)"), "do": .string("[{\"op\": \"song\", \"tempo\": \(t)}]")], "Claude")
        }
        func ticks() -> [Bool] { a.assistant.log.suffix(2).map { !$0.undone } }
        let t0 = ticks()
        a.undo()
        let t1 = ticks()
        a.undo()
        let t2 = ticks()
        a.redo()
        let t3 = ticks()
        a.redo()
        check(
            t0 == [true, true] && t1 == [true, false] && t2 == [false, false] && t3 == [true, false] && ticks() == [true, true],
            "an undone change says so, and redo brings its tick back", "\(t1) \(t2) \(t3) \(ticks())")
        a.undo()
        a.undo()
        // Choosing in words
        _ = await a.assistant.handle(
            "suggest",
            [
                "title": "Key",
                "options": [
                    ["name": "Up 3", "do": [["op": "song", "transpose": 3]]], ["name": "Up 5", "do": [["op": "song", "transpose": 5]]],
                ],
            ], "Claude")
        r = await a.assistant.handle("suggest", ["pick": "Up 5"], "Claude")
        check(
            !r.failed && a.assistant.offer == nil && a.song.key == Key(9, .minor) && !a.playing, "an idea chosen in words is kept", r.text)
        a.saveNow()
        let u = a.store!.url
        let was = a.song
        a.leave()
        a.open(u)
        check(a.song == was, "and all of it is saved")
        a.singing = false
        print(failures == 0 ? "all fine" : "\(failures) failed")
        a.leave()
        exit(failures == 0 ? 0 : 1)
    }
    /// Just stays open, silently and out of the way, for an assistant to connect to.
    static func serve(_ a: AppModel) async {
        print("ready")
        fflush(stdout)
        await wait(900)
        a.leave()
        exit(0)
    }
    static func assist(_ a: AppModel) async {
        print("assistant test")
        await wait(0.5)
        guard let h = try? Helper() else {
            check(false, "the helper starts")
            exit(1)
        }
        let hi = await h.send(
            "initialize",
            ["protocolVersion": "2025-06-18", "capabilities": .object([:]), "clientInfo": ["name": "test-bot", "version": "1"]])
        check(hi["result"]["serverInfo"]["name"].text == "composr", "the helper introduces itself")
        check(await h.send("tools/list")["result"]["tools"].list?.count == Tools.all.count, "it lists its tools")
        var r = await h.tool("look")
        check(r.failed && r.text.contains("No song is open"), "with no song open it says so", r.text)
        r = await h.tool("songs", ["action": "new", "name": "Robot Beat"])
        // Somebody sings to find the right distance, first far away and then near.
        func sung(_ v: Float) -> (Double) -> [Float] {
            { at in
                (0..<7200).map { i in
                    let t = at + Double(i) / 48000
                    let on = t > 0.3 && t.truncatingRemainder(dividingBy: 0.6) < 0.4
                    return (on ? (1...20).reduce(Float(0)) { $0 + Float(sin(t * 140 * Double($1) * 2 * .pi)) / Float($1) } * v : 0)
                        + Float.random(in: -0.0001...0.0001)
                }
            }
        }
        a.mic.madeUp = sung(0.03)
        r = await h.tool("listen", ["microphone": 3])
        check(!r.failed && r.text.contains("Voice") && !r.text.contains("Against"), "it hears somebody sing live", r.text)
        a.mic.madeUp = sung(0.09)
        r = await h.tool("listen", ["microphone": 3])
        check(r.text.contains("louder"), "and says what changed since the place before", r.text)
        a.mic.madeUp = { _ in [Float](repeating: 0, count: 7200) }
        r = await h.tool("listen", ["microphone": 3])
        check(r.text.contains("Nobody was heard"), "silence isn't judged", r.text)
        a.mic.madeUp = sung(0.05)
        r = await h.tool("show", ["view": "microphone check"])
        // Without a window nothing asks for the sound, so it's done here as the open popover does it.
        for _ in 0..<30 {
            a.mic.tick(a)
            await wait(0.03)
        }
        check(a.tunerOpen && a.checksMic && a.mic.now != nil, "the microphone check opens and hears", r.text)
        a.tunerOpen = false
        a.mic.madeUp = nil
        r = await h.tool("settings", ["set": ["beat_while_recording": -6]])
        check(a.beatWhileRecording == -6 && r.text.contains("beat_while_recording: -6"), "the beat can step back while recording", r.text)
        _ = await h.tool("settings", ["set": ["beat_while_recording": 0]])
        check(!r.failed && a.isOpen && a.song.name == "Robot Beat" && !a.showStart && a.part?.lanes.count == 4, "it starts a song")
        let ops: JSON = [
            ["op": "song", "tempo": 92, "key": "D minor"],
            ["op": "add_pattern", "name": "Verse", "bars": 4, "chords": "Dm9 | Bbmaj7 | Gm9 | A7"],
            ["op": "add_track", "name": "Bass", "sound": "Upright Bass"],
            ["op": "add_track", "name": "Keys", "sound": "Suitcase EP"],
            [
                "op": "drums", "track": "Drums", "pattern": "Verse",
                "lines": ["Kick": "X..x......X..x..", "Snare": "....X..o....X...", "Closed hat": "X.x.x.x.X.x.x.xo"], "groove": "MPC swing",
            ],
        ]
        let put: JSON = ["op": "playlist", "blocks": [["pattern": "Verse", "bar": 1]]]
        let empty = a.song
        r = await h.tool(
            "change",
            ["why": "x", "do": .array(ops.list! + [["op": "notes", "track": "Bass", "pattern": "Verse", "notes": "1:1 D2 3"], put])])
        check(r.failed && a.song == empty && r.text.contains("reference"), "a beat built on nothing is asked to listen first", r.text)
        check(r.text.contains("reference song") && r.text.contains("stored true"), "and told how, without fetching anything itself", r.text)
        // What happened to an assistant that doesn't fetch songs: the musician listened to it, and nothing said that it was there.
        // What an earlier run of this test left behind.
        try? FileManager.default.removeItem(at: References.folder)
        r = await h.tool("reference", ["song": "Preis stimmt raf", "stored": true])
        check(r.failed && r.text.contains("isn't stored"), "a song nobody listened to isn't fetched when it asks for a stored one", r.text)
        r = await h.tool("change", ["fix": true, "do": .array([])])
        check(r.failed && a.song == empty, "and doesn't count as heard", r.text)
        r = await h.tool("show", ["view": "reference song"])
        check(
            !r.failed && a.referencing && r.text.contains("stored true"), "opening the window says how to read the song afterwards", r.text)
        a.referencing = false
        if let song = try? References.pretend(
            "Preis stimmt", by: "Bonez MC & RAF Camora", link: "https://www.youtube.com/watch?v=madeUpSong1")
        {
            a.assistant.listened(song)
            r = await h.tool("look")
            check(r.text.contains("listened to Preis stimmt by Bonez MC"), "it's told what the musician listened to", r.text)
            r = await h.tool("change", ["fix": true, "do": .array([])])
            check(r.failed && r.text.contains("Preis stimmt"), "and sent there when it writes from memory", r.text)
            r = await h.tool("reference")
            check(!r.failed && r.text.contains("- Preis stimmt by"), "stored songs are listed", r.text)
            r = await h.tool("samples", ["action": "find", "query": "Preis stimmt"])
            check(r.text.contains("reference song"), "also when it's looked for among the samples", r.text)
            for q in ["Preis stimmt raf", "https://youtu.be/madeUpSong1"] {
                let t0 = Date()
                r = await h.tool("reference", ["song": .string(q), "stored": true])
                check(
                    !r.failed && r.text.contains("120 bpm") && Date().timeIntervalSince(t0) < 1, "a stored song is read at once: \(q)",
                    r.text)
            }
        } else {
            check(false, "a made-up song can be stored")
        }
        _ = await h.tool("find", ["kind": "craft", "query": "trap"])
        // The request waited meanwhile, so it isn't written down a second time.
        r = await h.tool("change", ["fix": true, "do": .array([])])
        check(
            !r.failed && a.song.tracks.contains { $0.name == "Bass" },
            "after listening the same request goes through without being sent again", r.text)
        a.undo()
        _ = await h.tool("reference", ["song": "/nowhere/at all.wav"])
        _ = await h.tool("find", ["kind": "craft", "query": "trap"])
        var bad = ops.list!
        bad += [["op": "notes", "track": "Bass", "pattern": "Verse", "notes": "1:1 Eb2 3, 2:1 B1 3, 3:1 Ab1 3, 4:1 Bb1 3"], put]
        let blank = a.song
        r = await h.tool("change", ["why": "x", "do": .array(bad)])
        check(
            r.failed && a.song == blank && r.text.contains("aren't in the chord"), "wrong notes are sent back before anyone hears them",
            r.text)
        var good = ops.list!
        good += [
            [
                "op": "drums", "track": "Drums", "pattern": "Verse", "bars": [4],
                "lines": ["Kick": "X..x..x...X.....", "Closed hat": "X.x.x.x.X...x.3."],
            ],
            [
                "op": "notes", "track": "Bass", "pattern": "Verse",
                "notes": "1:1 D2 1.5, 1:3.5 A1 0.5, 2:1 Bb1 2, 3:1 G1 1.5, 3:3.5 D2 1, 4:1 A1 2, 4:4 C#2 1",
            ],
            [
                "op": "notes", "track": "Keys", "pattern": "Verse",
                "notes":
                    "1:1.5 [F4 A4 E5] 1.5 v89, 1:4 D5 1.5 v112, 2:3 C5 0.5 v76, 2:3.5 A4 2 v102, 3:2 [F4 Bb4] 1 v83, 3:3.5 D5 2 v114, 4:2.5 C#5 1 v99",
            ], put,
        ]
        r = await h.tool("change", ["why": "Built a beat", "do": .array(good)])
        check(!r.failed && a.song.parts.count == 3 && a.song.tempo == 92, "one request makes a whole beat", r.text)
        check(a.undoStack.count == 1 && a.undoName == "Undo Built a beat", "it's one undo step with a name", a.undoName)
        check(!a.assistant.glow.isEmpty, "the changed parts light up")
        check(!a.playing, "nothing starts playing by itself")
        a.trackID = a.song.parts[1].id
        a.play(from: 0)
        await wait(0.6)
        let at = a.engine.beat()
        let t = a.trackID
        let s = a.useID
        r = await h.tool("change", ["why": "Softer hats", "do": [["op": "velocity", "track": "Drums", "drum": "hat", "amount": 70]]])
        check(
            !r.failed && a.playing && a.trackID == t && a.useID == s && a.engine.beat() > at,
            "music and selection carry on through a change")
        r = await h.tool("look")
        check(r.text.contains("track Bass") && r.text.contains("playing, at bar"), "it sees what's open")
        r = await h.tool("look", ["track": "drums"])
        check(r.text.contains("X..x .... ..X. .x.."), "it reads the beat back", r.text)
        let before = a.song
        r = await h.tool(
            "change",
            [
                "why": "x",
                "do": [["op": "song", "tempo": 120], ["op": "drums", "track": "Drums", "bar": 1, "bars": 4, "lines": ["Kick": "x!"]]],
            ])
        check(r.failed && a.song == before, "a mistake changes nothing", r.text)
        r = await h.tool("listen")
        check(!r.failed && r.text.contains("LUFS") && r.text.contains("Bass"), "it can listen")
        // Ideas
        r = await h.tool(
            "suggest",
            [
                "title": "Hats",
                "options": [
                    [
                        "name": "Busy",
                        "do": [["op": "drums", "track": "Drums", "bar": 1, "bars": 4, "lines": ["Closed hat": "xxxxxxxxxxxxxxxx"]]],
                    ],
                    [
                        "name": "Sparse",
                        "do": [["op": "drums", "track": "Drums", "bar": 1, "bars": 4, "lines": ["Closed hat": "x...x...x...x..."]]],
                    ],
                ],
            ])
        check(!r.failed && a.song == before && a.assistant.offer?.options.count == 2, "ideas wait without changing anything")
        let steps = a.undoStack.count
        a.assistant.tryOut(0)
        check(a.song != before && a.trackID == a.song.parts[0].id, "trying one puts it in and shows it")
        a.assistant.tryOut(1)
        a.assistant.tryOut(nil)
        check(a.song == before, "going back is exact")
        a.assistant.tryOut(1)
        check(a.undoStack.count == steps + 1, "however much you flip, it's one undo step")
        a.assistant.keep()
        let kept = a.song
        check(kept != before && a.assistant.offer == nil, "keeping one keeps it")
        r = await h.tool("look")
        check(r.text.contains("kept \"Sparse\""), "it learns what was kept")
        a.undo()
        check(a.song == before, "undo takes a kept idea back")
        a.redo()
        check(a.song == kept, "and redo returns it")
        _ = await h.tool("suggest", ["title": "More", "options": [["name": "A", "do": [["op": "song", "tempo": 100]]]]])
        a.assistant.tryOut(0)
        a.assistant.dismiss()
        check(a.song == kept && a.undoStack.last?.label != "More", "discarding leaves no trace")
        let kept2 = a.undoStack.count
        _ = await h.tool("suggest", ["title": "Tempo", "options": [["name": "Fast", "do": [["op": "song", "tempo": 130]]]]])
        a.assistant.tryOut(0)
        a.assistant.keep()
        let fast = a.song
        _ = await h.tool("suggest", ["title": "Tempo", "options": [["name": "Slow", "do": [["op": "song", "tempo": 70]]]]])
        a.assistant.tryOut(0)
        a.assistant.dismiss()
        check(a.song == fast && a.undoStack.count == kept2 + 1, "discarding an idea never touches one that was kept")
        a.undo()
        check(a.song == kept, "which can still be undone")
        let one = a.undoStack.count
        a.editTrack(a.song.parts[0].id, "vol") { $0.volume = -9 }
        a.editTrack(a.song.parts[1].id, "vol") { $0.volume = -9 }
        check(a.undoStack.count == one + 2, "two tracks' volumes are two steps")
        a.undo()
        a.undo()
        // A disk that refuses to be written to
        let song = a.store!.url
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: song.path)
        a.edit { $0.tempo = 93 }
        await wait(1.4)
        check(a.saveError != nil, "a failed save is shown", a.saveError ?? "")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: song.path)
        a.retrySave()
        check(a.saveError == nil, "and clears once it works")
        a.undo()
        // Respecting the musician
        a.edit(label: "Mine") { $0.tempo = 95 }
        r = await h.tool("undo")
        check(r.failed && a.song.tempo == 95, "it can't undo the musician's work", r.text)
        a.undo()
        r = await h.tool("change", ["why": "Faster", "do": [["op": "song", "tempo": 99]]])
        r = await h.tool("undo")
        check(!r.failed && a.song == kept, "it can undo its own")
        a.stop()
        a.countIn = false
        a.trackID = a.song.parts[2].id
        a.record()
        check(a.recording == .notes, "recording")
        let w = Task { await h.tool("change", ["why": "Tempo", "do": [["op": "song", "tempo": 111]]]) }
        await wait(1)
        check(a.song.tempo != 111, "it waits while you record")
        a.stop()
        r = await w.value
        check(!r.failed && a.song.tempo == 111, "and goes ahead afterwards", r.text)
        // The rest
        r = await h.tool("change", ["why": "Arrange", "do": [["op": "balance"]]])
        check(!r.failed, "it balances", r.text)
        r = await h.tool("versions", ["action": "save", "name": "Robot mix"])
        check(!r.failed && a.history.headCommit?.message == "Robot mix", "it saves a version")
        _ = await h.tool("change", ["why": "Break it", "do": [["op": "delete_track", "track": "Bass"]]])
        r = await h.tool("versions", ["action": "restore", "name": "Robot mix"])
        check(!r.failed && a.song.parts.count == 3, "and goes back to it")
        r = await h.tool("export", ["part": "Verse", "format": "wav"])
        let path = r.text.components(separatedBy: "Saved ").last?.components(separatedBy: " (").first ?? ""
        check(!r.failed && FileManager.default.fileExists(atPath: path), "it exports a file", r.text)
        r = await h.tool("export", ["part": "Verse", "format": "wav"])
        check(!r.failed && !r.text.contains(path + " ("), "a second export doesn't replace the first", r.text)
        a.edit("seed") { $0.lyrics = "walking through the night\neverything is alright" }
        r = await h.tool("lyrics", ["action": "read"])
        check(r.text.contains("5 syllables") && r.text.contains("rhyme A"), "it reads lyrics with syllables and rhymes", r.text)
        let words = a.song.lyrics
        r = await h.tool("lyrics", ["action": "offer", "kind": "next", "line": 2, "items": ["till I see the light"]])
        check(
            !r.failed && a.assistant.words.first?.items.count == 1 && a.writing && a.song.lyrics == words,
            "it offers lines, and never writes them")
        r = await h.tool("lyrics", ["action": "offer", "kind": "next", "line": 2, "items": ["one\ntwo"]])
        check(r.failed, "whole verses are refused")
        a.writing = false
        r = await h.tool("play", ["action": "song"])
        await wait(0.4)
        check(a.playing, "it plays when asked")
        r = await h.tool("play", ["action": "stop"])
        check(!a.playing, "and stops")
        for k in Catalog.kinds {
            let q = await h.tool("find", ["kind": .string(k), "track": "Keys"])
            check(!q.failed && q.text.count > 60, "it finds \(k)")
        }
        for x in Action.all(a) where !Tools.exists(x.ai) { check(false, "the AI can: \(x.title)", x.ai) }
        check(true, "every command has its AI counterpart", "\(Action.all(a).count)")
        r = await h.tool("settings", ["set": ["metronome": true, "snap": "1/32"]])
        check(!r.failed && a.metronome && a.snap == 0.125, "it changes settings", r.text)
        _ = await h.tool("settings", ["set": ["metronome": false, "snap": "1/16"]])
        let ids = Action.all(a).map(\.id)
        check(
            Set(ids).count == ids.count, "every command can be told from the others",
            "\(ids.filter { x in ids.filter { $0 == x }.count > 1 })")
        let ownKeys = Shortcuts.shared.own
        func menuKey(_ t: String) -> String {
            for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                m.delegate?.menuNeedsUpdate?(m)
                m.update()
                if let i = m.items.first(where: { $0.title == t }) { return i.keyEquivalent }
            }
            return "?"
        }
        Shortcuts.shared.reset()
        r = await h.tool("settings", ["set": ["shortcuts": ["Balance Levels": "cmd shift b", "Export": "none"]]])
        await wait(0.3)
        check(
            !r.failed && r.text.contains("Balance Levels = shift cmd b") && menuKey("Balance Levels").lowercased() == "b"
                && menuKey("Export…") == "",
            "it changes shortcuts, and the menus follow", "\(menuKey("Balance Levels")) \(menuKey("Export…")) \(r.text.prefix(300))")
        r = await h.tool("settings", ["set": ["shortcuts": ["Detect Key": "cmd r"]]])
        check(r.failed && r.text.contains("used by"), "but takes none that's in use", r.text)
        r = await h.tool("settings", ["set": ["shortcuts": ["Detect Key": "g"]]])
        check(r.failed && r.text.contains("needs"), "and none that plays a note", r.text)
        r = await h.tool("settings", ["set": ["shortcuts": ["Balance Levels": "default", "Export…": "default"]]])
        await wait(0.3)
        check(Shortcuts.shared.own.isEmpty && menuKey("Export…") == "e", "and brings the usual ones back", menuKey("Export…"))
        for (k, v) in ownKeys { if let x = Action.all(a).first(where: { $0.id == k }) { Shortcuts.shared.set(x, Shortcut(v)) } }
        r = await h.tool("show", ["view": "mixer"])
        check(a.screen == .mix, "it opens the mixer")
        r = await h.tool("show", ["view": "piano roll", "track": "Keys", "bars": "1", "notes": "1:4 D5 1"])
        check(!r.failed && a.pane == .roll && a.picked.count == 1, "it selects notes", r.text)
        let wav = AppModel.home.appendingPathComponent("ping.wav")
        try? AudioFiles.write([(0..<24000).map { sin(Float($0) * 0.05) * exp(-Float($0) / 4000) }], to: wav)
        let seen = (a.trackID, a.pane)
        let k0 = a.undoStack.count
        for how in ["channel", "instrument", "playlist", "recording"] {
            r = await h.tool("samples", ["action": "use", "path": .string(wav.path), "as": .string(how)])
            check(!r.failed && a.trackID == seen.0 && a.pane == seen.1, "it uses a sample as \(how), and your view stays", r.text)
        }
        r = await h.tool("samples", ["action": "use", "path": .string(wav.path), "as": "drum", "track": "Drums", "drum": "Snare"])
        check(!r.failed && a.song.parts.first { $0.name == "Drums" }?.sound?.pads?[38] != nil, "or as one drum", r.text)
        check(a.undoStack.count == k0 + 5, "each is one undo step", "\(a.undoStack.count - k0)")
        r = await h.tool("undo", ["steps": 5])
        check(!r.failed && a.undoStack.count == k0, "and all can be taken back", r.text)
        r = await h.tool("show", ["view": "reference song"])
        check(!r.failed && a.referencing, "it opens the window for reference songs", r.text)
        a.referencing = false
        // Notes are found by the bars of the song, also in a region further on.
        r = await h.tool(
            "change", ["why": "Later", "do": [["op": "notes", "track": "Keys", "bar": 61, "bars": 2, "notes": "61:1 C4 1, 62:2 E4 1"]], "sure": true])
        let made61 = !r.failed
        r = await h.tool("show", ["view": "piano roll", "track": "Keys", "bars": "61-62", "notes": "62:2 E4 1"])
        check(made61 && !r.failed && r.text.contains("Selected 1"), "notes are selected in a region further on", r.text)
        a.undo()
        a.picked = []
        if let t = a.song.parts.first(where: { k in
            k.kind == .instrument && a.song.regions(on: k.id).contains { $0.length > a.song.barLength * 1.5 }
        }),
            let p = a.song.regions(on: t.id).first(where: { $0.length > a.song.barLength * 1.5 })
        {
            // Asked for one bar, it once bounced everything that began there.
            let bar = Int(a.song.bar(p.start) + 0.001)
            let was = a.song
            r = await h.tool("samples", ["action": "bounce", "track": .string(t.name), "bars": .string("\(bar)-\(bar)")])
            let new = a.song.tracks.first { k in !was.tracks.contains { $0.id == k.id } }
            let made = new.flatMap { a.song.regions(on: $0.id).first }
            check(
                !r.failed
                    && made.map { abs($0.start - p.start) < 0.01 && $0.length < a.song.barLength + 4 * a.song.tempo / 60 + 0.1 } == true
                    && a.song.regions(on: t.id).allSatisfy { $0.use.muted != true } && r.text.contains("both are heard"),
                "it bounces just the bars it's asked for", "\(made?.length ?? 0) \(r.text)")
            a.undo()
            r = await h.tool("samples", ["action": "bounce", "track": .string(t.name), "bar": .number(Double(bar))])
            check(
                !r.failed && r.text.contains("muted") && a.song.region(p.use.id)?.use.muted == true, "a whole region is muted afterwards",
                r.text)
            r = await h.tool("samples", ["action": "bounce", "track": .string(t.name), "bar": .number(Double(bar))])
            check(
                r.failed && r.text.contains("muted there") || r.failed && r.text.contains("is muted"),
                "a muted one isn't bounced into silence", r.text)
            a.undo()
            check(a.song == was, "and it can be taken back")
        } else {
            check(false, "there's a region to bounce")
        }
        r = await h.tool("samples", ["action": "song"])
        check(r.failed && r.text.contains("Which song"), "a song to bring in needs a name", r.text)
        r = await h.tool("samples", ["action": "song", "name": "x", "parts": ["kazoo"]])
        check(r.failed && r.text.contains("isn't a part"), "and parts that exist", r.text)
        if Models.ready {
            // A plain beat at 120, behind a second of silence: kick, snare, hats and a bass that changes with the bars.
            let n = Int(engineRate / 2)
            var one = [Float](repeating: 0, count: n * 80 + Int(engineRate))
            var seed: UInt64 = 7
            func noise() -> Float {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(Int64(bitPattern: seed) >> 40) / 8_388_608
            }
            func put(_ at: Int, _ long: Double, _ f: (Double) -> Float) {
                for i in 0..<Int(long * engineRate) where at + i < one.count { one[at + i] += f(Double(i) / engineRate) }
            }
            for b in 0..<80 {
                let at = Int(engineRate) + b * n
                if b % 4 == 0 || b % 4 == 2 {
                    put(at, 0.25) { Float(0.8 * sin(2 * .pi * (50 * $0 + 4 * (1 - exp(-$0 * 40)))) * exp(-$0 * 14)) }
                }
                if b % 4 == 1 || b % 4 == 3 { put(at, 0.15) { noise() * 0.5 * Float(exp(-$0 * 25)) } }
                for h in 0..<2 { put(at + h * n / 2, 0.04) { noise() * 0.15 * Float(exp(-$0 * 90)) } }
                let hz = [55.0, 65.4, 73.4, 49][b / 4 % 4]
                put(at, 0.45) { Float(0.2 * sin(2 * .pi * hz * $0) * min(1, $0 * 100) * min(1, (0.45 - $0) * 50)) }
            }
            let long = one
            let u = AppModel.home.appendingPathComponent("known.wav")
            try? AudioFiles.write([long], to: u)
            let k1 = a.undoStack.count
            let was = a.song
            r = await h.tool("samples", ["action": "song", "name": .string(u.path), "parts": ["drums"], "bar": 3])
            let t = a.song.tracks.first { x in !was.tracks.contains { $0.id == x.id } }
            let p = t.flatMap { a.song.regions(on: $0.id).first }
            let c = p.flatMap { a.song.clip(in: $0.use.id) }
            check(!r.failed && a.undoStack.count == k1 + 1 && t?.kind == .audio, "a song comes in as its instruments, in one step", r.text)
            if let p, let c {
                check(abs(c.tempo - 120) < 0.05, "its tempo is known", "\(c.tempo)")
                // Rendered in the song, the hits have to come right after its beats, not only at the start.
                var only = a.song
                for i in only.tracks.indices where only.tracks[i].kind != .master && only.tracks[i].id != t?.id {
                    only.tracks[i].mute = true
                }
                for i in only.tracks.indices { only.tracks[i].solo = false }
                let beats = (8..<72).map { a.song.seconds(until: p.start + Double($0)) }
                // Where it gets loud the quickest, in milliseconds from the beat.
                let off = await Task.detached { [only, beats, st = a.engine.store] () -> [Int] in
                    let y = Exporter.render(only, store: st, scope: .song, tail: 0)[0]
                    func loud(_ from: Double) -> Float {
                        let r = max(0, Int(from * engineRate))..<min(y.count, Int((from + 0.01) * engineRate))
                        return r.isEmpty ? 0 : (r.reduce(Float(0)) { $0 + y[$1] * y[$1] } / Float(r.count)).squareRoot()
                    }
                    return beats.map { at in
                        let rise = (-60...60).map { loud(at + Double($0) / 1000) - loud(at + Double($0) / 1000 - 0.01) }
                        return rise.indices.max { rise[$0] < rise[$1] }! - 60
                    }.sorted()
                }.value
                check(
                    abs(off[32]) <= 12 && off[4] >= -25 && off[59] <= 25, "and its beats fall on the song's, to the end",
                    "\(off[4]), \(off[32]), \(off[59]) ms")
                check(a.song.tempo == was.tempo && a.song.key == was.key, "and the song keeps its tempo and key")
            }
            _ = await h.tool("undo")
            check(a.song == was, "and it can be taken back", r.text)
        }
        if !SampleIndex.onThisMac.isEmpty {
            for bad in ["/nowhere/song.wav", "https://example.com/song.mp3"] {
                r = await h.tool("reference", ["song": .string(bad)])
                check(r.failed && !r.text.isEmpty, "a reference that isn't there is explained: \(bad)", r.text)
            }
            r = await h.tool("samples", ["action": "find", "query": "guitar sad", "kind": "loop", "tempo": 140, "key": "C minor"])
            check(!r.failed && r.text.contains("- "), "it finds loops by mood", String(r.text.prefix(200)))
            let loop = r.text.components(separatedBy: "\n- ").dropFirst().first?.components(separatedBy: ": ").first ?? ""
            let k1 = a.undoStack.count
            func beatNow() -> [Part?] {
                a.song.regions(on: a.song.parts[0].id).map { a.song.section($0.use.section)?.parts[a.song.parts[0].id] }
            }
            let beat0 = beatNow()
            let still = a.song
            r = await h.tool("samples", ["action": "hear", "paths": [.string(loop)]])
            check(
                !r.failed && r.text.contains(loop) && r.text.contains("bars") && a.song == still, "it hears a loop without adding it",
                r.text)
            r = await h.tool("samples", ["action": "hear"])
            check(r.failed && r.text.contains("paths"), "and is asked which", r.text)
            r = await h.tool("samples", ["action": "use", "path": .string(loop), "as": "loop"])
            let l = a.song.parts.last.map { a.song.regions(on: $0.id) } ?? []
            let clip = l.first.flatMap { a.song.clip(in: $0.use.id) }
            check(
                !r.failed && clip != nil && abs((clip!.length / a.song.barLength).rounded() - clip!.length / a.song.barLength) < 0.02,
                "a loop comes in at whole bars", "\(clip?.length ?? 0) \(r.text)")
            r = await h.tool("samples", ["action": "find", "kind": "kit", "query": "trap"])
            let kit = r.text.components(separatedBy: "): ").last?.components(separatedBy: ", ").first ?? ""
            r = await h.tool("samples", ["action": "use", "path": .string(kit), "track": .string(a.song.parts[0].name)])
            check(
                !r.failed && (a.song.parts[0].sound?.pads?.count ?? 0) > 5 && beatNow() == beat0,
                "a real kit takes over the drums, and the beat stays", r.text)
            check(a.undoStack.count == k1 + 2, "each is one step")
            let heard = await Task.detached { [s = a.song, st = a.engine.store] in
                Exporter.measure(Exporter.render(s, store: st, scope: .song, tail: 0)).integrated
            }.value
            check(heard > -30, "and they're heard", "\(heard)")
            _ = await h.tool("undo", ["steps": 2])
            check(a.undoStack.count == k1, "and can be taken back")
        }
        r = await h.tool("versions", ["action": "compare", "name": "Robot mix"])
        check(!r.failed, "it compares versions", r.text)
        // What's listed can be brought back in the words it's listed in.
        if let l = r.text.components(separatedBy: "\n- ").dropFirst().first(where: { $0.contains(": only there") }) {
            let steps = a.undoStack.count
            r = await h.tool("versions", ["action": "bring", "name": "Robot mix", "what": .string(l.components(separatedBy: "\n")[0])])
            check(!r.failed && a.undoStack.count == steps + 1, "it brings one thing back, called the way it was listed", r.text)
            a.undo()
        }
        r = await h.tool("versions", ["action": "new_alternative", "name": "Dark"])
        check(a.history.head == "Dark", "it starts an alternate")
        r = await h.tool("versions", ["action": "open_alternative", "name": "main"])
        check(a.history.head == "main", "and goes back to the main song")
        r = await h.tool("songs", ["action": "trash", "name": "Robot Beat"])
        check(a.trashing != nil && FileManager.default.fileExists(atPath: a.store!.url.path), "it can't throw a song away without you")
        a.trashing = nil
        a.stop()
        r = await h.tool("songs", ["action": "list"])
        check(
            r.text.contains("Robot Beat") && r.text.contains("last changed") && r.text.contains("bpm"), "it lists songs with their dates",
            r.text)
        // The list of songs: copy, rename, trash and Undo, for songs that aren't open. Looking at a song doesn't change its date.
        do {
            let open = a.store!.url
            guard let c = a.duplicate(file: open) else {
                check(false, "a song can be copied from the list")
                return
            }
            a.rename(file: c, to: "Kept Date")
            let k = c.deletingLastPathComponent().appendingPathComponent("Kept Date.composr")
            let old = Date(timeIntervalSinceNow: -86400 * 3)
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: k.appendingPathComponent("song.json").path)
            a.open(k)
            await wait(0.3)
            a.open(open)
            check(abs(SongInfo.date(k).timeIntervalSince(old)) < 2, "opening a song and leaving it keeps its date", "\(SongInfo.date(k))")
            let i = SongInfo.read(k)
            check(i.name == "Kept Date" && i.tempo == a.song.tempo && i.bytes > 1000 && i.seconds > 0, "the list knows about it", "\(i)")
            r = await h.tool("songs", ["action": "rename", "song": "Kept Date", "name": "Other Name"])
            let o = c.deletingLastPathComponent().appendingPathComponent("Other Name.composr")
            check(
                !r.failed && FileManager.default.fileExists(atPath: o.path) && a.store?.url == open,
                "Claude renames a song that isn't open", r.text)
            a.trash([o])
            check(
                !FileManager.default.fileExists(atPath: o.path) && !a.recents.contains { $0.lastPathComponent == "Other Name.composr" }
                    && a.isOpen, "it goes to the Trash")
            a.putBack()
            check(
                FileManager.default.fileExists(atPath: o.path) && a.recents.contains { $0.lastPathComponent == "Other Name.composr" },
                "and Undo brings it back")
            try? FileManager.default.removeItem(at: o)
            a.findRecents()
        }
        // How long one change takes, there and back
        var ms = Double.infinity  // the best of several: other tests share the Mac, and that can only make it slower
        for k in 0..<10 {
            if k > 2, ms < 60 { break }
            if k > 2 { await wait(1.5) }
            let t0 = Date()
            for i in 0..<20 { _ = await h.tool("change", ["why": "Tempo", "do": [["op": "song", "tempo": .number(Double(90 + i))]]]) }
            ms = min(ms, Date().timeIntervalSince(t0) * 50)
        }
        check(ms < 60, "a change takes \(Int(ms)) ms")
        // Leftovers
        let n = a.recents.count
        a.create(Starter.all[0])
        a.create(Starter.all[1])
        a.findRecents()
        check(
            a.recents.count == n + 1
                && !FileManager.default.fileExists(atPath: AppModel.home.appendingPathComponent("Untitled.composr").path),
            "an untouched song leaves nothing behind", "\(n) \(a.recents.count)")
        a.edit { $0.tempo = 101 }
        let u = a.store!.url
        a.create(Starter.all[0])
        check(FileManager.default.fileExists(atPath: u.path), "a changed one stays")
        h.i.fileHandleForWriting.closeFile()
        for _ in 0..<20 where h.p.isRunning { await wait(0.1) }
        check(!h.p.isRunning, "the helper ends with its assistant")
        print(failures == 0 ? "all fine" : "\(failures) failed")
        a.leave()
        exit(failures == 0 ? 0 : 1)
    }
}
