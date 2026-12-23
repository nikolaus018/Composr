import SwiftUI
import ComposrCore
import ComposrEngine

/// Pick sounds while the music plays; arrow keys move through the list.
struct SoundBrowser: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var category: String?
    @State private var tag: String?
    @FocusState private var list: Bool
    var body: some View {
        let drums = app.track?.kind == .drums, cat = category ?? (drums ? "Drums" : nil), found = Library.search(query, category: cat, tag: tag).filter { category != nil || drums || !$0.isDrums || !query.isEmpty }, now = app.track?.sound?.sampler == nil ? app.track?.sound?.preset : nil
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("Sounds").heading(); Spacer(); Button { app.browser = false } label: { Image(systemName: "xmark") }.buttonStyle(Soft(compact: true)).accessibilityLabel("Close sounds") }
            TextField("Search \(Library.presets.count) sounds", text: $query).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 9).frame(height: 30).well()
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { Button("All") { category = nil }.buttonStyle(Soft(on: cat == nil, compact: true)); ForEach(Library.categories, id: \.self) { c in Button(c) { category = c }.buttonStyle(Soft(on: cat == c, compact: true)) } } }
            Menu(tag.map { "Style: \($0)" } ?? "Any style") { Button("Any style") { tag = nil }; ForEach(Library.tags, id: \.self) { t in Button(t) { tag = t } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize()
            ScrollViewReader { sv in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(found) { p in
                            Button { list = true; app.choose(p) } label: {
                                HStack { VStack(alignment: .leading, spacing: 1) { Text(p.name).font(.system(size: 12.5, weight: .medium)); Text(p.tags.prefix(4).joined(separator: ", ")).font(.system(size: 10.5)).opacity(0.65).lineLimit(1) }; Spacer(); if cat == nil { Text(p.category).font(.system(size: 10.5)).opacity(0.6) } }
                                    .padding(.horizontal, 9).padding(.vertical, 5).foregroundStyle(p.name == now ? Color.black.opacity(0.85) : Look.text).background(p.name == now ? Look.hue(app.track?.color ?? 0) : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                            }.buttonStyle(Plain()).id(p.name).accessibilityAddTraits(p.name == now ? .isSelected : [])
                        }
                        if found.isEmpty { Text("Nothing matches. Try a style like lofi, epic or 80s.").label().padding(.top, 20) }
                    }
                }.focusable().focusEffectDisabled().focused($list).onMoveCommand { d in guard d == .up || d == .down, !found.isEmpty else { return }; let i = found.firstIndex { $0.name == now } ?? -1, j = min(found.count - 1, max(0, i + (d == .down ? 1 : -1))); app.choose(found[j]); sv.scrollTo(found[j].name) }
            }
            Text(app.playing ? "Click through sounds while your part plays." : "Press play to hear sounds in context.").label()
        }.padding(12).background(Look.panel).overlay(alignment: .leading) { Look.line.frame(width: 1) }
    }
}

