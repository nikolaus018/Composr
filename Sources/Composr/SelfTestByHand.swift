import AppKit
import SwiftUI
import ComposrCore
import ComposrEngine

/// Makes a beat from nothing the way a person does: real clicks and keys in the real window, never through the model. Each step says what somebody would expect to happen.
extension SelfTest {
    static func byHand(_ a: AppModel) async {
        let dir = AppModel.home.appendingPathComponent("byhand"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); await wait(0.8); var n = 0, t = 0
        guard let w = main else { check(false, "a window"); exit(1) }; w.setContentSize(NSSize(width: 1280, height: 800)); atOnce { a.browsing = false; a.panelOpen = false }
        func shot(_ s: String) async { await wait(0.35); n += 1; guard let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }; v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(String(format: "%02d-", n) + s + ".png")) }
        func find<V: NSView>(_ k: V.Type) -> V? { func f(_ v: NSView) -> V? { if let x = v as? V, !v.isHiddenOrHasHiddenAncestor { return x }; return v.subviews.lazy.compactMap(f).first }; return w.contentView.flatMap(f) }
        func ev(_ g: NSView, _ k: NSEvent.EventType, _ p: CGPoint, _ c: Int, _ m: NSEvent.ModifierFlags = []) -> NSEvent { t += 1; return NSEvent.mouseEvent(with: k, location: g.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: t, clickCount: c, pressure: 1)! }
        func click(_ g: NSView, _ p: CGPoint, _ c: Int = 1) async { for k in 1...c { g.mouseDown(with: ev(g, .leftMouseDown, p, k)); g.mouseUp(with: ev(g, .leftMouseUp, p, k)); await wait(0.04) } }
        func drag(_ g: NSView, _ p: CGPoint, _ q: CGPoint, _ m: NSEvent.ModifierFlags = []) async { g.mouseDown(with: ev(g, .leftMouseDown, p, 1, m)); for i in 1...8 { g.mouseDragged(with: ev(g, .leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * CGFloat(i) / 8, y: p.y + (q.y - p.y) * CGFloat(i) / 8), 1, m)); await wait(0.01) }; g.mouseUp(with: ev(g, .leftMouseUp, q, 1, m)); await wait(0.06) }
        func key(_ code: UInt16, _ s: String = "", _ m: NSEvent.ModifierFlags = []) async { for k in [NSEvent.EventType.keyDown, .keyUp] { NSApp.sendEvent(NSEvent.keyEvent(with: k, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!); await wait(0.03) } }
        /// Editors that are partly hidden behind something, because what's around them asked for too much room.
        func hidden() -> [String] { var o: [String] = []; func look(_ v: NSView) { if let x = v as? NSScrollView, x.documentView is TimeCanvas || x.documentView is NoteCanvas, !x.isHiddenOrHasHiddenAncestor, x.visibleRect.width < x.bounds.width - 1.5 { o.append("\(type(of: x.documentView!)) shows \(Int(x.visibleRect.width)) of \(Int(x.bounds.width))") }; v.subviews.forEach(look) }; if let c = w.contentView { look(c) }; return o }
        a.newSong(); await shot("blank")
        // Steps: four on the floor by clicking, hats by painting.
        guard let r = find(RackCanvas.self) else { check(false, "steps on screen"); exit(1) }; let sw = r.beatW / 4, one = RackView.row + RackView.gap; func step(_ row: Int, _ k: Int) -> CGPoint { CGPoint(x: (CGFloat(k) + 0.5) * sw, y: CGFloat(row) * one + 19) }
        for k in [0, 4, 8, 12] { await click(r, step(0, k)) }; for k in [4, 12] { await click(r, step(1, k)) }; await drag(r, step(3, 0), step(3, 15)); check(a.song.rhythms.map(\.hits.count).sorted() == [0, 2, 4, 16], "clicks and one stroke make a beat"); await shot("beat")
        await key(49, " "); await wait(0.5); check(a.playing && a.loopSection, "Space plays the pattern"); await key(49, " "); await wait(0.15); check(!a.playing && a.engine.beat() < 0.01, "and stops it, back at the top", "\(a.engine.beat())")
        // An instrument, notes by double-clicking.
        a.use(sound: Library.preset("Grand Piano")); await wait(0.4); await shot("empty-roll"); guard let g = a.grid else { check(false, "a piano roll"); exit(1) }
        func at(_ b: Double, _ p: Int) -> CGPoint { CGPoint(x: b * g.beatW + 3, y: (CGFloat(g.state.rows.firstIndex(of: p)!) + 0.5) * g.rowH) }
        for (b, p) in [(0.0, 60), (1, 63), (2, 67), (3, 58)] { await click(g, at(b, p), 2) }; check(a.gridNotes.count == 4, "double-clicks write notes", "\(a.gridNotes.count)"); await shot("four-notes")
        atOnce { a.panelOpen = true }; await wait(0.5); check(g.notesInView, "every note stays in sight when a panel opens"); await shot("panel-open"); atOnce { a.panelOpen = false }; await wait(0.3)
        // The playlist: another pattern, placed by double-clicking, then the whole thing as a song.
        guard let l = find(PlaylistCanvas.self) else { check(false, "a playlist"); exit(1) }; let first = a.sectionID!
        func spot(_ bar: Double, _ row: Int) -> CGPoint { CGPoint(x: (bar - 1 + 0.4) * 4 * l.beatW, y: PlaylistCanvas.ruler + (CGFloat(row) + 0.5) * PlaylistCanvas.row) }
        a.toggleLoop(); a.newPattern(); await wait(0.2); check(a.loopSection, "a new pattern is what you hear, although the song was chosen"); await shot("new-pattern")
        a.pane = .steps; await wait(0.3); if let r = find(RackCanvas.self) { for k in 0..<4 { await click(r, step(0, k * 4 + 2)) } }; await click(l, spot(2, 0), 2); check(a.song.arrangement.count == 2, "a double-click places it"); await shot("placed")
        a.toggleLoop(); a.seek(0); await wait(0.15); await click(l, spot(2, 0)); await wait(0.15); check(abs(a.engine.beat()) < 0.01, "choosing a block leaves the playhead alone", "\(a.engine.beat())"); await key(49, " "); await wait(0.4); check(a.playing && a.engine.beat() < 2, "so Space plays from where you were"); await key(49, " ")
        await click(l, spot(1, 0)); check(a.sectionID == first, "clicking the first block opens its pattern"); check(a.pane == .steps || a.pane == .roll, "in an editor")
        // Every editor can be reached by its tab, also back from automation.
        a.tab = .automation; await shot("automation-drums"); a.tab = .notes; a.pane = .roll; await shot("roll-again"); a.screen = .mix; await shot("mixer"); a.screen = .song
        // A row goes to another pattern by copy and paste. Arrow keys never change what's open.
        a.pane = .steps; a.open(pattern: first); await wait(0.3); if let r = find(RackCanvas.self) { a.trackID = a.song.parts[0].id; a.laneID = a.part?.lanes[3].id; a.surface = r; let hats = a.rhythm?.hits.count ?? 0; check(r.copyOut(), "a row can be copied"); a.open(pattern: a.song.sections[1].id); a.trackID = a.song.parts[0].id; a.laneID = a.part?.lanes[3].id; await wait(0.2); _ = a.surface?.pasteIn(); check(a.rhythm?.hits.count == hats && hats == 16, "and pasted into another pattern", "\(a.rhythm?.hits.count ?? 0)"); await shot("pasted") }
        do { let piano = a.song.parts.first { $0.kind == .instrument }!.id; a.open(pattern: first); a.trackID = piano; let n = a.gridNotes.map(\.pitch); check(a.copyRow(), "so can a melody"); a.open(pattern: a.song.sections[1].id); a.trackID = piano; _ = a.pasteRow(); check(a.gridNotes.map(\.pitch) == n && n.count == 4, "and it arrives note for note", "\(a.gridNotes.map(\.pitch))"); a.undo() }
        w.setContentSize(NSSize(width: 960, height: 600)); atOnce { a.panelOpen = true }; a.trackID = a.song.parts.first { $0.kind == .instrument }!.id; a.pane = .roll; await shot("small-roll"); check(hidden().isEmpty, "nothing is pushed aside: small-roll", hidden().joined(separator: ", ")); a.open(pattern: first); a.trackID = a.song.parts.first { $0.kind == .instrument }!.id; a.pickAll(); await shot("small-selected"); check(hidden().isEmpty, "nothing is pushed aside: small-selected", hidden().joined(separator: ", ")); a.picked = []; a.pane = .steps; await shot("small-steps"); check(hidden().isEmpty, "nothing is pushed aside: small-steps", hidden().joined(separator: ", ")); a.tab = .automation; await shot("small-automation"); check(hidden().isEmpty, "nothing is pushed aside: small-automation", hidden().joined(separator: ", ")); a.tab = .notes; atOnce { a.panelOpen = false }; w.setContentSize(NSSize(width: 1280, height: 800)); a.open(pattern: a.song.sections[1].id); await wait(0.3)
        let was = a.sectionID; await key(124); await key(123); check(a.sectionID == was, "arrow keys leave the open pattern alone")
        // Undo all the way back to nothing.
        var steps = 0; while a.canUndo, steps < 200 { a.undo(); steps += 1 }; check(a.song.rhythms.allSatisfy { $0.hits.isEmpty } && a.song.arrangement.count == 1, "undo goes all the way back", "\(steps) steps"); while a.canRedo { a.redo() }; check(a.song.arrangement.count == 2 && a.song.parts.count == 2, "and redo brings it all back"); await shot("end")
        let c = a.assistant.chat; for _ in 0..<40 where c.signedIn == nil { c.checkSignIn(); await wait(0.1) }; c.checkSignIn(again: true); await wait(0.6); check(c.signedIn == true && c.account == "someone@example.com", "the account is shown", c.account ?? "-"); c.signOut(); for _ in 0..<40 where c.signedIn != false { await wait(0.1) }; check(c.signedIn == false && c.account == nil, "and can be signed out")
        a.leave(); print(failures == 0 ? "all fine" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
    }
}
