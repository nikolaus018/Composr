import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI
import WebKit

/// Makes a beat from nothing the way a person does: real clicks and keys in the real window, never through the model. Each step says what somebody would expect to happen.
extension SelfTest {
    static func byHand(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("byhand")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        await wait(0.8)
        var n = 0
        var t = 0
        guard let w = main else {
            check(false, "a window")
            exit(1)
        }
        w.setContentSize(NSSize(width: 1280, height: 800))
        atOnce {
            a.browsing = false
            a.panelOpen = false
        }
        func shot(_ s: String) async {
            await wait(0.35)
            n += 1
            guard let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(
                to: dir.appendingPathComponent(String(format: "%02d-", n) + s + ".png"))
        }
        /// On a busy Mac a view comes up later. What counts is that it does.
        func until(_ f: () -> Bool) async { for _ in 0..<60 { if f() { return }; await wait(0.05) } }
        func find<V: NSView>(_ k: V.Type) -> V? {
            func f(_ v: NSView) -> V? {
                if let x = v as? V, !v.isHiddenOrHasHiddenAncestor { return x }
                // Asked lazily, every view was looked at twice on each level, and the search took seconds.
                for k in v.subviews { if let x = f(k) { return x } }
                return nil
            }
            return w.contentView.flatMap(f)
        }
        func ev(_ g: NSView, _ k: NSEvent.EventType, _ p: CGPoint, _ c: Int, _ m: NSEvent.ModifierFlags = []) -> NSEvent {
            t += 1
            return NSEvent.mouseEvent(
                with: k, location: g.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: t, clickCount: c, pressure: 1)!
        }
        func click(_ g: NSView, _ p: CGPoint, _ c: Int = 1) async {
            for k in 1...c {
                g.mouseDown(with: ev(g, .leftMouseDown, p, k))
                g.mouseUp(with: ev(g, .leftMouseUp, p, k))
                await wait(0.04)
            }
        }
        func drag(_ g: NSView, _ p: CGPoint, _ q: CGPoint, _ m: NSEvent.ModifierFlags = []) async {
            g.mouseDown(with: ev(g, .leftMouseDown, p, 1, m))
            for i in 1...8 {
                g.mouseDragged(
                    with: ev(
                        g, .leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * CGFloat(i) / 8, y: p.y + (q.y - p.y) * CGFloat(i) / 8), 1, m))
                await wait(0.01)
            }
            g.mouseUp(with: ev(g, .leftMouseUp, q, 1, m))
            await wait(0.06)
        }
        func key(_ code: UInt16, _ s: String = "", _ m: NSEvent.ModifierFlags = []) async {
            for k in [NSEvent.EventType.keyDown, .keyUp] {
                NSApp.sendEvent(
                    NSEvent.keyEvent(
                        with: k, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false,
                        keyCode: code)!)
                await wait(0.03)
            }
        }
        /// Editors that are partly hidden behind something, because what's around them asked for too much room.
        func hidden() -> [String] {
            var o: [String] = []
            func look(_ v: NSView) {
                if let x = v as? NSScrollView, x.documentView is TimeCanvas || x.documentView is NoteCanvas, !x.isHiddenOrHasHiddenAncestor,
                    x.visibleRect.width < x.bounds.width - 1.5
                {
                    o.append("\(type(of: x.documentView!)) shows \(Int(x.visibleRect.width)) of \(Int(x.bounds.width))")
                }
                v.subviews.forEach(look)
            }
            if let c = w.contentView { look(c) }
            return o
        }
        /// The playheads move with the display's own refresh, which stands still while it's asleep. Then they're moved by hand once, so the same thing is checked.
        let dark = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        if dark { print("the display is asleep, so playheads are moved by hand") }
        func beat() {
            guard dark else { return }
            for v in [find(RackCanvas.self), find(TracksCanvas.self)] as [TimeCanvas?] { _ = v?.perform(NSSelectorFromString("tick")) }
        }
        // SwiftUI may redraw in the middle of a change, with the old value still there. A song was open then, and the window went on showing the list. Here it's made to redraw at just that moment.
        a.newSong(named: "In and out")
        await until { find(TracksCanvas.self) != nil }
        var behind = 0
        let there = a.store?.url
        for k in 0..<12 {
            a.showLibrary()
            if k % 2 == 0 { a.store = nil }
            await wait(0.1)
            withObservationTracking { _ = k % 4 < 2 ? a.store == nil : a.showStart } onChange: {
                MainActor.assumeIsolated { w.contentView?.layoutSubtreeIfNeeded() }
            }
            if let there { a.open(there) }
            for _ in 0..<20 where find(TracksCanvas.self) == nil { await wait(0.03) }
            if find(TracksCanvas.self) == nil {
                behind += 1
                print("  round \(k)")
            }
        }
        check(behind == 0, "the window shows the song that was opened", "\(behind) of 12 times it didn't")
        a.newSong()
        await shot("blank")
        await until { find(RackCanvas.self) != nil }
        // Steps: four on the floor by clicking, hats by painting.
        guard let r = find(RackCanvas.self) else {
            check(false, "steps on screen")
            exit(1)
        }
        let sw = r.beatW / 4
        let one = RackView.row + RackView.gap
        func step(_ row: Int, _ k: Int) -> CGPoint { CGPoint(x: (CGFloat(k) + 0.5) * sw, y: CGFloat(row) * one + 19) }
        // Shortcuts work from the first second, before any menu was opened. They once didn't, and nothing noticed.
        await click(r, step(0, 6))
        check(a.rhythm?.hits.count == 1, "a click adds a step")
        await shortcut("z", .command)
        check(a.song.rhythms.allSatisfy { $0.hits.isEmpty }, "⌘Z takes it back")
        await shortcut("z", [.command, .shift])
        check(a.rhythm?.hits.count == 1, "⇧⌘Z does it again")
        await shortcut("z", .command)
        await shortcut("3", .command)
        check(a.screen == .mix, "⌘3 opens the mixer")
        await shortcut("3", .command)
        check(a.screen == .song, "and goes back")
        for k in [0, 4, 8, 12] { await click(r, step(0, k)) }
        for k in [4, 12] { await click(r, step(1, k)) }
        await drag(r, step(3, 0), step(3, 15))
        check(a.song.rhythms.map(\.hits.count).sorted() == [0, 2, 4, 16], "clicks and one stroke make a beat")
        await shot("beat")
        await key(49, " ")
        await wait(0.5)
        check(a.playing, "Space plays")
        await key(49, " ")
        await wait(0.15)
        let stood = a.engine.beat()
        check(!a.playing && stood > 0.1, "and stops where it is", "\(stood)")
        a.rewind()
        await wait(0.1)
        beat()
        if let h = r.layer?.sublayers?.first(where: { $0.zPosition == 10 }) {
            check(a.engine.beat() < 0.01 && (h.isHidden || h.frame.minX < 1), "the beginning is drawn there too", "\(h.frame.minX)")
        }
        // An instrument, notes by double-clicking.
        a.use(sound: Library.preset("Grand Piano"))
        await wait(0.3)
        a.newRegion(on: a.trackID!, at: 0)
        await wait(0.4)
        await shot("empty-roll")
        guard var g = a.grid else {
            check(false, "a piano roll")
            exit(1)
        }
        func at(_ b: Double, _ p: Int) -> CGPoint {
            CGPoint(x: b * g.beatW + 3, y: (CGFloat(g.state.rows.firstIndex(of: p)!) + 0.5) * g.rowH)
        }
        for (b, p) in [(0.0, 60), (1, 63), (2, 67), (3, 58)] { await click(g, at(b, p), 2) }
        check(a.gridNotes.count == 4, "double-clicks write notes", "\(a.gridNotes.count)")
        await shot("four-notes")
        a.screen = .mix
        await wait(0.3)
        a.screen = .song
        await wait(0.4)
        await until { a.grid?.window != nil && a.grid?.notesInView == true }
        check(a.grid?.notesInView == true, "every note is still in sight after a look at the mixer")
        guard let back = a.grid else {
            check(false, "a piano roll after the mixer")
            exit(1)
        }
        g = back
        atOnce { a.panelOpen = true }
        await wait(0.5)
        check(g.notesInView, "every note stays in sight when a panel opens")
        await shot("panel-open")
        atOnce { a.panelOpen = false }
        await wait(0.3)
        // The tracks: a second region for the drums, further on.
        guard var l = find(TracksCanvas.self) else {
            check(false, "tracks")
            exit(1)
        }
        let snap = a.regionSnap
        a.regionSnap = a.song.barLength
        let kit0 = a.song.parts[0].id
        let piano = a.song.parts[1].id
        func open(_ t: ID, _ k: Int) { a.open(region: a.song.regions(on: t)[k].use.id) }
        func spot(_ beat: Double, _ row: Int) -> CGPoint {
            CGPoint(x: beat * l.beatW, y: TracksCanvas.top + (CGFloat(row) + 0.7) * a.trackHeight)
        }
        await click(l, spot(17, 0), 2)
        check(
            a.song.regions(on: kit0).map(\.start) == [0, 16] && a.part?.lanes.count == 4, "a double-click makes a region, with its drums")
        await shot("new-region")
        await wait(0.3)
        if let r = find(RackCanvas.self) {
            let sw = r.beatW / 4
            for k in 0..<4 { await click(r, CGPoint(x: (CGFloat(k * 4 + 2) + 0.5) * sw, y: step(0, 0).y)) }
        }
        check(a.rhythm?.hits.count == 4, "and steps go into it", "\(a.rhythm?.hits.count ?? -1)")
        a.seek(0)
        await wait(0.15)
        await click(l, spot(17, 0))
        await wait(0.15)
        check(abs(a.engine.beat()) < 0.01, "choosing a region leaves the playhead alone", "\(a.engine.beat())")
        await key(49, " ")
        await wait(0.4)
        check(a.playing && a.engine.beat() < 2, "so Space plays from where you were")
        await key(49, " ")
        // Copy a region, look at the mixer, come back: the zoom, the place and the copy are still there, and it lands where you click.
        await click(l, spot(17, 0))
        await shortcut("c", .command)
        l.zoomStep(1.4)
        l.zoomStep(1.4)
        let wide = l.beatW
        a.screen = .mix
        await wait(0.3)
        a.screen = .song
        await wait(0.4)
        await until { find(TracksCanvas.self).map { $0.s.blocks.count == a.song.arrangement.count && $0.visibleRect.width > 300 } == true }
        guard let again = find(TracksCanvas.self) else {
            check(false, "tracks after the mixer")
            exit(1)
        }
        l = again
        check(abs(l.beatW - wide) < 0.5, "the tracks are as far zoomed in as before the mixer", "\(l.beatW) and \(wide)")
        l.zoomToFit()
        let count = a.song.arrangement.count
        await click(l, spot(25, 0))
        await shortcut("v", .command)
        check(
            a.song.arrangement.count == count + 1 && a.song.regions(on: kit0).map(\.start) == [0, 16, 24],
            "a copied region survives the mixer and lands where you clicked",
            "\(a.song.regions(on: kit0).map(\.start)) mark \(l.mark.map { "\($0.beat) \($0.track == kit0)" } ?? "none") keys here \(a.surface === l) shown \(l.window != nil) beat \(l.beatW) all \(a.song.placed.map { "\($0.start) \(a.song.track(of: $0.use) == kit0)" }) \(a.undoName) \(a.notice ?? "") text \(NSApp.keyWindow?.firstResponder is NSTextView) sheet \(a.sheetUp)"
        )
        await shot("pasted-region")
        a.undo()
        check(a.song.arrangement.count == count, "one undo takes it back")
        await wait(0.2)
        // Below it the piano roll is open. A chosen region still answers to the keys, whatever the editor shows and also after playing; they go to the notes once you go there.
        await click(l, spot(2, 1))
        check(a.useID == a.song.regions(on: piano)[0].use.id && a.pane == .roll, "clicking a region opens it, in its editor")
        await wait(0.3)
        await shortcut("d", .command)
        check(
            a.song.regions(on: piano).count == 2, "⌘D copies a region that was just opened",
            "\(a.song.regions(on: piano).count) keys here \(a.surface === l) chosen \(a.regionsPicked.count) \(a.undoName) \(a.notice ?? "")"
        )
        a.undo()
        await wait(0.1)
        await click(l, spot(2, 1))
        await key(49, " ")
        await wait(0.3)
        await key(49, " ")
        await wait(0.2)
        await key(51)
        check(a.song.regions(on: piano).isEmpty, "Delete removes the chosen region after listening")
        a.undo()
        await wait(0.2)
        await click(l, spot(2, 1))
        await wait(0.2)
        await shortcut("2", .command)
        await wait(0.2)
        await shortcut("a", .command)
        check(
            a.picked.count == a.gridNotes.count && !a.picked.isEmpty, "⌘2 gives the keys to the notes",
            "\(a.picked.count) of \(a.gridNotes.count)")
        a.picked = []
        // Every editor can be reached by its tab, also back from automation.
        a.tab = .automation
        await shot("automation-drums")
        a.tab = .notes
        a.pane = .roll
        await shot("roll-again")
        a.screen = .mix
        await shot("mixer")
        a.screen = .song
        // A row goes to another region by copy and paste.
        open(kit0, 0)
        await wait(0.3)
        await until { find(RackCanvas.self) != nil }
        if let r = find(RackCanvas.self) {
            a.laneID = a.part?.lanes[3].id
            a.surface = r
            let hats = a.rhythm?.hits.count ?? 0
            check(r.copyOut(), "a row can be copied")
            open(kit0, 1)
            a.laneID = a.part?.lanes[3].id
            await wait(0.2)
            _ = a.surface?.pasteIn()
            check(a.rhythm?.hits.count == hats && hats == 16, "and pasted into another region", "\(a.rhythm?.hits.count ?? 0)")
            await shot("pasted")
        } else {
            check(
                false, "the steps are back",
                "\(a.tab) \(a.pane) \(a.screen) drums \(a.isDrums) region \(a.useID == a.song.regions(on: kit0).first?.use.id) track \(a.trackID == kit0) lanes \(a.part?.lanes.count ?? -1) \(a.notice ?? "")"
            )
        }
        w.setContentSize(NSSize(width: 960, height: 600))
        atOnce { a.panelOpen = true }
        a.trackID = a.song.parts.first { $0.kind == .instrument }!.id
        a.pane = .roll
        await wait(0.2)
        await shot("small-roll")
        check(hidden().isEmpty, "nothing is pushed aside: small-roll", hidden().joined(separator: ", "))
        open(piano, 0)
        a.pickAll()
        await shot("small-selected")
        check(hidden().isEmpty, "nothing is pushed aside: small-selected", hidden().joined(separator: ", "))
        a.picked = []
        open(kit0, 0)
        await shot("small-steps")
        check(hidden().isEmpty, "nothing is pushed aside: small-steps", hidden().joined(separator: ", "))
        a.tab = .automation
        await shot("small-automation")
        check(hidden().isEmpty, "nothing is pushed aside: small-automation", hidden().joined(separator: ", "))
        a.tab = .notes
        atOnce { a.panelOpen = false }
        w.setContentSize(NSSize(width: 1280, height: 800))
        open(kit0, 1)
        await wait(0.3)
        let was = a.useID
        await key(124)
        await key(123)
        check(a.useID == was, "arrow keys leave the open region alone")
        // Undo all the way back to nothing.
        let whole = a.song
        var steps = 0
        while a.canUndo, steps < 200 {
            a.undo()
            steps += 1
        }
        check(
            a.song.rhythms.allSatisfy { $0.hits.isEmpty } && a.song.arrangement.count == 1, "undo goes all the way back", "\(steps) steps")
        while a.canRedo { a.redo() }
        if a.song != whole {
            let e = JSONEncoder()
            e.outputFormatting = [.sortedKeys, .prettyPrinted]
            let x = (try? e.encode(whole)).map { String(decoding: $0, as: UTF8.self).components(separatedBy: "\n") } ?? []
            let y = (try? e.encode(a.song)).map { String(decoding: $0, as: UTF8.self).components(separatedBy: "\n") } ?? []
            print("different after redo: \(x.count) and \(y.count) lines")
            for (p, q) in zip(x, y) where p != q { print("  \(p)  |  \(q)") }
        }
        check(a.song == whole, "and redo brings it all back")
        await shot("end")
        // While it plays, the line moves over the tracks and through the region under it.
        open(kit0, 0)
        a.play(from: 0)
        await wait(0.9)
        beat()
        await until { find(RackCanvas.self)?.head.isHidden == false && (find(TracksCanvas.self)?.head.frame.minX ?? 0) > 1 }
        let over = find(TracksCanvas.self)?.head
        check(
            over?.isHidden == false && over!.frame.minX > 1 && find(RackCanvas.self)?.head.isHidden == false,
            "the playhead moves over the tracks and through the open region",
            "\(over?.isHidden == false) \(over?.frame.minX ?? -1) \(find(RackCanvas.self)?.head.isHidden == false) \(a.pane) \(a.engine.beat()) \(a.playing)"
        )
        a.stop()
        a.rewind()
        await wait(0.3)
        // Copy and paste mean the same everywhere: it lands where you last clicked, never where the pointer happens to be.
        open(kit0, 0)
        a.automating = "volume"
        a.tab = .automation
        await wait(0.4)
        if let c = find(CurveCanvas.self) {
            func bar(_ n: Double, _ y: CGFloat) -> CGPoint { CGPoint(x: n * 4 * c.beatW, y: y) }
            await click(c, bar(0.25, 60), 2)
            await click(c, bar(0.5, 90), 2)
            await drag(c, bar(0.1, 20), bar(0.7, 140))
            await shortcut("c", .command)
            await click(c, bar(2.0, 150))
            await shortcut("v", .command)
            let p = (a.automation(kit0).first { $0.target == "volume" }?.points ?? []).map(\.beat).sorted()
            check(p == [1, 2, 8, 9], "automation is pasted where you clicked", "\(p)")
            a.undo()
        } else {
            check(false, "an automation editor")
        }
        a.tab = .notes
        a.addTrack(.audio)
        a.engine.flush()
        let tone = (0..<96_000).map { Float(sin(Double($0) * 0.03)) * 0.2 }
        a.keepVoice(Recording(channels: [tone], passes: [0], passLength: 2, startBeat: 0, dropped: 0), play: false)
        a.stop()
        await wait(0.5)
        let sung = a.trackID!
        if let c = find(TracksCanvas.self), let one = a.song.regions(on: sung).first, let clip = a.song.clip(in: one.use.id) {
            l = c
            await click(c, spot(one.start + 0.8, 2))
            await shortcut("c", .command)
            await click(c, spot(17, 2))
            await shortcut("v", .command)
            let g = a.song.regions(on: sung)
            check(
                g.count == 2 && g.last?.start == 16 && a.song.clip(in: g.last!.use.id)?.takes.map(\.file) == clip.takes.map(\.file),
                "a recording is copied and pasted where you clicked", "\(g.map(\.start))")
            await shot("pasted-recording")
            a.undo()
            check(a.song.regions(on: sung).count == 1, "and one undo takes it away")
        } else {
            check(false, "a recording to copy", "\(a.song.regions(on: sung).count)")
        }
        a.regionSnap = snap
        open(kit0, 0)
        await wait(0.2)
        // The mixer: a fader follows the pointer all the way, in one undo step, and a double-click brings it back to 0.
        inFront(w)
        a.screen = .mix
        a.browsing = false
        atOnce { a.panelOpen = false }
        await wait(0.8)
        // What follows a press has to be waiting already, because the press itself waits for it.
        func made(_ k: NSEvent.EventType, _ p: NSPoint, _ c: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(
                with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                context: nil, eventNumber: t, clickCount: c, pressure: 1)!
        }
        func press(_ p: NSPoint, along: [NSPoint] = [], _ c: Int = 1) async {
            t += 1
            for q in along { NSApp.postEvent(made(.leftMouseDragged, q, c), atStart: false) }
            NSApp.postEvent(made(.leftMouseUp, along.last ?? p, c), atStart: false)
            NSApp.sendEvent(made(.leftMouseDown, p, c))
            await wait(0.05)
        }
        // The meter stands beside the fader and is as tall: 34 points of fader, 18 of numbers, 6 between.
        func meters(_ v: NSView) -> [MeterView] { (v as? MeterView).map { [$0] } ?? v.subviews.flatMap(meters) }
        if let m = w.contentView.map(meters)?.min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }),
            let one = a.song.tracks.first
        {
            let f = m.convert(m.bounds, to: nil)
            let at = CGRect(x: f.minX - 64, y: f.minY, width: 34, height: f.height)
            let H = at.height - 24
            let knob = NSPoint(x: at.midX, y: at.maxY - 12 - (1 - Fader.pos(one.volume)) * H)
            let steps = a.undoStack.count
            // The first click on a window that wasn't in front only brings it there.
            await press(NSPoint(x: knob.x, y: 24))
            let was = one.volume
            await press(knob, along: (1...10).map { NSPoint(x: knob.x, y: knob.y - CGFloat($0) * 6) })
            await wait(0.3)
            let now = a.song.tracks[0].volume
            let want = Fader.db(Fader.pos(was) - 60 / H)
            check(
                abs(now - want) < 0.6 && a.undoStack.count == steps + 1, "a fader follows the pointer",
                String(format: "%.1f to %.1f dB, expected %.1f, %d steps", was, now, want, a.undoStack.count - steps))
            for k in 1...2 { await press(knob, k) }
            await wait(0.2)
            check(a.song.tracks[0].volume == 0, "a double-click brings it to 0")
            // Typing a level: Return is the end of it, and Space plays again. The field once kept the cursor, and Space went into it.
            let box = NSPoint(x: knob.x, y: f.minY - 20)
            for k in 1...2 { await press(box, k) }
            await wait(0.2)
            if let e = w.firstResponder as? NSTextView {
                e.selectAll(nil)
                e.insertText("-9", replacementRange: NSRange(location: NSNotFound, length: 0))
                typing = true
                await key(36, "\r")
                await wait(0.3)
                typing = false
                check(
                    a.song.tracks[0].volume == -9 && !(w.firstResponder is NSTextView), "a typed level goes in with Return",
                    "\(a.song.tracks[0].volume), cursor in \(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
                await key(49, " ")
                await wait(0.3)
                check(a.playing, "and Space plays again")
                a.stop()
            } else {
                check(false, "a level to type into")
            }
            while a.undoStack.count > steps { a.undo() }
        } else {
            check(false, "a fader on screen")
        }
        a.screen = .song
        await wait(0.4)
        // Writing: ⌘4 puts the cursor in the lyrics, and it's still there after a look at another app.
        a.singing = true
        atOnce { a.panelOpen = false }
        await shortcut("4", .command)
        await wait(0.7)
        check(w.firstResponder is NSTextView, "⌘4 is ready to write")
        (w.firstResponder as? NSTextView)?.insertText("one line", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(a.song.lyrics == "one line", "and the words are in the song")
        var trail: [String] = []
        func who() { trail.append(w.firstResponder.map { "\(type(of: $0))" } ?? "nobody") }
        who()
        for n in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.post(name: n, object: w)
            who()
            await wait(0.1)
            who()
        }
        await wait(0.7)
        who()
        check(w.firstResponder is NSTextView, "coming back from another app, the cursor is still there", trail.joined(separator: " > "))
        w.makeFirstResponder(nil)
        // Choosing a kit without the mouse. The arrows once moved the song's blocks while the list looked on.
        if let kit = a.song.parts.first(where: { $0.kind == .drums }) {
            a.trackID = kit.id
            let was = kit.sound?.preset
            let placed = a.song.arrangement
            typing = true
            await shortcut("b", .command)
            await wait(0.8)
            (w.firstResponder as? NSTextView)?.insertText("kit", replacementRange: NSRange(location: NSNotFound, length: 0))
            await wait(0.4)
            for _ in 0..<3 {
                await key(125, "\u{F701}")
                await wait(0.3)
            }
            check(
                w.firstResponder is NSTableView && a.song.arrangement == placed, "⌘B, a word and the arrows go through the sounds",
                "\(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
            await key(36, "\r")
            await wait(0.5)
            let now = a.song.track(kit.id)?.sound?.preset
            await key(51, "\u{7f}")
            await wait(0.2)
            check(
                now != was && a.song.track(kit.id)?.sound?.preset == now && a.song.arrangement == placed,
                "Return takes one, and Delete there leaves the song alone", "\(was ?? "-") to \(now ?? "-")")
            a.undo()
            check(a.song.track(kit.id)?.sound?.preset == was, "as one step")
            await shortcut("s", [.command, .control])
            typing = false
            await wait(0.8)
            check(
                !a.browsing && !(w.firstResponder is NSTextView) && !(w.firstResponder is NSTableView),
                "closing the browser frees the keyboard", "\(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
        } else {
            check(false, "a drum channel")
        }
        // ⌘J with the panel closed: you can write at once. Opening the panel by itself leaves the keyboard with the song.
        atOnce {
            a.panelOpen = false
            a.claudeOpen = false
        }
        await wait(0.5)
        await shortcut("j", .command)
        await wait(1.2)
        check(
            a.assistant.open && w.firstResponder is NSTextView, "⌘J opens Claude, ready to write",
            "\(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
        // With both open, the keys go from one to the other. They closed the one you wanted to write in once.
        let roomWas = a.room
        a.room = 1800
        a.assistant.chat.draft = "half a thought"
        await shortcut("4", .command)
        await wait(0.8)
        check(
            a.lyricsOpen && a.claudeOpen && LyricsText.typing, "⌘4 goes from Claude into the lyrics",
            "\(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
        await shortcut("j", .command)
        await wait(0.8)
        check(
            a.lyricsOpen && a.claudeOpen && !LyricsText.typing && w.firstResponder is NSTextView
                && a.assistant.chat.draft == "half a thought",
            "and ⌘J back, to what was typed there", "\(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
        await shortcut("j", .command)
        await wait(0.5)
        check(!a.claudeOpen && a.lyricsOpen, "pressed while you write there, it closes the panel")
        a.assistant.chat.draft = ""
        w.makeFirstResponder(nil)
        atOnce {
            a.claudeOpen = false
            a.lyricsOpen = false
        }
        a.room = roomWas
        await wait(0.5)
        // Undo in the lyrics takes back a line, not everything that was typed.
        let words = a.song.lyrics
        a.edit { $0.lyrics = "" }
        a.lyricsOpen = true
        a.singing = false
        await wait(0.8)
        if let v = find(NSTextView.self) {
            w.makeFirstResponder(v)
            v.insertText("one more night", replacementRange: v.selectedRange())
            turn()
            await wait(0.1)
            v.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            turn()
            await wait(0.1)
            v.insertText("under the light", replacementRange: v.selectedRange())
            turn()
            await wait(0.2)
            let all = v.string
            v.undoManager?.undo()
            await wait(0.2)
            check(
                all == "one more night\nunder the light" && v.string.hasPrefix("one more night"), "undo in the lyrics goes line by line",
                "\(v.string)")
            w.makeFirstResponder(nil)
        } else {
            check(false, "the lyrics are open")
        }
        a.edit { $0.lyrics = words }
        // Tapping in the lyrics: Space and Return tap, and neither stops the music.
        let old = a.song.lyrics
        a.edit { $0.lyrics = "one\ntwo\nthree" }
        a.lyricsOpen = true
        a.singing = true
        a.startTiming()
        await wait(0.7)
        await key(49, " ")
        await wait(0.6)
        let after = a.timed.count
        await key(36, "\r")
        await wait(0.6)
        check(
            after == 1 && a.timed.count == 2 && a.playing, "Space and Return tap in a line",
            "\(after), \(a.timed.count), playing \(a.playing), cursor in \(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing")")
        await key(49, " ")
        await wait(0.4)
        check(a.timingLines == nil && a.cues.count == 3 && !a.playing, "the last line ends it", "\(a.cues.map(\.beat))")
        a.startTiming()
        await wait(0.5)
        await key(53, "\u{1b}")
        await wait(0.2)
        check(a.timingLines == nil && !a.playing && a.cues.count == 3, "Esc leaves it as it was")
        a.edit { $0.lyrics = old }
        a.singing = false
        // A new song that was only talked about is kept with its chat. One that was only looked at isn't.
        let mine = a.store!.url
        a.newSong()
        let talked = a.store!.url
        for _ in 0..<40 where a.assistant.chat.signedIn == nil { await wait(0.1) }
        a.assistant.chat.ask("hello")
        for _ in 0..<60 where a.assistant.chat.busy { await wait(0.1) }
        a.newSong()
        let looked = a.store!.url
        a.open(mine)
        check(
            FileManager.default.fileExists(atPath: talked.path) && !FileManager.default.fileExists(atPath: looked.path),
            "a chat isn't thrown away with an empty song")
        try? FileManager.default.removeItem(at: talked)
        let c = a.assistant.chat
        for _ in 0..<40 where c.signedIn == nil {
            c.checkSignIn()
            await wait(0.1)
        }
        c.checkSignIn(again: true)
        await wait(0.6)
        check(c.signedIn == true && c.account == "someone@example.com", "the account is shown", c.account ?? "-")
        // The page you sign in to YouTube on has the keys while it's in front. ⌘V once pasted notes into the song behind it, so no password could be pasted.
        YouTube.offline = "<input id=a value=hello>"
        let songBefore = a.song
        YouTube.shared.signIn()
        await wait(1)
        if let sheet = NSApp.windows.first(where: { $0.title == "Sign In to YouTube" }),
            let web = { () -> WKWebView? in
                func f(_ v: NSView) -> WKWebView? { v as? WKWebView ?? v.subviews.lazy.compactMap(f).first }
                return sheet.contentView.flatMap(f)
            }()
        {
            sheet.makeFirstResponder(web)
            _ = try? await web.evaluateJavaScript("a.focus(); a.setSelectionRange(5, 5); 0")
            typedIn = sheet
            typing = true
            await shortcut("a", .command)
            await wait(0.3)
            await shortcut("r", .command)
            await shortcut("d", .command)
            await wait(0.4)
            typing = false
            typedIn = nil
            let marked = (try? await web.evaluateJavaScript("a.selectionEnd - a.selectionStart")) as? Int
            check(marked == 5, "shortcuts reach the sign-in page", "\(marked ?? -1) of 5 letters selected")
            check(a.recording == nil && a.song == songBefore && a.picked.isEmpty, "and leave the song behind it alone")
            sheet.close()
            await wait(0.3)
            check(!YouTube.shared.inFront, "afterwards they're the song's again")
            await shortcut("3", .command)
            check(a.screen == .mix, "as before")
            a.screen = .song
        } else {
            check(false, "the sign-in window")
        }
        YouTube.offline = nil
        // An account that's used up says so with its name, and after switching the question is asked again by a new Claude.
        c.ask("used up")
        for _ in 0..<80 where c.busy { await wait(0.1) }
        check(
            c.lines.last?.failed == true && Chat.isLimit(c.lines.last?.text ?? ""), "a used-up account is recognised",
            c.lines.last?.text ?? "-")
        // It can go out again by itself.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Vienna")!
        let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 20, minute: 24))!
        let r1 = Chat.resets("You've hit your 5-hour limit \u{00B7} resets 9:40pm (Europe/Vienna)", from: evening, in: cal)
        let r2 = Chat.resets("You've hit your limit \u{00B7} resets 8am", from: evening, in: cal)
        check(
            r1 == evening.addingTimeInterval(77 * 60) && r2 == evening.addingTimeInterval(11 * 3600 + 37 * 60)
                && Chat.resets("resets Friday") == nil,
            "it knows when there's more", "\(String(describing: r1)) \(String(describing: r2))")
        let said = c.lines.filter(\.mine).count
        c.askLater(Date().addingTimeInterval(0.6))
        check(c.later != nil, "the message is set to go out later")
        await wait(1)
        for _ in 0..<80 where c.busy { await wait(0.1) }
        check(
            c.later == nil && c.lines.filter(\.mine).count == said && c.lines.last?.failed == true, "and goes out once, by itself",
            "\(c.lines.filter(\.mine).count) of \(said)")
        c.askLater(Date().addingTimeInterval(600))
        c.askLater(nil)
        check(c.later == nil, "or not, if it's called off")
        let flag = AppModel.home.appendingPathComponent("other-account")
        try? Data().write(to: flag)
        c.checkSignIn(again: true)
        for _ in 0..<50 where c.account != "other@example.com" { await wait(0.1) }
        check(c.account == "other@example.com", "another account is noticed", c.account ?? "-")
        c.switched(to: c.account ?? "")
        for _ in 0..<80 where c.busy { await wait(0.1) }
        check(
            c.lines.last?.failed != true && c.lines.last?.text.contains("used up") == true, "and the question is asked again",
            c.lines.last?.text ?? "-")
        try? FileManager.default.removeItem(at: flag)
        a.leave()
        print(failures == 0 ? "all fine" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
