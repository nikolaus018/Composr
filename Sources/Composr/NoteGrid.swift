import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// The notes of the open part. Click selects, double-click adds or deletes, drag moves or selects, pinch zooms.
struct NoteGrid: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let notes = app.gridNotes
        let live = app.liveNotes
        let open = app.section == nil  // played into an empty track: it grows with the playing
        GridSurface(
            app: app,
            state: GridState(
                notes: notes, spans: app.spans(notes), rows: rows(notes + live), live: live, picked: app.picked, key: app.keyHere,
                chords: app.context?.chords ?? [],
                length: open ? max(16, (((app.engine.beat() - app.recordingFrom) / 16).rounded(.down) + 1) * 16) : app.sectionLength,
                bar: app.barHere,
                unit: app.meterHere.unit, snap: app.snap, hue: app.track?.color ?? 0, lane: app.laneID,
                sounding: Set(app.sounding.keys), playing: app.playing, busy: app.recording != nil, mark: app.pasteAt,
                ghosts: app.ghosts ? app.ghostNotes : [], controls: app.part?.controls ?? [], under: app.underNotes,
                place: "\(app.trackID ?? "")\(app.sectionID ?? "")\(app.onlyKeyNotes)\(app.recording == nil)",
                home: Library.preset(app.track?.sound?.preset ?? "").center, moves: app.moves, before: app.barsBefore, lead: app.leadIn)
        )
        .overlay { if notes.isEmpty, live.isEmpty, app.recording == nil { empty.padding(.leading, KeyNames.width) } }
        .background(Look.well).clipShape(RoundedRectangle(cornerRadius: 7))
    }
    /// The whole keyboard, always: rows must never move under the pointer.
    private func rows(_ notes: [GridNote]) -> [Int] {
        let used = Set(notes.map(\.pitch))
        let key = app.keyHere
        let all = key.scale == .chromatic || !app.onlyKeyNotes
        return (21...108).reversed().filter { all || key.contains($0) || used.contains($0) }
    }
    /// Below the middle and out of the way: the first note is written right here, so nothing but the two buttons may catch a click.
    private var empty: some View {
        VStack {
            Spacer()
            HStack(spacing: 10) {
                Text("Double-click to add a note").foregroundStyle(.secondary).allowsHitTesting(false)
                Button {
                    app.record()
                } label: {
                    Label("Record", systemImage: "record.circle.fill")
                }.tint(.red).help(Shortcuts.help("Record what you play", "Record", "⌘R"))
                Button("Musical Typing", systemImage: "keyboard") { app.keysOpen = true }.help(
                    Shortcuts.help("Play with the letters on your keyboard", "Keyboard", "⌘K"))
            }.buttonStyle(.bordered).padding(.bottom, VelocityLane.height + 12)
        }
    }
}

struct Span: Equatable { var start: Double, length: Double }
/// Everything the grid needs to draw itself.
struct GridState: Equatable {
    var notes: [GridNote] = [], spans: [NoteKey: Span] = [:], rows: [Int] = [], live: [GridNote] = [], picked: Set<NoteKey> = [],
        key = Key(0, .major), chords: [ChordEvent] = []
    var length = 16.0, bar = 4.0, unit = 1.0, snap = 0.25, hue = 0, lane: ID?, sounding: Set<Int> = [], playing = false, busy = false,
        mark: Double?
    /// What the other channels play, for writing around them.
    var ghosts: [GridNote] = []
    /// Wheels and pedal, and which of them is shown below the notes; nil is velocity.
    var controls: [ControlLane] = [], under: ControlLane.Kind?
    /// Changes when a different set of notes is shown, so the view can bring them into sight.
    var place = "", home = 60, moves = 0
    /// Bars before the region, for the ruler.
    var before = 0
    /// How far past a bar line the region begins, in beats.
    var lead = 0.0
}

struct GridSurface: NSViewRepresentable {
    var app: AppModel, state: GridState
    func makeNSView(context: Context) -> GridHost {
        let v = GridHost(app: app)
        v.start(state)
        return v
    }
    func updateNSView(_ v: GridHost, context: Context) { v.show(state) }
}

