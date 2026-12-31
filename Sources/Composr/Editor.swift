import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// Under the tracks: the open region's steps, notes or recording.
struct Editor: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let _ = app.settled
        VStack(spacing: 0) {
            Group { if app.review != nil { ReviewBar() } else if app.overlap != nil { OverlapBar() } else { EditorBar() } }.frame(
                height: 42)
            if app.tab == .automation, let t = app.track {
                AutomationEditor(track: t)
            } else if app.section == nil, app.recording != .notes, let t = app.track {
                NoRegion(track: t)
            } else if app.pane == .steps, app.track?.kind != .audio, app.track?.kind != .instrument {
                RackView()
            } else if let t = app.track, t.kind == .audio {
                AudioEditor()
            } else if let t = app.track, t.kind == .instrument {
                if app.listing {
                    EventList().padding(.horizontal, 14).padding(.bottom, 12)
                } else {
                    NoteGrid().padding(.horizontal, 14).padding(.bottom, 12)
                }
            } else {
                VStack(spacing: 12) {
                    Text("Nothing to write notes for yet").font(.title3.weight(.semibold))
                    Text("Pick a sound from the browser, or record something.").foregroundStyle(.secondary)
                    HStack {
                        Button("Show Sounds") {
                            app.browsing = true
                            app.browser.kind = .sounds
                            app.browser.cursor = .search
                        }.buttonStyle(.borderedProminent)
                        Button("Add Voice") { app.addVoice() }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.panel).overlay { if app.recording != nil { CountIn() } }
    }
}
/// A track was chosen that has nothing on it yet.
struct NoRegion: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        VStack(spacing: 12) {
            if track.kind == .audio {
                Text("Nothing recorded on \(track.name) yet").font(.title3.weight(.semibold))
                HStack {
                    Button("Record", systemImage: "record.circle") { app.record(on: track.id) }.buttonStyle(.borderedProminent).tint(.red)
                    Button("Import Audio\u{2026}") { app.importPanel() }
                }.disabled(app.recording != nil)
                MicChoice()
            } else {
                Text("\(track.name) has nothing to play yet").font(.title3.weight(.semibold))
                HStack {
                    Button("New Region") {
                        app.newRegion(on: track.id, at: app.barAtHead)
                    }.buttonStyle(.borderedProminent)
                    Button("Record") { app.record(on: track.id) }
                }.disabled(app.recording != nil)
                Text("Or double-click in its lane where it should start.").foregroundStyle(.secondary)
                let rest = app.unused(track.id)
                if !rest.isEmpty {
                    Menu("Place an Unused Region") {
                        ForEach(rest) { x in
                            Button(x.name) {
                                app.place(unused: x.id, at: app.barAtHead)
                            }
                        }
                    }.fixedSize().help("Written before, but not in the song yet")
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
/// The count-in, big enough to see while your hands are on the keys.
struct CountIn: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let b = app.engine.beat() / app.head.unit
            let n = Int((-b).rounded(.up))
            let part = 1 - (-b - Double(n - 1))
            if b < -0.001, n < 32 {
                Text("\(n)").font(.system(size: 150, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(.red).opacity(
                    1 - part * 0.6
                ).scaleEffect(Look.still ? 1 : 1 - part * 0.12).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct EditorBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        HStack(spacing: 14) {
            Picker(
                "Editor",
                selection: Binding(
                    get: { app.tab == .automation ? 2 : app.pane == .steps ? 0 : 1 },
                    set: { n in
                        if n == 2 {
                            if app.track != nil { app.tab = .automation }
                        } else {
                            app.tab = .notes
                            app.pane = n == 0 ? .steps : .roll
                        }
                    })
            ) {
                if app.isDrums { Text("Steps").tag(0) }
                if !app.isDrums { Text(app.track?.kind == .audio ? "Audio" : "Piano Roll").tag(1) }
                Text("Automation").tag(2)
            }.pickerStyle(.segmented).labelsHidden().fixedSize().help(
                Shortcuts.help("Steps", "Steps", "⌘1") + ", " + Shortcuts.help("piano roll", "Piano Roll", "⌘2") + " or "
                    + Shortcuts.help("automation", "Automation", "⌘6"))
            if app.recording == nil, let u = app.use, app.song.isLinked(u.section) {
                Menu("Linked", systemImage: "link") {
                    Button("Unlink from Its Copies") { app.edit(label: "Unlink") { $0.unlink(u.id) } }
                }.fixedSize().help("What you change here changes in all linked copies")
            }
            if app.recording != nil {
                Spacer()
                Text(
                    app.punch != nil
                        ? "Only the selected bars are recorded"
                        : app.isBlank
                            ? app.recording == .audio ? "Sing or play as long as you like" : "Play as long as you like"
                            : app.loopRange != nil ? "Every time round is a take" : "Recording over the song"
                ).foregroundStyle(.secondary)
                Button {
                    app.togglePlay()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }.buttonStyle(.borderedProminent).tint(.red).help("Finish recording (Space)")
            } else if app.tab == .automation {
                TrackChoice(app.song.tracks.filter { $0.kind != .master || $0.id == app.trackID }, on: app.trackID).equatable().help(
                    "Which track you’re automating")
                Spacer()
            } else if app.pane == .steps, app.track?.kind != .audio, app.track?.kind != .instrument {
                ViewThatFits(in: .horizontal) {
                    StepsBar(less: 0)
                    StepsBar(less: 1)
                    StepsBar(less: 2)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    RollBar(less: 0)
                    RollBar(less: 1)
                    RollBar(less: 2)
                    RollBar(less: 3)
                }
            }
        }.menuStyle(.button).buttonStyle(.borderless).lineLimit(1).padding(.horizontal, 14).frame(
            minWidth: 0, maxWidth: .infinity, alignment: .leading
        ).clipped()
    }
}
/// Which track is open in the editor. A pop-up button has all its items made each time, so it's only drawn again when they changed and not with every note that's moved.
struct TrackChoice: View, @MainActor Equatable {
    struct Item: Equatable, Identifiable { var id: ID, name: String }
    @Environment(AppModel.self) private var app
    var all: [Item], on: ID?
    init(_ l: [Track], on: ID?) {
        all = l.map { Item(id: $0.id, name: $0.name) }
        self.on = on
    }
    static func == (a: Self, b: Self) -> Bool { a.all == b.all && a.on == b.on }
    var body: some View {
        Picker("Track", selection: Binding(get: { on ?? "" }, set: { app.trackID = $0 })) { ForEach(all) { Text($0.name).tag($0.id) } }
            .labelsHidden().fixedSize()
    }
}
struct SnapChoice: View, @MainActor Equatable {
    @Environment(AppModel.self) private var app
    var on: Double
    static func == (a: Self, b: Self) -> Bool { a.on == b.on }
    private static let all = [("Beat", 1), ("1/8", 0.5), ("1/16", 0.25), ("1/32", 0.125), ("Triplets", 1.0 / 3), ("Off", 1.0 / 96)]
    var body: some View {
        Picker(
            "Snap", selection: Binding(get: { Self.all.first { abs($0.1 - on) < 0.001 }?.1 ?? 1.0 / 96 }, set: { app.snap = $0 })
        ) { ForEach(Self.all, id: \.1) { Text($0.0).tag($0.1) } }.fixedSize()
    }
}
/// `less` leaves out what matters least first, so the bar fits any width and never pushes the rest of the window aside.
struct StepsBar: View {
    @Environment(AppModel.self) private var app
    var less = 0
    @State private var asking = false
    @State private var bars = ""
    var body: some View {
        HStack(spacing: 14) {
            let n = app.sectionLength / app.barHere
            Menu("\(Notation.short(n)) Bar\(abs(n - 1) < 0.01 ? "" : "s")") {
                ForEach([1, 2, 3, 4, 6, 8, 12, 16], id: \.self) { n in Button("\(n) Bar\(n == 1 ? "" : "s")") { app.setBars(n) } }
                Button("Other…") {
                    bars = "\(Int(n.rounded()))"
                    asking = true
                }
                Divider()
                Button("Double Length") { app.doubleSection() }
            }.fixedSize().help("How long this region is before it repeats")
                .alert("Region Length", isPresented: $asking) {
                    TextField("Bars", text: $bars)
                    Button("Set") {
                        if let n = Int(bars.trimmingCharacters(in: .whitespaces)), (1...512).contains(n) {
                            app.setBars(n)
                        } else {
                            beep()
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("From 1 to 512 bars.")
                }
            Picker("Steps", selection: Binding(get: { grid }, set: { g in app.setGrid(g) })) {
                Text("1/8 Steps").tag(0.5)
                Text("1/16 Steps").tag(0.25)
                Text("1/32 Steps").tag(0.125)
                Text("Triplets").tag(1.0 / 3)
                if ![0.5, 0.25, 0.125, 1.0 / 3].contains(grid) { Text("Other").tag(grid) }
            }.labelsHidden().fixedSize().help("How finely the steps divide the bar")
            if less < 2 {
                HStack(spacing: 6) {
                    if less < 1 { Text("Swing").foregroundStyle(.secondary) }
                    Slider(value: Binding(get: { app.swing }, set: { app.setSwing($0) }), in: 50...70).controlSize(.mini).frame(
                        width: 80
                    ).labelsHidden().resets { app.setSwing(50) }.accessibilityLabel("Swing")
                    Text(app.swing < 50.5 ? "Off" : "\(Int(app.swing.rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(
                        width: 32, alignment: .leading)
                }.help("Swing: moves every second step later")
            }
            Spacer(minLength: 0)
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Capture Last Performance") { app.keepRecent() }
                Button("Quantize Hits") { app.quantize() }.disabled(!app.isDrums)
                Divider()
                Button("Clear Region", role: .destructive) { app.clearPattern() }
            }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
        }
    }
    private var grid: Double {
        app.section?.parts.values.flatMap(\.lanes).filter { $0.follow == .off && $0.steps.count == 1 }.compactMap {
            app.song.rhythm($0.rhythm)?.grid
        }.first ?? 0.25
    }
}
struct RollBar: View {
    @Environment(AppModel.self) private var app
    var less = 0
    var body: some View {
        @Bindable var app = app
        return HStack(spacing: 14) {
            let tunes = app.song.parts.filter { $0.kind != .drums }
            let has = app.part?.lanes.isEmpty == false
            if let t = app.track, t.kind != .drums {
                if less < 3 {
                    TrackChoice(tunes, on: t.id).equatable().help("Which track you’re writing for")
                }
                if t.kind == .instrument {
                    Button {
                        app.choosing.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            // A track that's called like its sound doesn't say it twice.
                            Text(
                                less < 1 && t.sound?.preset != t.name
                                    ? "Sound: \(t.sound?.sampler != nil ? "Your Sample" : t.sound?.preset ?? "")" : "Sound"
                            )
                            .foregroundStyle(Color.primary).fixedSize()
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.primary)
                        }
                    }.help(Shortcuts.help("Change the sound", "Choose Sound…", "⌘B")).popover(
                        isPresented: $app.choosing, arrowEdge: .bottom
                    ) {
                        SoundList().frame(width: 280, height: 440).presentationBackground(Look.over)
                    }
                }
            }
            Spacer(minLength: 4)
            if app.track?.kind == .audio {
                AudioBar(less: less)
            } else if app.track?.kind == .instrument {
                if !app.picked.isEmpty {
                    SelectionBar(less: less)
                } else {
                    if app.stepsIn, less < 2 {
                        Text(less < 1 ? "Step input: → rests, ⌫ goes back, Esc ends" : "Step input").foregroundStyle(.secondary)
                    }
                    SnapChoice(on: app.snap).equatable().help("What notes snap to. Hold ⌘ to ignore it")
                    if has {
                        Menu(less > 0 ? "Groove" : "Groove: \(app.song.feel(app.part?.feel)?.name ?? "Straight")") {
                            Picker(
                                "Groove",
                                selection: Binding(
                                    get: { app.part?.feel ?? "straight" },
                                    set: { v in
                                        app.editPart { p, _ in
                                            p.feel = v
                                            p.push = 0
                                        }
                                    })
                            ) {
                                ForEach(app.song.feels.filter { $0.id != "straight12" || app.part?.feel == "straight12" }) {
                                    Text($0.name).tag($0.id)
                                }
                            }.pickerStyle(.inline).labelsHidden()
                            Divider()
                            Button("Apply to the Whole Track") { app.shareFeel(all: false) }
                            Button("Apply to All Tracks") { app.shareFeel() }
                            Button("Make a Groove from This Region") { app.takeGroove() }
                            Button("Quantize, Swing and Humanize…") {
                                app.side = .part
                                app.inspecting = true
                            }
                        }.fixedSize().help("Swing and feel for this region. The notes stay where you put them")
                    }
                }
                MoreMenu()
            }
        }
    }
}
struct AudioBar: View {
    @Environment(AppModel.self) private var app
    var less = 0
    var body: some View {
        @Bindable var app = app
        if let clips = app.part?.clips, let c = clips.first(where: { $0.id == app.clipID }) ?? clips.first {
            if clips.count > 1 {
                Picker("Recording", selection: Binding(get: { c.id }, set: { app.clipID = $0 })) {
                    ForEach(clips) { x in Text("\(x.name), Bar \(Int(app.song.bar(x.start) + 0.001))").tag(x.id) }
                }.labelsHidden().fixedSize()
            }
            if app.tuning, less < 2 {
                Toggle(
                    less < 1 ? "Pitch Correction" : "Tune",
                    isOn: Binding(
                        get: { c.tuning.on },
                        set: { v in
                            app.editPart { p, _ in
                                if let i = p.clips.firstIndex(where: { $0.id == c.id }) {
                                    p.clips[i].tuning.turn(v)
                                    if v, p.clips[i].stretch == .off { p.clips[i].stretch = .voice }
                                }
                            }
                        })
                ).toggleStyle(.switch).controlSize(.small).accessibilityLabel("Pitch Correction")
            }
            if app.tuning, c.voices.count > 1 {
                Picker("Takes", selection: Binding(get: { min(app.tuneVoice, c.voices.count - 1) }, set: { app.tuneVoice = $0 })) {
                    ForEach(c.voices.indices, id: \.self) { n in
                        Text(
                            c.voices[n].map(\.take.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(
                                separator: ", ")
                        ).tag(n)
                    }
                }.labelsHidden().fixedSize().help("These takes sound together. Choose which one to tune")
            }
            Picker("View", selection: $app.tuning) {
                Text(c.takes.count > 1 ? "Takes" : "Waveform").tag(false)
                Text("Pitch").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        Menu("More", systemImage: "ellipsis.circle") {
            Toggle("Hide Silent Takes", isOn: Bindable(app).hidesSilentTakes)
            Divider()
            Button("Import Audio…") { app.importPanel() }
            Button("Audio Settings…") {
                app.side = .part
                app.inspecting = true
            }
        }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
    }
}
/// What you can do with the selected notes, always in the same place.
struct SelectionBar: View {
    @Environment(AppModel.self) private var app
    var less = 0
    var body: some View {
        let n = app.pickedNotes
        let v = n.map(\.velocity).max() ?? 0.8
        HStack(spacing: 14) {
            if less < 2 {
                Text(n.count == 1 ? noteName(n[0].pitch, flats: app.song.key.prefersFlats) : "\(n.count) Notes").foregroundStyle(
                    .secondary
                ).monospacedDigit()
            }
            // Where it's tight the slider goes first: the velocities are right below the notes as well.
            if less < 1 {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.1").foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { v },
                            set: { x in
                                // From what they are now: this closure is older than the last movement, and would add up.
                                let k = x / max(0.02, app.pickedNotes.map(\.velocity).max() ?? v)
                                app.changePicked("velocity", solid: false) { $0.velocity = min(1, max(0.05, $0.velocity * k)) }
                            }), in: 0.05...1
                    ) { Text("Velocity") }.labelsHidden().controlSize(.small).frame(width: 90)
                }.help("Velocity: how hard the notes are played")
            }
            Button("Quantize", systemImage: "square.grid.3x3") { app.quantize() }.help(
                Shortcuts.help("Put these notes exactly on the grid", "Quantize Notes", "⌘U"))
            Button("Duplicate", systemImage: "plus.square.on.square") { app.duplicatePicked() }.help(
                Shortcuts.help("Repeat these notes after themselves", "Duplicate", "⌘D"))
            Button("Delete", systemImage: "trash") { app.deletePicked() }.help("Delete these notes (Delete key)")
            Button("Done") { app.picked = [] }
        }.labelStyle(.iconOnly).fixedSize()
    }
}
/// Everything that isn't needed every minute.
struct MoreMenu: View {
    @Environment(AppModel.self) private var app
    @State private var chords = false
    var body: some View {
        let has = app.part?.lanes.isEmpty == false
        Menu("More", systemImage: "ellipsis.circle") {
            Picker("Note Lengths", selection: Binding(get: { app.lengthStyle }, set: { app.setLength($0) })) {
                ForEach(AppModel.lengths, id: \.0) { Text($0.1).tag($0.0) }
            }.disabled(!has)
            Button(app.picked.isEmpty ? "Quantize All Notes" : "Quantize Selected Notes") { app.quantize() }.disabled(!has)
            Picker("Quantize Strength", selection: Bindable(app).quantizeStrength) {
                ForEach([100, 75, 50, 25], id: \.self) { Text("\($0)%").tag($0) }
            }
            Picker("Draw Notes As", selection: Bindable(app).stamp) {
                Text("Single Notes").tag(Int?.none)
                Divider()
                ForEach(Array(NoteEffects.chordNames.enumerated()), id: \.0) { Text($0.1).tag(Int?.some($0.0)) }
            }
            Button("Capture Last Performance") { app.keepRecent() }
            Toggle("Step Input", isOn: Binding(get: { app.stepInput.on }, set: { _ in app.toggleStepInput() }))
            Divider()
            Toggle("Fold to Scale (\(app.keyHere.name))", isOn: Bindable(app).onlyKeyNotes)
            Toggle("Ghost Notes from Other Tracks", isOn: Bindable(app).ghosts)
            Divider()
            Button("Chords…") { chords = true }
            Button("Detect Chords") { app.readChords() }.disabled(!has)
            if (app.part?.lanes.count ?? 0) > 1 {
                Picker("Work On", selection: Bindable(app).laneID) {
                    Text("Both Hands").tag(ID?.none)
                    ForEach(app.part?.lanes ?? []) { Text($0.name).tag(ID?.some($0.id)) }
                }
            }
            Divider()
            Button("Sound and Effects…") {
                app.side = .sound
                app.inspecting = true
            }
            Divider()
            Button("Delete All Notes", role: .destructive) { app.setNotes([]) }.disabled(!has)
        }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().popover(isPresented: $chords, arrowEdge: .bottom) {
            ChordField().presentationBackground(Look.over)
        }
    }
}
/// The chords under the region, typed. They light up the matching rows in the piano roll.
struct ChordField: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Chords in \(app.section?.name ?? "")").font(.headline)
            Text("One per bar, or use | between bars to fit several. Their notes light up in the piano roll.").font(.callout)
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Field(
                prompt: "Am7 | F C/E | G",
                value: app.context?.chords.isEmpty == false
                    ? Progression.format(
                        app.context?.chords ?? [], barLength: app.barHere, length: app.sectionLength,
                        flats: app.keyHere.prefersFlats) : "", width: 360, big: true
            ) { t in
                guard let c = Progression.parse(t, barLength: app.barHere) else { return false }
                app.setChords(c.filter { $0.beat < app.sectionLength - 0.01 })
                return true
            }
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
                Text(r.passes.count > 1 ? "\(r.passes.count) takes. Keep:" : "Added to the notes that were here.").font(.headline)
                if r.passes.count > 1 {
                    Picker("Take", selection: Binding(get: { r.choice }, set: { app.choosePass($0) })) {
                        ForEach(r.passes.indices, id: \.self) { Text($0 == r.passes.count - 1 ? "Last" : "\($0 + 1)").tag(Int?.some($0)) }
                        Text("Merge All").tag(Int?.none)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if r.over {
                    Toggle("Keep Earlier Notes", isOn: Binding(get: { r.keep }, set: { app.choosePass(r.choice, keep: $0) })).toggleStyle(
                        .checkbox
                    ).fixedSize().padding(.leading, 4).help("Turn this off to replace them with what you just played")
                }
                Spacer()
                Button("Done") { app.review = nil }.buttonStyle(.borderedProminent)
            }.padding(.horizontal, 16)
        }
    }
}
/// A new take covers an earlier one: hear the new one, the earlier one, or both at once.
struct OverlapBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let o = app.overlap {
            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    Text("You sang over an earlier take in \(o.from == o.to ? "bar \(o.from)" : "bars \(o.from) to \(o.to)"). Hear:").font(
                        .headline
                    ).fixedSize()
                    Text("Hear:").font(.headline).fixedSize()
                }
                Picker("Take", selection: Binding(get: { o.keep }, set: { app.keep($0) })) {
                    ForEach(AppModel.Overlap.Keep.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize().help(
                    "All takes are kept. The speaker beside each one turns it on or off later")
                Spacer()
                Button("Done") { app.overlap = nil }.buttonStyle(.borderedProminent)
            }.padding(.horizontal, 16)
        }
    }
}
/// Beat inside the open region, or nil while the song is elsewhere.
@MainActor func local(_ app: AppModel) -> Double? {
    let b = app.engine.beat()
    guard let p = app.sectionID.flatMap({ (app.live.song ?? app.song).playing($0, at: b) }), p.natural > 0 else {
        return nil
    }
    return (b - p.origin).truncatingRemainder(dividingBy: p.natural)
}
