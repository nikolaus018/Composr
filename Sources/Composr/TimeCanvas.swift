import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// Whatever is being edited at the bottom of the window, as the keyboard and menus see it.
@MainActor protocol EditSurface: AnyObject {
    func zoomStep(_ k: CGFloat)
    func zoomToFit()
    /// Deletes what's selected here. False when nothing is.
    func dropSelection() -> Bool
    /// Deletes what's under the pointer, and keeps doing so until `endErase`.
    func beginErase() -> Bool
    func endErase()
    func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool
    func copyOut() -> Bool
    func pasteIn() -> Bool
    func pickEverything() -> Bool
    func duplicateSelection() -> Bool
    func letGo() -> Bool
    /// Copies what's chosen and takes it away.
    func cutOut() -> Bool
}
extension EditSurface {
    func dropSelection() -> Bool { false }
    func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool { false }
    func copyOut() -> Bool { false }
    func pasteIn() -> Bool { false }
    func pickEverything() -> Bool { false }
    func letGo() -> Bool { false }
    func duplicateSelection() -> Bool { false }
    func cutOut() -> Bool { copyOut() && dropSelection() }
}
extension NoteCanvas: EditSurface {}

final class ActionItem: NSMenuItem {
    let f: () -> Void
    init(_ t: String, on: Bool = true, check: Bool = false, _ f: @escaping () -> Void) {
        self.f = f
        super.init(title: t, action: #selector(go), keyEquivalent: "")
        target = self
        isEnabled = on
        state = check ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func go() { f() }
}
extension NSMenu {
    func add(_ t: String, on: Bool = true, check: Bool = false, _ f: @escaping () -> Void) {
        autoenablesItems = false
        addItem(ActionItem(t, on: on, check: check, f))
    }
    func sub(_ t: String, _ fill: (NSMenu) -> Void) {
        let m = NSMenu()
        fill(m)
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        i.submenu = m
        addItem(i)
    }
    func line() { addItem(.separator()) }
}

/// A timeline you edit by hand. It zooms around the fingers, scrolls at the edges, follows the music, and tells a click from a drag.
class TimeCanvas: NSView, EditSurface {
    weak var app: AppModel?
    var length = 16.0, bar = 4.0, snap = 0.25, tint = NSColor.controlAccentColor, playing = false, locked = false
    private(set) var beatW: CGFloat = 20
    private var zoomX: CGFloat?
    fileprivate(set) var lastScroll = 0.0
    let head = CALayer()
    private var link: CADisplayLink?, timer: Timer?, spot = CGPoint.zero
    private(set) var pointer: CGPoint?, from = CGPoint.zero, clicks = 1, held = false, moved = false
    var serial = 0
    /// Worked in since it was last put in step with the song, so it may be showing something of its own.
    var touched = false
    /// `show` already marked the few places that changed.
    var partial = false
    private var erasing = false

    init(app: AppModel) {
        self.app = app
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        wantsLayer = true
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        head.isHidden = true
        head.zPosition = 10
        head.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
        layer?.addSublayer(head)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    var view: NSSize { enclosingScrollView?.contentView.bounds.size ?? bounds.size }

    // What each editor fills in
    func tall(_ h: CGFloat) -> CGFloat { h }
    func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {}
    func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {}
    func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {}
    func cursor(at p: CGPoint) -> NSCursor { .arrow }
    func erase(at p: CGPoint) {}
    func fill(_ m: NSMenu, at p: CGPoint) {}
    /// Bar numbers on top, to move the playhead with.
    var ruled: Bool { false }
    /// Width of a fixed column on the left, and what's in it.
    var side: CGFloat { 0 }
    func drawSide(_ size: NSSize, top: CGFloat) {}
    weak var sideView: NSView?
    /// Real controls in the column on the left, scrolling along, and what stays above them.
    var sideHost: NSView?, cornerHost: NSView?
    weak var ruler: TimeRuler?
    override var needsDisplay: Bool {
        didSet {
            sideView?.needsDisplay = true
            ruler?.needsDisplay = true
        }
    }
    func dropSelection() -> Bool { false }
    func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool { false }
    func copyOut() -> Bool { false }
    func pasteIn() -> Bool { false }
    func pickEverything() -> Bool { false }
    func duplicateSelection() -> Bool { false }
    func letGo() -> Bool { false }
    func cutOut() -> Bool { copyOut() && dropSelection() }
    /// Shows all of the song and not one region or pattern.
    var wholeSong: Bool { false }
    var headBeat: Double? { wholeSong ? app.flatMap { $0.live.on ? nil : $0.engine.beat() } : app.flatMap { local($0) } }

    /// How far past a bar line what's shown begins, in beats: the lines of the grid are the song's.
    var lead: Double { wholeSong ? 0 : app?.leadIn ?? 0 }
    func snapped(_ b: Double, _ f: NSEvent.ModifierFlags) -> Double { onGrid(b, f.contains(.command) ? 1.0 / 96 : snap) }
    /// The nearest line of a grid that runs through the song, not from where the region happens to begin.
    func onGrid(_ b: Double, _ s: Double, _ r: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Double {
        ((b + lead) / s).rounded(r) * s - lead
    }
    var key: String { "grid-\(ObjectIdentifier(self).hashValue)-\(serial)" }

    // MARK: Size
    /// Points a beat needs at least, so what's in it can still be hit. Longer patterns scroll.
    var least: CGFloat { 0 }
    private var fit: CGFloat { max(least, view.width / max(0.25, length)) }
    func resize() {
        // While something is dragged the zoom stands still, also when the song gets longer by it: what's in hand stays under the pointer.
        if !held || beatW * length < view.width * 0.5 { beatW = min(960, max(fit, zoomX ?? 0)) }
        setFrameSize(NSSize(width: max(view.width, length * beatW), height: max(view.height, tall(view.height))))
        needsDisplay = true
        if !playing { tick() }
    }  // the line moves along when the zoom changes while nothing plays
    func scrollTo(x: CGFloat? = nil, y: CGFloat? = nil) {
        guard let c = enclosingScrollView?.contentView else { return }
        var o = c.bounds.origin
        if let x { o.x = min(max(0, x), max(0, frame.width - view.width)) }
        if let y { o.y = min(max(0, y), max(0, frame.height - view.height)) }
        c.setBoundsOrigin(o)
        enclosingScrollView?.reflectScrolledClipView(c)
    }
    func zoom(_ k: CGFloat, at p: CGPoint) {
        let dx = p.x - visibleRect.minX
        let b = p.x / beatW
        zoomX = min(960, max(fit, beatW * k))
        resize()
        scrollTo(x: b * beatW - dx)
    }
    func zoomStep(_ k: CGFloat) {
        let v = visibleRect
        zoom(k, at: pointer.flatMap { v.contains($0) ? $0 : nil } ?? CGPoint(x: v.midX, y: v.midY))
    }
    func zoomToFit() {
        zoomX = nil
        resize()
        scrollTo(x: 0)
    }
    /// The name its zoom and place are kept under while it's off screen. Without one it starts afresh every time.
    var home: String? { nil }
    func comeBack() {
        guard let k = home, let p = app?.places[k] else { return }
        zoomX = p.zoomX
        resize()
        scrollTo(x: p.at.x, y: p.at.y)
    }
    override func viewWillMove(toWindow w: NSWindow?) {
        super.viewWillMove(toWindow: w)
        if w == nil, window != nil, let k = home, let v = enclosingScrollView?.contentView.bounds, v.width > 20 {
            app?.places[k] = AppModel.Place(zoomX: zoomX, at: v.origin)
        }
    }
    override func magnify(with e: NSEvent) {
        let k = 1 + e.magnification
        if k > 0.1 { zoom(k, at: convert(e.locationInWindow, from: nil)) }
    }
    override func smartMagnify(with e: NSEvent) {
        if beatW > fit * 1.05 {
            zoomToFit()
        } else {
            zoom(max(2, view.width / (bar * 2) / beatW), at: convert(e.locationInWindow, from: nil))
        }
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
    }
    override func cursorUpdate(with e: NSEvent) { (locked ? .arrow : cursor(at: convert(e.locationInWindow, from: nil))).set() }
    /// While something is dragged over it from outside.
    func pointer(at p: CGPoint) {
        pointer = p
        needsDisplay = true
    }
    func pointerMoved() { if pointer != nil, let w = window { point(convert(w.mouseLocationOutsideOfEventStream, from: nil)) } }
    private func point(_ p: CGPoint) {
        pointer = p
        (locked ? .arrow : cursor(at: p)).set()
        if erasing { erase(at: p) }
        needsDisplay = true
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard let app, !locked, !app.swallows(start: true) else {
            held = false
            return
        }
        from = convert(e.locationInWindow, from: nil)
        pointer = from
        clicks = e.clickCount
        held = true
        touched = true
        moved = false
        serial += 1
        app.surface = self
        press(from, e.modifierFlags)
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        guard held else { return }
        spot = e.locationInWindow
        carry(e.modifierFlags)
        if timer == nil {
            let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.creep() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
    private func carry(_ f: NSEvent.ModifierFlags) {
        let p = convert(spot, from: nil)
        pointer = p
        if !moved {
            guard hypot(p.x - from.x, p.y - from.y) > 4 else { return }
            moved = true
        }
        pull(p, f)
        needsDisplay = true
    }
    private func creep() {
        guard held, moved else { return }
        let v = visibleRect
        let p = convert(spot, from: nil)
        let dx = p.x < v.minX + 8 ? p.x - v.minX - 8 : p.x > v.maxX - 8 ? p.x - v.maxX + 8 : 0
        let dy = p.y < v.minY ? p.y - v.minY : p.y > v.maxY ? p.y - v.maxY : 0
        guard dx != 0 || dy != 0 else { return }
        scrollTo(x: v.minX + max(-9, min(9, dx * 0.15)), y: v.minY + max(-6, min(6, dy * 0.12)))
        if visibleRect.origin != v.origin { carry(NSEvent.modifierFlags) }
    }
    override func mouseUp(with e: NSEvent) {
        timer?.invalidate()
        timer = nil
        guard held else { return }
        let p = convert(e.locationInWindow, from: nil)
        release(p, e.modifierFlags)
        held = false
        moved = false
        resize()
        needsDisplay = true
        cursor(at: p).set()
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard !locked else { return nil }
        window?.makeFirstResponder(self)
        app?.surface = self
        touched = true
        let p = convert(e.locationInWindow, from: nil)
        let m = NSMenu()
        m.autoenablesItems = false
        pointer = p
        fill(m, at: p)
        needsDisplay = true
        return m.items.isEmpty ? nil : m
    }
    func beginErase() -> Bool {
        guard !locked, let p = pointer, visibleRect.contains(p) else { return false }
        if !erasing {
            erasing = true
            serial += 1
        }
        touched = true
        erase(at: p)
        return true
    }
    func endErase() { erasing = false }
    private var step = ""
    /// Runs `f` only when a drag has reached a new position, with a click you can feel.
    func onStep(_ s: String, first: Bool = false, _ f: () -> Void) {
        let k = "\(serial) \(s)"
        guard k != step else { return }
        if step.hasPrefix("\(serial) ") { haptic() }
        step = k
        f()
    }

    // MARK: Drawing helpers
    /// A beat of the time signature, in quarter notes.
    var unit: Double { app.map { wholeSong ? $0.head.unit : $0.meterHere.unit } ?? 1 }
    /// The song's bar lines where the whole song is shown. A region has bars of one kind.
    var lines: BarLines { wholeSong ? app?.head.lines ?? BarLines(bar: bar) : BarLines(bar: bar) }
    func grid(_ dirty: NSRect, from y0: CGFloat = 0, to y1: CGFloat? = nil) {
        let ink = NSColor.labelColor
        let h = (y1 ?? bounds.height) - y0
        let runs = lines.runs
        for (n, m) in runs.enumerated() {
            let bar = m.length
            let unit = wholeSong ? m.unit : self.unit
            let end = min(length, n + 1 < runs.count ? runs[n + 1].beat : length)
            let begin = m.beat - lead
            let fine = ([1, 0.5, 0.25] as [Double]).last { $0 * Double(beatW) >= 13 } ?? (beatW * bar >= 20 ? bar : bar * 4)
            var k = max(0, Int(((dirty.minX / beatW - begin) / fine).rounded(.down)))
            let last = Int((min(dirty.maxX / beatW, end) - begin) / fine) + 1
            while k <= last {
                let x = Double(k) * fine
                let b = abs(x / bar - (x / bar).rounded()) < 0.001
                let one = abs(x / unit - (x / unit).rounded()) < 0.001
                if begin + x > -0.001, begin + x < end - 0.001 || n + 1 == runs.count && begin + x <= length {
                    ink.withAlphaComponent(b ? 0.17 : one ? 0.075 : 0.035).setFill()
                    NSRect(x: (begin + x) * beatW, y: y0, width: 1, height: h).fill(using: .sourceOver)
                }
                k += 1
            }
        }
    }
    /// A small label that stays inside what you can see.
    func bubble(_ s: String, at p: CGPoint) {
        let t = NSAttributedString(
            string: s,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.labelColor])
        let z = t.size()
        let v = visibleRect
        var r = NSRect(x: p.x - z.width / 2 - 6, y: p.y - z.height - 18, width: z.width + 12, height: z.height + 5)
        if r.minY < v.minY + 2 { r.origin.y = p.y + 14 }
        r.origin.x = min(v.maxX - r.width - 3, max(v.minX + 3, r.minX))
        let b = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        NSColor.windowBackgroundColor.setFill()
        b.fill()
        NSColor.separatorColor.setStroke()
        b.stroke()
        t.draw(at: NSPoint(x: r.minX + 6, y: r.minY + 2.5))
    }
    func box(_ r: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
        r.fill(using: .sourceOver)
        NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
        NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
    func note(_ s: String) {
        let t = NSAttributedString(
            string: s, attributes: [.font: NSFont.preferredFont(forTextStyle: .callout), .foregroundColor: NSColor.secondaryLabelColor])
        let z = t.size()
        let v = visibleRect
        t.draw(at: NSPoint(x: v.midX - z.width / 2, y: v.midY - z.height / 2))
    }

    // MARK: VoiceOver

    /// "bar 3, beat 2.5"
    func placed(_ b: Double) -> String {
        let b = b + lead
        let k = (lines.number(b) + 0.001).rounded(.down)
        let r = (b - lines.beat(k)) / (wholeSong ? lines.run(at: b).unit : unit)
        return "bar \(Int(k) + 1 + (wholeSong ? 0 : app?.barsBefore ?? 0)), beat \(String(format: "%g", (max(0, r) * 100).rounded() / 100 + 1))"
    }

    /// Something in the drawing that can be pressed, for people who don't see it.
    struct Spot {
        var r: NSRect, label: String, on: Bool, press: () -> Void
        init(_ r: NSRect, _ l: String, _ on: Bool = false, _ f: @escaping () -> Void) {
            self.r = r
            label = l
            self.on = on
            press = f
        }
    }
    var spots: [Spot] { [] }
    private final class SpotElement: NSAccessibilityElement {
        var press: (() -> Void)?
        override func accessibilityPerformPress() -> Bool {
            press?()
            return true
        }
    }
    override func accessibilityChildren() -> [Any]? {
        spots.map { q in
            let e = SpotElement()
            let mark = { [weak self] in self?.touched = true }
            e.setAccessibilityRole(.button)
            e.setAccessibilityEnabled(true)
            e.setAccessibilityParent(self)
            e.setAccessibilityLabel(q.label)
            e.setAccessibilitySelected(q.on)
            e.setAccessibilityFrameInParentSpace(NSRect(x: q.r.minX, y: q.r.minY, width: q.r.width, height: q.r.height))
            e.press = {
                mark()
                q.press()
            }
            return e
        }
    }

    // MARK: Playhead
    func runHead() {
        if playing {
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
            if app?.surface === self { app?.surface = nil }
        } else {
            app?.appeared(self)
            runHead()
        }
    }
    /// Called whenever the playhead moved, for what else moves with it.
    func headMoved(_ b: Double?) {}
    @objc private func tick() {
        headMoved(headBeat)
        guard let b = headBeat, b >= 0, b <= length, playing || b > 0.01 else {
            head.isHidden = true
            return
        }
        let x = b * beatW
        let v = visibleRect
        effectiveAppearance.performAsCurrentDrawingAppearance { head.backgroundColor = NSColor.labelColor.cgColor }
        head.isHidden = false
        head.frame = CGRect(x: x - 0.75, y: 0, width: 1.5, height: bounds.height)
        if playing, frame.width > view.width + 2, !held, ProcessInfo.processInfo.systemUptime - lastScroll > 2.5,
            x < v.minX - 1 || x > v.maxX
        {
            scrollTo(x: x - view.width * 0.08)
        }
    }
}

final class TimeScroll: NSScrollView {
    weak var canvas: TimeCanvas?
    override func scrollWheel(with e: NSEvent) {
        guard let c = canvas else { return }
        c.lastScroll = e.timestamp
        if e.modifierFlags.contains(.option), !e.hasPreciseScrollingDeltas {
            c.zoom(exp(e.scrollingDeltaY * 0.08), at: c.convert(e.locationInWindow, from: nil))
            return
        }
        // Vertical scrolling belongs to whatever is around this when everything already fits.
        if c.frame.height <= contentView.bounds.height + 1, abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: e)
            return
        }
        super.scrollWheel(with: e)
        c.pointerMoved()
    }
    override func magnify(with e: NSEvent) { canvas?.magnify(with: e) }
    override func smartMagnify(with e: NSEvent) { canvas?.smartMagnify(with: e) }
}
final class SideView: NSView {
    let canvas: TimeCanvas
    init(_ c: TimeCanvas) {
        canvas = c
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func scrollWheel(with e: NSEvent) { canvas.enclosingScrollView?.scrollWheel(with: e) }
    override func draw(_ r: NSRect) { canvas.drawSide(bounds.size, top: canvas.enclosingScrollView?.contentView.bounds.minY ?? 0) }
}
final class TimeHost<V: TimeCanvas>: NSView {
    let canvas: V, scroll = TimeScroll(), names: SideView, ruler: TimeRuler
    private var size = NSSize.zero, settled = false
    init(_ c: V) {
        canvas = c
        names = SideView(c)
        ruler = TimeRuler(app: c.app, scroll)
        super.init(frame: .zero)
        c.sideView = names
        if c.ruled {
            ruler.beatW = { [weak c] in c?.beatW ?? 20 }
            ruler.side = c.side
            c.ruler = ruler
            addSubview(ruler)
        }
        if c.side > 0 { addSubview(names) }
        for h in [c.sideHost, c.cornerHost].compactMap({ $0 }) { names.addSubview(h) }
        scroll.documentView = c
        scroll.canvas = c
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.usesPredominantAxisScrolling = true
        addSubview(scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.canvas.needsDisplay = true
                self?.ruler.needsDisplay = true
                self?.placeHeaders()
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private func placeHeaders() {
        guard let h = canvas.sideHost else { return }
        let f = NSRect(x: 0, y: -scroll.contentView.bounds.minY, width: canvas.side, height: max(canvas.frame.height, names.bounds.height))
        if h.frame != f { h.frame = f }
        if let c = canvas.cornerHost { c.frame = NSRect(x: 0, y: 0, width: canvas.side, height: TracksCanvas.top) }
    }
    override func layout() {
        super.layout()
        defer { placeHeaders() }
        let top = canvas.ruled ? TimeRuler.height : 0
        ruler.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
        names.frame = NSRect(x: 0, y: top, width: canvas.side, height: max(0, bounds.height - top))
        scroll.frame = NSRect(x: canvas.side, y: top, width: max(0, bounds.width - canvas.side), height: max(0, bounds.height - top))
        if size != bounds.size {
            size = bounds.size
            canvas.resize()
            if !settled, scroll.frame.width > 20, scroll.frame.height > 20 {
                settled = true
                canvas.comeBack()
            }
        }
    }
}
/// Bar numbers above an editor. Click or drag to move the playhead.
final class TimeRuler: NSView {
    static let height: CGFloat = 18
    weak var app: AppModel?
    weak var scroll: NSScrollView?
    /// Where beat 0 is, measured from the left edge when nothing is scrolled.
    var side: CGFloat = 0
    var bar = 4.0, unit = 1.0, length = 16.0, beatW: () -> CGFloat = { 20 }
    /// The song's bar lines, above the whole song.
    var lines: BarLines?
    /// Bars of the song before this editor's first one, so the numbers are the same everywhere.
    var before = 0, whole: () -> Bool = { false }
    /// How far past a bar line this editor begins, in beats.
    var lead = 0.0
    private var last = -1.0
    init(app: AppModel?, _ s: NSScrollView) {
        self.app = app
        scroll = s
        super.init(frame: .zero)
        clipsToBounds = true
        toolTip = "Click to move the playhead"
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func scrollWheel(with e: NSEvent) { scroll?.scrollWheel(with: e) }
    private var zero: CGFloat { side - (scroll?.contentView.bounds.minX ?? 0) }
    override func draw(_ r: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
        NSRect(x: side, y: 0, width: bounds.width - side, height: bounds.height).clip()
        let w = beatW()
        let every = [1, 2, 4, 8, 16, 32].first { CGFloat($0) * CGFloat(bar) * w >= 34 } ?? 64
        let runs = lines?.runs ?? BarLines(bar: bar).runs
        for (n, m) in runs.enumerated() {
            let bar = m.length
            let unit = lines == nil ? self.unit : m.unit
            let per = CGFloat(bar) * w
            let one = CGFloat(unit) * w
            let beats = one >= 44 && bar > unit
            let end = min(length, n + 1 < runs.count ? runs[n + 1].beat : length)
            let begin = m.beat - lead
            let from = zero + CGFloat(begin) * w
            // Counted on from where the song is, so the numbers that are left out stay the same ones.
            var i = max(0, Int(-from / per) - 1)
            while (i + m.first) % every != 0, i > 0 { i -= 1 }
            while begin + Double(i) * bar < end - 0.01 {
                defer { i += 1 }
                let number = i + 1 + m.first + before
                guard i == 0 || (i + m.first) % every == 0 else { continue }
                let x = from + CGFloat(i) * per
                if x > bounds.width { break }
                // The bar a region begins in the middle of has its line before the region.
                if x > zero - 0.5 {
                    NSColor.secondaryLabelColor.setFill()
                    NSRect(x: x, y: 4, width: 1, height: bounds.height - 5).fill(using: .sourceOver)
                    NSAttributedString(
                        string: "\(number)",
                        attributes: [
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.labelColor,
                        ]
                    ).draw(at: NSPoint(x: x + 4, y: 2))
                }
                guard beats else { continue }
                for b in 1..<max(2, Int((bar / unit).rounded())) {
                    let q = x + CGFloat(b) * one
                    if q < zero - 0.5 { continue }
                    NSColor.tertiaryLabelColor.setFill()
                    NSRect(x: q, y: 11, width: 1, height: bounds.height - 12).fill(using: .sourceOver)
                    if one >= 60 {
                        NSAttributedString(
                            string: "\(number).\(b + 1)",
                            attributes: [
                                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                .foregroundColor: NSColor.secondaryLabelColor,
                            ]
                        ).draw(at: NSPoint(x: q + 4, y: 3))
                    }
                }
            }
        }
    }
    override func mouseDown(with e: NSEvent) {
        last = -1
        mouseDragged(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        let x = convert(e.locationInWindow, from: nil).x
        let b = min(length - 0.01, max(0, (((x - zero) / beatW() + lead) * 4).rounded(.down) / 4 - lead))
        if b != last {
            last = b
            whole() ? app?.seek(b) : app?.seek(inRegion: b)
        }
    }
}
/// Shows a canvas in SwiftUI. The canvas draws ahead while you drag, so every update puts it back in step with the song.
struct Timeline<V: TimeCanvas, S: Equatable>: NSViewRepresentable {
    var app: AppModel, state: S
    /// Without this SwiftUI sees nothing new when only the playhead moved, and the line stayed where the pattern had been stopped.
    var moves = AppModel.shared?.moves ?? 0
    /// 3/4 and 6/8 have bars of the same length, so the state alone wouldn't tell them apart.
    var meter = AppModel.shared.map { [$0.meterHere] + $0.head.lines.runs } ?? []
    /// Which bar a region begins at. It moves without anything in the region changing when bars are put in before it.
    var before = AppModel.shared.map { [Double($0.barsBefore), $0.leadIn] } ?? []
    var make: (AppModel) -> V, show: (V, S) -> Void
    final class Coordinator { var last: S?, meter: [BarLines.Run] = [], before: [Double] = [] }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> TimeHost<V> {
        let h = TimeHost(make(app))
        context.coordinator.last = state
        context.coordinator.meter = meter
        context.coordinator.before = before
        apply(h.canvas)
        h.ruler.bar = h.canvas.bar
        h.ruler.unit = h.canvas.unit
        h.ruler.lines = h.canvas.wholeSong ? app.head.lines : nil
        h.ruler.length = h.canvas.length
        h.ruler.before = h.canvas.wholeSong ? 0 : app.barsBefore
        h.ruler.lead = h.canvas.lead
        h.ruler.whole = { [weak c = h.canvas] in c?.wholeSong == true }
        return h
    }
    /// Nothing is drawn again unless something changed, or the canvas is being worked in and may have drawn ahead.
    func updateNSView(_ h: TimeHost<V>, context: Context) {
        let c = context.coordinator
        if c.last == state, c.meter == meter, c.before == before, !h.canvas.held, !h.canvas.touched {
            h.canvas.runHead()
            return
        }
        c.last = state
        c.meter = meter
        c.before = before
        if !h.canvas.held { h.canvas.touched = false }
        apply(h.canvas)
        h.ruler.bar = h.canvas.bar
        h.ruler.unit = h.canvas.unit
        h.ruler.lines = h.canvas.wholeSong ? app.head.lines : nil
        h.ruler.length = h.canvas.length
        h.ruler.before = h.canvas.wholeSong ? 0 : app.barsBefore
        h.ruler.lead = h.canvas.lead
        h.ruler.whole = { [weak c = h.canvas] in c?.wholeSong == true }
        h.ruler.needsDisplay = true
    }
    private func apply(_ v: V) {
        let l = v.length
        v.partial = false
        show(v, state)
        if v.length != l || v.view.height > 0 && v.tall(v.view.height) != v.frame.height { v.resize() }
        if !v.partial { v.needsDisplay = true }
        v.runHead()
    }
}
