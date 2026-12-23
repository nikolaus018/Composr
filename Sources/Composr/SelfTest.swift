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
        let u = a.store!.url; a.saveNow(); if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }; print(failures == 0 ? "all passed" : "\(failures) failed"); fflush(stdout); exit(0)
    }

    /// Photographs every screen, in light and dark.
    static func shots(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("shots"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [true, false] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            func shot(_ n: String, _ w: NSWindow? = nil) async {
                await wait(0.8); guard let w = w ?? NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }), let v = w.contentView?.superview ?? w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("no window for \(n)"); return }
                v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent((dark ? "dark-" : "light-") + n + ".png")); print("shot", n); fflush(stdout)
            }
            a.showStart = true; await shot("1-start"); a.create(Starter.all.first { $0.name == "Neo-soul" }!); await shot("2-beat"); a.trackID = a.song.tracks.first { $0.name == "EP" }!.id; await shot("3-notes")
            a.inspecting = true; a.side = .part; await shot("4-part"); a.side = .sound; await shot("5-sound"); a.side = .effects; a.trackID = Song.masterID; await shot("6-effects"); a.inspecting = false; a.trackID = a.song.tracks[0].id; a.screen = .mix; await shot("7-mixer"); a.screen = .song; a.trackID = a.song.tracks[1].id; a.tab = .automation; await shot("8-automation"); a.tab = .notes; a.keysOpen = true; await shot("9-keys"); a.keysOpen = false
            a.exporting = true; await wait(0.8); if let s = NSApp.windows.first(where: { $0.attachedSheet != nil })?.attachedSheet { await shot("10-export", s) }; a.exporting = false; await wait(0.6); a.saveVersion("Before"); a.edit { $0.tempo = 95 }; a.versions = true; a.startCompare(a.history.log.last!); await wait(0.8); if let s = NSApp.windows.first(where: { $0.attachedSheet != nil })?.attachedSheet { await shot("11-versions", s) }; a.versions = false; a.endCompare(); await wait(0.5)
            a.create(Starter.all[0]); await shot("12-empty"); a.addTrack(.instrument, preset: "Grand Piano"); await shot("13-piano"); a.addTrack(.audio); await shot("14-voice")
            // A made-up vocal: a few slightly sharp notes with vibrato.
            var ph = 0.0; let tune = [60.3, 63.2, 67.25, 65.3, 63.2, 60.3, 58.35, 60.2], vox = (0..<(48000 * 8)).map { i -> Float in let t = Double(i) / 48000, k = Int(t), f = t - Double(k), m = tune[k] + 0.25 * sin(t * 33) * min(1, f * 3); ph += 440 * pow(2, (m - 69) / 12) / 48000 * 2 * .pi; return Float((sin(ph) + 0.5 * sin(2 * ph) + 0.3 * sin(3 * ph)) * 0.22 * min(1, f * 12) * min(1, (0.93 - f) * 14).clamped0) }
            let wav = AppModel.home.appendingPathComponent("vox.wav"); try? AudioFiles.write([vox], to: wav); a.importAudio(wav)
            a.editPart { p, _ in guard var c = p.clips.first, let t = c.takes.first else { return }; c.takes = [Take(name: "Take 1", file: t.file, offset: 0), Take(name: "Take 2", file: t.file, offset: 0.4), Take(name: "Take 3", file: t.file, offset: 0.8)]; c.comp = [CompSpan(start: 0, take: c.takes[0].id), CompSpan(start: 5, take: c.takes[2].id), CompSpan(start: 9, take: c.takes[1].id)]; p.clips[0] = c }
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) { let f = w.frame, id = a.trackID; w.setContentSize(NSSize(width: 860, height: 560)); await shot("17-small-voice"); a.trackID = a.song.tracks[0].id; a.inspecting = true; await shot("18-small-piano"); a.inspecting = false; a.trackID = id; w.setFrame(f, display: true) }
            await shot("15-takes"); a.tuning = true; a.inspecting = true; a.side = .part; a.editPart { p, _ in p.clips[0].tuning.on = true }; await wait(1.5); await shot("16-tuning"); a.tuning = false; a.inspecting = false
        }
        exit(0)
    }
}

private extension Double { var clamped0: Double { Swift.max(0, self) } }
