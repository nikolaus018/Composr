import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine

/// A melody to sing along to, by hand and by Claude: written, played, given its words, heard and silenced, and kept out of everything that leaves the app.
extension SelfTest {
    private static func photo(_ w: NSWindow, _ n: String) {
        guard let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: AppModel.home.appendingPathComponent(n + ".png"))
    }
    static func guide(_ a: AppModel) async {
        print("guide melody")
        await wait(0.5)
        a.newSong(named: "Guide Test")
        await wait(0.4)
        func claude(_ o: [JSON]) async -> Reply {
            await a.assistant.handle("change", ["why": "Guide", "sure": true, "do": .array(o)], "Claude")
        }
        _ = await claude([
            ["op": "song", "tempo": 120, "key": "E minor"],
            ["op": "drums", "track": "Drums", "bar": 1, "bars": 2, "lines": ["Kick": "X...x...X...x..."]],
            ["op": "add_track", "name": "Vocals", "kind": "voice"],
            ["op": "lyrics", "mode": "all", "text": "[Verse]\nwalking home\nall alone now"],
        ])
        // By hand: a track, notes, and the words on them.
        let steps = a.undoStack.count
        a.openGuide()
        check(
            a.track?.guide == true && a.section != nil && a.pane == .roll && a.undoStack.count == steps + 1,
            "a guide opens with something to write into",
            "\(a.track?.name ?? "") \(a.undoStack.count - steps)")
        a.undo()
        check(a.song.guide == nil, "one undo takes it away again")
        a.redo()
        if let g = a.song.guide { a.trackID = g.id }
        for (i, p) in [52, 55, 57, 59, 57].enumerated() {
            a.newLength = 0.5
            a.addNote(at: Double(i) * 0.5, p)
        }
        a.regionsPicked = []
        a.putWords()
        func words() -> [String?] { a.guideNotes.notes.map(\.lyric) }
        check(words() == ["walk-", "ing", "home", "all", "a-"], "the lyrics go onto the notes", "\(words())")
        check(a.notice == "\u{201C}lone now\u{201D} has no notes yet.", "and what's left over is told", a.notice ?? "-")
        check(Lyrics.cues(a.lyrics ?? "", a.song.barLines).map(\.beat) == [0, 1.5], "the lines know when they're sung", a.lyrics ?? "")
        // Typed over some of them.
        a.picked = Set(a.gridNotes.suffix(2).map(NoteKey.init))
        a.typeWords()
        check(a.naming != nil && a.named == "all a-", "their words can be typed", a.named)
        a.naming?.keep("so _")
        a.naming = nil
        check(words() == ["walk-", "ing", "home", "so", nil] && a.picked.count == 2, "a word is held over two notes", "\(words())")
        a.picked = [NoteKey(a.gridNotes[0])]
        a.typeWords()
        a.naming?.keep("run-ning far")
        a.naming = nil
        check(words() == ["run-", "ning", "far", "so", nil], "from one note on they go over the next ones", "\(words())")
        a.undo()
        check(words().first == "walk-", "and one undo brings them back")
        // Moved by hand, a note keeps its word.
        a.picked = [NoteKey(a.gridNotes[2])]
        a.nudgePicked(0.25) { $0 + 2 }
        check(a.guideNotes.notes[2].lyric == "home" && a.guideNotes.notes[2].pitch == 59, "a note that's moved keeps its word")
        a.undo()
        // Longer than the beat, which goes on under it. The song as others hear it is still two bars.
        let r = await claude([["op": "guide", "lines": ["3": "4:1 E3 1, 4:2 G3 1, 4:3 A3 1, 4:4 B3 1"]]])
        check(!r.failed && a.song.totalBeats == 16 && a.song.withoutGuides().totalBeats == 8, "Claude writes a line further on", r.text)
        let beat = a.song.carryingGuide()
        check(beat.regions(on: a.song.parts[0].id).count == 2, "the beat goes on under it")
        a.play(from: 12)
        await wait(0.7)
        check(a.playing && a.engine.beat() > 12.5 && a.engine.beat() < 16, "and it plays there", "\(a.engine.beat())")
        let loud = a.engine.renderer.heard.take()
        a.stop()
        check(loud > 0.0005, "the melody is heard", "\(loud)")
        a.hearGuide(false)
        check(!a.hearsGuide && a.song.guide?.mute == true, "it can be silenced")
        a.hearGuide(true)
        // The same things through the tools.
        let look = await a.assistant.handle("look", ["track": "Guide Melody"], "Claude")
        check(look.text.contains("\"walk-\"") && look.text.contains("4:1 E3 1 \"all\""), "Claude reads the words on the notes", look.text)
        let read = await a.assistant.handle("lyrics", ["action": "read"], "Claude")
        check(read.text.contains("(sung at 4:1) all alone now"), "and when they're sung", read.text)
        a.writing = true
        a.singing = true
        a.seek(12)
        await wait(0.4)
        check(a.prompt(at: 12.6).now == 2 && a.guideNotes.byLine[2]?.count == 4, "the Sing view knows the line and its notes")
        let lit = Lyrics.lit("all alone now", a.guideNotes.byLine[2] ?? [], at: 13.2)
        check(
            lit.runs.contains { $0.foregroundColor == .primary && String(lit[$0.range].characters) == "all alone" },
            "and which words are sung", "\(lit)")
        if let w = main { check(broken(w, w.frame.size) == nil, "everything is in its place", broken(w, w.frame.size) ?? "") }
        // Recorded over: nothing of the guide ends up in the beat that's written down with the take.
        let v = a.song.parts.first { $0.name == "Vocals" }!.id
        a.trackID = v
        a.seek(0)
        let n = Int(16 * 0.5 * engineRate)
        let voice = (0..<n).map { i in Float(sin(Double(i) * 2 * .pi * 165 / engineRate) * 0.3) }
        a.voiceUnder(Recording(channels: [voice], passes: [0], passLength: Double(n) / engineRate, startBeat: 0, dropped: 0))
        await wait(0.3)
        check(
            a.song.regions(on: a.song.parts[0].id).count == 2 && a.song.melody(on: a.song.guide!.id).count == 7
                && a.song.regions(on: v).count == 1,
            "a take over it leaves the melody alone",
            "\(a.song.regions(on: a.song.parts[0].id).count) \(a.song.melody(on: a.song.guide!.id).count) \(a.song.regions(on: v).count)")
        // While recording, the words and the melody stand over the take, also in the smallest window.
        if let w = main {
            for s in [NSSize(width: 1320, height: 820), NSSize(width: 960, height: 632)] {
                w.setFrame(NSRect(origin: w.frame.origin, size: s), display: true)
                a.play(from: 12.6)
                a.recordingTo = v
                a.recording = .audio
                await wait(0.5)
                check(broken(w, w.frame.size) == nil, "and while recording, \(Int(s.width)) wide", broken(w, w.frame.size) ?? "")
                photo(w, "recording \(Int(s.width))")
                a.recording = nil
                a.recordingTo = nil
                a.stop()
            }
        }
        // Quick lines right behind each other: nothing may run past or count without end.
        let quick = (0..<32).map { $0 % 2 == 0 ? "morgen fahren wir zum Wasser rüber" : "keiner weiß wohin" }
        _ = await claude([["op": "lyrics", "mode": "all", "text": .string(quick.joined(separator: "\n"))], ["op": "song", "tempo": 92]])
        var new: [Int: [GridNote]] = [:]
        for (i, l) in quick.enumerated() {
            new[i] = Lyrics.split(l).enumerated().map { k, w in
                var n = GridNote(
                    lane: "", time: Double(i / 2) * 4 + (i % 2 == 0 ? 0 : 2.5) + Double(k) * 0.25,
                    pitch: [57, 61, 59, 64][(k / 3 + i) % 4], length: 0.25, exact: true)
                n.lyric = w
                return n
            }
        }
        if let g = a.song.guide?.id { a.edit(label: "Quick Lines") { $0.setMelody(new, on: g) } }
        check(
            a.guideNotes.byLine.count == 32 && a.guideNotes.byLine.allSatisfy { $1.count == ($0 % 2 == 0 ? 10 : 5) },
            "quick lines have their notes", "\(a.guideNotes.byLine.mapValues(\.count))")
        check(
            stride(from: 0.0, to: 62, by: 0.25).allSatisfy { a.prompt(at: $0).left == .infinity },
            "nothing is counted between lines that follow each other")
        if let w = main {
            w.setFrame(NSRect(origin: w.frame.origin, size: NSSize(width: 1320, height: 820)), display: true)
            a.writing = true
            a.singing = true
            await wait(0.4)
            for (n, b) in [3.0, 3.7, 4.6, 26.0, 28.2, 50.0].enumerated() {
                a.seek(b)
                await wait(0.6)
                photo(w, "sing \(n)")
            }
            a.writing = false
            for z in [NSSize(width: 1320, height: 820), NSSize(width: 960, height: 632)] {
                w.setFrame(NSRect(origin: w.frame.origin, size: z), display: true)
                a.play(from: 3)
                a.recordingTo = v
                a.recording = .audio
                await wait(1.2)  // a panel that made room has slid away by then
                check(broken(w, w.frame.size) == nil, "quick lines over a recording, \(Int(z.width)) wide", broken(w, w.frame.size) ?? "")
                photo(w, "quick \(Int(z.width))")
                a.recording = nil
                a.recordingTo = nil
                a.stop()
            }
        }
        let pages = ScorePages(title: "Guide Test", parts: a.score(a.song.guide?.id), size: AppModel.paper, sp: 6.4)
        try? pages.pdf().write(to: AppModel.home.appendingPathComponent("score.pdf"))
        a.leave()
        print(failures == 0 ? "ok" : "\(failures) failed")
    }
}
