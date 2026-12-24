import SwiftUI
import AppKit
import ComposrCore
import ComposrEngine
import ComposrAssist

/// The song: patterns on the left, and where they play on the right.
struct PlaylistView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 0) {
            PatternList().frame(width: 170); Divider()
            Timeline(app: app, state: state, make: { PlaylistCanvas(app: $0) }) { $0.show($1) }.overlay { if app.song.arrangement.isEmpty { Text("Double-click to place \(app.section?.name ?? "a pattern") here").foregroundStyle(.secondary).allowsHitTesting(false) } }
        }.background(Look.desk)
    }
    @MainActor private static var memo: (sections: [SongSection], arrangement: [SectionUse], rhythms: [Rhythm], hues: [String], bar: Double, blocks: [PlaylistState.Block])?
    private var state: PlaylistState {
        let s = app.song, _ = app.moves; var o = PlaylistState(); o.bar = s.barLength; o.playing = app.playing; o.current = app.sectionID ?? ""; o.pattern = app.loopSection
        // Volume, sounds and effects don't change what's drawn here, so the blocks are only worked out again when their music did.
        let hues = s.tracks.map { "\($0.id)\($0.color)\($0.kind)" }; if let m = Self.memo, m.sections.same(s.sections), m.arrangement.same(s.arrangement), m.rhythms.same(s.rhythms), m.hues == hues, m.bar == o.bar { o.blocks = m.blocks; return o }
        defer { if NSEvent.pressedMouseButtons == 0 { Self.memo = (s.sections, s.arrangement, s.rhythms, hues, o.bar, o.blocks) } }
        var arts: [ID: PatternArt] = [:]
        func art(_ u: SectionUse, _ x: SongSection) -> PatternArt { guard u.variation.parts.isEmpty else { return PatternArt.of(x, s) }; if let a = arts[x.id] { return a }; let a = PatternArt.of(x, s); arts[x.id] = a; return a }
        o.blocks = s.placed.compactMap { p in guard let x = s.effective(p.use) else { return nil }; return PlaylistState.Block(id: p.use.id, pattern: p.use.section, name: x.name, hue: x.color, start: p.start, length: p.length, natural: p.natural, row: p.use.row ?? 0, muted: p.use.muted == true, transpose: p.use.variation.transpose, art: art(p.use, x)) }
        return o
    }
}
extension Array {
    /// The very same storage, so nothing in it can differ. Much quicker than comparing.
    func same(_ o: [Element]) -> Bool { count == o.count && withUnsafeBufferPointer { a in o.withUnsafeBufferPointer { a.baseAddress == $0.baseAddress } } }
}
struct PlaylistState: Equatable {
    struct Block: Equatable { var id: ID, pattern: ID, name: String, hue: Int, start: Double, length: Double, natural: Double, row: Int, muted: Bool, transpose: Int, art: PatternArt }
    var blocks: [Block] = [], bar = 4.0, playing = false, current = "", pattern = true
}
/// A pattern small enough for a block: dots for hits, lines for notes, a wave where there's a recording.
struct PatternArt: Equatable {
    struct Mark: Equatable { var x: Double, w: Double, y: Double, hue: Int }
    var marks: [Mark] = []
    @MainActor private static var memo: [ID: (section: SongSection, rhythms: [Rhythm], hues: [Int], art: PatternArt)] = [:]
    @MainActor static func of(_ x: SongSection, _ s: Song) -> PatternArt {
        let used = Set(x.parts.values.flatMap { $0.lanes.map(\.rhythm) }), rs = s.rhythms.filter { used.contains($0.id) }, hues = s.parts.map(\.color)
        if let m = memo[x.id], m.section == x && m.rhythms == rs && m.hues == hues || NSEvent.pressedMouseButtons != 0 && AppModel.shared?.surface is NoteCanvas && x.id == AppModel.shared?.sectionID { return m.art }
        let cx = SectionContext(song: s, section: x); var o: [Mark] = []; let on = s.parts.filter { x.parts[$0.id]?.isEmpty == false }, drums = on.filter { $0.kind == .drums }, rest = on.filter { $0.kind != .drums }, split = rest.isEmpty ? 0.0 : drums.isEmpty ? 1.0 : 0.6
        let rows = drums.flatMap { t in (x.parts[t.id]?.lanes ?? []).map { (t, $0.id) } }
        for t in on { guard let p = x.parts[t.id], !p.muted else { continue }; let n = Resolver.resolve(p, in: cx, rhythms: s.rhythms, feels: [])
            if t.kind == .drums { for h in n { if let i = rows.firstIndex(where: { $0.1 == h.lane }) { o.append(Mark(x: h.start, w: 0.12, y: split + (1 - split) * (Double(i) + 0.5) / Double(max(1, rows.count)), hue: t.color)) } } } else if let a = n.map(\.pitch).min(), let b = n.map(\.pitch).max() { let span = Double(max(14, b - a)); for h in n { o.append(Mark(x: h.start, w: max(0.1, h.length * 0.94), y: split * (0.94 - 0.88 * (Double(h.pitch - a) / span)), hue: t.color)) } }
            for c in p.clips { o.append(Mark(x: c.start, w: c.length, y: split * 0.5, hue: -1 - t.color)) } }
        let a = PatternArt(marks: Array(o.prefix(1200))); memo[x.id] = (x, rs, hues, a); if memo.count > 200 { memo = [:] }; return a
    }
}

