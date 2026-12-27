import AVFoundation
import AppKit
import ComposrCore
import ComposrEngine
import ComposrReference
import CoreMIDI
import SwiftUI
import Synchronization

/// Uses the running app the way a person would, against the live audio engine. Run with COMPOSR_SELFTEST=1.
@MainActor enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String, _ detail: String = "") {
        if !ok { failures += 1 }
        print((ok ? "ok    " : "FAIL  ") + what + (detail.isEmpty ? "" : "  (\(detail))"))
        fflush(stdout)
    }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    /// Waits until a beat is heard, then presses a key for a moment, stamping it with the exact time.
    static func press(_ a: AppModel, _ pitch: Int, at beat: Double, hold: Double = 0.12, _ v: Double = 0.8) async {
        let began = Date()
        while true {
            let b = a.engine.beat()
            if b >= beat && b < beat + 1.5 { break }
            if Date().timeIntervalSince(began) > 25 {
                check(false, "the beat \(beat) came round", "the Mac was too busy, or playback stopped")
                return
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
        let k = 60 / (a.section?.tempo ?? a.song.tempo)
        let late = (a.engine.beat() - beat) * k
        let host = HostTime.host(HostTime.seconds(HostTime.now) - late)
        a.down(pitch, v, host: host)
        await wait(hold)
        a.up(pitch, host: HostTime.host(HostTime.seconds(host) + hold))
    }
    static func fmt(_ x: [Double]) -> String { x.map { String(format: "%.2f", $0) }.joined(separator: " ") }

    static func run(_ a: AppModel) async {
        print("self-test")
        await wait(0.5)
        let blank = Starter.all[0]

        // 1. Sit down at a blank song and play the piano: no settings, no fixed length.
        a.create(blank)
        a.edit { $0.tempo = 200 }
        a.addTrack(.instrument, preset: "Grand Piano")
        a.countIn = false
        check(a.isBlank, "a new song is blank")
        a.record()
        check(a.openEnded && a.recording == .notes, "the first take is open-ended")
        let song: [(Double, [Int])] = [
            (0.05, [38, 57, 62, 65]), (4, [34, 58, 62, 65]), (8.03, [41, 57, 60, 65]), (12, [36, 55, 60, 64]),
        ]
        for (b, ps) in song {
            await withTaskGroup(of: Void.self) { g in for p in ps { g.addTask { await press(a, p, at: b, hold: 0.95) } } }
        }
        await wait(0.2)
        a.record()
        await wait(0.3)
        check(a.playing && a.recording == nil, "you hear it back straight away")
        check(a.section?.bars == 4, "the section fits what was played", "\(a.section?.bars ?? 0) bars")
        check(
            a.section?.chords.map { $0.chord.symbol(flats: true) } == ["Dm", "Bb", "F", "C"], "it reads the chords",
            (a.section?.chords ?? []).map { $0.chord.symbol(flats: true) }.joined(separator: " "))
        check([Key(2, .minor), Key(5, .major)].contains(a.song.key), "it finds the key", a.song.key.name)
        check(
            a.gridNotes.count == 16 && Set(a.gridNotes.map(\.pitch)) == Set(song.flatMap(\.1)), "every note is there",
            "\(a.gridNotes.count)")
        a.stop()

        // 2. Everything else starts empty. Nothing is written for you.
        a.addSound(Library.preset("808 Kit"))
        check(
            a.isDrums && a.pane == .steps && a.part?.lanes.count == 4
                && a.part!.lanes.allSatisfy { a.song.rhythm($0.rhythm)?.hits.isEmpty == true }, "a kit comes with empty rows")
        let kits = a.song.parts.count
        let beat = a.part
        a.use(sound: Library.preset("Trap Kit"))
        a.use(sound: Library.preset("Afro Kit"))
        check(
            a.song.parts.count == kits && a.track?.sound?.preset == "Afro Kit" && a.part == beat,
            "trying kits changes the kit, not the beat")
        a.addSound(Library.preset("Trap Kit"))
        a.addSound(Library.preset("Trap Kit"))
        check(
            a.song.parts.count == kits + 2 && Set(a.song.tracks.map(\.name)).count == a.song.tracks.count,
            "adding is a choice, and every channel has its own name")
        a.undo()
        a.undo()
        let melodic = a.song.parts.count
        a.addSound(Library.preset("Grand Piano"))
        a.use(sound: Library.preset("Jazz Organ"))
        check(
            a.song.parts.count == melodic + 1 && a.track?.sound?.preset == "Jazz Organ", "an instrument without notes becomes the new sound"
        )
        a.addNote(at: 0, 60)
        a.use(sound: Library.preset("Grand Piano"))
        check(a.song.parts.count == melodic + 2, "one with notes is left alone")
        a.undo()
        a.undo()
        a.undo()
        a.undo()
        a.trackID = a.song.parts.last { $0.kind == .drums }!.id
        a.pane = .steps
        let hat = a.part!.lanes[2].id
        a.editDrum(hat) { r in for k in 0..<8 { r.toggle(step: k * 2) } }
        a.play(from: 0)
        a.addSound(Library.preset("Finger Bass"))
        check(a.pane == .roll && a.gridNotes.isEmpty && a.playing, "a sound opens an empty piano roll, and the music goes on")
        a.stepSound(1)
        check(a.playing, "changing sounds doesn't stop it")
        for (i, p) in [38, 34, 41, 36].enumerated() { a.addNote(at: Double(i) * 4, p) }
        a.setSwing(60)
        check(a.section!.parts.values.allSatisfy { a.song.feel($0.feel)?.swing == 60 }, "one swing for the whole pattern")
        a.setSwing(50)

        // 3. Edit notes directly.
        a.onlyKeyNotes = true
        defer { a.onlyKeyNotes = false }
        let n0 = a.gridNotes.count
        let free = 3.75
        a.addNote(at: free, 74)
        check(a.gridNotes.count == n0 + 1, "click adds one note")
        a.picked = [NoteKey(a.gridNotes.first { $0.time == free && $0.pitch == 74 }!)]
        a.changePicked {
            $0.time += 0.25
            $0.pitch += 1
        }
        check(a.pickedNotes.first?.time == 4 && a.pickedNotes.first?.pitch == 75, "move it")
        a.stretchPicked(0.5)
        check(a.pickedNotes.first?.length != nil, "shorten it")
        a.duplicatePicked()
        check(a.gridNotes.count == n0 + 2, "repeat it")
        a.deletePicked()
        a.undo()
        a.undo()
        check(a.gridNotes.count == n0 + 1, "undo steps back one at a time")
        a.setLength(.short)
        check(a.gridNotes.allSatisfy { $0.length == nil }, "one length for the whole part")
        a.stop()

        // 4. Quantize, split and loop.
        a.setNotes([
            GridNote(lane: a.lane!.id, time: 0.08, pitch: 60, length: 1, exact: true),
            GridNote(lane: a.lane!.id, time: 1.9, pitch: 64, length: 0.5, exact: true),
        ])
        a.quantize()
        check(a.gridNotes.map(\.time) == [0, 2], "quantize puts notes on the grid", fmt(a.gridNotes.map(\.time)))
        let q0 = a.gridNotes.count
        a.undo()
        check(a.gridNotes.count == q0 && abs(a.gridNotes[0].time - 0.08) < 0.001, "in one step")
        a.edit {
            $0.pin()
            $0.arrangement[0].span = 32
        }
        a.loop(8...16)
        check(a.loopRange == 8...16 && !a.loopSection, "a stretch of the song loops")
        a.play()
        await wait(0.25)
        check(a.engine.beat() >= 8 && a.engine.beat() < 16, "and plays from its start", String(format: "%.2f", a.engine.beat()))
        var most = 0.0
        for _ in 0..<60 {
            await wait(0.05)
            most = max(most, a.engine.beat())
        }
        check(most < 16.05 && a.playing, "round and round", String(format: "%.2f", most))
        a.stop()
        a.seek(20)
        await wait(0.1)
        let blocks = a.song.arrangement.count
        a.splitAtPlayhead()
        check(a.song.arrangement.count == blocks + 1 && a.song.totalBeats == 32, "split at the playhead")
        a.undo()
        a.toggleCycle()
        check(a.loopRange == nil, "the loop goes off again")
        a.loopSection = true
        a.reload(jump: 0)

        // 5. Record over a loop several times and choose.
        a.trackID = a.song.tracks[0].id
        a.addTrack(.instrument, preset: "Electric Piano")
        a.record()
        for (b, p) in [(1.0, 62), (3.0, 65), (6.0, 69)] { await press(a, p, at: b) }
        await wait(3.6)
        for (b, p) in [(1.0, 74), (3.0, 77), (6.0, 81)] { await press(a, p, at: b) }
        a.record()
        check(
            a.review?.passes.count == 2 && a.gridNotes.map(\.pitch) == [74, 77, 81], "the last time round is kept",
            "\(a.gridNotes.map(\.pitch))")
        a.choosePass(0)
        check(a.gridNotes.map(\.pitch) == [62, 65, 69], "or an earlier one")
        a.choosePass(nil)
        check(a.gridNotes.count == 6, "or all together")
        a.review = nil
        a.stop()
        // A second line over the first one. The first was once deleted without a word.
        let had = a.gridNotes
        a.record()
        await press(a, 50, at: 2)
        a.record()
        a.stop()
        check(
            a.gridNotes.count == 7 && had.allSatisfy { h in a.gridNotes.contains { $0.pitch == h.pitch && abs($0.time - h.time) < 0.01 } }
                && a.review?.over == true, "recording adds to what's there", "\(a.gridNotes.map(\.pitch))")
        a.choosePass(0, keep: false)
        check(a.gridNotes.map(\.pitch) == [50], "or replaces it, if you say so")
        a.choosePass(0, keep: true)
        check(a.gridNotes.count == 7, "and back")
        a.review = nil

        // 6. Play drums with letters or pads.
        a.addTrack(.drums)
        check(MIDITarget.pad(36) == 36 && DrumKit.slots.contains { $0.0 == MIDITarget.pad(60) }, "any key reaches a pad")
        a.record()
        for (b, p) in [(0.0, 36), (2.0, 38), (4.0, 36)] { await press(a, p, at: b) }
        a.stop()
        check(a.part?.lanes.count == 2, "pads record onto their own rows")
        let kick = a.part!.lanes.first { $0.steps[0].notes[0].pitch == 36 }!
        a.editDrum(kick.id) { $0.toggle(step: 3) }
        check(a.song.rhythm(a.part!.lanes.first { $0.id == kick.id }!.rhythm)!.hitIndex(atStep: 3) != nil, "click a step")

        // 7. Turn it into a song.
        let s0 = a.sectionID!
        a.newPattern(copy: true)
        check(
            a.song.sections.count == 2 && a.sectionID != s0 && a.section?.parts.isEmpty == false && a.song.arrangement.count == 1,
            "a copied pattern waits to be placed")
        let s1 = a.sectionID!
        a.setBars(8)
        check(a.section?.bars == 8 && (a.section?.chords.count ?? 0) == 8, "longer patterns keep their chords going")
        let u1 = a.place(pattern: s1, at: 16, row: 0)!
        let u2 = a.place(pattern: s0, at: 24, row: 1)!
        check(a.song.totalBeats == 48 && a.song.placed.count == 3, "patterns can overlap", "\(a.song.totalBeats)")
        a.change(blocks: [u2], label: "x") { $0.span = 40 }
        check(a.song.totalBeats == 64, "and repeat for as long as you like")
        a.makeUnique(u1)
        check(a.song.sections.count == 3 && a.sectionID != s1, "a block can become its own pattern")
        a.toggleLoop()
        a.play(from: 0)
        await wait(0.4)
        check(!a.loopSection && a.engine.beat() > 0.5, "play the whole song")
        a.stop()

        // Sound that stops by itself comes back by itself.
        a.play(from: 0)
        await wait(0.4)
        a.engine.stall()
        await wait(0.3)
        let dead = a.engine.renderer.clock.host
        await wait(0.4)
        let still = a.engine.renderer.clock.host == dead
        await wait(2.4)
        check(still && a.engine.renderer.clock.host != dead, "a stalled sound device is brought back")
        a.engine.stall(gone: true)
        let lost = a.engine.renderer.clock.host
        await wait(5.5)
        check(a.engine.renderer.clock.host != lost, "even one that couldn't be opened")
        a.stop()

        // 8. A controller plugged in while the app is running, pedal included.
        var client = MIDIClientRef()
        var src = MIDIEndpointRef()
        MIDIClientCreateWithBlock("Self-test" as CFString, &client, nil)
        MIDISourceCreateWithProtocol(client, "Test Keys" as CFString, ._1_0, &src)
        await wait(0.8)
        check(a.midiDevices.contains("Test Keys"), "a controller works when plugged in")
        func midi(_ w: UInt32) {
            var l = MIDIEventList()
            let p = MIDIEventListInit(&l, ._1_0)
            _ = MIDIEventListAdd(&l, 1024, p, 0, 1, [w])
            MIDIReceivedEventList(src, &l)
        }
        a.loopSection = true
        a.addTrack(.instrument, preset: "Grand Piano")
        a.record()
        await wait(0.1)
        midi(0x20B0_407F)
        midi(0x2090_3064)
        await wait(0.1)
        midi(0x2080_3000)
        await wait(0.5)
        midi(0x20B0_4000)
        await wait(0.1)
        a.stop()
        check((a.gridNotes.first?.held ?? 0) > 1.4, "the pedal lengthens what's written", fmt(a.gridNotes.compactMap(\.held)))
        a.learn = "macro.0"
        midi(0x20B0_2A40)
        await wait(0.15)
        midi(0x20B0_2A00)
        await wait(0.15)
        check(a.track?.sound?.macros[0] == 0, "a MIDI knob moves a control")
        a.controllers[42] = nil
        UserDefaults.standard.removeObject(forKey: "controllers")
        MIDIEndpointDispose(src)
        // Keys are let go when a controller disappears. On a busy Mac word of that came late, and silenced the key held in the next check.
        for _ in 0..<100 where a.midiDevices.contains("Test Keys") { await wait(0.1) }
        check(!a.midiDevices.contains("Test Keys"), "a controller that's unplugged is gone")

        // Hands and eyes in two places: what you hold stops, and what you record lands where it began.
        a.addTrack(.instrument, preset: Library.presets.first { $0.category == "Organs" }!.name)
        let organ = a.trackID!
        func loud(_ t: ID) async -> Float {
            _ = a.engine.currentPlan()?.strip(t)?.peakL.take()
            await wait(0.25)
            return a.engine.currentPlan()?.strip(t)?.peakL.take() ?? 9
        }
        a.engine.flush()
        await wait(0.1)
        a.down(60, 0.8)
        let down =
            "\(a.held.count) down, \(a.track?.name ?? ""), \(a.isPlayable), solo \(a.song.tracks.filter { $0.solo }.map(\.name)), mute \(a.song.tracks.filter { $0.mute }.map(\.name)), peak \(a.engine.renderer.peakL.value), tracks \(a.engine.currentPlan()?.strip(organ) != nil), notice \(a.notice ?? "")"
        let c0 = a.engine.renderer.clock.host
        await wait(0.2)
        let c1 = a.engine.renderer.clock.host
        let held = await loud(organ)
        let then =
            "then \(a.held.count) down, audio moved on \(String(format: "%.2f", HostTime.seconds(c1) - HostTime.seconds(c0))) s, app in front \(NSApp.isActive), \(a.midiDevices.count) MIDI devices"
        a.trackID = a.song.parts[0].id
        await wait(1.5)
        let after = await loud(organ)
        check(
            held > 0.01 && after < held * 0.02, "a held key stops when you go to another channel",
            String(format: "%.3f, then %.4f", held, after) + " \(down), \(then)")
        a.up(60)
        a.trackID = organ
        a.record()
        await press(a, 64, at: 1)
        a.trackID = a.song.parts[0].id
        let other = a.part
        await wait(0.2)
        a.stop()
        check(
            a.trackID == organ && a.gridNotes.map(\.pitch) == [64] && a.section?.parts[a.song.parts[0].id] == other,
            "a take lands on the channel it began on")
        a.record()
        let t0 = a.song.tempo
        a.edit(label: "Tempo") { $0.tempo = 150 }
        a.undo()
        check(a.song.tempo == 150, "nothing is undone while recording")
        a.stop()
        a.edit { $0.tempo = t0 }

        // 9. Versions, and coming back tomorrow.
        a.saveVersion("one")
        let one = a.song
        a.edit { $0.tempo = 90 }
        a.startCompare(a.history.log.first { $0.message == "one" }!)
        await wait(0.3)
        check(a.hearingOther && a.engine.currentPlan()?.tempo.tempo(0) == 200, "compare two versions")
        a.bring(SongDiff.changes(from: a.song, to: one).first { $0.what == "Tempo" }!)
        a.endCompare()
        check(a.song.tempo == 200, "bring one change over")
        let wav = AppModel.home.appendingPathComponent("tone.wav")
        try? AudioFiles.write([(0..<96000).map { i in sin(Float(i) * 0.03) * 0.5 * exp(-Float(i % 24000) / 5000) }], to: wav)
        let steps = a.stepMark
        let was = a.song
        a.importAudio(wav)
        check(a.part?.clips.count == 1, "import audio")
        check(a.stepMark == steps + 1, "as one step", "\(a.stepMark - steps)")
        a.undo()
        check(a.song == was, "that undo takes back whole")
        a.redo()
        a.addSample(wav)
        check(a.isDrums && a.part?.lanes.count == 1 && a.track?.sound?.sampler != nil, "a sample becomes a row of steps")
        let sm = a.trackID!
        a.editDrum(a.part!.lanes[0].id) { $0.toggle(step: 0) }
        let heard =
            Exporter.render(a.song, store: a.engine.store, scope: .section(a.sectionID!, use: nil), stem: sm, tail: 0)[0].prefix(48000).map(
                abs
            ).max() ?? 0
        check(heard > 0.05, "and it sounds", String(format: "%.2f", heard))
        a.playOnKeys(sm)
        check(
            !a.isDrums && a.pane == .roll && a.gridNotes.map(\.pitch) == [58] && a.track?.sound?.sampler?.root == 58
                && abs(a.track?.sound?.params["tune"] ?? 9) < 0.5, "or a tune on the keys, at the note it really sounds",
            "\(a.gridNotes.map(\.pitch))")
        a.sampler(a.song.files.first { $0.name == "tone" }!, chop: true)
        check(a.track?.sound?.sampler?.slices.count == 4, "chop audio into an instrument")
        a.rename("My Song")
        check(
            a.song.name == "My Song" && a.store!.url.lastPathComponent == "My Song.composr"
                && FileManager.default.fileExists(atPath: a.store!.url.path), "rename the song")
        a.saveNow()
        let s = a.song
        let url = a.store!.url
        a.create(blank)
        a.open(url)
        check(a.song == s, "reopening brings everything back")
        check(
            a.engine.renderer.overloads.load(ordering: .relaxed) == 0, "no audio dropouts",
            String(format: "peak load %.0f%%", a.engine.renderer.load.value * 100))
        for d in [url, a.store!.url, wav] where d.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: d) }
        print(failures == 0 ? "all passed" : "\(failures) failed")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }

    /// Plays quiet clicks, records them back and measures how well they line up. Needs microphone access.
    static func microphone(_ a: AppModel) async {
        print("microphone test")
        fflush(stdout)
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            print("no permission given")
            exit(2)
        }
        a.create(Starter.all[0])
        let one = await a.measureDelay()
        check(
            one != nil, "the delay can be measured",
            one.map { String(format: "%.1f ms", $0) }
                ?? "heard \(a.lastLags.map { Int($0) }), input peak \(String(format: "%.4f", a.engine.inputLevel(0)))")
        let left = await a.measureDelay(checking: true)
        check(
            left.map { abs($0) < 1 } == true, "a corrected recording lines up",
            left.map { String(format: "%.1f ms off", $0) } ?? "not heard")
        a.addTrack(.audio)
        a.edit { $0.tempo = 200 }
        a.countIn = false
        a.record()
        await wait(0.5)
        check(a.recording == .audio && a.openEnded, "a first vocal is open-ended")
        await wait(2.6)
        a.stop()
        await wait(0.3)
        check(a.part?.clips.count == 1 && (a.section?.bars ?? 0) >= 2, "and sets the section's length", "\(a.section?.bars ?? 0) bars")
        a.stop()
        a.editPart { p, _ in p.clips = [] }
        a.addTrack(.drums)
        a.addDrum(36, "Kick")
        a.editDrum(a.part!.lanes[0].id) { $0.toggle(step: 0) }
        a.trackID = a.song.tracks.first { $0.kind == .audio }!.id
        a.record()
        await wait(Double(a.section!.bars) * 1.2 * 2.6)
        a.stop()
        check(
            (a.part?.clips.first?.takes.count ?? 0) >= 2, "over a loop, each time round is a take",
            "\(a.part?.clips.first?.takes.count ?? 0)")
        let u = a.store!.url
        if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }
        print(failures == 0 ? "all passed" : "\(failures) failed")
        fflush(stdout)
        exit(0)
    }

    /// A long sound in the browser: real clicks and keys start and stop it.
    /// Records with the real devices while the song plays silently, to see that a healthy recording is left exactly as it was. Nothing is kept. Only runs where the microphone is already allowed, so nobody is asked.
    static func clock(_ a: AppModel) async {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            print("skipped, the microphone isn't allowed here")
            exit(0)
        }
        a.newSong(named: "Clock")
        a.edit {
            $0.tempo = 120
            $0.pin()
            $0.arrangement[0].span = 400
        }
        a.loopSection = false
        a.reload(jump: 0)
        a.engine.flush()
        for loop in [0.0, 8] {
            guard a.engine.record(from: 0, countIn: 4, loop: 0) else {
                check(false, "the microphone opens")
                break
            }
            await wait(loop == 0 ? 24 : 12)
            let lead = a.engine.recordingLead ?? -1
            let r = a.engine.finishRecording(channel: 0, stereo: false)
            check(
                r != nil && r!.lost == 0 && r!.moved == 0 && abs(r!.passes[0] - lead) < 0.01, "a healthy recording is left as it is",
                "lost \(r?.lost ?? -1), moved \(r?.moved ?? -1), \(String(format: "%.1f", Double(r?.channels[0].count ?? 0) / engineRate)) s, stalls \(r?.stalls ?? -1)"
            )
            await wait(0.5)
        }
        a.leave()
        print(failures == 0 ? "all fine" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
    static func previews(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("long")
        let f = dir.appendingPathComponent("long one.wav")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? AudioFiles.write([(0..<960_000).map { sin(Float($0) * 0.03) * 0.2 }], to: f, format: .wav16)
        let b = a.browser
        let was = (b.folders, b.hidesMac, b.kind, a.browsing)
        let p = Preview.shared
        b.folders = [dir.path]
        b.hidesMac = true
        b.kind = .samples
        a.browsing = true
        a.stop()
        await wait(0.8)
        defer {
            b.folders = was.0
            b.hidesMac = was.1
            b.kind = was.2
            a.browsing = was.3
            try? FileManager.default.removeItem(at: dir)
        }
        func tables(_ v: NSView) -> [NSTableView] { (v as? NSTableView).map { [$0] } ?? v.subviews.flatMap(tables) }
        guard let w = main, let c = w.contentView, let t = tables(c).first(where: { $0.numberOfRows == 2 }) else {
            check(false, "the browser lists the sample", "\(main?.contentView.map(tables)?.map(\.numberOfRows) ?? [])")
            return
        }
        func click(_ row: Int, _ n: Int = 1) async {
            let r = t.rect(ofRow: row)
            let q = t.convert(CGPoint(x: r.minX + 60, y: r.midY), to: nil)
            func e(_ k: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(
                    with: k, location: q, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                    context: nil, eventNumber: 0, clickCount: n, pressure: 1)!
            }
            NSApp.postEvent(e(.leftMouseUp), atStart: false)
            NSApp.sendEvent(e(.leftMouseDown))
            await wait(0.25)
        }
        func key(_ code: UInt16, _ s: String) async {
            NSApp.sendEvent(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false,
                    keyCode: code)!)
            await wait(0.15)
        }
        // The test window is never the active one, and macOS doesn't pass on a first click there. So the list picks the row, and every click after that is a real one.
        t.selectRowIndexes([1], byExtendingSelection: false)
        await wait(0.3)
        check(p.playing && p.what == f.path && p.time.all > 19, "choosing a sample plays it", "\(p.playing) \(p.what ?? "-") \(p.time)")
        await click(1)
        check(!p.playing, "another click on it stops it")
        await wait(NSEvent.doubleClickInterval + 0.4)
        check(!p.playing, "and it stays quiet")
        await click(1)
        await wait(NSEvent.doubleClickInterval + 0.2)
        check(p.playing, "a click after that plays it again")
        await key(49, " ")
        check(!p.playing && !a.playing, "Space stops it and doesn't start the song")
        p.toggle()
        await key(53, "\u{1b}")
        check(!p.playing, "so does Escape")
        p.toggle()
        check(p.playing, "the button plays it again")
        a.play(from: 0)
        check(!p.playing && a.playing, "playing the song ends it")
        a.stop()
        p.play("Grand Piano")
        check(p.playing, "a sound counts as playing at once")
        p.stop()
        await wait(1.2)
        check(!p.playing, "and stopped before it's ready, it never starts")
        p.play("Trap Kit")
        for _ in 0..<60 where p.playing { await wait(0.1) }
        check(!p.playing, "a sound that ends by itself says so")
        p.play(f.path)
        b.kind = .sounds
        await wait(0.3)
        check(!p.playing && p.what == nil, "leaving the list ends it")
    }
    /// Drives the grid with real mouse events: every gesture, on its own part.
    static func hands(_ a: AppModel) async {
        if let w = main, let v = NSScreen.main?.visibleFrame {
            w.setFrame(NSRect(x: v.minX, y: v.minY, width: min(1320, v.width), height: min(860, v.height)), display: true)
        }
        print("gestures")
        a.create(Starter.all.first { $0.name == "Pop" }!)
        // Opened on a longer pattern, the ruler counts all of its bars from the first moment on.
        a.trackID = a.song.parts.first { $0.kind == .instrument }!.id
        a.pane = .steps
        a.setBars(8)
        await wait(0.2)
        a.pane = .roll
        await wait(0.4)
        check(
            a.grid?.ruler?.length == a.sectionLength && a.sectionLength == 32, "the ruler counts every bar",
            "\(a.grid?.ruler?.length ?? 0) of \(a.sectionLength)")
        a.pane = .steps
        a.undo()
        await wait(0.2)
        a.addTrack(.instrument, preset: "Grand Piano")
        a.pane = .roll
        await wait(0.4)
        guard let g = a.grid, let w = g.window else {
            check(false, "the grid is on screen")
            return
        }
        var n = 0
        func ev(_ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1, _ m: NSEvent.ModifierFlags = []) -> NSEvent {
            n += 1
            return NSEvent.mouseEvent(
                with: t, location: g.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: n, clickCount: clicks, pressure: 1)!
        }
        func at(_ beat: Double, _ pitch: Int) -> CGPoint {
            CGPoint(x: beat * g.beatW, y: (CGFloat(g.state.rows.firstIndex(of: pitch)!) + 0.5) * g.rowH)
        }
        func click(_ p: CGPoint, _ m: NSEvent.ModifierFlags = []) async {
            g.mouseDown(with: ev(.leftMouseDown, p, 1, m))
            g.mouseUp(with: ev(.leftMouseUp, p, 1, m))
            await wait(0.05)
        }
        func double(_ p: CGPoint) async {
            await click(p)
            g.mouseDown(with: ev(.leftMouseDown, p, 2))
            g.mouseUp(with: ev(.leftMouseUp, p, 2))
            await wait(0.05)
        }
        func drag(_ p: CGPoint, _ q: CGPoint, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1) async {
            g.mouseDown(with: ev(.leftMouseDown, p, clicks, m))
            for i in 1...8 {
                g.mouseDragged(
                    with: ev(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * CGFloat(i) / 8, y: p.y + (q.y - p.y) * CGFloat(i) / 8), 1, m)
                )
            }
            g.mouseUp(with: ev(.leftMouseUp, q, 1, m))
            await wait(0.05)
        }
        func all() -> [String] {
            a.solidNotes.map {
                "\($0.pitch)@\(String(format: "%g", $0.time))x\(String(format: "%g", (($0.length ?? 0) * 1000).rounded() / 1000))"
            }
        }
        let k = a.song.key
        let p0 = (60...71).first { k.contains($0) }!
        let p1 = k.moveInScale(p0, by: 2)
        let p2 = k.moveInScale(p0, by: 1)
        a.newLength = 1
        await click(at(1.1, p0))
        check(a.gridNotes.isEmpty, "a click on nothing adds nothing")
        await double(at(1.1, p0))
        check(all() == ["\(p0)@1x1"], "a double-click adds a note", "\(all())")
        if let host = g.enclosingScrollView?.superview, let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: r)
            let q = host.convert(at(1.7, p0), from: g)
            let k = CGFloat(r.pixelsWide) / host.bounds.width
            let on = r.colorAt(x: Int(q.x * k), y: Int(q.y * k))?.usingColorSpace(.sRGB)
            let off = r.colorAt(x: Int(host.convert(at(6.6, p0), from: g).x * k), y: Int(q.y * k))?.usingColorSpace(.sRGB)
            check(
                (on?.saturationComponent ?? 0) > (off?.saturationComponent ?? 1) + 0.15, "the note is drawn",
                String(format: "%.2f against %.2f", on?.saturationComponent ?? -1, off?.saturationComponent ?? -1))
        }
        await click(at(8, p1))
        await drag(at(2.1, p1), at(4.95, p1), clicks: 2)
        check(all() == ["\(p0)@1x1", "\(p1)@2x3"], "holding the second click draws its length", "\(all())")
        await click(at(8, p1))
        await drag(at(1.5, p0), at(2.6, p0))
        check(all().contains("\(p0)@2x1"), "drag moves it, and the other note keeps its length", "\(all())")
        await click(at(8, p1))
        await drag(at(2.95, p0), CGPoint(x: at(3.95, p0).x, y: at(3.95, p0).y + g.rowH * 0.5))
        check(all().contains("\(p0)@2x2"), "pull the end to lengthen", "\(all())")
        await click(at(8, p1))
        await drag(CGPoint(x: at(2.5, p0).x, y: at(2.5, p0).y), CGPoint(x: at(3.5, p0).x, y: at(3.5, p0).y + g.rowH * 0.55))
        check(all().contains("\(p0)@3x2"), "a slightly crooked drag stays on its row", "\(all())")
        await click(at(8, p1))
        await drag(at(3.5, p0), at(3.5, p2))
        check(all().contains("\(p2)@3x2"), "drag up changes the pitch", "\(all())")
        await click(at(8, p1))
        await drag(at(3.5, p2), at(7.5, p2), [.option])
        check(a.gridNotes.count == 3 && all().contains("\(p2)@7x2"), "Option-drag copies", "\(all())")
        a.undo()
        check(a.gridNotes.count == 2, "one drag is one undo")
        await drag(CGPoint(x: at(1.2, p1).x, y: at(0, p1).y - g.rowH), CGPoint(x: at(6, p0).x, y: at(6, p0).y + g.rowH))
        check(a.picked.count == 2, "a drag over nothing selects", "\(a.picked.count)")
        a.copyPicked()
        a.pasteNotes()
        check(a.gridNotes.count == 4 && a.picked.count == 2, "copy and paste", "\(all())")
        a.deletePicked()
        check(a.gridNotes.count == 2, "delete the selection")
        await click(at(2.3, p1))
        check(a.picked.count == 1, "click selects one")
        await click(at(3.8, p2), [.shift])
        check(a.picked.count == 2, "Shift-click adds to it")
        await click(at(14, p0))
        check(a.picked.isEmpty && a.gridNotes.count == 2, "a click on nothing lets go")
        await double(at(2.5, p1))
        check(a.gridNotes.count == 1, "a double-click deletes a note", "\(all())")
        g.mouseMoved(with: ev(.mouseMoved, at(3.8, p2)))
        _ = g.beginErase()
        g.endErase()
        check(a.gridNotes.isEmpty, "Delete takes the note under the pointer")
        a.undo()
        check(a.gridNotes.count == 1, "and undo brings it back")
        let top = g.visibleRect.minY
        g.mouseDown(with: ev(.leftMouseDown, at(8, p1)))
        let low = CGPoint(x: at(9, p1).x, y: g.visibleRect.maxY + 40)
        let e = ev(.leftMouseDragged, low)
        g.mouseDragged(with: e)
        await wait(0.5)
        let moved = g.visibleRect.minY - top
        g.mouseUp(with: ev(.leftMouseUp, low))
        check(
            moved > 20 && moved < 260, "holding a drag past the edge scrolls gently", String(format: "%.0f points in half a second", moved))
        g.center()
        let b = g.beatW
        let x = at(4, p2)
        g.zoom(2.5, 1, at: x)
        let y = g.visibleRect.origin
        check(g.beatW > b * 2, "pinch zooms in", "\(g.beatW)")
        check(abs((4 * g.beatW - y.x) - x.x) < 2 || y.x == 0, "around the fingers")
        g.zoomToFit()
        check(abs(g.beatW - b) < 0.5, "and fits again")
        if let m = g.menu(for: ev(.rightMouseDown, at(3.5, p2))) {
            check(m.items.first?.title == "Delete" && a.picked.count == 1, "a two-finger click offers Delete first")
            m.items.first.map { _ = $0.target?.perform($0.action) }
            check(a.gridNotes.isEmpty, "and it deletes")
        } else {
            check(false, "the grid has a menu")
        }
        a.loopSection = false
        a.reload(jump: 0)
        a.play(from: 0)
        await wait(0.1)
        a.skipAhead()
        await wait(0.1)
        let second = a.song.placed[1].start
        check(a.engine.beat() >= second, "next goes to where the next block starts", "\(a.engine.beat())")
        a.skipBack()
        await wait(0.1)
        check(a.engine.beat() < 1 && a.playing, "previous goes back one while playing")
        await wait(0.9)
        a.stop()
        await wait(0.1)
        let was = a.engine.beat()
        a.skipBack()
        await wait(0.15)
        check(
            a.playing && a.engine.beat() < 0.6, "previous while paused starts from the top",
            String(format: "from %.2f to %.2f", was, a.engine.beat()))
        a.stop()
        a.loopSection = true
        a.reload(jump: 0)
        // The keyboard sliding in and out must not push the notes out of sight.
        a.setNotes([
            GridNote(lane: a.lane?.id ?? newID(), time: 1, pitch: 40, length: 1, exact: true),
            GridNote(lane: a.lane?.id ?? newID(), time: 2, pitch: 50, length: 1, exact: true),
        ])
        await wait(0.2)
        g.center()
        for _ in 0..<2 {
            a.keysOpen = true
            await wait(0.7)
            a.keysOpen = false
            await wait(0.7)
        }
        check(g.notesInView, "the keyboard doesn't push your notes away")
        if let s = g.enclosingScrollView?.superview?.subviews.compactMap({ $0 as? VelocityLane }).first {
            let v = a.gridNotes[0].velocity
            let p = CGPoint(x: KeyNames.width + g.beatW + 1, y: 12)
            func e(_ t: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(
                    with: t, location: s.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: w.windowNumber, context: nil, eventNumber: 9000, clickCount: 1, pressure: 1)!
            }
            s.mouseDown(with: e(.leftMouseDown))
            s.mouseUp(with: e(.leftMouseUp))
            check(
                a.gridNotes[0].velocity > v && a.gridNotes.count == 2, "drag in the velocity lane",
                String(format: "%.2f to %.2f", v, a.gridNotes[0].velocity))
        } else {
            check(false, "the velocity lane is there")
        }
        await others(a)
        await previews(a)
        let u = a.store!.url
        a.saveNow()
        if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }
        print(failures == 0 ? "all passed" : "\(failures) failed")
        fflush(stdout)
        exit(0)
    }

    /// The same for drums, automation, takes and tuning.
    static func others(_ a: AppModel) async {
        var n = 1000
        func ev(_ g: NSView, _ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int, _ m: NSEvent.ModifierFlags) -> NSEvent {
            n += 1
            return NSEvent.mouseEvent(
                with: t, location: g.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: g.window!.windowNumber, context: nil, eventNumber: n, clickCount: clicks, pressure: 1)!
        }
        func click(_ g: NSView, _ p: CGPoint, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1) async {
            g.mouseDown(with: ev(g, .leftMouseDown, p, clicks, m))
            g.mouseUp(with: ev(g, .leftMouseUp, p, clicks, m))
            await wait(0.06)
        }
        func double(_ g: NSView, _ p: CGPoint) async {
            await click(g, p)
            await click(g, p, clicks: 2)
        }
        func drag(_ g: NSView, _ p: CGPoint, _ q: CGPoint, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1, steps: Int = 10) async {
            g.mouseDown(with: ev(g, .leftMouseDown, p, clicks, m))
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                g.mouseDragged(with: ev(g, .leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t), 1, m))
            }
            g.mouseUp(with: ev(g, .leftMouseUp, q, 1, m))
            await wait(0.06)
        }
        func shows(_ g: NSView, _ what: String) {
            guard let v = g.enclosingScrollView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else {
                check(false, what)
                return
            }
            v.cacheDisplay(in: v.bounds, to: r)
            var k = 0
            for x in stride(from: 4, to: r.pixelsWide, by: 9) {
                for y in stride(from: 4, to: r.pixelsHigh, by: 9) {
                    if (r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.saturationComponent ?? 0) > 0.3 { k += 1 }
                }
            }
            check(k > 8, what, "\(k) coloured spots")
        }

        // Drums
        a.tab = .notes
        a.pane = .steps
        for t in a.song.parts where t.kind == .drums { a.deleteTrack(t.id) }
        a.addTrack(.drums)
        await wait(0.2)
        a.addDrum(36, "Kick")
        a.addDrum(42, "Closed hat")
        await wait(0.4)
        if let g = a.surface as? RackCanvas, let r0 = g.s.rows.firstIndex(where: { $0.pitch == 36 && $0.kind == .steps }) {
            let one = RackView.row + RackView.gap
            let sw = 0.25 * g.beatW
            func at(_ r: Int, _ k: Double, _ up: CGFloat = 0.5) -> CGPoint {
                let x = (CGFloat(k) + 0.5) * sw
                let y = CGFloat(r + r0) * one + 2 + (RackView.row - 4) * up
                return CGPoint(x: x, y: y)
            }
            func steps(_ r: Int) -> [Int] { g.s.rows[r + r0].rhythm.hits.map { Int(($0.time * 4).rounded()) } }
            await click(g, at(0, 0))
            check(steps(0) == [0], "drums: a click adds a hit")
            await drag(g, at(1, 0), at(1, 7), steps: 3)
            check(steps(1) == Array(0...7), "drums: a quick stroke skips nothing", "\(steps(1))")
            shows(g, "drums: hits are drawn")
            await drag(g, at(0, 0), at(0, 4))
            check(steps(0) == [4], "drums: drag moves a hit", "\(steps(0))")
            await drag(g, at(0, 4), at(0, 10), [.option])
            check(steps(0) == [4, 10], "drums: Option-drag copies it", "\(steps(0))")
            let v = g.s.rows[r0].rhythm.hits[0].velocity
            await drag(g, at(0, 4, 0.8), at(0, 4, 0.3))
            check(
                steps(0) == [4, 10] && g.s.rows[r0].rhythm.hits[0].velocity > v, "drums: drag up is stronger",
                String(format: "%.2f to %.2f", v, g.s.rows[r0].rhythm.hits[0].velocity))
            g.mouseDown(with: ev(g, .leftMouseDown, at(0, 4, 0.9), 1, []))
            g.mouseDragged(with: ev(g, .leftMouseDragged, CGPoint(x: at(0, 4).x + 6, y: at(0, 4, 0.9).y + 2), 1, []))
            g.mouseUp(with: ev(g, .leftMouseUp, at(0, 4, 0.9), 1, []))
            await wait(0.06)
            check(steps(0) == [10] && steps(1).count == 8, "drums: a wobbly click takes only that hit", "\(steps(0))")
            g.mouseMoved(with: ev(g, .mouseMoved, at(1, 3), 0, []))
            _ = g.beginErase()
            g.mouseMoved(with: ev(g, .mouseMoved, at(1, 4), 0, []))
            g.endErase()
            await wait(0.06)
            check(steps(1) == [0, 1, 2, 5, 6, 7], "drums: hold Delete and sweep", "\(steps(1))")
            a.undo()
            await wait(0.06)
            check(steps(1).count == 8, "drums: one sweep is one undo")
        } else {
            check(false, "the drum grid is on screen")
        }

        // Playlist
        a.edit {
            $0.pin()
            $0.arrangement = []
        }
        await wait(0.3)
        func canvas(_ v: NSView) -> PlaylistCanvas? { (v as? PlaylistCanvas) ?? v.subviews.lazy.compactMap { canvas($0) }.first }
        if let g = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })?.contentView.flatMap(canvas) {
            func at(_ bar: Double, _ row: Int) -> CGPoint {
                CGPoint(x: (bar - 1 + 0.4) * 4 * g.beatW, y: PlaylistCanvas.ruler + (CGFloat(row) + 0.5) * PlaylistCanvas.row)
            }
            func list() -> [String] { a.song.placed.map { "\(Int($0.start / 4) + 1)r\($0.use.row ?? 0)x\(Int($0.length / 4))" }.sorted() }
            let L = a.section!.bars
            await click(g, at(2, 0))
            check(list().isEmpty, "playlist: a click on nothing places nothing")
            await double(g, at(1, 0))
            check(list() == ["1r0x\(L)"], "playlist: a double-click places the pattern", "\(list())")
            shows(g, "playlist: blocks are drawn")
            await drag(g, at(1, 0), at(3, 1))
            check(list() == ["3r1x\(L)"], "playlist: drag moves it", "\(list())")
            await drag(g, at(3, 1), at(3, 0), [.option])
            check(list() == ["3r0x\(L)", "3r1x\(L)"], "playlist: Option-drag copies, also on top of each other", "\(list())")
            a.undo()
            await wait(0.06)
            check(list() == ["3r1x\(L)"], "playlist: one drag is one undo", "\(list())")
            let end = CGPoint(x: Double(2 + L) * 4 * g.beatW - 3, y: at(1, 1).y)
            await drag(g, end, CGPoint(x: end.x + 8 * g.beatW, y: end.y))
            check(list() == ["3r1x\(L + 2)"], "playlist: the right edge repeats it", "\(list())")
            a.change(blocks: g.picked, label: "x") {
                $0.variation.transpose = 3
                $0.muted = true
            }
            await wait(0.06)
            _ = g.copyOut()
            _ = g.pasteIn()
            await wait(0.06)
            check(
                a.song.arrangement.count == 2
                    && a.song.arrangement.allSatisfy { $0.variation.transpose == 3 && $0.muted == true && $0.span != nil },
                "playlist: a pasted block is the same block")
            _ = g.pickEverything()
            check(g.dropSelection() && a.song.arrangement.isEmpty, "playlist: Delete removes it")
        } else {
            check(false, "the playlist is on screen")
        }
        if let g = a.playlist, let id = a.sectionID {  // the front edge and the loop
            func at(_ bar: Double, _ row: Int) -> CGPoint {
                CGPoint(
                    x: (bar - 1) * 4 * g.beatW,
                    y: row < 0 ? g.visibleRect.minY + 8 : PlaylistCanvas.ruler + (CGFloat(row) + 0.5) * PlaylistCanvas.row)
            }
            a.edit { $0.arrangement = [SectionUse(section: id, at: 0, row: 0, span: 32)] }
            await wait(0.1)
            let from = CGPoint(x: 2, y: at(1, 0).y)
            await drag(g, from, CGPoint(x: from.x + 12 * g.beatW, y: from.y))
            let b = a.song.placed[0]
            check(
                b.start == 12 && b.end == 32 && b.origin <= 12, "playlist: the left edge cuts the front, the music stays",
                "\(b.start) \(b.end) \(b.skip)")
            await drag(g, at(2.2, -1), at(3.6, -1))
            check(a.loopRange == 4...12, "playlist: a drag across the bar numbers loops", "\(String(describing: a.loopRange))")
            await drag(g, at(4, -1), at(5, -1))
            check(a.loopRange == 4...16, "playlist: pull the end of the loop", "\(String(describing: a.loopRange))")
            await click(g, at(6.3, -1))
            await wait(0.1)
            check(
                abs(a.engine.beat() - 20) < 0.01 && a.loopRange == 4...16, "playlist: a click there moves the playhead",
                "\(a.engine.beat())")
            a.loop(nil)
            a.loopSection = true
            a.reload(jump: 0)
        }
        a.trackID = a.song.parts.first { $0.kind == .instrument }!.id

        // Automation
        a.tab = .automation
        await wait(0.4)
        if let g = a.surface as? CurveCanvas {
            func at(_ b: Double, _ v: Double) -> CGPoint { CGPoint(x: b * g.beatW, y: 9 + (1 - v) * (g.bounds.height - 18)) }
            func pts() -> [String] { g.s.points.map { String(format: "%g:%.2f", $0.beat, $0.value) } }
            await click(g, at(2, 0.5))
            check(pts().isEmpty, "automation: a click on nothing adds nothing")
            await double(g, at(2, 0.5))
            await double(g, at(6, 0.8))
            check(pts() == ["2:0.50", "6:0.80"], "automation: double-click adds", "\(pts())")
            shows(g, "automation: the line is drawn")
            await click(g, at(2, 0.5))
            check(pts().count == 2 && g.picked == [0], "automation: a click selects, and deletes nothing")
            await drag(g, at(2, 0.5), at(3, 0.3))
            check(pts() == ["3:0.30", "6:0.80"], "automation: drag a point", "\(pts())")
            let mid = AutomationLane(target: "", points: g.s.points).value(at: 4.5)!
            await drag(g, at(4.5, mid), at(4.5, mid + 0.1))
            check(pts() == ["3:0.40", "6:0.90"], "automation: drag the line, both ends follow", "\(pts())")
            await drag(g, at(8, 0.05), at(1, 0.98))
            check(g.picked.count == 2, "automation: a box selects")
            check(g.dropSelection() && g.s.points.isEmpty, "automation: Delete clears the selection")
            a.undo()
            await wait(0.06)
            check(pts().count == 2, "automation: and it comes back")
            await click(g, at(9, 0.1))
            g.mouseDown(with: ev(g, .leftMouseDown, at(8, 0.2), 2, []))
            for i in 1...60 {
                let t = Double(i) / 60
                g.mouseDragged(with: ev(g, .leftMouseDragged, at(8 + 6 * t, 0.2 + 0.6 * sin(t * .pi)), 1, []))
            }
            g.mouseUp(with: ev(g, .leftMouseUp, at(14, 0.2), 1, []))
            await wait(0.06)
            let c = AutomationLane(target: "", points: g.s.points)
            let off = stride(from: 8.3, to: 13.7, by: 0.2).map { abs(c.value(at: $0)! - (0.2 + 0.6 * sin(($0 - 8) / 6 * .pi))) }.max()!
            check(
                off < 0.04 && g.s.points.count < 26, "automation: a drawn curve is kept, simply",
                String(format: "%d points, %.3f off", g.s.points.count, off))
            await double(g, at(3, 0.4))
            check(!g.s.points.contains { $0.beat == 3 }, "automation: double-click deletes a point")
        } else {
            check(false, "automation is on screen")
        }
        a.tab = .notes
        a.pane = .roll

        // Takes: two notes sung into one file, used as two takes.
        a.addTrack(.audio)
        var ph = 0.0
        let vox = (0..<(48000 * 12)).map { i -> Float in
            let t = Double(i) / 48000
            let f = t - t.rounded(.down)
            ph += 440 * pow(2, ((Int(t) % 2 == 0 ? 60.3 : 64.3) - 69) / 12) / 48000 * 2 * .pi
            return Float((sin(ph) + 0.4 * sin(2 * ph)) * 0.3 * min(1, f * 14) * max(0, min(1, (0.9 - f) * 14)))
        }
        let wav = AppModel.home.appendingPathComponent("hands.wav")
        try? AudioFiles.write([vox], to: wav)
        a.importAudio(wav)
        a.editPart { p, _ in
            p.clips[0].start = 1
            p.clips[0].length = 8
        }
        await wait(0.8)
        if let g = a.surface as? ClipCanvas, let c0 = a.part?.clips.first {
            func x(_ b: Double) -> CGFloat { b * g.beatW }
            func c() -> AudioClip { a.part!.clips[0] }
            let y: CGFloat = 80
            shows(g, "takes: the sound is drawn")
            await drag(g, CGPoint(x: x(4), y: 10), CGPoint(x: x(6), y: 10))
            check(c().start == 3 && c().length == 8, "takes: drag the bar to move", "\(c().start)")
            a.undo()
            await wait(0.06)
            await drag(g, CGPoint(x: x(1) + 3, y: 10), CGPoint(x: x(3) + 3, y: 10))
            check(
                c().start == 3 && c().length == 6 && abs(c().takes[0].offset - 2 * 60 / c0.tempo) < 0.001,
                "takes: trim the start, the sound stays put", String(format: "%.2f", c().takes[0].offset))
            a.undo()
            await wait(0.06)
            await drag(g, CGPoint(x: x(9) - 3, y: 10), CGPoint(x: x(7) - 3, y: 10))
            check(c().length == 6, "takes: trim the end")
            a.undo()
            await wait(0.06)
            await drag(g, CGPoint(x: x(3), y: y + 40), CGPoint(x: x(5), y: y + 40))
            check(g.range == 2...4, "takes: drag across selects a stretch", "\(String(describing: g.range))")
            check(
                g.dropSelection() && a.part?.clips.count == 2 && a.part?.clips.map(\.start) == [1, 5], "takes: Delete cuts it out",
                "\(a.part?.clips.map(\.start) ?? [])")
            a.undo()
            await wait(0.06)
            g.mouseMoved(with: ev(g, .mouseMoved, CGPoint(x: x(1) + 20, y: 40), 0, []))
            await drag(g, CGPoint(x: x(1) + 11, y: 36), CGPoint(x: x(2) + 11, y: 36))
            check(abs(c().fadeIn - 60 / c0.tempo) < 0.05, "takes: drag the corner to fade in", String(format: "%.2f s", c().fadeIn))
            a.undo()
            a.editPart { p, _ in
                var q = p.clips[0]
                q.takes = [Take(name: "Take 1", file: q.takes[0].file, offset: 0), Take(name: "Take 2", file: q.takes[0].file, offset: 1)]
                q.comp = [CompSpan(start: 0, take: q.takes[0].id)]
                p.clips[0] = q
            }
            await wait(0.2)
            let h = (g.view.height - 27) / 2
            await drag(g, CGPoint(x: x(4), y: 27 + h * 1.5), CGPoint(x: x(6), y: 27 + h * 1.5))
            check(c().comp.map(\.start) == [0, 3, 5], "takes: drag across a take to use it there", "\(c().comp.map(\.start))")
            await drag(g, CGPoint(x: x(4), y: 27 + h * 0.5), CGPoint(x: x(3), y: 27 + h * 0.5))
            check(c().comp.map(\.start) == [0, 2, 5], "takes: drag the join between takes", "\(c().comp.map(\.start))")
            _ = g.dropSelection()
            check(a.part?.clips.count == 1, "takes: Delete never drops a recording you didn't select")
        } else {
            check(false, "the takes are on screen")
        }

        // Tuning
        a.tuning = true
        await wait(1.6)
        if let g = a.surface as? TuneCanvas, g.s.notes.count > 3 {
            func mid(_ i: Int) -> CGPoint {
                let n = g.s.notes[i]
                let k = g.s.clip.tempo / 60
                let hi = (g.s.notes.map(\.pitch) + g.s.goals).max()!
                let _ = hi
                for y in stride(from: CGFloat(2), to: g.bounds.height, by: 3) {
                    let p = CGPoint(x: (g.s.clip.start + (n.start + n.end) / 2 * k) * g.beatW, y: y)
                    if g.find(p) == i { return CGPoint(x: p.x, y: y + 6) }
                }
                return .zero
            }
            shows(g, "tuning: the notes are drawn")
            let was = g.s.goals[1]
            let p = mid(1)
            let rh = max(18, g.view.height / 12)
            await drag(g, p, CGPoint(x: p.x, y: p.y - rh * 2))
            await wait(0.1)
            check(
                abs(g.s.goals[1] - (was + 2).rounded()) < 1.01 && g.s.goals[1] == g.s.goals[1].rounded()
                    && a.part?.clips[0].tuning.on == true, "tuning: drag a note up", String(format: "%.1f to %.1f", was, g.s.goals[1]))
            await double(g, mid(1))
            await wait(0.1)
            check(a.part?.clips[0].tuning.edits.isEmpty == true, "tuning: double-click puts it back")
        } else {
            check(false, "the sung notes are on screen")
        }
        a.tuning = false
        try? FileManager.default.removeItem(at: wav)

        // A first take that begins two bars late.
        let was = a.store!.url
        a.saveNow()
        a.create(Starter.all[0])
        if was.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: was) }
        a.addTrack(.instrument, preset: "Grand Piano")
        a.edit { $0.tempo = 240 }
        a.countIn = false
        a.record()
        while a.engine.beat() < 8.4 { await wait(0.01) }
        for p in [60, 64, 67, 72] {
            a.down(p, 0.8, host: HostTime.now)
            await wait(0.2)
            a.up(p, host: HostTime.now)
            await wait(0.05)
        }
        a.stop()
        await wait(0.2)
        check(
            a.gridNotes.count == 4 && (a.gridNotes.first?.time ?? 9) < 1 && (a.section?.bars ?? 9) <= 2,
            "recording: bars spent getting ready aren't kept",
            String(format: "starts at %.2f, %d bars", a.gridNotes.first?.time ?? -1, a.section?.bars ?? 0))
    }

    /// How quickly the busiest songs answer while you drag, playing at the same time.
    static func speed(_ a: AppModel) async {
        var worst = 0.0
        a.panel = .claude
        a.panelOpen = true
        for st in Starter.all where ["Drum & bass", "Trap", "Cinematic", "Rock"].contains(st.name) {
            a.create(st)
            guard
                let t = a.song.tracks.filter({ $0.kind == .instrument }).max(by: { x, y in
                    a.trackID = x.id
                    let n = a.gridNotes.count
                    a.trackID = y.id
                    return n < a.gridNotes.count
                })
            else { continue }
            a.pane = .roll
            a.trackID = t.id
            a.play(from: 0)
            await wait(0.8)
            guard let g = a.grid, let w = g.window, let n = a.gridNotes.first, let i = g.state.rows.firstIndex(of: n.pitch) else {
                check(false, "\(st.name) has a grid")
                continue
            }
            func ev(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(
                    with: t, location: g.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let p = CGPoint(x: (n.time + 0.1) * g.beatW, y: (CGFloat(i) + 0.5) * g.rowH)
            g.mouseDown(with: ev(.leftMouseDown, p))
            var ms: [Double] = []
            var wall: [Double] = []
            func cpu() -> Double {
                var t = timespec()
                clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
                return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
            }
            // Processor time, because the clock also counts waiting for the screen's next refresh.
            for k in 1...40 {
                let t0 = cpu()
                let w0 = CACurrentMediaTime()
                g.mouseDragged(
                    with: ev(.leftMouseDragged, CGPoint(x: p.x + CGFloat(k % 8) * 0.25 * g.beatW + 6, y: p.y + CGFloat(k % 5) * g.rowH)))
                w.displayIfNeeded()
                await Task.yield()
                RunLoop.main.run(mode: .default, before: Date())
                wall.append((CACurrentMediaTime() - w0) * 1000)
                await wait(0.012)
                ms.append((cpu() - t0) * 1000)
            }
            g.mouseUp(with: ev(.leftMouseUp, p))
            a.stop()
            let q = ms.sorted()
            let mean = ms.reduce(0, +) / Double(ms.count)
            worst = max(worst, mean)
            print(
                String(
                    format: "%@, %d notes: %.1f ms of work per step on average, everything included, %.1f at worst", st.name,
                    a.gridNotes.count, mean, q[36]))
            let u = a.store!.url
            a.saveNow()
            if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }
        }
        a.create(Starter.all.first { $0.name == "Pop" }!)
        a.trackID = a.song.tracks.first { $0.kind == .drums }!.id
        var slow = 0.0
        for k in Library.presets.filter(\.isDrums).prefix(8) {
            let t0 = CACurrentMediaTime()
            a.choose(k)
            let main = (CACurrentMediaTime() - t0) * 1000
            a.engine.flush()
            let all = (CACurrentMediaTime() - t0) * 1000
            slow = max(slow, all)
            print(String(format: "%@: %.0f ms, %.0f of them blocking", k.name, all, main))
        }
        check(slow < 400, "a new kit is ready at once", String(format: "%.0f ms", slow))
        let u = a.store!.url
        a.saveNow()
        if u.path.hasPrefix(AppModel.home.path) { try? FileManager.default.removeItem(at: u) }
        check(worst < 15, "dragging keeps up with the screen", String(format: "%.1f of 16.7 ms", worst))
        print(failures == 0 ? "all passed" : "\(failures) failed")
        fflush(stdout)
        exit(0)
    }

    /// Photographs every screen, in light and dark.
    /// Photographs a vocal pattern of a given song, for looking at how singing works on screen.
    /// Walks through a real song (COMPOSR_OPEN, a copy) and photographs what its owner sees on the way.
    static func look(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        await wait(1)
        func shot(_ n: String, _ w: NSWindow? = nil) async {
            await wait(0.6)
            guard let w = w ?? main, let v = w.contentView?.superview ?? w.contentView,
                let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)
            else {
                print("no window")
                return
            }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(n + ".png"))
            print("shot", n)
            fflush(stdout)
        }
        func page(_ n: String, _ w: CGFloat, _ h: CGFloat, _ v: some View) async {
            let x = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: w, height: h), styleMask: [.titled], backing: .buffered, defer: false)
            x.isReleasedWhenClosed = false
            x.contentView = NSHostingView(rootView: v.environment(a).background(Look.desk))
            x.orderFrontRegardless()
            await shot(n, x)
            x.close()
        }
        if let w = main { w.setContentSize(NSSize(width: 1470, height: 829)) }
        NSApp.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["COMPOSR_LOOK"] == "light" ? .aqua : .darkAqua)
        a.browsing = false
        a.panelOpen = false
        await shot("00-start")
        if let u = ProcessInfo.processInfo.environment["COMPOSR_OPEN"] { a.open(URL(fileURLWithPath: u)) }
        await wait(1.5)
        await shot("01-opened")
        atOnce { a.assistant.open = true }
        await wait(1)
        await shot("02-claude")
        atOnce { a.assistant.open = false }
        for (i, x) in a.song.sections.filter({ $0.parts.values.contains { !$0.clips.isEmpty } }).prefix(4).enumerated() {
            a.open(pattern: x.id)
            a.pane = .steps
            await wait(1.2)
            await shot("1\(i)-voices-\(x.name)")
            a.pane = .roll
            await shot("1\(i)-audio-\(x.name)")
            a.tuning = true
            await wait(3)
            await shot("1\(i)-pitch-\(x.name)")
            a.tuning = false
        }
        atOnce { a.inspecting = true }
        a.side = .part
        await wait(3)
        await shot("20-channel-voice")
        await page("22-voice-panel", 330, 2900, Inspector())
        if let t = a.track { await page("23-voice-effects", 330, 2600, Form { EffectSettings(track: t) }.formStyle(.grouped)) }
        atOnce { a.inspecting = false }
        atOnce { a.writing = true }
        a.singing = false
        do {
            let l = (a.song.lyrics ?? "").components(separatedBy: "\n")
            if l.count > 8 {
                a.assistant.words = [
                    .init(kind: "replace", line: 6, items: ["an idea for this line", "another one that's a little longer"], about: l[6]),
                    .init(kind: "next", line: 8, items: ["what could come next", "or this instead"], about: l[8]),
                ]
            }
        }
        await shot("21-lyrics")
        a.assistant.words = []
        a.singing = true
        await shot("22-sing")
        a.singing = false
        atOnce { a.writing = false }
        a.screen = .mix
        await shot("30-mixer")
        a.screen = .song
        if let g = a.song.parts.first(where: { $0.kind == .instrument }) {
            a.open(pattern: a.song.sections[1].id)
            a.trackID = g.id
            a.pane = .roll
            await shot("31-roll")
            atOnce { a.inspecting = true }
            a.side = .sound
            await shot("32-sound")
            atOnce { a.inspecting = false }
            a.pane = .steps
            await shot("33-steps")
        }
        a.newVocalPattern()
        await shot("40-new-vocal")
        a.addVoice()
        a.pane = .roll
        await shot("41-empty-voice")
        a.recordingTo = a.trackID
        a.liveTape = (0..<900).map { (i: Int) -> Float in
            let x = Double(i)
            let fast = abs(sin(x / 9))
            let slow = abs(sin(x / 70))
            return Float(fast * slow * 0.4)
        }
        a.recording = .audio
        await shot("42-singing")
        a.recording = nil
        a.liveTape = []
        a.pane = .steps
        await page("50-versions", 900, 520, VersionsView())
        await page("51-export", 560, 520, ExportView())
        await page("52-settings", 540, 700, SettingsView())
        await page("53-tempo", 320, 440, SongSettings())
        atOnce { a.assistant.open = true }
        a.assistant.chat.ask("slow")
        await wait(5.4)
        await shot("55-working")
        a.assistant.chat.cancel()
        atOnce { a.assistant.open = false }
        if let u = a.song.placed.first(where: { a.song.section($0.use.section)?.name == "Producer Tag" }) {
            let f = await a.saveSample(block: u.use.id)
            let x = f.flatMap { try? AudioFiles.read($0) }
            print("tag", f?.lastPathComponent ?? "-", x?.seconds ?? 0)
        }
        atOnce { a.browsing = true }
        a.browser.kind = .samples
        await wait(1)
        await shot("60-samples")
        a.browser.kind = .sounds
        await shot("61-sounds")
        if let w = main {
            w.setContentSize(NSSize(width: 960, height: 600))
            await shot("62-small")
            atOnce { a.assistant.open = true }
            await shot("63-small-claude")
        }
        exit(0)
    }
    static func shots(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let only = ProcessInfo.processInfo.environment["COMPOSR_LOOK"]
        a.onlyKeyNotes = false
        if let w = main, let v = NSScreen.main?.visibleFrame {
            w.setFrame(NSRect(x: v.minX, y: v.minY, width: min(1400, v.width), height: min(880, v.height)), display: true)
        }
        for dark in [true, false] where only == nil || (only == "dark") == dark {
            let look = NSAppearance(named: dark ? .darkAqua : .aqua)
            NSApp.appearance = look
            main?.appearance = look
            func shot(_ n: String, _ w: NSWindow? = nil) async {
                await wait(0.45)
                guard let w = w ?? NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
                    let v = w.contentView?.superview ?? w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)
                else {
                    print("no window for \(n)")
                    return
                }
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(
                    to: dir.appendingPathComponent((dark ? "dark-" : "light-") + n + ".png"))
                print("shot", n)
                fflush(stdout)
            }
            a.browsing = true
            a.showStart = true
            await wait(0.4)
            await shot("1-start")
            a.newSong()
            await shot("2-new-beat")
            _ = await a.assistant.handle(
                "change",
                [
                    "why": "Test", "sure": true,
                    "do": [
                        ["op": "song", "tempo": 144, "key": "E minor"], ["op": "edit_pattern", "bars": 2, "name": "Drums"],
                        [
                            "op": "drums", "track": "Drums",
                            "lines": [
                                "Kick": "X.........x.....|X..x......x.....", "Clap": "........X.......",
                                "Closed hat": "x.o.x.o.x.o.x.o.|x.o.x.3.x.o.x...",
                            ],
                        ], ["op": "add_pattern", "name": "Melody", "bars": 4, "chords": "Em9 | Em9 | Cmaj7 | Am9"],
                        ["op": "add_track", "name": "Guitar", "sound": "Nylon Guitar"],
                        ["op": "add_track", "name": "808", "sound": "808 Sub"],
                        [
                            "op": "notes", "track": "Guitar", "pattern": "Melody",
                            "notes":
                                "1:1 E3 3 v76, 1:1.5 F#4 1 v108, 1:2.5 G4 1.5 v114, 1:4.5 B4 2 v95, 2:3 A4 0.5 v70, 2:3.5 G4 2 v102, 3:1 C3 3 v76, 3:2 E4 1.5 v112, 3:3.5 D4 0.5 v66, 4:1 A2 3 v79, 4:1.5 E4 1 v104, 4:2.5 C4 2.5 v89",
                        ],
                        [
                            "op": "notes", "track": "808", "pattern": "Melody",
                            "notes":
                                "1:1 E1 2.5 v114, 1:3.5 E1 1, 2:1 E1 0.75, 2:1.75 B1 1.5, 3:1 C2 2.5, 3:3.5 G1 1, 4:1 A1 1.5, 4:2.5 A1 1.5",
                        ],
                        [
                            "op": "playlist",
                            "blocks": [
                                ["pattern": "Melody", "bar": 1, "bars": 16, "row": 1], ["pattern": "Drums", "bar": 5, "bars": 8, "row": 2],
                                ["pattern": "Melody", "bar": 9, "bars": 4, "row": 3, "transpose": 12],
                            ],
                        ],
                    ],
                ], "Claude")
            await wait(5.2)
            await shot("3-steps")
            do {
                let was = a.song
                let t = a.song.parts.first { $0.kind == .drums }!.id
                a.loop(16...48)
                a.solo(t, pad: 42)
                a.solo(t, pad: 36)
                a.edit {
                    $0.pin()
                    if let id = $0.arrangement.first?.id { $0.pullFront(of: id, to: 8) }
                }
                await shot("12-loop-solo")
                a.loop(nil)
                a.edit { $0 = was }
                a.loopSection = true
                a.reload(jump: 0)
            }
            a.open(pattern: a.song.sections[1].id)
            a.trackID = a.song.parts.first { $0.name == "Guitar" }!.id
            await shot("4-rack-melody")
            a.pane = .roll
            await shot("5-roll")
            a.keysOpen = true
            await shot("6-keys")
            a.keysOpen = false
            a.edit {
                $0.lyrics =
                    "[Verse]\nwalking home alone at night\ncity's cold but I'm alright\nevery window's got a face\nnone of them know my name\n\n[Hook]\nhold on"
            }
            a.assistant.words = [
                .init(
                    kind: "next", line: 4,
                    items: ["still I leave the light on, just in case", "guess I'm only passing through this place"],
                    about: "none of them know my name")
            ]
            a.writing = true
            await shot("7-lyrics")
            a.writing = false
            a.inspecting = true
            a.side = .sound
            await shot("8-sound")
            a.inspecting = false
            a.screen = .mix
            await shot("9-mixer")
            a.screen = .song
            a.tab = .automation
            await shot("10-automation")
            a.tab = .notes
            a.pane = .steps
            do {
                let w = a.writing
                let l = a.song.lyrics
                a.edit {
                    $0.lyrics =
                        "[Verse]\n▸1.1 walking home alone at night\n▸3.1 city's cold but I'm alright\n▸5.1 every window's got a face\n▸7.1 none of them know my name\n\n[Hook]\n▸9.1 hold on"
                }
                a.writing = true
                a.singing = false
                await shot("26-timed")
                a.singing = true
                a.loopSection = false
                a.reload(jump: 9)
                a.play(from: 9)
                await wait(0.6)
                await shot("27-sing")
                a.stop()
                a.singing = false
                a.writing = w
                a.edit { $0.lyrics = l }
                a.loopSection = true
            }
            a.browser.kind = .samples
            await wait(0.3)
            if let f = SampleFile.list(URL(fileURLWithPath: SampleIndex.onThisMac.first { $0.name == "Loops" }?.path ?? "/nowhere")).first(
                where: { !$0.folder })
            {
                Preview.shared.play(f.url.path)
            } else {
                Preview.shared.play("Grand Piano")
                await wait(1)
            }
            await shot("11-samples")
            a.browser.kind = .sounds
            a.addTrack(.audio)
            a.pane = .roll
            await shot("14-voice")
            // A made-up vocal: a few slightly sharp notes with vibrato.
            var ph = 0.0
            let tune = [60.3, 63.2, 67.25, 65.3, 63.2, 60.3, 58.35, 60.2]
            let vox = (0..<(48000 * 8)).map { i -> Float in
                let t = Double(i) / 48000
                let k = Int(t)
                let f = t - Double(k)
                let m = tune[k] + 0.25 * sin(t * 33) * min(1, f * 3)
                ph += 440 * pow(2, (m - 69) / 12) / 48000 * 2 * .pi
                return Float((sin(ph) + 0.5 * sin(2 * ph) + 0.3 * sin(3 * ph)) * 0.22 * min(1, f * 12) * min(1, (0.93 - f) * 14).clamped0)
            }
            let wav = AppModel.home.appendingPathComponent("vox.wav")
            try? AudioFiles.write([vox], to: wav)
            a.importAudio(wav)
            a.editPart { p, _ in
                guard var c = p.clips.first, let t = c.takes.first else { return }
                c.takes = [
                    Take(name: "Take 1", file: t.file, offset: 0), Take(name: "Take 2", file: t.file, offset: 0.4),
                    Take(name: "Take 3", file: t.file, offset: 0.8),
                ]
                c.comp = [
                    CompSpan(start: 0, take: c.takes[0].id), CompSpan(start: 5, take: c.takes[2].id),
                    CompSpan(start: 9, take: c.takes[1].id),
                ]
                p.clips[0] = c
            }
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
                let f = w.frame
                let id = a.trackID
                w.setContentSize(NSSize(width: 960, height: 600))
                await shot("17-small-voice")
                a.trackID = a.song.parts.first { $0.kind == .instrument }!.id
                a.inspecting = true
                await shot("18-small-piano")
                a.inspecting = false
                a.trackID = id
                w.setFrame(f, display: true)
            }
            // Assistants: ideas on offer, a change just made, the panel, and the settings pages.
            do {
                let t = a.trackID
                a.create(Starter.all.first { $0.name == "Trap" }!, named: "Night Drive")
                a.trackID = a.song.parts[0].id
                await wait(0.8)
                a.assistant.open = true
                await wait(0.5)
                _ = await a.assistant.handle(
                    "change",
                    [
                        "why": "Added an open hat before the snare",
                        "do": [["op": "drums", "track": "Drums", "lines": ["Open hat": "......x........."]]],
                    ], "Claude")
                await shot("19-changed")
                _ = await a.assistant.handle(
                    "suggest",
                    [
                        "title": "Hi-hats for the verse",
                        "options": [
                            [
                                "name": "Triplet rolls",
                                "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "x.x.x.3.x.x.x.6."]]],
                            ], ["name": "Laid back", "do": [["op": "groove", "track": "Drums", "preset": "Laid back"]]],
                            [
                                "name": "Half as many",
                                "do": [["op": "drums", "track": "Drums", "lines": ["Closed hat": "x...x...x...x.3."]]],
                            ],
                        ],
                    ], "Claude")
                a.assistant.tryOut(0)
                a.stop()
                await shot("20-ideas")
                func page(_ n: String, _ w: CGFloat, _ h: CGFloat, _ v: some View) async {
                    let x = NSWindow(
                        contentRect: NSRect(x: -3000, y: 0, width: w, height: h), styleMask: [.titled], backing: .buffered, defer: false)
                    x.appearance = look
                    x.isReleasedWhenClosed = false
                    x.contentView = NSHostingView(
                        rootView: v.environment(a).environment(\.colorScheme, dark ? .dark : .light).background(Look.desk))
                    x.orderFrontRegardless()
                    await shot(n, x)
                    x.close()
                }
                await shot("21-panel")
                YouTube.shared.wanted = true
                await shot("30-youtube-card")
                YouTube.shared.wanted = false
                a.assistant.open = false
                await page("22-ai-settings", 540, 560, AssistantSettings())
                await page("23-help", 560, 700, HelpView())
                await page("24-tempo", 320, 440, SongSettings())
                await page("28-reference", 580, 500, ReferenceView())
                if let h = References.recent().first { await page("29-reference-heard", 580, 500, ReferenceView(h)) }
                YouTube.shared.signIn()
                if let yw = NSApp.windows.first(where: { $0.title == "Sign In to YouTube" }) {
                    yw.appearance = look
                    await shot("31-youtube-window", yw)
                    yw.close()
                }
                a.assistant.dismiss()
                if let u = a.recents.first(where: { $0.lastPathComponent.hasPrefix("Untitled") }) {
                    a.open(u)
                    if let t, a.song.track(t) != nil {
                        a.trackID = t
                        a.pane = .roll
                    }
                }
            }
            await shot("15-takes")
            a.tuning = true
            a.inspecting = true
            a.side = .part
            a.editPart { p, _ in p.clips[0].tuning.on = true }
            await wait(1.5)
            await shot("16-tuning")
            a.tuning = false
            a.inspecting = false
            a.showStart = true
            await wait(0.4)
            await shot("25-start-songs")
        }
        exit(0)
    }
}

extension Double { fileprivate var clamped0: Double { Swift.max(0, self) } }
