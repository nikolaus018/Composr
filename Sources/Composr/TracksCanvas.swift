import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// A stretch of time on some of the tracks, chosen by dragging across them.
struct TimeSpan: Equatable {
    var a: Double, b: Double, tracks: Set<ID>
    var length: Double { b - a }
}
struct TracksState: Equatable {
    struct Lane: Equatable {
        var id: ID, kind: TrackKind, hue: Int, off: Bool, curves: [AutomationLane] = []
        /// All tracks of a folded group, which this one row stands for.
        var stack: [ID] = []
        var tracks: [ID] { stack.isEmpty ? [id] : stack }
    }
    struct Block: Equatable {
        var id: ID, track: ID, content: ID, name: String, hue: Int, start: Double, length: Double, natural: Double, skip: Double,
            muted: Bool,
            linked: Bool, transpose: Int, art: PatternArt, fadeIn: Double, fadeOut: Double, sound: Bool
        /// The regions of a folded group that are shown as this one. Whatever happens to it happens to all of them.
        var of: [ID] = []
        var real: [ID] { of.isEmpty ? [id] : of }
        var end: Double { start + length }
        var loops: Bool { length > natural - skip + 0.001 }
    }
    var lanes: [Lane] = [], blocks: [Block] = [], markers: [Marker] = [], tempos: [TempoChange] = [], keys: [KeyChange] = [],
        lines = BarLines(bar: 4), bar = 4.0,
        snap = 1.0,
        playing = false, end = 0.0
    /// Every track of the song, also those that aren't in sight.
    var every: Set<ID> = []
    var open: ID?, track: ID?, picked: Set<ID> = [], span: TimeSpan?, cycle: ClosedRange<Double>?, cycling = false, tall: CGFloat = 60
}

/// The song: a lane for every track, with everything that plays on it where it plays.
final class TracksCanvas: TimeCanvas {
    static let ruler: CGFloat = 22, parts: CGFloat = 20
    static var top: CGFloat { ruler + parts }
    private(set) var s = TracksState()
    private enum Zone {
        case none, body, left, right, loop, fadeIn, fadeOut, span
        case move(Double)
        case ruler
        case marker(ID)
        case markerEnd(ID)
        case newMarker
        case sign(Song.Sign, Double)
    }
    /// Where the signs on the ruler were drawn, from the left and from the top of what's visible.
    private var signs: [(r: NSRect, what: Song.Sign, beat: Double)] = []
    private var zone = Zone.none, grab: ID?, was: Song?, going: [ID] = [], copying = false, wasPicked = false, says: String?, part: Marker?
    /// Where the next paste goes: where you clicked last.
    private(set) var mark: (beat: Double, track: ID?)?

    override var home: String? { "tracks" }
    override var wholeSong: Bool { true }
    override var lines: BarLines { s.lines }
    override var side: CGFloat { 232 }
    override var least: CGFloat { 1.5 }
    override func tall(_ h: CGFloat) -> CGFloat { max(h, Self.top + CGFloat(s.lanes.count) * s.tall + 90) }

