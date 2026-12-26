import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// How one control changes over the section.
struct AutomationEditor: View {
    @Environment(AppModel.self) private var app
    var track: Track
    private var target: String { valid(app.automating) ? app.automating : "volume" }
    private func valid(_ t: String) -> Bool {
        let q = split(t)
        switch q[0] {
        case "fx": return spec(q) != nil
        case "macro": return macros().contains { $0.0 == t }
        case "send": return app.song.buses.contains { $0.id == q[1] && $0.id != track.id }
        default: return true
        }
    }
    var body: some View {
        let lane = app.automation(track.id).first { $0.target == target }
        // Where nothing is automated the line lies where the control is.
        let pts = (lane?.points ?? []).sorted { $0.beat < $1.beat }.map { p -> AutomationPoint in
            guard p.off == true else { return p }
            var p = p
            p.value = rest()
            p.hold = true
            return p
        }
        let len = app.automationLength
        let name = name(target)
        let _ = app.moves
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Menu(name) {
                    pick("volume", "Volume")
                    pick("pan", "Pan")
                    let m = macros()
                    if !m.isEmpty { Menu("Sound") { ForEach(m, id: \.0) { pick($0.0, $0.1) } } }
                    let b = app.song.buses.filter { $0.id != track.id }
                    if track.kind != .master, !b.isEmpty { Menu("Sends") { ForEach(b) { pick("send.\($0.id)", $0.name) } } }
                    ForEach(track.effects) { e in
                        if let k = EffectKind.find(e.type) {
                            Menu(k.name) {
                                ForEach(k.specs.filter { $0.kind == .linear || $0.kind == .log }) { pick("fx.\(e.id).\($0.id)", $0.name) }
                            }
                        }
                    }
                }.fixedSize().help("What changes over time. A checkmark means it already does.")
                Text(
                    pts.isEmpty
                        ? "Double-click to add a point. Keep holding to draw." : "Drag points or the line. Double-click adds and deletes."
                ).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if app.isTracked {
                    Picker("Record", selection: Bindable(app).autoWrite) {
                        ForEach(AutomationMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .fixedSize().help(
                        "Move any control while the song plays and it's written down. Touch: until you let go. Latch: until the song stops."
                    )
                }
                Menu("Shapes") {
                    Button("Fade In") { put([AutomationPoint(0, 0), AutomationPoint(len, rest())]) }
                    Button("Fade Out") { put([AutomationPoint(0, rest()), AutomationPoint(len, 0)]) }
                    Button("Rise") { put([AutomationPoint(0, 0.15, curve: 0.4), AutomationPoint(len, 0.95)]) }
                    Button("Fall") { put([AutomationPoint(0, 0.95), AutomationPoint(len, 0.15)]) }
                    Button("Pulse Every Beat") {
                        put(
                            (0..<Int(len)).flatMap {
                                [AutomationPoint(Double($0), 0.15), AutomationPoint(Double($0) + 0.98, rest(), hold: true)]
                            })
                    }
                }.fixedSize()
                Button("Clear") { put([]) }.disabled(pts.isEmpty)
            }.menuStyle(.button)
            Timeline(
                app: app,
                state: CurveState(
                    points: pts, rest: rest(), ghosts: ghosts(), length: len, bar: app.song.barLength, snap: app.snap, hue: track.color,
                    playing: app.playing, place: "\(track.id)\(app.isTracked ? "" : app.sectionID ?? "")\(target)", name: name),
                make: { CurveCanvas(app: $0) }
            ) { v, s in
                v.put = { put($0, $1) }
                v.words = { words($0) }
                v.show(s)
            }.background(Look.well).clipShape(RoundedRectangle(cornerRadius: 7))
        }.padding(.horizontal, 16).padding(.bottom, 14)
    }
    private func pick(_ t: String, _ n: String) -> some View {
        Button {
            app.automating = t
        } label: {
            if app.automation(track.id).contains(where: { $0.target == t }) {
                Label(n, systemImage: "checkmark")
            } else {
                Text(n)
            }
        }
    }
    private func macros() -> [(String, String)] {
        guard let s = track.sound else { return [] }
        return (s.sampler != nil ? Preset.userAudio : Library.preset(s.preset)).macros.enumerated().map {
            ("macro.\($0.offset)", $0.element.name)
        }
    }
    private func split(_ t: String) -> [String] { t.split(separator: ".", maxSplits: 2).map(String.init) }
    private func spec(_ q: [String]) -> (EffectSlot, EffectKind, ParamSpec)? {
        guard q.count > 2, let e = track.effects.first(where: { $0.id == q[1] }), let k = EffectKind.find(e.type),
            let s = k.specs.first(where: { $0.id == q[2] })
        else { return nil }
        return (e, k, s)
    }
    private func name(_ t: String) -> String {
        let q = split(t)
        switch q[0] {
        case "pan": return "Pan"
        case "macro": return macros().first { $0.0 == t }?.1 ?? "Sound"
        case "send": return "Send to \(app.song.buses.first { $0.id == q[1] }?.name ?? "Bus")"
        case "fx": return spec(q).map { "\($0.1.name): \($0.2.name)" } ?? "Effect"
        default: return "Volume"
        }
    }
    /// What a height means, in the control's own words.
    private func words(_ v: Double) -> String {
        let q = split(target)
        switch q[0] {
        case "volume": return v < 0.008 ? "−∞ dB" : dB(v * 72 - 60)
        case "send": return Send.text(v * 66 - 60)
        case "pan":
            let p = Int(((v - 0.5) * 200).rounded())
            return p == 0 ? "Center" : p < 0 ? "\(-p) Left" : "\(p) Right"
        case "fx":
            if let s = spec(q)?.2 { return s.text(s.value(Float(v))) }
            return ""
        default: return "\(Int((v * 100).rounded()))%"
        }
    }
    /// The control's normal position, so shapes start from what's already set.
    private func rest() -> Double {
        let q = split(target)
        switch q[0] {
        case "volume": return (track.volume + 60) / 72
        case "pan": return (track.pan + 1) / 2
        case "send": return ((track.sends[q[1]] ?? -60) + 60) / 66
        case "macro":
            if let s = track.sound, let i = Int(q[1]) { return s.macros[i] ?? Double(Library.preset(s.preset).macroDefault(i, s)) }
        case "fx": if let (e, _, sp) = spec(q) { return Double(sp.normalized(Float(e.params[q[2]] ?? Double(sp.def)))) }
        default: break
        }
        return 0.5
    }
    private func ghosts() -> [Ghost] {
        if app.isTracked {
            return app.song.regions(on: track.id).map { Ghost(start: $0.start, length: $0.length, pitch: 0) }
        }
        if track.kind == .instrument {
            let n = app.gridNotes
            let s = app.spans(n)
            return n.compactMap { x in s[NoteKey(x)].map { Ghost(start: $0.start, length: $0.length, pitch: x.pitch) } }
        }
        if track.kind == .drums {
            let len = app.sectionLength
            return (app.section?.parts[track.id]?.lanes ?? []).flatMap { l in
                app.song.rhythm(l.rhythm).map {
                    NoteEdit.repeated($0, to: len).hits.map {
                        Ghost(start: $0.time, length: 0.2, pitch: l.steps.first?.notes.first?.pitch ?? 36)
                    }
                } ?? []
            }
        }
        return (app.section?.parts[track.id]?.clips ?? []).map { Ghost(start: $0.start, length: $0.length, pitch: 0) }
    }
    private func put(_ p: [AutomationPoint], _ key: String? = nil) {
        let t = target
        if app.isTracked {
            app.editTrack(track.id, key.map { "grid-auto" + $0 }, label: "Change Automation") { q in
                var l = (q.automation ?? []).filter { $0.target != t }
                if !p.isEmpty { l.append(AutomationLane(target: t, points: p)) }
                q.automation = l.isEmpty ? nil : l
            }
            return
        }
        app.editPart(track.id, key) { q, _ in
            if p.isEmpty {
                q.automation.removeAll { $0.target == t }
            } else if let i = q.automation.firstIndex(where: { $0.target == t }) {
                q.automation[i].points = p
            } else {
                q.automation.append(AutomationLane(target: t, points: p))
            }
        }
    }
}

