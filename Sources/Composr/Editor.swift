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
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.panel).overlay { if app.recording != nil { CountIn() } }
        }
    }
}
/// The count-in, big enough to see while your hands are on the keys.
struct CountIn: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let b = app.engine.beat(), n = Int((-b).rounded(.up)), part = 1 - (-b - Double(n - 1))
            if b < -0.001, n < 32 { Text("\(n)").font(.system(size: 150, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(.red).opacity(1 - part * 0.6).scaleEffect(1 - part * 0.12).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.allowsHitTesting(false).accessibilityHidden(true)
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
            if app.recording != nil { Text(app.openEnded ? "Play as long as you like" : "It repeats until you stop").foregroundStyle(.secondary); Button { app.togglePlay() } label: { Label("Stop", systemImage: "stop.fill") }.buttonStyle(.borderedProminent).tint(.red).help("Finish recording (Space)") } else if app.tab == .automation { Button("Done") { app.tab = .notes } } else if track.kind == .instrument, !app.picked.isEmpty { SelectionBar() } else if track.kind == .audio {
                if let clips = app.part?.clips, let c = clips.first(where: { $0.id == app.clipID }) ?? clips.first {
                    if clips.count > 1 { Picker("Recording", selection: Binding(get: { c.id }, set: { app.clipID = $0 })) { ForEach(clips) { x in Text("\(x.name), Bar \(Int(x.start / app.song.barLength) + 1)").tag(x.id) } }.labelsHidden().fixedSize() }
                    if app.tuning { Toggle("Correct Pitch", isOn: Binding(get: { c.tuning.on }, set: { v in app.editPart { p, _ in if let i = p.clips.firstIndex(where: { $0.id == c.id }) { p.clips[i].tuning.on = v; if v, p.clips[i].stretch == .off { p.clips[i].stretch = .voice } } } })).toggleStyle(.switch).controlSize(.small) }
                    Picker("View", selection: $app.tuning) { Text(c.takes.count > 1 ? "Takes" : "Recording").tag(false); Text("Tuning").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Menu("More", systemImage: "ellipsis.circle") { Button("Import Audio…") { app.importPanel() }; Button("Automation") { app.tab = .automation }; Button("Recording Settings…") { app.side = .part; app.inspecting = true } }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
                }
            } else if app.isPlayable {
                PatternMenu()
                if has, !app.isDrums {  Menu(app.lengthName) { Picker("Length", selection: Binding(get: { app.lane?.articulation.style == .cut ? .legato : app.lane?.articulation.style ?? .legato }, set: { app.setLength($0) })) { Text("Connected").tag(Articulation.Style.legato); Text("Short").tag(Articulation.Style.short); Text("Ring On").tag(Articulation.Style.ring); Text("As Played").tag(Articulation.Style.played) }.pickerStyle(.inline).labelsHidden() }.help("How long every note lasts") }
                if has {  Menu(app.song.feel(app.part?.feel)?.name ?? "Feel") { Picker("Feel", selection: Binding(get: { app.part?.feel ?? "straight" }, set: { v in app.editPart { p, _ in p.feel = v; p.push = 0 } })) { ForEach(app.song.feels.filter { $0.id != "straight12" || app.part?.feel == "straight12" }) { Text($0.name).tag($0.id) } }.pickerStyle(.inline).labelsHidden(); Divider(); Button("Use for Every Part Here") { app.shareFeel() }; Button("Adjust…") { app.side = .part; app.inspecting = true } }.help("Swing and timing") }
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
