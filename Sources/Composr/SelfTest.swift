import AppKit
import AVFoundation
import CoreMIDI
import SwiftUI
import Synchronization
import ComposrCore
import ComposrEngine

/// Uses the running app the way a person would, against the live audio engine. Run with COMPOSR_SELFTEST=1.
@MainActor enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String, _ detail: String = "") { if !ok { failures += 1 }; print((ok ? "ok    " : "FAIL  ") + what + (detail.isEmpty ? "" : "  (\(detail))")); fflush(stdout) }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    /// Waits until a beat is heard, then presses a key for a moment, stamping it with the exact time.
    static func press(_ a: AppModel, _ pitch: Int, at beat: Double, hold: Double = 0.12, _ v: Double = 0.8) async {
        while true { let b = a.engine.beat(); if b >= beat && b < beat + 1.5 { break }; try? await Task.sleep(for: .milliseconds(1)) }
        let k = 60 / (a.section?.tempo ?? a.song.tempo), late = (a.engine.beat() - beat) * k, host = HostTime.host(HostTime.seconds(HostTime.now) - late)
        a.down(pitch, v, host: host); await wait(hold); a.up(pitch, host: HostTime.host(HostTime.seconds(host) + hold))
    }
    static func fmt(_ x: [Double]) -> String { x.map { String(format: "%.2f", $0) }.joined(separator: " ") }

    static func run(_ a: AppModel) async {
        print("self-test"); await wait(0.5); let blank = Starter.all[0]

        // 1. Sit down at a blank song and play the piano: no settings, no fixed length.
        a.create(blank); a.edit { $0.tempo = 200 }; a.addTrack(.instrument, preset: "Grand Piano"); a.countIn = false
        check(a.isBlank, "a new song is blank"); a.record(); check(a.openEnded && a.recording == .notes, "the first take is open-ended")
        let song: [(Double, [Int])] = [(0.05, [38, 57, 62, 65]), (4, [34, 58, 62, 65]), (8.03, [41, 57, 60, 65]), (12, [36, 55, 60, 64])]
        for (b, ps) in song { await withTaskGroup(of: Void.self) { g in for p in ps { g.addTask { await press(a, p, at: b, hold: 0.95) } } } }
        await wait(0.2); a.record(); await wait(0.3)
        check(a.playing && a.recording == nil, "you hear it back straight away"); check(a.section?.bars == 4, "the section fits what was played", "\(a.section?.bars ?? 0) bars")
        check(a.section?.chords.map { $0.chord.symbol(flats: true) } == ["Dm", "Bb", "F", "C"], "it reads the chords", (a.section?.chords ?? []).map { $0.chord.symbol(flats: true) }.joined(separator: " ")); check([Key(2, .minor), Key(5, .major)].contains(a.song.key), "it finds the key", a.song.key.name)
        check(a.gridNotes.count == 16 && Set(a.gridNotes.map(\.pitch)) == Set(song.flatMap(\.1)), "every note is there", "\(a.gridNotes.count)")
        a.stop()

        // 2. Add everything else with one click each.
        a.add(.drums); check(a.playing && (a.part?.lanes.count ?? 0) >= 3, "drums start playing"); a.add(.bass)
        let roots = Resolver.resolve(a.part!, in: a.context!, rhythms: a.song.rhythms, feels: []).filter { $0.start.truncatingRemainder(dividingBy: 4) < 0.1 }.map { mod($0.pitch, 12) }; check(roots == [2, 10, 5, 0], "the bass follows the piano's chords", "\(roots)")
        for d in [1, 1, -1] { a.stepIdea(d) }; check(a.idea != nil, "patterns can be stepped through", a.idea?.name ?? "")
        a.add(.melody); check(a.gridNotes.allSatisfy { a.song.key.contains($0.pitch) }, "a melody lands in key"); a.stepSound(1); check(a.playing, "changing sounds doesn't stop the music")

        // 3. Edit notes directly.
        a.onlyKeyNotes = true; let n0 = a.gridNotes.count, free = 3.75; a.addNote(at: free, 74); check(a.gridNotes.count == n0 + 1 && a.idea == nil, "click adds one note"); a.picked = [NoteKey(a.gridNotes.first { $0.time == free && $0.pitch == 74 }!)]
        a.changePicked { $0.time += 0.25; $0.pitch += 1 }; check(a.pickedNotes.first?.time == 4 && a.pickedNotes.first?.pitch == 75, "move it"); a.stretchPicked(0.5); check(a.pickedNotes.first?.length != nil, "shorten it"); a.duplicatePicked(); check(a.gridNotes.count == n0 + 2, "repeat it"); a.deletePicked(); a.undo(); a.undo(); check(a.gridNotes.count == n0 + 1, "undo steps back one at a time")
        a.setLength(.short); check(a.gridNotes.allSatisfy { $0.length == nil }, "one length for the whole part"); a.stop()

        // 4. Notes first, then rhythm.
        a.beginBuild(); let mine = [62, 65, 69, 67]; for p in mine { a.down(p, 0.8); await wait(0.03); a.up(p); await wait(0.11) }; check(a.typed == mine.map { [$0] }, "notes go in without timing")
        a.beginTap(); let want = [0.0, 0.75, 1.5, 3.0]; for b in want { await press(a, 1000, at: b + 4) }; a.finishTap(); a.stop()
        let first = a.gridNotes.filter { $0.time < 4 }; check(first.map(\.pitch) == mine && zip(first.map(\.time), want).allSatisfy { abs($0 - $1) < 0.03 }, "each tap places the next note", fmt(first.map(\.time)))

        // 5. Record over a loop several times and choose.
        a.trackID = a.song.tracks[0].id; a.addTrack(.instrument, preset: "Electric Piano"); a.record(); for (b, p) in [(1.0, 62), (3.0, 65), (6.0, 69)] { await press(a, p, at: b) }; await wait(3.6); for (b, p) in [(1.0, 74), (3.0, 77), (6.0, 81)] { await press(a, p, at: b) }; a.record()
        check(a.review?.passes.count == 2 && a.gridNotes.map(\.pitch) == [74, 77, 81], "the last time round is kept", "\(a.gridNotes.map(\.pitch))"); a.choosePass(0); check(a.gridNotes.map(\.pitch) == [62, 65, 69], "or an earlier one"); a.choosePass(nil); check(a.gridNotes.count == 6, "or all together"); a.review = nil; a.stop()

        // 6. Play drums with letters or pads.
        a.addTrack(.drums); check(MIDITarget.pad(36) == 36 && DrumKit.slots.contains { $0.0 == MIDITarget.pad(60) }, "any key reaches a pad"); a.record(); for (b, p) in [(0.0, 36), (2.0, 38), (4.0, 36)] { await press(a, p, at: b) }; a.stop(); check(a.part?.lanes.count == 2, "pads record onto their own rows")
        let kick = a.part!.lanes.first { $0.steps[0].notes[0].pitch == 36 }!; a.editDrum(kick.id) { $0.toggle(step: 3) }; check(a.song.rhythm(a.part!.lanes.first { $0.id == kick.id }!.rhythm)!.hitIndex(atStep: 3) != nil, "click a step")

        // 7. Turn it into a song.
        let s0 = a.sectionID!; a.addSection(copying: true); check(a.song.arrangement.count == 2 && a.sectionID != s0 && a.section?.parts.isEmpty == false, "a second section starts from the first"); a.duplicateUse(); let t = a.song.tracks[0].id, u = a.useID!; a.toggle(t, in: u); check(a.section?.parts[t]?.muted == true && a.song.effective(a.song.arrangement[1])?.parts[t]?.muted == false, "leave a part out of one copy")
        a.setBars(8); check(a.section?.bars == 8 && (a.section?.chords.count ?? 0) == 8, "longer sections keep their chords going"); a.toggleLoop(); a.play(from: 0); await wait(0.4); check(!a.loopSection && a.engine.beat() > 0.5, "play the whole song"); a.stop()

        // 8. A controller plugged in while the app is running, pedal included.
        var client = MIDIClientRef(), src = MIDIEndpointRef(); MIDIClientCreateWithBlock("Self-test" as CFString, &client, nil); MIDISourceCreateWithProtocol(client, "Test Keys" as CFString, ._1_0, &src); await wait(0.8); check(a.midiDevices.contains("Test Keys"), "a controller works when plugged in")
        func midi(_ w: UInt32) { var l = MIDIEventList(); let p = MIDIEventListInit(&l, ._1_0); _ = MIDIEventListAdd(&l, 1024, p, 0, 1, [w]); MIDIReceivedEventList(src, &l) }
        a.loopSection = true; a.addTrack(.instrument, preset: "Grand Piano"); a.record(); await wait(0.1); midi(0x20B0407F); midi(0x20903064); await wait(0.1); midi(0x20803000); await wait(0.5); midi(0x20B04000); await wait(0.1); a.stop()
        check((a.gridNotes.first?.held ?? 0) > 1.4, "the pedal lengthens what's written", fmt(a.gridNotes.compactMap(\.held))); a.learn = "macro.0"; midi(0x20B02A40); await wait(0.15); midi(0x20B02A00); await wait(0.15); check(a.track?.sound?.macros[0] == 0, "a MIDI knob moves a control"); a.controllers[42] = nil; UserDefaults.standard.removeObject(forKey: "controllers"); MIDIEndpointDispose(src)

        // 9. Versions, and coming back tomorrow.
        a.saveVersion("one"); let one = a.song; a.edit { $0.tempo = 90 }; a.startCompare(a.history.log.first { $0.message == "one" }!); await wait(0.3); check(a.hearingOther && a.engine.currentPlan()?.tempo.tempo(0) == 200, "compare two versions"); a.bring(SongDiff.changes(from: a.song, to: one).first { $0.what == "Tempo" }!); a.endCompare(); check(a.song.tempo == 200, "bring one change over")
        let wav = AppModel.home.appendingPathComponent("tone.wav"); try? AudioFiles.write([(0..<96000).map { i in sin(Float(i) * 0.03) * 0.5 * exp(-Float(i % 24000) / 5000) }], to: wav); a.importAudio(wav); check(a.part?.clips.count == 1, "import audio"); a.sampler(a.song.files[0], chop: true); check(a.track?.sound?.sampler?.slices.count == 4, "chop audio into an instrument")
        a.rename("My Song"); check(a.song.name == "My Song" && a.store!.url.lastPathComponent == "My Song.composr" && FileManager.default.fileExists(atPath: a.store!.url.path), "rename the song"); a.saveNow(); let s = a.song, url = a.store!.url; a.create(blank); a.open(url); check(a.song == s, "reopening brings everything back"); check(a.engine.renderer.overloads.load(ordering: .relaxed) == 0, "no audio dropouts", String(format: "peak load %.0f%%", a.engine.renderer.load.value * 100))
        for d in [url, a.store!.url, wav] where d.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: d) }
        print(failures == 0 ? "all passed" : "\(failures) failed"); fflush(stdout); exit(failures == 0 ? 0 : 1)
    }

    /// Plays quiet clicks, records them back and measures how well they line up. Needs microphone access.
    static func microphone(_ a: AppModel) async {
        print("microphone test"); fflush(stdout)
        guard await AVCaptureDevice.requestAccess(for: .audio) else { print("no permission given"); exit(2) }
        a.create(Starter.all[0]); let one = await a.measureDelay(); check(one != nil, "the delay can be measured", one.map { String(format: "%.1f ms", $0) } ?? ""); let left = await a.measureDelay(checking: true); check(left.map { abs($0) < 1 } == true, "a corrected recording lines up", left.map { String(format: "%.1f ms off", $0) } ?? "not heard")
        a.addTrack(.audio); a.edit { $0.tempo = 200 }; a.countIn = false; a.record(); await wait(0.5); check(a.recording == .audio && a.openEnded, "a first vocal is open-ended"); await wait(2.6); a.stop(); await wait(0.3); check(a.part?.clips.count == 1 && (a.section?.bars ?? 0) >= 2, "and sets the section's length", "\(a.section?.bars ?? 0) bars"); a.stop()
        a.editPart { p, _ in p.clips = [] }; a.addTrack(.drums); a.stepIdea(1); a.trackID = a.song.tracks.first { $0.kind == .audio }!.id; a.record(); await wait(Double(a.section!.bars) * 1.2 * 2.6); a.stop(); check((a.part?.clips.first?.takes.count ?? 0) >= 2, "over a loop, each time round is a take", "\(a.part?.clips.first?.takes.count ?? 0)")
        let u = a.store!.url; if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }; print(failures == 0 ? "all passed" : "\(failures) failed"); fflush(stdout); exit(0)
    }

    /// Drives the grid with real mouse events: every gesture, on its own part.
    static func hands(_ a: AppModel) async {
        print("gestures"); a.create(Starter.all.first { $0.name == "Pop" }!)
        a.addTrack(.instrument, preset: "Grand Piano"); await wait(0.4); guard let g = a.grid, let w = g.window else { check(false, "the grid is on screen"); return }
        var n = 0
        func ev(_ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1, _ m: NSEvent.ModifierFlags = []) -> NSEvent { n += 1; return NSEvent.mouseEvent(with: t, location: g.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: n, clickCount: clicks, pressure: 1)! }
        func at(_ beat: Double, _ pitch: Int) -> CGPoint { CGPoint(x: beat * g.beatW, y: (CGFloat(g.state.rows.firstIndex(of: pitch)!) + 0.5) * g.rowH) }
        func click(_ p: CGPoint, _ m: NSEvent.ModifierFlags = []) async { g.mouseDown(with: ev(.leftMouseDown, p, 1, m)); g.mouseUp(with: ev(.leftMouseUp, p, 1, m)); await wait(0.05) }
        func double(_ p: CGPoint) async { await click(p); g.mouseDown(with: ev(.leftMouseDown, p, 2)); g.mouseUp(with: ev(.leftMouseUp, p, 2)); await wait(0.05) }
        func drag(_ p: CGPoint, _ q: CGPoint, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1) async { g.mouseDown(with: ev(.leftMouseDown, p, clicks, m)); for i in 1...8 { g.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * CGFloat(i) / 8, y: p.y + (q.y - p.y) * CGFloat(i) / 8), 1, m)) }; g.mouseUp(with: ev(.leftMouseUp, q, 1, m)); await wait(0.05) }
        func all() -> [String] { a.solidNotes.map { "\($0.pitch)@\(String(format: "%g", $0.time))x\(String(format: "%g", (($0.length ?? 0) * 1000).rounded() / 1000))" } }
        let k = a.song.key, p0 = (60...71).first { k.contains($0) }!, p1 = k.moveInScale(p0, by: 2), p2 = k.moveInScale(p0, by: 1)
        a.newLength = 1; await click(at(1.1, p0)); check(a.gridNotes.isEmpty, "a click on nothing adds nothing")
        await double(at(1.1, p0)); check(all() == ["\(p0)@1x1"], "a double-click adds a note", "\(all())")
        if let host = g.enclosingScrollView?.superview, let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: r); let q = host.convert(at(1.7, p0), from: g), k = CGFloat(r.pixelsWide) / host.bounds.width, on = r.colorAt(x: Int(q.x * k), y: Int(q.y * k))?.usingColorSpace(.sRGB), off = r.colorAt(x: Int(host.convert(at(6.6, p0), from: g).x * k), y: Int(q.y * k))?.usingColorSpace(.sRGB)
            check((on?.saturationComponent ?? 0) > (off?.saturationComponent ?? 1) + 0.15, "the note is drawn", String(format: "%.2f against %.2f", on?.saturationComponent ?? -1, off?.saturationComponent ?? -1))
        }
        await click(at(8, p1)); await drag(at(2.1, p1), at(4.95, p1), clicks: 2); check(all() == ["\(p0)@1x1", "\(p1)@2x3"], "holding the second click draws its length", "\(all())")
        await click(at(8, p1)); await drag(at(1.5, p0), at(2.6, p0)); check(all().contains("\(p0)@2x1"), "drag moves it, and the other note keeps its length", "\(all())")
        await click(at(8, p1)); await drag(at(2.95, p0), CGPoint(x: at(3.95, p0).x, y: at(3.95, p0).y + g.rowH * 0.5)); check(all().contains("\(p0)@2x2"), "pull the end to lengthen", "\(all())")
        await click(at(8, p1)); await drag(CGPoint(x: at(2.5, p0).x, y: at(2.5, p0).y), CGPoint(x: at(3.5, p0).x, y: at(3.5, p0).y + g.rowH * 0.55)); check(all().contains("\(p0)@3x2"), "a slightly crooked drag stays on its row", "\(all())")
        await click(at(8, p1)); await drag(at(3.5, p0), at(3.5, p2)); check(all().contains("\(p2)@3x2"), "drag up changes the pitch", "\(all())")
        await click(at(8, p1)); await drag(at(3.5, p2), at(7.5, p2), [.option]); check(a.gridNotes.count == 3 && all().contains("\(p2)@7x2"), "Option-drag copies", "\(all())"); a.undo(); check(a.gridNotes.count == 2, "one drag is one undo")
        await drag(CGPoint(x: at(1.2, p1).x, y: at(0, p1).y - g.rowH), CGPoint(x: at(6, p0).x, y: at(6, p0).y + g.rowH)); check(a.picked.count == 2, "a drag over nothing selects", "\(a.picked.count)")
        a.copyPicked(); a.pasteNotes(); check(a.gridNotes.count == 4 && a.picked.count == 2, "copy and paste", "\(all())"); a.deletePicked(); check(a.gridNotes.count == 2, "delete the selection")
        await click(at(2.3, p1)); check(a.picked.count == 1, "click selects one"); await click(at(3.8, p2), [.shift]); check(a.picked.count == 2, "Shift-click adds to it"); await click(at(14, p0)); check(a.picked.isEmpty && a.gridNotes.count == 2, "a click on nothing lets go")
        await double(at(2.5, p1)); check(a.gridNotes.count == 1, "a double-click deletes a note", "\(all())"); g.mouseMoved(with: ev(.mouseMoved, at(3.8, p2))); _ = g.beginErase(); g.endErase(); check(a.gridNotes.isEmpty, "Delete takes the note under the pointer"); a.undo(); check(a.gridNotes.count == 1, "and undo brings it back")
        let top = g.visibleRect.minY; g.mouseDown(with: ev(.leftMouseDown, at(8, p1))); let low = CGPoint(x: at(9, p1).x, y: g.visibleRect.maxY + 40), e = ev(.leftMouseDragged, low); g.mouseDragged(with: e); await wait(0.5); let moved = g.visibleRect.minY - top; g.mouseUp(with: ev(.leftMouseUp, low)); check(moved > 20 && moved < 260, "holding a drag past the edge scrolls gently", String(format: "%.0f points in half a second", moved)); g.center()
        let b = g.beatW, x = at(4, p2); g.zoom(2.5, 1, at: x); let y = g.visibleRect.origin; check(g.beatW > b * 2, "pinch zooms in", "\(g.beatW)"); check(abs((4 * g.beatW - y.x) - x.x) < 2 || y.x == 0, "around the fingers"); g.zoomToFit(); check(abs(g.beatW - b) < 0.5, "and fits again")
        if let m = g.menu(for: ev(.rightMouseDown, at(3.5, p2))) { check(m.items.first?.title == "Delete" && a.picked.count == 1, "a two-finger click offers Delete first"); m.items.first.map { _ = $0.target?.perform($0.action) }; check(a.gridNotes.isEmpty, "and it deletes") } else { check(false, "the grid has a menu") }
        if a.song.arrangement.count > 1 { a.select(use: a.song.arrangement[0].id); a.skipAhead(); check(a.useID == a.song.arrangement[1].id, "next goes to the next section"); a.play(from: 0); await wait(0.1); a.skipBack(); check(a.useID == a.song.arrangement[0].id && a.playing, "previous goes back one while playing"); await wait(0.9); a.stop(); await wait(0.1); let was = a.engine.beat(); a.skipBack(); await wait(0.15); check(a.playing && a.engine.beat() < 0.6, "previous while paused starts from the top", String(format: "from %.2f to %.2f", was, a.engine.beat())); a.stop() }
        await others(a)
        let u = a.store!.url; a.saveNow(); if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }; print(failures == 0 ? "all passed" : "\(failures) failed"); fflush(stdout); exit(0)
    }

    /// The same for drums, automation, takes and tuning.
    static func others(_ a: AppModel) async {
        var n = 1000
        func ev(_ g: NSView, _ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int, _ m: NSEvent.ModifierFlags) -> NSEvent { n += 1; return NSEvent.mouseEvent(with: t, location: g.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: g.window!.windowNumber, context: nil, eventNumber: n, clickCount: clicks, pressure: 1)! }
        func click(_ g: NSView, _ p: CGPoint, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1) async { g.mouseDown(with: ev(g, .leftMouseDown, p, clicks, m)); g.mouseUp(with: ev(g, .leftMouseUp, p, clicks, m)); await wait(0.06) }
        func double(_ g: NSView, _ p: CGPoint) async { await click(g, p); await click(g, p, clicks: 2) }
        func drag(_ g: NSView, _ p: CGPoint, _ q: CGPoint, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1, steps: Int = 10) async { g.mouseDown(with: ev(g, .leftMouseDown, p, clicks, m)); for i in 1...steps { let t = CGFloat(i) / CGFloat(steps); g.mouseDragged(with: ev(g, .leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t), 1, m)) }; g.mouseUp(with: ev(g, .leftMouseUp, q, 1, m)); await wait(0.06) }
        func shows(_ g: NSView, _ what: String) { guard let v = g.enclosingScrollView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { check(false, what); return }; v.cacheDisplay(in: v.bounds, to: r); var k = 0; for x in stride(from: 4, to: r.pixelsWide, by: 9) { for y in stride(from: 4, to: r.pixelsHigh, by: 9) { if (r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.saturationComponent ?? 0) > 0.3 { k += 1 } } }; check(k > 8, what, "\(k) coloured spots") }

        // Drums
        a.tab = .notes; a.addTrack(.drums); await wait(0.2); a.addDrum(36, "Kick"); a.addDrum(42, "Closed hat"); await wait(0.4)
        if let g = a.surface as? DrumCanvas {
            func at(_ r: Int, _ k: Double, _ up: CGFloat = 0.5) -> CGPoint { CGPoint(x: (k + 0.5) * 0.25 * g.beatW, y: (CGFloat(r) + 0) * (g.s.height + DrumEditor.gap) + g.s.height * up) }
            func steps(_ r: Int) -> [Int] { g.s.rows[r].rhythm.hits.map { Int(($0.time * 4).rounded()) } }
            await click(g, at(0, 0)); check(steps(0) == [0], "drums: a click adds a hit"); await drag(g, at(1, 0), at(1, 7), steps: 3); check(steps(1) == Array(0...7), "drums: a quick stroke skips nothing", "\(steps(1))"); shows(g, "drums: hits are drawn")
            await drag(g, at(0, 0), at(0, 4)); check(steps(0) == [4], "drums: drag moves a hit", "\(steps(0))"); await drag(g, at(0, 4), at(0, 10), [.option]); check(steps(0) == [4, 10], "drums: Option-drag copies it", "\(steps(0))")
            let v = g.s.rows[0].rhythm.hits[0].velocity; await drag(g, at(0, 4, 0.8), at(0, 4, 0.3)); check(steps(0) == [4, 10] && g.s.rows[0].rhythm.hits[0].velocity > v, "drums: drag up is stronger", String(format: "%.2f to %.2f", v, g.s.rows[0].rhythm.hits[0].velocity))
            g.mouseDown(with: ev(g, .leftMouseDown, at(0, 4, 0.9), 1, [])); g.mouseDragged(with: ev(g, .leftMouseDragged, CGPoint(x: at(0, 4).x + 6, y: at(0, 4, 0.9).y + 2), 1, [])); g.mouseUp(with: ev(g, .leftMouseUp, at(0, 4, 0.9), 1, [])); await wait(0.06); check(steps(0) == [10] && steps(1).count == 8, "drums: a wobbly click takes only that hit", "\(steps(0))")
            g.mouseMoved(with: ev(g, .mouseMoved, at(1, 3), 0, [])); _ = g.beginErase(); g.mouseMoved(with: ev(g, .mouseMoved, at(1, 4), 0, [])); g.endErase(); await wait(0.06); check(steps(1) == [0, 1, 2, 5, 6, 7], "drums: hold Delete and sweep", "\(steps(1))"); a.undo(); await wait(0.06); check(steps(1).count == 8, "drums: one sweep is one undo")
        } else { check(false, "the drum grid is on screen") }

        // Automation
        a.tab = .automation; await wait(0.4)
        if let g = a.surface as? CurveCanvas {
            func at(_ b: Double, _ v: Double) -> CGPoint { CGPoint(x: b * g.beatW, y: 9 + (1 - v) * (g.bounds.height - 18)) }
            func pts() -> [String] { g.s.points.map { String(format: "%g:%.2f", $0.beat, $0.value) } }
            await click(g, at(2, 0.5)); check(pts().isEmpty, "automation: a click on nothing adds nothing"); await double(g, at(2, 0.5)); await double(g, at(6, 0.8)); check(pts() == ["2:0.50", "6:0.80"], "automation: double-click adds", "\(pts())"); shows(g, "automation: the line is drawn")
            await click(g, at(2, 0.5)); check(pts().count == 2 && g.picked == [0], "automation: a click selects, and deletes nothing"); await drag(g, at(2, 0.5), at(3, 0.3)); check(pts() == ["3:0.30", "6:0.80"], "automation: drag a point", "\(pts())")
            let mid = AutomationLane(target: "", points: g.s.points).value(at: 4.5)!; await drag(g, at(4.5, mid), at(4.5, mid + 0.1)); check(pts() == ["3:0.40", "6:0.90"], "automation: drag the line, both ends follow", "\(pts())")
            await drag(g, at(8, 0.05), at(1, 0.98)); check(g.picked.count == 2, "automation: a box selects"); check(g.dropSelection() && g.s.points.isEmpty, "automation: Delete clears the selection"); a.undo(); await wait(0.06); check(pts().count == 2, "automation: and it comes back")
            await click(g, at(9, 0.1)); g.mouseDown(with: ev(g, .leftMouseDown, at(8, 0.2), 2, [])); for i in 1...60 { let t = Double(i) / 60; g.mouseDragged(with: ev(g, .leftMouseDragged, at(8 + 6 * t, 0.2 + 0.6 * sin(t * .pi)), 1, [])) }; g.mouseUp(with: ev(g, .leftMouseUp, at(14, 0.2), 1, [])); await wait(0.06)
            let c = AutomationLane(target: "", points: g.s.points), off = stride(from: 8.3, to: 13.7, by: 0.2).map { abs(c.value(at: $0)! - (0.2 + 0.6 * sin(($0 - 8) / 6 * .pi))) }.max()!; check(off < 0.04 && g.s.points.count < 26, "automation: a drawn curve is kept, simply", String(format: "%d points, %.3f off", g.s.points.count, off))
            await double(g, at(3, 0.4)); check(!g.s.points.contains { $0.beat == 3 }, "automation: double-click deletes a point")
        } else { check(false, "automation is on screen") }
        a.tab = .notes

        // Takes: two notes sung into one file, used as two takes.
        a.addTrack(.audio); var ph = 0.0; let vox = (0..<(48000 * 12)).map { i -> Float in let t = Double(i) / 48000, f = t - t.rounded(.down); ph += 440 * pow(2, ((Int(t) % 2 == 0 ? 60.3 : 64.3) - 69) / 12) / 48000 * 2 * .pi; return Float((sin(ph) + 0.4 * sin(2 * ph)) * 0.3 * min(1, f * 14) * max(0, min(1, (0.9 - f) * 14))) }
        let wav = AppModel.home.appendingPathComponent("hands.wav"); try? AudioFiles.write([vox], to: wav); a.importAudio(wav); a.editPart { p, _ in p.clips[0].start = 1; p.clips[0].length = 8 }; await wait(0.8)
        if let g = a.surface as? ClipCanvas, let c0 = a.part?.clips.first {
            func x(_ b: Double) -> CGFloat { b * g.beatW }; func c() -> AudioClip { a.part!.clips[0] }; let y: CGFloat = 80
            shows(g, "takes: the sound is drawn"); await drag(g, CGPoint(x: x(4), y: 10), CGPoint(x: x(6), y: 10)); check(c().start == 3 && c().length == 8, "takes: drag the bar to move", "\(c().start)"); a.undo()
            await wait(0.06); await drag(g, CGPoint(x: x(1) + 3, y: 10), CGPoint(x: x(3) + 3, y: 10)); check(c().start == 3 && c().length == 6 && abs(c().takes[0].offset - 2 * 60 / c0.tempo) < 0.001, "takes: trim the start, the sound stays put", String(format: "%.2f", c().takes[0].offset)); a.undo()
            await wait(0.06); await drag(g, CGPoint(x: x(9) - 3, y: 10), CGPoint(x: x(7) - 3, y: 10)); check(c().length == 6, "takes: trim the end"); a.undo()
            await wait(0.06); await drag(g, CGPoint(x: x(3), y: y + 40), CGPoint(x: x(5), y: y + 40)); check(g.range == 2...4, "takes: drag across selects a stretch", "\(String(describing: g.range))"); check(g.dropSelection() && a.part?.clips.count == 2 && a.part?.clips.map(\.start) == [1, 5], "takes: Delete cuts it out", "\(a.part?.clips.map(\.start) ?? [])"); a.undo()
            await wait(0.06); g.mouseMoved(with: ev(g, .mouseMoved, CGPoint(x: x(1) + 20, y: 40), 0, [])); await drag(g, CGPoint(x: x(1) + 11, y: 36), CGPoint(x: x(2) + 11, y: 36)); check(abs(c().fadeIn - 60 / c0.tempo) < 0.05, "takes: drag the corner to fade in", String(format: "%.2f s", c().fadeIn)); a.undo()
            a.editPart { p, _ in var q = p.clips[0]; q.takes = [Take(name: "Take 1", file: q.takes[0].file, offset: 0), Take(name: "Take 2", file: q.takes[0].file, offset: 1)]; q.comp = [CompSpan(start: 0, take: q.takes[0].id)]; p.clips[0] = q }; await wait(0.2)
            let h = (g.view.height - 27) / 2; await drag(g, CGPoint(x: x(4), y: 27 + h * 1.5), CGPoint(x: x(6), y: 27 + h * 1.5)); check(c().comp.map(\.start) == [0, 3, 5], "takes: drag across a take to use it there", "\(c().comp.map(\.start))")
            await drag(g, CGPoint(x: x(4), y: 27 + h * 0.5), CGPoint(x: x(3), y: 27 + h * 0.5)); check(c().comp.map(\.start) == [0, 2, 5], "takes: drag the join between takes", "\(c().comp.map(\.start))")
            _ = g.dropSelection(); check(a.part?.clips.count == 1, "takes: Delete never drops a recording you didn't select")
        } else { check(false, "the takes are on screen") }

        // Tuning
        a.tuning = true; await wait(1.6)
        if let g = a.surface as? TuneCanvas, g.s.notes.count > 3 {
            func mid(_ i: Int) -> CGPoint { let n = g.s.notes[i], k = g.s.clip.tempo / 60, hi = (g.s.notes.map(\.pitch) + g.s.goals).max()!, _ = hi; for y in stride(from: CGFloat(2), to: g.bounds.height, by: 3) { let p = CGPoint(x: (g.s.clip.start + (n.start + n.end) / 2 * k) * g.beatW, y: y); if g.find(p) == i { return CGPoint(x: p.x, y: y + 6) } }; return .zero }
            shows(g, "tuning: the notes are drawn"); let was = g.s.goals[1], p = mid(1), rh = max(18, g.view.height / 12); await drag(g, p, CGPoint(x: p.x, y: p.y - rh * 2)); await wait(0.1); check(abs(g.s.goals[1] - (was + 2).rounded()) < 1.01 && g.s.goals[1] == g.s.goals[1].rounded() && a.part?.clips[0].tuning.on == true, "tuning: drag a note up", String(format: "%.1f to %.1f", was, g.s.goals[1]))
            await double(g, mid(1)); await wait(0.1); check(a.part?.clips[0].tuning.edits.isEmpty == true, "tuning: double-click puts it back")
        } else { check(false, "the sung notes are on screen") }
        a.tuning = false; try? FileManager.default.removeItem(at: wav)

        // A first take that begins two bars late.
        let was = a.store!.url; a.saveNow(); a.create(Starter.all[0]); if was.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: was) }
        a.addTrack(.instrument, preset: "Grand Piano"); a.edit { $0.tempo = 240 }; a.countIn = false; a.record(); while a.engine.beat() < 8.4 { await wait(0.01) }
        for p in [60, 64, 67, 72] { a.down(p, 0.8, host: HostTime.now); await wait(0.2); a.up(p, host: HostTime.now); await wait(0.05) }; a.stop(); await wait(0.2)
        check(a.gridNotes.count == 4 && (a.gridNotes.first?.time ?? 9) < 1 && (a.section?.bars ?? 9) <= 2, "recording: bars spent getting ready aren't kept", String(format: "starts at %.2f, %d bars", a.gridNotes.first?.time ?? -1, a.section?.bars ?? 0))
    }

    /// How quickly the busiest songs answer while you drag, playing at the same time.
    static func speed(_ a: AppModel) async {
        var worst = 0.0
        for st in Starter.all where ["Drum & bass", "Trap", "Cinematic", "Rock"].contains(st.name) {
            a.create(st); guard let t = a.song.tracks.filter({ $0.kind == .instrument }).max(by: { x, y in a.trackID = x.id; let n = a.gridNotes.count; a.trackID = y.id; return n < a.gridNotes.count }) else { continue }
            a.trackID = t.id; a.play(from: 0); await wait(0.8); guard let g = a.grid, let w = g.window, let n = a.gridNotes.first, let i = g.state.rows.firstIndex(of: n.pitch) else { check(false, "\(st.name) has a grid"); continue }
            func ev(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: g.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            let p = CGPoint(x: (n.time + 0.1) * g.beatW, y: (CGFloat(i) + 0.5) * g.rowH); g.mouseDown(with: ev(.leftMouseDown, p)); var ms: [Double] = []
            for k in 1...40 { let t0 = CACurrentMediaTime(); g.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: p.x + CGFloat(k % 8) * 0.25 * g.beatW + 6, y: p.y + CGFloat(k % 5) * g.rowH))); w.displayIfNeeded(); await Task.yield(); RunLoop.main.run(mode: .default, before: Date()); ms.append((CACurrentMediaTime() - t0) * 1000); await wait(0.012) }
            g.mouseUp(with: ev(.leftMouseUp, p)); a.stop(); let q = ms.sorted(); worst = max(worst, q[36]); print(String(format: "%@, %d notes: %.1f ms typical, %.1f ms at worst", st.name, a.gridNotes.count, q[20], q[36])); let u = a.store!.url; a.saveNow(); if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }
        }
        a.create(Starter.all.first { $0.name == "Pop" }!); a.trackID = a.song.tracks.first { $0.kind == .drums }!.id; var slow = 0.0
        for k in Library.presets.filter(\.isDrums).prefix(8) { let t0 = CACurrentMediaTime(); a.choose(k); let main = (CACurrentMediaTime() - t0) * 1000; a.engine.flush(); let all = (CACurrentMediaTime() - t0) * 1000; slow = max(slow, all); print(String(format: "%@: %.0f ms, %.0f of them blocking", k.name, all, main)) }
        check(slow < 400, "a new kit is ready at once", String(format: "%.0f ms", slow)); let u = a.store!.url; a.saveNow(); if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }
        check(worst < 16.7, "every step of a drag fits in one frame", String(format: "%.1f ms", worst)); print(failures == 0 ? "all passed" : "\(failures) failed"); fflush(stdout); exit(0)
    }

    /// Photographs every screen, in light and dark.
    static func shots(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("shots"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let only = ProcessInfo.processInfo.environment["COMPOSR_LOOK"]
        for dark in [true, false] where only == nil || (only == "dark") == dark {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            func shot(_ n: String, _ w: NSWindow? = nil) async {
                await wait(0.45); guard let w = w ?? NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }), let v = w.contentView?.superview ?? w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("no window for \(n)"); return }
                v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent((dark ? "dark-" : "light-") + n + ".png")); print("shot", n); fflush(stdout)
            }
            a.showStart = true; await wait(0.4); await shot("1-start"); a.create(Starter.all.first { $0.name == "Neo-soul" }!); await shot("2-beat"); a.trackID = a.song.tracks.first { $0.name == "EP" }!.id; await shot("3-notes")
            a.inspecting = true; a.side = .part; await shot("4-part"); a.side = .sound; await shot("5-sound"); a.side = .effects; a.trackID = Song.masterID; await shot("6-effects"); a.inspecting = false; a.trackID = a.song.tracks[0].id; a.screen = .mix; await shot("7-mixer"); a.screen = .song; a.trackID = a.song.tracks[1].id; a.tab = .automation; await shot("8-automation"); a.tab = .notes; a.keysOpen = true; await shot("9-keys"); a.keysOpen = false
            a.exporting = true; await wait(0.8); if let s = NSApp.windows.first(where: { $0.attachedSheet != nil })?.attachedSheet { await shot("10-export", s) }; a.exporting = false; await wait(0.6); a.saveVersion("Before"); a.edit { $0.tempo = 95 }; a.versions = true; a.startCompare(a.history.log.last!); await wait(0.8); if let s = NSApp.windows.first(where: { $0.attachedSheet != nil })?.attachedSheet { await shot("11-versions", s) }; a.versions = false; a.endCompare(); await wait(0.5)
            a.create(Starter.all[0]); await shot("12-empty"); a.addTrack(.instrument, preset: "Grand Piano"); await shot("13-piano"); a.addTrack(.audio); await shot("14-voice")
            // A made-up vocal: a few slightly sharp notes with vibrato.
            var ph = 0.0; let tune = [60.3, 63.2, 67.25, 65.3, 63.2, 60.3, 58.35, 60.2], vox = (0..<(48000 * 8)).map { i -> Float in let t = Double(i) / 48000, k = Int(t), f = t - Double(k), m = tune[k] + 0.25 * sin(t * 33) * min(1, f * 3); ph += 440 * pow(2, (m - 69) / 12) / 48000 * 2 * .pi; return Float((sin(ph) + 0.5 * sin(2 * ph) + 0.3 * sin(3 * ph)) * 0.22 * min(1, f * 12) * min(1, (0.93 - f) * 14).clamped0) }
            let wav = AppModel.home.appendingPathComponent("vox.wav"); try? AudioFiles.write([vox], to: wav); a.importAudio(wav)
            a.editPart { p, _ in guard var c = p.clips.first, let t = c.takes.first else { return }; c.takes = [Take(name: "Take 1", file: t.file, offset: 0), Take(name: "Take 2", file: t.file, offset: 0.4), Take(name: "Take 3", file: t.file, offset: 0.8)]; c.comp = [CompSpan(start: 0, take: c.takes[0].id), CompSpan(start: 5, take: c.takes[2].id), CompSpan(start: 9, take: c.takes[1].id)]; p.clips[0] = c }
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) { let f = w.frame, id = a.trackID; w.setContentSize(NSSize(width: 860, height: 560)); await shot("17-small-voice"); a.trackID = a.song.tracks[0].id; a.inspecting = true; await shot("18-small-piano"); a.inspecting = false; a.trackID = id; w.setFrame(f, display: true) }
            // Assistants: ideas on offer, a change just made, the panel, and the settings pages.
            do { let t = a.trackID; a.create(Starter.all.first { $0.name == "Trap" }!, named: "Night Drive"); a.trackID = a.song.parts[0].id
                _ = await a.assistant.handle("change", ["why": "Added an open hat before the snare", "do": [["op": "drums", "track": "Drums", "lines": ["Open hat": "......x........."]]]], "Claude"); await shot("19-changed")
                _ = await a.assistant.handle("suggest", ["title": "Hi-hats for the verse", "options": [["name": "Triplet rolls", "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "x.x.x.3.x.x.x.6."]]]], ["name": "Laid back", "do": [["op": "feel", "track": "Drums", "feel": "Laid back"]]], ["name": "Half as many", "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "x...x...x...x.3."]]]]]], "Claude")
                a.assistant.tryOut(0); a.stop(); await shot("20-ideas")
                func page(_ n: String, _ w: CGFloat, _ h: CGFloat, _ v: some View) async { let x = NSWindow(contentRect: NSRect(x: -3000, y: 0, width: w, height: h), styleMask: [.titled], backing: .buffered, defer: false); x.isReleasedWhenClosed = false; x.contentView = NSHostingView(rootView: v.environment(a).background(Look.desk)); x.orderFrontRegardless(); await shot(n, x); x.close() }
                await page("21-panel", 360, 520, AssistantPanel()); await page("22-ai-settings", 540, 560, AssistantSettings()); await page("23-help", 560, 700, HelpView()); await page("24-tempo", 320, 440, SongSettings()); a.assistant.dismiss()
                if let u = a.recents.first(where: { $0.lastPathComponent.hasPrefix("Untitled") }) { a.open(u); if let t, a.song.track(t) != nil { a.trackID = t } } }
            await shot("15-takes"); a.tuning = true; a.inspecting = true; a.side = .part; a.editPart { p, _ in p.clips[0].tuning.on = true }; await wait(1.5); await shot("16-tuning"); a.tuning = false; a.inspecting = false; a.showStart = true; await wait(0.4); await shot("25-start-songs")
        }
        exit(0)
    }
}

private extension Double { var clamped0: Double { Swift.max(0, self) } }
