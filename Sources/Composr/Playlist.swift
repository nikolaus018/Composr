import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// The song: patterns on the left, and where they play on the right.
struct PlaylistView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 0) {
            PatternList().frame(width: 170)
            Divider()
            Timeline(app: app, state: state, make: { PlaylistCanvas(app: $0) }) { $0.show($1) }.overlay {
                if app.song.arrangement.isEmpty {
                    Text("Double-click to place \(app.section?.name ?? "a pattern") here").foregroundStyle(.secondary).allowsHitTesting(
                        false)
                }
            }
        }.background(Look.desk)
    }
    @MainActor private static var memo:
        (sections: [SongSection], arrangement: [SectionUse], rhythms: [Rhythm], hues: [String], bar: Double, blocks: [PlaylistState.Block])?
    private var state: PlaylistState {
        let s = app.song
        let _ = app.moves
        var o = PlaylistState()
        o.bar = s.barLength
        o.playing = app.playing
        o.current = app.sectionID ?? ""
        o.pattern = app.loopSection
        o.cycle = app.cycle
        o.cycling = app.loopRange != nil
        // Volume, sounds and effects don't change what's drawn here, so the blocks are only worked out again when their music did.
        let hues = s.tracks.map { "\($0.id)\($0.color)\($0.kind)" }
        if let m = Self.memo, m.sections.same(s.sections), m.arrangement.same(s.arrangement), m.rhythms.same(s.rhythms), m.hues == hues,
            m.bar == o.bar
        {
            o.blocks = m.blocks
            return o
        }
        defer { if NSEvent.pressedMouseButtons == 0 { Self.memo = (s.sections, s.arrangement, s.rhythms, hues, o.bar, o.blocks) } }
        var arts: [ID: PatternArt] = [:]
        func art(_ u: SectionUse, _ x: SongSection) -> PatternArt {
            guard u.variation.parts.isEmpty else { return PatternArt.of(x, s) }
            if let a = arts[x.id] { return a }
            let a = PatternArt.of(x, s)
            arts[x.id] = a
            return a
        }
        o.blocks = s.placed.compactMap { p in
            guard let x = s.effective(p.use) else { return nil }
            return PlaylistState.Block(
                id: p.use.id, pattern: p.use.section, name: x.name, hue: x.color, start: p.start, length: p.length, natural: p.natural,
                skip: p.skip, row: p.use.row ?? 0, muted: p.use.muted == true, transpose: p.use.variation.transpose, art: art(p.use, x))
        }
        return o
    }
}
extension Array {
    /// The very same storage, so nothing in it can differ. Much quicker than comparing.
    func same(_ o: [Element]) -> Bool {
        count == o.count && withUnsafeBufferPointer { a in o.withUnsafeBufferPointer { a.baseAddress == $0.baseAddress } }
    }
}
struct PlaylistState: Equatable {
    struct Block: Equatable {
        var id: ID, pattern: ID, name: String, hue: Int, start: Double, length: Double, natural: Double, skip: Double, row: Int,
            muted: Bool, transpose: Int, art: PatternArt
    }
    var blocks: [Block] = [], bar = 4.0, playing = false, current = "", pattern = true, cycle: ClosedRange<Double>?, cycling = false
}
/// A pattern small enough for a block: dots for hits, lines for notes, a wave where there's a recording.
struct PatternArt: Equatable {
    struct Mark: Equatable { var x: Double, w: Double, y: Double, hue: Int }
    /// A stretch of a recording: which file, from where in it (seconds), at which tempo, how loud, and its place from top to bottom.
    struct Wave: Equatable {
        var x: Double, w: Double, file: ID, from: Double, tempo: Double, gain: Double, y: Double, h: Double, hue: Int, back = false
    }
    var marks: [Mark] = [], waves: [Wave] = []
    @MainActor private static var memo: [ID: (section: SongSection, rhythms: [Rhythm], hues: [Int], art: PatternArt)] = [:]
    /// What drawing a region needs to know about the song, gathered once when many are drawn.
    struct Known {
        let rhythms: [ID: Rhythm], parts: [Track], hues: [Int]
        init(_ s: Song) {
            rhythms = Dictionary(s.rhythms.map { ($0.id, $0) }) { a, _ in a }
            parts = s.parts
            hues = parts.map(\.color)
        }
    }
    @MainActor static func of(_ x: SongSection, _ s: Song, _ known: Known? = nil) -> PatternArt {
        let used = x.parts.sorted { $0.key < $1.key }.flatMap { $0.value.lanes.map(\.rhythm) }
        let k = known ?? Known(s)
        let rs = used.compactMap { k.rhythms[$0] }
        let hues = k.hues
        if let m = memo[x.id],
            m.section == x && m.rhythms == rs && m.hues == hues
                || NSEvent.pressedMouseButtons != 0 && AppModel.shared?.surface is NoteCanvas && x.id == AppModel.shared?.sectionID
        {
            return m.art
        }
        let cx = SectionContext(song: s, section: x)
        var o: [Mark] = []
        let on = k.parts.filter { x.parts[$0.id]?.isEmpty == false }
        let drums = on.filter { $0.kind == .drums }
        let rest = on.filter { $0.kind != .drums }
        let split = rest.isEmpty ? 0.0 : drums.isEmpty ? 1.0 : 0.6
        var waves: [Wave] = []
        var lanes: [ID: Int] = [:]
        var busy: [[ClosedRange<Double>]] = []
        // Voices that take turns share the height; only those that sing at once are drawn above each other.
        for t in on {
            let c = (x.parts[t.id]?.clips ?? []).map { $0.start...($0.start + max(0.01, $0.length)) }
            guard !c.isEmpty else { continue }
            let i = busy.firstIndex { b in !b.contains { r in c.contains { $0.overlaps(r) } } } ?? busy.count
            if i == busy.count { busy.append([]) }
            busy[i] += c
            lanes[t.id] = i
        }
        // With notes in the same pattern, recordings get the upper part and the notes the rest.
        let room = rest.contains { x.parts[$0.id]?.lanes.contains { !$0.steps.isEmpty } == true } ? split * 0.45 : split
        let rows = drums.flatMap { t in (x.parts[t.id]?.lanes ?? []).map { (t, $0.id) } }
        for t in on {
            guard let p = x.parts[t.id], !p.muted else { continue }
            let n = Resolver.resolve(p, in: cx, rhythms: rs, feels: [])
            let up = busy.isEmpty ? 0 : room
            if t.kind == .drums {
                for h in n {
                    if let i = rows.firstIndex(where: { $0.1 == h.lane }) {
                        o.append(
                            Mark(x: h.start, w: 0.12, y: split + (1 - split) * (Double(i) + 0.5) / Double(max(1, rows.count)), hue: t.color)
                        )
                    }
                }
            } else if let a = n.map(\.pitch).min(), let b = n.map(\.pitch).max() {
                let span = Double(max(14, b - a))
                for h in n {
                    o.append(
                        Mark(
                            x: h.start, w: max(0.1, h.length * 0.94), y: up + (split - up) * (0.94 - 0.88 * (Double(h.pitch - a) / span)),
                            hue: t.color))
                }
            }
            if !p.clips.isEmpty, let i = lanes[t.id] {
                let one = room / Double(max(1, busy.count))
                for c in p.clips {
                    for r in c.heard {
                        let back = c.backwards == true
                        waves.append(
                            Wave(
                                x: c.start + (back ? c.length - r.end : r.start), w: r.end - r.start, file: r.take.file,
                                from: r.take.offset + (back ? r.end : r.start) * 60 / c.tempo,
                                tempo: c.tempo, gain: c.gain + (r.take.gain ?? 0), y: one * Double(i), h: one, hue: t.color, back: back))
                    }
                }
            }
        }
        let a = PatternArt(marks: Array(o.prefix(1200)), waves: waves)
        memo[x.id] = (x, rs, hues, a)
        if memo.count > 8000 { memo = [:] }
        return a
    }
}

