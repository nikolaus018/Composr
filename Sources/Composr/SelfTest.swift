import AppKit
import AVFoundation
import CoreMIDI
import SwiftUI
import Synchronization
import ComposrCore
import ComposrEngine

/// Drives the running app the way a player would, against the live audio engine. Run with COMPOSR_SELFTEST=1.
@MainActor enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String, _ detail: String = "") { if !ok { failures += 1 }; print((ok ? "ok    " : "FAIL  ") + what + (detail.isEmpty ? "" : "  (\(detail))")); fflush(stdout) }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    /// Waits until a beat is heard, then presses a key for a moment, stamping it with the exact time.
    static func press(_ a: AppModel, _ pitch: Int, at beat: Double, hold: Double = 0.12, _ v: Double = 0.8) async {
        while true {
            let b = a.engine.beat(); if b >= beat && b < beat + 1.5 { break }; try? await Task.sleep(for: .milliseconds(1))
        }
        // Correct for however late this task woke up.
        let k = 60 / (a.section?.tempo ?? a.song.tempo), late = (a.engine.beat() - beat) * k, host = HostTime.host(HostTime.seconds(HostTime.now) - late)
        a.down(pitch, v, host: host); await wait(hold); a.up(pitch, host: HostTime.host(HostTime.seconds(host) + hold))
    }
    /// Photographs screens that need several steps to reach.
    static func shots(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("shots"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func shot(_ n: String, _ w: NSWindow? = nil) async {
            await wait(0.7); guard let w = w ?? NSApp.windows.first(where: { $0.title == "Composr" }), let v = w.contentView?.superview ?? w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("no window for \(n)"); return }
            v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(n + ".png")); print("shot", n); fflush(stdout)
        }
        a.create(Starter.all.first { $0.name == "Boom bap" }!); a.tab = .sound; await shot("drum-sound")
        a.trackID = a.song.tracks[2].id; a.tab = .automation; let L = a.sectionLength; a.editPart { p, _ in p.automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 0.2, curve: 0.5), AutomationPoint(L / 2, 0.8), AutomationPoint(L * 0.75, 0.8, hold: true), AutomationPoint(L, 0.3)])] }; await shot("automation")
        a.tab = .part; a.keysOpen = true; a.down(60, 0.8); a.down(64, 0.8); await shot("keyboard"); a.releaseAll(); a.keysOpen = false
        a.trackID = Song.masterID; a.tab = .effects; await shot("master-effects")
        a.saveVersion("Before the change"); a.edit { $0.tempo = 95; $0.tracks[1].volume = -10 }; a.screen = .versions; a.startCompare(a.history.log.first { $0.message == "Started" }!); await shot("compare"); a.endCompare()
        a.exporting = true; await wait(1); if let s = NSApp.windows.first(where: { $0.title == "Composr" })?.attachedSheet { await shot("export", s) } else { print("no export sheet") }; a.exporting = false; await wait(0.5)
        let h = NSHostingController(rootView: SettingsView().environment(a).preferredColorScheme(.dark)), w = NSWindow(contentViewController: h); w.orderBack(nil); await shot("settings", w)
        let u = a.store!.url; a.saveNow(); try? FileManager.default.removeItem(at: u); exit(0)
    }
    /// Plays quiet clicks through the speakers, records them back, and measures how well they line up. Needs microphone access.
    static func microphone(_ a: AppModel) async {
        print("microphone test"); fflush(stdout)
        let ok = await withTaskGroup(of: Bool.self) { g in g.addTask { await AVCaptureDevice.requestAccess(for: .audio) }; g.addTask { try? await Task.sleep(for: .seconds(45)); return false }; let r = await g.next()!; g.cancelAll(); return r }
        guard ok else { print("no permission given"); fflush(stdout); exit(2) }
        a.create(Starter.all[0])
        let one = await a.measureDelay(); print("      delay left over: " + a.lastLags.map { String(format: "%.2f", $0) }.joined(separator: " ") + " ms"); check(one != nil, "the delay can be measured")
        let left = await a.measureDelay(checking: true); check(left.map { abs($0) < 1 } == true, "a corrected recording lines up", left.map { String(format: "%.1f ms off", $0) } ?? "not heard")
        a.addTrack(.audio); a.editSection { $0.bars = 1 }; a.edit { $0.tempo = 200 }; a.countIn = false; a.record(); await wait(4); a.stop(); check((a.part?.clips.first?.takes.count ?? 0) >= 2, "each loop pass becomes a take", "\(a.part?.clips.first?.takes.count ?? 0)")
        let u = a.store!.url; if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }
        fflush(stdout); exit(0)
    }
    static func run(_ a: AppModel) async {
        print("self-test"); await wait(0.5)
        // Writing notes without timing
        a.create(Starter.all.first { $0.name == "Empty" }!); a.edit { $0.tempo = 120 }
        a.setChords(Progression.parse("Cm | Ab | Eb | Bb", barLength: 4)!)
        a.addTrack(.instrument); a.addLane(.written); a.beginNotes()
        for p in [60, 63, 67] { a.down(p, 0.8); await wait(0.03); a.up(p); await wait(0.15) }
        let h = HostTime.now; for (i, p) in [60, 65, 68].enumerated() { a.down(p, 0.8, host: HostTime.host(HostTime.seconds(h) + Double(i) * 0.02)) }; for p in [60, 65, 68] { a.up(p) }
        a.enterRest(); a.endEntry()
        check(a.lane?.steps.map { $0.notes.map(\.pitch) } == [[60], [63], [67], [60, 65, 68], []], "played notes become steps, chords stay together", NoteText.format(a.lane?.steps ?? []))
        check(a.lane?.steps[0].over == Chord.parse("Cm"), "notes remember their chord")
        let before = a.song; a.editLane { $0.articulation = Articulation(.short) }; a.undo(); check(a.song == before, "undo restores exactly"); a.redo(); check(a.lane?.articulation.style == .short, "redo"); a.undo()

        // Tapping a rhythm against the running loop
        let steps = a.lane!.steps; a.beginTap(); let want = [0.0, 0.75, 1.5, 2.5, 3.0]
        for b in want { await press(a, 1000, at: b + 4) }
        a.endEntry(); a.stop()
        let r = a.rhythm!
        check(a.lane?.steps == steps, "tapping leaves the notes alone")
        let hits = r.hits.map(\.time)
        check(r.length == 4 && hits.count == 5 && zip(hits, want).allSatisfy { abs($0 - $1) < 0.03 }, "taps land where they were tapped", hits.map { String(format: "%.3f", $0) }.joined(separator: " "))
        check(!a.playing, "tapping stops cleanly")

        // Swapping rhythms, sharing, variations
        let id = a.lane!.id; a.use(rhythm: RhythmLibrary.named("Tresillo", "Syncopated")!.make()); check(a.lane?.id == id && a.lane?.steps == steps && a.rhythm?.name == "Tresillo", "swap the rhythm under the same notes")
        a.duplicateUse(); a.onlyHere = true; a.editRhythm { $0.toggle(step: 1) }
        let first = a.song.arrangement[0], second = a.song.arrangement[1], t = a.trackID!
        check(a.song.effective(first)!.parts[t]!.lanes[1].rhythm != a.song.effective(second)!.parts[t]!.lanes[1].rhythm, "a change to one block stays in that block")
        a.onlyHere = false; a.editLane { $0.velocity = 0.5 }
        check(a.song.effective(a.song.arrangement[1])!.parts[t]!.lanes[1].velocity == 0.5 && !second.variation.isEmpty, "a change to the section reaches every block")
        a.resetUse(t); check(a.song.arrangement[1].variation.isEmpty, "a block can match its section again")

        // Recording a performance with both hands
        a.addTrack(.instrument, preset: "Grand Piano"); a.countIn = false; a.record(); check(a.recording == .notes && a.playing, "recording starts")
        async let left: () = { await press(a, 36, at: 1, hold: 0.4); await press(a, 43, at: 3, hold: 0.4) }()
        async let right: () = { for (b, p) in [(1.0, 72), (1.5, 75), (2.25, 79), (3.0, 77)] { await press(a, p, at: b, hold: 0.1) } }()
        _ = await (left, right); await wait(0.2); a.stop()
        let lanes = a.part?.lanes ?? []
        check(lanes.count == 2, "hands become separate lines", lanes.map(\.name).joined(separator: ", "))
        if let l = lanes.last, let rr = a.song.rhythm(l.rhythm) { check(l.steps.map { $0.notes.first?.pitch ?? 0 } == [72, 75, 79, 77] && zip(rr.hits.map(\.time), [1, 1.5, 2.25, 3]).allSatisfy { abs($0 - $1) < 0.03 }, "performance keeps notes and raw timing", rr.hits.map { String(format: "%.3f", $0.time) }.joined(separator: " ")) }
        check(a.lane?.articulation.style == .played, "performed lengths are kept")

        // Keeping something that wasn't recorded
        await wait(3.2); for p in [60, 62, 64, 65] { a.down(p, 0.7); await wait(0.12); a.up(p); await wait(0.13) }; a.keepRecent()
        check(a.lane?.steps.map { $0.notes.first?.pitch ?? 0 } == [60, 62, 64, 65], "keep what was just played", (a.rhythm?.hits ?? []).map { String(format: "%.2f", $0.time) }.joined(separator: " "))

        // Drums recorded by pad
        a.addTrack(.drums); a.record(); for (b, p) in [(1.0, 36), (2.0, 38), (3.0, 36)] { await press(a, p, at: b) }; a.stop()
        let kick = a.part?.lanes.first { $0.steps[0].notes[0].pitch == 36 }.flatMap { a.song.rhythm($0.rhythm) }; check(kick?.hits.count == 2, "pads record onto their own lines", kick?.pattern ?? "")

        // A controller plugged in while the app is running
        var client = MIDIClientRef(), src = MIDIEndpointRef(); MIDIClientCreateWithBlock("Self-test" as CFString, &client, nil); MIDISourceCreateWithProtocol(client, "Test Keys" as CFString, ._1_0, &src); await wait(0.8)
        check(a.midiDevices.contains("Test Keys"), "a controller works when plugged in", a.midiDevices.joined(separator: ", "))
        func midi(_ w: UInt32) { var l = MIDIEventList(); let p = MIDIEventListInit(&l, ._1_0); _ = MIDIEventListAdd(&l, 1024, p, 0, 1, [w]); MIDIReceivedEventList(src, &l) }
        a.addTrack(.instrument); a.addLane(.written); a.beginNotes(); a.editLane { $0.steps = [] }
        for n: UInt32 in [48, 55] { midi(0x20900064 | n << 8); await wait(0.12); midi(0x20800000 | n << 8); await wait(0.12) }
        a.endEntry(); check(a.lane?.steps.map { $0.notes.first?.pitch ?? 0 } == [48, 55], "MIDI keys enter notes")
        a.learn = "macro.0"; midi(0x20B02A40); await wait(0.15); midi(0x20B02A7F); await wait(0.15); check(a.track?.sound?.macros[0] == 1, "a MIDI knob moves a control"); a.controllers[42] = nil; UserDefaults.standard.set(a.controllers.reduce(into: [String: String]()) { $0["\($1.key)"] = $1.value }, forKey: "controllers")
        MIDIEndpointDispose(src); await wait(0.5); check(!a.midiDevices.contains("Test Keys"), "and can be unplugged")

        // Sounds
        let vol = a.track!.volume; a.choose(Library.preset("808 Kit"), audition: false); check(a.track?.sound?.preset == "808 Kit" && a.track?.volume == vol, "change drum kit")
        a.trackID = t; a.choose(Library.preset("Suitcase EP"), audition: false); check(a.track?.effects.contains { $0.type == "chorus" } == true, "a sound brings its effects"); a.editTrack { $0.effects.append(EffectSlot("delay")) }
        a.choose(Library.preset("Marimba"), audition: false); check(a.track?.effects.map(\.type) == ["delay"], "changing sound keeps effects you added")
        a.play(from: 0); await wait(0.6); let b0 = a.engine.beat(); for p in Library.search("", category: "Keys").prefix(8) { a.choose(p); await wait(0.05) }; let b1 = a.engine.beat(), e = 0.4 * 2
        check(b1 > b0 + e * 0.9 && a.playing, "auditioning sounds doesn't interrupt the music")

        // Versions
        a.saveVersion("one"); let one = a.song; a.edit { $0.tempo = 90 }; a.saveVersion("two"); check(a.history.log.count == 3, "versions are saved")
        let c = a.history.log.first { $0.message == "one" }!; a.startCompare(c); await wait(0.3); check(a.hearingOther && a.playing && a.engine.currentPlan()?.tempo.tempo(0) == 120, "hear the other version without stopping"); a.flip(); await wait(0.3); check(a.engine.currentPlan()?.tempo.tempo(0) == 90, "switch straight back")
        a.bring(SongDiff.changes(from: a.song, to: one).first { $0.what == "Tempo" }!); check(a.song.tempo == 120, "bring one change over"); a.endCompare()
        a.branch("wild"); a.edit { $0.tempo = 200 }; a.switchTo(branch: "main"); check(a.song.tempo != 200, "alternates are separate"); a.switchTo(branch: "wild"); check(a.song.tempo == 200, "and nothing is lost")
        a.stop()

        // Song structure
        let n = a.song.arrangement.count; a.addSection(copying: true); check(a.song.arrangement.count == n + 1 && a.section?.parts.isEmpty == false, "new section from this one"); let u = a.useID!; a.makeSeparate(u); a.removeUse(u); check(a.song.arrangement.count == n, "remove a block")
        a.toggleLoop(); a.play(from: 0); await wait(0.4); check(!a.loopSection && a.engine.beat() > 0.5, "play the whole song"); a.stop()

        // Audio files, takes, instruments from audio
        let wav = AppModel.home.appendingPathComponent("tone.wav"); try? AudioFiles.write([(0..<96000).map { i in let q = i % 24000; return sin(Float(i) * 0.03) * 0.5 * exp(-Float(q) / 5000) }], to: wav)
        a.importAudio(wav); check(a.track?.kind == .audio && a.part?.clips.count == 1, "import audio"); let clip = a.part!.clips[0]
        a.sampler(a.song.files[0], chop: true); check(a.track?.sound?.sampler?.slices.count == 4, "chop audio into an instrument", "\(a.track?.sound?.sampler?.slices.count ?? 0) slices"); _ = clip
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            a.addTrack(.audio); a.edit { $0.tempo = 200 }; if !a.loopSection { a.toggleLoop() }; a.editSection { $0.bars = 1 }; a.record(); await wait(0.3); check(a.recording == .audio, "audio recording starts"); await wait(3.4); a.stop()
            check((a.part?.clips.first?.takes.count ?? 0) >= 2, "each loop pass becomes a take", "\(a.part?.clips.first?.takes.count ?? 0) takes")
        } else { print("skip  microphone recording (no permission in this run)") }

        // Reopening
        a.saveNow(); let s = a.song, url = a.store!.url; a.create(Starter.all[0]); a.open(url); check(a.song == s && a.history.branches.count == 2, "reopening brings everything back")
        check(a.engine.renderer.overloads.load(ordering: .relaxed) == 0, "no audio dropouts", String(format: "peak load %.0f%%", a.engine.renderer.load.value * 100))
        for d in [url, a.store!.url, wav] where d.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: d) }
        print(failures == 0 ? "all passed" : "\(failures) failed"); fflush(stdout); exit(failures == 0 ? 0 : 1)
    }
}
