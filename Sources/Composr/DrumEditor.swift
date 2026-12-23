import SwiftUI
import AppKit
import ComposrCore
import ComposrEngine
import UniformTypeIdentifiers

/// The beat: a row per drum, a box per step.
struct DrumEditor: View {
    @Environment(AppModel.self) private var app
    static let gap: CGFloat = 6
    var body: some View {
        let lanes = app.part?.lanes ?? [], len = app.drumLength, _ = app.moves
        if lanes.isEmpty {
            VStack(spacing: 14) {
                Text("Start a beat").font(.title2.weight(.semibold))
                HStack(spacing: 10) { Button("Use a Pattern") { app.stepIdea(1); if !app.playing { app.play(from: 0) } }.buttonStyle(.borderedProminent); Button { app.record() } label: { Label("Record", systemImage: "record.circle") } }.controlSize(.large)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { g in
                let h = min(76, max(34, (g.size.height - 60) / CGFloat(lanes.count) - Self.gap)), all = CGFloat(lanes.count) * (h + Self.gap)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(spacing: Self.gap) { ForEach(lanes) { DrumName(lane: $0, height: h) } }.frame(width: 104)
                            Timeline(app: app, state: DrumState(rows: lanes.map { l in DrumState.Row(id: l.id, name: l.name, pitch: l.steps.first?.notes.first?.pitch ?? 36, rhythm: app.song.rhythm(l.rhythm).map { NoteEdit.repeated($0, to: len) } ?? Rhythm(name: "", length: len), muted: l.muted) }, height: h, length: len, bar: app.song.barLength, hue: app.track?.color ?? 0, playing: app.playing, live: app.recording == .notes ? app.liveNotes : []), make: { DrumCanvas(app: $0) }) { $0.show($1) }.frame(height: all)
                        }
                        AddDrums()
                    }.padding(.horizontal, 16).padding(.bottom, 16)
                }
            }
        }
    }
}
struct DrumName: View {
    @Environment(AppModel.self) private var app
    var lane: Lane, height: CGFloat
    @State private var over = false
    var body: some View {
        let pad = lane.steps.first?.notes.first?.pitch ?? 36, own = app.track?.sound?.pads?[pad]
        HStack(spacing: 6) {
            Text(lane.name).lineLimit(1).foregroundStyle(lane.muted ? .secondary : .primary); if own != nil { Image(systemName: "waveform").font(.caption).foregroundStyle(.tint).help("Plays your own sound") }; Spacer(minLength: 0)
            if app.keysOpen || app.recording != nil { Text(Keys.padLabel(pad)).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
            Button(lane.muted ? "Unmute" : "Mute", systemImage: "speaker.slash.fill") { app.editLane(lane.id) { $0.muted.toggle() } }.labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small).foregroundStyle(lane.muted ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary)).help(lane.muted ? "Unmute" : "Mute")
        }.frame(height: height).contentShape(Rectangle()).background { if over { RoundedRectangle(cornerRadius: 6).fill(.tint.opacity(0.2)) } }.onDrop(of: [.fileURL], isTargeted: $over) { items in guard let i = items.first else { return false }; _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in app.usePad(u, pad, lane.name) } } }; return true }.onTapGesture { app.laneID = lane.id; app.engine.audition(app.trackID ?? "", pad, 0.9) }.help("Click to hear it. Drop a sound file here to use it instead.")
            .contextMenu {
                Button("Remove \(lane.name)") { app.editPart { p, _ in p.lanes.removeAll { $0.id == lane.id } } }; Button("Clear") { app.editDrum(lane.id) { $0.hits = [] } }; Button(lane.muted ? "Unmute" : "Mute") { app.editLane(lane.id) { $0.muted.toggle() } }; Divider()
                Button("Use Your Own Sound…") { app.pickPad(pad, lane.name) }; if own != nil { Button("Back to the Kit's Sound") { app.editTrack(label: "Use Kit Sound") { $0.sound?.pads?[pad] = nil } } }; Divider()
                Menu("Change To") { ForEach(DrumKit.slots, id: \.0) { s in Button(s.1) { app.editLane(lane.id) { $0.steps = [NoteStep([s.0])]; $0.name = s.1 } } } }
                Menu("Fill Every") { ForEach([(1, "Beat"), (2, "1/8 Note"), (4, "1/16 Note")], id: \.0) { n in Button(n.1) { app.editDrum(lane.id) { r in r.hits = stride(from: 0.0, to: r.length - 0.01, by: 1 / Double(n.0)).map { t in r.hits.first { abs($0.time - t) < 0.05 } ?? Hit(t, velocity: abs(t - t.rounded()) < 0.01 ? 0.85 : 0.6) } } } } }
                Menu("Ready-Made Rhythm") { ForEach(["Kick", "Snare", "Hats", "Pulse", "Syncopated"], id: \.self) { c in Menu(c) { ForEach(RhythmLibrary.all.filter { $0.category == c }) { q in Button(q.name) { app.editDrum(lane.id) { x in let m = NoteEdit.repeated(q.make(), to: x.length); x.hits = m.hits; x.grid = m.grid } } } } } }
                Button("Tap This Rhythm") { app.laneID = lane.id; app.beginTap() }
            }
    }
}
/// The sounds people reach for next, then the rest.
struct AddDrums: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let have = Set((app.part?.lanes ?? []).compactMap { $0.steps.first?.notes.first?.pitch }), rest = DrumKit.slots.filter { !have.contains($0.0) }
        let next = [39, 46, 70, 49, 41, 48].compactMap { p in rest.first { $0.0 == p } }.prefix(4)
        HStack(spacing: 14) {
            Text("Add").foregroundStyle(.secondary)
            ForEach(next, id: \.0) { s in Button(s.1) { app.addDrum(s.0, s.1) }.buttonStyle(.link) }
            if rest.count > next.count { Menu("More") { ForEach(rest, id: \.0) { s in Button(s.1) { app.addDrum(s.0, s.1) } } }.menuStyle(.borderlessButton).fixedSize() }
            Spacer(minLength: 0)
        }.font(.callout)
    }
}