struct PatternList: View {
    @Environment(AppModel.self) private var app
    @State private var renaming: ID?
    @State private var name = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("Patterns").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("New Vocal Pattern", systemImage: "mic.badge.plus") { app.newVocalPattern() }.help(
                    "New vocal pattern: record your voice over the song")
                Button("New Pattern", systemImage: "plus") { app.newPattern() }.help("New pattern (⌘P)")
            }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 28)
            // Plain rows on purpose: the system's list can crash when it goes away while its rows are changing, as they do here all the time.
            ScrollViewReader { sv in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        let used = Set(app.song.arrangement.map(\.section))
                        ForEach(app.song.sections) { s in
                            HStack(spacing: 7) {
                                RoundedRectangle(cornerRadius: 2).fill(Look.hue(s.color)).frame(width: 4, height: 18)
                                if renaming == s.id {
                                    Field(value: s.name) {
                                        app.rename(pattern: s.id, $0)
                                        renaming = nil
                                        return true
                                    }
                                } else {
                                    Text(s.name).lineLimit(1).foregroundStyle(used.contains(s.id) ? .primary : .secondary).help(
                                        used.contains(s.id)
                                            ? "" : "\(s.name) isn\u{2019}t in the playlist, so the song doesn\u{2019}t play it")
                                }
                                Spacer(minLength: 0)
                                Text("\(s.bars)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).help(
                                    "\(s.bars) bar\(s.bars == 1 ? "" : "s")")
                            }
                            .padding(.horizontal, 8).frame(height: 26).frame(maxWidth: .infinity).background(
                                app.sectionID == s.id ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                                in: RoundedRectangle(cornerRadius: 6)
                            ).contentShape(Rectangle()).id(s.id).onTapGesture(count: 2) {
                                app.open(pattern: s.id)
                                renaming = s.id
                            }.simultaneousGesture(TapGesture().onEnded { if s.id != app.sectionID { app.open(pattern: s.id) } }).onDrag {
                                NSItemProvider(object: "composr-pattern:\(s.id)" as NSString)
                            }
                            .contextMenu {
                                Button("Rename…") {
                                    app.open(pattern: s.id)
                                    renaming = s.id
                                }
                                Button("Duplicate") {
                                    app.open(pattern: s.id)
                                    app.newPattern(copy: true)
                                }
                                Menu("Color") {
                                    ForEach(0..<10, id: \.self) { i in Button(Look.hueNames[i]) { app.color(pattern: s.id, i) } }
                                }
                                Button("Ask Claude About This…") {
                                    app.open(pattern: s.id)
                                    app.assistant.point(at: "the pattern \(s.name)")
                                }
                                Divider()
                                Button("Delete", role: .destructive) { app.delete(pattern: s.id) }.disabled(app.song.sections.count < 2)
                            }
                            .accessibilityElement(children: .combine).accessibilityAddTraits(
                                app.sectionID == s.id ? [.isButton, .isSelected] : .isButton
                            ).accessibilityAction { app.open(pattern: s.id) }
                        }
                    }.padding(.horizontal, 8)
                }.onChange(of: app.sectionID) { if let i = app.sectionID { sv.scrollTo(i) } }
            }
        }
    }
}