struct SoundEditor: View {
    @Environment(AppModel.self) private var app
    @State private var full = false
    @State private var pad = 36
    var body: some View {
        if let t = app.track, let s = t.sound {
            let p = s.sampler != nil ? Preset.userAudio : Library.preset(s.preset), v = p.resolve(s), tint = Look.hue(t.color)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(s.sampler != nil ? app.song.files.first { $0.id == s.sampler!.file }?.name ?? "Your audio" : s.preset).font(.system(size: 17, weight: .semibold))
                            Text(p.engineName == p.category ? p.category : "\(p.category), \(p.engineName == "FM" ? "FM" : p.engineName.lowercased())").label()
                            HStack { Button("Change sound") { app.browser = true }.buttonStyle(Soft()); if !s.params.isEmpty || !s.macros.isEmpty { Button("Reset") { app.editTrack { $0.sound?.params = [:]; $0.sound?.macros = [:] } }.buttonStyle(Soft()) } }
                            Text("Preset \(app.midiDevices.isEmpty ? "" : "· knobs on \(app.midiDevices[0]) move these controls")").label().opacity(app.midiDevices.isEmpty ? 0 : 1)
                        }.frame(width: 210, alignment: .leading)
                        HStack(spacing: 14) {
                            ForEach(Array(p.macros.enumerated()), id: \.1.id) { i, m in
                                let d = Double(p.macroDefault(i, s)), x = s.macros[i] ?? d, sp = p.specs.first { $0.id == m.targets[0].param }
                                Knob(name: m.name, value: x, reset: d, text: sp.map { $0.text($0.value(Float(x))) } ?? "", tint: tint, size: 58, learn: "macro.\(i)") { app.setMacro(i, $0) }
                            }
                            if let bus = app.song.buses.first { let db = t.sends[bus.id] ?? -60; Knob(name: bus.name, value: (db + 60) / 66, reset: 40.0 / 66, text: db <= -59 ? "Off" : String(format: "%.0f dB", db), tint: tint, size: 58) { n in app.editTrack(nil, "send") { $0.sends[bus.id] = n < 0.01 ? nil : n * 66 - 60 } } }
                        }
                        Spacer(minLength: 0)
                    }.card(14)
                    if let sm = s.sampler { SamplerCard(source: sm, tint: tint) }
                    if p.isDrums {
                        HStack(alignment: .top, spacing: 12) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 5)], spacing: 5) { ForEach(DrumKit.slots, id: \.0) { q in Button { pad = q.0; app.engine.audition(t.id, q.0, 0.85) } label: { Text(q.1).frame(maxWidth: .infinity, minHeight: 24) }.buttonStyle(Soft(on: pad == q.0, tint: tint)) } }
                            VStack(alignment: .leading, spacing: 10) { Text(DrumKit.slots.first { $0.0 == pad }?.1 ?? "").heading(); HStack(spacing: 12) { ForEach(p.specs.filter { $0.id.hasPrefix("p\(pad).") }) { sp in ParamKnob(spec: sp, value: v[sp.id] ?? sp.def, tint: tint, def: p.params[sp.id]) { app.setParam(sp.id, $0) } } } }.card()
                        }
                    } else {
                        Button { full.toggle() } label: { Label(full ? "Hide the full instrument" : "Show the full instrument", systemImage: full ? "chevron.down" : "chevron.right") }.buttonStyle(Soft())
                        if full {
                            let groups = p.specs.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
                            Wrap(spacing: 10) { ForEach(groups, id: \.self) { g in VStack(alignment: .leading, spacing: 10) { Text(g).heading(); Wrap(spacing: 8) { ForEach(p.specs.filter { $0.group == g }) { sp in ParamKnob(spec: sp, value: v[sp.id] ?? sp.def, tint: tint, def: p.params[sp.id]) { app.setParam(sp.id, $0) } } } }.card().frame(maxWidth: 470, alignment: .leading) } }
                        }
                    }
                }.padding(.horizontal, 14).padding(.bottom, 14)
            }
        }
    }
}
struct SamplerCard: View {
    @Environment(AppModel.self) private var app
    var source: SamplerSource, tint: Color
    @State private var peaks: [Float] = []
    var body: some View {
        let secs = app.song.files.first { $0.id == source.file }?.seconds ?? 1
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(source.slices.isEmpty ? "Whole recording, played at pitch" : "\(source.slices.count) slices, on keys from C2").heading(); Spacer()
                Picks(items: [(false, "Pitched"), (true, "Sliced")], value: !source.slices.isEmpty, tint: tint) { sl in app.editTrack { t in if sl { let c = app.engine.store.channels(source.file)?[0] ?? []; t.sound?.sampler?.slices = VoiceAnalysis.slices(c, from: 0, length: secs) } else { t.sound?.sampler?.slices = [] } } }
                if source.slices.isEmpty { Stepper(value: Binding(get: { source.root }, set: { v in app.editTrack(nil, "root") { $0.sound?.sampler?.root = v } }), in: 12...108) { Text("Original pitch \(Pitch.name(source.root))").readout() }.fixedSize(); Button("Detect pitch") { let t = VoiceAnalysis.track(app.engine.store.channels(source.file)?[0] ?? []).midi.filter { $0 > 0 }.sorted(); if t.count > 10 { let m = Int(t[t.count / 2].rounded()); app.editTrack { $0.sound?.sampler?.root = m } } else { app.notice = "No clear pitch found." } }.buttonStyle(Soft(compact: true)) } }
            GeometryReader { g in ZStack(alignment: .topLeading) { Waveform(peaks: peaks, tint: tint); ForEach(source.slices, id: \.self) { s in Look.text.opacity(0.7).frame(width: 1).offset(x: s / secs * g.size.width) } }.contentShape(Rectangle()).onTapGesture { p in if let t = app.trackID, let i = source.slices.lastIndex(where: { $0 <= p.x / g.size.width * secs }) { app.engine.audition(t, 36 + i, seconds: 1) } } }.frame(height: 64).well()
        }.card().task(id: source.file) { let c = app.engine.store.channels(source.file)?[0] ?? []; peaks = stride(from: 0, to: c.count, by: 256).map { i in c[i..<min(c.count, i + 256)].reduce(0) { max($0, abs($1)) } } }
    }
}
/// Flows children left to right, wrapping.
struct Wrap: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { let r = place(p.width ?? 1000, s); return CGSize(width: min(p.width ?? r.w, r.w), height: r.h) }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) { let r = place(b.width, s); for (v, q) in zip(s, r.at) { v.place(at: CGPoint(x: b.minX + q.x, y: b.minY + q.y), proposal: ProposedViewSize(width: b.width, height: nil)) } }
    private func place(_ w: CGFloat, _ s: Subviews) -> (at: [CGPoint], w: CGFloat, h: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, o: [CGPoint] = [], mx: CGFloat = 0
        for v in s { let z = v.sizeThatFits(ProposedViewSize(width: w, height: nil)); if x > 0, x + z.width > w + 0.5 { x = 0; y += row + spacing; row = 0 }; o.append(CGPoint(x: x, y: y)); x += z.width + spacing; row = max(row, z.height); mx = max(mx, x - spacing) }
        return (o, mx, y + row)
    }
}

