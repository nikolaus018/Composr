import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine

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
        c.ask("crash")
        await done()
        check(c.lines.last?.failed == true, "a crash is said plainly", c.lines.last?.text ?? "")
        let n = c.lines.count
        c.ask("back")
        await done()
        check(
            c.lines.last?.text.contains("resumed") == true && c.lines.count == n + 2, "and the conversation goes on",
            c.lines.last?.text ?? "")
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
            a.panel = .claude
            await wait(0.4)
            a.panel = .channel
            await wait(0.4)
            a.writing = true
            await wait(0.5)
            check(a.song.lyrics == all && words()?.string == all, "they survive switching tabs", words()?.string ?? "no text")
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
        _ = await a.assistant.handle(
            "change",
            [
                "sure": true, "why": "Beat",
                "do": [
                    ["op": "song", "tempo": 120, "key": "E minor"], ["op": "edit_pattern", "bars": 4, "name": "Beat"],
                    ["op": "drums", "track": "Drums", "lines": ["Kick": "X...x...X...x..."]],
                    ["op": "add_track", "kind": "audio", "name": "Vocals"], ["op": "add_pattern", "name": "Vocals", "bars": 100],
                    [
                        "op": "playlist",
                        "blocks": [["pattern": "Beat", "bar": 1, "bars": 100], ["pattern": "Vocals", "bar": 1, "row": 2]],
                    ], ["op": "lyrics", "mode": "all", "text": "[Verse]\nfirst line here\nsecond line there\nlast one"],
                ],
            ], "Claude")
        check(a.song.sections.last?.bars == 100, "a voice pattern as long as the whole song")
        let voc = a.song.sections.first { $0.name == "Vocals" }!.id
        let block = a.song.arrangement.first { $0.section == voc }!.id
        // Exactly what someone does: click the vocal pattern, choose the channel, press Record, with the switch on Pattern.
        a.open(pattern: voc)
        a.trackID = a.song.parts.first { $0.name == "Vocals" }!.id
        a.loopSection = true
        var from = a.readyVoice()
        check(!a.loopSection && from == 0, "recording in a vocal pattern plays the song underneath")
        a.keepVoice(sing(from, 32))
        a.stop()
        func state() -> String {
            "\(a.song.sections.map(\.name)) \(a.song.arrangement.count) blocks, takes \(a.song.section(voc)?.parts.values.flatMap(\.clips).map(\.takes.count) ?? [])"
        }
        check(
            a.song.sections.count == 2 && a.song.arrangement.count == 2 && a.sectionID == voc && a.part?.clips.count == 1,
            "it lands in that pattern", state())
        for k in 0..<4 {
            a.open(pattern: voc)
            a.trackID = a.song.parts.first { $0.name == "Vocals" }!.id
            a.seek(Double(k * 8))
            await wait(0.1)
            from = a.readyVoice()
            a.keepVoice(sing(from, 16, gain: k == 1 ? 0.03 : 0.3))
            a.stop()
        }
        check(
            a.song.sections.count == 2 && a.song.arrangement.count == 2 && a.part?.clips.first?.takes.count == 5,
            "singing it again adds takes, never patterns", state())
        // The same with the switch on Song, and with the beat selected instead.
        a.loopSection = false
        a.select(use: a.song.arrangement.first { $0.id != block }!.id)
        a.trackID = a.song.parts.first { $0.name == "Vocals" }!.id
        a.seek(4)
        await wait(0.1)
        from = a.readyVoice()
        a.keepVoice(sing(from, 16))
        a.stop()
        check(
            a.song.sections.count == 2 && a.song.section(voc)?.parts.values.first?.clips.first?.takes.count == 6,
            "also with another pattern selected", state())
        let c = a.song.section(voc)!.parts.values.first!.clips[0]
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
            a.song.section(voc)?.parts.values.first?.clips.first?.takes.count == 5 && a.undoStack.count == n0 - 1, "a take is one undo step"
        )
        // Part by part, the way songs are really recorded: listen to the first part, then sing the next.
        let singer = a.store!.url
        do {
            _ = await a.assistant.handle("songs", ["action": "new", "name": "Parts"], "Claude")
            _ = await a.assistant.handle(
                "change",
                [
                    "sure": true, "why": "Beat",
                    "do": [
                        ["op": "song", "tempo": 120, "key": "E minor"], ["op": "edit_pattern", "bars": 4, "name": "Beat"],
                        ["op": "drums", "track": "Drums", "lines": ["Kick": "X...x...X...x..."]],
                        ["op": "playlist", "blocks": [["pattern": "Beat", "bar": 1, "bars": 40]]],
                    ],
                ], "Claude")
            a.addTrack(.audio)
            a.editTrack { $0.name = "Voice" }
            a.newPattern()
            let one = a.sectionID!
            check(a.section?.parts.isEmpty != false, "a pattern made for the voice has no drum rows")
            a.loopSection = false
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
            let c = a.song.section(one)!.parts.values.first!.clips[0]
            check(
                a.song.sections.count == 2 && c.takes.count == 2 && c.compRegions.count == 2 && abs(c.compRegions[1].start - 16) < 0.6
                    && abs(c.length - 32) < 1, "listening first and singing later keeps the first part",
                "\(c.compRegions.map { "\($0.take.name) \(String(format: "%.1f", $0.start))" })")
            // The next part in a pattern of its own: it sits where it's sung, and the two never sing over each other at the join.
            a.newPattern()
            let two = a.sectionID!
            a.seek(16)
            await wait(0.1)
            at = a.readyVoice()
            a.keepVoice(sing(at, 48, after: 31))
            a.stop()
            let p = a.song.placed.first { $0.use.section == two }!
            let q = a.song.placed.first { $0.use.section == one }!
            let n = a.song.section(two)!.parts.values.first!.clips[0]
            let old = a.song.section(one)!.parts.values.first!.clips[0]
            check(p.start == 44 && abs(p.start + n.start - 47) < 0.5, "a new part sits where it's sung", "\(p.start) \(n.start)")
            check(
                q.start + old.start + old.length <= p.start + n.start + 0.01 && old.length > 30, "and the part before stops there",
                "\(q.start + old.start + old.length) \(p.start + n.start)")
            // A second voice over the first is left alone.
            a.newPattern()
            a.seek(16)
            await wait(0.1)
            at = a.readyVoice()
            a.keepVoice(sing(at, 24))
            a.stop()
            check(
                a.song.section(one)!.parts.values.first!.clips[0].length == old.length && a.song.sections.count == 4,
                "a second voice over it leaves the first alone")
        }
        // Recording over a loop, a take nobody can hear, and a crash in the middle of one.
        do {
            a.newSong(named: "Rounds")
            a.edit {
                $0.tempo = 120
                $0.key = Key(4, .minor)
            }
            a.setBars(4)
            if let k = a.part?.lanes.first?.id { a.editDrum(k) { $0.toggle(step: 0) } }
            a.edit {
                $0.pin()
                $0.arrangement[0].span = 64
            }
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
            check(a.song.placed.last.map { abs($0.origin + (a.part?.clips.first?.start ?? 9) - 16) < 0.5 } == true, "where the loop is")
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
            // The pattern goes round with a beat in it and has got longer since the last take. That take used to be gone.
            a.newSong(named: "Longer")
            a.edit { $0.tempo = 120 }
            a.setBars(2)
            if let k = a.part?.lanes.first?.id { a.editDrum(k) { $0.toggle(step: 0) } }
            a.addVoice()
            a.loopSection = true
            func round(_ s: Double) {
                var r = sing(a.readyVoice(), s * 2)
                r.passes = [0]
                r.passLength = s
                a.keepVoice(r)
                a.stop()
            }
            round(4)
            a.setBars(4)
            round(8)
            let both = a.part?.clips ?? []
            check(
                both.count == 1 && both.first?.takes.count == 2 && both.first?.length == 16
                    && both.first.map { $0.heard($0.takes[1].id) != .none && $0.heard($0.takes[0].id) == .none } == true,
                "a take stays when the pattern got longer", "\(both.count) recordings, \(both.first?.takes.map(\.name) ?? [])")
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
        // A MIDI file made here comes back in with the same notes, and a sound can be renamed or a song's file moved without confusing anyone.
        do {
            a.newSong(named: "Keys")
            a.addTrack(.instrument, preset: "Grand Piano")
            a.setNotes([(0, 60), (1.5, 64), (2, 67)].map { GridNote(lane: "l", time: $0.0, pitch: $0.1, length: 0.5, exact: true) })
            let f = AppModel.home.appendingPathComponent("tune.mid")
            try? MIDIFile.data(a.song).write(to: f)
            let was = a.gridNotes.map(\.pitch)
            let n = a.stepMark
            let r = await a.assistant.handle("samples", ["action": "use", "path": .string(f.path)], "Claude")
            check(
                !r.failed && a.song.sections.contains { $0.name == "tune" } && a.stepMark == n + 1,
                "a MIDI file becomes a pattern, in one step", r.text)
            if let x = a.song.sections.first(where: { $0.name == "tune" }) {
                a.open(pattern: x.id)
                a.trackID = a.song.parts.first { x.parts[$0.id] != nil }!.id
                check(
                    a.gridNotes.map(\.pitch) == was && a.gridNotes.map(\.time) == [0, 1.5, 2], "with the same notes",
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
        // One pattern, several voices: each on its own channel, with the beat underneath, and never a new pattern.
        do {
            _ = await a.assistant.handle("songs", ["action": "new", "name": "Voices"], "Claude")
            _ = await a.assistant.handle(
                "change",
                [
                    "sure": true, "why": "Beat",
                    "do": [
                        ["op": "song", "tempo": 120, "key": "E minor"], ["op": "edit_pattern", "bars": 4, "name": "Beat"],
                        ["op": "drums", "track": "Drums", "lines": ["Kick": "X...x...X...x..."]],
                        ["op": "playlist", "blocks": [["pattern": "Beat", "bar": 1, "bars": 40]]],
                    ],
                ], "Claude")
            a.loopSection = false
            a.reload(jump: 0)
            a.seek(17)
            await wait(0.1)
            a.newVocalPattern()
            check(a.voiceStart == 16, "it begins where you clicked", "\(a.voiceStart)")
            check(
                a.track?.name == "Voice" && a.section?.name == "Vocals" && a.voiceOnly, "one click makes a pattern to sing in, with a voice"
            )
            let v = a.sectionID!
            a.loopSection = true
            a.seek(16)
            await wait(0.1)
            var at = a.readyVoice()
            a.keepVoice(sing(at, 32))
            a.stop()
            a.editTrack {
                $0.volume = -3
                $0.pan = 10
            }
            let lead = a.trackID!
            let place = a.song.placed.first { $0.use.section == v }!.start
            func voices() -> String {
                "\(a.song.sections.map(\.name)), "
                    + a.song.parts.filter { $0.kind == .audio }.map { t in
                        "\(t.name): \(a.song.section(v)?.parts[t.id]?.clips.map { "\($0.start)+\(String(format: "%.1f", $0.length)) takes \($0.takes.count)" } ?? [])"
                    }.joined(separator: " | ")
            }
            a.addVoice()
            let two = a.trackID!
            check(
                a.track?.name == "Voice 2" && a.track?.volume == -3 && a.song.section(v)!.parts[two] == nil
                    && a.song.tracks.count == Set(a.song.tracks.map(\.id)).count, "another voice sounds like the first and starts empty",
                voices())
            for k in 0..<3 {
                a.open(pattern: v)
                a.trackID = [two, lead, two][k]
                a.loopSection = k != 1
                at = a.readyVoice()
                check(!a.loopSection && a.voiceOnly, "the song plays along for every voice", "\(k) \(at)")
                a.keepVoice(sing(at, 16))
                a.stop()
            }
            check(
                a.song.sections.count == 2 && a.song.section(v)!.parts[lead]?.clips.first?.takes.count == 2
                    && a.song.section(v)!.parts[two]?.clips.first?.takes.count == 2, "several voices share one pattern", voices())
            // Coming in earlier than the pattern begins: it grows to the front, and the voice that's there stays put in the song.
            a.addVoice()
            let three = a.trackID!
            let was = place + a.song.section(v)!.parts[lead]!.clips[0].start
            a.loopSection = false
            a.seek(4)
            await wait(0.1)
            a.keepVoice(sing(4, 24))
            a.stop()
            let now = a.song.placed.first { $0.use.section == v }!.start
            check(
                a.song.sections.count == 2 && a.song.section(v)!.parts[three] != nil
                    && abs(now + a.song.section(v)!.parts[lead]!.clips[0].start - was) < 0.01, "an earlier entry moves nobody else",
                "\(now) \(voices())")
            a.trackID = a.song.parts.first { $0.kind == .drums }!.id
            a.open(pattern: v)
            check(a.track.map(a.song.isVoice) == true, "opening it chooses a voice")
            let r = await a.assistant.handle(
                "change", ["why": "Ad-libs", "do": [["op": "add_track", "name": "Ad-libs", "like": "Voice"]]], "Claude")
            check(
                !r.failed && a.song.parts.contains { $0.name == "Ad-libs" && $0.kind == .audio && $0.volume == -3 },
                "Claude can add a voice too", r.text)
        }
        // A second take over the first: the new one, the one before, or both, all in the recording's own undo step.
        do {
            _ = await a.assistant.handle("songs", ["action": "new", "name": "Canon"], "Claude")
            _ = await a.assistant.handle(
                "change",
                [
                    "sure": true, "why": "Beat",
                    "do": [
                        ["op": "song", "tempo": 120, "key": "E minor"], ["op": "edit_pattern", "bars": 4, "name": "Beat"],
                        ["op": "drums", "track": "Drums", "lines": ["Kick": "X...x...X...x..."]],
                        ["op": "playlist", "blocks": [["pattern": "Beat", "bar": 1, "bars": 24]]],
                    ],
                ], "Claude")
            a.newVocalPattern()
            let v = a.sectionID!
            let lead = a.trackID!
            check(a.track?.effects.map(\.type) == ["eq", "comp", "deess"], "a new voice has a clean basic chain")
            a.loopSection = false
            a.seek(0)
            await wait(0.1)
            a.keepVoice(sing(a.readyVoice(), 48))
            a.stop()
            check(a.overlap == nil, "a first take asks nothing")
            for _ in 0..<60 where a.part?.clips.first?.gain == 0 { await wait(0.25) }
            let level = a.part?.clips.first?.gain ?? 0
            check(level != 0, "it's brought to the level of the beat by itself", "\(level) dB")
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
                a.song.section(v)?.parts[lead]?.clips.first?.compRegions.map {
                    "\($0.take.name) \(Int($0.start.rounded()))-\(Int($0.end.rounded()))"
                } ?? []
            }
            check(
                a.overlap?.from == 9 && a.overlap?.keep == .new && spans() == ["Take 1 0-32", "Take 2 32-56"],
                "singing over an earlier take asks which one to hear",
                "\(a.overlap.map { "bars \($0.from) to \($0.to)" } ?? "nothing asked") \(spans())")
            func both() -> AudioClip? { a.song.section(v)?.parts[lead]?.clips.first }
            a.keep(.both)
            let two = both()
            let first = two?.voices.first?.first
            let whole = two.map { c in c.takes.allSatisfy { c.heard($0.id) == .all } } ?? false
            let alone = a.song.parts.filter { $0.kind == .audio }.count == 1
            check(
                two?.voices.count == 2 && first?.take.name == "Take 1" && abs((first?.end ?? 0) - 48) < 0.5 && whole && alone
                    && a.stepMark == steps + 1, "both play together, on the same channel",
                "\(two?.voices.map { $0.map { "\($0.take.name) \($0.start)-\($0.end)" } } ?? [])")
            check(two?.gain == level && two?.tuning.on == true && two?.tuning.strength == 0.55, "with the same level and tuning")
            a.keep(.old)
            check(
                spans() == ["Take 1 0-48"] && a.song.parts.filter { $0.kind == .audio }.count == 1, "or only the earlier one", "\(spans())")
            a.keep(.new)
            check(spans() == ["Take 1 0-32", "Take 2 32-56"], "or the new one after all")
            a.undo()
            check(a.song == before && a.overlap == nil, "and undo takes back the recording")
            a.redo()
            let r = await a.assistant.handle(
                "change",
                [
                    "why": "Canon",
                    "do": [
                        [
                            "op": "recording", "track": .string(a.song.track(lead)!.name), "pattern": .string(a.song.section(v)!.name),
                            "hear": "all",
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
                o["pattern"] = .string(a.song.section(v)!.name)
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
                !q.failed && away != nil && both()?.takes.count == 1 && a.song.section(v)!.parts[away!.id]!.clips[0].denoise == 0.6,
                "moved to its own channel, sounding the same", q.text)
            if let away {
                let op: [String: JSON] = [
                    "op": "recording", "track": .string(away.name), "pattern": .string(a.song.section(v)!.name),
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
                r = await a.assistant.handle("look", ["track": .string(name), "pattern": .string(a.song.section(v)!.name)], "Claude")
                check(
                    r.text.contains("voice isolated 80%") && r.text.contains("only in bars 2–4") && r.text.contains("Third Above"),
                    "Claude sees all of it", String(r.text.prefix(700)))
                r = await a.assistant.handle("listen", ["track": .string(name), "pattern": .string(a.song.section(v)!.name)], "Claude")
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
            // Patterns with different singers open on the one that's heard there.
            a.newVocalPattern()
            let w = a.sectionID!
            let other = a.song.parts.last { $0.kind == .audio }!.id
            a.trackID = other
            a.seek(64)
            await wait(0.1)
            a.keepVoice(sing(a.readyVoice(), 16))
            a.stop()
            let new = a.song.section(w)?.parts[other]?.clips.first
            check(
                new?.gain == level && new?.tuning.on == true, "a voice in another pattern keeps its level and tuning", "\(new?.gain ?? -99)"
            )
            a.trackID = lead
            a.open(pattern: v)
            a.trackID = lead
            a.open(pattern: w)
            check(a.trackID == other, "a pattern opens on the voice that's in it")
            a.addVoice()
            let empty = a.trackID
            if let u = a.song.arrangement.first(where: { $0.section == w }) { a.select(use: u.id) }
            check(a.trackID == empty, "and leaves a voice you just added selected")
            // A tag for every song. What an earlier run left in the test's own folder goes first.
            for n in ["My Tag", "My Tag 2"] {
                try? FileManager.default.removeItem(at: AppModel.mySamples.appendingPathComponent(n + ".wav"))
            }
            if let u = a.song.arrangement.first(where: { $0.section == w })?.id {
                a.change(blocks: [u], label: "Mute") { $0.muted = true }
                let f = await a.saveSample(block: u, named: "My Tag")
                let x = f.flatMap { try? AudioFiles.read($0) }
                check(
                    f?.lastPathComponent == "My Tag.wav"
                        && x.map { $0.seconds > 6 && $0.seconds < 11 && $0.channels[0].prefix(4800).contains { abs($0) > 0.01 } } == true
                        && a.sampleRoots.first == AppModel.mySamples.path, "a block is saved as a sample, without the silence around it",
                    "\(f?.lastPathComponent ?? "nothing") \(x?.seconds ?? 0) s")
            }
            let t = await a.assistant.handle(
                "samples", ["action": "save", "pattern": .string(a.song.section(w)!.name), "name": "My Tag"], "Claude")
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
            check(!a.loopSection, "a song with a playlist opens ready to play as a song")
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
        check(a.song.sections.count == 2 && a.notice != nil, "silence isn't kept", a.notice ?? "")
        a.open(pattern: voc)
        a.trackID = a.song.parts.first { $0.name == "Vocals" }!.id
        a.editPart { p, _ in for i in p.clips.indices { p.clips[i].tuning.on = true } }
        await wait(1.5)
        let n1 = a.engine.store.renders
        await wait(1.5)
        check(
            a.engine.store.renders == n1, "tuned vocals leave the Mac alone once they're ready",
            "\(a.engine.store.renders - n1) more in 1.5 s")
        // Hearing it, and words that follow
        var r = await a.assistant.handle("listen", ["track": "Vocals", "pattern": "Vocals"], "Claude")
        check(r.text.contains("on the note") && r.text.contains("Notes held"), "Claude hears what was sung", String(r.text.suffix(500)))
        r = await a.assistant.handle("listen", ["pattern": "song"], "Claude")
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
            a.playing && !a.loopSection && a.prompt(at: a.songBeat).now == 1 && a.prompt(at: a.songBeat).next == 2,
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
        check(!r.failed && a.isOpen && a.song.name == "Robot Beat" && !a.showStart && a.part?.lanes.count == 4, "it starts a song")
        let ops: JSON = [
            ["op": "song", "tempo": 92, "key": "D minor"], ["op": "edit_pattern", "bars": 4],
            ["op": "chords", "chords": "Dm9 | Bbmaj7 | Gm9 | A7"], ["op": "add_track", "name": "Bass", "sound": "Upright Bass"],
            ["op": "add_track", "name": "Keys", "sound": "Suitcase EP"],
            [
                "op": "drums", "track": "Drums",
                "lines": ["Kick": "X..x......X..x..", "Snare": "....X..o....X...", "Closed hat": "X.x.x.x.X.x.x.xo"], "groove": "MPC swing",
            ],
        ]
        let empty = a.song
        r = await h.tool("change", ["why": "x", "do": .array(ops.list! + [["op": "notes", "track": "Bass", "notes": "1:1 D2 3"]])])
        check(r.failed && a.song == empty && r.text.contains("reference"), "a beat built on nothing is asked to listen first", r.text)
        _ = await h.tool("reference", ["song": "/nowhere/at all.wav"])
        _ = await h.tool("find", ["kind": "craft", "query": "trap"])
        var bad = ops.list!
        bad += [["op": "notes", "track": "Bass", "notes": "1:1 Eb2 3, 2:1 B1 3, 3:1 Ab1 3, 4:1 Bb1 3"]]
        let blank = a.song
        r = await h.tool("change", ["why": "x", "do": .array(bad)])
        check(
            r.failed && a.song == blank && r.text.contains("aren't in the chord"), "wrong notes are sent back before anyone hears them",
            r.text)
        var good = ops.list!
        good += [
            ["op": "drums", "track": "Drums", "bars": [4], "lines": ["Kick": "X..x..x...X.....", "Closed hat": "X.x.x.x.X...x.3."]],
            ["op": "notes", "track": "Bass", "notes": "1:1 D2 1.5, 1:3.5 A1 0.5, 2:1 Bb1 2, 3:1 G1 1.5, 3:3.5 D2 1, 4:1 A1 2, 4:4 C#2 1"],
            [
                "op": "notes", "track": "Keys",
                "notes":
                    "1:1.5 [F4 A4 E5] 1.5 v89, 1:4 D5 1.5 v112, 2:3 C5 0.5 v76, 2:3.5 A4 2 v102, 3:2 [F4 Bb4] 1 v83, 3:3.5 D5 2 v114, 4:2.5 C#5 1 v99",
            ],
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
        check(r.text.contains("track Bass") && r.text.contains("playing this pattern"), "it sees what's open")
        r = await h.tool("look", ["track": "drums"])
        check(r.text.contains("X..x .... ..X. .x.."), "it reads the beat back", r.text)
        let before = a.song
        r = await h.tool(
            "change", ["why": "x", "do": [["op": "song", "tempo": 120], ["op": "drums", "track": "Drums", "lines": ["Kick": "x!"]]]])
        check(r.failed && a.song == before, "a mistake changes nothing", r.text)
        r = await h.tool("listen")
        check(!r.failed && r.text.contains("LUFS") && r.text.contains("Bass"), "it can listen")
        // Ideas
        r = await h.tool(
            "suggest",
            [
                "title": "Hats",
                "options": [
                    ["name": "Busy", "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "xxxxxxxxxxxxxxxx"]]]],
                    ["name": "Sparse", "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "x...x...x...x..."]]]],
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
        // One block played differently: changing it by hand must not touch the pattern or its other blocks.
        let pat = a.song.sections[0].name
        let first = a.song.arrangement.first { $0.section == a.song.sections[0].id }
        r = await h.tool(
            "change",
            [
                "sure": true, "why": "Second time",
                "do": [
                    ["op": "playlist", "blocks": [["pattern": .string(pat), "bar": 1], ["pattern": .string(pat), "bar": 9]]],
                    ["op": "notes", "track": "Keys", "pattern": .string(pat + "@2"), "notes": "1:1 C5 1"],
                ],
            ])
        _ = first
        let two = a.song.arrangement.last!
        let keys = a.song.parts.first { $0.name == "Keys" }!.id
        let whole = a.song.sections[0]
        a.select(use: two.id)
        a.trackID = keys
        check(!r.failed && a.blockDiffers && a.gridNotes.map(\.pitch) == [72], "a block can differ from its pattern", r.text)
        a.addNote(at: 2, 74)
        check(a.gridNotes.count == 2 && a.song.sections[0] == whole, "changing it leaves the pattern alone")
        a.resetBlock()
        check(!a.blockDiffers && a.section?.parts[keys] == whole.parts[keys], "and it can go back to the pattern")
        r = await h.tool("change", ["why": "Arrange", "do": [["op": "balance"]]])
        check(!r.failed, "it balances", r.text)
        r = await h.tool("versions", ["action": "save", "name": "Robot mix"])
        check(!r.failed && a.history.headCommit?.message == "Robot mix", "it saves a version")
        _ = await h.tool("change", ["why": "Break it", "do": [["op": "delete_track", "track": "Bass"]]])
        r = await h.tool("versions", ["action": "restore", "name": "Robot mix"])
        check(!r.failed && a.song.parts.count == 3, "and goes back to it")
        r = await h.tool("export", ["what": "pattern", "format": "wav"])
        let path = r.text.components(separatedBy: "Saved ").last?.components(separatedBy: " (").first ?? ""
        check(!r.failed && FileManager.default.fileExists(atPath: path), "it exports a file", r.text)
        r = await h.tool("export", ["what": "pattern", "format": "wav"])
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
        check(a.playing && !a.loopSection, "it plays when asked")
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
        r = await h.tool("show", ["view": "piano roll", "track": "Keys", "notes": "1:4 D5 1"])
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
        if !SampleIndex.onThisMac.isEmpty {
            for bad in ["/nowhere/song.wav", "https://example.com/song.mp3", ""] {
                r = await h.tool("reference", ["song": .string(bad)])
                check(r.failed && !r.text.isEmpty, "a reference that isn't there is explained: \(bad)", r.text)
            }
            r = await h.tool("samples", ["action": "find", "query": "guitar sad", "kind": "loop", "tempo": 140, "key": "C minor"])
            check(!r.failed && r.text.contains("- "), "it finds loops by mood", String(r.text.prefix(200)))
            let loop = r.text.components(separatedBy: "\n- ").dropFirst().first?.components(separatedBy: ": ").first ?? ""
            let k1 = a.undoStack.count
            let beat0 = a.song.sections[0].parts[a.song.parts[0].id]
            r = await h.tool("samples", ["action": "use", "path": .string(loop), "as": "loop"])
            let cs = a.song.parts.last.flatMap { a.section?.parts[$0.id]?.clips } ?? []
            check(
                !r.failed && !cs.isEmpty && abs(cs.map(\.length).reduce(0, +) - a.sectionLength) < 0.1, "a loop fills the pattern in time",
                r.text)
            r = await h.tool("samples", ["action": "find", "kind": "kit", "query": "trap"])
            let kit = r.text.components(separatedBy: "): ").last?.components(separatedBy: ", ").first ?? ""
            r = await h.tool("samples", ["action": "use", "path": .string(kit), "track": .string(a.song.parts[0].name)])
            check(
                !r.failed && (a.song.parts[0].sound?.pads?.count ?? 0) > 5 && a.song.sections[0].parts[a.song.parts[0].id] == beat0,
                "a real kit takes over the drums, and the beat stays", r.text)
            check(a.undoStack.count == k1 + 2, "each is one step")
            let heard = await Task.detached { [s = a.song, st = a.engine.store, id = a.sectionID!] in
                Exporter.measure(Exporter.render(s, store: st, scope: .section(id, use: nil), tail: 0)).integrated
            }.value
            check(heard > -30, "and they're heard", "\(heard)")
            _ = await h.tool("undo", ["steps": 2])
            check(a.undoStack.count == k1, "and can be taken back")
        }
        r = await h.tool("versions", ["action": "compare", "name": "Robot mix"])
        check(!r.failed, "it compares versions", r.text)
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
