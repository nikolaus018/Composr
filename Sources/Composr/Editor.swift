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
            if app.tab == .automation { Button("Done") { app.tab = .notes } } else if track.kind == .instrument, !app.picked.isEmpty { SelectionBar() } else if track.kind == .audio {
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
/// What you can do with the selected notes, always in the same place.
struct SelectionBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let n = app.pickedNotes, v = n.map(\.velocity).max() ?? 0.8
        HStack(spacing: 14) {
            Text(n.count == 1 ? Pitch.name(n[0].pitch, flats: app.song.key.prefersFlats) : "\(n.count) Notes").foregroundStyle(.secondary).monospacedDigit()
            HStack(spacing: 6) { Image(systemName: "speaker.wave.1").foregroundStyle(.secondary); Slider(value: Binding(get: { v }, set: { x in let k = x / max(0.02, v); app.changePicked("strength", solid: false) { $0.velocity = min(1, max(0.05, $0.velocity * k)) } }), in: 0.05...1) { Text("Strength") }.labelsHidden().controlSize(.small).frame(width: 90) }.help("How hard the notes are played")
            Button("Repeat", systemImage: "plus.square.on.square") { app.duplicatePicked() }.help("Repeat these notes after themselves (⌘D)")
            Button("Delete", systemImage: "trash") { app.deletePicked() }.help("Delete these notes (Delete key)")
            Button("Done") { app.picked = [] }
        }.labelStyle(.iconOnly)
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
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in drag(d, r, n, w) }.onEnded { _ in if case .pending(let p) = mode { haptic(.levelChange); app.editDrum(lane.id) { $0.toggle(step: p) } }; mode = nil; seen = [] })
                .contextMenu { if let o = over, let h = r.hitIndex(atStep: o) {
                    Menu("Roll") { ForEach([1, 2, 3, 4, 6, 8], id: \.self) { k in Button(k == 1 ? "Single hit" : "\(k) quick hits") { set(o) { $0.roll = k } } } }
                    Menu("Strength") { ForEach([1.0, 0.8, 0.6, 0.4, 0.2], id: \.self) { v in Button("\(Int(v * 100))%") { set(o) { $0.velocity = v } } } }
                    Menu("Plays") { ForEach([1.0, 0.75, 0.5, 0.25], id: \.self) { c in Button(c == 1 ? "Every time" : "\(Int(c * 100))% of the time") { set(o) { $0.chance = c } } } }
                    Button("Remove") { app.editDrum(lane.id) { $0.toggle(step: o) } }; let _ = h
                } else if let o = over { Button("Add a Hit") { app.editDrum(lane.id) { $0.toggle(step: o) } } } }
                .overlay(alignment: .topLeading) { if case .velocity(let p) = mode, let h = r.hitIndex(atStep: p) { Text("\(Int((r.hits[h].velocity * 100).rounded()))%").font(.caption.weight(.semibold).monospacedDigit()).padding(.horizontal, 5).padding(.vertical, 2).background(.regularMaterial, in: Capsule()).fixedSize().offset(x: CGFloat(p) * w + 4, y: 4).allowsHitTesting(false) } }
                .accessibilityElement(children: .ignore).accessibilityLabel("\(lane.name) steps").accessibilityValue(r.pattern)
        }.frame(height: height)
    }
    private func set(_ s: Int, _ f: @escaping (inout Hit) -> Void) { app.editDrum(lane.id) { if let i = $0.hitIndex(atStep: s) { f(&$0.hits[i]) } } }
    private func drag(_ d: DragGesture.Value, _ r: Rhythm, _ n: Int, _ w: CGFloat) {
        if app.swallows(start: d.translation == .zero) { return }
        let i = min(n - 1, max(0, Int(d.location.x / w)))
        if mode == nil { app.laneID = lane.id; if let h = r.hitIndex(atStep: i) { mode = .pending(i); base = r.hits[h].velocity } else { mode = .add; seen = [i]; haptic(); app.editDrum(lane.id, "paint") { $0.toggle(step: i) }; if let p = lane.steps.first?.notes.first?.pitch, !app.playing { app.engine.audition(app.trackID ?? "", p, 0.85) } } }
        switch mode! {
        case .add: if seen.insert(i).inserted { haptic(); app.editDrum(lane.id, "paint") { if $0.hitIndex(atStep: i) == nil { $0.toggle(step: i) } } }
        case .pending(let p): if abs(d.translation.height) > 7, abs(d.translation.height) > abs(d.translation.width) * 1.3 { mode = .velocity(p) } else if i != p { mode = .erase; seen = [p, i]; app.editDrum(lane.id, "paint") { x in for q in [p, i] where x.hitIndex(atStep: q) != nil { x.toggle(step: q) } } }
        case .velocity(let p): app.editDrum(lane.id, "velocity") { if let h = $0.hitIndex(atStep: p) { $0.hits[h].velocity = min(1, max(0.08, base - d.translation.height / 60)) } }
        case .erase: if seen.insert(i).inserted { haptic(); app.editDrum(lane.id, "paint") { if $0.hitIndex(atStep: i) != nil { $0.toggle(step: i) } } }
        }
    }
}