// MARK: Effects

struct EffectsEditor: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(track.effects.enumerated()), id: \.1.id) { i, e in EffectCard(track: track, slot: e, index: i) }
                AddEffect(track: track).frame(width: 130)
            }.padding(.horizontal, 14).padding(.bottom, 14)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).defaultScrollAnchor(.topLeading, for: .alignment)
    }
}
struct AddEffect: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        Menu { ForEach(["Tone", "Dynamics", "Space", "Colour", "Movement"], id: \.self) { c in Menu(c) { ForEach(EffectKind.all.filter { $0.category == c }) { k in Button(k.name) { app.editTrack(track.id) { $0.effects.append(EffectSlot(k.id)) } }.help(k.about) } } } } label: { Label("Add effect", systemImage: "plus") }.menuStyle(.button).buttonStyle(Soft()).menuIndicator(.hidden).fixedSize()
    }
}
struct EffectCard: View {
    @Environment(AppModel.self) private var app
    var track: Track, slot: EffectSlot, index: Int
    var body: some View {
        if let k = EffectKind.find(slot.type) {
            let tint = Look.hue(track.color), node = nodeFor()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Button { change { $0.bypass.toggle() } } label: { Image(systemName: "power") }.buttonStyle(Soft(on: !slot.bypass, tint: tint, compact: true)).help(slot.bypass ? "Turn on" : "Turn off").accessibilityLabel(slot.bypass ? "Turn on \(k.name)" : "Turn off \(k.name)")
                    Text(k.name).heading(); Spacer()
                    if ["comp", "limiter", "multiband", "deess"].contains(k.id), !slot.bypass, let node { TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in Text(String(format: "%.1f dB", node.meter.value > -0.05 ? 0 : node.meter.value)).readout().frame(width: 52, alignment: .trailing) }.help("Gain reduction") }
                    Menu {
                        Button("Move left") { move(-1) }.disabled(index == 0); Button("Move right") { move(1) }.disabled(index == track.effects.count - 1); Button("Reset") { change { $0.params = [:] } }
                        if k.id == "comp" || k.id == "gate" { Menu("Listen to") { Button("Its own input") { change { $0.sidechain = nil } }; ForEach(app.song.tracks.filter { $0.id != track.id && $0.kind != .master && $0.kind != .bus }) { t in Button(t.name) { change { $0.sidechain = t.id } } } } }
                        Divider(); Button("Remove") { app.editTrack(track.id) { $0.effects.removeAll { $0.id == slot.id } } }
                    } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(Soft(compact: true)).menuIndicator(.hidden).fixedSize().accessibilityLabel("\(k.name) options")
                }
                if let s = slot.sidechain, let t = app.song.track(s) { Text("Ducks when \(t.name) plays").font(.system(size: 11)).foregroundStyle(Look.now) }
                if k.id == "eq" { EQCurve(slot: slot, tint: tint) { id, v in change("eq") { $0.params[id] = v } }.frame(height: 96) }
                Wrap(spacing: 8) { ForEach(k.specs) { sp in ParamKnob(spec: sp, value: Float(slot.params[sp.id] ?? Double(sp.def)), tint: tint, size: 38) { v in change(sp.id) { $0.params[sp.id] = v } } } }
            }.card().frame(width: k.id == "eq" ? 460 : k.specs.count > 6 ? 330 : k.specs.count > 3 ? 262 : 230).opacity(slot.bypass ? 0.55 : 1)
        }
    }
    private func nodeFor() -> Effect? { let on = track.effects.filter { !$0.bypass }; guard let i = on.firstIndex(where: { $0.id == slot.id }), let e = app.engine.currentPlan()?.effects(track.id), e.count == on.count else { return nil }; return e[i] }
    private func change(_ key: String? = nil, _ f: @escaping (inout EffectSlot) -> Void) { app.editTrack(track.id, key.map { slot.id + $0 }) { t in if let i = t.effects.firstIndex(where: { $0.id == slot.id }) { f(&t.effects[i]) } } }
    private func move(_ d: Int) { app.editTrack(track.id) { t in if let i = t.effects.firstIndex(where: { $0.id == slot.id }), t.effects.indices.contains(i + d) { t.effects.swapAt(i, i + d) } } }
}
struct EQCurve: View {
    var slot: EffectSlot, tint: Color, set: (String, Double) -> Void
    @State private var grab: Int?
    static let bands = [("lowF", "lowG"), ("midF", "midG"), ("mid2F", "mid2G"), ("highF", "highG")]
    private func v(_ i: String) -> Double { slot.params[i] ?? Double(EffectKind.find("eq")!.specs.first { $0.id == i }!.def) }
    private func x(_ f: Double, _ W: CGFloat) -> CGFloat { log(f / 20) / log(1000) * W }
    private func y(_ d: Double, _ H: CGFloat) -> CGFloat { H / 2 - d / 20 * H / 2 }
    var body: some View {
        GeometryReader { g in
            Canvas { c, s in draw(&c, s) }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag($0, g.size) }.onEnded { _ in grab = nil })
        }.well().accessibilityLabel("EQ curve")
    }
    private func draw(_ c: inout GraphicsContext, _ s: CGSize) {
        let W = s.width, H = s.height
        for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] { c.fill(Path(CGRect(x: x(f, W), y: 0, width: 1, height: H)), with: .color(Look.line)) }
        c.fill(Path(CGRect(x: 0, y: H / 2, width: W, height: 1)), with: .color(.white.opacity(0.14)))
        let fs = (0...Int(W / 3)).map { (i: Int) -> Float in 20 * powf(1000, Float(i) * 3 / Float(W)) }, r = eqResponse(slot.params, at: fs)
        var p = Path()
        for (i, d) in r.enumerated() { let q = CGPoint(x: CGFloat(i) * 3, y: min(H, max(0, y(Double(d), H)))); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } }
        var fill = p; fill.addLine(to: CGPoint(x: W, y: H / 2)); fill.addLine(to: CGPoint(x: 0, y: H / 2))
        c.fill(fill, with: .color(tint.opacity(0.15))); c.stroke(p, with: .color(tint), lineWidth: 2)
        for (i, b) in Self.bands.enumerated() { let q = CGPoint(x: x(v(b.0), W), y: y(v(b.1), H)); c.fill(Path(ellipseIn: CGRect(x: q.x - 6, y: q.y - 6, width: 12, height: 12)), with: .color(grab == i ? Look.now : Look.text)) }
    }
    private func drag(_ d: DragGesture.Value, _ s: CGSize) {
        func far(_ i: Int) -> CGFloat { hypot(x(v(Self.bands[i].0), s.width) - d.startLocation.x, y(v(Self.bands[i].1), s.height) - d.startLocation.y) }
        if grab == nil { grab = Self.bands.indices.min { far($0) < far($1) } }
        guard hypot(d.translation.width, d.translation.height) > 2, let k = grab else { return }
        set(Self.bands[k].0, 20 * pow(1000.0, Double(min(1, max(0, d.location.x / s.width)))))
        set(Self.bands[k].1, min(18, max(-18, (s.height / 2 - d.location.y) / (s.height / 2) * 20)))
    }
}