/// Key names on the left, the notes in a scroll view beside them.
final class GridHost: NSView {
    let canvas: NoteCanvas, scroll = GridScroll(), names: KeyNames, velocities: VelocityLane, ruler: TimeRuler
    /// `mid` is the row in the middle, remembered while you scroll. During a resize the view's own numbers can't be trusted.
    private var size = NSSize.zero, settled = false, mid: CGFloat?, inside = false, laying = false
    init(app: AppModel) {
        canvas = NoteCanvas(app: app)
        names = KeyNames(canvas: canvas)
        velocities = VelocityLane(canvas)
        ruler = TimeRuler(app: app, scroll)
        super.init(frame: .zero)
        ruler.side = KeyNames.width
        ruler.beatW = { [weak canvas] in canvas?.beatW ?? 20 }
        canvas.ruler = ruler
        addSubview(ruler)
        scroll.documentView = canvas
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.usesPredominantAxisScrolling = true
        scroll.horizontalScrollElasticity = .automatic
        scroll.verticalScrollElasticity = .allowed
        scroll.automaticallyAdjustsContentInsets = false
        scroll.canvas = canvas
        canvas.names = names
        names.scroll = scroll
        addSubview(scroll)
        addSubview(names)
        addSubview(velocities)
        app.grid = canvas
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.names.needsDisplay = true
                self.velocities.needsDisplay = true
                self.ruler.needsDisplay = true
                if self.settled, !self.laying { self.remember() }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    /// What's shown from the first moment on. The ruler has to know it too, or it counts to bar 4 in every pattern.
    func start(_ s: GridState) {
        canvas.state = s
        ruler.bar = s.bar
        ruler.unit = s.unit
        ruler.length = s.length
        ruler.before = AppModel.shared?.barsBefore ?? 0
        ruler.lead = s.lead
    }
    func show(_ s: GridState) {
        let old = canvas.state
        guard s != old else { return }
        canvas.app?.grid = canvas
        canvas.state = s
        ruler.bar = s.bar
        ruler.unit = s.unit
        ruler.length = s.length
        ruler.before = AppModel.shared?.barsBefore ?? 0
        ruler.lead = s.lead
        if s.length != old.length || s.rows != old.rows { canvas.resize() }
        if s.place != old.place {
            canvas.center()
            remember()
        }
        canvas.needsDisplay = true
        names.needsDisplay = true
        velocities.needsDisplay = true
        ruler.needsDisplay = true
        canvas.runHead()
    }
    private func remember() {
        let v = scroll.contentView.bounds
        guard v.height > 20 else { return }
        mid = v.midY / canvas.rowH
        inside = canvas.notesNearlyInView
    }
    override func layout() {
        laying = true
        defer {
            laying = false
            if settled { remember() }
        }
        super.layout()
        let w = KeyNames.width
        let lane = bounds.height > 190 ? VelocityLane.height : 0
        let top = TimeRuler.height
        let h = max(0, bounds.height - lane - top)
        ruler.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
        names.frame = NSRect(x: 0, y: top, width: w, height: h)
        scroll.frame = NSRect(x: w, y: top, width: max(0, bounds.width - w), height: h)
        velocities.frame = NSRect(x: 0, y: top + h, width: bounds.width, height: lane)
        velocities.isHidden = lane == 0
        guard bounds.width > w + 20, bounds.height > 20, size != bounds.size else { return }
        // Whatever is in the middle stays in the middle when the space changes, and notes that were all in sight stay in sight.
        let taller = size.height != bounds.height
        size = bounds.size
        if settled, taller, inside { canvas.fitRows() }
        canvas.resize()
        if settled, let mid {
            canvas.scrollTo(y: mid * canvas.rowH - scroll.contentView.bounds.height / 2)
            if inside, !canvas.notesInView { canvas.centerRows() }
        } else {
            settled = true
            if !canvas.comeBack() { canvas.center() }
        }
        names.needsDisplay = true
    }
}
/// How hard each note is played, or what wheels and pedal do. Drag across to draw.
final class VelocityLane: NSView {
    static let height: CGFloat = 54
    let canvas: NoteCanvas
    private var base: [GridNote] = [], serial = 0, last: CGPoint?
    init(_ c: NoteCanvas) {
        canvas = c
        super.init(frame: .zero)
        clipsToBounds = true
        toolTip = "Drag to draw. Click the name to switch between velocity, pitch bend, modulation and sustain."
    }
    // Drawing a wheel or the pedal.
    private var lane: ControlLane?, drawn: [AutomationPoint] = [], from: AutomationPoint?, press = 1.0
    private func beat(_ x: CGFloat) -> Double { min(canvas.state.length, max(0, Double((x - shift) / canvas.beatW))) }
    private func height(_ v: Double) -> CGFloat { bounds.height - 4 - CGFloat(v) * (bounds.height - 8) }
    private func value(_ y: CGFloat, _ k: ControlLane.Kind) -> Double {
        let v = min(1, max(0, Double((bounds.height - 4 - y) / (bounds.height - 8))))
        // The pitch wheel falls into its middle, as a real one does.
        return k == .bend && abs(v - 0.5) < 0.06 ? 0.5 : v
    }
    private var choices: NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ k: ControlLane.Kind?) {
            let i = NSMenuItem(title: t, action: #selector(pick(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = k?.rawValue
            i.state = canvas.state.under == k ? .on : .off
            m.addItem(i)
        }
        add("Velocity", nil)
        for k in ControlLane.Kind.allCases { add(k.title, k) }
        if let k = canvas.state.under, canvas.state.controls.contains(where: { $0.kind == k }) {
            m.addItem(.separator())
            let i = NSMenuItem(title: "Clear \(k.title)", action: #selector(clear), keyEquivalent: "")
            i.target = self
            m.addItem(i)
        }
        return m
    }
    @objc private func pick(_ i: NSMenuItem) {
        canvas.app?.underNotes = (i.representedObject as? String).flatMap(ControlLane.Kind.init)
        needsDisplay = true
    }
    @objc private func clear() {
        guard let k = canvas.state.under else { return }
        canvas.app?.setControl(ControlLane(k), label: "Clear \(k.title)")
    }
    override func menu(for e: NSEvent) -> NSMenu? { choices }
    private func drawLane(_ k: ControlLane.Kind) {
        let s = canvas.state
        let l = s.controls.first { $0.kind == k } ?? ControlLane(k)
        let tint = canvas.tint
        if k == .bend {
            NSColor.separatorColor.setFill()
            NSRect(x: KeyNames.width, y: height(0.5), width: bounds.width, height: 1).fill(using: .sourceOver)
        }
        guard !l.points.isEmpty else {
            let t = k == .sustain ? "Drag to press the pedal" : "Drag to draw \(k.title.lowercased())"
            NSAttributedString(
                string: t, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor]
            ).draw(at: NSPoint(x: KeyNames.width + 10, y: k == .bend ? 8 : bounds.height / 2 - 8))
            return
        }
        let path = NSBezierPath()
        let left = max(KeyNames.width, shift)
        let right = min(bounds.width, shift + CGFloat(s.length) * canvas.beatW)
        guard right > left else { return }
        let zero = height(k.rest)
        path.move(to: NSPoint(x: left, y: zero))
        var last: CGFloat?
        for x in stride(from: left, through: right, by: 1) {
            let v = l.value(at: Double((x - shift) / canvas.beatW))
            let y = height(k == .sustain ? (v > 0.5 ? 1 : 0) : v)
            if k == .sustain, let last, last != y { path.line(to: NSPoint(x: x, y: last)) }
            path.line(to: NSPoint(x: x, y: y))
            last = y
        }
        let line = path.copy() as! NSBezierPath
        path.line(to: NSPoint(x: right, y: zero))
        path.close()
        tint.withAlphaComponent(0.3).setFill()
        path.fill()
        tint.setStroke()
        line.lineWidth = 1.5
        line.stroke()
    }
    private func drag(_ k: ControlLane.Kind, _ p: CGPoint, straight: Bool) {
        guard let a = canvas.app, let lane, let from else { return }
        var l = lane
        if k == .sustain {
            let g = max(a.snap, 1.0 / 24)
            let x = [from.beat, beat(p.x)].sorted()
            let lo = (x[0] / g + 0.001).rounded(.down) * g
            let hi = max(lo + g, (x[1] / g - 0.001).rounded(.up) * g)
            l.write([AutomationPoint(lo, press, hold: true)], from: lo, to: min(canvas.state.length, hi) - 0.003)
            for i in l.points.indices { l.points[i].hold = true }
        } else {
            let q = AutomationPoint(beat(p.x), value(p.y, k))
            if straight {
                drawn = [from, q]
            } else {
                // Going back over it draws it again.
                let old = drawn.last ?? from
                let r = min(old.beat, q.beat)...max(old.beat, q.beat)
                drawn.removeAll { r.contains($0.beat) && $0.beat != old.beat }
                if let i = drawn.firstIndex(where: { abs($0.beat - q.beat) < 1.0 / 48 }) { drawn.remove(at: i) }
                drawn.append(q)
            }
            let s = drawn.sorted { $0.beat < $1.beat }
            l.write(s, from: s[0].beat, to: s[s.count - 1].beat)
            // The last one drawn is where the next piece goes on from.
            if !straight, let i = drawn.firstIndex(of: q) { drawn.append(drawn.remove(at: i)) }
        }
        a.setControl(l, key: "gridlane\(serial)")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private var shift: CGFloat { KeyNames.width - (canvas.enclosingScrollView?.contentView.bounds.minX ?? 0) }
    private func x(_ n: GridNote) -> CGFloat { (canvas.state.spans[NoteKey(n)]?.start ?? n.time) * canvas.beatW + shift }
    override func scrollWheel(with e: NSEvent) { canvas.enclosingScrollView?.scrollWheel(with: e) }
    override func draw(_ r: NSRect) {
        NSColor.windowBackgroundColor.withAlphaComponent(0.6).setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill(using: .sourceOver)
        let s = canvas.state
        let tint = canvas.tint
        let h = bounds.height - 8
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: KeyNames.width, y: 0, width: bounds.width, height: bounds.height).clip()
        if let k = s.under { drawLane(k) }
        for n in s.under == nil ? s.notes : [] {
            var p = x(n)
            let on = s.picked.contains(NoteKey(n))
            let t = h * n.velocity
            guard p > KeyNames.width - 8, p < bounds.width + 8 else { continue }
            // The first one would lose half its head to the edge.
            if abs(p - KeyNames.width) < 2 { p = KeyNames.width + 2 }
            (on ? NSColor.controlAccentColor : tint).withAlphaComponent(on || s.picked.isEmpty ? 0.95 : 0.4).setFill()
            NSRect(x: p, y: bounds.height - t - 2, width: 3, height: t).fill(using: .sourceOver)
            NSBezierPath(ovalIn: NSRect(x: p - 2, y: bounds.height - t - 5, width: 7, height: 7)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = NSMutableAttributedString(
            string: s.under == .mod ? "Mod" : s.under == .bend ? "Bend" : s.under == .sustain ? "Sustain" : "Velocity",
            attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor])
        name.draw(at: NSPoint(x: 4, y: 6))
        if let i = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?.withSymbolConfiguration(
            .init(pointSize: 7, weight: .semibold).applying(.init(paletteColors: [.secondaryLabelColor])))
        {
            i.draw(
                in: NSRect(
                    x: 5 + name.size().width, y: 6 + (name.size().height - i.size.height) / 2, width: i.size.width, height: i.size.height),
                from: .zero, operation: .sourceOver, fraction: 1,
                respectFlipped: true, hints: nil)
        }
    }
    override func mouseDown(with e: NSEvent) {
        guard let a = canvas.app, !canvas.state.busy else { return }
        a.surface = canvas
        let p = convert(e.locationInWindow, from: nil)
        if p.x < KeyNames.width {
            choices.popUp(positioning: nil, at: NSPoint(x: 4, y: 20), in: self)
            return
        }
        serial += 1
        if let k = canvas.state.under {
            lane = canvas.state.controls.first { $0.kind == k } ?? ControlLane(k)
            from = AutomationPoint(beat(p.x), value(p.y, k))
            drawn = [from!]
            press = lane!.value(at: from!.beat) > 0.5 ? 0 : 1
            // A double click lets the wheel go for good.
            if e.clickCount == 2, k != .sustain {
                lane = nil
                a.setControl(ControlLane(k), label: "Clear \(k.title)")
                return
            }
            drag(k, p, straight: false)
            return
        }
        base = a.solidNotes
        last = nil
        mouseDragged(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        if let k = canvas.state.under {
            drag(k, convert(e.locationInWindow, from: nil), straight: e.modifierFlags.contains(.shift))
            return
        }
        guard let a = canvas.app, !base.isEmpty else { return }
        let p = convert(e.locationInWindow, from: nil)
        let v = min(1, max(0.05, (bounds.height - 4 - p.y) / (bounds.height - 8)))
        let q = last ?? p
        let lo = min(p.x, q.x) - 6
        let hi = max(p.x, q.x) + 6
        last = p
        let under = base.indices.filter {
            let c = x(base[$0])
            return c >= lo && c <= hi
        }
        guard !under.isEmpty || together?.isEmpty == false else { return }
        let chosen = under.filter { a.picked.contains(NoteKey(base[$0])) }
        // One stick of several selected notes takes the others along, by as much as itself.
        if together == nil { together = chosen.count == 1 && a.picked.count > 1 ? base : [] }
        if let all = together, !all.isEmpty, let i = grabbed ?? chosen.first {
            grabbed = i
            let by = v - all[i].velocity
            for k in all.indices where a.picked.contains(NoteKey(all[k])) { base[k].velocity = min(1, max(0.05, all[k].velocity + by)) }
            a.setNotes(base, key: "gridvelocity\(serial)")
            return
        }
        for i in chosen.isEmpty ? under : chosen {
            let c = x(base[i])
            let k = abs(p.x - q.x) < 1 ? 1 : min(1, max(0, (c - q.x) / (p.x - q.x)))
            let from = min(1, max(0.05, (bounds.height - 4 - q.y) / (bounds.height - 8)))
            base[i].velocity = from + (v - from) * k
        }
        a.setNotes(base, key: "gridvelocity\(serial)")
    }
    /// The notes when one stick of a selection was taken hold of, and which one. Empty when it's drawn across several.
    private var together: [GridNote]?, grabbed: Int?
    override func mouseUp(with e: NSEvent) {
        base = []
        together = nil
        grabbed = nil
        last = nil
        lane = nil
        from = nil
        DispatchQueue.main.async { [weak self] in self?.canvas.app?.moves += 1 }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { canvas.state.under?.title ?? "Note velocities" }
}
final class GridScroll: NSScrollView {
    weak var canvas: NoteCanvas?
    override func scrollWheel(with e: NSEvent) {
        canvas?.lastScroll = e.timestamp
        // With a mouse there is no pinch: hold Option and scroll instead.
        if e.modifierFlags.contains(.option), e.phase == [], e.momentumPhase == [] || e.hasPreciseScrollingDeltas == false {
            canvas?.zoom(
                exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.08)), 1, at: canvas!.convert(e.locationInWindow, from: nil))
            return
        }
        super.scrollWheel(with: e)
        canvas?.pointerMoved()
    }
    override func magnify(with e: NSEvent) { canvas?.magnify(with: e) }
    override func smartMagnify(with e: NSEvent) { canvas?.smartMagnify(with: e) }
}

final class KeyNames: NSView {
    static let width: CGFloat = 54
    let canvas: NoteCanvas
    weak var scroll: NSScrollView?
    private var last: Int?
    init(canvas: NoteCanvas) {
        self.canvas = canvas
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func scrollWheel(with e: NSEvent) { scroll?.scrollWheel(with: e) }
    private var top: CGFloat { scroll?.contentView.bounds.minY ?? 0 }
    override func draw(_ r: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let s = canvas.state
        let h = canvas.rowH
        let tint = canvas.tint
        let now = canvas.pointedRow
        // With every note showing it's a keyboard. Folded to a scale, it's a list of names.
        if s.rows.count == 88 {
            keyboard(s, h, tint, now)
            return
        }
        for (i, p) in s.rows.enumerated() {
            let y = CGFloat(i) * h - top
            if y < -h || y > bounds.height { continue }
            let black = [1, 3, 6, 8, 10].contains(mod(p, 12))
            let root = mod(p - s.key.tonic, 12) == 0
            (s.sounding.contains(p) ? tint : .labelColor.withAlphaComponent((black ? 0.14 : 0.05) + (now == i ? 0.12 : 0))).setFill()
            NSRect(x: 0, y: y, width: Self.width - 2, height: h - 1).fill()
            let t = NSAttributedString(
                string: noteName(p, flats: s.key.prefersFlats),
                attributes: [
                    .font: NSFont.systemFont(ofSize: min(13, max(10, h * 0.55)), weight: root ? .bold : .medium),
                    .foregroundColor: root ? NSColor.controlAccentColor : .labelColor.withAlphaComponent(0.8),
                ])
            let z = t.size()
            t.draw(at: NSPoint(x: (Self.width - z.width) / 2, y: y + (h - z.height) / 2))
        }
    }
    private func keyboard(_ s: GridState, _ h: CGFloat, _ tint: NSColor, _ now: Int?) {
        let w = Self.width - 2
        let black = w * 0.6
        func y(_ i: Int) -> CGFloat { CGFloat(i) * h - top }
        func dark(_ p: Int) -> Bool { [1, 3, 6, 8, 10].contains(mod(p, 12)) }
        func seen(_ i: Int) -> Bool { y(i) > -h * 2 && y(i) < bounds.height + h }
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: w, height: bounds.height).fill()
        for (i, p) in s.rows.enumerated() where seen(i) && !dark(p) {
            // White keys reach under the black ones beside them.
            let a = dark(p + 1) ? y(i) - h / 2 : y(i)
            let b = dark(p - 1) ? y(i) + h * 1.5 : y(i) + h
            let r = NSRect(x: 0, y: a, width: w, height: b - a)
            if s.sounding.contains(p) {
                tint.setFill()
                r.fill()
            } else if now == i {
                NSColor.black.withAlphaComponent(0.1).setFill()
                r.fill(using: .sourceOver)
            }
            NSColor.black.withAlphaComponent(0.2).setFill()
            NSRect(x: 0, y: b - 0.5, width: w, height: 0.5).fill(using: .sourceOver)
        }
        for (i, p) in s.rows.enumerated() where seen(i) {
            let c = mod(p, 12) == 0
            let on = now == i || s.sounding.contains(p)
            if dark(p) {
                (s.sounding.contains(p) ? tint : NSColor(white: now == i ? 0.35 : 0.13, alpha: 1)).setFill()
                NSBezierPath(roundedRect: NSRect(x: -3, y: y(i) + 0.5, width: black + 3, height: h - 1), xRadius: 2, yRadius: 2).fill()
            }
            guard c || on || h >= 17 && !dark(p) else { continue }
            let t = NSAttributedString(
                string: noteName(p, flats: s.key.prefersFlats),
                attributes: [
                    .font: NSFont.systemFont(ofSize: min(11, max(10, h * 0.5)), weight: c ? .bold : .regular),
                    .foregroundColor: dark(p) ? NSColor.white : NSColor.black.withAlphaComponent(c || on ? 0.85 : 0.4),
                ])
            let z = t.size()
            t.draw(at: NSPoint(x: dark(p) ? 4 : w - z.width - 4, y: y(i) + (h - z.height) / 2))
        }
    }
    override func mouseDown(with e: NSEvent) {
        last = nil
        mouseDragged(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        let i = Int((convert(e.locationInWindow, from: nil).y + top) / canvas.rowH)
        if i != last, canvas.state.rows.indices.contains(i) {
            last = i
            canvas.app?.hear([canvas.state.rows[i]])
        }
    }
}

final class NoteCanvas: NSView {
    weak var app: AppModel?
    weak var names: KeyNames?
    weak var ruler: TimeRuler?
    var state = GridState()
    /// Points per beat and per row.
    private(set) var beatW: CGFloat = 20, rowH: CGFloat = 20
    private var zoomX: CGFloat?, zoomY: CGFloat?
    /// The row height at which every note fits, until you zoom yourself.
    private var autoY: CGFloat?
    var lastScroll = 0.0
    private let head = CALayer()
    private var link: CADisplayLink?
    enum Edge { case none, left, right }
    enum Act {
        case idle, ignore, press
        case select(Set<NoteKey>)
        case move
        case trim(Edge)
        case draw(GridNote)
    }
    private var act = Act.idle, from = CGPoint.zero, now = CGPoint.zero, hit: (note: GridNote, edge: Edge)?, base: [GridNote] = [],
        baseSpans: [NoteKey: Span] = [:], moving: Set<NoteKey> = [], serial = 0, wasPicked = false, clicks = 1, step = "", box: NSRect?,
        timer: Timer?
    private(set) var pointer: CGPoint?
    private var erasing = false, erased = 0

