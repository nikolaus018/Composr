import SwiftUI
import ComposrCore
import ComposrEngine

/// The one part you're working on. A single row of controls, then the part itself.
struct Editor: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let t = app.track {
            VStack(spacing: 0) {
                Group { if app.build != nil { BuildBar() } else if app.review != nil { ReviewBar() } else { PartBar(track: t) } }.frame(height: 44)
                if app.tab == .automation || !app.isPlayable && t.kind != .audio { AutomationEditor(track: t) } else if t.kind == .audio { AudioEditor() } else if t.kind == .drums { DrumEditor() } else { NoteGrid().padding(.horizontal, 14).padding(.bottom, 14) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.panel)
        }
    }
}
struct PartBar: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        @Bindable var app = app
        let has = app.part?.lanes.isEmpty == false
        HStack(spacing: 18) {
            if app.isPlayable {
                Button { app.choosing.toggle() } label: { HStack(spacing: 5) { Text(track.sound?.sampler != nil ? track.name : track.sound?.preset ?? track.name).font(.title3.weight(.semibold)); Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }.contentShape(Rectangle()) }.buttonStyle(.plain).help("Change the sound").popover(isPresented: $app.choosing, arrowEdge: .bottom) { SoundList().frame(width: 280, height: 440) }
            } else { Text(track.name).font(.title3.weight(.semibold)) }
            Spacer(minLength: 8)
            if app.tab == .automation { Button("Done") { app.tab = .notes } } else if track.kind == .audio {
                if let clips = app.part?.clips, let c = clips.first(where: { $0.id == app.clipID }) ?? clips.first {
                    if clips.count > 1 { Picker("Recording", selection: Binding(get: { c.id }, set: { app.clipID = $0 })) { ForEach(clips) { x in Text("\(x.name), Bar \(Int(x.start / app.song.barLength) + 1)").tag(x.id) } }.labelsHidden().fixedSize() }
                    if app.tuning { Toggle("Correct Pitch", isOn: Binding(get: { c.tuning.on }, set: { v in app.editPart { p, _ in if let i = p.clips.firstIndex(where: { $0.id == c.id }) { p.clips[i].tuning.on = v; if v, p.clips[i].stretch == .off { p.clips[i].stretch = .voice } } } })).toggleStyle(.switch).controlSize(.small) }
                    Picker("View", selection: $app.tuning) { Text(c.takes.count > 1 ? "Takes" : "Recording").tag(false); Text("Tuning").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Menu("More", systemImage: "ellipsis.circle") { Button("Import Audio…") { app.importPanel() }; Button("Automation") { app.tab = .automation }; Button("Recording Settings…") { app.side = .part; app.inspecting = true } }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
                }
            } else if app.isPlayable {
                PatternMenu()
                if has, !app.isDrums { Menu("Length") { Picker("Length", selection: Binding(get: { app.lane?.articulation.style == .cut ? .legato : app.lane?.articulation.style ?? .legato }, set: { app.setLength($0) })) { Text("Connected").tag(Articulation.Style.legato); Text("Short").tag(Articulation.Style.short); Text("Ring On").tag(Articulation.Style.ring); Text("As Played").tag(Articulation.Style.played) }.pickerStyle(.inline).labelsHidden() }.help("How long every note lasts") }
                if has { Menu("Feel") { Picker("Feel", selection: Binding(get: { app.part?.feel ?? "straight" }, set: { v in app.editPart { p, _ in p.feel = v; p.push = 0 } })) { ForEach(app.song.feels.filter { $0.id != "straight12" || app.part?.feel == "straight12" }) { Text($0.name).tag($0.id) } }.pickerStyle(.inline).labelsHidden(); Divider(); Button("Adjust…") { app.side = .part; app.inspecting = true } }.help("Swing and timing") }
                MoreMenu()
            }
        }.menuStyle(.button).buttonStyle(.borderless).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16)
    }
}
struct PatternMenu: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 2) {
            Button("Previous Pattern", systemImage: "chevron.left") { app.stepIdea(-1) }.labelStyle(.iconOnly).help("Previous pattern")
            Menu(app.idea?.name ?? "Pattern") { ForEach(app.ideaKinds, id: \.self) { k in if app.ideaKinds.count > 1 { Menu(["chords": "Chords", "arp": "Arpeggios", "melody": "Melodies"][k.rawValue] ?? "") { list(k) } } else { list(k) } } }.fixedSize().help("Ready-made patterns that fit your song")
            Button("Next Pattern", systemImage: "chevron.right") { app.stepIdea(1) }.labelStyle(.iconOnly).help("Next pattern")
        }
    }
    private func list(_ k: PartIdea.Kind) -> some View { ForEach(PartIdea.of(k)) { i in Button(i.name) { app.use(i) } } }
}
/// Everything that isn't needed every minute.
struct MoreMenu: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let has = app.part?.lanes.isEmpty == false, bar = app.song.barLength
        Menu("More", systemImage: "ellipsis.circle") {
            if app.isDrums {
                Picker("Pattern Length", selection: Binding(get: { app.drumLength }, set: { app.setDrumLength($0) })) { ForEach([1.0, 2, 4, 8].filter { $0 * bar <= app.sectionLength + 0.01 }, id: \.self) { Text("\(Int($0)) Bar\($0 > 1 ? "s" : "")").tag($0 * bar) } }
                Picker("Steps", selection: Binding(get: { app.rhythm?.grid ?? 0.25 }, set: { g in app.editPart { p, s in for i in p.lanes.indices { if var r = s.rhythm(p.lanes[i].rhythm) { r.id = newID(); r.grid = g; s.rhythms.append(r); p.lanes[i].rhythm = r.id } } } })) { Text("Normal").tag(0.25); Text("Fine").tag(0.125); Text("Triplets").tag(1.0 / 3) }
            } else {
                Button("Play Notes, Then Tap Rhythm") { app.beginBuild() }; Button("Tap a New Rhythm") { app.beginTap() }.disabled(!has)
                Menu("Swap Rhythm") { ForEach(RhythmLibrary.categories.filter { !["Kick", "Snare", "Hats"].contains($0) }, id: \.self) { c in Menu(c) { ForEach(RhythmLibrary.all.filter { $0.category == c }) { r in Button(r.name) { app.swapRhythm(r.make()) } } } } }.disabled(!has)
                Divider()
                if (app.part?.lanes.count ?? 0) > 1 { Picker("Work On", selection: Bindable(app).laneID) { Text("Both Hands").tag(ID?.none); ForEach(app.part?.lanes ?? []) { Text($0.name).tag(ID?.some($0.id)) } } }
                if app.lane?.source == .written { Picker("When Chords Change", selection: Binding(get: { app.lane?.follow ?? .line }, set: { f in app.editPart { p, _ in for i in p.lanes.indices { p.lanes[i].follow = f } } })) { Text("Move Notes to Fit").tag(Follow.line); Text("Move as Little as Possible").tag(Follow.smooth); Text("Leave Notes Alone").tag(Follow.off) } }
                Button("Get Chords from This Part") { app.readChords() }.disabled(!has)
                Toggle("Show Only Notes in \(app.song.key.name.capitalized)", isOn: Bindable(app).onlyKeyNotes)
                Picker("Snap To", selection: Bindable(app).snap) { Text("Beats").tag(1.0); Text("1/8 Notes").tag(0.5); Text("1/16 Notes").tag(0.25); Text("1/32 Notes").tag(0.125); Text("Triplets").tag(1.0 / 3); Text("Off").tag(1.0 / 96) }
            }
            Divider(); Button("Keep What I Just Played") { app.keepRecent() }; Button("Automation") { app.tab = .automation }; Button("Sound and Effects…") { app.side = .sound; app.inspecting = true }
            Divider(); Button("Clear", role: .destructive) { if app.isDrums { app.editPart { p, _ in p.lanes = [] } } else { app.setNotes([]) } }.disabled(!has)
        }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
    }
}

