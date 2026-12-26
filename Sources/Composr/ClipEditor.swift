import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// A recording: its takes on the timeline, or the notes that were sung. Everything finer is in the inspector.
struct AudioEditor: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let clips = app.part?.clips ?? []
        let clip = clips.first { $0.id == app.clipID } ?? clips.first
        let hue = app.track?.color ?? 0
        let _ = app.moves
        if app.recording == .audio {
            VStack(spacing: 0) {
                Prompter()
                LiveTape()
            }
        } else if let c = clip {
            VStack(alignment: .leading, spacing: 8) {
                if app.tuning {
                    TuningView(clip: c, hue: hue)
                } else {
                    Timeline(
                        app: app,
                        state: ClipState(
                            clips: clips, main: c.id, seconds: Dictionary(app.song.files.map { ($0.id, $0.seconds) }) { a, _ in a },
                            length: app.sectionLength, bar: app.song.barLength, snap: app.snap, hue: hue, playing: app.playing,
                            place: "\(app.trackID ?? "")\(app.sectionID ?? "")"), make: { ClipCanvas(app: $0) }
                    ) { $0.show($1) }
                    .background(Look.well).clipShape(RoundedRectangle(cornerRadius: 7))
                }
                Text(hint(c)).font(.callout).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 2)
            }.padding(.horizontal, 16).padding(.bottom, 12)
        } else {
            VStack(spacing: 14) {
                Text("Record your voice or an instrument").font(.title2.weight(.semibold))
                HStack(spacing: 10) {
                    Button {
                        app.record()
                    } label: {
                        Label("Record", systemImage: "record.circle.fill")
                    }.buttonStyle(.borderedProminent).tint(.red)
                    Button("Import Audio…") { app.importPanel() }
                }.controlSize(.large)
                Text(
                    app.isBlank
                        ? "Sing or play as long as you like. The song starts with what you record."
                        : app.voiceOnly
                            ? "The song plays along from bar \(Int(app.voiceStart / app.song.barLength + 0.01) + 1). What you sing lands in this pattern."
                            : app.loopSection
                                ? "The pattern repeats while you record. Each time round is a take, and you keep the best parts."
                                : "Recording starts where the playhead is."
                ).font(.callout).foregroundStyle(.secondary)
                MicChoice()
            }.multilineTextAlignment(.center).padding(26).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func hint(_ c: AudioClip) -> String {
        app.tuning
            ? "Drag a note up or down to change its pitch. Double-click to reset it."
            : c.takes.count > 1
                ? "Drag across a take to use it there. The speaker beside each take plays it with the others, or silences it."
                : "Drag the bar on top to move it, its ends to trim. Drag across the waveform and press Delete to cut a piece out."
    }
}
/// The last few seconds of what the microphone hears, while it records.
struct LiveTape: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Canvas { c, s in
            let t = app.liveTape
            let w: CGFloat = 4
            let n = Int(s.width / w)
            let group = 4
            let all = t.count / group
            let from = max(0, all - n)
            for i in from..<max(from, all) {
                let m = CGFloat(t[i * group..<(i + 1) * group].max() ?? 0)
                let h = max(2, min(1, pow(m, 0.6) * 1.15) * (s.height - 30))
                c.fill(
                    Path(
                        roundedRect: CGRect(x: CGFloat(i - from) * w, y: (s.height - h) / 2, width: w - 1.5, height: h), cornerRadius: 1.2),
                    with: .color(m > 0.98 ? .orange : .red))
            }
        }.background(Look.well, in: RoundedRectangle(cornerRadius: 7)).overlay(alignment: .bottomLeading) {
            if app.liveTape.suffix(300).max() ?? 0 > 0.98 {
                Label("Too loud. Turn the input down a little.", systemImage: "exclamationmark.triangle.fill").font(.callout)
                    .foregroundStyle(.orange).padding(10)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 14).accessibilityLabel("Recording")
    }
}

struct ClipState: Equatable {
    var clips: [AudioClip] = [], main: ID?, seconds: [ID: Double] = [:], length = 16.0, bar = 4.0, snap = 0.25, hue = 0, playing = false,
        place = ""
}

final class ClipCanvas: TimeCanvas {
    private(set) var s = ClipState()
    /// Beats from the clip's start, picked by dragging across a single recording.
    private(set) var range: ClosedRange<Double>?
    /// The whole recording is selected, by its bar.
    private(set) var whole = false
    enum Zone: Equatable {
        case none, bar, left, right, fadeIn, fadeOut
        case join(Int)
        case take(Int)
        case speaker(Int)
    }
    private var zone = Zone.none, id: ID = "", base: [AudioClip] = [], sweep: (take: ID, a: Double, b: Double)?, says: String?
    private let strip: CGFloat = 22, top: CGFloat = 27, gap: CGFloat = 6
    private static var peaks: [ID: [Float]] = [:]
    func show(_ n: ClipState) {
        if n.place != s.place {
            range = nil
            whole = false
        }
        if n.main != s.main { range = nil }
        s = n
        length = n.length
        bar = n.bar
        snap = n.snap
        tint = NSColor(Look.hue(n.hue))
        playing = n.playing
        for c in n.clips { for t in c.takes { load(t.file) } }
    }
    private var main: AudioClip? { s.clips.first { $0.id == s.main } }
    private func rowH(_ h: CGFloat) -> CGFloat {
        let n = CGFloat(main?.takes.count ?? 1)
        return n == 1 ? max(70, h - top - 4) : max(48, min(170, (h - top) / n - gap))
    }
    override var ruled: Bool { true }
    override func tall(_ h: CGFloat) -> CGFloat {
        let n = CGFloat(main?.takes.count ?? 1)
        return n == 1 ? h : top + n * (rowH(h) + gap)
    }
    private func row(_ i: Int) -> (y: CGFloat, h: CGFloat) {
        let h = rowH(view.height)
        return (top + CGFloat(i) * (h + gap), h)
    }
    private func spb(_ c: AudioClip) -> Double { 60 / c.tempo }
    private func fadeX(_ c: AudioClip) -> (CGFloat, CGFloat) {
        let a = c.start * beatW
        let b = (c.start + c.length) * beatW
        return (a + max(11, c.fadeIn / spb(c) * beatW), b - max(11, c.fadeOut / spb(c) * beatW))
    }