    init(app: AppModel) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        wantsLayer = true
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        allowedTouchTypes = [.indirect]
        head.isHidden = true
        head.zPosition = 10
        head.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
        layer?.addSublayer(head)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { false }
    var tint: NSColor { NSColor(Look.hue(state.hue)) }
    private var view: NSSize { enclosingScrollView?.contentView.bounds.size ?? bounds.size }

    // MARK: Size, zoom and scrolling

    private var fitX: CGFloat { max(view.width / max(1, state.length), 84 / state.bar) }
    private var fitY: CGFloat { max(16, view.height / CGFloat(max(1, state.rows.count))) }
    func resize() {
        beatW = min(480, max(fitX, zoomX ?? 0))
        rowH = max(view.height / CGFloat(max(1, state.rows.count)), zoomY ?? autoY ?? fitY)
        setFrameSize(NSSize(width: max(view.width, state.length * beatW), height: max(view.height, CGFloat(state.rows.count) * rowH)))
        needsDisplay = true
        names?.needsDisplay = true
        ruler?.needsDisplay = true
        if !state.playing { tick() }
    }
    func scrollTo(x: CGFloat? = nil, y: CGFloat? = nil) {
        guard let c = enclosingScrollView?.contentView else { return }
        var o = c.bounds.origin
        if let x { o.x = min(max(0, x), max(0, frame.width - view.width)) }
        if let y { o.y = min(max(0, y), max(0, frame.height - view.height)) }
        c.setBoundsOrigin(o)
        enclosingScrollView?.reflectScrolledClipView(c)
        names?.needsDisplay = true
    }
    /// Brings the notes into the middle, with rows as tall as comfortably fits them.
    func center() {
        guard view.height > 20 else { return }
        let ix = Dictionary(uniqueKeysWithValues: state.rows.enumerated().map { ($1, $0) })
        let at = state.notes.compactMap { ix[$0.pitch] }.sorted()
        if zoomY == nil {
            fitRows()
            resize()
        }
        let mid =
            at.isEmpty
            ? state.rows.indices.min { abs(state.rows[$0] - state.home) < abs(state.rows[$1] - state.home) } ?? 0
            : (at.first! + at.last!) / 2
        scrollTo(x: 0, y: (CGFloat(mid) + 0.5) * rowH - view.height / 2)
    }
    /// Rows just tall enough to see all the notes with some room around them. Without notes, the usual size.
    func fitRows() {
        guard zoomY == nil else { return }
        let ix = Dictionary(uniqueKeysWithValues: state.rows.enumerated().map { ($1, $0) })
        let at = state.notes.compactMap { ix[$0.pitch] }
        autoY = at.min().map { min(24, max(10, view.height / CGFloat(at.max()! - $0 + 4))) }
    }
    private var noteRows: ClosedRange<CGFloat>? {
        let r = state.notes.compactMap { n in state.rows.firstIndex(of: n.pitch) }
        return r.min().map { CGFloat($0) * rowH...CGFloat(r.max()! + 1) * rowH }
    }
    var notesInView: Bool {
        guard let r = noteRows else { return false }
        let v = enclosingScrollView?.contentView.bounds ?? visibleRect
        return r.lowerBound >= v.minY - 1 && r.upperBound <= v.maxY + 1
    }
    /// Like that, but a note that's cut off a little at the edge still counts as one people see.
    var notesNearlyInView: Bool {
        guard let r = noteRows else { return false }
        let v = (enclosingScrollView?.contentView.bounds ?? visibleRect).insetBy(dx: 0, dy: -rowH * 0.7)
        return r.lowerBound >= v.minY && r.upperBound <= v.maxY
    }
    /// Scrolls just as far as it takes to see the selected notes, after they were moved out of sight.
    func showPicked() {
        let r = state.notes.filter { state.picked.contains(NoteKey($0)) }.compactMap { n in state.rows.firstIndex(of: n.pitch) }
        guard let a = r.min(), let b = r.max() else { return }
        let v = enclosingScrollView?.contentView.bounds ?? visibleRect
        let lo = CGFloat(a) * rowH
        let hi = CGFloat(b + 1) * rowH
        if lo < v.minY { scrollTo(y: lo - rowH) } else if hi > v.maxY { scrollTo(y: hi + rowH - v.height) }
    }
    func centerRows() { if let r = noteRows { scrollTo(y: (r.lowerBound + r.upperBound) / 2 - view.height / 2) } }
    /// Zooms around a point, which stays under the fingers.
    func zoom(_ kx: CGFloat, _ ky: CGFloat, at p: CGPoint) {
        let o = visibleRect.origin
        let dx = p.x - o.x
        let dy = p.y - o.y
        let b = p.x / beatW
        let r = p.y / rowH
        if kx != 1 { zoomX = min(480, max(fitX, beatW * kx)) }
        if ky != 1 { zoomY = min(48, max(13, rowH * ky)) } else { zoomY = rowH }
        resize()
        scrollTo(x: b * beatW - dx, y: r * rowH - dy)
        pointerMoved()
    }
    func zoomStep(_ k: CGFloat) {
        let v = visibleRect
        zoom(k, 1, at: pointer.flatMap { v.contains($0) ? $0 : nil } ?? CGPoint(x: v.midX, y: v.midY))
    }
    func zoomToFit() {
        zoomX = nil
        zoomY = nil
        autoY = nil
        resize()
        center()
    }
    /// The same notes as last time are shown the way you left them. Rows may have another height by now, so it's the row in the middle that's remembered.
    func comeBack() -> Bool {
        guard let p = app?.places["roll" + state.place] else { return false }
        zoomX = p.zoomX
        zoomY = p.zoomY
        if zoomY == nil { fitRows() }
        resize()
        scrollTo(x: p.at.x, y: p.at.y * rowH - view.height / 2)
        if p.notesInView, !notesInView { centerRows() }
        return true
    }
    override func viewWillMove(toWindow w: NSWindow?) {
        super.viewWillMove(toWindow: w)
        if w == nil, window != nil, let v = enclosingScrollView?.contentView.bounds, v.width > 20 {
            app?.places["roll" + state.place] = AppModel.Place(
                zoomX: zoomX, zoomY: zoomY, at: CGPoint(x: v.minX, y: v.midY / rowH), notesInView: notesNearlyInView)
        }
    }
    private var pinch = (x: true, y: true)
    override func magnify(with e: NSEvent) {
        if e.phase.contains(.began) {
            // The direction of the pinch decides: fingers side by side stretch time, one above the other stretches pitch.
            let t = Array(e.touches(matching: .touching, in: nil))
            pinch = (true, true)
            if t.count >= 2 {
                let w = abs(t[0].normalizedPosition.x - t[1].normalizedPosition.x) * t[0].deviceSize.width
                let h = abs(t[0].normalizedPosition.y - t[1].normalizedPosition.y) * t[0].deviceSize.height
                if w > h * 1.7 { pinch.y = false } else if h > w * 1.7 { pinch.x = false }
            }
        }
        let k = 1 + e.magnification
        guard k > 0.1 else { return }
        zoom(pinch.x ? k : 1, pinch.y ? k : 1, at: convert(e.locationInWindow, from: nil))
    }
    /// Double-tap with two fingers: in on this bar, and back out.
    override func smartMagnify(with e: NSEvent) {
        if zoomX != nil && beatW > fitX * 1.05 {
            zoomToFit()
            return
        }
        let p = convert(e.locationInWindow, from: nil)
        let k = view.width / (state.bar * min(2, max(1, state.length / state.bar / 2))) / beatW
        zoom(max(1.5, k), max(1, 28 / rowH), at: p)
    }