// MARK: Notes

/// Several times round were recorded: keep one, or all.
struct ReviewBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let r = app.review {
            HStack(spacing: 8) {
                Text("You played it \(r.passes.count) times. Keep:").heading()
                Picks(items: r.passes.indices.map { (Int?.some($0), $0 == r.passes.count - 1 ? "Last" : "\($0 + 1)") } + [(nil, "All together")], value: r.choice, tint: Look.hue(app.track?.color ?? 0)) { app.choosePass($0) }
                Spacer(); Button("Done") { app.review = nil }.buttonStyle(Soft(on: true))
            }.padding(.horizontal, 16)
        }
    }
}
/// Two steps: which notes, then when.
struct BuildBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let flats = app.song.key.prefersFlats
        HStack(spacing: 8) {
            if app.build == .notes {
                Text("1. Play your notes, in your own time").heading()
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { ForEach(Array(app.typed.enumerated()), id: \.0) { i, g in Text(g.map { Pitch.className($0, flats: flats) }.joined(separator: " ")).font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 8).frame(height: 24).background(Look.hue(app.track?.color ?? 0).opacity(0.35), in: RoundedRectangle(cornerRadius: 5)).contextMenu { Button("Remove") { app.typed.remove(at: i) } } } } }.defaultScrollAnchor(.trailing)
                if !app.typed.isEmpty { Button { app.typed.removeLast(); app.typedStamp = 0 } label: { Image(systemName: "delete.left") }.buttonStyle(Soft()).help("Remove the last one (Delete)").accessibilityLabel("Remove last") }
                Button("Cancel") { app.build = nil }.buttonStyle(Soft()); Button("Next: Tap the Rhythm") { app.beginTap() }.buttonStyle(Soft(on: true)).disabled(app.typed.isEmpty)
            } else {
                Text("2. Tap any key in time. Each tap plays your next note.").heading(); Spacer()
                Button("Start Over") { app.restartTap() }.buttonStyle(Soft()); Button("Cancel") { app.cancelTap() }.buttonStyle(Soft()); Button("Keep It") { app.finishTap() }.buttonStyle(Soft(on: true))
            }
        }.padding(.horizontal, 16).frame(maxHeight: .infinity).background(.tint.opacity(0.1))
    }
}
/// Time across, pitch up. Lengths take care of themselves.
struct NoteGrid: View {
    @Environment(AppModel.self) private var app
    @State private var drag: Drag?
    @State private var over: CGPoint?
    @State private var scroll = ScrollPosition()
    @State private var offset = CGPoint.zero
    @State private var seen = ""
    struct Drag { var start: [GridNote], picked: Set<NoteKey>, hit: GridNote?, resizing: Bool, moved = false, box: CGRect? = nil }
    @State private var rowH: CGFloat = 17
    private let gutter: CGFloat = 54

