import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// The window people have: tracks with regions, worked on with real mouse events.
extension SelfTest {
    static func tracks(_ a: AppModel) async {
        if let w = main, let v = NSScreen.main?.visibleFrame {
            w.setFrame(NSRect(x: v.minX, y: v.minY, width: min(1400, v.width), height: min(860, v.height)), display: true)
        }
        print("tracks")
        a.newSong(named: "Tracks Test")
        await wait(0.6)
        func find(_ v: NSView?) -> TracksCanvas? {
            guard let v else { return nil }
            if let t = v as? TracksCanvas { return t }
            for x in v.subviews { if let t = find(x) { return t } }
            return nil
        }
        // With nine copies starting at once the window can take a while.
        for _ in 0..<60 where find(main?.contentView)?.window == nil { await wait(0.25) }
        guard let c = find(main?.contentView), let w = c.window else {
            check(false, "the tracks are on screen")
            exit(1)
        }
        check(
            a.song.isTracked && a.song.arrangement.count == 1 && a.section != nil && a.isDrums, "a new song is a track with an empty region"
        )
        var n = 0
        func ev(_ t: NSEvent.EventType, _ p: CGPoint, _ clicks: Int, _ m: NSEvent.ModifierFlags) -> NSEvent {
            n += 1
            return NSEvent.mouseEvent(
                with: t, location: c.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: n, clickCount: clicks, pressure: 1)!
        }
        /// A place on a track, `low` near its lower edge and `high` in the title of a region.
        func at(_ beat: Double, _ row: Int, _ y: CGFloat = 0.7) -> CGPoint {
            CGPoint(x: beat * c.beatW, y: TracksCanvas.top + (CGFloat(row) + y) * a.trackHeight)
        }
        func click(_ p: CGPoint, _ m: NSEvent.ModifierFlags = [], clicks: Int = 1) async {
            for k in 1...clicks {
                c.mouseDown(with: ev(.leftMouseDown, p, k, m))
                c.mouseUp(with: ev(.leftMouseUp, p, k, m))
            }
            await wait(0.08)
        }
        func drag(_ p: CGPoint, _ q: CGPoint, _ m: NSEvent.ModifierFlags = []) async {
            c.mouseDown(with: ev(.leftMouseDown, p, 1, m))
            for i in 1...10 {
                let k = CGFloat(i) / 10
                c.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k), 1, m))
            }
            c.mouseUp(with: ev(.leftMouseUp, q, 1, m))
            await wait(0.12)
        }
        func on(_ t: Int) -> [[Double]] { a.song.regions(on: a.song.parts[t].id).map { [$0.start, $0.end] } }
        a.regionSnap = a.song.barLength
        a.editDrum(a.lane!.id) { $0.toggle(step: 0, velocity: 1) }
        a.addTrack(sound: Library.preset("Grand Piano"))
        await wait(0.3)
        check(a.song.parts.count == 2 && a.section == nil, "a new track is empty")
        await click(at(4.5, 1), clicks: 2)
        check(on(1).count == 1 && on(1)[0][0] == 4 && a.useID != nil && a.pane == .roll, "a double-click makes a region there", "\(on(1))")
        a.addNote(at: 0, 60)
        a.addNote(at: 2, 64)
        let long = on(1)[0][1]
        await drag(at(6, 1), at(14, 1))
        check(on(1)[0][0] == 12, "dragging moves it by bars", "\(on(1))")
        a.undo()
        await wait(0.1)
        check(on(1)[0] == [4, long], "undo is one step", "\(on(1))")
        await drag(at(6, 1), at(6 + long - 4, 1), .option)
        check(on(1).count == 2 && on(1)[1][0] == long, "with Option it's copied", "\(on(1))")
        let two = a.song.regions(on: a.song.parts[1].id)
        check(two[0].use.section != two[1].use.section, "a copy is free")
        await drag(at(6, 1), at(6 + 2 * (long - 4), 1), [.option, .shift])
        check(a.song.isLinked(a.song.regions(on: a.song.parts[1].id)[0].use.section), "with Shift as well it's linked")
        a.undo()
        a.undo()
        await wait(0.1)
        let e = on(1)[0][1]
        await drag(CGPoint(x: e * c.beatW - 3, y: at(0, 1, 0.85).y), CGPoint(x: (e - 4) * c.beatW, y: at(0, 1, 0.85).y))
        check(on(1)[0][1] == e - 4, "the lower right corner trims", "\(on(1))")
        a.undo()
        await wait(0.1)
        await drag(CGPoint(x: e * c.beatW - 3, y: at(0, 1, 0.2).y), CGPoint(x: (2 * e - 4) * c.beatW, y: at(0, 1, 0.2).y))
        check(on(1)[0][1] == 2 * e - 4 && a.song.regions(on: a.song.parts[1].id)[0].length > e - 4, "the upper one repeats it", "\(on(1))")
        a.undo()
        await wait(0.1)
        // Time across tracks, also through the middle of a region.
        await drag(at(8.2, 0, 0.5), at(15.8, 1, 0.5), .command)
        check(
            a.span == TimeSpan(a: 8, b: 16, tracks: Set(a.song.parts.map(\.id))) && a.regionsPicked.isEmpty,
            "a drag with Command chooses time on both tracks", "\(a.span.map { "\($0.a) \($0.b) \($0.tracks.count)" } ?? "nothing")")
        a.surface?.duplicateSelection()
        await wait(0.1)
        check(
            a.span?.a == 16, "repeating it chooses the repeat",
            "\(a.surface.map { "\(type(of: $0))" } ?? "no surface"), \(a.span.map { "\($0.a)" } ?? "nothing")")
        a.undo()
        await wait(0.1)
        a.span = TimeSpan(a: 0, b: 8, tracks: Set(a.song.parts.map(\.id)))
        let was = on(1)
        let bars = a.song.totalBeats
        _ = a.surface?.duplicateSelection()
        await wait(0.1)
        check(
            a.song.totalBeats == bars + 8 && on(0).contains { $0[0] == 8 }, "all tracks together push the rest along", "\(on(0)) \(on(1))")
        a.undo()
        await wait(0.1)
        check(on(1) == was, "and undo brings it back")
        _ = c.letGo()
        // Copy and paste where the last click was.
        await click(at(6, 1))
        check(a.regionsPicked.count == 1, "a click chooses a region")
        _ = c.copyOut()
        await click(at(33, 1))
        check(a.regionsPicked.isEmpty, "a click beside it lets go")
        _ = c.pasteIn()
        await wait(0.1)
        check(on(1).contains { $0[0] == 32 }, "it's pasted where you clicked", "\(on(1))")
        _ = c.dropSelection()
        await wait(0.1)
        check(on(1).count == 1, "Delete takes the new one away again")
        // Split, join.
        await click(at(6, 1))
        a.seek(8)
        await wait(0.15)
        a.splitAtPlayhead()
        await wait(0.1)
        check(on(1).prefix(2).map { $0[0] } == [4, 8], "it splits at the playhead", "\(on(1))")
        a.regionsPicked = Set(a.song.regions(on: a.song.parts[1].id).map(\.use.id))
        a.joinRegions()
        await wait(0.1)
        check(
            on(1).count == 1 && a.gridNotes.map(\.pitch) == [60, 64], "and joins again",
            "\(on(1)) \(a.gridNotes.map(\.pitch)) \(a.track?.name ?? "") \(a.useID == a.song.regions(on: a.song.parts[1].id)[0].use.id) \(a.part?.lanes.map { "\($0.steps.count)" } ?? [])"
        )
        // Names for parts.
        let y = c.visibleRect.minY + TracksCanvas.ruler + 8
        await drag(CGPoint(x: 1, y: y), CGPoint(x: 15.5 * c.beatW, y: y))
        check(a.song.markers?.count == 1 && a.song.markers![0].length == 16 && a.naming != nil, "dragging above the tracks names a part")
        a.naming = nil
        await wait(0.4)
        await click(CGPoint(x: 6 * c.beatW, y: y))
        check(a.span?.a == 0 && a.span?.b == 16 && a.span?.tracks.count == 2, "a click on it chooses all of it")
        _ = c.letGo()
        // The signs on the ruler are taken hold of like anything else.
        do {
            let n = a.stepMark
            a.edit(label: "Signs") {
                $0.setTempo(90, from: 8)
                $0.setKey(Key(4, .minor), from: 8)
                $0.setMeter(3, 4, from: 16)
            }
            await wait(0.3)
            for (w, from, to) in [(Song.Sign.tempo, 8.0, 12.0), (.key, 8, 4), (.meter, 16, 8)] {
                guard let q = c.spot(of: w, at: from) else {
                    check(false, "a sign for the \(w.rawValue) stands on the ruler")
                    continue
                }
                await drag(q, CGPoint(x: q.x + (to - from) * c.beatW, y: q.y))
                await wait(0.2)
            }
            check(
                a.song.tempoTrack?.map(\.beat) == [0, 12] && a.song.keyTrack?.map(\.beat) == [4] && a.song.meterTrack?.map(\.beat) == [8]
                    && a.stepMark == n + 4, "tempo, key and time signature changes can be dragged, each one step",
                "\(a.song.tempoTrack ?? []) \(a.song.keyTrack ?? []) \(a.song.meterTrack ?? []) \(a.stepMark - n)")
            for _ in 0..<4 { a.undo() }
            await wait(0.2)
            check(a.song.tempoTrack == nil && a.song.keyTrack == nil && a.song.meterTrack == nil, "and undone")
        }
        // Singing.
        a.addVoice()
        await wait(0.2)
        let v = a.trackID!
        func sing(_ b: Double, from: Double) -> Recording {
            let k = Int(b * 60 / a.song.tempo * engineRate)
            var ph = 0.0
            let x = (0..<k).map { i -> Float in
                ph += 2 * .pi * 220 / engineRate
                let q = (Double(i) * a.song.tempo / 60 / engineRate).truncatingRemainder(dividingBy: 1)
                return Float((sin(ph) + 0.5 * sin(2 * ph) + 0.3 * sin(3 * ph)) * 0.2 * min(1, q * 25) * min(1, max(0, (0.86 - q) * 25)))
            }
            return Recording(channels: [x], passes: [0], passLength: b * 60 / a.song.tempo, startBeat: from, dropped: 0)
        }
        a.keepVoice(sing(16, from: 8), play: false)
        await wait(0.3)
        let first = a.song.regions(on: v)
        check(
            first.count == 1 && abs(first[0].start - 8) < 0.5 && a.useID == first[0].use.id, "what's sung is a region where it was sung",
            "\(first.map { ($0.start, $0.end) })")
        a.keepVoice(sing(8, from: 12), play: false)
        await wait(0.3)
        check(
            a.song.regions(on: v).count == 1 && a.part?.clips.first?.takes.count == 2 && a.overlap != nil,
            "again over it is a take, and it asks which to hear")
        a.overlap = nil
        a.keepVoice(sing(8, from: 40), play: false)
        await wait(0.3)
        check(a.song.regions(on: v).count == 2, "somewhere else it's a region of its own")
        // Over a beat of one bar: it goes on under the voice, and stays there.
        let kept = a.song
        a.edit { s in
            s.arrangement = s.arrangement.filter { s.region($0.id)?.start == 0 }
            s.markers = nil
        }
        a.trackID = v
        a.voiceUnder(sing(12, from: 0))
        await wait(0.3)
        check(
            a.song.regions(on: a.song.parts[0].id).map(\.start) == [0, 4, 8] && a.song.regions(on: v).count == 1,
            "singing over a short beat repeats it", "\(on(0))")
        a.undo()
        await wait(0.1)
        check(on(0).count == 1 && a.song.regions(on: v).isEmpty, "as one step")
        a.edit { $0 = kept }
        // Four beats in the middle of a recording, sung again. What's around them stays.
        if let u = a.song.regions(on: v).first(where: { $0.start > 30 }) {
            let was = a.song.clip(in: u.use.id)!
            a.again(bars: 42...46, sing(9, from: 38))
            await wait(0.3)
            let now = a.song.regions(on: v).first { $0.start == u.start }.flatMap { a.song.clip(in: $0.use.id) }
            let r = now?.compRegions.map { [$0.start + u.start, $0.end + u.start] } ?? []
            check(
                now?.takes.count == was.takes.count + 1 && r.count == 3 && abs(r[1][0] - 42) < 0.01 && abs(r[1][1] - 46) < 0.01,
                "a few bars are sung again and the rest stays", "\(r)")
            a.undo()
        }
        // Two microphones at once, each on its own track.
        a.addVoice()
        await wait(0.1)
        let second = a.trackID!
        a.trackID = v
        a.armed = [second]
        check(a.recordsOn.map(\.id) == [v, second], "an armed track records along")
        let had = a.song.regions(on: v).count
        a.keepTogether(a.recordsOn, [sing(8, from: 80), sing(8, from: 80)])
        a.stop()
        await wait(0.3)
        check(
            a.song.regions(on: v).count == had + 1 && a.song.regions(on: second).count == 1 && a.trackID == v, "each gets its own recording"
        )
        a.undo()
        await wait(0.1)
        check(a.song.regions(on: v).count == had && a.song.regions(on: second).isEmpty, "in one step")
        a.armed = []
        // Notes, played while the song runs.
        a.trackID = a.song.parts[1].id
        a.countIn = false
        a.seek(48)
        await wait(0.2)
        a.record()
        await press(a, 67, at: 49)
        await press(a, 69, at: 50)
        a.finishNotes(stop: true)
        await wait(0.3)
        let got = a.song.regions(on: a.song.parts[1].id).last!
        check(
            got.start == 48 && a.gridNotes.map(\.pitch) == [67, 69], "notes played along land in a region where they were played",
            "\(got.start) \(a.gridNotes.map(\.pitch)) \(a.gridNotes.map(\.time))")
        // Wheels turned while playing go into the region too, and the lane under the notes draws them.
        a.seek(48)
        a.record()
        await press(a, 71, at: 48.6)
        // Each with the time it was turned at, so a busy Mac changes nothing.
        let t0 = HostTime.now
        let b0 = a.engine.beat(at: t0)
        for (b, w) in [(49.0, 0.2), (49.2, 0.7), (49.5, 1.0), (49.8, 0.0)] {
            let s = HostTime.seconds(t0) + (b - b0) / a.beatsPerSecond
            a.midi(MIDIMessage(kind: .bend, a: 0, b: w, host: HostTime.host(s)))
        }
        a.midi(MIDIMessage(kind: .control, a: 1, b: 0.6, host: HostTime.now))
        a.finishNotes(stop: true)
        a.review = nil
        await wait(0.3)
        let bend = a.part?.control(.bend)
        check(
            bend.map { abs($0.value(at: 1.65) - 1) < 0.1 && abs($0.value(at: 3) - 0.5) < 0.01 } == true && a.part?.control(.mod) != nil
                && a.gridNotes.contains { $0.pitch == 71 }, "the pitch wheel is recorded with the notes",
            "\(bend?.points.map { "\($0.beat) \($0.value)" } ?? [])")
        a.underNotes = .sustain
        await wait(0.3)
        if let l = (a.grid as? NoteCanvas)?.enclosingScrollView?.superview?.subviews.compactMap({ $0 as? VelocityLane }).first,
            let c = a.grid as? NoteCanvas
        {
            func ev(_ k: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ n: Int = 1) -> NSEvent {
                NSEvent.mouseEvent(
                    with: k, location: l.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: l.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: n, pressure: 1)!
            }
            let left = KeyNames.width - c.enclosingScrollView!.contentView.bounds.minX
            func x(_ b: Double) -> CGFloat { left + CGFloat(b) * c.beatW }
            l.mouseDown(with: ev(.leftMouseDown, x(1.02), 20))
            l.mouseDragged(with: ev(.leftMouseDragged, x(1.97), 20))
            l.mouseUp(with: ev(.leftMouseUp, x(1.97), 20))
            await wait(0.1)
            let p = a.part?.control(.sustain)
            check(
                p?.value(at: 0.9) == 0 && p?.value(at: 1.5) == 1 && p?.value(at: 2.1) == 0, "the pedal is drawn on the grid",
                "\(p?.points ?? [])")
            a.underNotes = .bend
            await wait(0.1)
            l.mouseDown(with: ev(.leftMouseDown, x(2.2), l.bounds.height / 2))
            for k in 1...10 { l.mouseDragged(with: ev(.leftMouseDragged, x(2.2 + Double(k) * 0.1), l.bounds.height / 2 - CGFloat(k) * 2)) }
            l.mouseUp(with: ev(.leftMouseUp, x(3.2), 0))
            await wait(0.1)
            let q = a.part?.control(.bend)
            check(
                q.map { abs($0.value(at: 1.65) - 1) < 0.1 && $0.value(at: 2.7) > 0.6 && $0.value(at: 3.15) > $0.value(at: 2.7) } == true,
                "a bend is drawn by hand and leaves the rest alone", "\(q?.points.count ?? 0)")
            a.undo()
            await wait(0.1)
            check(a.part?.control(.bend) == bend, "in one step")
        } else {
            check(false, "the lane under the notes is there")
        }
        a.underNotes = nil
        // Held keys that repeat: each repeat is a note of its own.
        do {
            let chosen = a.trackID
            if let k = a.song.parts.first(where: { $0.kind == .instrument }) {
                a.trackID = k.id
                a.noteRepeat = 0.25
                let n = a.recent.count
                a.down(64, 0.8)
                await wait(0.6)
                a.up(64)
                a.noteRepeat = 0
                check(a.recent.count - n >= 3 && a.held.isEmpty, "a held key repeats", "\(a.recent.count - n) notes")
                a.down(64, 0.8)
                a.up(64)
                check(a.held.isEmpty && a.sounding.isEmpty, "and plays once again without it")
            }
            a.trackID = chosen
        }
        // A group folded into one row: seen as one, moved as one, and nothing of a hidden track is left in sight.
        do {
            let was = a.song
            let before = (a.trackID, a.useID, a.regionsPicked)
            let p = a.song.parts.map(\.id)
            let rows = c.s.lanes.count
            a.edit(label: "Group Tracks") { s in
                for i in s.tracks.indices where p.prefix(2).contains(s.tracks[i].id) { s.tracks[i].group = "Band" }
            }
            a.fold("Band", true)
            await wait(0.3)
            check(c.s.lanes.count == rows - 1 && c.s.lanes[0].stack == Array(p.prefix(2)), "a folded group is one row")
            let inside = Set(p.prefix(2).flatMap { a.song.regions(on: $0).map(\.use.id) })
            let shown = c.s.blocks.filter { !$0.of.isEmpty }
            check(
                Set(shown.flatMap(\.of)) == inside && shown.reduce(0) { $0 + $1.of.count } == inside.count,
                "and shows every region in it once")
            if let b = shown.first {
                let r = c.rect(b)
                let at = b.of.compactMap { a.song.region($0)?.start }
                await drag(CGPoint(x: r.midX, y: r.midY + 6), CGPoint(x: r.midX + 8 * c.beatW, y: r.midY + 6))
                let now = b.of.compactMap { a.song.region($0)?.start }
                check(zip(at, now).allSatisfy { abs($1 - $0 - 8) < 0.01 }, "dragging it moves all of them", "\(at) \(now)")
            }
            a.song = was
            a.pick(track: p[0], [])
            a.hide(p[1])
            await wait(0.3)
            check(c.s.blocks.allSatisfy { $0.track != p[1] }, "regions of a hidden track aren't drawn")
            check(c.pickEverything() && c.s.every.contains(p[1]), "but it's still known")
            a.song = was
            a.reload()
            a.trackID = before.0
            a.useID = before.1
            a.regionsPicked = before.2
            await wait(0.3)
        }
        // Another version of one track, and back.
        if let u = a.song.placed.first, let id = a.song.track(of: u.use) {
            let was = a.song
            let steps = a.stepMark
            let before = (a.trackID, a.useID, a.regionsPicked)
            let others = a.song.arrangement.count - a.song.regions(on: id).count
            a.newAlternative(id, copy: false)
            check(a.song.regions(on: id).isEmpty && a.song.arrangement.count == others, "a new alternative is empty, the other tracks stay")
            let l = a.song.alternatives(of: id)
            a.alternative(id, l[0].id)
            check(Set(a.song.arrangement) == Set(was.arrangement), "switching back brings everything back")
            a.undo()
            a.undo()
            check(a.song == was && a.stepMark == steps, "one step each")
            a.trackID = before.0
            a.useID = before.1
            a.regionsPicked = before.2
        }
        // A locked track keeps its regions, whoever tries. Its fader still moves.
        if let u = a.song.placed.first, let id = a.song.track(of: u.use) {
            let open = a.song
            let before = (a.trackID, a.useID, a.regionsPicked)
            a.editTracks(id, label: "Lock Track") { $0.locked = true }
            let shut = a.song
            a.edit(label: "Delete") { s in s.arrangement.removeAll { $0.id == u.use.id } }
            check(a.song == shut && a.notice?.contains("locked") == true, "a locked track's region can't be deleted", a.notice ?? "")
            a.notice = nil
            a.record(on: id)
            check(a.recording == nil && a.notice?.contains("locked") == true, "nor recorded over, and it's said before you play")
            a.notice = nil
            a.editTrack(id, label: "Change Volume") { $0.volume = -11 }
            check(a.song.track(id)?.volume == -11, "its fader still moves")
            a.undo()
            a.undo()
            check(a.song == open, "unlocked again")
            // Playing and looking at just what's chosen.
            a.span = nil
            a.regionsPicked = [u.use.id]
            check(a.selectedTime?.a == u.start && a.selectedTime?.b == u.end, "the chosen region is the selection")
            a.zoomToSelection()
            await wait(0.2)
            let v = c.visibleRect
            check(u.start * c.beatW >= v.minX - 1 && u.end * c.beatW <= v.maxX + 1, "zooming to it shows all of it")
            check((u.end - u.start) * c.beatW > v.width * 0.7, "and little else", "\((u.end - u.start) * c.beatW) of \(v.width)")
            c.zoomToFit()
            a.trackID = before.0
            a.useID = before.1
            a.regionsPicked = before.2
        }
        // Several tracks at once: ⌘ adds one, ⇧ all in between, and what's done to one is done to all.
        do {
            let was = a.song
            let steps = a.stepMark
            let p = a.song.parts.map(\.id)
            let chosen = a.trackID
            a.pick(track: p[0], [])
            a.pick(track: p[1], .command)
            check(a.tracksPicked == Set(p.prefix(2)) && a.trackID == p[1], "⌘-click chooses a second track")
            a.pick(track: p[0], [])
            a.pick(track: p.last!, .shift)
            check(a.tracksPicked == Set(p), "⇧-click chooses all up to it", "\(a.tracksPicked.count) of \(p.count)")
            let v = a.song.parts.map(\.volume)
            a.editTracks(p[0], label: "Mute") { $0.mute = true }
            check(a.song.parts.allSatisfy(\.mute) && a.stepMark == steps + 1, "muting one mutes all, in one step")
            a.group(p[0], "All")
            check(a.song.parts.allSatisfy { $0.group == "All" }, "and they can become a group")
            a.undo()
            a.undo()
            check(a.song == was && a.song.parts.map(\.volume) == v, "and back")
            a.pick(track: p[0], [])
            check(a.tracksPicked.isEmpty && a.trackID == p[0], "a plain click chooses just one again")
            if let chosen { a.trackID = chosen }
        }
        // A region that begins off the bar line, as nearly every take does, is counted and lined up with the song all the same.
        if let u = a.song.placed.first(where: { p in a.song.section(p.use.section)?.track != nil })?.use.id {
            let was = a.song
            let open = a.useID
            a.edit(label: "Move Region") { $0.move([u], by: 16.7 - ($0.region(u)?.origin ?? 0)) }
            a.open(region: u)
            await wait(0.3)
            check(a.barsBefore == 4 && abs(a.leadIn - 0.7) < 0.001, "a region at 16.7 begins in bar 5", "\(a.barsBefore) \(a.leadIn)")
            let t = TimeCanvas(app: a)
            t.snap = 1
            check(abs(t.snapped(0.5, []) - 0.3) < 0.001 && t.placed(0.3) == "bar 5, beat 2", "and its grid is the song's", "\(t.snapped(0.5, [])) \(t.placed(0.3))")
            a.undo()
            check(a.song == was, "and back where it was")
            if let open { a.open(region: open) }
        }
        // What changes over time is seen on the lane, and can be hidden.
        if let id = a.song.parts.first?.id {
            let curves = a.showsCurves
            a.showsCurves = true
            a.editTrack(id, label: "Change Automation") {
                $0.automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 0.2), AutomationPoint(8, 0.8)])]
            }
            await wait(0.2)
            check(c.s.lanes.first?.curves.count == 1, "automation is drawn on its track")
            a.showsCurves = false
            await wait(0.2)
            check(c.s.lanes.allSatisfy { $0.curves.isEmpty }, "and can be hidden")
            a.showsCurves = curves
            a.undo()
        }
        a.listing = true
        await wait(0.3)
        func table(_ v: NSView?) -> NSTableView? {
            v.flatMap { ($0 as? NSTableView).flatMap { $0.numberOfColumns == 7 ? $0 : nil } ?? $0.subviews.lazy.compactMap(table).first }
        }
        check(
            table(main?.contentView)?.numberOfRows == a.gridNotes.count, "the event list has a line for every note",
            "\(table(main?.contentView)?.numberOfRows ?? -1)")
        if let n = a.solidNotes.first {
            let before = a.solidNotes
            let p = n.pitch == 60 ? 61 : 60
            let ok = a.changeListed(NoteKey(n)) {
                $0.pitch = p
                $0.velocity = 64.0 / 127
            }
            let m = a.solidNotes.first { $0.pitch == p && abs($0.time - n.time) < 0.001 }
            check(
                ok && a.solidNotes.count == before.count && m.map { Int(($0.velocity * 127).rounded()) } == 64,
                "typing in the event list changes that note", "\(m.map { $0.velocity * 127 } ?? -1)")
            a.undo()
            check(a.solidNotes.map(\.pitch) == before.map(\.pitch), "in one step that undo takes back")
        }
        a.listing = false
        await wait(0.2)
        // Tools for the selected notes.
        a.picked = Set(a.gridNotes.prefix(1).map(NoteKey.init))
        let before = a.solidNotes
        a.muteNotes()
        await wait(0.1)
        check(a.gridNotes.filter(\.muted).count == 1 && a.pickedNotes.first?.muted == true, "a note is muted and stays selected")
        a.muteNotes()
        await wait(0.1)
        check(a.gridNotes.filter(\.muted).isEmpty && a.solidNotes.map(\.pitch) == before.map(\.pitch), "and sounds again")
        a.pickAll()
        let steps = a.stepMark
        a.use(.legato)
        await wait(0.1)
        let l = a.solidNotes
        check(
            zip(l, l.dropFirst()).allSatisfy { abs($0.time + ($0.length ?? 0) - $1.time) < 0.03 } && a.stepMark == steps + 1,
            "legato joins them up in one step", "\(l.map { "\($0.time) \($0.length ?? 0)" })")
        a.undo()
        a.picked = []
        // Note effects: what's written stays, and it can be turned into notes.
        let keysTrack = a.trackID!
        a.pickAll()
        a.changePicked { $0.length = 1 }
        a.picked = []
        let plain = a.solidNotes.count
        a.addNoteEffect(.arp)
        await wait(0.2)
        check(a.track?.noteEffects?.count == 1 && a.solidNotes.count == plain, "an arpeggiator leaves the written notes alone")
        a.writeNoteEffects()
        await wait(0.2)
        check(
            a.song.track(keysTrack)?.noteEffects == nil && a.solidNotes.count > plain, "turned into notes",
            "\(plain) to \(a.solidNotes.count)")
        a.undo()
        a.undo()
        await wait(0.1)
        check(a.track?.noteEffects == nil && a.solidNotes.count == plain, "both undone")
        // What a cut in the editor below does above.
        a.trackID = v
        await wait(0.3)
        if let u = a.song.regions(on: v).first {
            a.open(region: u.use.id)
            await wait(0.4)
            let k = a.song.regions(on: v).count
            a.editPart(label: "Cut") { p, _ in p.clips = p.clips[0].cutting(4, 6) }
            await wait(0.1)
            check(a.song.regions(on: v).count == k + 1, "a piece cut out leaves two regions")
        }
        // Automation written by moving a control while it plays.
        let fader = a.song.parts[1].id
        let set = a.song.track(fader)!.volume
        a.autoWrite = .touch
        if a.loopRange != nil { a.toggleCycle() }
        a.seek(8)
        a.play(from: 8)
        while a.engine.beat() < 9 || a.engine.beat() > 12 { await wait(0.02) }
        let mark = a.stepMark
        let from = a.engine.beat()
        for k in 1...12 {
            a.editTrack(fader, "vol", label: "Change Volume") { $0.volume = set - Double(k) }
            await wait(0.05)
        }
        check(a.song.track(fader)!.volume == set - 12, "the fader stays under the hand")
        let to = a.engine.beat()
        while a.engine.beat() < to + 3 { await wait(0.02) }
        let lane = a.song.track(fader)!.automation?.first { $0.target == "volume" }
        func db(_ b: Double) -> Double { (lane?.value(at: b) ?? 0) * 72 - 60 }
        check(
            a.song.track(fader)!.volume == set && a.stepMark == mark + 1, "let go, it goes back, and all of it is one step",
            "\(a.stepMark - mark)")
        check(
            abs(db(to - 0.05) - (set - 12)) < 2.5 && abs(db((from + to) / 2) - (set - 6)) < 2.5, "what the hand did is written down",
            "\(from) to \(to): \(lane?.points.map { "\($0.beat) \($0.value * 72 - 60)\($0.off == true ? " off" : "")" } ?? [])")
        check(
            lane?.points.first?.off == true && lane?.points.last?.off == true && lane!.points.count < 20,
            "around it the track's own level counts",
            "\(lane?.points.count ?? 0)")
        a.autoWrite = .latch
        while a.engine.beat() < to + 5 { await wait(0.02) }
        a.editTrack(fader, "pan", label: "Change Pan") { $0.pan = -0.5 }
        await wait(0.9)
        a.stop()
        await wait(0.2)
        let pan = a.song.track(fader)!.automation?.first { $0.target == "pan" }
        let held = (pan?.points.last?.beat ?? 0) - (pan?.points.dropFirst().first?.beat ?? 0)
        check(held > 1 && a.song.track(fader)!.pan != -0.5, "latch writes until the song stops", "\(held)")
        a.autoWrite = .off
        a.undo()
        a.undo()
        await wait(0.1)
        check(a.song.track(fader)!.automation?.isEmpty != false && a.song.track(fader)!.volume == set, "both undone")
        // Layers, and a sound kept for every song.
        a.trackID = fader
        a.addLayer(Library.preset("Warm Analog Pad"), to: fader)
        a.split(fader, at: 60)
        a.inspecting = true
        await wait(0.3)
        check(a.track?.layers?.count == 1 && a.track?.low == 60 && a.track?.layers?.first?.high == 59, "a layer below a split")
        a.saveSound(fader, named: "Self Test")
        a.undo()
        a.undo()
        a.useMine("Self Test", on: fader)
        check(a.track?.layers?.count == 1 && a.track?.low == 60, "a kept sound comes with its layers")
        a.undo()
        let count = a.song.tracks.count
        a.useMine("Self Test")
        await wait(0.2)
        check(a.song.tracks.count == count + 1 && a.track?.name == "Self Test", "and makes a track of its own")
        a.undo()
        a.forgetSound("Self Test")
        a.notice = nil
        a.inspecting = false
        // Hearing yourself is one click beside the record button, on the track it belongs to, also when another one is chosen.
        a.addVoice()
        let voice = a.trackID!
        a.trackID = fader
        a.toggleMonitor(voice)
        check(a.song.track(voice)!.monitor && a.trackID == fader, "input monitoring from the track\u{2019}s own button")
        a.undo()
        check(!a.song.track(voice)!.monitor, "undone like mute and solo")
        a.toggleMonitor(fader)
        check(!a.song.track(fader)!.monitor, "an instrument has no input to hear")
        a.trackID = voice
        Action.all(a).first { $0.id == "Input Monitoring" }!.run()
        check(a.song.track(voice)!.monitor, "and from the menu, for the chosen track")
        a.deleteTrack(voice)
        // Track settings, lyrics and Claude each have a place of their own. In a small window they take turns, and what made room comes back.
        let sides = (a.room, a.browsing, a.panelOpen, a.lyricsOpen, a.claudeOpen)
        func open() -> String {
            [("browser", a.browsing), ("track", a.panelOpen), ("lyrics", a.lyricsOpen), ("claude", a.claudeOpen)].filter(\.1).map(\.0)
                .joined(separator: " ")
        }
        a.room = 1800
        a.browsing = true
        a.panelOpen = true
        a.lyricsOpen = true
        a.claudeOpen = true
        await wait(1)
        check(open() == "browser track lyrics claude", "with room, all of them are open together", open())
        a.room = 1600
        await wait(0.3)
        check(open() == "track lyrics claude", "with less, the browser goes first", open())
        // On a small MacBook all three on the right still fit, a little narrower than you made them.
        a.room = 1470
        await wait(0.3)
        check(
            open() == "track lyrics claude" && a.columns.lyrics < 320
                && 1470 - a.inspectorWidth - a.columns.lyrics - a.columns.claude > 559,
            "on a MacBook they get narrower first", "\(open()) \(a.columns)")
        a.pull(claude: true, to: 440)
        check(
            1470 - a.inspectorWidth - a.columns.lyrics - a.columns.claude > 559, "pulled wide, one leaves the song its room", "\(a.columns)"
        )
        a.room = 1000
        await wait(0.3)
        check(open() == "claude", "in a small window the newest is left", open())
        check(
            UserDefaults.standard.bool(forKey: "panelOpen") && UserDefaults.standard.bool(forKey: "lyricsOpen"),
            "and those that made room are open again next time")
        a.inspecting = true
        await wait(0.3)
        check(open() == "track", "and the one just opened takes its place", open())
        a.inspecting = false
        await wait(0.3)
        check(open() == "claude", "closing it brings back what was there", open())
        a.room = 1800
        await wait(1)
        check(open() == "browser lyrics claude", "with room the others come back, but not what was closed by hand", open())
        // Opened again while it's still sliding away, or closed while it comes: what was asked for last holds, and can be seen.
        if ProcessInfo.processInfo.environment["COMPOSR_HIDDEN"] == nil, let w = main, let all = w.contentView {
            a.lyricsOpen = false
            a.claudeOpen = false
            func seen() -> Bool {
                func look(_ v: NSView) -> Bool {
                    if v.isHidden { return false }
                    let r = v.convert(v.bounds, to: all)
                    if v is NSScrollView, r.width > 250, r.minX > all.bounds.maxX - 460, r.maxX < all.bounds.maxX + 2 { return true }
                    return v.subviews.contains(where: look)
                }
                return look(all)
            }
            var odd: [String] = []
            for gap in [0.02, 0.1, 0.2, 0.3, 0.45, 0.6] {
                for last in [true, false] {
                    a.panelOpen = !last
                    await wait(gap)
                    a.panelOpen = last
                    await wait(1.1)
                    if a.panelOpen != last || seen() != last {
                        odd.append("\(last ? "open" : "closed") after \(gap): \(a.panelOpen), seen \(seen())")
                    }
                }
            }
            check(odd.isEmpty, "the inspector stays the way it was asked for last, however quickly", odd.joined(separator: "; "))
            // What slides in is laid out already: words that wrap anew on every frame can't be looked at.
            func words(_ v: NSView) -> NSTextView? {
                if let t = v as? NSTextView, !t.isFieldEditor, !t.isHiddenOrHasHiddenAncestor { return t }
                return v.subviews.lazy.compactMap(words).first
            }
            func widths(_ change: () -> Void) async -> [Int] {
                var l: [Int] = []
                change()
                for _ in 0..<40 {
                    await wait(0.015)
                    // Two points wide is a text that hasn't been laid out yet, before anything of it can be seen.
                    if let t = words(all), t.frame.width > 10 { l.append(Int(t.frame.width.rounded())) }
                }
                return l.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
            }
            (a.browsing, a.panelOpen, a.singing) = (true, true, false)
            await wait(1)
            let came = await widths { a.lyricsOpen = true }
            await wait(0.5)
            a.room = 1470
            await wait(0.8)
            let beside = await widths { a.claudeOpen = true }
            check(came.count == 1, "the lyrics slide in without wrapping anew", "\(came)")
            check((1...2).contains(beside.count), "and wrap at most once when Claude comes beside them", "\(beside)")
        }
        (a.browsing, a.panelOpen, a.lyricsOpen, a.claudeOpen) = (sides.1, sides.2, sides.3, sides.4)
        a.room = sides.0
        // What takes a while to work out finds its recording, also when another region is open by then.
        do {
            let had = a.stepMark
            a.engine.store.insert("late", [(0..<96000).map { Float(sin(Double($0) * 0.03)) * 0.2 }])
            a.place(AudioFile(id: "late", name: "Late", seconds: 2, channels: 1), at: 64, on: nil)
            let sound = a.useID.flatMap { a.song.clip(in: $0) }
            if let other = a.song.parts.first(where: { $0.kind != .audio && !a.song.regions(on: $0.id).isEmpty }), let sound {
                a.open(region: a.song.regions(on: other.id)[0].use.id)
                let was = a.part
                a.rework(clip: sound.id, label: "Normalize") { x in
                    x.gain = 3
                    return [x]
                }
                let now = a.song.sections.flatMap { $0.parts.values.flatMap(\.clips) }.filter { $0.id == sound.id }
                check(
                    a.part == was && now.map(\.gain) == [3], "a slow command changes its own recording, not the region that's open",
                    "\(now.map(\.gain))")
            } else {
                check(false, "a recording and another region to test with")
            }
            while a.stepMark > had, a.canUndo { a.undo() }
        }
        await wait(1)
        // Without Claude nothing in the interface mentions it, and nothing opens it.
        do {
            let had = a.claudeOpen
            a.claudeOpen = true
            a.usesClaude = false
            a.assistant.point(at: "the drums")
            a.assistant.ask()
            a.assistant.chat.ask("hello")
            let m = NSMenu()
            a.regionMenu(m, at: 0, on: a.trackID, region: a.song.arrangement.first?.id)
            let left = Action.all(a).map(\.title) + m.items.map(\.title)
            check(
                !a.claudeOpen && !a.assistant.chat.busy && !left.contains { $0.contains("Claude") },
                "switched off, Claude is gone from the menus and stays closed",
                left.filter { $0.contains("Claude") }.joined(separator: ", "))
            a.assistant.chat.about = nil
            a.usesClaude = true
            check(Action.all(a).contains { $0.id == "Ask Claude\u{2026}" }, "and switched on, it's back")
            // One that only made room doesn't come back either.
            a.room = 1000
            a.claudeOpen = true
            await wait(0.8)
            a.panelOpen = false
            a.panelOpen = true
            await wait(0.8)
            let away = !a.claudeOpen
            a.usesClaude = false
            a.room = 1800
            await wait(1)
            check(away && !a.claudeOpen, "and one that had made room doesn't come back while it's off", "\(away) \(a.claudeOpen)")
            a.usesClaude = true
            a.room = sides.0
            a.claudeOpen = had
            await wait(0.8)
        }
        a.trackID = fader
        // A group's faders move together, also when they write automation.
        let g1 = a.song.parts[0].id
        let g2 = a.song.parts[1].id
        let v1 = a.song.track(g1)!.volume
        let v2 = a.song.track(g2)!.volume
        a.group(g1, "Both")
        a.group(g2, "Both")
        for k in 1...4 { a.editTrack(g1, "vol", label: "Change Volume") { $0.volume = v1 - Double(k) } }
        check(abs(a.song.track(g2)!.volume - (v2 - 4)) < 0.001, "a grouped fader goes along", "\(v2) to \(a.song.track(g2)!.volume)")
        a.editTrack(g1, label: "Mute") { $0.mute.toggle() }
        check(a.song.track(g2)!.mute, "and is muted along")
        a.undo()
        a.undo()
        check(a.song.track(g1)!.volume == v1 && a.song.track(g2)!.volume == v2 && !a.song.track(g2)!.mute, "undone together")
        a.autoWrite = .touch
        a.play(from: 8)
        while a.engine.beat() < 8.5 || a.engine.beat() > 12 { await wait(0.02) }
        for k in 1...5 {
            a.editTrack(g1, "vol", label: "Change Volume") { $0.volume = v1 - Double(k) }
            await wait(0.05)
        }
        await wait(1)
        a.stop()
        await wait(0.2)
        a.autoWrite = .off
        let low = a.song.track(g2)!.automation?.first { $0.target == "volume" }?.points.map { $0.value * 72 - 60 }.min() ?? 0
        check(abs(low - (v2 - 5)) < 0.1 && a.song.track(g2)!.volume == v2, "a group writes automation together", "\(low)")
        check(
            a.loudness.integrated > -60 && a.loudness.truePeak > -60, "the loudness meter ran along",
            "\(a.loudness.integrated) \(a.loudness.truePeak)")
        a.screen = .mix
        await wait(0.3)
        a.mixFilter = .buses
        await wait(0.2)
        a.mixFilter = .all
        a.screen = .song
        await wait(0.2)
        // A sound file comes in whole, however short the open region is, and a region can be bounced.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("composr-whole-\(newID()).wav")
        try? AudioFiles.write([(0..<480_000).map { Float(sin(Double($0) * 0.05)) * 0.3 }], to: file)
        a.trackID = g1
        a.seek(40)
        await wait(0.2)
        a.importAudio(file)
        await wait(0.2)
        let whole10 = a.chosenRegions.first.flatMap { a.song.region($0) }
        check(
            whole10.map { abs(($0.end - $0.start) - 10 * a.beatsPerSecond) < 0.1 && $0.start == 40 } == true,
            "a sound file comes in whole, at the playhead",
            "\(whole10?.start ?? -1) to \(whole10?.end ?? -1)")
        if let q = whole10, let t = a.song.track(of: q.use) {
            let had = a.song.tracks.count
            let ok = await a.bounce(q.start, q.end, track: t, only: [q.use.id], effects: true, name: "B", replace: false)?.value
            check(ok == true && a.song.tracks.count == had + 1, "bounced in place, it's a track of its own")
            a.undo()
        }
        a.undo()
        try? FileManager.default.removeItem(at: file)
        // Hidden, a track goes on playing and still moves along when time is put in.
        let shown = a.rows.count
        a.hide(g2)
        await wait(0.2)
        check(a.rows.count == shown - 1 && a.song.track(g2)?.mute == false && a.trackID != g2, "a hidden track is only out of sight")
        a.span = TimeSpan(a: 0, b: 4, tracks: Set(a.rows.map(\.id)))
        check(a.span?.tracks.contains(g2) == true, "all one can see means the whole song")
        a.span = nil
        a.undo()
        await wait(0.1)
        check(a.rows.count == shown, "and is back")
        // Going back several steps at once, and what a version still needs is never called unused.
        let whole = a.song
        for k in 1...3 { a.editTrack(g1, label: "Step \(k)") { $0.pan = Double(k) / 10 } }
        a.undo(steps: 3)
        check(a.song == whole, "three steps back at once")
        let stray = a.store!.audio.appendingPathComponent("stray.wav")
        try? AudioFiles.write([[Float](repeating: 0.1, count: 4800)], to: stray)
        let loose = Set(a.leftovers().map { $0.url.deletingPathExtension().lastPathComponent })
        check(loose.contains("stray") && loose.isDisjoint(with: a.song.usedFiles), "only what nobody uses is left over", "\(loose.count)")
        // Everything in the folder is listed, with where it plays, and can be used again without another copy.
        do {
            let l = a.songSounds()
            check(l.contains { $0.id == "stray" && $0.uses.isEmpty }, "the list of recordings has the unused one too")
            check(Set(l.filter { !$0.uses.isEmpty }.map(\.id)) == a.song.usedFiles, "and says where the others play")
            if let r = l.first(where: { !$0.uses.isEmpty && !$0.missing }) {
                let was = a.song
                a.placeAgain(r)
                check(
                    a.song.arrangement.count == was.arrangement.count + 1 && a.song.files.count == was.files.count,
                    "one is used again as it is")
                a.undo()
            }
        }
        try? FileManager.default.removeItem(at: stray)
        // A template has the tracks and not the music, and a track comes over from the song it was made from.
        let name = "Self Test \(newID())"
        a.saveTemplate(named: name)
        a.saveNow()
        let home = a.store!.url
        let count2 = a.song.tracks.count
        if let t = AppModel.templateList().first(where: { $0.lastPathComponent.hasPrefix(name) }) {
            check(
                a.newSong(from: t) && a.song.tracks.count == count2 && a.song.arrangement.isEmpty, "a new song from a template",
                "\(a.song.tracks.count) of \(count2)")
            let v2 = whole.parts.first { $0.kind == .audio }!.id
            let got = a.bring(tracks: [v2], from: home, content: true)
            await wait(0.2)
            let files = a.song.usedFiles
            check(
                got.count == 1 && !files.isEmpty
                    && files.allSatisfy { FileManager.default.fileExists(atPath: a.store!.audio.appendingPathComponent($0 + ".wav").path) },
                "a voice comes over with its recordings", "\(got) \(files.count)")
            let made = a.store!.url
            a.open(home)
            await wait(0.3)
            try? FileManager.default.removeItem(at: made)
            try? FileManager.default.removeItem(at: t)
        } else {
            check(false, "the template is there")
        }
        a.notice = nil
        // Everything is saved and comes back.
        let all = a.song
        a.saveNow()
        let u = a.store!.url
        a.showLibrary()
        a.leave()
        a.open(u)
        await wait(0.3)
        check(
            a.song.arrangement == all.arrangement && a.song.sections == all.sections && a.song.markers == all.markers,
            "all of it is there after opening the song again")
        // Zoom and scroll never lose the headers.
        for h in [CGFloat(38), 104, 60] {
            a.trackHeight = h
            await wait(0.1)
        }
        check(c.sideHost.map { $0.frame.width == 232 && $0.frame.height >= c.frame.height - 1 } ?? false, "the headers go along")
        // What testers ran into: a region's edge stays under the pointer although the song gets longer by it, and what it plays goes on.
        do {
            a.newSong(named: "Testers")
            await wait(0.6)
            guard let c = find(main?.contentView) else { exit(1) }
            func press(_ p: CGPoint, _ q: CGPoint) {
                func e(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
                    n += 1
                    return NSEvent.mouseEvent(
                        with: t, location: c.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: c.window!.windowNumber, context: nil, eventNumber: n, clickCount: 1, pressure: 1)!
                }
                c.mouseDown(with: e(.leftMouseDown, p))
                for i in 1...10 {
                    let k = CGFloat(i) / 10
                    c.mouseDragged(with: e(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k)))
                }
                c.mouseUp(with: e(.leftMouseUp, q))
            }
            a.editDrum(a.lane!.id) { $0.toggle(step: 0, velocity: 1) }
            await wait(0.2)
            c.zoomToFit()
            let y = TracksCanvas.top + 0.75 * a.trackHeight
            // Almost to the right edge of what's in sight, so the song has to get longer.
            let to = Double(c.visibleRect.width / c.beatW) - 4
            press(CGPoint(x: 4 * c.beatW - 3, y: y), CGPoint(x: to * c.beatW - 3, y: y))
            await wait(0.3)
            let end = a.song.placed.first?.end ?? 0
            check(abs(end - to) <= 4.01, "a region's edge ends where the pointer let go", "\(end) for \(to)")
            check(a.song.placed.first.map { $0.length > $0.natural } == true, "and its drums go on")
            // Notes copied from one region land at the playhead in another, and undo keeps the selection.
            a.addTrack(.instrument, preset: "Grand Piano")
            let t = a.trackID!
            a.newRegion(on: t, at: 0)
            a.addNote(at: 0, 60)
            a.addNote(at: 1, 64)
            a.pickAll()
            check(a.picked.count == 2, "two notes chosen")
            a.changePicked("nudge") { $0.pitch += 1 }
            a.undo()
            check(a.picked.count == 2, "undo keeps the notes selected", "\(a.picked.count)")
            a.copyPicked()
            a.newRegion(on: t, at: 16)
            a.seek(26)
            await wait(0.2)
            a.pasteNotes()
            check(a.gridNotes.map(\.time) == [10, 11], "notes are pasted at the playhead", "\(a.gridNotes.map(\.time))")
            a.undo()
            a.pasteNotes()
            check(a.gridNotes.map(\.time) == [10, 11], "and at the same place again after undo", "\(a.gridNotes.map(\.time))")
            // Both halves of a split are their own.
            a.open(region: a.song.regions(on: t)[0].use.id)
            a.regionsPicked = [a.song.regions(on: t)[0].use.id]
            a.splitRegions(at: 1)
            let r = a.song.regions(on: t)
            check(
                r.count == 3 && Set(r.map(\.use.section)).count == 3 && r.allSatisfy { $0.skip == 0 },
                "both halves of a split are their own", "\(r.map(\.start))")
            // Every panel fits its width, for every kind of track.
            a.addVoice()
            a.inspecting = true
            for t in a.song.tracks {
                a.trackID = t.id
                await wait(0.5)
                func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
                let wide = scrolls(main!.contentView!).filter { s in
                    let x = s.convert(s.bounds, to: nil)
                    return x.minX > main!.frame.width - 420 && s.documentView != nil
                        && s.documentView!.frame.width > s.contentView.bounds.width + 1
                }
                check(
                    wide.isEmpty, "the panel fits for \(t.name)",
                    "\(wide.map { "\($0.documentView!.frame.width) in \($0.contentView.bounds.width)" })")
            }
            if let u = a.store?.url {
                a.leave()
                try? FileManager.default.removeItem(at: u)
            }
            a.open(u)
            await wait(0.5)
        }
        await together(a)
        // The parts of the song played live, as scenes, and kept.
        do {
            if a.song.markers?.isEmpty != false {
                a.edit { $0.markers = [Marker(name: "One", at: 0, length: 16), Marker(name: "Two", at: 16, length: 16)] }
            }
            let m = a.song.markers!.first { m in a.song.parts.contains { a.song.plays($0.id, in: m) } }
            if let m, let t = a.song.parts.first(where: { a.song.plays($0.id, in: m) }) {
                a.scenes = true
                await wait(0.4)
                a.launch(m.id)
                await wait(0.5)
                check(a.live.on && a.playing && a.live.show.now(t.id, at: a.engine.beat())?.part == m.id, "a scene plays at once")
                a.launch(nil, on: t.id)
                let next = a.live.show.next(t.id, at: a.engine.beat())
                check(
                    next != nil && next!.part == nil && next!.from.truncatingRemainder(dividingBy: 4) < 0.001,
                    "a cell stops on the next bar", "\(next?.from ?? -1)")
                a.launch(m.id, on: t.id)
                check(
                    a.live.show.next(t.id, at: a.engine.beat()) == nil || a.live.show.next(t.id, at: a.engine.beat())?.part == m.id,
                    "and goes on when it's clicked again")
                await wait(0.4)
                a.stop()
                check(!a.live.on && !a.playing && !a.live.show.isEmpty, "stopped, it can still be kept")
                let end = a.song.totalBeats
                a.keepScenes(replace: false)
                check(a.song.totalBeats > end && !a.scenes, "kept, it's at the end of the song", "\(end) to \(a.song.totalBeats)")
                a.undo()
            }
            a.scenes = false
        }
        a.regionSnap = 0
        try? FileManager.default.removeItem(at: u)
        print(failures == 0 ? "all fine" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