    /// The button that plays a take or silences it. It stays in view while the timeline scrolls.
    private func speaker(_ c: AudioClip, _ i: Int) -> NSRect {
        NSRect(
            x: min(max(c.start * beatW, visibleRect.minX) + 22, max(c.start * beatW, (c.start + c.length) * beatW - 26)), y: row(i).y + 5,
            width: 20, height: 18)
    }
    /// Whether every take can be heard in full.
    static func help(_ h: AudioClip.Heard) -> String {
        switch h {
        case .all: "Heard. Click to silence this take."
        case .part: "Partly heard. Click to hear all of it, together with the other takes."
        case .none: "Not heard. Click to hear it, together with the other takes."
        }
    }
    func find(_ p: CGPoint) -> (AudioClip, Zone)? {
        let b = p.x / beatW
        let e = 6 / beatW
        let near = s.clips.filter { b >= $0.start - e && b <= $0.start + $0.length + e }
        guard let c = near.first(where: { $0.id == s.main }) ?? near.last else { return nil }
        let l = abs(b - c.start) * beatW
        let r = abs(b - c.start - c.length) * beatW
        let wide = c.length * beatW > 26
        if p.y <= top - 2 { return (c, wide && l < 9 ? .left : r < 9 ? .right : .bar) }
        guard c.id == s.main else { return (c, .take(0)) }
        if c.takes.count > 1, let i = c.takes.indices.first(where: { speaker(c, $0).insetBy(dx: -4, dy: -4).contains(p) }) {
            return (c, .speaker(i))
        }
        let f = fadeX(c)
        let y = row(0).y + 9
        if wide {
            if hypot(p.x - f.0, p.y - y) < 11 { return (c, .fadeIn) }
            if hypot(p.x - f.1, p.y - y) < 11 { return (c, .fadeOut) }
        }
        for i in 1..<max(1, c.comp.count) where i < c.comp.count && abs((c.start + c.comp[i].start) * beatW - p.x) < 7 {
            return (c, .join(i))
        }
        if wide, l < 7 { return (c, .left) }
        if r < 7 { return (c, .right) }
        let i = Int((p.y - top) / (row(0).h + gap))
        return (c, c.takes.indices.contains(i) && b >= c.start && b <= c.start + c.length ? .take(i) : .none)
    }
    override func cursor(at p: CGPoint) -> NSCursor {
        let at = find(p)
        let tip = at.flatMap { c, z -> String? in if case .speaker(let i) = z { Self.help(c.heard(c.takes[i].id)) } else { nil } }
        if toolTip != tip { toolTip = tip }
        switch at?.1 {
        case .left, .right, .join, .fadeIn, .fadeOut: return .resizeLeftRight
        case .bar: return NSEvent.modifierFlags.contains(.option) ? .dragCopy : .openHand
        case .take: return main?.takes.count == 1 ? .iBeam : .pointingHand
        case .speaker: return .pointingHand
        default: return .arrow
        }
    }
    private func rel(_ p: CGPoint, _ c: AudioClip, _ f: NSEvent.ModifierFlags) -> Double {
        min(c.length, max(0, snapped(p.x / beatW, f) - c.start))
    }
    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        base = s.clips
        sweep = nil
        says = nil
        whole = false
        guard let (c, z) = find(p) else {
            zone = .none
            range = nil
            app?.clipID = nil
            mark = min(length, max(0, snapped(p.x / beatW, f)))
            return
        }
        mark = nil
        id = c.id
        zone = z
        if c.id != s.main {
            app?.clipID = c.id
            s.main = c.id
            if case .take = z { zone = .none }
        } else if app?.clipID != c.id {
            app?.clipID = c.id
        }
        if z == .bar { whole = true }
        range = nil
    }
    private func commit(_ c: [AudioClip]) {
        s.clips = c
        app?.editPart(nil, key) { p, _ in p.clips = c }
    }
    private func change(_ f: (inout AudioClip) -> Void) {
        commit(
            base.map {
                var c = $0
                if c.id == id { f(&c) }
                return c
            })
    }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let c = base.first(where: { $0.id == id }) else { return }
        let d = (p.x - from.x) / beatW
        let sec = s.seconds
        switch zone {
        case .none, .speaker: break
        case .bar:
            let copy = f.contains(.option)
            let to = max(0, min(length - 0.1, snapped(c.start + d, f)))
            (copy ? NSCursor.dragCopy : .closedHand).set()
            onStep("\(to)\(copy)") {
                if copy {
                    var n = c
                    n.id = copyID
                    n.start = to
                    commit(base + [n])
                } else {
                    change { $0.start = to }
                }
            }
            says = place(to)
        case .left:
            let to = snapped(c.start + d, f)
            onStep("\(to)") { change { $0.trimStart(by: to - c.start) } }
            says = place(s.clips.first { $0.id == id }?.start ?? to)
        case .right:
            let to = snapped(c.start + c.length + d, f)
            onStep("\(to)") { change { $0.trimEnd(to: min(length, to) - c.start, seconds: sec) } }
            says = place((s.clips.first { $0.id == id }).map { $0.start + $0.length } ?? to)
        case .fadeIn:
            let v = max(0.002, min(c.length * spb(c) * 0.9, c.fadeIn + d * spb(c)))
            change { $0.fadeIn = v }
            says = String(format: "Fade in %.2f s", v)
        case .fadeOut:
            let v = max(0.002, min(c.length * spb(c) * 0.9, c.fadeOut - d * spb(c)))
            change { $0.fadeOut = v }
            says = String(format: "Fade out %.2f s", v)
        case .join(let i):
            let to = snapped(c.start + c.comp[i].start + d, f) - c.start
            onStep("\(to)") { change { $0.moveJoin(i, to: to) } }
        case .take(let i):
            let a = rel(from, c, f)
            let b = rel(p, c, f)
            if c.takes.count == 1 { range = min(a, b)...max(a, b) } else { sweep = (c.takes[i].id, min(a, b), max(a, b)) }
            onStep("\(b)") {}
        }
    }
    private lazy var copyID = newID()
    private func place(_ b: Double) -> String {
        let n = Int(b / bar)
        let r = b - Double(n) * bar
        return "\(n + 1).\(String(format: "%g", ((r + 1) * 100).rounded() / 100))"
    }
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        if case .take(let i) = zone, let c = base.first(where: { $0.id == id }), c.takes.count > 1 {
            if let q = sweep, q.b - q.a > 0.05 {
                change { $0.choose(take: q.take, from: q.a, to: q.b) }
            } else if !moved {
                let b = p.x / beatW - c.start
                if let r = c.compRegions.first(where: { b >= $0.start && b < $0.end }), r.take.id != c.takes[i].id {
                    haptic()
                    change { $0.choose(take: c.takes[i].id, from: r.start, to: r.end) }
                }
            }
        }
        if case .speaker(let i) = zone, !moved, let c = base.first(where: { $0.id == id }), c.takes.indices.contains(i) {
            haptic()
            let t = c.takes[i].id
            let on = c.heard(t) != .all
            change { $0.hear(t, on) }
        }
        if let r = range, r.upperBound - r.lowerBound < 0.05 { range = nil }
        copyID = newID()
        sweep = nil
        says = nil
        zone = .none
        base = []
    }
    /// A selected stretch is cut out; a recording selected by its bar goes entirely. A take is never deleted by accident.
    override func dropSelection() -> Bool {
        serial += 1
        guard let c = main else { return false }
        if let r = range {
            let q = c.cutting(r.lowerBound, r.upperBound)
            range = nil
            haptic(.levelChange)
            app?.clipID = q.first?.id
            commit(s.clips.flatMap { $0.id == c.id ? q : [$0] })
            return true
        }
        if whole {
            whole = false
            haptic(.levelChange)
            app?.clipID = nil
            commit(s.clips.filter { $0.id != c.id })
        }
        return true
    }
    /// Cuts the recording at a beat of the pattern. False when it isn't there.
    func split(at beat: Double) -> Bool {
        func inside(_ c: AudioClip) -> Bool {
            let end = c.start + c.length
            return beat > c.start + 0.05 && beat < end - 0.05
        }
        guard let c = main.flatMap({ inside($0) ? $0 : nil }) ?? s.clips.first(where: inside) else { return false }
        serial += 1
        var q = c.cutting(beat - c.start, beat - c.start)
        guard q.count == 2 else { return false }
        q[0].fadeOut = 0.002
        q[1].fadeIn = 0.002
        commit(s.clips.flatMap { $0.id == c.id ? q : [$0] })
        needsDisplay = true
        return true
    }
    override func beginErase() -> Bool { false }
    override func letGo() -> Bool {
        guard range != nil || whole else { return false }
        range = nil
        whole = false
        needsDisplay = true
        return true
    }
    override func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool {
        guard whole, dx != 0, let c = main else { return false }
        id = c.id
        base = s.clips
        let to = max(0, min(length - 0.1, c.start + Double(dx) * (fine ? 1.0 / 96 : snap)))
        s.clips = s.clips.map {
            var q = $0
            if q.id == c.id { q.start = to }
            return q
        }
        let k = s.clips
        app?.editPart(nil, "clipnudge") { p, _ in p.clips = k }
        needsDisplay = true
        return true
    }
    /// Where the next paste lands: the last empty spot you clicked, as in the other editors. Without one, right after what was copied.
    private var mark: Double?
    override func copyOut() -> Bool {
        guard let c = main else { return true }
        if let r = range {
            var q = c
            q.trimEnd(to: r.upperBound, seconds: s.seconds)
            q.trimStart(by: r.lowerBound)
            app?.audioClip = q
        } else if whole || c.takes.count > 1 {
            app?.audioClip = c
        } else {
            app?.audioClip = c
            whole = true
            needsDisplay = true
        }
        mark = nil
        return true
    }
    override func pasteIn() -> Bool {
        guard let app, var c = app.audioClip else { return false }
        let at = mark ?? ((c.start + c.length) / snap - 0.01).rounded(.up) * snap
        guard at < length - 0.1 else {
            app.notice = "There's no room there. Click where the recording should start, then paste."
            return true
        }
        serial += 1
        c.id = newID()
        c.start = at
        mark = nil
        range = nil
        whole = true
        s.main = c.id
        app.clipID = c.id
        commit(s.clips + [c])
        app.audioClip = c
        haptic()
        needsDisplay = true
        return true
    }
    override func pickEverything() -> Bool {
        guard let c = main, c.takes.count == 1 else {
            whole = true
            needsDisplay = true
            return true
        }
        range = 0...c.length
        needsDisplay = true
        return true
    }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        guard let (c, z) = find(p) else {
            m.add("Import Audio…") { [weak self] in self?.app?.importPanel() }
            let at = snapped(p.x / beatW, [])
            m.add("Paste", on: app?.audioClip != nil) { [weak self] in
                self?.mark = at
                _ = self?.pasteIn()
            }
            return
        }
        if app?.clipID != c.id {
            app?.clipID = c.id
            s.main = c.id
        }
        id = c.id
        let b = rel(p, c, [])
        func edit(_ t: String, on: Bool = true, _ g: @escaping (inout AudioClip) -> Void) {
            m.add(t, on: on) { [weak self] in
                guard let self else { return }
                self.serial += 1
                self.base = self.s.clips
                self.id = c.id
                self.change(g)
            }
        }
        if case .take(let i) = z, c.takes.count > 1 {
            let t = c.takes[i]
            edit("Use Only \(t.name)") {
                $0.comp = [CompSpan(start: 0, take: t.id)]
                for q in $0.takes { $0.hear(q.id, nil) }
            }
            if c.heard(t.id) != .all { edit("Play All of \(t.name) with the Others") { $0.hear(t.id, true) } }
            if c.heard(t.id) != .none { edit("Silence \(t.name)") { $0.hear(t.id, false) } }
            if c.takes.contains(where: { c.heard($0.id) != .all }) {
                edit("Play All Takes Together") { for q in $0.takes { $0.hear(q.id, true) } }
            }
            m.sub("Move \(t.name) in Time") { n in
                for ms in [-50.0, -20, -10, 10, 20, 50] {
                    n.add("\(Int(abs(ms))) ms \(ms < 0 ? "Earlier" : "Later")") { [weak self] in
                        guard let self else { return }
                        self.serial += 1
                        self.base = self.s.clips
                        self.id = c.id
                        self.change { $0.nudge(t.id, by: ms / 1000) }
                    }
                }
            }
            m.add("Move \(t.name) to a Channel of Its Own") { [weak self] in self?.app?.separate(t.id, of: c.id) }
            edit("Delete \(t.name)") { $0.removeTake(t.id) }
            m.line()
        }
        for w in app?.joinTargets(c.id) ?? [] {
            m.add("Move Into \(w.name) as a Take") { [weak self] in self?.app?.join(c.id, into: w.id) }
        }
        if range != nil { m.add("Cut This Out") { [weak self] in _ = self?.dropSelection() } }
        m.add("Copy") { [weak self] in _ = self?.copyOut() }
        m.add("Split Here", on: b > 0.05 && b < c.length - 0.05) { [weak self] in _ = self?.split(at: c.start + b) }
        m.add("Duplicate", on: c.start + c.length < length - 0.1) { [weak self] in
            guard let self else { return }
            self.serial += 1
            var n = c
            n.id = newID()
            n.start += (c.length / self.snap - 0.01).rounded(.up) * self.snap
            self.commit(self.s.clips + [n])
        }
        let part = range
        m.add(part == nil ? "Save as Sample" : "Save Selection as Sample") { [weak self] in
            guard let a = self?.app else { return }
            a.keepSample { await a.saveSample(clip: c.id, range: part) }
        }
        edit("Remove Fades", on: c.fadeIn > 0.03 || c.fadeOut > 0.03) {
            $0.fadeIn = 0.005
            $0.fadeOut = 0.01
        }
        m.line()
        m.add("Audio Settings…") { [weak self] in
            self?.app?.side = .part
            self?.app?.inspecting = true
        }
        m.add("Delete Recording") { [weak self] in
            self?.range = nil
            self?.whole = true
            _ = self?.dropSelection()
        }
    }

    /// The outline of a recording, one value for every 128 samples. The first time it's worked out in the background, and `then` is called.
    static func wave(_ f: ID, _ st: AudioStore?, _ then: @escaping () -> Void) -> [Float]? {
        if let p = peaks[f] { return p }
        guard let st else { return nil }
        waiting[f, default: []].append(then)
        guard waiting[f]!.count == 1 else { return nil }
        Task {
            let p = await Task.detached { outline(st.channels(f) ?? [[]]) }.value
            peaks[f] = p
            let w = waiting.removeValue(forKey: f) ?? []
            w.forEach { $0() }
        }
        return nil
    }
    private static var waiting: [ID: [() -> Void]] = [:]
    /// A symbol in the middle of a 20 by 18 button.
    private static func icon(_ n: String, _ c: NSColor) -> NSImage? {
        guard
            let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold).applying(.init(paletteColors: [c])))
        else { return nil }
        return NSImage(size: NSSize(width: 20, height: 18), flipped: false) { r in
            i.draw(
                in: NSRect(x: (r.width - i.size.width) / 2, y: (r.height - i.size.height) / 2, width: i.size.width, height: i.size.height))
            return true
        }
    }
    nonisolated private static func outline(_ c: [[Float]]) -> [Float] {
        stride(from: 0, to: c[0].count, by: 128).map { i in
            var m: Float = 0
            for ch in c.prefix(2) { for k in i..<min(ch.count, i + 128) { m = max(m, abs(ch[k])) } }
            return m
        }
    }
    private func load(_ f: ID) {
        _ = Self.wave(f, app?.engine.store) { [weak self] in self?.needsDisplay = true }
    }
    private func wave(_ c: AudioClip, _ t: Take, _ a: Double, _ b: Double, _ y: CGFloat, _ h: CGFloat, _ dirty: NSRect, _ color: NSColor) {
        guard let p = Self.peaks[t.file], !p.isEmpty else { return }
        let x0 = max(dirty.minX.rounded(.down), (c.start + a) * beatW)
        let x1 = min(dirty.maxX, (c.start + b) * beatW)
        let g = Float(pow(10, (c.gain + (t.gain ?? 0)) / 20))
        let k = spb(c) / Double(beatW) * engineRate / 128
        let o = t.offset * engineRate / 128
        let mid = y + h / 2
        guard x1 > x0 else { return }
        color.setFill()
        var x = x0
        let path = NSBezierPath()
        while x < x1 {
            let i = (Double(x) - c.start * Double(beatW)) * k + o
            let u = max(0, Int(i))
            let w = min(p.count - 1, Int(i + k))
            if u <= w {
                var m: Float = 0
                for j in u...w { m = max(m, p[j]) }
                let q = max(0.5, CGFloat(min(1, m * g)) * (h / 2 - 3))
                path.appendRect(NSRect(x: x, y: mid - q, width: 1, height: q * 2))
            }
            x += 1
        }
        path.fill()
    }
    override func draw(_ r: NSRect) {
        grid(r)
        let ink = NSColor.labelColor
        for c in s.clips.filter({ $0.id != s.main }) + s.clips.filter({ $0.id == s.main }) {
            let on = c.id == s.main
            let x = c.start * beatW
            let w = c.length * beatW
            let full = NSRect(x: x, y: 0, width: w, height: strip)
            guard NSRect(x: x - 10, y: 0, width: w + 20, height: bounds.height).intersects(r) else { continue }
            let b = NSBezierPath(roundedRect: full.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            (on && whole ? NSColor.controlAccentColor : tint.withAlphaComponent(on ? 0.85 : 0.35)).setFill()
            b.fill()
            NSGraphicsContext.saveGraphicsState()
            b.addClip()
            NSAttributedString(
                string: c.name, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]
            ).draw(at: NSPoint(x: max(x, min(visibleRect.minX, x + w - 60)) + 9, y: 4))
            NSColor.white.withAlphaComponent(0.7).setFill()
            if w > 26 {
                NSRect(x: x + 3, y: 6, width: 2, height: strip - 12).fill()
                NSRect(x: x + w - 5, y: 6, width: 2, height: strip - 12).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            let rows =
                on
                ? Array(c.takes.enumerated())
                : [(0, c.takes[0])].filter { _ in main == nil || main!.takes.count == 1 }.map { ($0.0, $0.1) }.enumerated().map {
                    (offset: $0.element.0, element: $0.element.1)
                }
            for (i, t) in rows {
                let (y, h) = row(i)
                let q = NSRect(x: x, y: y, width: w, height: h)
                tint.withAlphaComponent(on ? 0.08 : 0.04).setFill()
                NSBezierPath(roundedRect: q, xRadius: 5, yRadius: 5).fill()
                if !on || c.takes.count == 1 {
                    wave(c, t, 0, c.length, y, h, r, tint.withAlphaComponent(on ? 1 : 0.4))
                    continue
                }
                wave(c, t, 0, c.length, y, h, r, ink.withAlphaComponent(0.22))
                let sung = c.reach(of: t)
                for g in c.heard where g.take.id == t.id && g.start < sung.upperBound && g.end > sung.lowerBound {
                    let g = (start: max(g.start, sung.lowerBound), end: min(g.end, sung.upperBound))
                    let u = NSRect(x: (c.start + g.start) * beatW, y: y, width: (g.end - g.start) * beatW, height: h)
                    tint.withAlphaComponent(0.22).setFill()
                    u.fill(using: .sourceOver)
                    wave(c, t, g.start, g.end, y, h, r, tint)
                    tint.setStroke()
                    let o = NSBezierPath(roundedRect: u.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
                    o.lineWidth = 1.5
                    o.stroke()
                }
                if let z = sweep, z.take == t.id { box(NSRect(x: (c.start + z.a) * beatW, y: y, width: (z.b - z.a) * beatW, height: h)) }
                let can = c.heard(t.id)
                let n = NSAttributedString(
                    string: t.name + (can == .none ? "  silent" : can == .part ? "  partly heard" : ""),
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                        .foregroundColor: ink.withAlphaComponent(can == .none ? 0.55 : 0.85),
                    ])
                let z = n.size()
                let k = speaker(c, i)
                let nx = min(k.maxX + 8, x + w - z.width - 8)
                let hot = pointer.map { k.insetBy(dx: -4, dy: -4).contains($0) } == true
                NSColor.textBackgroundColor.withAlphaComponent(0.85).setFill()
                let b = NSBezierPath(roundedRect: k, xRadius: 4, yRadius: 4)
                b.fill()
                if hot {
                    ink.withAlphaComponent(0.12).setFill()
                    b.fill()
                }
                Self.icon(
                    can == .none ? "speaker.slash.fill" : can == .part ? "speaker.wave.1.fill" : "speaker.wave.2.fill",
                    can == .all ? tint : ink.withAlphaComponent(can == .none ? 0.55 : 0.8))?.draw(in: k)
                NSColor.textBackgroundColor.withAlphaComponent(0.75).setFill()
                NSBezierPath(roundedRect: NSRect(x: nx - 4, y: y + 3, width: z.width + 8, height: z.height + 2), xRadius: 4, yRadius: 4)
                    .fill()
                n.draw(at: NSPoint(x: nx, y: y + 4))
            }
            guard on else { continue }
            let (y0, h0) = row(0)
            let f = fadeX(c)
            let yb = c.takes.count == 1 ? y0 + h0 : row(c.takes.count - 1).y + h0
            // Fades: what's above the line is turned down.
            for (a, z, real) in [(x, f.0, c.fadeIn), (x + w, f.1, c.fadeOut)] {
                if real > 0.03 {
                    let p = NSBezierPath()
                    p.move(to: CGPoint(x: a, y: yb))
                    p.line(to: CGPoint(x: z, y: y0))
                    p.line(to: CGPoint(x: a, y: y0))
                    p.close()
                    NSColor.textBackgroundColor.withAlphaComponent(0.6).setFill()
                    p.fill()
                    let l = NSBezierPath()
                    l.move(to: CGPoint(x: a, y: yb))
                    l.line(to: CGPoint(x: z, y: y0))
                    ink.withAlphaComponent(0.6).setStroke()
                    l.stroke()
                }
                if w > 26, pointer.map({ abs($0.x - z) < 60 && $0.y < y0 + h0 }) == true || real > 0.03 {
                    let k = NSBezierPath(ovalIn: NSRect(x: z - 5, y: y0 + 4, width: 10, height: 10))
                    NSColor.white.setFill()
                    k.fill()
                    NSColor.black.withAlphaComponent(0.35).setStroke()
                    k.stroke()
                }
            }
            if let g = range, c.takes.count == 1 {
                box(NSRect(x: (c.start + g.lowerBound) * beatW, y: y0, width: (g.upperBound - g.lowerBound) * beatW, height: h0))
            }
        }
        if let k = mark, app?.audioClip != nil {
            NSColor.controlAccentColor.withAlphaComponent(0.8).setFill()
            NSRect(x: k * beatW - 0.5, y: 0, width: 1.5, height: bounds.height).fill(using: .sourceOver)
        }
        if let t = says, let p = pointer { bubble(t, at: CGPoint(x: p.x, y: max(p.y, 40))) }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Recording, \(main?.takes.count ?? 0) take\(main?.takes.count == 1 ? "" : "s")" }
    override var spots: [Spot] {
        guard let c = main, c.takes.count > 1 else { return [] }
        return c.takes.enumerated().map { i, t in
            let h = c.heard(t.id)
            return Spot(speaker(c, i), "\(t.name), \(h == .all ? "heard" : h == .part ? "partly heard" : "silent")", h == .all) {
                [weak self] in
                guard let self else { return }
                self.serial += 1
                self.base = self.s.clips
                self.id = c.id
                self.change { $0.hear(t.id, h != .all) }
            }
        }
    }
}

// MARK: Tuning

struct TuningView: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, hue: Int
    @State private var pitch: [Float] = []
    @State private var notes: [SungNote] = []
    @State private var ready = false
    var body: some View {
        let _ = app.moves
        Timeline(
            app: app,
            state: TuneState(
                clip: clip, voice: voice, notes: notes, goals: notes.map(goal), midi: pitch, ready: ready, key: app.song.key,
                length: app.sectionLength, bar: app.song.barLength, snap: app.snap, hue: hue, playing: app.playing),
            make: { TuneCanvas(app: $0) }
        ) { $0.show($1) }
        .background(Look.well).clipShape(RoundedRectangle(cornerRadius: 7))
        .task(id: "\(clip.id)\(clip.comp)\(clip.takes)\(clip.length)\(clip.denoise ?? 0)\(clip.repair?.hashValue ?? 0)\(app.tuneVoice)") {
            let s = app.engine.store
            let c = clip
            let n = app.tuneVoice
            let t = await Task.detached { s.pitch(c, voice: min(n, max(0, c.voices.count - 1))) }.value
            if Task.isCancelled { return }
            pitch = t.midi
            notes = VoiceAnalysis.notes(t)
            ready = true
        }
    }
    /// The takes being tuned: the ones that take turns, or one that plays along with them.
    private var voice: [AudioClip.Region] {
        let v = clip.voices
        return v.isEmpty ? [] : v[min(app.tuneVoice, v.count - 1)]
    }
    private func goal(_ n: SungNote) -> Double {
        if let e = clip.pins(in: voice).first(where: { abs($0.time - n.start) < 0.05 }) { return e.pitch }
        if !clip.tuning.on { return n.pitch }
        let b = clip.start + (n.start + n.end) / 2 * clip.tempo / 60
        return n.pitch + (Tuner.target(n.pitch, clip.tuning.target, app.song.key, app.context?.chord(at: b)) - n.pitch)
            * clip.tuning.strength
    }
}
struct TuneState: Equatable {
    var clip = AudioClip(name: "", start: 0, length: 1, takes: [], tempo: 120), voice: [AudioClip.Region] = [], notes: [SungNote] = [],
        goals: [Double] = [], midi: [Float] = [], ready = false, key = Key(0, .major), length = 16.0, bar = 4.0, snap = 0.25, hue = 0,
        playing = false
    static func == (a: Self, b: Self) -> Bool {
        a.clip == b.clip && a.voice.map(\.take) == b.voice.map(\.take) && a.notes == b.notes && a.goals == b.goals && a.midi == b.midi
            && a.ready == b.ready && a.key == b.key && a.length == b.length && a.bar == b.bar && a.snap == b.snap && a.hue == b.hue
            && a.playing == b.playing
    }
    /// Whose note is sung there.
    func take(at sec: Double) -> ID? {
        let b = sec * clip.tempo / 60
        return (voice.last { $0.start <= b + 0.02 } ?? voice.first)?.take.id
    }
}