    // MARK: Finding things

    private func rect(_ n: GridNote) -> NSRect? {
        guard let i = state.rows.firstIndex(of: n.pitch) else { return nil }
        let q = state.spans[NoteKey(n)] ?? Span(start: n.time, length: n.length ?? 0.25)
        return NSRect(
            x: q.start * beatW, y: CGFloat(i) * rowH + 1, width: max(6, min(q.length, state.length - q.start) * beatW - 1.5),
            height: rowH - 2.5)
    }
    /// The note under a point, forgiving at the sides, and which end of it.
    func find(_ p: CGPoint) -> (note: GridNote, edge: Edge)? {
        let i = Int(p.y / rowH)
        guard p.y >= 0, state.rows.indices.contains(i) else { return nil }
        let pitch = state.rows[i]
        let near = state.notes.filter { $0.pitch == pitch }.compactMap { n in rect(n).map { (n, $0) } }
        if let (n, r) = near.last(where: { p.x >= $0.1.minX && p.x <= $0.1.maxX }) {
            if r.width > 16, p.x > r.maxX - min(10, r.width * 0.3) { return (n, .right) }
            if r.width > 30, p.x < r.minX + min(8, r.width * 0.2) { return (n, .left) }
            return (n, .none)
        }
        guard let (n, r) = near.min(by: { gap(p.x, $0.1) < gap(p.x, $1.1) }), gap(p.x, r) <= 6 else { return nil }
        return (n, p.x > r.maxX ? .right : .none)
    }
    private func gap(_ x: CGFloat, _ r: NSRect) -> CGFloat { max(r.minX - x, x - r.maxX, 0) }
    var pointedRow: Int? { pointer.map { Int($0.y / rowH) } }
    private func beat(_ x: CGFloat) -> Double {
        // The first line before a region that begins off the grid lies outside it.
        max(0, (((Double(x / beatW) + state.lead) / state.snap + 0.001).rounded(.down) * state.snap) - state.lead)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        )
    }
    override func mouseMoved(with e: NSEvent) { point(convert(e.locationInWindow, from: nil)) }
    override func mouseExited(with e: NSEvent) {
        pointer = nil
        NSCursor.arrow.set()
        needsDisplay = true
        names?.needsDisplay = true
    }
    override func cursorUpdate(with e: NSEvent) { cursor() }
    func pointerMoved() {
        guard pointer != nil, let w = window else { return }
        point(convert(w.mouseLocationOutsideOfEventStream, from: nil))
    }
    private func point(_ p: CGPoint) {
        pointer = p
        cursor()
        if erasing { sweep() }
        needsDisplay = true
        names?.needsDisplay = true
    }
    private func cursor() {
        guard !state.busy, let p = pointer, let f = find(p) else {
            NSCursor.arrow.set()
            return
        }
        if f.edge != .none {
            NSCursor.resizeLeftRight.set()
        } else if NSEvent.modifierFlags.contains(.option) {
            NSCursor.dragCopy.set()
        } else {
            NSCursor.arrow.set()
        }
    }
    private func tap() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        app?.surface = self
        guard let app, !state.busy, !app.swallows(start: true) else {
            act = .ignore
            return
        }
        from = convert(e.locationInWindow, from: nil)
        now = from
        pointer = from
        clicks = e.clickCount
        serial += 1
        step = ""
        base = app.solidNotes
        baseSpans = app.spans(base)
        hit = find(from)
        let more = !e.modifierFlags.intersection([.shift, .command]).isEmpty
        if let h = hit {
            let k = NoteKey(h.note)
            wasPicked = app.picked.contains(k)
            if more { app.picked.formSymmetricDifference([k]) } else if !wasPicked { app.picked = [k] }
            moving = app.picked
            act = .press
            app.hear([h.note.pitch], h.note.velocity)
        } else if clicks % 2 == 0, !more {
            let i = Int(from.y / rowH)
            let t = beat(from.x)
            guard state.rows.indices.contains(i), t < state.length - 0.01 else {
                act = .ignore
                return
            }
            let n = GridNote(
                lane: app.lane?.id ?? newID(), time: t, pitch: state.rows[i], length: min(state.length - t, app.newLength), exact: true)
            act = .draw(n)
            tap()
            app.hear(app.stamped(n).map(\.pitch))
            put(n)
        } else {
            act = .select(more ? app.picked : [])
            if !more {
                app.picked = []
                app.pasteAt = beat(from.x)
            }
        }
        needsDisplay = true
    }
    private func put(_ n: GridNote) {
        guard let app else { return }
        let new = app.stamped(n)
        let k = Set(new.map(NoteKey.init))
        app.setNotes(base.filter { !k.contains(NoteKey($0)) } + new, select: new, key: "grid\(serial)")
    }
    override func mouseDragged(with e: NSEvent) {
        spot = e.locationInWindow
        drag(convert(spot, from: nil), e.modifierFlags)
        // Keep scrolling while the pointer rests at an edge.
        if timer == nil, case .idle = act {
        } else if timer == nil {
            let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.creep() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
    private func creep() {
        if case .ignore = act { return }
        guard box != nil || step != "" else { return }
        let v = visibleRect
        let p = convert(spot, from: nil)
        let m: CGFloat = 8
        let dx = p.x < v.minX + m ? p.x - v.minX - m : p.x > v.maxX - m ? p.x - v.maxX + m : 0
        let dy = p.y < v.minY + m ? p.y - v.minY - m : p.y > v.maxY - m ? p.y - v.maxY + m : 0
        guard dx != 0 || dy != 0 else { return }
        let o = v.origin
        scrollTo(x: o.x + max(-9, min(9, dx * 0.15)), y: o.y + max(-6, min(6, dy * 0.12)))
        if visibleRect.origin != o { drag(convert(spot, from: nil), NSEvent.modifierFlags) }
    }
    private func drag(_ p: CGPoint, _ flags: NSEvent.ModifierFlags) {
        guard let app else { return }
        now = p
        pointer = p
        var dx = p.x - from.x
        var dy = p.y - from.y
        let snap = flags.contains(.command) ? 1.0 / 96 : state.snap
        switch act {
        case .idle, .ignore: return
        case .select(let kept):
            guard box != nil || hypot(dx, dy) > 4 else { return }
            let b = NSRect(x: min(from.x, p.x), y: min(from.y, p.y), width: max(1, abs(dx)), height: max(1, abs(dy)))
            box = b
            app.pasteAt = nil
            let got = kept.union(state.notes.filter { rect($0)?.intersects(b) == true }.map(NoteKey.init))
            if got != app.picked {
                if got.count > app.picked.count { tap() }
                app.picked = got
            }
            needsDisplay = true
        case .press:
            guard let h = hit, hypot(dx, dy) > 4 else { return }
            clicks = 1
            if !moving.contains(NoteKey(h.note)) { moving.insert(NoteKey(h.note)) }
            act = h.edge == .none ? .move : .trim(h.edge)
            step = "0"
            drag(p, flags)
        case .move:
            guard let h = hit else { return }
            if flags.contains(.shift) { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
            let mine = base.filter { moving.contains(NoteKey($0)) }
            let lo = mine.map(\.time).min() ?? 0
            let hi = mine.map(\.time).max() ?? 0
            // Sideways drags shouldn't slip onto the next row, so a row takes more than half its height.
            var dt = abs(dx) < 5 ? 0 : (dx / beatW / snap).rounded() * snap
            let dr = dy > 0 ? (dy / rowH + 0.35).rounded(.down) : (dy / rowH - 0.35).rounded(.up)
            dt = max(-lo, min(dt, max(0, ((state.length - 0.01 - hi) / snap).rounded(.down) * snap)))
            let ix = mine.compactMap { state.rows.firstIndex(of: $0.pitch) }
            let di = max(-(ix.min() ?? 0), min(Int(dr), state.rows.count - 1 - (ix.max() ?? 0)))
            let copy = flags.contains(.option)
            (copy ? NSCursor.dragCopy : .closedHand).set()
            guard again("\(dt) \(di) \(copy)") else { return }
            let new = mine.map { n -> GridNote in
                var n = app.moved(n, by: dt, baseSpans[NoteKey(n)])
                if di != 0, let i = state.rows.firstIndex(of: n.pitch) { n.pitch = state.rows[i + di] }
                return n
            }
            let keys = Set(new.map(NoteKey.init))
            app.setNotes(
                (copy ? base : base.filter { !moving.contains(NoteKey($0)) }).filter { !keys.contains(NoteKey($0)) } + new, select: new,
                key: "grid\(serial)")
            if di != heard, let i = state.rows.firstIndex(of: h.note.pitch) {
                heard = di
                app.hear([state.rows[max(0, min(state.rows.count - 1, i + di))]], h.note.velocity)
            }
        case .trim(let edge):
            guard let h = hit, let a = base.first(where: { NoteKey($0) == NoteKey(h.note) }), let l = a.length else { return }
            NSCursor.resizeLeftRight.set()
            let least = min(snap, 0.125)
            func mark(_ t: Double) -> Double { ((t + state.lead) / snap).rounded() * snap - state.lead }
            let d = edge == .right ? mark(a.time + l + dx / beatW) - a.time - l : mark(a.time + dx / beatW) - a.time
            guard again(String(format: "%.4f", d)) else { return }
            var new: [GridNote] = []
            let all = base.map { n -> GridNote in
                guard moving.contains(NoteKey(n)), let l = n.length else { return n }
                var n = n
                if edge == .right {
                    n.length = min(state.length - n.time, max(least, l + d))
                } else {
                    let s = max(0, min(n.time + l - least, n.time + d))
                    let end = n.time + l
                    n = app.moved(n, by: s - n.time, baseSpans[NoteKey(n)])
                    n.length = end - s
                }
                new.append(n)
                return n
            }
            app.setNotes(all, select: new, key: "grid\(serial)")
            if let x = new.first(where: { $0.pitch == a.pitch })?.length { app.newLength = x }
        case .draw(var n):
            guard dx > 4 || step != "" else { return }
            let end = ((Double(p.x / beatW) + state.lead) / snap).rounded(.up) * snap - state.lead
            let l = min(state.length - n.time, max(snap, end - n.time))
            guard again("\(l)") else { return }
            n.length = l
            act = .draw(n)
            app.newLength = l
            put(n)
        }
    }
    private var heard = 0, spot = CGPoint.zero
    /// True when a drag has reached a new position on the grid. Each one is felt on the trackpad.
    private func again(_ s: String) -> Bool {
        if s == step { return false }
        if step != "0" && step != "" { tap() }
        step = s
        return true
    }
    override func mouseUp(with e: NSEvent) {
        timer?.invalidate()
        timer = nil
        if step != "" { DispatchQueue.main.async { [weak self] in self?.app?.moves += 1 } }  // the playlist's little picture waited for the drag to end
        defer {
            act = .idle
            box = nil
            hit = nil
            base = []
            heard = 0
            needsDisplay = true
            cursor()
        }
        guard let app, case .press = act, let h = hit else { return }
        if clicks % 2 == 0, e.modifierFlags.intersection([.shift, .command]).isEmpty {
            remove([NoteKey(h.note)], "grid\(serial)")
            return
        }
        if wasPicked, e.modifierFlags.intersection([.shift, .command]).isEmpty { app.picked = [NoteKey(h.note)] }
    }
    private func remove(_ k: Set<NoteKey>, _ key: String) {
        guard let app else { return }
        app.setNotes(app.solidNotes.filter { !k.contains(NoteKey($0)) }, select: [], key: key)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    // MARK: Delete under the pointer

    /// Delete with nothing selected takes the note under the pointer. Hold it and sweep to clear more.
    func beginErase() -> Bool {
        guard !state.busy, let p = pointer, visibleRect.contains(p) else { return false }
        if !erasing {
            erasing = true
            erased += 1
        }
        sweep()
        return true
    }
    func endErase() { erasing = false }
    private func sweep() { if let p = pointer, let f = find(p) { remove([NoteKey(f.note)], "erase\(erased)") } }

    // MARK: Menu

    override func menu(for e: NSEvent) -> NSMenu? {
        guard let app, !state.busy else { return nil }
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        let m = NSMenu()
        pointer = p
        func add(
            _ t: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, to menu: NSMenu? = nil, on: Bool = true,
            _ f: @escaping () -> Void
        ) {
            let i = Item(t, f)
            i.keyEquivalent = key
            i.keyEquivalentModifierMask = mods
            i.isEnabled = on
            (menu ?? m).addItem(i)
        }
        m.autoenablesItems = false
        if let h = find(p) {
            if !app.picked.contains(NoteKey(h.note)) { app.picked = [NoteKey(h.note)] }
            add("Cut", "x") { app.cutPicked() }
            add("Copy", "c") { app.copyPicked() }
            add("Duplicate", "d") { app.duplicatePicked() }
            add("Quantize", "u") { app.quantize() }
            add("Words\u{2026}") { app.typeWords() }
            m.addItem(.separator())
            let l = NSMenu()
            l.autoenablesItems = false
            for (t, b) in [("1/16 Note", 0.25), ("1/8 Note", 0.5), ("1/4 Note", 1), ("1/2 Note", 2), ("Whole Bar", state.bar)] {
                add(t, to: l) {
                    app.changePicked { $0.length = b }
                    app.newLength = b
                }
            }
            let li = NSMenuItem(title: "Length", action: nil, keyEquivalent: "")
            li.submenu = l
            m.addItem(li)
            let s = NSMenu()
            s.autoenablesItems = false
            for (t, v) in [("Soft (45)", 0.35), ("Medium (76)", 0.6), ("Strong (102)", 0.8), ("Full (127)", 1)] {
                add(t, to: s) { app.changePicked { $0.velocity = v } }
            }
            let si = NSMenuItem(title: "Velocity", action: nil, keyEquivalent: "")
            si.submenu = s
            m.addItem(si)
            let c = NSMenu()
            c.autoenablesItems = false
            for (i, g) in Action.notes(app).dropFirst().enumerated() {
                if i > 0 { c.addItem(.separator()) }
                for a in g { add(a.title, to: c, on: a.on, a.run) }
            }
            let ci = NSMenuItem(title: "Change Notes", action: nil, keyEquivalent: "")
            ci.submenu = c
            m.addItem(ci)
            add(app.pickedNotes.contains { !$0.muted } ? "Mute" : "Unmute", "m", .control) { app.muteNotes() }
        } else {
            let i = Int(p.y / rowH)
            let t = beat(p.x)
            app.pasteAt = t
            if state.rows.indices.contains(i) {
                let pitch = state.rows[i]
                add("Add \(noteName(pitch, flats: state.key.prefersFlats)) Here") { app.addNote(at: t, pitch) }
            }
            add("Paste", "v", on: app.canPaste) { app.pasteNotes() }
            m.addItem(.separator())
            add("Zoom to Fit", "0") { [weak self] in self?.zoomToFit() }
        }
        m.addItem(.separator())
        add("Select All", "a", on: !state.notes.isEmpty) { app.pickAll() }
        m.addItem(.separator())
        if app.usesClaude {
            add("Ask Claude About This…") {
                let n = app.pickedNotes.count
                app.assistant.point(
                    at: n > 0
                        ? "\(n) selected note\(n == 1 ? "" : "s") in \(app.track?.name ?? "")"
                        : "\(app.track?.name ?? "") in \(app.section?.name ?? "")")
            }
        }
        if find(p) != nil {
            m.addItem(.separator())
            add("Delete", "\u{8}", []) { app.deletePicked() }
        }
        needsDisplay = true
        return m
    }
    private final class Item: NSMenuItem {
        let f: () -> Void
        init(_ t: String, _ f: @escaping () -> Void) {
            self.f = f
            super.init(title: t, action: #selector(go), keyEquivalent: "")
            target = self
        }
        required init(coder: NSCoder) { fatalError() }
        @objc func go() { f() }
    }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        let s = state
        let r0 = max(0, Int(dirty.minY / rowH))
        let r1 = min(s.rows.count - 1, Int(dirty.maxY / rowH))
        guard r0 <= r1 else { return }
        let ink = NSColor.labelColor
        let tint = tint
        let width = s.length * beatW
        for i in r0...r1 {
            let p = s.rows[i]
            ink.withAlphaComponent(
                (s.key.contains(p) ? mod(p - s.key.tonic, 12) == 0 ? 0.0 : 0.02 : 0.075) + (pointedRow == i && !s.busy ? 0.035 : 0)
            ).setFill()
            NSRect(x: dirty.minX, y: CGFloat(i) * rowH, width: min(dirty.width, width - dirty.minX), height: rowH - 1).fill(
                using: .sourceOver)
        }
        ink.withAlphaComponent(0.16).setFill()
        for i in r0...r1 where mod(s.rows[i], 12) == 0 {
            NSRect(x: dirty.minX, y: CGFloat(i + 1) * rowH - 1, width: min(dirty.width, width - dirty.minX), height: 1).fill(
                using: .sourceOver)
        }
        // Rows belonging to the chord of the moment glow faintly: safe notes, visible at a glance.
        tint.withAlphaComponent(0.085).setFill()
        for (k, e) in s.chords.enumerated() {
            let end = k + 1 < s.chords.count ? s.chords[k + 1].beat : s.length
            let pcs = e.chord.pitchClasses
            for i in r0...r1 where pcs.contains(mod(s.rows[i], 12)) {
                NSRect(x: e.beat * beatW, y: CGFloat(i) * rowH, width: (end - e.beat) * beatW, height: rowH - 1).fill(using: .sourceOver)
            }
        }
        // Lines get finer as you zoom in.
        let third = abs(s.snap - 1.0 / 3) < 0.01
        let fine: Double =
            ([1, third ? 1.0 / 3 : 0.5, third ? 1.0 / 3 : 0.25, 0.125] as [Double]).last {
                $0 * Double(beatW) >= 11 && $0 >= min(0.25, s.snap) - 0.001
            } ?? 1
        var k = Int(((Double(dirty.minX / beatW) + s.lead) / fine).rounded(.down))
        let last = Int((min(Double(dirty.maxX / beatW), s.length) + s.lead) / fine) + 1
        while k <= last {
            let g = Double(k) * fine
            let bar = abs((g / s.bar) - (g / s.bar).rounded()) < 0.001
            let one = abs(g / s.unit - (g / s.unit).rounded()) < 0.001
            let x = g - s.lead
            if x > -0.001, x <= s.length {
                ink.withAlphaComponent(bar ? 0.3 : one ? 0.13 : 0.055).setFill()
                NSRect(x: x * beatW, y: dirty.minY, width: bar ? 1.5 : 1, height: dirty.height).fill(using: .sourceOver)
            }
            k += 1
        }
        if let m = s.mark, !s.busy, s.picked.isEmpty {
            NSColor.controlAccentColor.withAlphaComponent(0.8).setFill()
            NSRect(x: m * beatW - 0.5, y: dirty.minY, width: 1.5, height: dirty.height).fill(using: .sourceOver)
        }

        ink.withAlphaComponent(0.11).setFill()
        for n in s.ghosts {
            if let i = s.rows.firstIndex(of: n.pitch) {
                NSBezierPath(
                    roundedRect: NSRect(
                        x: n.time * beatW, y: CGFloat(i) * rowH + 2, width: max(4, (n.length ?? 0.25) * beatW - 1.5), height: rowH - 4.5),
                    xRadius: 4, yRadius: 4
                ).fill()
            }
        }
        let over = drags ? nil : pointer.flatMap { find($0) }
        let overKey = over.map { NoteKey($0.note) }
        for n in s.notes {
            guard let r = rect(n), r.intersects(dirty) else { continue }
            let k = NoteKey(n)
            let on = s.picked.contains(k)
            let quiet = s.lane != nil && n.lane != s.lane
            let a = on ? 1 : quiet ? 0.25 : 0.35 + 0.65 * n.velocity
            let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            // Muted notes are an outline.
            (n.muted ? ink.withAlphaComponent(0.08) : tint.withAlphaComponent(a)).setFill()
            path.fill()
            if n.muted {
                let o = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
                ink.withAlphaComponent(0.35).setStroke()
                o.stroke()
            } else if r.width > 8 {
                NSColor.white.withAlphaComponent(quiet ? 0.2 : 0.75).setFill()
                NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.minY, width: 3, height: r.height), xRadius: 1.5, yRadius: 1.5).fill()
            }
            // What's sung on it says more than its name, which the keys on the left show anyway.
            if rowH >= (n.lyric == nil ? 19 : 12), n.lyric != nil || r.width > 34 {
                NSAttributedString(
                    string: n.lyric ?? noteName(n.pitch, flats: s.key.prefersFlats),
                    attributes: [
                        .font: NSFont.systemFont(ofSize: min(12, rowH * 0.5), weight: .semibold),
                        .foregroundColor: a > 0.55 && !n.muted && r.width > 24
                            ? Look.ink(s.hue, strong: true) : ink.withAlphaComponent(n.muted ? 0.45 : 0.75),
                    ]
                ).draw(at: NSPoint(x: r.minX + 7, y: r.midY - min(12, rowH * 0.5) * 0.62))
            }
            if on {
                let o = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3.5, yRadius: 3.5)
                o.lineWidth = 2
                ink.setStroke()
                o.stroke()
            } else if k == overKey, !s.busy {
                let o = NSBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), xRadius: 3.5, yRadius: 3.5)
                o.lineWidth = 1.5
                ink.withAlphaComponent(0.6).setStroke()
                o.stroke()
            }
            // A handle shows where an end can be pulled.
            if k == overKey, let e = over?.edge, e != .none, r.width > 16 {
                NSColor.white.setFill()
                NSBezierPath(
                    roundedRect: NSRect(
                        x: e == .right ? r.maxX - 6 : r.minX + 3, y: r.minY + r.height * 0.2, width: 3, height: r.height * 0.6),
                    xRadius: 1.5, yRadius: 1.5
                ).fill()
            }
        }
        NSColor.systemRed.setFill()
        for n in s.live {
            if let i = s.rows.firstIndex(of: n.pitch) {
                NSBezierPath(
                    roundedRect: NSRect(
                        x: n.time * beatW, y: CGFloat(i) * rowH + 1, width: max(4, (n.length ?? 0.2) * beatW), height: rowH - 2),
                    xRadius: 3, yRadius: 3
                ).fill()
            }
        }
        if let b = box {
            NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
            b.fill(using: .sourceOver)
            NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
            NSBezierPath(rect: b.insetBy(dx: 0.5, dy: 0.5)).stroke()
        } else if !drags, !s.busy, over == nil, let p = pointer, s.rows.indices.contains(Int(p.y / rowH)), beat(p.x) < s.length - 0.01 {
            let t = beat(p.x)
            let o = NSBezierPath(
                roundedRect: NSRect(
                    x: t * beatW, y: CGFloat(Int(p.y / rowH)) * rowH + 1,
                    width: max(8, min(app?.newLength ?? 1, s.length - t) * beatW - 1.5), height: rowH - 2.5), xRadius: 4, yRadius: 4)
            tint.withAlphaComponent(0.45).setStroke()
            o.stroke()
        }
    }
    private var drags: Bool {
        if case .idle = act { return false }
        return true
    }

    // MARK: Playhead

    func runHead() {
        if state.playing {
            if link == nil {
                let l = displayLink(target: self, selector: #selector(tick))
                l.add(to: .main, forMode: .common)
                link = l
            }
        } else {
            link?.invalidate()
            link = nil
            tick()
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            link?.invalidate()
            link = nil
            timer?.invalidate()
            timer = nil
        } else {
            runHead()
        }
    }
    @objc private func tick() {
        guard let app, let b = local(app), b <= state.length, state.playing || b > 0.01 else {
            head.isHidden = true
            return
        }
        let x = b * beatW
        let v = visibleRect
        effectiveAppearance.performAsCurrentDrawingAppearance { head.backgroundColor = NSColor.labelColor.cgColor }
        head.isHidden = false
        head.frame = CGRect(x: x - 0.75, y: 0, width: 1.5, height: bounds.height)
        // Zoomed in, the view turns the page with the music, unless you're busy looking elsewhere.
        if state.playing, frame.width > view.width + 2, !drags, ProcessInfo.processInfo.systemUptime - lastScroll > 2.5,
            x < v.minX - 1 || x > v.maxX
        {
            scrollTo(x: x - view.width * 0.08)
        }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Note grid, \(state.notes.count) notes" }
    override func accessibilityChildren() -> [Any]? {
        state.notes.compactMap { n in
            guard let r = rect(n) else { return nil }
            let e = NoteElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityEnabled(true)
            e.setAccessibilityParent(self)
            e.setAccessibilityFrameInParentSpace(NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height))
            e.setAccessibilitySelected(state.picked.contains(NoteKey(n)))
            e.setAccessibilityLabel(
                "\(noteName(n.pitch, flats: state.key.prefersFlats)), bar \(Int(n.time / state.bar) + 1), beat \(String(format: "%g", (n.time.truncatingRemainder(dividingBy: state.bar) / state.unit * 100).rounded() / 100 + 1))\(n.lyric.map { ", sung on \($0)" } ?? "")\(n.muted ? ", muted" : "")"
            )
            e.press = { [weak self] in self?.app?.picked = [NoteKey(n)] }
            return e
        }
    }
    private final class NoteElement: NSAccessibilityElement {
        var press: (() -> Void)?
        override func accessibilityPerformPress() -> Bool {
            press?()
            return true
        }
    }
}