struct Ghost: Equatable { var start: Double, length: Double, pitch: Int }
struct CurveState: Equatable {
    var points: [AutomationPoint] = [], rest = 0.5, ghosts: [Ghost] = [], length = 16.0, bar = 4.0, snap = 0.25, hue = 0, playing = false,
        place = "", name = ""
}

final class CurveCanvas: TimeCanvas {
    private(set) var s = CurveState()
    override var wholeSong: Bool { app?.isTracked == true }
    var put: ([AutomationPoint], String?) -> Void = { _, _ in }, words: (Double) -> String = { _ in "" }
    private(set) var picked = Set<Int>()
    private enum Act {
        case none
        case points(Int)
        case line(Int)
        case box(Set<Int>)
        case pen([AutomationPoint])
    }
    private var act = Act.none, base: [AutomationPoint] = [], area: NSRect?, wasPicked = false
    private static var clipboard: [AutomationPoint] = [], until = 0.0
    /// Where the next paste lands: the last empty spot you clicked. Without one, in the bar after what was copied.
    private var mark: Double?
    private let pad: CGFloat = 9
    override var ruled: Bool { true }
    func show(_ n: CurveState) {
        if n.place != s.place {
            picked = []
        } else if n.points.count != s.points.count, !held {
            picked = picked.filter { n.points.indices.contains($0) }
        }
        s = n
        length = n.length
        bar = n.bar
        snap = n.snap
        tint = NSColor(Look.hue(n.hue))
        playing = n.playing
    }
    private func y(_ v: Double) -> CGFloat { pad + (1 - v) * (bounds.height - pad * 2) }
    private func v(_ y: CGFloat) -> Double { min(1, max(0, 1 - (y - pad) / max(1, bounds.height - pad * 2))) }
    private func at(_ p: AutomationPoint) -> CGPoint { CGPoint(x: p.beat * beatW, y: y(p.value)) }
    private var curve: AutomationLane { AutomationLane(target: "", points: s.points) }
    private func dot(_ p: CGPoint) -> Int? {
        s.points.indices.min {
            hypot(at(s.points[$0]).x - p.x, at(s.points[$0]).y - p.y) < hypot(at(s.points[$1]).x - p.x, at(s.points[$1]).y - p.y)
        }.flatMap { hypot(at(s.points[$0]).x - p.x, at(s.points[$0]).y - p.y) < 13 ? $0 : nil }
    }
    /// The stretch of line under the pointer, by the point it starts from; −1 is before the first.
    private func line(_ p: CGPoint) -> Int? {
        guard let q = curve.value(at: p.x / beatW), abs(y(q) - p.y) < 9 else { return nil }
        return s.points.lastIndex { $0.beat <= p.x / beatW } ?? -1
    }