final class TuneCanvas: TimeCanvas {
    private(set) var s = TuneState()
    private(set) var picked = Set<Double>()
    private var grab: Int?, start: [Double: Double] = [:], area: NSRect?, kept = Set<Double>(), wasPicked = false, moves = 0.0
    func show(_ n: TuneState) {
        if n.clip.id != s.clip.id || n.voice.map(\.take.id) != s.voice.map(\.take.id) { picked = [] }
        let first = s.notes.isEmpty && !n.notes.isEmpty
        s = n
        length = n.length
        bar = n.bar
        snap = n.snap
        tint = NSColor(Look.hue(n.hue))
        playing = n.playing
        if first { DispatchQueue.main.async { [weak self] in self?.settle() } }
    }
    private var span: (lo: Double, hi: Double) {
        let p = s.notes.map(\.pitch) + s.goals
        let lo = ((p.min() ?? 55) - 3).rounded(.down)
        let hi = ((p.max() ?? 67) + 4).rounded(.up)
        return hi - lo < 12 ? (lo, lo + 12) : (lo, hi)
    }
    private var rowH: CGFloat { max(18, view.height / CGFloat(span.hi - span.lo)) }
    override func tall(_ h: CGFloat) -> CGFloat { max(h, CGFloat(span.hi - span.lo) * max(18, h / CGFloat(span.hi - span.lo))) }
    private func y(_ m: Double) -> CGFloat { CGFloat(span.hi - m) * rowH - rowH / 2 }
    private func x(_ sec: Double) -> CGFloat { (s.clip.start + sec * s.clip.tempo / 60) * beatW }
    /// Opens where the singing begins, close enough to see single notes. A whole song at once would only be dots.
    private func settle() {
        guard let a = s.goals.min(), let b = s.goals.max() else { return }
        resize()
        let want = view.width / min(length, bar * 8)
        if beatW < want * 0.99 {
            zoom(want / beatW, at: .zero)
            scrollTo(x: x(s.notes[0].start) - 30)
        }
        scrollTo(y: y((a + b) / 2) - view.height / 2)
    }
    private func rect(_ i: Int) -> NSRect {
        let n = s.notes[i]
        let h = rowH * 0.74
        return NSRect(x: x(n.start), y: y(s.goals[i]) - h / 2, width: max(8, x(n.end) - x(n.start) - 1), height: h)
    }
    func find(_ p: CGPoint) -> Int? {
        s.notes.indices.filter { rect($0).insetBy(dx: -4, dy: -5).contains(p) }.min { abs(rect($0).midX - p.x) < abs(rect($1).midX - p.x) }
    }
    override var ruled: Bool { true }
    override var side: CGFloat { 40 }
    override func drawSide(_ z: NSSize, top: CGFloat) {
        let ink = NSColor.labelColor
        for m in Int(span.lo)...Int(span.hi) {
            let root = mod(m - s.key.tonic, 12) == 0
            let y = y(Double(m)) - top
            if y < -rowH || y > z.height + rowH { continue }
            ink.withAlphaComponent([1, 3, 6, 8, 10].contains(mod(m, 12)) ? 0.14 : 0.05).setFill()
            NSRect(x: 0, y: y - rowH / 2, width: z.width - 2, height: rowH - 1).fill(using: .sourceOver)
            let t = NSAttributedString(
                string: Pitch.name(m, flats: s.key.prefersFlats),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: root ? .bold : .medium),
                    .foregroundColor: root ? NSColor.controlAccentColor : ink.withAlphaComponent(s.key.contains(m) ? 0.8 : 0.4),
                ])
            t.draw(at: NSPoint(x: (z.width - 2 - t.size().width) / 2, y: y - t.size().height / 2))
        }
    }
    override func cursor(at p: CGPoint) -> NSCursor { find(p) != nil ? .resizeUpDown : .arrow }
    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        let more = f.contains(.shift) || f.contains(.command)
        area = nil
        grab = find(p)
        if let i = grab {
            let k = s.notes[i].start
            wasPicked = picked.contains(k)
            if more { picked.formSymmetricDifference([k]) } else if !wasPicked { picked = [k] }
            start = [:]
            for j in s.notes.indices where picked.contains(s.notes[j].start) || j == i { start[s.notes[j].start] = s.goals[j] }
        } else {
            if !more { picked = [] }
            kept = picked
        }
    }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard let i = grab else {
            let r = NSRect(x: min(from.x, p.x), y: min(from.y, p.y), width: max(1, abs(p.x - from.x)), height: max(1, abs(p.y - from.y)))
            area = r
            let n = kept.union(s.notes.indices.filter { rect($0).intersects(r) }.map { s.notes[$0].start })
            if n.count > picked.count { haptic() }
            picked = n
            return
        }
        NSCursor.resizeUpDown.set()
        let free = f.contains(.command)
        let g = start[s.notes[i].start] ?? 60
        let raw = g + Double(from.y - p.y) / Double(rowH)
        let to = free ? raw : raw.rounded()
        let d = to - g
        onStep(free ? "\(raw)" : "\(to)") { set(start.mapValues { free ? $0 + d : ($0 + d).rounded() }) }
    }
    /// Pins notes to a pitch, or with nil lets them follow the settings again.
    private func set(_ v: [Double: Double?], _ k: String? = nil) {
        let id = s.clip.id
        let whose = Dictionary(v.keys.map { ($0, s.take(at: $0)) }) { a, _ in a }
        for i in s.notes.indices { if let q = v[s.notes[i].start], let g = q { s.goals[i] = g } }
        app?.editPart(nil, k ?? key) { p, _ in
            guard let c = p.clips.firstIndex(where: { $0.id == id }) else { return }
            if v.values.contains(where: { $0 != nil }), !p.clips[c].tuning.on {
                p.clips[c].tuning.byHand()
                if p.clips[c].stretch == .off { p.clips[c].stretch = .voice }
            }
            for (t, g) in v {
                let own = whose[t] ?? nil
                p.clips[c].tuning.edits.removeAll { abs($0.time - t) < 0.05 && ($0.take == nil || $0.take == own) }
                if let g { p.clips[c].tuning.edits.append(PitchEdit(time: t, pitch: g, take: own)) }
            }
        }
    }
    private func put(back k: Set<Double>) {
        serial += 1
        haptic(.levelChange)
        set(Dictionary(uniqueKeysWithValues: k.map { ($0, Double?.none) }))
    }
    private func edited(_ i: Int) -> Bool { s.clip.pins(in: s.voice).contains { abs($0.time - s.notes[i].start) < 0.05 } }
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        if let i = grab, !moved {
            if clicks % 2 == 0 {
                put(back: [s.notes[i].start])
            } else if wasPicked, !f.contains(.shift), !f.contains(.command) {
                picked = [s.notes[i].start]
            }
        }
        grab = nil
        area = nil
    }
    override func dropSelection() -> Bool {
        if !picked.isEmpty { put(back: picked) }
        return true
    }
    override func beginErase() -> Bool { false }
    override func letGo() -> Bool {
        guard !picked.isEmpty else { return false }
        picked = []
        needsDisplay = true
        return true
    }
    override func pickEverything() -> Bool {
        picked = Set(s.notes.map(\.start))
        needsDisplay = true
        return true
    }
    override func copyOut() -> Bool { true }
    override func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool {
        guard !picked.isEmpty, dy != 0 else { return !picked.isEmpty }
        var v: [Double: Double?] = [:]
        for i in s.notes.indices where picked.contains(s.notes[i].start) {
            v[s.notes[i].start] = fine ? s.goals[i] + Double(dy) * 0.1 : (s.goals[i] + Double(dy)).rounded()
        }
        set(v, "tunenudge")
        needsDisplay = true
        return true
    }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        if let i = find(p) {
            if !picked.contains(s.notes[i].start) { picked = [s.notes[i].start] }
            let k = s.notes.indices.filter { picked.contains(s.notes[$0].start) }
            func each(_ t: String, _ g: @escaping (Int) -> Double?) {
                m.add(t) { [weak self] in
                    guard let self else { return }
                    self.serial += 1
                    self.set(Dictionary(uniqueKeysWithValues: k.map { (self.s.notes[$0].start, g($0)) }))
                }
            }
            m.add("Reset Pitch", on: k.contains(where: edited)) { [weak self] in _ = self?.dropSelection() }
            each("Keep Original Pitch") { [s] in s.notes[$0].pitch }
            m.line()
            each("Up an Octave") { [s] in s.goals[$0] + 12 }
            each("Down an Octave") { [s] in s.goals[$0] - 12 }
            m.line()
        }
        m.add("Select All", on: !s.notes.isEmpty) { [weak self] in _ = self?.pickEverything() }
    }
    override func draw(_ r: NSRect) {
        let ink = NSColor.labelColor
        let (lo, hi) = span
        for m in Int(lo)...Int(hi) {
            let q = NSRect(x: r.minX, y: y(Double(m)) - rowH / 2, width: r.width, height: rowH - 1)
            ink.withAlphaComponent(s.key.contains(m) ? mod(m - s.key.tonic, 12) == 0 ? 0 : 0.02 : 0.075).setFill()
            q.fill(using: .sourceOver)
        }
        grid(r)
        let hot = held ? grab : pointer.flatMap { find($0) }
        for i in s.notes.indices {
            let q = rect(i)
            let on = picked.contains(s.notes[i].start)
            guard q.intersects(r) else { continue }
            let b = NSBezierPath(roundedRect: q, xRadius: 5, yRadius: 5)
            (edited(i) ? NSColor.controlAccentColor : tint).withAlphaComponent(s.clip.tuning.on || on ? 0.7 : 0.35).setFill()
            b.fill()
            if on || hot == i {
                b.lineWidth = on ? 2 : 1.5
                ink.withAlphaComponent(on ? 1 : 0.6).setStroke()
                b.stroke()
            }
        }
        let hop = Double(PitchTrack.hop) / engineRate
        let p = NSBezierPath()
        let i0 = max(0, Int(((Double(r.minX) / Double(beatW)) - s.clip.start) * 60 / s.clip.tempo / hop) - 1)
        var pen = false
        var was: Float = 0
        for i in i0..<max(i0, s.midi.count) {
            let X = x(Double(i) * hop)
            if X > r.maxX + 4 { break }
            let m = s.midi[i]
            if m > 0 {
                let q = CGPoint(x: X, y: y(Double(m)))
                pen && abs(m - was) < 5 ? p.line(to: q) : p.move(to: q)
                pen = true
                was = m
            } else {
                pen = false
            }
        }
        p.lineWidth = 1.5
        ink.withAlphaComponent(0.85).setStroke()
        p.stroke()
        if let a = area { box(a) }
        if let i = hot, s.goals.indices.contains(i) {
            let g = s.goals[i]
            let c = Int(((g - g.rounded()) * 100).rounded())
            bubble(
                Pitch.name(Int(g.rounded()), flats: s.key.prefersFlats) + (c == 0 ? "" : String(format: " %+d cents", c)),
                at: CGPoint(x: rect(i).midX, y: rect(i).minY + 8))
        }
        if !s.ready {
            note("Finding the notes…")
        } else if s.notes.isEmpty {
            note("No clear single pitch here. Tuning works on one voice or instrument at a time.")
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Sung notes, \(s.notes.count)" }
    override var spots: [Spot] {
        s.notes.indices.filter { s.goals.indices.contains($0) }.map { i in
            let n = s.notes[i]
            return Spot(
                rect(i),
                "\(Pitch.name(Int(s.goals[i].rounded()), flats: s.key.prefersFlats)), \(placed(s.clip.start + n.start * s.clip.tempo / 60))\(edited(i) ? ", moved by hand" : "")",
                picked.contains(n.start)
            ) { [weak self] in
                self?.picked = [n.start]
                self?.needsDisplay = true
            }
        }
    }
}