// MARK: Automation

struct AutomationEditor: View {
    @Environment(AppModel.self) private var app
    var track: Track
    @State private var target = "volume"
    @State private var grab: Int?
    var body: some View {
        let tint = Look.hue(track.color), names = targets(), lane = app.section?.parts[track.id]?.automation.first { $0.target == target }, pts = (lane?.points ?? []).sorted { $0.beat < $1.beat }, len = app.sectionLength
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Move").label(); Menu(names.first { $0.0 == target }?.1 ?? "Volume") { ForEach(names, id: \.0) { n in Button((has(n.0) ? "● " : "") + n.1) { target = n.0 } } }.menuStyle(.button).buttonStyle(Soft()).fixedSize()
                Text("Click to add a point, drag to move it, click it again to remove it. Hold Option and drag a line to bend it.").label(); Spacer()
                Menu("Shapes") { Button("Fade in") { put([AutomationPoint(0, 0), AutomationPoint(len, rest())]) }; Button("Fade out") { put([AutomationPoint(0, rest()), AutomationPoint(len, 0)]) }; Button("Rise") { put([AutomationPoint(0, 0.15, curve: 0.4), AutomationPoint(len, 0.95)]) }; Button("Fall") { put([AutomationPoint(0, 0.95), AutomationPoint(len, 0.15)]) }; Button("Pulse every beat") { put((0..<Int(len)).flatMap { [AutomationPoint(Double($0), 0.15), AutomationPoint(Double($0) + 0.98, rest(), hold: true)] }) } }.menuStyle(.button).buttonStyle(Soft()).fixedSize()
                if lane != nil { Button("Clear") { put([]) }.buttonStyle(Soft()) }
            }
            GeometryReader { g in area(g.size, lane, pts, len, tint) }
                .padding(1).well().accessibilityLabel("Automation for \(names.first { $0.0 == target }?.1 ?? target), \(pts.count) points")
        }.padding(.horizontal, 14).padding(.bottom, 14)
    }
    @State private var fresh = false
    private func area(_ size: CGSize, _ lane: AutomationLane?, _ pts: [AutomationPoint], _ len: Double, _ tint: Color) -> some View {
        let w = size.width / len, h = size.height
        return ZStack(alignment: .topLeading) {
            Canvas { c, s in draw(&c, s, lane, pts, len, tint) }
            SectionPlayhead(width: size.width, height: h)
        }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag($0, pts, len, w, h) }.onEnded { d in
            if let i = grab, !fresh, hypot(d.translation.width, d.translation.height) <= 2, pts.indices.contains(i) { var q = pts; q.remove(at: i); put(q) }
            grab = nil; fresh = false
        })
    }
    private func draw(_ c: inout GraphicsContext, _ s: CGSize, _ lane: AutomationLane?, _ pts: [AutomationPoint], _ len: Double, _ tint: Color) {
        let w = s.width / len, h = s.height, bar = max(1, Int(app.song.barLength))
        for b in 0..<Int(len.rounded(.up)) { c.fill(Path(CGRect(x: Double(b) * w, y: 0, width: 1, height: h)), with: .color(b % bar == 0 ? Color.white.opacity(0.14) : Look.line)) }
        guard let l = lane, !pts.isEmpty else {
            let y = (1 - rest()) * h
            c.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: s.width, y: y)) }, with: .color(tint.opacity(0.5)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])); return
        }
        var p = Path(); let q = AutomationLane(target: l.target, points: pts)
        for x in stride(from: 0, through: s.width, by: 2) { let y = (1 - q.value(at: x / w)!) * h; if x == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) } }
        var f = p; f.addLine(to: CGPoint(x: s.width, y: h)); f.addLine(to: CGPoint(x: 0, y: h))
        c.fill(f, with: .color(tint.opacity(0.14))); c.stroke(p, with: .color(tint), lineWidth: 2)
        for (i, a) in pts.enumerated() { c.fill(Path(ellipseIn: CGRect(x: a.beat * w - 5, y: (1 - a.value) * h - 5, width: 10, height: 10)), with: .color(grab == i ? Look.now : Look.text)) }
    }
    private func drag(_ d: DragGesture.Value, _ pts: [AutomationPoint], _ len: Double, _ w: CGFloat, _ h: CGFloat) {
        let snap = NSEvent.modifierFlags.contains(.command) ? 0.01 : 0.25, b = min(len, max(0, (d.location.x / w / snap).rounded() * snap)), v = min(1, max(0, 1 - d.location.y / h))
        var q = pts
        if NSEvent.modifierFlags.contains(.option), grab == nil { if let i = pts.lastIndex(where: { $0.beat <= d.startLocation.x / w }) { q[i].curve = min(1, max(-1, -d.translation.height / 60)); put(q, "bend") }; return }
        if grab == nil {
            func far(_ i: Int) -> CGFloat { hypot(pts[i].beat * w - d.startLocation.x, (1 - pts[i].value) * h - d.startLocation.y) }
            if let i = pts.indices.min(by: { far($0) < far($1) }), far(i) < 11 { grab = i } else { q.append(AutomationPoint(b, v)); q.sort { $0.beat < $1.beat }; put(q); grab = q.firstIndex { $0.beat == b }; fresh = true; return }
        }
        if let i = grab, q.indices.contains(i), hypot(d.translation.width, d.translation.height) > 2 { q[i].beat = min(i + 1 < q.count ? q[i + 1].beat : len, max(i > 0 ? q[i - 1].beat : 0, b)); q[i].value = v; put(q, "autopoint") }
    }
    private func has(_ t: String) -> Bool { app.section?.parts[track.id]?.automation.contains { $0.target == t } == true }
    /// The control's normal position, so shapes start from what's already set.
    private func rest() -> Double {
        let q = target.split(separator: ".", maxSplits: 2).map(String.init)
        switch q[0] { case "volume": return (track.volume + 60) / 72; case "pan": return (track.pan + 1) / 2; case "send": return ((track.sends[q[1]] ?? -60) + 60) / 66
        case "macro": if let s = track.sound, let i = Int(q[1]) { return s.macros[i] ?? Double(Library.preset(s.preset).macroDefault(i, s)) }
        case "fx": if q.count > 2, let e = track.effects.first(where: { $0.id == q[1] }), let sp = EffectKind.find(e.type)?.specs.first(where: { $0.id == q[2] }) { return Double(sp.normalized(Float(e.params[q[2]] ?? Double(sp.def)))) }
        default: break }
        return 0.5
    }
    private func put(_ p: [AutomationPoint], _ key: String? = nil) { let t = target; app.editPart(track.id, key) { q, _ in if p.isEmpty { q.automation.removeAll { $0.target == t } } else if let i = q.automation.firstIndex(where: { $0.target == t }) { q.automation[i].points = p } else { q.automation.append(AutomationLane(target: t, points: p)) } } }
    private func targets() -> [(String, String)] {
        var o = [("volume", "Volume"), ("pan", "Pan")]
        if let s = track.sound { for (i, m) in (s.sampler != nil ? Preset.userAudio : Library.preset(s.preset)).macros.enumerated() { o.append(("macro.\(i)", m.name)) } }
        for b in app.song.buses where b.id != track.id && track.kind != .master { o.append(("send.\(b.id)", "Send to \(b.name)")) }
        for e in track.effects { if let k = EffectKind.find(e.type) { for sp in k.specs where sp.kind == .linear || sp.kind == .log { o.append(("fx.\(e.id).\(sp.id)", "\(k.name): \(sp.name)")) } } }
        return o
    }
}