    private func rows(_ notes: [GridNote]) -> [Int] {
        // The whole keyboard, always: rows must never move under the pointer.
        let used = Set(notes.map(\.pitch)), key = app.song.key, all = key.scale == .chromatic || !app.onlyKeyNotes
        return (21...108).reversed().filter { all || key.contains($0) || used.contains($0) }
    }
    /// Where each note is drawn: tightened, but without swing and drift, so the grid stays readable.
    private func shown(_ notes: [GridNote]) -> [NoteKey: (Double, Double)] {
        guard var p = app.part, var cx = app.context else { return [:] }
        cx.transpose = 0; p.muted = false; p.push = 0
        var f = app.song.feel(p.feel) ?? Feel(name: ""); f.swing = 50; f.push = 0; f.human = 0; f.groove = []; f.accents = []; p.feel = f.id
        let r = Resolver.resolve(p, in: cx, rhythms: app.song.rhythms, feels: [f]); var o: [NoteKey: (Double, Double)] = [:], left = Dictionary(grouping: r) { "\($0.lane)|\($0.pitch)" }
        for n in notes { let k = "\(n.lane)|\(n.pitch)"; guard let i = left[k]?.indices.min(by: { abs(left[k]![$0].start - n.time) < abs(left[k]![$1].start - n.time) }) else { continue }; let x = left[k]!.remove(at: i); o[NoteKey(n)] = (x.start, x.length) }
        return o
    }
    var body: some View {
        let notes = app.gridNotes, live = app.liveNotes, all = rows(notes + live), pos = shown(notes), len = app.openEnded && app.recording != nil ? max(16, ((app.engine.beat() / 16).rounded(.down) + 1) * 16) : app.sectionLength, tint = Look.hue(app.track?.color ?? 0), index = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1, $0) })
        GeometryReader { g in
            let w = max(g.size.width - gutter, len / app.song.barLength * 84), beat = w / len
            ZStack(alignment: .topLeading) {
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        Canvas { c, s in draw(&c, s, notes, pos, all, index, beat, len, tint) }
                        if let b = drag?.box { Rectangle().fill(Look.text.opacity(0.1)).overlay(Rectangle().strokeBorder(Look.text.opacity(0.5))).frame(width: b.width, height: b.height).offset(x: b.minX, y: b.minY) }
                        if !live.isEmpty { Canvas { c, _ in for n in live { if let i = index[n.pitch] { c.fill(Path(roundedRect: CGRect(x: n.time * beat, y: CGFloat(i) * rowH + 1, width: max(4, (n.length ?? 0.2) * beat), height: rowH - 2), cornerRadius: 3), with: .color(Look.rec)) } } }.allowsHitTesting(false) }
                        head(beat, len)
                    }.frame(width: w, height: CGFloat(all.count) * rowH).contentShape(Rectangle())
                        .onContinuousHover { p in if case .active(let q) = p { over = q } else { over = nil } }
                        .gesture(DragGesture(minimumDistance: 0).onChanged { change($0, notes, pos, all, beat) }.onEnded { end($0, notes, pos, all, beat) })
                        .contextMenu { menu(notes, pos, all, beat) }
                }.scrollPosition($scroll).onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { _, o in offset = o }.padding(.leading, gutter)
                names(all, tint, g.size.height)
                if notes.isEmpty, live.isEmpty, app.recording == nil, app.build == nil { empty.padding(.leading, gutter).frame(width: g.size.width, height: g.size.height).allowsHitTesting(true) }
            }.clipShape(RoundedRectangle(cornerRadius: 7)).onAppear { fit(all.count, g.size.height); center(notes, all, g.size.height) }.onChange(of: g.size.height) { fit(all.count, g.size.height) }.task(id: g.size.height) { try? await Task.sleep(for: .milliseconds(90)); if !Task.isCancelled { center(app.gridNotes, rows(app.gridNotes), g.size.height) } }.onChange(of: all.count) { fit(all.count, g.size.height) }.onChange(of: "\(app.trackID ?? "")\(app.sectionID ?? "")\(app.onlyKeyNotes)") { center(app.gridNotes, rows(app.gridNotes), g.size.height) }
                .onChange(of: app.idea?.id) { if app.idea != nil { center(app.gridNotes, rows(app.gridNotes), g.size.height) } }.onChange(of: app.recording == nil) { center(app.gridNotes, rows(app.gridNotes), g.size.height) }
        }.background(Look.well, in: RoundedRectangle(cornerRadius: 7)).accessibilityElement(children: .contain).accessibilityLabel("Note grid, \(notes.count) notes")
    }
    private var empty: some View {
        VStack(spacing: 14) {
            Text("Play something").font(.title2.weight(.semibold))
            HStack(spacing: 10) { Button { app.record() } label: { Label("Record", systemImage: "record.circle.fill") }.buttonStyle(.borderedProminent).tint(.red); Button("Use a Pattern") { app.stepIdea(1); if !app.playing { app.play(from: 0) } } }.controlSize(.large)
            Text("or click in the grid to place notes").font(.callout).foregroundStyle(.secondary)
        }.padding(26).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
    /// Rows are at least a comfortable height, and always fill the space.
    private func fit(_ n: Int, _ h: CGFloat) { rowH = Self.row(n, h) }
    private static func row(_ n: Int, _ h: CGFloat) -> CGFloat { max(17, h / CGFloat(max(1, n))) }
    private func center(_ n: [GridNote], _ all: [Int], _ h: CGFloat) {
        let ps = n.map(\.pitch).sorted(), mid = ps.isEmpty ? Library.preset(app.track?.sound?.preset ?? "").center : (ps.first! + ps.last!) / 2
        let i = all.indices.min { abs(all[$0] - mid) < abs(all[$1] - mid) } ?? 0
        let r = Self.row(all.count, h), y = max(0, min(CGFloat(all.count) * r - h, (CGFloat(i) + 0.5) * r - h / 2))
        scroll.scrollTo(point: CGPoint(x: 0, y: y)); DispatchQueue.main.async { scroll.scrollTo(point: CGPoint(x: 0, y: y)) }   // once more after layout settles
    }
    private func head(_ beat: CGFloat, _ len: Double) -> some View {
        TimelineView(.animation(paused: !app.playing)) { _ in if app.playing, let b = local(app), b <= len { Rectangle().fill(Look.head).frame(width: 1.5).offset(x: b * beat - 1) } }.allowsHitTesting(false)
    }
    private func names(_ all: [Int], _ tint: Color, _ h: CGFloat) -> some View {
        Canvas { c, s in
            for (i, p) in all.enumerated() {
                let y = CGFloat(i) * rowH - offset.y; if y < -rowH || y > s.height { continue }
                let black = [1, 3, 6, 8, 10].contains(mod(p, 12)), root = mod(p - app.song.key.tonic, 12) == 0
                c.fill(Path(CGRect(x: 0, y: y, width: gutter - 2, height: rowH - 1)), with: .color(app.sounding[p] != nil ? tint : black ? Color.primary.opacity(0.14) : Color.primary.opacity(0.05)))
                c.draw(Text(Pitch.name(p, flats: app.song.key.prefersFlats)).font(.system(size: 10.5, weight: root ? .bold : .medium)).foregroundColor(root ? .accentColor : .primary.opacity(0.8)), at: CGPoint(x: gutter / 2, y: y + rowH / 2))
            }
        }.frame(width: gutter, height: h).background(Look.well).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onEnded { d in let i = Int((d.location.y + offset.y) / rowH); if all.indices.contains(i) { app.hear([all[i]]) } }).accessibilityHidden(true)
    }
    private func draw(_ c: inout GraphicsContext, _ s: CGSize, _ notes: [GridNote], _ pos: [NoteKey: (Double, Double)], _ all: [Int], _ index: [Int: Int], _ beat: CGFloat, _ len: Double, _ tint: Color) {
        let key = app.song.key, bar = app.song.barLength, chords = app.context?.chords ?? []
        for (i, p) in all.enumerated() { let r = CGRect(x: 0, y: CGFloat(i) * rowH, width: s.width, height: rowH - 1); c.fill(Path(r), with: .color(mod(p - key.tonic, 12) == 0 ? Color.primary.opacity(0.09) : key.contains(p) ? Color.primary.opacity(0.045) : Color.primary.opacity(0.01))) }
        // Rows belonging to the chord of the moment glow faintly: safe notes, visible at a glance.
        for (k, e) in chords.enumerated() { let end = k + 1 < chords.count ? chords[k + 1].beat : len; for (i, p) in all.enumerated() where e.chord.pitchClasses.contains(mod(p, 12)) { c.fill(Path(CGRect(x: e.beat * beat, y: CGFloat(i) * rowH, width: (end - e.beat) * beat, height: rowH - 1)), with: .color(tint.opacity(0.085))) } }
        var x = 0.0; while x < len { let onBar = abs(x.truncatingRemainder(dividingBy: bar)) < 0.001, onBeat = abs(x - x.rounded()) < 0.001; c.fill(Path(CGRect(x: x * beat, y: 0, width: onBar ? 1.5 : 1, height: s.height)), with: .color(Color.primary.opacity(onBar ? 0.3 : onBeat ? 0.13 : 0.05))); x += beat * 0.25 > 7 ? (app.snap < 0.2 && app.snap > 0.1 ? 0.125 : abs(app.snap - 1.0 / 3) < 0.01 ? 1.0 / 3 : 0.25) : 1; if abs(x - x.rounded()) < 0.0001 { x = x.rounded() } }
        for n in notes {
            guard let i = index[n.pitch], let q = pos[NoteKey(n)] else { continue }
            let on = app.picked.contains(NoteKey(n)), quiet = app.laneID != nil && n.lane != app.laneID, r = CGRect(x: q.0 * beat, y: CGFloat(i) * rowH + 1, width: max(5, min(q.1, len - q.0) * beat - 1.5), height: rowH - 2.5), p = Path(roundedRect: r, cornerRadius: 3.5)
            c.fill(p, with: .color(on ? Look.text : tint.opacity(quiet ? 0.25 : 0.35 + 0.65 * n.velocity)))
            c.fill(Path(roundedRect: CGRect(x: r.minX, y: r.minY, width: 3, height: r.height), cornerRadius: 1.5), with: .color(on ? tint : .white.opacity(quiet ? 0.2 : 0.75)))
        }
        if let o = over, drag == nil, app.build == nil, app.recording == nil, hit(o, notes, pos, all, beat) == nil, !notes.isEmpty || app.part != nil { let i = Int(o.y / rowH), t = (o.x / beat / app.snap + 0.001).rounded(.down) * app.snap; c.stroke(Path(roundedRect: CGRect(x: t * beat, y: CGFloat(i) * rowH + 1, width: max(6, max(app.snap, 0.25) * beat - 1), height: rowH - 2.5), cornerRadius: 3.5), with: .color(tint.opacity(0.55)), lineWidth: 1) }
    }
    private func hit(_ p: CGPoint, _ notes: [GridNote], _ pos: [NoteKey: (Double, Double)], _ all: [Int], _ beat: CGFloat) -> GridNote? {
        let i = Int(p.y / rowH); guard all.indices.contains(i) else { return nil }
        return notes.last { n in guard n.pitch == all[i], let q = pos[NoteKey(n)] else { return false }; return p.x >= q.0 * beat - 2 && p.x <= (q.0 + q.1) * beat + 1 }
    }
    private func change(_ d: DragGesture.Value, _ notes: [GridNote], _ pos: [NoteKey: (Double, Double)], _ all: [Int], _ beat: CGFloat) {
        guard app.build == nil, !app.swallows(start: d.translation == .zero) else { return }
        let shift = NSEvent.modifierFlags.contains(.shift)
        if drag == nil {
            let h = hit(d.startLocation, notes, pos, all, beat)
            if let h {
                let k = NoteKey(h); if shift { app.picked.formSymmetricDifference([k]) } else if !app.picked.contains(k) { app.picked = [k] }
                app.hear([h.pitch], h.velocity)
                let q = pos[k]!, edge = (q.0 + q.1) * beat - d.startLocation.x
                drag = Drag(start: notes, picked: app.picked, hit: h, resizing: edge < 7 && q.1 * beat > 22)
            } else { drag = Drag(start: notes, picked: shift ? app.picked : [], hit: nil, resizing: false) }
        }
        guard var q = drag, q.moved || hypot(d.translation.width, d.translation.height) > 3 else { return }
        q.moved = true
        if let h = q.hit {
            let snap = NSEvent.modifierFlags.contains(.command) ? 1.0 / 96 : app.snap
            if q.resizing {
                let l0 = pos[NoteKey(h)]?.1 ?? 0.5; let now = max(0.05, ((d.location.x / beat - h.time) / snap).rounded() * snap); _ = l0
                app.setNotes(q.start.map { n in var n = n; if q.picked.contains(NoteKey(n)) { n.length = max(snap, now) }; return n }, key: "resize")
            } else {
                let at = ((h.time + d.translation.width / beat) / snap).rounded() * snap, dt = d.translation.width.magnitude < 4 ? 0 : at - h.time, i0 = all.firstIndex(of: h.pitch) ?? 0, di = Int((d.translation.height / rowH).rounded()), to = all[min(all.count - 1, max(0, i0 + di))], key = app.song.key
                // In-key view moves by steps of the scale, so chords stay in key too.
                var moved: [GridNote] = [], res: [GridNote] = []
                for n in q.start { var n = n; if q.picked.contains(NoteKey(n)) { n.time = min(app.sectionLength - 0.02, max(0, n.time + dt)); if to != h.pitch { let j = all.firstIndex(of: n.pitch); n.pitch = app.onlyKeyNotes && key.scale != .chromatic ? all[min(all.count - 1, max(0, (j ?? 0) + di))] : n.pitch + to - h.pitch }; moved.append(n) }; res.append(n) }
                let was = app.pickedNotes.first?.pitch; app.setNotes(res, select: moved, key: "move"); if let p = moved.first?.pitch, p != was, moved.count == 1 { app.hear([p]) }
            }
        } else {
            let b = CGRect(x: min(d.startLocation.x, d.location.x), y: min(d.startLocation.y, d.location.y), width: abs(d.translation.width), height: abs(d.translation.height)); q.box = b
            app.picked = q.picked.union(notes.filter { n in guard let i = all.firstIndex(of: n.pitch), let p = pos[NoteKey(n)] else { return false }; return CGRect(x: p.0 * beat, y: CGFloat(i) * rowH, width: p.1 * beat, height: rowH).intersects(b) }.map(NoteKey.init))
        }
        drag = q
    }
    private func end(_ d: DragGesture.Value, _ notes: [GridNote], _ pos: [NoteKey: (Double, Double)], _ all: [Int], _ beat: CGFloat) {
        defer { drag = nil }
        guard let q = drag, !q.moved, q.hit == nil else { return }
        if !app.picked.isEmpty, !NSEvent.modifierFlags.contains(.shift) { app.picked = []; return }   // first click lets go of the selection
        let i = Int(d.location.y / rowH), t = (d.location.x / beat / app.snap + 0.001).rounded(.down) * app.snap
        if all.indices.contains(i), t < app.sectionLength { app.addNote(at: t, all[i]); app.picked = [] }
    }
    @ViewBuilder private func menu(_ notes: [GridNote], _ pos: [NoteKey: (Double, Double)], _ all: [Int], _ beat: CGFloat) -> some View {
        let n = over.flatMap { hit($0, notes, pos, all, beat) }
        if n != nil || !app.picked.isEmpty {
            Button("Delete") { if let n, !app.picked.contains(NoteKey(n)) { app.picked = [NoteKey(n)] }; app.deletePicked() }
            Button("Repeat") { if let n, !app.picked.contains(NoteKey(n)) { app.picked = [NoteKey(n)] }; app.duplicatePicked() }
        }
        Button("Select All") { app.picked = Set(notes.map(NoteKey.init)) }
    }
}
/// Beat inside the open section, or nil while the song is elsewhere.
@MainActor func local(_ app: AppModel) -> Double? {
    let b = app.engine.beat(); if app.loopSection { return b < 0 ? nil : b }
    guard let u = app.useID, let s = app.song.startBeat(of: u), b >= s, b < s + app.sectionLength else { return nil }
    return b - s
}
struct SectionPlayhead: View {
    @Environment(AppModel.self) private var app
    var width: CGFloat, height: CGFloat
    var body: some View { if app.playing { TimelineView(.animation) { _ in if let b = local(app) { Rectangle().fill(Look.head).frame(width: 1.5, height: height).offset(x: max(0, b / max(0.1, app.sectionLength) * width)) } } } }
}