    override func cursor(at p: CGPoint) -> NSCursor { dot(p) != nil ? .openHand : line(p) != nil ? .resizeUpDown : .arrow }
    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        base = s.points
        area = nil
        let more = f.contains(.shift) || f.contains(.command)
        if let i = dot(p) {
            wasPicked = picked.contains(i)
            if more { picked.formSymmetricDifference([i]) } else if !wasPicked { picked = [i] }
            act = .points(i)
            return
        }
        if clicks % 2 == 0, !more {
            let n = AutomationPoint(min(length, max(0, snapped(p.x / beatW, f))), v(p.y))
            base = s.points.filter { abs($0.beat - n.beat) > 0.01 }
            let all = (base + [n]).sorted { $0.beat < $1.beat }
            haptic()
            put(all, key)
            s.points = all
            let i = all.firstIndex { $0.beat == n.beat }!
            picked = [i]
            act = .pen([n])
            return
        }
        if let i = line(p) {
            picked = []
            act = .line(i)
            return
        }
        if !more {
            picked = []
            mark = min(length, max(0, snapped(p.x / beatW, f)))
        }
        act = .box(picked)
    }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        switch act {
        case .none: break
        case .points(let i):
            guard base.indices.contains(i) else { return }
            NSCursor.closedHand.set()
            let set = picked.contains(i) ? picked : [i]
            let mine = set.sorted().map { base[$0] }
            var db = snapped(base[i].beat + (p.x - from.x) / beatW, f) - base[i].beat
            var dv = v(p.y) - v(from.y)
            if f.contains(.shift) { if abs(p.x - from.x) > abs(p.y - from.y) { dv = 0 } else { db = 0 } }
            if abs(p.x - from.x) < 5 { db = 0 }
            let a = mine.first!.beat
            let z = mine.last!.beat
            db = max(-a, min(length - z, db))
            dv = max(-mine.map(\.value).min()!, min(1 - mine.map(\.value).max()!, dv))
            let new = mine.map { q -> AutomationPoint in
                var q = q
                q.beat += db
                q.value += dv
                return q
            }
            // Points swept over give way, and come back if you drag away again.
            let rest = base.enumerated().filter {
                !set.contains($0.offset) && !($0.element.beat <= a && $0.element.beat >= a + db - 0.001)
                    && !($0.element.beat >= z && $0.element.beat <= z + db + 0.001)
            }.map(\.element)
            let all = (rest + new).sorted { $0.beat < $1.beat }
            onStep("\(db)") {}
            s.points = all
            picked = Set(all.indices.filter { new.contains(all[$0]) })
            put(all, key)
            if !picked.contains(i), let k = picked.first(where: { all[$0].beat == base[i].beat + db }) {
                grabbed = k
            } else {
                grabbed = all.firstIndex { abs($0.beat - base[i].beat - db) < 1e-9 }
            }
        case .line(let i):
            NSCursor.resizeUpDown.set()
            var q = base
            if f.contains(.option), base.indices.contains(i) {
                q[i].curve = min(1, max(-1, base[i].curve + (from.y - p.y) / 70))
                q[i].hold = false
            } else {
                let ends = [i, i + 1].filter { q.indices.contains($0) }
                let d = v(p.y) - v(from.y)
                let lo = ends.map { q[$0].value }.min() ?? 0
                let hi = ends.map { q[$0].value }.max() ?? 0
                for k in ends { q[k].value += max(-lo, min(1 - hi, d)) }
            }
            s.points = q
            put(q, key)
        case .box(let kept):
            mark = nil
            let r = NSRect(x: min(from.x, p.x), y: min(from.y, p.y), width: max(1, abs(p.x - from.x)), height: max(1, abs(p.y - from.y)))
            area = r
            let n = kept.union(s.points.indices.filter { r.contains(at(s.points[$0])) })
            if n.count > picked.count { haptic() }
            picked = n
        case .pen(var ink):
            let b = min(length, max(0, p.x / beatW))
            let q = AutomationPoint(b, v(p.y))
            if abs(p.x - from.x) < 7, ink.count == 1 {
                ink[0].value = q.value
            } else {
                NSCursor.crosshair.set()
                if let l = ink.last, b < l.beat, b < ink[0].beat {
                    ink.insert(q, at: 0)
                } else {
                    let first = ink[0].beat
                    ink.removeAll { $0.beat >= b && $0.beat > first }
                    ink.append(q)
                }
            }
            act = .pen(ink)
            let line = ink.simplified()
            let lo = line.first!.beat
            let hi = line.last!.beat
            let all = (base.filter { $0.beat < lo - 0.01 || $0.beat > hi + 0.01 } + line).sorted { $0.beat < $1.beat }
            s.points = all
            picked = Set(all.indices.filter { all[$0].beat >= lo && all[$0].beat <= hi })
            put(all, key)
        }
    }
    private var grabbed: Int?
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        if case .points(let i) = act, !moved {
            if clicks % 2 == 0 { remove([i]) } else if wasPicked, !f.contains(.shift), !f.contains(.command) { picked = [i] }
        }
        if case .pen(let k) = act, k.count > 1 { picked = [] }
        act = .none
        area = nil
        grabbed = nil
        base = []
    }
    private func remove(_ k: Set<Int>) {
        let q = s.points.enumerated().filter { !k.contains($0.offset) }.map(\.element)
        picked = []
        s.points = q
        put(q, key)
        haptic(.levelChange)
        needsDisplay = true
    }
    override func erase(at p: CGPoint) { if let i = dot(p) { remove([i]) } }
    override func dropSelection() -> Bool {
        guard !picked.isEmpty else { return false }
        serial += 1
        remove(picked)
        return true
    }
    override func letGo() -> Bool {
        guard !picked.isEmpty else { return false }
        picked = []
        needsDisplay = true
        return true
    }
    override func pickEverything() -> Bool {
        picked = Set(s.points.indices)
        needsDisplay = true
        return true
    }
    override func nudge(_ dx: Int, _ dy: Int, fine: Bool) -> Bool {
        guard !picked.isEmpty else { return false }
        var q = s.points
        let lo = picked.min()!
        let hi = picked.max()!
        let step = fine ? 1.0 / 96 : snap
        let a = lo > 0 ? q[lo - 1].beat : 0
        let b = hi + 1 < q.count ? q[hi + 1].beat : length
        let d = max(a - q[lo].beat, min(b - q[hi].beat, Double(dx) * step))
        for i in picked {
            q[i].beat += d
            q[i].value = min(1, max(0, q[i].value + Double(dy) * (fine ? 0.005 : 0.02)))
        }
        s.points = q
        put(q, "autonudge")
        needsDisplay = true
        return true
    }
    override func copyOut() -> Bool {
        let p = picked.sorted().map { s.points[$0] }
        if let a = p.first?.beat {
            Self.clipboard = p.map {
                var q = $0
                q.beat -= a
                return q
            }
            Self.until = ((p.last!.beat + 0.01) / bar).rounded(.up) * bar + a - (a / bar + 0.001).rounded(.down) * bar
            mark = nil
        }
        return true
    }
    override func pasteIn() -> Bool {
        guard let w = Self.clipboard.last?.beat else { return true }
        let b = mark ?? Self.until
        guard b < length - 0.001 else {
            app?.notice = "There's no room there. Click where the points should start, then paste."
            return true
        }
        mark = nil
        let new = Self.clipboard.map { q -> AutomationPoint in
            var q = q
            q.beat += b
            return q
        }.filter { $0.beat <= length }
        let all = (s.points.filter { $0.beat < b - 0.01 || $0.beat > b + w + 0.01 } + new).sorted { $0.beat < $1.beat }
        serial += 1
        s.points = all
        picked = Set(all.indices.filter { new.contains(all[$0]) })
        put(all, key)
        needsDisplay = true
        return true
    }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        if let i = dot(p) {
            if !picked.contains(i) { picked = [i] }
            m.add("Delete") { [weak self] in _ = self?.dropSelection() }
            m.line()
        } else {
            m.add("Add Point Here") { [weak self] in
                guard let self else { return }
                self.serial += 1
                let n = AutomationPoint(min(self.length, max(0, self.snapped(p.x / self.beatW, []))), self.v(p.y))
                self.put((self.s.points.filter { abs($0.beat - n.beat) > 0.01 } + [n]).sorted { $0.beat < $1.beat }, self.key)
            }
            m.line()
        }
        if s.points.count > 1, let i = s.points.lastIndex(where: { $0.beat <= p.x / beatW + 0.001 }), i + 1 < s.points.count {
            func set(_ t: String, _ on: Bool, _ g: @escaping (inout AutomationPoint) -> Void) {
                m.add(t, check: on) { [weak self] in
                    guard let self, self.s.points.indices.contains(i) else { return }
                    self.serial += 1
                    var q = self.s.points
                    g(&q[i])
                    self.put(q, self.key)
                }
            }
            let a = s.points[i]
            set("Straight Line", !a.hold && a.curve == 0) {
                $0.hold = false
                $0.curve = 0
            }
            set("Slow Start", !a.hold && a.curve < 0) {
                $0.hold = false
                $0.curve = -0.5
            }
            set("Fast Start", !a.hold && a.curve > 0) {
                $0.hold = false
                $0.curve = 0.5
            }
            set("Hold, Then Jump", a.hold) { $0.hold = true }
            m.line()
        }
        let at = snapped(p.x / beatW, [])
        m.add("Copy", on: !picked.isEmpty) { [weak self] in _ = self?.copyOut() }
        m.add("Paste", on: !Self.clipboard.isEmpty) { [weak self] in
            self?.mark = at
            _ = self?.pasteIn()
        }
        m.add("Select All", on: !s.points.isEmpty) { [weak self] in _ = self?.pickEverything() }
    }
    override func draw(_ r: NSRect) {
        grid(r)
        let ink = NSColor.labelColor
        // The part's own notes, faintly, so you can see what you're shaping.
        if let lo = s.ghosts.map(\.pitch).min(), let hi = s.ghosts.map(\.pitch).max() {
            ink.withAlphaComponent(0.09).setFill()
            let h = bounds.height
            let u = min(9, (h - 40) / CGFloat(hi - lo + 1))
            for g in s.ghosts {
                let q = NSRect(
                    x: g.start * beatW, y: hi == lo && g.pitch == 0 ? 6 : h / 2 + (CGFloat(hi + lo) / 2 - CGFloat(g.pitch)) * u - u / 2,
                    width: max(2, g.length * beatW - 1), height: hi == lo && g.pitch == 0 ? h - 12 : max(2, u - 1))
                if q.intersects(r) { NSBezierPath(roundedRect: q, xRadius: 2, yRadius: 2).fill() }
            }
        }
        guard !s.points.isEmpty else {
            let p = NSBezierPath()
            p.move(to: CGPoint(x: r.minX, y: y(s.rest)))
            p.line(to: CGPoint(x: r.maxX, y: y(s.rest)))
            p.setLineDash([5, 4], count: 2, phase: r.minX.truncatingRemainder(dividingBy: 9))
            p.lineWidth = 1.5
            tint.withAlphaComponent(0.6).setStroke()
            p.stroke()
            if let q = pointer { bubble(words(v(q.y)), at: q) }
            return
        }
        let c = curve
        let p = NSBezierPath()
        var x = max(0, r.minX - 2)
        let end = min(length * beatW, r.maxX + 2)
        p.move(to: CGPoint(x: x, y: y(c.value(at: x / beatW)!)))
        while x < end {
            x = min(end, x + 1.5)
            p.line(to: CGPoint(x: x, y: y(c.value(at: x / beatW)!)))
        }
        let f = p.copy() as! NSBezierPath
        f.line(to: CGPoint(x: end, y: bounds.height))
        f.line(to: CGPoint(x: max(0, r.minX - 2), y: bounds.height))
        f.close()
        tint.withAlphaComponent(0.15).setFill()
        f.fill()
        let hot = held ? nil : pointer.flatMap { dot($0) }
        let onLine = !held && hot == nil && pointer.flatMap { line($0) } != nil
        p.lineWidth = onLine ? 3 : 2
        tint.setStroke()
        p.stroke()
        for (i, a) in s.points.enumerated() {
            let q = at(a)
            let on = picked.contains(i)
            let k: CGFloat = on || hot == i ? 6.5 : 5
            let o = NSBezierPath(ovalIn: NSRect(x: q.x - k, y: q.y - k, width: k * 2, height: k * 2))
            (on ? NSColor.controlAccentColor : .labelColor).setFill()
            o.fill()
            if on {
                NSColor.white.setStroke()
                o.lineWidth = 1.5
                o.stroke()
            }
        }
        if let a = area { box(a) }
        if let k = mark, !Self.clipboard.isEmpty, picked.isEmpty {
            NSColor.controlAccentColor.withAlphaComponent(0.8).setFill()
            NSRect(x: k * beatW - 0.5, y: r.minY, width: 1.5, height: r.height).fill(using: .sourceOver)
        }
        if let i = held ? grabbed ?? (picked.count == 1 ? picked.first : nil) : hot, s.points.indices.contains(i) {
            bubble(words(s.points[i].value), at: at(s.points[i]))
        } else if onLine
            || {
                if case .line = act, held { return true }
                return false
            }(), let q = pointer, let w = c.value(at: q.x / beatW)
        {
            bubble(words(w), at: CGPoint(x: q.x, y: y(w)))
        } else if case .pen = act, let q = pointer {
            bubble(words(v(q.y)), at: q)
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "\(s.name) over time, \(s.points.count) points" }
    override var spots: [Spot] {
        s.points.enumerated().map { i, p in
            let q = at(p)
            return Spot(NSRect(x: q.x - 8, y: q.y - 8, width: 16, height: 16), "\(words(p.value)), \(placed(p.beat))", picked.contains(i)) {
                [weak self] in
                self?.picked = [i]
                self?.needsDisplay = true
            }
        }
    }
}