struct PatternList: View {
    @Environment(AppModel.self) private var app
    @State private var renaming: ID?
    @State private var name = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) { Text("Patterns").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary); Spacer(); Button("Duplicate Pattern", systemImage: "plus.square.on.square") { app.newPattern(copy: true) }.help("Copy this pattern"); Button("New Vocal Pattern", systemImage: "mic.badge.plus") { app.newVocalPattern() }.help("New pattern to sing in, for all your voices"); Button("New Pattern", systemImage: "plus") { app.newPattern() }.help("New pattern (⌘P)") }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 28)
            // Plain rows on purpose: the system's list can crash when it goes away while its rows are changing, as they do here all the time.
            ScrollViewReader { sv in
                ScrollView { LazyVStack(spacing: 1) { ForEach(app.song.sections) { s in
                    HStack(spacing: 7) { RoundedRectangle(cornerRadius: 2).fill(Look.hue(s.color)).frame(width: 4, height: 18); if renaming == s.id { Field(value: s.name) { app.rename(pattern: s.id, $0); renaming = nil; return true } } else { Text(s.name).lineLimit(1) }; Spacer(minLength: 0); Text("\(s.bars)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).help("\(s.bars) bar\(s.bars == 1 ? "" : "s")") }
                        .padding(.horizontal, 8).frame(height: 26).frame(maxWidth: .infinity).background(app.sectionID == s.id ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()).id(s.id).onTapGesture { if s.id != app.sectionID { app.open(pattern: s.id) } }.onDrag { NSItemProvider(object: "composr-pattern:\(s.id)" as NSString) }
                        .contextMenu { Button("Rename") { app.open(pattern: s.id); renaming = s.id }; Button("Duplicate") { app.open(pattern: s.id); app.newPattern(copy: true) }; Menu("Color") { ForEach(0..<10, id: \.self) { i in Button(Look.hueNames[i]) { app.color(pattern: s.id, i) } } }; Button("Ask Claude About This…") { app.open(pattern: s.id); app.assistant.point(at: "the pattern \(s.name)") }; Divider(); Button("Delete", role: .destructive) { app.delete(pattern: s.id) }.disabled(app.song.sections.count < 2) }
                        .accessibilityElement(children: .combine).accessibilityAddTraits(app.sectionID == s.id ? [.isButton, .isSelected] : .isButton).accessibilityAction { app.open(pattern: s.id) }
                } }.padding(.horizontal, 8) }.onChange(of: app.sectionID) { if let i = app.sectionID { sv.scrollTo(i) } }
            }
        }
    }
}