// MARK: Audio

struct AudioEditor: View {
    @Environment(AppModel.self) private var app
    @State private var tuning = false
    var body: some View {
        let clips = app.part?.clips ?? [], clip = clips.first { $0.id == app.clipID } ?? clips.first, t = app.track, tint = Look.hue(t?.color ?? 0)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                if clips.count > 1 { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { ForEach(clips) { c in Button("\(c.name) at \(Int(c.start / app.song.barLength) + 1)") { app.clipID = c.id }.buttonStyle(Soft(on: c.id == clip?.id, tint: tint, compact: true)) } } } }
                if let c = clip {
                    HStack { Picks(items: [(false, c.takes.count > 1 ? "Takes" : "Recording"), (true, "Tuning")], value: tuning, tint: tint) { tuning = $0 }; if !tuning, c.takes.count > 1 { Text("Drag across a take to use that stretch of it").label() }; Spacer() }
                    if tuning { TuningView(clip: c, tint: tint) { f in change(c.id, "tune", f) } } else { TakesView(clip: c, tint: tint) { f in change(c.id, nil, f) } }
                } else {
                    VStack(spacing: 12) { Text("Record your voice or an instrument").heading(); Text(app.loopSection ? "Recording loops this section. Every pass becomes a take, and you pick the best parts of each." : "Recording follows the song from where the playhead is.").font(.system(size: 12)).foregroundStyle(Look.dim); HStack { Button("Record") { app.record() }.buttonStyle(Soft(on: true, tint: Look.rec)); Button("Import audio…") { app.importPanel() }.buttonStyle(Soft()) } }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            ScrollView { VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Input").heading()
                    if let t { Menu("Channel \(t.input + 1)" + (t.stereoInput ? " and \(t.input + 2)" : "")) { ForEach(0..<max(1, app.engine.inputChannels), id: \.self) { i in Button("Channel \(i + 1)") { app.editTrack { $0.input = i; $0.stereoInput = false } }; if i + 1 < app.engine.inputChannels { Button("Channels \(i + 1) and \(i + 2)") { app.editTrack { $0.input = i; $0.stereoInput = true } } } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize()
                        Button(t.monitor ? "Hearing yourself" : "Hear yourself") { app.toggleMonitor() }.buttonStyle(Soft(on: t.monitor, tint: tint, compact: true)).help("Plays your input through this track's effects. Use headphones.") }
                    Toggle("Count in", isOn: Bindable(app).countIn).toggleStyle(.checkbox).font(.system(size: 12))
                }.frame(maxWidth: .infinity, alignment: .leading).card()
                if let c = clip { ClipControls(clip: c, tint: tint) { k, f in change(c.id, k, f) }; FeelCard() }
            }.padding(.bottom, 12) }.frame(width: 272)
        }.padding(.horizontal, 14).padding(.bottom, 12)
    }
    private func change(_ id: ID, _ key: String?, _ f: @escaping (inout AudioClip) -> Void) { app.editPart(nil, key.map { "clip" + $0 }) { p, _ in if let i = p.clips.firstIndex(where: { $0.id == id }) { f(&p.clips[i]) } } }
}
struct TakesView: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, tint: Color, change: (@escaping (inout AudioClip) -> Void) -> Void
    @State private var sweep: (ID, Double, Double)?
    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(clip.takes) { t in
                    HStack(spacing: 6) {
                        Text(t.name).font(.system(size: 12, weight: .medium)).lineLimit(1).frame(width: 76, alignment: .leading)
                            .contextMenu { Button("Use this whole take") { change { $0.comp = [CompSpan(start: 0, take: t.id)] } }; if clip.takes.count > 1 { Button("Delete take") { change { c in c.takes.removeAll { $0.id == t.id }; c.comp.removeAll { $0.take == t.id }; if c.comp.first?.start ?? 1 > 0 { c.comp.insert(CompSpan(start: 0, take: c.takes.last!.id), at: 0) } } } } }
                        GeometryReader { g in
                            let w = g.size.width / clip.length
                            ZStack(alignment: .topLeading) {
                                ClipWave(clip: clip, tint: Look.faint, take: t.id)
                                ForEach(Array(clip.compRegions.enumerated()).filter { $0.1.take.id == t.id }, id: \.0) { _, r in ClipWave(clip: clip, tint: tint, take: t.id).frame(width: g.size.width).mask(alignment: .leading) { Rectangle().frame(width: (r.end - r.start) * w).offset(x: r.start * w) }; RoundedRectangle(cornerRadius: 4).strokeBorder(tint, lineWidth: 1.2).frame(width: max(2, (r.end - r.start) * w)).offset(x: r.start * w) }
                                if let s = sweep, s.0 == t.id { Look.now.opacity(0.3).frame(width: abs(s.2 - s.1) * w).offset(x: min(s.1, s.2) * w) }
                                SectionPlayhead(width: g.size.width * app.sectionLength / clip.length, height: g.size.height).offset(x: -clip.start * w)
                            }.contentShape(Rectangle()).clipped().gesture(DragGesture(minimumDistance: 0).onChanged { d in let q = { (x: CGFloat) in min(clip.length, max(0, (x / w * 8).rounded() / 8)) }; sweep = (t.id, q(d.startLocation.x), q(d.location.x)) }.onEnded { d in
                                if let s = sweep { if abs(s.2 - s.1) > 0.1 { change { $0.choose(take: t.id, from: min(s.1, s.2), to: max(s.1, s.2)) } } else { let b = d.location.x / w; if let r = clip.compRegions.first(where: { b >= $0.start && b < $0.end }) { change { $0.choose(take: t.id, from: r.start, to: r.end) } } } }; sweep = nil })
                        }.frame(height: clip.takes.count == 1 ? 150 : 52)
                    }
                }
            }
        }
    }
}
struct ClipControls: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, tint: Color, change: (String?, @escaping (inout AudioClip) -> Void) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Clip").heading()
            Slide(name: "Level", value: clip.gain, range: -24...18, reset: 0, text: String(format: "%+.1f dB", clip.gain), tint: tint) { v in change("gain") { $0.gain = v } }
            Text("Follows the tempo as").label(); Picks(items: [(.voice, "Voice"), (.instrument, "Instrument"), (.off, "Off")], value: clip.stretch, tint: tint) { v in change(nil) { $0.stretch = v } }
            Toggle("Tighten to this part's feel", isOn: Binding(get: { clip.useFeel }, set: { v in change(nil) { $0.useFeel = v; if v, $0.stretch == .off { $0.stretch = .instrument } } })).toggleStyle(.checkbox).font(.system(size: 12)).help("Moves each word or strum using the same tightness and swing as your notes")
            HStack { Text("Starts at beat").label(); Field(value: String(format: "%g", clip.start + 1), width: 54) { t in guard let v = Double(t), v >= 1 else { return false }; change(nil) { $0.start = v - 1 }; return true } ; Text("Recorded at").label(); Field(value: String(format: "%g", clip.tempo), width: 50) { t in guard let v = Double(t), (20...300).contains(v) else { return false }; change(nil) { let k = v / $0.tempo; $0.length *= k; $0.comp = $0.comp.map { CompSpan(start: $0.start * k, take: $0.take) }; $0.tempo = v }; return true } }
            Slide(name: "Fade in", value: clip.fadeIn, range: 0...4, reset: 0.005, text: String(format: "%.2f s", clip.fadeIn), tint: tint) { v in change("fi") { $0.fadeIn = v } }; Slide(name: "Fade out", value: clip.fadeOut, range: 0...4, reset: 0.01, text: String(format: "%.2f s", clip.fadeOut), tint: tint) { v in change("fo") { $0.fadeOut = v } }
            HStack { Button("Chop into an instrument") { if let t = clip.compRegions.first?.take, let f = app.song.files.first(where: { $0.id == t.file }) { app.sampler(f, chop: true, offset: max(0, t.offset), length: clip.length * 60 / clip.tempo) } }.buttonStyle(Soft(compact: true)); Button("Delete") { app.editPart { p, _ in p.clips.removeAll { $0.id == clip.id } } }.buttonStyle(Soft(compact: true)) }
        }.card()
    }
}
struct TuningView: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, tint: Color, change: (@escaping (inout AudioClip) -> Void) -> Void
    @State private var pitch: PitchTrack?
    @State private var notes: [SungNote] = []
    @State private var grab: (SungNote, Double)?
    var body: some View {
        let u = clip.tuning
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(u.on ? "Tuning on" : "Tuning off") { change { $0.tuning.on.toggle(); if $0.tuning.on, $0.stretch == .off { $0.stretch = .voice } } }.buttonStyle(Soft(on: u.on, tint: tint))
                Picks(items: [(.key, "To the key"), (.chords, "To the chords"), (.chromatic, "Nearest note")], value: u.target, tint: tint) { v in change { $0.tuning.target = v } }
                Knob(name: "Amount", value: u.strength, reset: 0.8, text: "\(Int(u.strength * 100))%", tint: tint, size: 32) { v in change { $0.tuning.strength = v } }; Knob(name: "Glide", value: u.glide / 300, reset: 0.2, text: "\(Int(u.glide)) ms", tint: tint, size: 32) { v in change { $0.tuning.glide = v * 300 } }; Knob(name: "Vibrato", value: u.vibrato, reset: 1, text: "\(Int(u.vibrato * 100))%", tint: tint, size: 32) { v in change { $0.tuning.vibrato = v } }
                Knob(name: "Transpose", value: (u.transpose + 12) / 24, reset: 0.5, text: String(format: "%+.0f st", u.transpose), tint: tint, size: 32, bipolar: true) { v in change { $0.tuning.transpose = (v * 24 - 12).rounded() } }; Knob(name: "Character", value: (u.formant + 6) / 12, reset: 0.5, text: String(format: "%+.1f", u.formant), tint: tint, size: 32, bipolar: true) { v in change { $0.tuning.formant = v * 12 - 6 } }
            }
            GeometryReader { g in
                let secs = clip.length * 60 / clip.tempo, w = g.size.width / secs, ps = notes.map(\.pitch), lo = (ps.min() ?? 55) - 3, hi = max(lo + 10, (ps.max() ?? 67) + 3), h = g.size.height / (hi - lo)
                Canvas { c, s in
                    for p in Int(lo)...Int(hi) { let y = (hi - Double(p)) * h; if app.song.key.contains(p) { c.fill(Path(CGRect(x: 0, y: y - h / 2, width: s.width, height: h)), with: .color(.white.opacity(0.035))) }; if h > 9 || p % 12 == 0 { c.draw(Text(Pitch.name(p, flats: app.song.key.prefersFlats)).font(.system(size: 9)).foregroundColor(Look.faint), at: CGPoint(x: 14, y: y)) } }
                    for n in notes { let t = goal(n); c.fill(Path(roundedRect: CGRect(x: n.start * w, y: (hi - t) * h - 5, width: (n.end - n.start) * w, height: 10), cornerRadius: 4), with: .color((u.edits.contains { abs($0.time - n.start) < 0.05 } ? Look.now : tint).opacity(u.on ? 0.55 : 0.25))) }
                    if let t = pitch { let hop = Double(PitchTrack.hop) / engineRate; var p = Path(), pen = false; for (i, m) in t.midi.enumerated() { if m > 0 { let q = CGPoint(x: Double(i) * hop * w, y: (hi - Double(m)) * h); pen ? p.addLine(to: q) : p.move(to: q); pen = true } else { pen = false } }; c.stroke(p, with: .color(Look.text.opacity(0.85)), lineWidth: 1.3) }
                    if pitch == nil { c.draw(Text("Finding the notes…").font(.system(size: 12)).foregroundColor(Look.dim), at: CGPoint(x: s.width / 2, y: s.height / 2)) } else if notes.isEmpty { c.draw(Text("No clear single pitch here. Tuning works on one voice or instrument at a time.").font(.system(size: 12)).foregroundColor(Look.dim), at: CGPoint(x: s.width / 2, y: s.height / 2)) }
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    if grab == nil { let t = d.startLocation.x / w; if let n = notes.first(where: { t >= $0.start && t <= $0.end }) { grab = (n, goal(n)) } }
                    guard let q = grab, abs(d.translation.height) > 3 else { return }; let v = (q.1 - d.translation.height / h).rounded()
                    change { c in c.tuning.on = true; c.tuning.edits.removeAll { abs($0.time - q.0.start) < 0.05 }; c.tuning.edits.append(PitchEdit(time: q.0.start, pitch: v)) }
                }.onEnded { _ in grab = nil }).accessibilityLabel("Sung notes, \(notes.count). Drag a note to move its pitch.")
            }.well()
            HStack { Text("Drag a bar to move that note. The line is what you sang.").label(); Spacer(); if !u.edits.isEmpty { Button("Clear \(u.edits.count) moved note\(u.edits.count == 1 ? "" : "s")") { change { $0.tuning.edits = [] } }.buttonStyle(Soft(compact: true)) } }
        }.task(id: "\(clip.id)\(clip.comp)\(clip.takes.count)") { let s = app.engine.store, c = clip; let t = await Task.detached { s.pitch(c) }.value; pitch = t; notes = VoiceAnalysis.notes(t) }
    }
    private func goal(_ n: SungNote) -> Double {
        if let e = clip.tuning.edits.first(where: { abs($0.time - n.start) < 0.05 }) { return e.pitch }
        if !clip.tuning.on { return n.pitch }
        let k = clip.tempo / 60, b = clip.start + (n.start + n.end) / 2 * k
        return n.pitch + (Tuner.target(n.pitch, clip.tuning.target, app.song.key, app.context?.chord(at: b)) - n.pitch) * clip.tuning.strength
    }
}