// MARK: Drums

struct DrumEditor: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let lanes = app.part?.lanes ?? [], tint = Look.hue(app.track?.color ?? 0)
        if lanes.isEmpty {
            VStack(spacing: 14) {
                Text("Start a beat").font(.title2.weight(.semibold))
                HStack(spacing: 10) { Button("Use a Pattern") { app.stepIdea(1); if !app.playing { app.play(from: 0) } }.buttonStyle(.borderedProminent); Button { app.record() } label: { Label("Record", systemImage: "record.circle") } }.controlSize(.large)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else { GeometryReader { g in let h = min(58, max(32, (g.size.height - 56) / CGFloat(lanes.count) - 6)); ScrollView { VStack(spacing: 6) { ForEach(lanes) { l in DrumRow(lane: l, length: app.drumLength, tint: tint, height: h) }; AddDrums().padding(.top, 6) }.padding(.horizontal, 16).padding(.bottom, 16) } } }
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
struct DrumRow: View {
    @Environment(AppModel.self) private var app
    var lane: Lane, length: Double, tint: Color, height: CGFloat = 34
    @State private var mode: Mode?
    @State private var seen = Set<Int>()
    @State private var base = 0.0
    @State private var over: Int?
    enum Mode { case add, pending(Int), velocity(Int), erase }
    var body: some View {
        let pad = lane.steps.first?.notes.first?.pitch ?? 36, r = app.song.rhythm(lane.rhythm).map { NoteEdit.repeated($0, to: length) } ?? Rhythm(name: "", length: length)
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Text(lane.name).font(.body).lineLimit(1).foregroundStyle(lane.muted ? .secondary : .primary); Spacer(minLength: 0)
                if app.keysOpen || app.recording != nil { Text(Keys.padLabel(pad)).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                if lane.muted { Image(systemName: "speaker.slash.fill").font(.caption).foregroundStyle(.red) }
            }.frame(width: 104, height: height).contentShape(Rectangle()).onTapGesture { app.laneID = lane.id; app.engine.audition(app.trackID ?? "", pad, 0.9) }.help("Click to hear it")
                .contextMenu { Button(lane.muted ? "Unmute" : "Mute") { app.editLane(lane.id) { $0.muted.toggle() } }; Button("Tap This Rhythm") { app.laneID = lane.id; app.beginTap() }; Menu("Change to") { ForEach(DrumKit.slots, id: \.0) { s in Button(s.1) { app.editLane(lane.id) { $0.steps = [NoteStep([s.0])]; $0.name = s.1 } } } }; Menu("Ready-Made Rhythm") { ForEach(["Kick", "Snare", "Hats", "Pulse", "Syncopated"], id: \.self) { c in Menu(c) { ForEach(RhythmLibrary.all.filter { $0.category == c }) { q in Button(q.name) { app.editDrum(lane.id) { x in let m = NoteEdit.repeated(q.make(), to: x.length); x.hits = m.hits; x.grid = m.grid } } } } } }; Button("Clear") { app.editDrum(lane.id) { $0.hits = [] } }; Divider(); Button("Remove \(lane.name)") { app.editPart { p, _ in p.lanes.removeAll { $0.id == lane.id } } } }
            steps(r)
        }.opacity(lane.muted ? 0.5 : 1)
    }
    private func steps(_ r: Rhythm) -> some View {
        GeometryReader { g in
            let n = r.stepCount, w = g.size.width / CGFloat(n), per = max(1, Int((1 / r.grid).rounded())), perBar = max(1, Int((app.song.barLength / r.grid).rounded()))
            ZStack(alignment: .topLeading) {
                Canvas { c, s in
                    for i in 0..<n { let gap: CGFloat = w > 12 ? 1.5 : 0.75; c.fill(Path(roundedRect: CGRect(x: CGFloat(i) * w + gap, y: 0, width: w - gap * 2, height: s.height), cornerRadius: min(5, w * 0.2)), with: .color(over == i && mode == nil ? tint.opacity(0.3) : Color.primary.opacity((i / per) % 2 == 0 ? 0.1 : 0.055))); if i > 0, i % perBar == 0 { c.fill(Path(CGRect(x: CGFloat(i) * w - 1, y: 0, width: 2, height: s.height)), with: .color(Look.text.opacity(0.5))) } }
                    for h in r.hits {
                        let i = min(n - 1, max(0, Int((h.time / r.grid).rounded()))), gap: CGFloat = w > 12 ? 1.5 : 0.75, hh = s.height * (0.3 + 0.7 * h.velocity), q = CGRect(x: CGFloat(i) * w + gap, y: s.height - hh, width: w - gap * 2, height: hh)
                        c.fill(Path(roundedRect: q, cornerRadius: min(5, w * 0.2)), with: .color(tint.opacity(h.chance < 1 ? 0.45 : 0.5 + 0.5 * h.velocity)))
                        if h.roll > 1 { for k in 1..<h.roll { c.fill(Path(CGRect(x: q.minX + q.width * CGFloat(k) / CGFloat(h.roll) - 0.75, y: q.minY, width: 1.5, height: q.height)), with: .color(.black.opacity(0.6))) } }
                    }
                }
                if app.playing { TimelineView(.animation) { _ in if let b = local(app) { Rectangle().fill(Look.head).frame(width: 1.5).offset(x: b.truncatingRemainder(dividingBy: length) / length * g.size.width - 1) } }.allowsHitTesting(false) }
                Canvas { c, s in guard app.recording == .notes else { return }; for x in app.liveNotes where x.pitch == (lane.steps.first?.notes.first?.pitch ?? -1) { c.fill(Path(roundedRect: CGRect(x: x.time.truncatingRemainder(dividingBy: length) / length * s.width - 2, y: 2, width: 5, height: s.height - 4), cornerRadius: 2), with: .color(Look.rec)) } }.allowsHitTesting(false)
            }.contentShape(Rectangle()).onContinuousHover { p in if case .active(let q) = p { over = min(n - 1, max(0, Int(q.x / w))) } else { over = nil } }
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in drag(d, r, n, w) }.onEnded { _ in if case .pending(let p) = mode { app.editDrum(lane.id) { $0.toggle(step: p) } }; mode = nil; seen = [] })
                .contextMenu { if let o = over, let h = r.hitIndex(atStep: o) {
                    Menu("Roll") { ForEach([1, 2, 3, 4, 6, 8], id: \.self) { k in Button(k == 1 ? "Single hit" : "\(k) quick hits") { set(o) { $0.roll = k } } } }
                    Menu("Strength") { ForEach([1.0, 0.8, 0.6, 0.4, 0.2], id: \.self) { v in Button("\(Int(v * 100))%") { set(o) { $0.velocity = v } } } }
                    Menu("Plays") { ForEach([1.0, 0.75, 0.5, 0.25], id: \.self) { c in Button(c == 1 ? "Every time" : "\(Int(c * 100))% of the time") { set(o) { $0.chance = c } } } }
                    Button("Remove") { app.editDrum(lane.id) { $0.toggle(step: o) } }; let _ = h
                } else if let o = over { Button("Add a Hit") { app.editDrum(lane.id) { $0.toggle(step: o) } } } }
                .accessibilityElement(children: .ignore).accessibilityLabel("\(lane.name) steps").accessibilityValue(r.pattern)
        }.frame(height: height)
    }
    private func set(_ s: Int, _ f: @escaping (inout Hit) -> Void) { app.editDrum(lane.id) { if let i = $0.hitIndex(atStep: s) { f(&$0.hits[i]) } } }
    private func drag(_ d: DragGesture.Value, _ r: Rhythm, _ n: Int, _ w: CGFloat) {
        if app.swallows(start: d.translation == .zero) { return }
        let i = min(n - 1, max(0, Int(d.location.x / w)))
        if mode == nil { app.laneID = lane.id; if let h = r.hitIndex(atStep: i) { mode = .pending(i); base = r.hits[h].velocity } else { mode = .add; seen = [i]; app.editDrum(lane.id, "paint") { $0.toggle(step: i) }; if let p = lane.steps.first?.notes.first?.pitch, !app.playing { app.engine.audition(app.trackID ?? "", p, 0.85) } } }
        switch mode! {
        case .add: if seen.insert(i).inserted { app.editDrum(lane.id, "paint") { if $0.hitIndex(atStep: i) == nil { $0.toggle(step: i) } } }
        case .pending(let p): if abs(d.translation.height) > 5, abs(d.translation.height) > abs(d.translation.width) { mode = .velocity(p) } else if i != p { mode = .erase; seen = [p, i]; app.editDrum(lane.id, "paint") { x in for q in [p, i] where x.hitIndex(atStep: q) != nil { x.toggle(step: q) } } }
        case .velocity(let p): app.editDrum(lane.id, "velocity") { if let h = $0.hitIndex(atStep: p) { $0.hits[h].velocity = min(1, max(0.08, base - d.translation.height / 60)) } }
        case .erase: if seen.insert(i).inserted { app.editDrum(lane.id, "paint") { if $0.hitIndex(atStep: i) != nil { $0.toggle(step: i) } } }
        }
    }
}