/// Click selects, double-click places or opens, drag moves, the right edge repeats or cuts, ⌥ copies. The numbers on top set where to play from.
final class PlaylistCanvas: TimeCanvas {
    private(set) var s = PlaylistState(); private(set) var picked = Set<ID>()
    static let ruler: CGFloat = 22, row: CGFloat = 46
    private enum Act { case none, seek, press, move, size, box(Set<ID>) }
    private var act = Act.none, hit: PlaylistState.Block?, base: [PlaylistState.Block] = [], frameBox: NSRect?, copied = false, clipboard: [Song.Placed] = []
    override init(app: AppModel) { super.init(app: app); registerForDraggedTypes([.string, .fileURL]) }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ n: PlaylistState) {
        // Most edits change the picture of a pattern, not the playlist. Then only that pattern's blocks are drawn again.
        if s.blocks.count == n.blocks.count, s.bar == n.bar, s.current == n.current, s.playing == n.playing, !held, !touched {
            var changed: [NSRect] = [], still = true
            for (a, b) in zip(s.blocks, n.blocks) where a != b { var c = a; c.art = b.art; if c != b { still = false; break }; changed.append(rect(b).insetBy(dx: -2, dy: -2)) }
            if still { partial = true; changed.forEach { setNeedsDisplay($0) } }
        }
        s = n; bar = n.bar; snap = n.bar; playing = n.playing; length = max(16 * bar, ((n.blocks.map { $0.start + $0.length }.max() ?? 0) / bar + 8).rounded(.up) * bar); picked.formIntersection(n.blocks.map(\.id)) }
    private var rows: Int { max(5, (s.blocks.map(\.row).max() ?? 0) + 3) }
    override func tall(_ h: CGFloat) -> CGFloat { max(h, Self.ruler + CGFloat(rows) * Self.row + 6) }
    override var headBeat: Double? { guard let a = app else { return nil }; let b = a.engine.beat(); if !a.loopSection { return b }; guard b >= 0, let u = a.useID, let x = s.blocks.first(where: { $0.id == u && $0.pattern == s.current }) else { return nil }; return x.start + b }
    private func rect(_ b: PlaylistState.Block) -> NSRect { NSRect(x: b.start * beatW + 0.5, y: Self.ruler + CGFloat(b.row) * Self.row + 2, width: max(8, b.length * beatW - 1.5), height: Self.row - 4) }
    private func block(_ p: CGPoint) -> PlaylistState.Block? { s.blocks.last { rect($0).insetBy(dx: -1, dy: -1).contains(p) } }
    private func onEdge(_ p: CGPoint, _ b: PlaylistState.Block) -> Bool { let r = rect(b); return p.x > r.maxX - min(9, r.width * 0.3) }
    private func inRuler(_ p: CGPoint) -> Bool { p.y < visibleRect.minY + Self.ruler }
    private func rowAt(_ y: CGFloat) -> Int { max(0, Int((y - Self.ruler) / Self.row)) }
    private func cell(_ x: CGFloat, _ f: NSEvent.ModifierFlags = []) -> Double { let u = f.contains(.command) ? 1 : bar; return max(0, (x / beatW / u).rounded(.down) * u) }
    override func cursor(at p: CGPoint) -> NSCursor { if inRuler(p) { return .arrow }; return block(p).map { onEdge(p, $0) ? .resizeLeftRight : .arrow } ?? .arrow }

    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app else { return }; app.picked = []; act = .none; frameBox = nil; copied = false; base = s.blocks
        if inRuler(p) { act = .seek; seek(p, f); return }
        if let b = block(p) {
            hit = b; if !f.intersection([.shift, .command]).isEmpty { picked.formSymmetricDifference([b.id]) } else if !picked.contains(b.id) { picked = [b.id] }
            if app.useID != b.id { app.select(use: b.id) }; act = onEdge(p, b) ? .size : .press
        } else if clicks % 2 == 0, let id = app.sectionID { if let u = app.place(pattern: id, at: cell(p.x, f), row: rowAt(p.y)) { picked = [u]; haptic() } } else { act = .box(f.contains(.shift) ? picked : []); if !f.contains(.shift) { picked = [] } }
    }
    private func seek(_ p: CGPoint, _ f: NSEvent.ModifierFlags) { guard let app, app.recording == nil, app.build == nil else { return }; if app.loopSection { app.loopSection = false; app.reload() }; app.seek(cell(p.x, f)) }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app else { return }; let dx = p.x - from.x, u = f.contains(.command) ? 1.0 : bar
        switch act {
        case .none: break
        case .seek: onStep("\(cell(p.x, f))") { seek(p, f) }
        case .press: act = .move; pull(p, f)
        case .move:
            let mine = base.filter { picked.contains($0.id) }; guard let a = mine.map(\.start).min(), let r = mine.map(\.row).min() else { return }; NSCursor.closedHand.set()
            let dt = max(-a, ((dx / beatW) / u).rounded() * u), dr = max(-r, Int(((p.y - from.y) / Self.row).rounded()))
            onStep("\(dt) \(dr)", first: true) {
                if f.contains(.option), !copied, dt != 0 || dr != 0 { copied = true; let new = app.duplicate(blocks: picked, by: 0, key: key); base = app.song.placed.filter { new.contains($0.use.id) }.compactMap { q in mine.first { $0.pattern == q.use.section && $0.start == q.start && $0.row == q.use.row ?? 0 }.map { var b = $0; b.id = q.use.id; return b } }; picked = new }
                let at = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) }); app.change(blocks: picked, key, label: copied ? "Copy Block" : "Move Block") { x in if let b = at[x.id] { x.at = b.start + dt; x.row = b.row + dr } }
            }
        case .size:
            guard let h = hit else { return }; NSCursor.resizeLeftRight.set(); let ids = picked.contains(h.id) ? picked : [h.id], d = (((h.start + h.length) + dx / beatW) / u).rounded() * u - (h.start + h.length)
            onStep("\(d)") { let at = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) }); app.change(blocks: ids, key, label: "Change Block Length") { x in if let b = at[x.id] { let l = max(min(u, b.length), b.length + d); x.span = abs(l - b.natural) < 0.01 ? nil : l } } }
        case .box(let kept): let b = NSRect(x: min(from.x, p.x), y: min(from.y, p.y), width: max(1, abs(dx)), height: max(1, abs(p.y - from.y))); frameBox = b; let got = kept.union(s.blocks.filter { rect($0).intersects(b) }.map(\.id)); if got.count > picked.count { haptic() }; picked = got
        }
    }
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) { if case .press = act, clicks % 2 == 0 { app?.showEditor() }; act = .none; frameBox = nil; hit = nil }
    override func dropSelection() -> Bool { guard !picked.isEmpty else { return false }; app?.remove(blocks: picked); picked = []; return true }
    override func erase(at p: CGPoint) { if let b = block(p) { haptic(.levelChange); app?.remove(blocks: [b.id]) } }
    override func letGo() -> Bool { guard !picked.isEmpty else { return false }; picked = []; needsDisplay = true; return true }
    override func pickEverything() -> Bool { picked = Set(s.blocks.map(\.id)); needsDisplay = true; return true }
    override func copyOut() -> Bool { guard !picked.isEmpty else { return false }; clipboard = app?.song.placed.filter { picked.contains($0.use.id) } ?? []; return !clipboard.isEmpty }
    override func pasteIn() -> Bool {
        guard let app, let a = clipboard.map(\.start).min(), let e = clipboard.map(\.end).max() else { return false }; let to = s.blocks.filter { picked.contains($0.id) }.map { $0.start + $0.length }.max() ?? (e / bar).rounded(.up) * bar
        let new = clipboard.filter { c in app.song.section(c.use.section) != nil }.map { c -> SectionUse in var u = c.use; u.id = newID(); u.at = c.start - a + to; return u }; guard !new.isEmpty else { return true }; app.edit(label: "Paste") { $0.pin(); $0.arrangement += new }; picked = Set(new.map(\.id)); return true
    }
    override func duplicateSelection() -> Bool { guard !picked.isEmpty, let app else { return false }; picked = app.duplicate(blocks: picked); return true }
    override func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool {
        guard !picked.isEmpty, let app else { return false }; let m = s.blocks.filter { picked.contains($0.id) }, d = Double(dx) * (fine ? 1 : bar); guard (m.map(\.start).min() ?? 0) + d >= -0.001, (m.map(\.row).min() ?? 0) - dy >= 0 else { return true }
        let at = Dictionary(uniqueKeysWithValues: m.map { ($0.id, $0) }); app.change(blocks: picked, "nudgeblock", label: "Move Block") { x in if let b = at[x.id] { x.at = b.start + d; x.row = b.row - dy } }; return true
    }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        guard let app, !inRuler(p) else { return }
        if let b = block(p) {
            if !picked.contains(b.id) { picked = [b.id]; app.select(use: b.id) }; let many = picked
            m.add("Edit \(b.name)") { app.select(use: b.id); app.showEditor() }; m.add("Make Unique") { app.makeUnique(b.id) }; m.line(); m.add("Duplicate") { [weak self] in self?.picked = app.duplicate(blocks: many) }; m.add("Fill to the End") { [weak self] in guard let self else { return }; let end = self.s.blocks.map { $0.start + $0.length }.max() ?? 0; app.change(blocks: many, label: "Fill") { x in if let q = self.s.blocks.first(where: { $0.id == x.id }), end > q.start + q.length { x.span = end - q.start } } }
            m.sub("Transpose") { n in for k in [12, 7, 5, 3, 2, 1, 0, -1, -2, -3, -5, -7, -12] { n.add(k == 0 ? "As Written" : String(format: "%+d", k), check: b.transpose == k) { app.change(blocks: many, label: "Transpose Block") { $0.variation.transpose = k } } } }
            m.add(b.muted ? "Unmute" : "Mute") { app.change(blocks: many, label: b.muted ? "Unmute" : "Mute") { $0.muted = b.muted ? nil : true } }; m.line(); m.add("Remove") { app.remove(blocks: many) }; m.line(); m.add("Ask Claude About This…") { app.assistant.point(at: many.count > 1 ? "\(many.count) blocks in the playlist" : "the block \(b.name) at bar \(Int(b.start / self.bar) + 1)") }
        } else {
            let at = cell(p.x), r = rowAt(p.y); for x in app.song.sections.prefix(24) { m.add("Place \(x.name)") { app.place(pattern: x.id, at: at, row: r) } }; m.line(); m.add("Play from Here") { if app.loopSection { app.loopSection = false; app.reload() }; app.play(from: at) }; m.add("Paste", on: !clipboard.isEmpty) { [weak self] in _ = self?.pasteIn() }; m.add("Zoom to Fit") { [weak self] in self?.zoomToFit() }
        }
    }
    // Patterns and sound files can be dropped in.
    override func draggingUpdated(_ d: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingEntered(_ d: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ d: NSDraggingInfo) -> Bool {
        guard let app else { return false }; let p = convert(d.draggingLocation, from: nil)
        if let t = d.draggingPasteboard.string(forType: .string), t.hasPrefix("composr-pattern:") { if let u = app.place(pattern: String(t.dropFirst(15)), at: cell(p.x), row: rowAt(p.y)) { picked = [u]; haptic() }; return true }
        if let u = d.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !u.isEmpty { for (i, x) in u.enumerated() { x.pathExtension == "composr" ? app.open(x) : app.placeAudio(x, at: cell(p.x), row: rowAt(p.y) + i) }; return true }
        return false
    }

    override func draw(_ dirty: NSRect) {
        let ink = NSColor.labelColor, v = visibleRect; for r in 0..<Int((bounds.height - Self.ruler) / Self.row) + 1 where r % 2 == 1 { ink.withAlphaComponent(0.025).setFill(); NSRect(x: dirty.minX, y: Self.ruler + CGFloat(r) * Self.row, width: dirty.width, height: Self.row).fill(using: .sourceOver) }
        grid(dirty, from: Self.ruler)
        if !held, let p = pointer, !inRuler(p), block(p) == nil, let a = app, let x = a.section { let r = NSRect(x: cell(p.x) * beatW + 0.5, y: Self.ruler + CGFloat(rowAt(p.y)) * Self.row + 2, width: a.song.length(of: x) * beatW - 1.5, height: Self.row - 4), o = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5); NSColor(Look.hue(x.color)).withAlphaComponent(0.4).setStroke(); o.stroke() }
        for b in s.blocks { let r = rect(b); guard r.intersects(dirty) else { continue }
            let c = NSColor(Look.hue(b.hue)), dim: CGFloat = b.muted ? 0.35 : 1, on = picked.contains(b.id), path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5); c.withAlphaComponent((b.pattern == s.current ? 0.34 : 0.2) * dim).setFill(); path.fill()
            NSGraphicsContext.saveGraphicsState(); path.addClip()
            c.withAlphaComponent(0.55 * dim).setFill(); NSRect(x: r.minX, y: r.minY, width: r.width, height: 14).fill(using: .sourceOver)
            NSAttributedString(string: b.name + (b.transpose == 0 ? "" : String(format: "  %+d", b.transpose)) + (b.muted ? "  muted" : ""), attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.labelColor.withAlphaComponent(dim)]).draw(at: NSPoint(x: max(r.minX, v.minX) + 5, y: r.minY + 0.5))
            let top = r.minY + 16, h = r.height - 19; for k in stride(from: 0, to: b.length - 0.001, by: max(0.25, b.natural)) { if k > 0 { ink.withAlphaComponent(0.3).setFill(); NSRect(x: r.minX + k * beatW, y: r.minY, width: 1, height: r.height).fill(using: .sourceOver) }
                var notes: [NSRect] = []; notes.reserveCapacity(b.art.marks.count)
                for m in b.art.marks { let x = r.minX + (k + m.x) * beatW; if x > dirty.maxX || x + m.w * beatW < dirty.minX { continue }; if m.hue < 0 { NSColor(Look.hue(-1 - m.hue)).withAlphaComponent(0.5 * dim).setFill(); NSRect(x: x, y: top + 3, width: m.w * beatW - 1, height: h - 6).fill(using: .sourceOver) } else { notes.append(NSRect(x: x, y: top + m.y * (h - 2), width: max(1.5, m.w * beatW), height: 2)) } }
                ink.withAlphaComponent(0.8 * dim).setFill(); notes.fill(using: .sourceOver) }
            NSGraphicsContext.restoreGraphicsState()
            if on { let o = NSBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), xRadius: 4.5, yRadius: 4.5); o.lineWidth = 2; NSColor.controlAccentColor.setStroke(); o.stroke() }
        }
        if let b = frameBox { box(b) }
        // Bar numbers stay on top while the rows scroll under them.
        NSColor.windowBackgroundColor.setFill(); NSRect(x: dirty.minX, y: v.minY, width: dirty.width, height: Self.ruler).fill(); NSColor.separatorColor.setFill(); NSRect(x: dirty.minX, y: v.minY + Self.ruler - 1, width: dirty.width, height: 1).fill(using: .sourceOver)
        let w = bar * beatW, every = [1, 2, 4, 8, 16, 32].first { CGFloat($0) * w >= 34 } ?? 64; var i = max(0, Int(dirty.minX / w) / every * every)
        while CGFloat(i) * w < dirty.maxX, Double(i) * bar < length { NSAttributedString(string: "\(i + 1)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: i % 4 == 0 ? .semibold : .regular), .foregroundColor: i % 4 == 0 ? NSColor.labelColor : .secondaryLabelColor]).draw(at: NSPoint(x: CGFloat(i) * w + 4, y: v.minY + 4)); i += every }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override var spots: [Spot] { s.blocks.sorted { ($0.start, $0.row) < ($1.start, $1.row) }.map { b in Spot(rect(b), "\(b.name), bar \(Int(b.start / bar) + 1), \(Notation.short(b.length / bar, 1)) bars, row \(b.row + 1)\(b.muted ? ", muted" : "")", picked.contains(b.id)) { [weak self] in self?.picked = [b.id]; self?.app?.select(use: b.id); self?.needsDisplay = true } } }
    override func accessibilityLabel() -> String? { "Playlist, " + (s.blocks.isEmpty ? "empty" : s.blocks.sorted { $0.start < $1.start }.map { "\($0.name) at bar \(Int($0.start / bar) + 1)" }.joined(separator: ", ")) }
}