struct DrumState: Equatable {
    struct Row: Equatable { var id: ID, name: String, pitch: Int, rhythm: Rhythm, muted: Bool }
    var rows: [Row] = [], height: CGFloat = 40, length = 4.0, bar = 4.0, hue = 0, playing = false, live: [GridNote] = []
}

/// Click a box to add or take away. Paint along a row. Drag a hit sideways to move it, up and down for strength.
final class DrumCanvas: TimeCanvas {
    private(set) var s = DrumState()
    private enum Act { case none, paint, hit, move, strength }
    private var act = Act.none, row = 0, hit = 0, base: [Hit] = [], last = 0, seen = Set<Int>(), shown: Double?
    func show(_ n: DrumState) { s = n; length = n.length; bar = n.bar; snap = 0.25; tint = NSColor(Look.hue(n.hue)); playing = n.playing }
    override var headBeat: Double? { super.headBeat.map { $0.truncatingRemainder(dividingBy: max(0.25, length)) } }
    private var pitchY: CGFloat { s.height + DrumEditor.gap }
    private func top(_ i: Int) -> CGFloat { CGFloat(i) * pitchY }
    private func stepW(_ r: Rhythm) -> CGFloat { r.grid * beatW }
    private func step(_ x: CGFloat, _ r: Rhythm) -> Int { min(r.stepCount - 1, max(0, Int(x / stepW(r)))) }
    private func rowAt(_ y: CGFloat) -> Int? { let i = Int(y / pitchY); return y >= 0 && s.rows.indices.contains(i) && y - top(i) <= s.height + 3 ? i : nil }
    private func box(_ i: Int, _ k: Int) -> NSRect { let w = stepW(s.rows[i].rhythm), g: CGFloat = w > 12 ? 1.5 : 0.75; return NSRect(x: CGFloat(k) * w + g, y: top(i), width: w - g * 2, height: s.height) }
    private func body(_ i: Int, _ h: Hit) -> NSRect { let b = box(i, min(s.rows[i].rhythm.stepCount - 1, Int((h.time / s.rows[i].rhythm.grid).rounded()))), t = b.height * (0.3 + 0.7 * h.velocity); return NSRect(x: b.minX, y: b.maxY - t, width: b.width, height: t) }
    private func index(_ i: Int, _ k: Int) -> Int? { s.rows[i].rhythm.hitIndex(atStep: k) }
    /// The upper edge of a hit is its strength, and can be grabbed.
    private func edge(_ p: CGPoint) -> Bool { guard let i = rowAt(p.y), let h = index(i, step(p.x, s.rows[i].rhythm)) else { return false }; return abs(p.y - body(i, s.rows[i].rhythm.hits[h]).minY) < 5 }
    override func cursor(at p: CGPoint) -> NSCursor { edge(p) ? .resizeUpDown : .arrow }
    private func put(_ h: [Hit]) { s.rows[row].rhythm.hits = h; let id = s.rows[row].id; app?.editDrum(id, key) { $0.hits = h } }
    private func hear(_ v: Double) { if let a = app, !a.playing { a.engine.audition(a.trackID ?? "", s.rows[row].pitch, v) } }
    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        act = .none; shown = nil; guard let i = rowAt(p.y) else { return }; row = i; let r = s.rows[i].rhythm, k = step(p.x, r); base = r.hits; app?.laneID = s.rows[i].id; last = k; seen = [k]
        if let h = index(i, k) { hit = h; act = .hit } else { act = .paint; haptic(); hear(0.85); put((base + [Hit(Double(k) * r.grid, velocity: f.contains(.shift) ? 1 : 0.8)]).sorted { $0.time < $1.time }) }
    }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard s.rows.indices.contains(row) else { return }; let r = s.rows[row].rhythm, k = step(p.x, r), dx = p.x - from.x, dy = p.y - from.y
        switch act {
        case .none: break
        case .paint:
            guard k != last else { return }; var h = r.hits
            // A quick stroke passes over steps without stopping on them; they count too.
            for j in min(k, last)...max(k, last) where seen.insert(j).inserted && !h.contains(where: { Int(($0.time / r.grid).rounded()) == j }) { h.append(Hit(Double(j) * r.grid, velocity: 0.8)) }
            last = k; haptic(); put(h.sorted { $0.time < $1.time })
        case .hit: if (edge(from) && abs(dy) > 4) || (abs(dy) > 7 && abs(dy) > abs(dx) * 1.3) { act = .strength; pull(p, f) } else if abs(dx) > max(8, stepW(r) * 0.55) { act = .move; pull(p, f) }
        case .move:
            let o = base[hit], a = Int((o.time / r.grid).rounded()), to = min(r.stepCount - 1, max(0, a + Int((dx / stepW(r)).rounded()))), copy = f.contains(.option); (copy ? NSCursor.dragCopy : .closedHand).set()
            onStep("\(to)\(copy)") { var n = o; n.time = max(0, o.time + Double(to - a) * r.grid); put((base.enumerated().filter { (copy || $0.offset != hit) && Int(($0.element.time / r.grid).rounded()) != to }.map(\.element) + [n]).sorted { $0.time < $1.time }) }
        case .strength: NSCursor.resizeUpDown.set(); let v = min(1, max(0.08, base[hit].velocity - dy / max(60, s.height * 1.4))); shown = v; onStep("\(Int(v * 10))") {}; var h = base; h[hit].velocity = v; put(h)
        }
    }
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        if case .hit = act { haptic(.levelChange); var h = base; h.remove(at: hit); put(h) } else if case .strength = act { hear(shown ?? 0.8) }
        act = .none; shown = nil
    }
    override func erase(at p: CGPoint) { guard let i = rowAt(p.y), let h = index(i, step(p.x, s.rows[i].rhythm)) else { return }; row = i; var q = s.rows[i].rhythm.hits; q.remove(at: h); haptic(.levelChange); put(q); needsDisplay = true }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        guard let i = rowAt(p.y) else { return }; let r = s.rows[i].rhythm, k = step(p.x, r)
        func edit(_ t: String, check: Bool = false, to n: NSMenu? = nil, _ g: @escaping (inout [Hit]) -> Void) { (n ?? m).add(t, check: check) { [weak self] in guard let self else { return }; self.serial += 1; self.row = i; var h = self.s.rows[i].rhythm.hits; g(&h); self.put(h.sorted { $0.time < $1.time }); self.needsDisplay = true } }
        if let h = index(i, k) {
            let o = r.hits[h]; edit("Delete") { $0.remove(at: h) }; m.line()
            m.sub("Strength") { n in for (t, v) in [("Ghost", 0.3), ("Soft", 0.5), ("Normal", 0.8), ("Accent", 1.0)] { edit(t, check: abs(o.velocity - v) < 0.05, to: n) { $0[h].velocity = v } } }
            m.sub("Roll") { n in for q in [1, 2, 3, 4, 6, 8] { edit(q == 1 ? "Single Hit" : "\(q) Quick Hits", check: o.roll == q, to: n) { $0[h].roll = q } } }
            m.sub("Plays") { n in for c in [1.0, 0.75, 0.5, 0.25] { edit(c == 1 ? "Every Time" : "\(Int(c * 100))% of the Time", check: o.chance == c, to: n) { $0[h].chance = c } } }
        } else { edit("Add a Hit") { $0.append(Hit(Double(k) * r.grid)) } }
        if s.length > s.bar + 0.01 {
            // Beats are built a bar at a time: copy this one over the others.
            m.line(); let b = Int(p.x / beatW / s.bar)
            m.add("Copy Bar \(b + 1) to Every Bar") { [weak self] in guard let self, let a = self.app else { return }; self.serial += 1; let k = self.key, L = self.s.bar, all = self.s.length; for q in self.s.rows { a.editDrum(q.id, k) { r in let one = r.hits.filter { $0.time >= Double(b) * L - 0.001 && $0.time < Double(b + 1) * L - 0.001 }; r.hits = (0..<Int((all / L).rounded(.up))).flatMap { n in one.map { var h = $0; h.time += Double(n - b) * L; return h } }.filter { $0.time < all - 0.01 } } } }
        }
    }
    override func draw(_ r: NSRect) {
        let ink = NSColor.labelColor, spot = held ? nil : pointer
        for (i, q) in s.rows.enumerated() where NSRect(x: r.minX, y: top(i), width: r.width, height: s.height).intersects(r) {
            let w = stepW(q.rhythm), per = max(1, Int((1 / q.rhythm.grid).rounded())), inBar = max(1, Int((s.bar / q.rhythm.grid).rounded())), dim: CGFloat = q.muted ? 0.4 : 1, over = spot.flatMap { p in rowAt(p.y) == i ? step(p.x, q.rhythm) : nil }
            for k in max(0, Int(r.minX / w))...min(q.rhythm.stepCount - 1, max(0, Int(r.maxX / w))) { let b = box(i, k), rad = min(5, w * 0.2); (over == k ? tint.withAlphaComponent(0.25) : ink.withAlphaComponent((k / per) % 2 == 0 ? 0.1 : 0.055)).setFill(); NSBezierPath(roundedRect: b, xRadius: rad, yRadius: rad).fill(); if k > 0, k % inBar == 0 { ink.withAlphaComponent(0.5).setFill(); NSRect(x: b.minX - 2.5, y: b.minY, width: 2, height: b.height).fill(using: .sourceOver) } }
            for h in q.rhythm.hits { let b = body(i, h), rad = min(5, w * 0.2); tint.withAlphaComponent((h.chance < 1 ? 0.45 : 0.5 + 0.5 * h.velocity) * dim).setFill(); NSBezierPath(roundedRect: b, xRadius: rad, yRadius: rad).fill(); if h.roll > 1 { NSColor.black.withAlphaComponent(0.6).setFill(); for k in 1..<h.roll { NSRect(x: b.minX + b.width * CGFloat(k) / CGFloat(h.roll) - 0.75, y: b.minY, width: 1.5, height: b.height).fill(using: .sourceOver) } } }
            if let k = over, let h = index(i, k), w > 16 { let b = body(i, q.rhythm.hits[h]); NSColor.white.withAlphaComponent(0.9).setFill(); NSBezierPath(roundedRect: NSRect(x: b.midX - min(9, b.width * 0.3), y: b.minY + 2.5, width: min(18, b.width * 0.6), height: 2.5), xRadius: 1.2, yRadius: 1.2).fill() }
            NSColor.systemRed.setFill(); for n in s.live where n.pitch == q.pitch { NSBezierPath(roundedRect: NSRect(x: n.time.truncatingRemainder(dividingBy: s.length) * beatW - 2, y: top(i) + 2, width: 5, height: s.height - 4), xRadius: 2, yRadius: 2).fill() }
        }
        if let v = shown, let p = pointer { bubble("\(Int((v * 100).rounded()))%", at: CGPoint(x: from.x, y: min(p.y, top(row) + s.height))) }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Beat, \(s.rows.map { "\($0.name) \($0.rhythm.pattern)" }.joined(separator: ", "))" }
}
