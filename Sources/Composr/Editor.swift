import SwiftUI
import ComposrCore
import ComposrEngine

/// Under the playlist: the pattern's steps, or one channel's notes.
struct Editor: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: 0) {
            Group { if app.build != nil { BuildBar() } else if app.review != nil { ReviewBar() } else { EditorBar() } }.frame(height: 42)
            if app.tab == .automation, let t = app.track { AutomationEditor(track: t) } else if app.pane == .steps { RackView() } else if let t = app.track, t.kind == .audio { AudioEditor() } else if let t = app.track, t.kind == .instrument { NoteGrid().padding(.horizontal, 14).padding(.bottom, 12) } else {
                VStack(spacing: 12) { Text("Nothing to write notes for yet").font(.title3.weight(.semibold)); Text("Pick a sound from the browser, or record something.").foregroundStyle(.secondary); HStack { Button("Show Sounds") { app.browsing = true; app.browser.kind = .sounds }.buttonStyle(.borderedProminent); Button("Add Voice") { app.addVoice() } } }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.panel).overlay { if app.recording != nil { CountIn() } }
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
struct EditorBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        HStack(spacing: 14) {
            Picker("Editor", selection: $app.pane) { Text(app.voiceOnly ? "Voices" : "Steps").tag(AppModel.Pane.steps); Text((app.pane == .roll || app.voiceOnly) && app.track?.kind == .audio ? "Recording" : "Piano Roll").tag(AppModel.Pane.roll) }.pickerStyle(.segmented).labelsHidden().fixedSize().help("Steps (⌘1) or piano roll (⌘2)")
            if app.blockDiffers, app.recording == nil, let u = app.use { Menu("Only This Block", systemImage: "square.dashed") { Button("Make It Its Own Pattern") { app.makeUnique(u.id) }; Button("Go Back to the Pattern") { app.resetBlock() } }.fixedSize().help("This block plays \(app.section?.name ?? "the pattern") a little differently. What you change here stays in this block.") }
            if app.recording != nil { Spacer(); Text(app.openEnded ? "Play as long as you like" : app.loopSection ? "It repeats until you stop" : "Recording over the song").foregroundStyle(.secondary); Button { app.togglePlay() } label: { Label("Stop", systemImage: "stop.fill") }.buttonStyle(.borderedProminent).tint(.red).help("Finish recording (Space)")
            } else if app.tab == .automation { Text(app.track?.name ?? "").fontWeight(.semibold); Spacer(); Button("Done") { app.tab = .notes } } else if app.pane == .steps { StepsBar() } else { RollBar() }
        }.menuStyle(.button).buttonStyle(.borderless).lineLimit(1).padding(.horizontal, 14)
    }
}
struct StepsBar: View {
    @Environment(AppModel.self) private var app
    @State private var asking = false
    @State private var bars = ""
    var body: some View {
        Menu("\(app.section?.bars ?? 1) Bar\(app.section?.bars == 1 ? "" : "s")") { ForEach([1, 2, 3, 4, 6, 8, 12, 16], id: \.self) { n in Button("\(n) Bar\(n == 1 ? "" : "s")") { app.setBars(n) } }; Button("Other…") { bars = "\(app.section?.bars ?? 1)"; asking = true }; Divider(); Button("Double, Repeating What's There") { app.doubleSection() } }.fixedSize().help("How long this pattern is")
            .alert("Pattern Length", isPresented: $asking) { TextField("Bars", text: $bars); Button("Set") { if let n = Int(bars.trimmingCharacters(in: .whitespaces)), (1...512).contains(n) { app.setBars(n) } else { NSSound.beep() } }; Button("Cancel", role: .cancel) {} } message: { Text("From 1 to 512 bars.") }
        if !app.voiceOnly { Menu(["0.25": "1/16 Steps", "0.125": "1/32 Steps", "0.5": "1/8 Steps"][String(grid)] ?? "Triplets") { Picker("Steps", selection: Binding(get: { grid }, set: { g in app.setGrid(g) })) { Text("1/8 Steps").tag(0.5); Text("1/16 Steps").tag(0.25); Text("1/32 Steps").tag(0.125); Text("Triplets").tag(1.0 / 3) }.pickerStyle(.inline).labelsHidden() }.fixedSize().help("How finely the steps divide the bar")
        HStack(spacing: 6) { Text("Swing").foregroundStyle(.secondary); Slider(value: Binding(get: { app.swing }, set: { app.setSwing($0) }), in: 50...70).controlSize(.mini).frame(width: 80).labelsHidden().accessibilityLabel("Swing"); Text(app.swing < 50.5 ? "Off" : "\(Int(app.swing.rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 32, alignment: .leading) }.help("Moves every second step later, for the whole pattern") }
        Spacer(minLength: 0)
        Menu("More", systemImage: "ellipsis.circle") { Button("Keep What I Just Played") { app.keepRecent() }; Button("Change a Control Over Time") { app.tab = .automation }.disabled(app.track == nil); Divider(); Button("Clear Pattern", role: .destructive) { app.clearPattern() } }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
    }
    private var grid: Double { app.section?.parts.values.flatMap(\.lanes).filter { $0.follow == .off && $0.steps.count == 1 }.compactMap { app.song.rhythm($0.rhythm)?.grid }.first ?? 0.25 }
}
struct RollBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        let tunes = app.song.parts.filter { $0.kind != .drums }, has = app.part?.lanes.isEmpty == false
        if let t = app.track, t.kind != .drums {
            Menu(t.name) { ForEach(tunes) { x in Button { app.trackID = x.id } label: { if x.id == t.id { Label(x.name, systemImage: "checkmark") } else { Text(x.name) } } } }.fontWeight(.semibold).fixedSize().help("Which channel you're writing for")
            if t.kind == .instrument { Button { app.choosing.toggle() } label: { HStack(spacing: 4) { ViewThatFits(in: .horizontal) { Text("Sound: \(t.sound?.sampler != nil ? "Your Sample" : t.sound?.preset ?? "")").fixedSize(); Text("Sound").fixedSize() }.foregroundStyle(Color.primary); Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary) } }.help("Change the sound (⌘B)").popover(isPresented: $app.choosing, arrowEdge: .bottom) { SoundList().frame(width: 280, height: 440) } }
        }
        Spacer(minLength: 4)
        if app.track?.kind == .audio { AudioBar() } else if app.track?.kind == .instrument {
            if !app.picked.isEmpty { SelectionBar() } else {
                Menu("Snap: \(snaps.first { abs($0.1 - app.snap) < 0.001 }?.0 ?? "Off")") { Picker("Snap", selection: $app.snap) { ForEach(snaps, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.inline).labelsHidden() }.fixedSize().help("What notes snap to. Hold ⌘ to ignore it.")
                if has { Menu(app.compact ? "Timing" : "Timing: \(app.song.feel(app.part?.feel)?.name ?? "Straight")") { Picker("Feel", selection: Binding(get: { app.part?.feel ?? "straight" }, set: { v in app.editPart { p, _ in p.feel = v; p.push = 0 } })) { ForEach(app.song.feels.filter { $0.id != "straight12" || app.part?.feel == "straight12" }) { Text($0.name).tag($0.id) } }.pickerStyle(.inline).labelsHidden(); Divider(); Button("Use for Every Channel") { app.shareFeel() }; Button("Adjust…") { app.side = .part; app.inspecting = true; app.assistant.open = false } }.fixedSize().help("Swing and timing") }
            }
            MoreMenu()
        }
    }
    private var snaps: [(String, Double)] { [("Beat", 1), ("1/8", 0.5), ("1/16", 0.25), ("1/32", 0.125), ("Triplets", 1.0 / 3), ("Off", 1.0 / 96)] }
}
struct AudioBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        if let clips = app.part?.clips, let c = clips.first(where: { $0.id == app.clipID }) ?? clips.first {
            if clips.count > 1 { Picker("Recording", selection: Binding(get: { c.id }, set: { app.clipID = $0 })) { ForEach(clips) { x in Text("\(x.name), Bar \(Int(x.start / app.song.barLength) + 1)").tag(x.id) } }.labelsHidden().fixedSize() }
            if app.tuning { Toggle("Correct Pitch", isOn: Binding(get: { c.tuning.on }, set: { v in app.editPart { p, _ in if let i = p.clips.firstIndex(where: { $0.id == c.id }) { p.clips[i].tuning.on = v; if v, p.clips[i].stretch == .off { p.clips[i].stretch = .voice } } } })).toggleStyle(.switch).controlSize(.small) }
            Picker("View", selection: $app.tuning) { Text(c.takes.count > 1 ? "Takes" : "Sound").tag(false); Text("Tuning").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        Menu("More", systemImage: "ellipsis.circle") { Button("Import Audio…") { app.importPanel() }; Button("Change a Control Over Time") { app.tab = .automation }; Button("Recording Settings…") { app.side = .part; app.inspecting = true; app.assistant.open = false } }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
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
/// Everything that isn't needed every minute.
struct MoreMenu: View {
    @Environment(AppModel.self) private var app
    @State private var chords = false
    var body: some View {
        let has = app.part?.lanes.isEmpty == false
        Menu("More", systemImage: "ellipsis.circle") {
            Menu("Note Lengths: \(app.lengthName)") { Picker("Length", selection: Binding(get: { app.lane?.articulation.style == .cut ? .legato : app.lane?.articulation.style ?? .legato }, set: { app.setLength($0) })) { Text("Connected").tag(Articulation.Style.legato); Text("Short").tag(Articulation.Style.short); Text("Ring On").tag(Articulation.Style.ring); Text("As Played").tag(Articulation.Style.played) }.pickerStyle(.inline).labelsHidden() }.disabled(!has)
            Button("Play Notes, Then Tap Rhythm") { app.beginBuild() }; Button("Tap a New Rhythm") { app.beginTap() }.disabled(!has); Button("Keep What I Just Played") { app.keepRecent() }; Divider()
            Toggle("Only Notes in \(app.song.key.name.capitalized)", isOn: Bindable(app).onlyKeyNotes); Toggle("Show Other Channels Faintly", isOn: Bindable(app).ghosts); Divider()
            Button("Chords…") { chords = true }; Button("Read Chords from This Channel") { app.readChords() }.disabled(!has)
            if (app.part?.lanes.count ?? 0) > 1 { Picker("Work On", selection: Bindable(app).laneID) { Text("Both Hands").tag(ID?.none); ForEach(app.part?.lanes ?? []) { Text($0.name).tag(ID?.some($0.id)) } } }
            Divider(); Button("Change a Control Over Time") { app.tab = .automation }; Button("Sound and Effects…") { app.side = .sound; app.inspecting = true; app.assistant.open = false }; Divider(); Button("Clear", role: .destructive) { app.setNotes([]) }.disabled(!has)
        }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().popover(isPresented: $chords, arrowEdge: .bottom) { ChordField() }
    }
}
/// The pattern's chords, typed. They light up the matching rows in the piano roll.
struct ChordField: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Chords in \(app.section?.name ?? "")").font(.headline); Text("One per bar, or use | between bars to fit several. Their notes light up in the piano roll.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Field(prompt: "Am7 | F C/E | G", value: app.section?.chords.isEmpty == false ? Progression.format(app.section?.chords ?? [], barLength: app.song.barLength, length: app.sectionLength, flats: app.song.key.prefersFlats) : "", width: 360, big: true) { t in guard let c = Progression.parse(t, barLength: app.song.barLength) else { return false }; app.setChords(c.filter { $0.beat < app.sectionLength - 0.01 }); return true }
        }.padding(16).frame(width: 392)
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
/// Beat inside the open pattern, or nil while the song is elsewhere.
@MainActor func local(_ app: AppModel) -> Double? {
    let b = app.engine.beat(); if app.loopSection { return b < 0 ? nil : b }
    // In song mode the pattern may be playing anywhere in the playlist, or not at all.
    guard let p = app.song.placed.first(where: { $0.use.section == app.sectionID && b >= $0.start && b < $0.end }), p.natural > 0 else { return nil }
    return (b - p.start).truncatingRemainder(dividingBy: p.natural)
}
struct SectionPlayhead: View {
    @Environment(AppModel.self) private var app
    var width: CGFloat, height: CGFloat
    var body: some View { if app.playing { TimelineView(.animation) { _ in if let b = local(app) { Rectangle().fill(Look.head).frame(width: 1.5, height: height).offset(x: max(0, b / max(0.1, app.sectionLength) * width)) } } } }
}
