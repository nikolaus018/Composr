import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// Things done to several at once, and what's kept for other songs. In a song of its own, which is gone afterwards.
extension SelfTest {
    static func together(_ a: AppModel) async {
        let before = a.store?.url
        a.newSong(named: "Together Test")
        await wait(0.5)
        // A voice with three recordings.
        a.addVoice()
        guard let v = a.trackID else { return check(false, "a voice is there") }
        let rate = Int(engineRate)
        func voice(_ hz: Double) -> [Float] { (0..<rate * 4).map { Float(sin(Double($0) * hz * 2 * .pi / engineRate) * 0.3) } }
        for (n, hz) in [(0, 220.0), (1, 247), (2, 262)] {
            let id = newID()
            a.engine.store.insert(id, [voice(hz)])
            if let f = a.store?.audio { try? AudioFiles.write([voice(hz)], to: f.appendingPathComponent(id + ".wav")) }
            a.edit { s in
                s.files.append(AudioFile(id: id, name: "Take \(n + 1)", seconds: 4, channels: 1))
                _ = s.newRecording(
                    AudioClip(
                        name: "Take \(n + 1)", start: 0, length: 4 * s.tempo / 60,
                        takes: [Take(name: "Take \(n + 1)", file: id, offset: 0)],
                        tempo: s.tempo, stretch: .voice), on: v, at: Double(n * 16), name: "Take \(n + 1)")
            }
        }
        let r = a.song.regions(on: v).map(\.use.id)
        check(r.count == 3, "three recordings", "\(r.count)")
        a.open(region: r[0])
        a.regionsPicked = [r[0], r[1]]
        a.editClips("test") {
            $0.tuning.turn(true)
            $0.gain = 4
        }
        func on(_ i: Int) -> AudioClip? { a.song.clip(in: r[i]) }
        check(on(0)?.gain == 4 && on(1)?.gain == 4 && on(2)?.gain == 0, "two chosen recordings change together, the third doesn\u{2019}t")
        a.undo()
        check(on(0)?.gain == 0 && on(1)?.gain == 0, "in one step")
        a.regionsPicked = [r[0]]
        a.editPart { p, _ in p.clips[0].denoise = 0.5 }
        a.spreadVoice(p0(a, r[0]), on: v)
        check((0...2).allSatisfy { on($0)?.denoise == 0.5 }, "one recording\u{2019}s repairs go to all on the track")
        // While it's recorded, the wave grows on its track.
        await wait(0.6)
        if let c = a.tracksCanvas {
            TracksCanvas.tape = { _, from in (from..<max(from, 300)).map { $0 < 100 ? 0 : 0.5 } }
            a.recordingTo = v
            a.recording = .audio
            a.recordingFrom = 0
            a.trackID = a.song.parts.first { $0.id != v }?.id
            let end = 3 * a.song.tempo / 60
            c.headMoved(end)
            let r = c.recorded
            check(
                r.count == 1 && r[0].track == v && abs(r[0].box.width - end * c.beatW) < 1 && r[0].wave.maxX > r[0].box.width - 4
                    && r[0].wave.height > r[0].box.height * 0.4 && r[0].wave.height < r[0].box.height,
                "what\u{2019}s being recorded is drawn on its own track", "\(r)")
            a.recording = nil
            a.recordingTo = nil
            c.headMoved(nil)
            check(c.recorded.isEmpty, "and gone afterwards")
            TracksCanvas.tape = nil
            a.trackID = v
        }
        // The whole channel, kept and used in another song.
        a.editTrack(v) {
            $0.effects = [EffectSlot("eq", ["lowCut": 110]), EffectSlot("comp")]
            $0.volume = -4
        }
        if let c = a.song.saved(channel: v) {
            Shelf.change {
                $0.channels = ["Test Mic": c]
                $0.starts = ["audio": "Test Mic"]
            }
        }
        // Only one track is heard, and all again.
        a.addPlain(.instrument)
        let k = a.trackID ?? ""
        check(a.track?.sound?.preset == "Grand Piano", "a plain instrument is a piano")
        a.soloAlone(v)
        check(a.song.tracks.filter(\.solo).map(\.id) == [v], "solo alone")
        a.soloAlone(k)
        check(a.song.tracks.filter(\.solo).map(\.id) == [k], "then another one alone")
        a.soloAlone(k)
        check(!a.song.tracks.contains(where: \.solo), "and once more, everything is heard")
        // Notes one after the other with the keys.
        a.seek(0)
        await wait(0.2)
        a.snap = 0.5
        a.toggleStepInput()
        await wait(0.2)
        check(a.stepsIn && a.section != nil, "step input opens a region")
        func key(_ l: [Int]) {
            for p in l { a.down(p, 0.8) }
            for p in l { a.up(p) }
        }
        key([60])
        key([62])
        a.step(rest: 1)
        key([64, 67])
        await wait(0.1)
        let got = a.gridNotes.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }.map { [$0.time, Double($0.pitch)] }
        check(
            got == [[0, 60], [0.5, 62], [1.5, 64], [1.5, 67]],
            "each key is a step, a rest leaves one out, held together it\u{2019}s a chord", "\(got)")
        a.stepBack()
        check(a.gridNotes.count == 2, "back takes the last step away", "\(a.gridNotes.count)")
        a.undo()
        check(a.gridNotes.count == 4, "and undo brings it back", "\(a.gridNotes.count)")
        await wait(0.5)
        a.seek(a.song.region(a.useID ?? "")?.end ?? 0)
        await wait(0.2)
        let long = a.sectionLength
        key([72])
        check(
            a.sectionLength > long && a.gridNotes.contains { $0.pitch == 72 && $0.time == long }, "at its end the region grows",
            "\(a.sectionLength)")
        a.toggleStepInput()
        a.keysOpen = false
        key([50])
        check(!a.gridNotes.contains { $0.pitch == 50 }, "switched off, keys only sound")
        // Several regions of a track at once: the groove.
        if let u = a.useID {
            a.regionsPicked = [u]
            a.repeatSelection(2)
            let all = a.song.regions(on: k).map(\.use.id)
            a.open(region: all[0])
            a.regionsPicked = Set(all)
            a.changeFeel("swing") { $0.swing = 60 }
            a.changeFeel("swing") { $0.swing = 64 }
            let feels = Set(all.compactMap { u in a.song.region(u).flatMap { a.song.section($0.use.section)?.parts[k]?.feel } })
            check(feels.count == 1 && a.song.feel(feels.first)?.swing == 64, "all chosen regions swing alike", "\(feels.count)")
            a.undo()
        }
        // Bouncing the chosen regions of one track leaves those of the others alone.
        let mine = a.song.regions(on: k)[0].use.id
        a.regionsPicked = [mine, r[0]]
        a.bouncePicked(on: k)
        for _ in 0..<60 where !a.song.tracks.contains(where: { $0.name.hasSuffix("Bounced") }) { await wait(0.1) }
        check(
            a.song.arrangement.first { $0.id == mine }?.muted == true && a.song.arrangement.first { $0.id == r[0] }?.muted != true,
            "bouncing mutes only what was bounced")
        // Chosen on several tracks, each of them gets a recording.
        let other = a.song.regions(on: k).last!.use.id
        a.regionsPicked = [other, r[1]]
        let had = a.song.tracks.count
        a.bouncePicked()
        for _ in 0..<80 where a.song.tracks.count < had + 2 { await wait(0.1) }
        check(
            a.song.tracks.count == had + 2 && [other, r[1]].allSatisfy { u in a.song.arrangement.first { $0.id == u }?.muted == true },
            "and regions on two tracks become two recordings", "\(a.song.tracks.count - had)")
        let one = a.store?.url
        // A new song: its first voice begins with the kept channel, a second one is like the first.
        a.newSong(named: "Together Test 2")
        await wait(0.4)
        a.addVoice()
        check(
            a.track?.effects.map(\.type) == ["eq", "comp"] && a.track?.volume == -4 && a.track?.takes?.denoise == 0.5,
            "the first voice starts with the kept channel", "\(a.track?.effects.map(\.type) ?? []) \(a.track?.volume ?? 0)")
        a.editTrack { $0.volume = -9 }
        a.addVoice()
        check(a.track?.volume == -9, "the second one is like the one that\u{2019}s there")
        Shelf.change {
            $0.channels = nil
            $0.starts = nil
        }
        let two = a.store?.url
        if let before { a.open(before) }
        await wait(0.6)
        for u in [one, two] { if let u { try? FileManager.default.removeItem(at: u) } }
    }
    private static func p0(_ a: AppModel, _ u: ID) -> ID { a.song.clip(in: u)?.id ?? "" }
    /// In and out of songs, the list of songs and the browser, with hardly a pause. SwiftUI's lists take the app down when they go while they're being filled,
    /// and a busy Mac fills them slowly: run several side by side with something else to do for the processor.
    static func doors(_ a: AppModel) async {
        print("doors")
        for k in 0..<12 where a.recents.count < 12 { a.newSong(named: "Door \(k)") }
        a.showStart = true
        await wait(0.2)
        var d = SystemRandomNumberGenerator()
        let end = Date().addingTimeInterval(ProcessInfo.processInfo.environment["COMPOSR_SECONDS"].flatMap(Double.init) ?? 40)
        var n = 0
        while Date() < end {
            switch Int.random(in: 0..<8, using: &d) {
            case 0, 1, 2: if let u = a.recents.randomElement(using: &d) { a.open(u) }
            case 3: a.newSong(named: "Door New")
            case 4, 5: a.showLibrary()
            case 6: if a.isOpen, !a.showStart { a.toggleBrowser() }
            default: if a.isOpen, !a.showStart, let t = a.song.tracks.randomElement(using: &d) { a.trackID = t.id }
            }
            n += 1
            if a.recents.count > 24, let u = a.recents.last { try? FileManager.default.removeItem(at: u) }
            await wait([0, 0.01, 0.05, 0.1, 0.3, 0.8].randomElement(using: &d)!)
        }
        check(a.showStart || a.isOpen, "in and out of songs \(n) times")
        exit(failures == 0 ? 0 : 1)
    }
}