    func show(_ n: TracksState) {
        let other = n.track != s.track
        let old = s
        s = n
        rowOf = Dictionary(n.lanes.enumerated().flatMap { i, l in l.tracks.map { ($0, i) } }) { a, _ in a }
        bar = n.bar
        snap = n.snap
        playing = n.playing
        if other, !held, let i = n.lanes.firstIndex(where: { l in n.track.map(l.tracks.contains) ?? false }) {
            DispatchQueue.main.async { [weak self] in self?.scrollRow(i) }
        }
        // Always room to go on after the last region.
        length = max(n.lines.beat(16), n.lines.moved(n.lines.up(n.end), by: 8))
        // A changed note is seen in one region. The others, and there can be a thousand, needn't be drawn again.
        if !held, n.blocks.count == old.blocks.count {
            var same = old
            same.blocks = n.blocks
            guard same == n else { return }
            var changed: [NSRect] = []
            for (a, b) in zip(old.blocks, n.blocks) where a != b {
                changed += [rect(a), rect(b)]
                if changed.count > 16 { return }
            }
            guard !changed.isEmpty else { return }
            partial = true
            for r in changed { setNeedsDisplay(r.insetBy(dx: -3, dy: -3)) }
        }
    }
    private func y(_ i: Int) -> CGFloat { Self.top + CGFloat(i) * s.tall }
    private func row(_ y: CGFloat) -> Int { Int(((y - Self.top) / s.tall).rounded(.down)) }
    /// The row a track is in, also inside a folded group.
    private func row(of t: ID?) -> Int? { t.flatMap { rowOf[$0] } }
    private var rowOf: [ID: Int] = [:]
    /// The tracks of some rows. When it's all of them, those out of sight belong to it too, or the song would fall apart behind your back.
    private func tracks(_ r: ClosedRange<Int>? = nil) -> Set<ID> {
        guard let r, r.count < s.lanes.count else { return s.every }
        return Set(s.lanes[r].flatMap(\.tracks))
    }
    private func isOn(_ b: TracksState.Block) -> Bool { b.real.allSatisfy(s.picked.contains) }
    private func block(holding id: ID?) -> TracksState.Block? { id.flatMap { i in s.blocks.first { $0.real.contains(i) } } }
    private func lane(_ p: CGPoint) -> TracksState.Lane? {
        let i = row(p.y)
        return s.lanes.indices.contains(i) ? s.lanes[i] : nil
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        removeAllToolTips()
        addToolTip(visibleRect, owner: self, userData: nil)
    }
    /// The whole name of a region that's too short to show it.
    @objc func view(_ v: NSView, stringForToolTip t: NSView.ToolTipTag, point p: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        guard let b = block(p) else { return "" }
        let w = (b.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10.5, weight: .semibold)]).width
        return w + (b.linked ? 14 : 0) + 8 > rect(b).width ? b.name : ""
    }
    func rect(_ b: TracksState.Block) -> NSRect {
        let i = row(of: b.track) ?? 0
        return NSRect(x: b.start * beatW + 0.5, y: y(i) + 1.5, width: max(3, b.length * beatW - 1), height: s.tall - 3)
    }
    private func block(_ p: CGPoint) -> TracksState.Block? { s.blocks.last { rect($0).contains(p) } }
    private func inRuler(_ p: CGPoint) -> Bool { p.y < visibleRect.minY + Self.ruler }
    private func inParts(_ p: CGPoint) -> Bool { !inRuler(p) && p.y < visibleRect.minY + Self.top }
    private func find(_ p: CGPoint) -> (TracksState.Block?, Zone) {
        if inRuler(p) {
            let top = visibleRect.minY
            if let g = signs.last(where: { $0.r.insetBy(dx: -1, dy: -4).contains(CGPoint(x: p.x, y: p.y - top)) }) {
                return (nil, .sign(g.what, g.beat))
            }
            return (nil, .ruler)
        }
        if inParts(p) {
            if let m = s.markers.last(where: { abs($0.end * beatW - p.x) < 5 }) { return (nil, .markerEnd(m.id)) }
            if let m = s.markers.last(where: { p.x >= $0.at * beatW && p.x < $0.end * beatW }) { return (nil, .marker(m.id)) }
            return (nil, .newMarker)
        }
        guard let b = block(p) else { return (nil, .span) }
        let r = rect(b)
        // A folded group moves as a whole. Its regions are trimmed one by one, with the group open.
        if !b.of.isEmpty { return (b, .body) }
        let edge = min(8, r.width / 4)
        if b.sound, r.width > 40, s.picked.contains(b.id) {
            let (i, o) = fades(b)
            if hypot(p.x - i, p.y - r.minY - 20) < 7 { return (b, .fadeIn) }
            if hypot(p.x - o, p.y - r.minY - 20) < 7 { return (b, .fadeOut) }
        }
        if p.x > r.maxX - edge { return (b, p.y < r.midY ? .loop : .right) }
        if p.x < r.minX + edge { return (b, .left) }
        return (b, .body)
    }
    private func fades(_ b: TracksState.Block) -> (CGFloat, CGFloat) {
        let r = rect(b)
        return (min(r.midX, r.minX + max(6, b.fadeIn * beatW)), max(r.midX, r.maxX - max(6, b.fadeOut * beatW)))
    }
    override func cursor(at p: CGPoint) -> NSCursor {
        let f = NSEvent.modifierFlags
        switch find(p).1 {
        case .body: return f.contains(.command) ? .crosshair : f.contains(.option) ? .dragCopy : held ? .closedHand : .openHand
        case .left, .right, .fadeIn, .fadeOut, .markerEnd: return .resizeLeftRight
        case .loop: return TracksCanvas.loopCursor
        case .span: return .crosshair
        case .marker: return .openHand
        case .sign(_, let b): return b < 0.01 ? .arrow : held ? .closedHand : .openHand
        default: return .arrow
        }
    }
    private static let loopCursor: NSCursor = {
        let i = NSImage(systemSymbolName: "repeat", accessibilityDescription: "Loop")!.withSymbolConfiguration(
            .init(pointSize: 14, weight: .bold))!
        let o = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { r in
            NSColor.black.set()
            i.draw(in: r.insetBy(dx: 1, dy: 1), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        return NSCursor(image: o, hotSpot: NSPoint(x: 10, y: 9))
    }()

    /// Shows just a stretch of the song, with a little room on both sides.
    func zoom(to a: Double, _ b: Double) {
        let room = max(40, visibleRect.width - 24)
        zoom(room / max(0.25, b - a) / beatW, at: CGPoint(x: a * beatW, y: visibleRect.minY))
        scrollTo(x: a * beatW - 12)
    }

    // MARK: Gestures
    /// The grid a drag falls on: what was chosen, or finer the closer you look.
    private func step(_ b: Double, _ f: NSEvent.ModifierFlags, down: Bool = false) -> Double {
        round(b, f.contains(.control) ? 1.0 / 24 : grain, down ? .down : .toNearestOrAwayFromZero)
    }
    /// Onto the grid. By bars that's where the song's bar lines are, whatever its time signatures.
    private func round(_ b: Double, _ g: Double, _ how: FloatingPointRoundingRule) -> Double {
        let e = how == .down ? 1e-6 : how == .up ? -1e-6 : 0
        guard g >= bar - 1e-9, !lines.isOne else { return (b / g + e).rounded(how) * g }
        let n = g / bar
        return lines.beat((lines.number(max(0, b)) / n + e).rounded(how) * n)
    }
    var grain: Double {
        if s.snap > 0 { return s.snap }
        return [0.25, 1, bar, 4 * bar].first { $0 * Double(beatW) >= 11 } ?? 8 * bar
    }
    private func pick(_ ids: Set<ID>, span: TimeSpan? = nil) {
        s.picked = ids
        s.span = span
        app?.regionsPicked = ids
        app?.span = span
    }
    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app else { return }
        let (b, z) = find(p)
        zone = z
        says = nil
        was = app.song
        going = []
        copying = false
        switch z {
        case .ruler: break
        case .sign(let what, let b):
            guard clicks == 2 else { return }
            zone = .none
            if what == .tempo {
                app.askTempo(at: b)
            } else {
                // Keys and time signatures are chosen from a list.
                let m = NSMenu()
                m.autoenablesItems = false
                what == .key ? keys(m, from: b) : meters(m, from: b)
                m.popUp(positioning: nil, at: p, in: self)
            }
        case .marker(let id):
            guard let m = s.markers.first(where: { $0.id == id }) else { return }
            part = m
            if clicks == 2 {
                app.rename(marker: id)
                zone = .none
                return
            }
            // Choosing a part chooses everything in it.
            pick([], span: TimeSpan(a: m.at, b: m.end, tracks: tracks()))
            mark = (m.at, nil)
        case .markerEnd(let id): part = s.markers.first { $0.id == id }
        case .newMarker: break
        case .span:
            if clicks == 2, let l = lane(p) {
                zone = .none
                app.newRegion(on: l.id, at: step(p.x / beatW, [], down: true))
                return
            }
            if let l = lane(p) { if app.trackID != l.id { app.trackID = l.id } }
            mark = (max(0, step(p.x / beatW, f, down: true)), lane(p)?.id)
            pick([])
        default:
            guard let b else { return }
            if f.contains(.command), case .body = z {
                // ⌘-drag chooses time also through the middle of regions.
                zone = .span
                grab = b.real[0]
                return
            }
            if clicks == 2, !b.of.isEmpty, let g = app.song.track(b.track)?.group {
                zone = .none
                app.fold(g, false)
                return
            }
            grab = b.real[0]
            wasPicked = isOn(b)
            if f.contains(.shift) {
                pick(wasPicked ? s.picked.subtracting(b.real) : s.picked.union(b.real))
            } else if !wasPicked {
                pick(Set(b.real))
            } else if s.span != nil {
                pick(s.picked)
            }
            mark = (b.start, b.track)
            if b.of.isEmpty { app.open(region: b.id) } else if app.trackID != b.track { app.trackID = b.track }
            if clicks == 2 { app.showEditor() }
        }
    }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app, let was else { return }
        let d = (p.x - from.x) / beatW
        switch zone {
        case .none, .move: break
        case .ruler:
            let a = step(min(from.x, p.x) / beatW, f, down: true)
            let b = round(max(from.x, p.x) / beatW, grain, .up)
            onStep("\(a) \(b)") { app.loop(max(0, a)...max(a + grain, b)) }
        case .sign(let what, let b):
            guard b > 0.01 else { return }
            let to = max(0, lines.nearest(max(0, b + d)))
            onStep("\(to)") {
                app.edit("grid-sign-\(serial)", label: "Move \(what.rawValue) Change") { q in
                    q = was
                    q.move(what, from: b, to: to)
                }
                says = "\(what.rawValue) change at \(place(to))"
            }
        case .newMarker:
            let a = step(min(from.x, p.x) / beatW, f, down: true)
            let b = lines.up(max(from.x, p.x) / beatW)
            part = Marker(id: part?.id ?? newID(), name: "", at: max(0, a), length: max(lines.run(at: a).length, b - a))
        case .marker:
            guard let m = part else { return }
            let to = max(0, lines.nearest(max(0, m.at + d)))
            onStep("\(to)") {}
            part?.at = m.at
            says = to == m.at ? nil : "\(f.contains(.option) ? "Copy" : "Move") \(m.name) to bar \(Int(lines.number(to) + 0.001) + 1)"
            zone = .marker(m.id)
            drop = to
        case .markerEnd(let id):
            guard let m = part else { return }
            let to = max(m.at + lines.run(at: m.at).length, lines.nearest(m.end + d))
            onStep("\(to)") {
                app.edit("grid-marker-\(serial)", label: "Resize Part") { q in
                    q = was
                    guard var n = was.markers?.first(where: { $0.id == id }) else { return }
                    n.length = to - n.at
                    q.place([n])
                }
            }
        case .span:
            let a = step(min(from.x, p.x) / beatW, f, down: true)
            let b = max(a + min(grain, 1), round(max(from.x, p.x) / beatW, grain, .up))
            let i = max(0, min(row(from.y), row(p.y)))
            let j = min(s.lanes.count - 1, max(row(from.y), row(p.y)))
            guard i <= j else { return }
            let t = TimeSpan(a: max(0, a), b: b, tracks: tracks(i...j))
            onStep("\(t.a) \(t.b) \(i) \(j)") {
                pick([], span: t)
                says = "\(place(t.a)) to \(place(t.b))"
            }
        case .body:
            guard let b = block(holding: grab), let start = was.region(grab!)?.start else { return }
            let copy = f.contains(.option)
            let linked = copy && f.contains(.shift)
            // The region that was taken hold of falls on the grid, or keeps its distance to it when it was off.
            let to = f.contains(.control) ? start + d : step(start + d, f)
            let by = max(
                -(was.placed.filter { s.picked.contains($0.use.id) || going.contains($0.use.id) }.map(\.start).min() ?? start), to - start)
            let down = b.of.isEmpty ? row(p.y) - row(from.y) : 0
            (copy ? NSCursor.dragCopy : .closedHand).set()
            onStep("\(by) \(down) \(copy) \(linked)") {
                let mine = Array(copying ? Set(originals) : s.picked)
                if !copying { originals = mine }
                app.edit("grid-regions-\(serial)", label: copy ? "Copy" : "Move") { q in
                    q = was
                    if copy {
                        going = q.copy(originals, by: by, tracks: down, linked: linked, curves: app.curvesFollow)
                        if going.isEmpty { going = q.copy(originals, by: by, linked: linked, curves: app.curvesFollow) }
                    } else if !q.move(originals, by: by, tracks: down, curves: app.curvesFollow) {
                        q.move(originals, by: by, curves: app.curvesFollow)
                    }
                }
                copying = copy
                pick(Set(copy ? going : originals))
                says = place(start + by) + (linked ? ", linked" : "")
            }
        case .left, .right, .loop:
            guard let id = grab, let q0 = was.region(id) else { return }
            let left = if case .left = zone { true } else { false }
            let loop = if case .loop = zone { true } else { false }
            let to = step((left ? q0.start : q0.end) + d, f)
            let secs = app.seconds
            onStep("\(to)") {
                app.edit("grid-edge-\(serial)", label: loop ? "Loop" : "Resize") { q in
                    q = was
                    for u in s.picked.contains(id) ? Array(s.picked) : [id] {
                        guard let r = was.region(u) else { continue }
                        // Several at once: each by the same amount.
                        if left {
                            q.trim(u, start: r.start + to - q0.start)
                        } else if loop {
                            q.loop(u, until: r.end + to - q0.end)
                        } else if r.end + to - q0.end > r.start + r.natural - r.skip + 0.01, was.clip(in: u) == nil,
                            !was.isEmptyRegion(r.use)
                        {
                            // Notes and drums go on when they're pulled longer, as they do in most programs. An empty region just gets more room.
                            q.loop(u, until: r.end + to - q0.end)
                        } else {
                            q.trim(u, end: r.end + to - q0.end, seconds: secs)
                        }
                    }
                    // What it's pulled over gives way, the same as when it's moved there. Otherwise both would play at once.
                    q.makeRoom(for: s.picked.contains(id) ? Array(s.picked) : [id])
                }
                if let r = app.song.region(id) {
                    says = left ? place(r.start) : "\(Notation.short((r.length / bar * 100).rounded() / 100)) bars"
                }
            }
        case .fadeIn, .fadeOut:
            guard let id = grab, let c = was.clip(in: id) else { return }
            let first = if case .fadeIn = zone { true } else { false }
            let v = max(0.002, min(c.seconds * 0.95, (first ? c.fadeIn + d * 60 / c.tempo : c.fadeOut - d * 60 / c.tempo)))
            app.edit("grid-fade-\(serial)", label: "Fade") { q in
                q = was
                q.change(clipIn: id) {
                    if first {
                        $0.fadeIn = v
                        if $0.fadeInCurve == .cross { $0.fadeInCurve = nil }
                    } else {
                        $0.fadeOut = v
                        if $0.fadeOutCurve == .cross { $0.fadeOutCurve = nil }
                    }
                }
            }
            says = String(format: "%@ %.2f s", first ? "Fade in" : "Fade out", v)
        }
    }
    private var originals: [ID] = [], drop: Double?
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app else { return }
        switch zone {
        case .ruler where !moved: app.seek(max(0, step(p.x / beatW, f.contains(.control) ? f : [], down: false)))
        case .newMarker:
            if moved, var m = part {
                m.name = app.freePartName(at: m.at)
                app.edit(label: "Add Part") { $0.place([m]) }
                app.rename(marker: m.id, new: true)
            } else if clicks == 2 {
                app.addPart(at: lines.down(p.x / beatW))
            }
        case .marker(let id):
            if moved, let to = drop, let m = part, to != m.at {
                let copy = f.contains(.option)
                app.edit(label: copy ? "Copy \(m.name)" : "Move \(m.name)") { copy ? $0.copy(part: id, to: to) : $0.move(part: id, to: to) }
                haptic(.levelChange)
                pick([])
            }
        case .span:
            // Without a drag it was a click: the region under it is what was meant.
            if !moved, let b = block(holding: grab) {
                pick(isOn(b) ? s.picked.subtracting(b.real) : s.picked.union(b.real))
                if b.of.isEmpty { app.open(region: b.id) }
            } else if let t = s.span {
                mark = (t.a, s.lanes.first { t.tracks.contains($0.id) }?.id)
            }
        case .body where !moved && wasPicked && !f.contains(.shift): if let b = block(holding: grab) { pick(Set(b.real)) }
        default: break
        }
        zone = .none
        grab = nil
        was = nil
        part = nil
        drop = nil
        says = nil
        originals = []
        copying = false
    }
    private func place(_ b: Double) -> String {
        let n = Int((lines.number(b) + 1e-6).rounded(.down))
        let r = (b - lines.beat(Double(n))) / lines.run(at: b).unit
        return r < 0.01 ? "bar \(n + 1)" : "\(n + 1).\(String(format: "%g", ((r + 1) * 100).rounded() / 100))"
    }

    // MARK: Keys and menus
    var busy: Bool { !s.picked.isEmpty || s.span != nil }
    override func dropSelection() -> Bool { app?.deleteSelection() ?? false }
    override func copyOut() -> Bool { app?.copySelection() ?? false }
    override func cutOut() -> Bool { app?.copySelection() == true && app?.deleteSelection() == true }
    override func pasteIn() -> Bool { app?.paste(at: mark?.beat, on: mark?.track) ?? false }
    override func duplicateSelection() -> Bool { app?.repeatSelection(1) ?? false }
    override func pickEverything() -> Bool {
        pick(Set(s.blocks.flatMap(\.real)))
        needsDisplay = true
        return true
    }
    override func letGo() -> Bool {
        guard busy else { return false }
        pick([])
        needsDisplay = true
        return true
    }
    override func beginErase() -> Bool { false }
    override func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool {
        guard let app else { return false }
        if dy != 0, let i = row(of: app.trackID) {
            let j = min(s.lanes.count - 1, max(0, i - dy))
            app.trackID = s.lanes[j].id
            scrollRow(j)
            return true
        }
        guard !s.picked.isEmpty, dx != 0 else { return false }
        let ids = Array(s.picked)
        app.edit("regionnudge", label: "Move") { $0.move(ids, by: Double(dx) * (fine ? 1.0 / 24 : self.grain), curves: app.curvesFollow) }
        return true
    }
    private var high: CGFloat = 0
    /// When the keyboard or a taller editor takes room away, the chosen track stays in sight if it was.
    override func resize() {
        super.resize()
        let v = enclosingScrollView?.contentView.bounds ?? visibleRect
        if high > 1, abs(high - v.height) > 1, let i = row(of: s.track) {
            let mid = y(i) + s.tall / 2
            if mid > v.minY + Self.top, mid < v.minY + high { scrollRow(i) }
        }
        high = v.height
    }
    private func scrollRow(_ i: Int) {
        let v = visibleRect
        if y(i) < v.minY + Self.top { scrollTo(y: y(i) - Self.top) } else if y(i + 1) > v.maxY { scrollTo(y: y(i + 1) - v.height) }
    }
    /// The middle of a sign, for tests that take hold of it.
    func spot(of w: Song.Sign, at b: Double) -> CGPoint? {
        signs.first { $0.what == w && abs($0.beat - b) < 0.01 }.map { CGPoint(x: $0.r.midX, y: visibleRect.minY + $0.r.midY) }
    }
    private func keys(_ m: NSMenu, from b: Double) {
        guard let app else { return }
        let now = app.song.key(at: b)
        for (title, scale) in [("Major", Scale.major), ("Minor", .minor)] {
            m.sub(title) { q in
                for t in 0..<12 {
                    let k = Key(t, scale)
                    q.add(printed(k.name), check: k == now) { app.edit(label: "Change Key") { $0.setKey(k, from: b) } }
                }
            }
        }
    }
    private func meters(_ m: NSMenu, from b: Double) {
        guard let app else { return }
        let now = lines.run(at: b).name
        for v in ["4/4", "3/4", "2/4", "5/4", "7/4", "6/8", "7/8", "9/8", "12/8"] {
            let p = v.split(separator: "/").compactMap { Int($0) }
            m.add(v, check: v == now) { app.edit(label: "Change Time Signature") { $0.setMeter(p[0], p[1], from: b) } }
        }
    }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        guard let app else { return }
        let (b, z) = find(p)
        if case .sign(let what, let b) = z {
            // A sign's own menu: to something else, or away.
            switch what {
            case .tempo:
                m.add("Change Tempo…") { app.askTempo(at: b) }
                if b > 0.01 { m.add("Even Change up to Here", check: app.glides(to: b)) { app.glide(to: b) } }
            case .key: m.sub("Change Key") { self.keys($0, from: b) }
            case .meter: m.sub("Change Time Signature") { self.meters($0, from: b) }
            }
            guard b > 0.01 else { return }
            m.line()
            m.add("Delete") { app.edit(label: "Remove \(what.rawValue) Change") { $0.remove(what, at: b) } }
            return
        }
        let at = max(0, step(p.x / beatW, []))
        switch z {
        case .ruler:
            m.add("Play from Here") { app.play(from: at) }
            m.add(app.loopRange == nil ? "Loop" : "Turn Loop Off") { app.toggleCycle() }
            if let t = s.span {
                m.add("Loop Selection") { app.loop(t.a...t.b) }
                m.add("Zoom to Selection") { [weak self] in self?.zoom(to: t.a, t.b) }
            }
            m.line()
            m.add("Change Tempo Here…") { app.askTempo(at: self.lines.down(max(0, at))) }
            if let t = s.tempos.last(where: { $0.beat <= at + 0.01 && $0.beat > 0.01 }) {
                m.add("Even Change up to \(place(t.beat))", check: app.glides(to: t.beat)) { app.glide(to: t.beat) }
                m.add("Remove the Tempo Change at \(place(t.beat))") { app.removeTempo(at: t.beat) }
            }
            let there = self.lines.down(max(0, at))
            m.sub("Change Key Here") { self.keys($0, from: there) }
            if let k = s.keys.last(where: { $0.beat <= at + 0.01 }) {
                m.add("Remove the Key Change at \(place(k.beat))") {
                    app.edit(label: "Remove Key Change") { $0.remove(.key, at: k.beat) }
                }
            }
            m.sub("Change Time Signature Here") { self.meters($0, from: there) }
            if let k = self.lines.runs.dropFirst().last(where: { $0.beat <= at + 0.01 }) {
                m.add("Remove the Time Signature at \(place(k.beat))") {
                    app.edit(label: "Remove Time Signature") { $0.remove(.meter, at: k.beat) }
                }
            }
            m.line()
            m.add("Insert a Bar Here") { app.insertBars(1, at: self.lines.down(max(0, at))) }
            return
        case .marker(let id), .markerEnd(let id):
            guard let k = s.markers.first(where: { $0.id == id }) else { return }
            pick([], span: TimeSpan(a: k.at, b: k.end, tracks: tracks()))
            m.add("Rename…") { app.rename(marker: id) }
            m.add("Repeat") { app.repeatPart(id) }
            m.add("Loop") { app.loop(k.at...k.end) }
            m.sub("Color") { n in
                for (i, c) in Look.hueNames.enumerated() { n.add(c, check: k.color == i) { app.color(marker: id, i) } }
            }
            m.line()
            m.add("Delete Part and Its Time") { app.edit(label: "Delete \(k.name)") { $0.deleteTime(k.at, k.end) } }
            m.add("Remove the Name Only") { app.edit(label: "Remove Part Name") { q in q.markers = q.markers?.filter { $0.id != id } } }
            return
        case .newMarker:
            m.add("Add Part Here") { app.addPart(at: self.lines.down(max(0, at))) }
            return
        default: break
        }
        if let b {
            if !isOn(b), s.span.map({ !($0.tracks.contains(b.track) && $0.a <= at && $0.b >= at) }) ?? true { pick(Set(b.real)) }
            if b.of.isEmpty {
                app.open(region: b.id)
            } else if let g = app.song.track(b.track)?.group {
                m.add("Unfold \(g)") { app.fold(g, false) }
                m.line()
            }
        } else if s.span.map({ $0.a > at || $0.b < at }) ?? true {
            mark = (at, lane(p)?.id)
            pick([])
            if let l = lane(p) { app.trackID = l.id }
        }
        app.regionMenu(m, at: at, on: b?.track ?? lane(p)?.id, region: b?.real[0])
    }
    // Sounds and files can be dropped on a track, or below them for a new one.
    override func draggingEntered(_ d: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ d: NSDraggingInfo) -> NSDragOperation {
        pointer(at: convert(d.draggingLocation, from: nil))
        return .copy
    }
    override func performDragOperation(_ d: NSDraggingInfo) -> Bool {
        guard let app else { return false }
        let p = convert(d.draggingLocation, from: nil)
        let at = lines.down(max(0, p.x / beatW))
        if let t = d.draggingPasteboard.string(forType: .string), t.hasPrefix("composr-sound:") {
            let sound = Library.preset(String(t.dropFirst(14)))
            if let l = lane(p), l.kind != .audio, l.kind != .bus { app.swap(l.id, sound) } else { app.addTrack(sound: sound) }
            return true
        }
        if let t = d.draggingPasteboard.string(forType: .string), t.hasPrefix("composr-" + AppModel.mine) {
            app.useMine(String(t.dropFirst(8 + AppModel.mine.count)), on: lane(p)?.id)
            return true
        }
        if let u = d.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !u.isEmpty {
            for (i, x) in u.enumerated() { Folders.isSong(x) ? app.open(x) : app.drop(x, at: at, on: i == 0 ? lane(p)?.id : nil) }
            return true
        }
        return false
    }
    override init(app: AppModel) {
        super.init(app: app)
        registerForDraggedTypes([.fileURL, .string])
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Drawing
    /// What's being recorded grows on its track.
    private final class Live {
        let box = CALayer(), wave = CAShapeLayer()
        /// How loud it was so far, a hundred times a second.
        var heard: [Float] = []
    }
    private var live: [ID: Live] = [:]
    /// For tests, which have no microphone: what came in on an input, from so many hundredths of a second on.
    static var tape: ((Int, Int) -> [Float])?
    /// Where something is being recorded, and how much of the wave is drawn there.
    var recorded: [(track: ID, box: CGRect, wave: CGRect)] {
        live.map { ($0, $1.box.frame, $1.wave.path?.boundingBox ?? .zero) }
    }
    override func headMoved(_ b: Double?) {
        guard let a = app, a.recording != nil, let b, b > a.recordingFrom else {
            if !live.isEmpty {
                for l in live.values { l.box.removeFromSuperlayer() }
                live = [:]
            }
            return
        }
        let sings = a.recording == .audio
        // Where it began, also when somebody looks at another track meanwhile.
        let main = a.recordingTo ?? a.trackID
        let on =
            sings ? a.song.parts.filter { $0.kind == .audio && ($0.id == main || a.armed.contains($0.id)) }.map { ($0.id, $0.input) } : []
        for (t, input) in on.isEmpty ? [(a.recordingTo ?? a.trackID ?? "", 0)] : on {
            guard let i = row(of: t) else { continue }
            let l = live[t] ?? Live()
            if live[t] == nil {
                live[t] = l
                let still: [String: any CAAction] = [
                    "position": NSNull(), "bounds": NSNull(), "path": NSNull(), "backgroundColor": NSNull(), "fillColor": NSNull(),
                ]
                l.box.zPosition = 9
                l.box.cornerRadius = 5
                l.box.masksToBounds = true
                l.box.actions = still
                l.wave.actions = still
                l.box.addSublayer(l.wave)
                layer?.addSublayer(l.box)
            }
            let size = CGSize(width: max(2, (b - a.recordingFrom) * beatW), height: s.tall - 4)
            if sings {
                l.heard += Self.tape?(input, l.heard.count) ?? a.engine.tapePeaks(channel: input, from: l.heard.count)
                // The newest is under the playhead, and a hundred of them are a second. What was sung in earlier rounds or during the count-in lies before the beginning.
                let speed = a.song.bpm(at: a.recordingFrom) / 60 * a.pace
                let p = CGMutablePath()
                let mid = size.height / 2
                let from = max(0, visibleRect.minX - a.recordingFrom * beatW)
                let wide: CGFloat = 1.5
                func at(_ x: CGFloat) -> Int { l.heard.count - 1 - Int((size.width - x) / beatW / speed * 100) }
                for x in stride(from: (from / wide).rounded(.down) * wide, to: size.width, by: wide) {
                    let i = max(0, at(x))
                    let j = min(l.heard.count, max(i + 1, at(x + wide)))
                    guard at(x) >= 0, i < j else { continue }
                    let h = max(0.5, CGFloat(min(1, l.heard[i..<j].max() ?? 0)) * (mid - 2))
                    p.addRect(CGRect(x: x, y: mid - h, width: wide, height: h * 2))
                }
                l.wave.path = p
            }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                l.box.backgroundColor = NSColor.systemRed.withAlphaComponent(0.45).cgColor
                l.wave.fillColor = NSColor.labelColor.withAlphaComponent(0.85).cgColor
            }
            l.box.frame = CGRect(origin: CGPoint(x: a.recordingFrom * beatW, y: y(i) + 2), size: size)
        }
    }
    override func draw(_ dirty: NSRect) {
        let ink = NSColor.labelColor
        let v = visibleRect
        for (i, l) in s.lanes.enumerated() {
            let r = NSRect(x: dirty.minX, y: y(i), width: dirty.width, height: s.tall)
            guard r.intersects(dirty) else { continue }
            if s.track.map(l.tracks.contains) == true {
                ink.withAlphaComponent(0.05).setFill()
                r.fill(using: .sourceOver)
            }
            ink.withAlphaComponent(0.09).setFill()
            NSRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1).fill(using: .sourceOver)
        }
        grid(dirty, from: Self.top, to: y(s.lanes.count))
        for b in s.blocks { draw(b, dirty, v, ink) }
        for (i, l) in s.lanes.enumerated() where !l.curves.isEmpty {
            let r = NSRect(x: dirty.minX, y: y(i), width: dirty.width, height: s.tall)
            if r.intersects(dirty) { for c in l.curves { draw(c, i, dirty, chosen: l.id == s.track) } }
        }
        if let t = s.span { draw(t) }
        if let m = mark, !busy, app?.canPasteRegions == true {
            NSColor.controlAccentColor.withAlphaComponent(0.8).setFill()
            let i = row(of: m.track)
            NSRect(x: m.beat * beatW - 0.5, y: i.map(y) ?? Self.top, width: 1.5, height: i == nil ? bounds.height : s.tall).fill(
                using: .sourceOver)
        }
        header(dirty, v, ink)
        if let t = says, let p = pointer { bubble(t, at: CGPoint(x: p.x, y: max(p.y, v.minY + Self.top + 34))) }
    }
    /// What changes over time on a track: volume stronger than the rest, always readable over the regions.
    /// On the selected track the lines are there to be read. On all others they only say that something moves: at full strength they covered every note.
    private func draw(_ c: AutomationLane, _ row: Int, _ dirty: NSRect, chosen: Bool) {
        let main = c.target == "volume"
        let top = y(row) + 18
        let h = max(8, s.tall - 24)
        func at(_ b: Double) -> CGPoint { CGPoint(x: b * beatW, y: top + (1 - (c.value(at: b) ?? 0)) * h) }
        let from = max(0, dirty.minX / beatW - 1)
        let to = min(length, dirty.maxX / beatW + 1)
        guard to > from else { return }
        let path = NSBezierPath()
        path.move(to: at(from))
        // Bends and jumps lie between the points, so it's followed every few pixels and at each point.
        let marks = c.points.map(\.beat).filter { $0 > from && $0 < to }.flatMap { [max(from, $0 - 1e-4), $0] }
        for b in (Array(stride(from: from, to: to, by: max(0.02, 3 / beatW))) + marks + [to]).sorted() { path.line(to: at(b)) }
        path.lineJoinStyle = .round
        path.lineWidth = main ? 3.5 : 3
        if chosen {
            NSColor.windowBackgroundColor.withAlphaComponent(0.55).setStroke()
            path.stroke()
        }
        path.lineWidth = !chosen ? 1 : main ? 1.75 : 1.4
        NSColor.labelColor.withAlphaComponent(!chosen ? 0.38 : main ? 0.95 : 0.8).setStroke()
        path.stroke()
    }
    private func draw(_ t: TimeSpan) {
        let on = s.lanes.indices.filter { !t.tracks.isDisjoint(with: s.lanes[$0].tracks) }
        for i in on {
            let r = NSRect(x: t.a * beatW, y: y(i), width: t.length * beatW, height: s.tall)
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            r.fill(using: .sourceOver)
        }
        guard let i = on.first, let j = on.last else { return }
        let o = NSBezierPath(
            rect: NSRect(x: t.a * beatW + 0.5, y: y(i) + 0.5, width: t.length * beatW - 1, height: CGFloat(j - i + 1) * s.tall - 1))
        NSColor.controlAccentColor.setStroke()
        o.stroke()
    }
    private func draw(_ b: TracksState.Block, _ dirty: NSRect, _ v: NSRect, _ ink: NSColor) {
        let r = rect(b)
        guard r.intersects(dirty) else { return }
        let c = NSColor(Look.hue(b.hue))
        let off = b.muted || row(of: b.track).map { s.lanes[$0].off } == true
        let dim: CGFloat = off ? 0.35 : 1
        let on = isOn(b)
        let path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
        NSColor.windowBackgroundColor.withAlphaComponent(0.6).setFill()
        path.fill()
        c.withAlphaComponent((b.id == s.open ? 0.42 : 0.28) * dim).setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let title: CGFloat = 15
        c.withAlphaComponent((on ? 0.95 : 0.6) * dim).setFill()
        NSRect(x: r.minX, y: r.minY, width: r.width, height: title).fill(using: .sourceOver)
        var x = max(r.minX, v.minX) + 5
        if b.linked {
            Self.link?.draw(in: NSRect(x: x, y: r.minY + 2.5, width: 11, height: 10), from: .zero, operation: .sourceOver, fraction: dim)
            x += 14
        }
        // As many letters as there's room for. With an ellipsis, short regions were called "C…" or only "…", and an 808 "8…".
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byClipping
        NSAttributedString(
            // What's unusual about it comes first: the end is what a short region cuts off.
            string: (b.muted ? "Muted  " : "") + (b.transpose == 0 ? "" : String(format: "%+d  ", b.transpose)) + b.name,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: Look.ink(b.hue, strong: on && !off).withAlphaComponent(dim), .paragraphStyle: cut,
            ]
        ).draw(with: NSRect(x: x, y: r.minY + 0.5, width: max(0, r.maxX - x - 2), height: title), options: [.usesLineFragmentOrigin])
        // Under what's in it: over it, the frame would hide a hit right on the first beat.
        if on || b.id == s.open {
            let o = NSBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), xRadius: 4.5, yRadius: 4.5)
            o.lineWidth = on ? 2 : 1
            (on ? NSColor.controlAccentColor : ink.withAlphaComponent(0.5)).setStroke()
            o.stroke()
        }
        let top = r.minY + title + 2
        let h = r.height - title - 4
        for k in stride(from: -b.skip, to: b.length - 0.001, by: max(0.25, b.natural)) {
            let x0 = r.minX + k * beatW
            if k > 0 {
                // Rounds after the first are paler, with a notch where each begins.
                NSColor.windowBackgroundColor.withAlphaComponent(0.25).setFill()
                NSRect(x: x0, y: r.minY, width: b.natural * beatW, height: r.height).fill(using: .sourceOver)
                ink.withAlphaComponent(0.4).setFill()
                NSRect(x: x0, y: r.minY, width: 1, height: r.height).fill(using: .sourceOver)
            }
            var notes: [NSRect] = []
            let thick = max(2, min(5, h / 14))
            for m in b.art.marks {
                let x = x0 + m.x * beatW
                if x > dirty.maxX || x + m.w * beatW < dirty.minX { continue }
                notes.append(NSRect(x: x, y: top + m.y * (h - thick), width: max(1.5, m.w * beatW), height: thick))
            }
            for w in b.art.waves { wave(w, x0, top, h, r.intersection(dirty), ink.withAlphaComponent(0.85 * dim)) }
            ink.withAlphaComponent(0.85 * dim).setFill()
            notes.fill(using: .sourceOver)
        }
        if b.sound { drawFades(b, r, top, ink, on) }
        NSGraphicsContext.restoreGraphicsState()
    }
    private static let link = NSImage(systemSymbolName: "link", accessibilityDescription: "Linked")?.withSymbolConfiguration(
        .init(pointSize: 9, weight: .bold).applying(.init(paletteColors: [.labelColor])))
    private func drawFades(_ b: TracksState.Block, _ r: NSRect, _ top: CGFloat, _ ink: NSColor, _ on: Bool) {
        let (i, o) = fades(b)
        for (edge, to, long) in [(r.minX, i, b.fadeIn), (r.maxX, o, b.fadeOut)] {
            if long * beatW > 4 {
                let p = NSBezierPath()
                p.move(to: CGPoint(x: edge, y: r.maxY))
                p.line(to: CGPoint(x: to, y: top))
                p.line(to: CGPoint(x: edge, y: top))
                p.close()
                NSColor.windowBackgroundColor.withAlphaComponent(0.55).setFill()
                p.fill()
                let l = NSBezierPath()
                l.move(to: CGPoint(x: edge, y: r.maxY))
                l.line(to: CGPoint(x: to, y: top))
                ink.withAlphaComponent(0.6).setStroke()
                l.stroke()
            }
            if on, r.width > 40 {
                let k = NSBezierPath(ovalIn: NSRect(x: to - 4, y: r.minY + 16, width: 8, height: 8))
                NSColor.white.setFill()
                k.fill()
                NSColor.black.withAlphaComponent(0.4).setStroke()
                k.stroke()
            }
        }
    }
    /// What was recorded, drawn as loud as it plays.
    private func wave(_ w: PatternArt.Wave, _ x0: CGFloat, _ top: CGFloat, _ h: CGFloat, _ dirty: NSRect, _ ink: NSColor) {
        let a = max(dirty.minX.rounded(.down), x0 + w.x * beatW)
        let b = min(dirty.maxX, x0 + (w.x + w.w) * beatW)
        guard b > a, let p = ClipCanvas.wave(w.file, app?.engine.store, { [weak self] in self?.needsDisplay = true }), !p.isEmpty else {
            return
        }
        let per = 60 / w.tempo * engineRate / 128 / Double(beatW)
        let start = w.from * engineRate / 128
        let g = Float(pow(10, w.gain / 20))
        let mid = top + (w.y + w.h / 2) * h
        let half = max(1, w.h * h / 2 - 0.5)
        var bars: [NSRect] = []
        bars.reserveCapacity(Int(b - a) + 1)
        for x in stride(from: a, to: b, by: 1) {
            let k = Double(x - x0 - w.x * beatW)
            let i = Int(start + k * per * (w.back ? -1 : 1))
            let j = w.back ? i + max(1, Int(per)) : max(i + 1, Int(start + (k + 1) * per))
            guard i >= 0, i < p.count else { continue }
            var m: Float = 0
            for q in i..<min(j, p.count) { m = max(m, p[q]) }
            // Zoomed far in, it goes evenly from one value to the next instead of in steps.
            if per < 1, i + 1 < p.count {
                let f = Float(start + k * per * (w.back ? -1 : 1) - Double(i))
                m = p[i] + (p[i + 1] - p[i]) * min(1, max(0, f))
            }
            let q = max(0.5, CGFloat(min(1, m * g)) * half)
            bars.append(NSRect(x: x, y: mid - q, width: 1, height: q * 2))
        }
        ink.setFill()
        bars.fill(using: .sourceOver)
    }
    /// Bar numbers and the parts of the song stay on top while the tracks scroll under them.
    private func header(_ dirty: NSRect, _ v: NSRect, _ ink: NSColor) {
        NSColor.windowBackgroundColor.setFill()
        NSRect(x: dirty.minX, y: v.minY, width: dirty.width, height: Self.top).fill()
        if let c = s.cycle {
            let r = NSRect(x: c.lowerBound * beatW, y: v.minY + 2, width: (c.upperBound - c.lowerBound) * beatW, height: Self.ruler - 4)
            (s.cycling ? NSColor.controlAccentColor.withAlphaComponent(0.5) : ink.withAlphaComponent(0.09)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        }
        let y0 = v.minY + Self.ruler
        // Where the tempo, the key or the time signature changes, small signs beside each other say to what.
        // None lies on another one. Where there's no room for all, the ones too far from their bar wait until somebody zooms in.
        signs = []
        var draws: [() -> Void] = []
        var all: [(what: Song.Sign, beat: Double, text: String, color: NSColor)] = []
        func sign(_ what: Song.Sign, _ beat: Double, _ t: String, _ c: NSColor) { all.append((what, beat, t, c)) }
        for m in lines.runs.dropFirst() { sign(.meter, m.beat, m.name, .systemPurple) }
        for (i, t) in s.tempos.enumerated() {
            sign(.tempo, t.beat, (i > 0 && s.tempos[i - 1].glide == true ? "↗ " : "") + "♩ " + Notation.short(t.bpm, 1), .systemOrange)
        }
        for t in s.keys { sign(.key, t.beat, "♯ " + printed(t.key.name), .systemTeal) }
        var free = -CGFloat.infinity
        for q in all.enumerated().sorted(by: { ($0.element.beat, $0.offset) < ($1.element.beat, $1.offset) }).map(\.element) {
            let word = NSAttributedString(
                string: q.text,
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.labelColor])
            let own = q.beat * beatW + 24
            let r = NSRect(x: max(own, free), y: v.minY + 5, width: word.size().width + 8, height: 13)
            guard r.minX - own < 130 else { continue }
            free = r.maxX + 3
            signs.append((r.offsetBy(dx: 0, dy: -v.minY), q.what, q.beat))
            draws.append {
                guard r.maxX > dirty.minX, r.minX < dirty.maxX else { return }
                q.color.withAlphaComponent(0.3).setFill()
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
                word.draw(at: NSPoint(x: r.minX + 4, y: r.minY))
            }
        }
        let w = bar * beatW
        let every = [1, 2, 4, 8, 16, 32, 64].first { CGFloat($0) * w >= 34 } ?? 128
        var i = max(0, Int(lines.number(max(0, dirty.minX / beatW - 1)))) / every * every
        while case let b = lines.beat(Double(i)), b * beatW < dirty.maxX, b < length {
            let x = b * beatW
            NSColor.tertiaryLabelColor.setFill()
            NSRect(x: x, y: v.minY + 6, width: 1, height: Self.ruler - 6).fill(using: .sourceOver)
            // A number a sign lies on would only be half of one.
            let covered = signs.contains { $0.r.minX < x + 8 + CGFloat("\(i + 1)".count) * 7 && $0.r.maxX > x + 2 }
            NSAttributedString(
                string: covered ? "" : "\(i + 1)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: i % (every * 4) == 0 ? .bold : .medium),
                    .foregroundColor: i % (every * 4) == 0 ? NSColor.labelColor : .secondaryLabelColor,
                ]
            ).draw(at: NSPoint(x: x + 4, y: v.minY + 3))
            i += every
        }
        for d in draws { d() }
        for m in s.markers + (part.map { q in if case .newMarker = zone, moved { return [q] } else { return [] } } ?? []) {
            let r = NSRect(x: m.at * beatW + 0.5, y: y0 + 1, width: max(3, m.length * beatW - 1.5), height: Self.parts - 3)
            guard r.maxX > dirty.minX, r.minX < dirty.maxX else { continue }
            let c = NSColor(Look.hue(m.color))
            let p = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            c.withAlphaComponent(0.35).setFill()
            p.fill()
            NSGraphicsContext.saveGraphicsState()
            p.addClip()
            // A name that doesn't fit is cut off, as on the regions below.
            let cut = NSMutableParagraphStyle()
            cut.lineBreakMode = .byClipping
            let x = max(r.minX, v.minX) + (r.width < 40 ? 4 : 6)
            NSAttributedString(
                string: m.name,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: cut,
                ]
            ).draw(in: NSRect(x: x, y: r.minY + 1, width: max(0, r.maxX - x - 1), height: r.height - 1))
            NSGraphicsContext.restoreGraphicsState()
        }
        if s.markers.isEmpty, part == nil {
            NSAttributedString(
                string: "Drag here to name a part of the song",
                attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
            ).draw(at: NSPoint(x: v.minX + 6, y: y0 + 2))
        }
        if case .marker = zone, moved, let d = drop {
            NSColor.controlAccentColor.setFill()
            NSRect(x: d * beatW - 1, y: y0, width: 2, height: bounds.height).fill()
        }
        NSColor.separatorColor.setFill()
        NSRect(x: dirty.minX, y: y0 + Self.parts - 1, width: dirty.width, height: 1).fill(using: .sourceOver)
    }

    // MARK: For people who don't see it
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Tracks, \(s.lanes.count) of them with \(s.blocks.count) regions" }
    override var spots: [Spot] {
        s.markers.map { m in
            Spot(
                NSRect(x: m.at * beatW, y: visibleRect.minY + Self.ruler, width: m.length * beatW, height: Self.parts),
                "\(m.name), \(placed(m.at))"
            ) {
                [weak self] in
                guard let self else { return }
                self.pick([], span: TimeSpan(a: m.at, b: m.end, tracks: self.tracks()))
                self.needsDisplay = true
            }
        }
            + s.blocks.sorted { ($0.track, $0.start) < ($1.track, $1.start) }.map { b in
                Spot(
                    rect(b),
                    "\(b.name) on \(app?.song.track(b.track)?.name ?? ""), \(placed(b.start))\(b.muted ? ", muted" : "")\(b.linked ? ", linked" : "")",
                    isOn(b)
                ) { [weak self] in
                    self?.pick(Set(b.real))
                    if b.of.isEmpty { self?.app?.open(region: b.id) }
                    self?.needsDisplay = true
                }
            }
    }
}