/// Click selects, double-click places or opens, drag moves, the right edge repeats or cuts, the left edge cuts the front, ⌥ copies.
/// Click the bar numbers to move the playhead, drag across them to loop.
final class PlaylistCanvas: TimeCanvas {
    private(set) var s = PlaylistState()
    private(set) var picked = Set<ID>()
    static let ruler: CGFloat = 22, row: CGFloat = 46
    private enum Act {
        case none, seek, cycle
        case cycleEdge(Double)
        case cycleMove(ClosedRange<Double>)
        case press, move, size, front
        case box(Set<ID>)
    }
    private var act = Act.none, hit: PlaylistState.Block?, base: [PlaylistState.Block] = [], frameBox: NSRect?, copied = false
    /// Where the next paste lands: the last empty spot you clicked, as in the piano roll.
    private(set) var mark: (beat: Double, row: Int)?
    override var home: String? { "playlist" }
    /// Something is selected here, or a place to paste was chosen.
    var busy: Bool { !picked.isEmpty || mark != nil }
    private var clipboard: [Song.Placed] {
        get { app?.blockClip ?? [] }
        set { app?.blockClip = newValue }
    }
    override init(app: AppModel) {
        super.init(app: app)
        app.playlist = self
        registerForDraggedTypes([.string, .fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ n: PlaylistState) {
        // Most edits change the picture of a pattern, not the playlist. Then only that pattern's blocks are drawn again.
        if s.blocks.count == n.blocks.count, s.bar == n.bar, s.cycle == n.cycle, s.cycling == n.cycling, s.current == n.current,
            s.playing == n.playing, !held, !touched
        {
            var changed: [NSRect] = []
            var still = true
            for (a, b) in zip(s.blocks, n.blocks) where a != b {
                var c = a
                c.art = b.art
                if c != b {
                    still = false
                    break
                }
                changed.append(rect(b).insetBy(dx: -2, dy: -2))
            }
            if still {
                partial = true
                changed.forEach { setNeedsDisplay($0) }
            }
        }
        s = n
        bar = n.bar
        snap = n.bar
        playing = n.playing
        length = max(16 * bar, ((n.blocks.map { $0.start + $0.length }.max() ?? 0) / bar + 8).rounded(.up) * bar)
        picked.formIntersection(n.blocks.map(\.id))
    }
    private var rows: Int { max(5, (s.blocks.map(\.row).max() ?? 0) + 3) }
    override func tall(_ h: CGFloat) -> CGFloat { max(h, Self.ruler + CGFloat(rows) * Self.row + 6) }
    override var headBeat: Double? {
        guard let a = app else { return nil }
        let b = a.engine.beat()
        if !a.loopSection { return b }
        guard b >= 0, let u = a.useID, let x = s.blocks.first(where: { $0.id == u && $0.pattern == s.current }), b >= x.skip else {
            return nil
        }
        return x.start + b - x.skip
    }
    private func rect(_ b: PlaylistState.Block) -> NSRect {
        NSRect(
            x: b.start * beatW + 0.5, y: Self.ruler + CGFloat(b.row) * Self.row + 2, width: max(8, b.length * beatW - 1.5),
            height: Self.row - 4)
    }
    private func block(_ p: CGPoint) -> PlaylistState.Block? { s.blocks.last { rect($0).insetBy(dx: -1, dy: -1).contains(p) } }
    private func onEdge(_ p: CGPoint, _ b: PlaylistState.Block) -> Bool {
        let r = rect(b)
        return p.x > r.maxX - min(9, r.width * 0.3)
    }
    private func onFront(_ p: CGPoint, _ b: PlaylistState.Block) -> Bool {
        let r = rect(b)
        return p.x < r.minX + min(7, r.width * 0.2)
    }
    /// The end of the loop under the pointer, and the other end, which stays.
    private func cycleEnd(_ p: CGPoint) -> Double? {
        guard let c = s.cycle else { return nil }
        if abs(p.x - c.lowerBound * beatW) < 6 { return c.upperBound }
        if abs(p.x - c.upperBound * beatW) < 6 { return c.lowerBound }
        return nil
    }
    private func inRuler(_ p: CGPoint) -> Bool { p.y < visibleRect.minY + Self.ruler }
    private func rowAt(_ y: CGFloat) -> Int { max(0, Int((y - Self.ruler) / Self.row)) }
    private func cell(_ x: CGFloat, _ f: NSEvent.ModifierFlags = []) -> Double {
        let u = f.contains(.command) ? 1 : bar
        return max(0, (x / beatW / u).rounded(.down) * u)
    }
    override func cursor(at p: CGPoint) -> NSCursor {
        if inRuler(p) { return cycleEnd(p) != nil ? .resizeLeftRight : .arrow }
        return block(p).map { onEdge(p, $0) || onFront(p, $0) ? .resizeLeftRight : .arrow } ?? .arrow
    }

    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app else { return }
        app.picked = []
        act = .none
        frameBox = nil
        copied = false
        base = s.blocks
        if inRuler(p) {
            let b = Double(p.x / beatW)
            act = cycleEnd(p).map { .cycleEdge($0) } ?? (s.cycling && s.cycle!.contains(b) ? .cycleMove(s.cycle!) : .seek)
            return
        }
        if let b = block(p) {
            mark = nil
            hit = b
            if !f.intersection([.shift, .command]).isEmpty {
                picked.formSymmetricDifference([b.id])
            } else if !picked.contains(b.id) {
                picked = [b.id]
            }
            if app.useID != b.id { app.select(use: b.id) }
            act = onEdge(p, b) ? .size : onFront(p, b) ? .front : .press
        } else if clicks % 2 == 0, let id = app.sectionID {
            mark = nil
            if let u = app.place(pattern: id, at: cell(p.x, f), row: rowAt(p.y)) {
                picked = [u]
                haptic()
            }
        } else {
            act = .box(f.contains(.shift) ? picked : [])
            if !f.contains(.shift) {
                picked = []
                mark = (cell(p.x, f), rowAt(p.y))
            }
        }
    }
    private func seek(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app, app.recording == nil else { return }
        if app.loopSection {
            app.loopSection = false
            app.reload()
        }
        app.seek(cell(p.x, f))
    }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let app else { return }
        let dx = p.x - from.x
        let u = f.contains(.command) ? 1.0 : bar
        switch act {
        case .none: break
        // Nobody drags the bar numbers by accident for more than a few points, so a drag means a loop.
        case .seek:
            act = .cycle
            pull(p, f)
        case .cycle:
            let a = cell(min(from.x, p.x), f)
            let b = max(a + u, cell(max(from.x, p.x), f) + u)
            onStep("\(a) \(b)") { app.loop(a...b) }
        case .cycleEdge(let other):
            NSCursor.resizeLeftRight.set()
            let b = max(0, (p.x / beatW / u).rounded() * u)
            onStep("\(b)") { if abs(b - other) > 0.24 { app.loop(min(b, other)...max(b, other)) } }
        case .cycleMove(let c):
            let d = max(-c.lowerBound, (dx / beatW / u).rounded() * u)
            onStep("\(d)") { app.loop(c.lowerBound + d...c.upperBound + d) }
        case .front:
            guard let h = hit else { return }
            NSCursor.resizeLeftRight.set()
            let to = min(h.start + h.length - min(u, h.length), max(0, ((h.start + dx / beatW) / u).rounded() * u))
            onStep("\(to)") { app.pullFront(h.id, to: to, key) }
        case .press:
            act = .move
            pull(p, f)
        case .move:
            let mine = base.filter { picked.contains($0.id) }
            guard let a = mine.map(\.start).min(), let r = mine.map(\.row).min() else { return }
            NSCursor.closedHand.set()
            let dt = max(-a, ((dx / beatW) / u).rounded() * u)
            let dr = max(-r, Int(((p.y - from.y) / Self.row).rounded()))
            onStep("\(dt) \(dr)", first: true) {
                if f.contains(.option), !copied, dt != 0 || dr != 0 {
                    copied = true
                    let new = app.duplicate(blocks: picked, by: 0, key: key)
                    base = app.song.placed.filter { new.contains($0.use.id) }.compactMap { q in
                        mine.first { $0.pattern == q.use.section && $0.start == q.start && $0.row == q.use.row ?? 0 }.map {
                            var b = $0
                            b.id = q.use.id
                            return b
                        }
                    }
                    picked = new
                }
                let at = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
                app.change(blocks: picked, key, label: copied ? "Copy Block" : "Move Block") { x in
                    if let b = at[x.id] {
                        x.at = b.start + dt
                        x.row = b.row + dr
                    }
                }
            }
        case .size:
            guard let h = hit else { return }
            NSCursor.resizeLeftRight.set()
            let ids = picked.contains(h.id) ? picked : [h.id]
            let d = (((h.start + h.length) + dx / beatW) / u).rounded() * u - (h.start + h.length)
            onStep("\(d)") {
                let at = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
                app.change(blocks: ids, key, label: "Change Block Length") { x in
                    if let b = at[x.id] {
                        let l = max(min(u, b.length), b.length + d)
                        x.span = abs(l - (b.natural - b.skip)) < 0.01 ? nil : l
                    }
                }
            }
        case .box(let kept):
            mark = nil
            let b = NSRect(x: min(from.x, p.x), y: min(from.y, p.y), width: max(1, abs(dx)), height: max(1, abs(p.y - from.y)))
            frameBox = b
            let got = kept.union(s.blocks.filter { rect($0).intersects(b) }.map(\.id))
            if got.count > picked.count { haptic() }
            picked = got
        }
    }
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        if case .press = act, clicks % 2 == 0 { app?.showEditor() }
        switch act {
        case .seek, .cycleMove, .cycleEdge: if !moved { seek(p, f) }
        default: break
        }
        act = .none
        frameBox = nil
        hit = nil
    }
    override func dropSelection() -> Bool {
        guard !picked.isEmpty else { return false }
        app?.remove(blocks: picked)
        picked = []
        return true
    }
    override func erase(at p: CGPoint) {
        if let b = block(p) {
            haptic(.levelChange)
            app?.remove(blocks: [b.id])
        }
    }
    override func letGo() -> Bool {
        guard !picked.isEmpty else { return false }
        picked = []
        needsDisplay = true
        return true
    }
    override func pickEverything() -> Bool {
        picked = Set(s.blocks.map(\.id))
        needsDisplay = true
        return true
    }
    override func copyOut() -> Bool {
        guard !picked.isEmpty else { return false }
        clipboard = app?.song.placed.filter { picked.contains($0.use.id) } ?? []
        return !clipboard.isEmpty
    }
    override func pasteIn() -> Bool {
        guard let app, let a = clipboard.map(\.start).min(), let e = clipboard.map(\.end).max() else { return false }
        let down = mark.map { $0.row - (clipboard.map { $0.use.row ?? 0 }.min() ?? 0) } ?? 0
        let to = mark?.beat ?? s.blocks.filter { picked.contains($0.id) }.map { $0.start + $0.length }.max() ?? (e / bar).rounded(.up) * bar
        let new = clipboard.filter { c in app.song.section(c.use.section) != nil }.map { c -> SectionUse in
            var u = c.use
            u.id = newID()
            u.at = c.start - a + to
            u.row = (u.row ?? 0) + down
            return u
        }
        guard !new.isEmpty else { return true }
        app.edit(label: "Paste") {
            $0.pin()
            $0.arrangement += new
        }
        picked = Set(new.map(\.id))
        mark = nil
        return true
    }
    override func duplicateSelection() -> Bool {
        guard !picked.isEmpty, let app else { return false }
        picked = app.duplicate(blocks: picked)
        return true
    }
    override func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool {
        guard !picked.isEmpty, let app else { return false }
        let m = s.blocks.filter { picked.contains($0.id) }
        let d = Double(dx) * (fine ? 1 : bar)
        guard (m.map(\.start).min() ?? 0) + d >= -0.001, (m.map(\.row).min() ?? 0) - dy >= 0 else { return true }
        let at = Dictionary(uniqueKeysWithValues: m.map { ($0.id, $0) })
        app.change(blocks: picked, "nudgeblock", label: "Move Block") { x in
            if let b = at[x.id] {
                x.at = b.start + d
                x.row = b.row - dy
            }
        }
        return true
    }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        guard let app else { return }
        if inRuler(p) {
            let at = cell(p.x)
            m.add("Play from Here") {
                if app.loopSection {
                    app.loopSection = false
                    app.reload()
                }
                app.play(from: at)
            }
            m.add(app.loopRange == nil ? "Loop" : "Turn Loop Off") { app.toggleCycle() }
            m.add("Loop Selected Blocks", on: !picked.isEmpty) {
                app.loop(nil)
                app.toggleCycle()
            }
            return
        }
        if let b = block(p) {
            if !picked.contains(b.id) {
                picked = [b.id]
                app.select(use: b.id)
            }
            let many = picked
            m.add("Edit \(b.name)") {
                app.select(use: b.id)
                app.showEditor()
            }
            m.add("Make Unique") { app.makeUnique(b.id) }
            let at = cell(p.x, [.command])
            m.add("Split Here", on: at > b.start && at < b.start + b.length) { app.split([b.id], at: at) }
            m.line()
            m.add("Duplicate") { [weak self] in self?.picked = app.duplicate(blocks: many) }
            m.add("Fill to the End") { [weak self] in
                guard let self else { return }
                let end = self.s.blocks.map { $0.start + $0.length }.max() ?? 0
                app.change(blocks: many, label: "Fill") { x in
                    if let q = self.s.blocks.first(where: { $0.id == x.id }), end > q.start + q.length { x.span = end - q.start }
                }
            }
            m.sub("Transpose") { n in
                for k in [12, 7, 5, 3, 2, 1, 0, -1, -2, -3, -5, -7, -12] {
                    n.add(k == 0 ? "0" : String(format: "%+d", k), check: b.transpose == k) {
                        app.change(blocks: many, label: "Transpose Block") { $0.variation.transpose = k }
                    }
                }
            }
            m.add(b.muted ? "Unmute" : "Mute") {
                app.change(blocks: many, label: b.muted ? "Unmute" : "Mute") { $0.muted = b.muted ? nil : true }
            }
            m.line()
            m.add("Save as Sample") { app.keepSample { await app.saveSample(block: b.id) } }
            m.line()
            m.add("Delete") { app.remove(blocks: many) }
            m.line()
            m.add("Ask Claude About This…") {
                app.assistant.point(
                    at: many.count > 1
                        ? "\(many.count) blocks in the playlist" : "the block \(b.name) at bar \(Int(b.start / self.bar) + 1)")
            }
        } else {
            let at = cell(p.x)
            let r = rowAt(p.y)
            for x in app.song.sections.prefix(24) { m.add("Place \(x.name)") { app.place(pattern: x.id, at: at, row: r) } }
            m.line()
            m.add("Play from Here") {
                if app.loopSection {
                    app.loopSection = false
                    app.reload()
                }
                app.play(from: at)
            }
            m.add("Paste", on: !clipboard.isEmpty) { [weak self] in
                self?.mark = (at, r)
                _ = self?.pasteIn()
            }
            m.add("Zoom to Fit") { [weak self] in self?.zoomToFit() }
        }
    }
    // Patterns and sound files can be dropped in.
    override func draggingUpdated(_ d: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingEntered(_ d: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ d: NSDraggingInfo) -> Bool {
        guard let app else { return false }
        let p = convert(d.draggingLocation, from: nil)
        if let t = d.draggingPasteboard.string(forType: .string), t.hasPrefix("composr-pattern:") {
            if let u = app.place(pattern: String(t.dropFirst(16)), at: cell(p.x), row: rowAt(p.y)) {
                picked = [u]
                haptic()
            }
            return true
        }
        if let t = d.draggingPasteboard.string(forType: .string), t.hasPrefix("composr-sound:") {
            app.addSound(Library.preset(String(t.dropFirst(14))))
            return true
        }
        if let u = d.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !u.isEmpty {
            for (i, x) in u.enumerated() { Folders.isSong(x) ? app.open(x) : app.placeAudio(x, at: cell(p.x), row: rowAt(p.y) + i) }
            return true
        }
        return false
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
            let i = Int(start + Double(x - x0 - w.x * beatW) * per)
            let j = max(i + 1, Int(start + Double(x + 1 - x0 - w.x * beatW) * per))
            guard i >= 0, i < p.count else { continue }
            var m: Float = 0
            for k in i..<min(j, p.count) { m = max(m, p[k]) }
            let q = max(0.5, CGFloat(min(1, m * g)) * half)
            bars.append(NSRect(x: x, y: mid - q, width: 1, height: q * 2))
        }
        ink.setFill()
        bars.fill(using: .sourceOver)
    }
    // What's being recorded grows in the playlist, where it's going to be.
    private let live = CALayer()
    override func headMoved(_ b: Double?) {
        guard let a = app, a.recording == .audio, !a.loopSection, !a.openEnded, let b, b > a.recordingFrom else {
            live.isHidden = true
            return
        }
        if live.superlayer == nil {
            live.zPosition = 9
            live.cornerRadius = 5
            live.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(live)
        }
        effectiveAppearance.performAsCurrentDrawingAppearance { live.backgroundColor = NSColor.systemRed.withAlphaComponent(0.45).cgColor }
        let mine = s.blocks.first { $0.pattern == s.current && a.section.map { x in a.song.forVoices(x) } == true }?.row
        let row = mine ?? a.freeRow(a.recordingFrom, b, from: 1)
        live.isHidden = false
        live.frame = CGRect(
            x: a.recordingFrom * beatW, y: Self.ruler + CGFloat(row) * Self.row + 2, width: max(2, (b - a.recordingFrom) * beatW),
            height: Self.row - 4)
    }

    override func draw(_ dirty: NSRect) {
        let ink = NSColor.labelColor
        let v = visibleRect
        for r in 0..<Int((bounds.height - Self.ruler) / Self.row) + 1 where r % 2 == 1 {
            ink.withAlphaComponent(0.025).setFill()
            NSRect(x: dirty.minX, y: Self.ruler + CGFloat(r) * Self.row, width: dirty.width, height: Self.row).fill(using: .sourceOver)
        }
        grid(dirty, from: Self.ruler)
        if !held, let p = pointer, !inRuler(p), block(p) == nil, let a = app, let x = a.section {
            let r = NSRect(
                x: cell(p.x) * beatW + 0.5, y: Self.ruler + CGFloat(rowAt(p.y)) * Self.row + 2, width: a.song.length(of: x) * beatW - 1.5,
                height: Self.row - 4)
            let o = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
            NSColor(Look.hue(x.color)).withAlphaComponent(0.4).setStroke()
            o.stroke()
        }
        for b in s.blocks {
            let r = rect(b)
            guard r.intersects(dirty) else { continue }
            let c = NSColor(Look.hue(b.hue))
            let dim: CGFloat = b.muted ? 0.35 : 1
            let on = picked.contains(b.id)
            let path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
            c.withAlphaComponent((b.pattern == s.current ? 0.34 : 0.2) * dim).setFill()
            path.fill()
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            c.withAlphaComponent(0.55 * dim).setFill()
            NSRect(x: r.minX, y: r.minY, width: r.width, height: 14).fill(using: .sourceOver)
            NSAttributedString(
                string: b.name + (b.transpose == 0 ? "" : String(format: "  %+d", b.transpose)) + (b.muted ? "  muted" : ""),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.labelColor.withAlphaComponent(dim),
                ]
            ).draw(at: NSPoint(x: max(r.minX, v.minX) + 5, y: r.minY + 0.5))
            let top = r.minY + 16
            let h = r.height - 19
            for k in stride(from: -b.skip, to: b.length - 0.001, by: max(0.25, b.natural)) {
                if k > 0 {
                    ink.withAlphaComponent(0.3).setFill()
                    NSRect(x: r.minX + k * beatW, y: r.minY, width: 1, height: r.height).fill(using: .sourceOver)
                }
                var notes: [NSRect] = []
                notes.reserveCapacity(b.art.marks.count)
                for m in b.art.marks {
                    let x = r.minX + (k + m.x) * beatW
                    if x > dirty.maxX || x + m.w * beatW < dirty.minX { continue }
                    notes.append(NSRect(x: x, y: top + m.y * (h - 2), width: max(1.5, m.w * beatW), height: 2))
                }
                for w in b.art.waves { wave(w, r.minX + k * beatW, top, h, r.intersection(dirty), ink.withAlphaComponent(0.8 * dim)) }
                ink.withAlphaComponent(0.8 * dim).setFill()
                notes.fill(using: .sourceOver)
            }
            NSGraphicsContext.restoreGraphicsState()
            if on {
                let o = NSBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), xRadius: 4.5, yRadius: 4.5)
                o.lineWidth = 2
                NSColor.controlAccentColor.setStroke()
                o.stroke()
            }
        }
        if let m = mark, !clipboard.isEmpty {
            NSColor.controlAccentColor.withAlphaComponent(0.8).setFill()
            NSRect(x: m.beat * beatW - 0.5, y: Self.ruler + CGFloat(m.row) * Self.row + 2, width: 1.5, height: Self.row - 4).fill(
                using: .sourceOver)
        }
        if let b = frameBox { box(b) }
        // Bar numbers stay on top while the rows scroll under them.
        NSColor.windowBackgroundColor.setFill()
        NSRect(x: dirty.minX, y: v.minY, width: dirty.width, height: Self.ruler).fill()
        if let c = s.cycle {
            let r = NSRect(x: c.lowerBound * beatW, y: v.minY + 1.5, width: (c.upperBound - c.lowerBound) * beatW, height: Self.ruler - 4)
            (s.cycling ? NSColor.controlAccentColor.withAlphaComponent(0.45) : ink.withAlphaComponent(0.09)).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        }
        NSColor.separatorColor.setFill()
        NSRect(x: dirty.minX, y: v.minY + Self.ruler - 1, width: dirty.width, height: 1).fill(using: .sourceOver)
        let w = bar * beatW
        let every = [1, 2, 4, 8, 16, 32].first { CGFloat($0) * w >= 34 } ?? 64
        var i = max(0, Int(dirty.minX / w) / every * every)
        while CGFloat(i) * w < dirty.maxX, Double(i) * bar < length {
            NSAttributedString(
                string: "\(i + 1)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: i % 4 == 0 ? .semibold : .regular),
                    .foregroundColor: i % 4 == 0 ? NSColor.labelColor : .secondaryLabelColor,
                ]
            ).draw(at: NSPoint(x: CGFloat(i) * w + 4, y: v.minY + 4))
            i += every
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override var spots: [Spot] {
        s.blocks.sorted { ($0.start, $0.row) < ($1.start, $1.row) }.map { b in
            Spot(
                rect(b),
                "\(b.name), bar \(Int(b.start / bar) + 1), \(Notation.short(b.length / bar, 1)) bars, row \(b.row + 1)\(b.muted ? ", muted" : "")",
                picked.contains(b.id)
            ) { [weak self] in
                self?.picked = [b.id]
                self?.app?.select(use: b.id)
                self?.needsDisplay = true
            }
        }
    }
    override func accessibilityLabel() -> String? {
        "Playlist, "
            + (s.blocks.isEmpty
                ? "empty"
                : s.blocks.sorted { $0.start < $1.start }.map { "\($0.name) at bar \(Int($0.start / bar) + 1)" }.joined(separator: ", "))
    }
}
