import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import SwiftUI
import UniformTypeIdentifiers

/// The song as tracks: what each one is on the left, what it plays on the right.
struct TracksView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Timeline(
            app: app, state: state,
            make: { a -> TracksCanvas in
                let c = TracksCanvas(app: a)
                a.tracksCanvas = c
                c.sideHost = NSHostingView(rootView: AnyView(TrackHeaders().environment(a)))
                c.cornerHost = NSHostingView(rootView: AnyView(TracksCorner().environment(a)))
                return c
            }
        ) { $0.show($1) }.background(Look.desk).overlay {
            if app.song.arrangement.isEmpty, app.recording == nil {
                Text("Double-click in a track to write something, or press Record").foregroundStyle(.secondary).padding(.horizontal, 12)
                    .padding(
                        .vertical, 6
                    ).background(Look.desk).padding(.leading, 232)
                    .allowsHitTesting(false)
            }
        }
    }
    @MainActor private static var memo:
        (sections: [SongSection], arrangement: [SectionUse], rhythms: [Rhythm], hues: [String], bar: Double, blocks: [TracksState.Block])?
    private var state: TracksState {
        let s = app.song
        let _ = app.moves
        var o = TracksState()
        let lanes = app.rows
        let soloing = s.tracks.contains { $0.solo }
        o.lanes = lanes.map { t in
            let all = app.stack(t)
            return TracksState.Lane(
                id: t.id, kind: t.kind, hue: t.color, off: all.allSatisfy { $0.mute || soloing && !$0.solo },
                curves: app.showsCurves && all.count == 1 ? (t.automation ?? []).filter { !$0.points.isEmpty } : [],
                stack: all.count > 1 ? all.map(\.id) : [])
        }
        o.every = Set(s.parts.map(\.id))
        o.bar = s.barLength
        o.lines = s.barLines
        o.snap = app.regionSnap
        o.playing = app.playing
        o.markers = s.markers ?? []
        o.tempos = s.tempoTrack ?? []
        o.keys = s.keyTrack ?? []
        o.end = app.head.end
        o.open = app.useID
        o.track = app.trackID
        o.picked = app.regionsPicked
        o.span = app.span
        o.cycle = app.cycle
        o.cycling = app.loopRange != nil
        o.tall = app.trackHeight
        // Volume, sounds and effects don't change what's drawn here, so the regions are only worked out again when their music did.
        let hues = zip(lanes, o.lanes).map { "\($0.id)\($0.color)\($0.kind)\($0.group ?? "")\($1.stack)" }
        if let m = Self.memo, m.sections.same(s.sections), m.arrangement.same(s.arrangement), m.rhythms.same(s.rhythms), m.hues == hues,
            m.bar == o.bar
        {
            o.blocks = m.blocks
            return o
        }
        let counts = s.arrangement.reduce(into: [ID: Int]()) { $0[$1.section, default: 0] += 1 }
        let content = Dictionary(s.sections.map { ($0.id, $0) }) { a, _ in a }
        let known = PatternArt.Known(s)
        o.blocks = s.placed.compactMap { p in
            guard let x = content[p.use.section], let t = x.track else { return nil }
            let c = x.parts[t]?.clips.first
            let k = c.map { 60 / $0.tempo } ?? 1
            return TracksState.Block(
                id: p.use.id, track: t, content: x.id, name: x.name, hue: x.color, start: p.start, length: p.length, natural: p.natural,
                skip: p.skip, muted: p.use.muted == true, linked: counts[x.id]! > 1, transpose: p.use.variation.transpose,
                art: PatternArt.of(p.use.variation.parts.isEmpty ? x : s.effective(p.use) ?? x, s, known),
                fadeIn: c.map { $0.fadeIn < 0.02 ? 0 : $0.fadeIn / k } ?? 0,
                fadeOut: c.map { $0.fadeOut < 0.025 ? 0 : $0.fadeOut / k } ?? 0,
                sound: c != nil)
        }
        o.blocks = Self.inSight(o.blocks, o.lanes) { t in s.track(t)?.group ?? "" }
        if NSEvent.pressedMouseButtons == 0 { Self.memo = (s.sections, s.arrangement, s.rhythms, hues, o.bar, o.blocks) }
        return o
    }
}
extension TracksView {
    /// Leaves out what's on hidden tracks, and draws the regions of a folded group as one wherever they sound together.
    static func inSight(_ b: [TracksState.Block], _ lanes: [TracksState.Lane], name: (ID) -> String) -> [TracksState.Block] {
        let seen = Set(lanes.filter(\.stack.isEmpty).map(\.id))
        var o = b.filter { seen.contains($0.track) }
        for l in lanes where !l.stack.isEmpty {
            let place = Dictionary(l.stack.enumerated().map { ($1, Double($0)) }) { a, _ in a }
            let n = Double(l.stack.count)
            var open: TracksState.Block?
            for x in b.filter({ place[$0.track] != nil }).sorted(by: { $0.start < $1.start }) {
                if open == nil || x.start > open!.end - 0.01 {
                    if let open { o.append(open) }
                    open = TracksState.Block(
                        id: "fold " + x.id, track: l.id, content: "", name: name(l.id), hue: l.hue, start: x.start, length: 0, natural: 0,
                        skip: 0,
                        muted: true, linked: false, transpose: 0, art: PatternArt(), fadeIn: 0, fadeOut: 0, sound: false)
                }
                open!.of.append(x.id)
                open!.length = max(open!.end, x.end) - open!.start
                open!.natural = open!.length
                if !x.muted { open!.muted = false }
                // Each track keeps a strip of its own, from top to bottom.
                let row = place[x.track]!
                let d = x.start - open!.start
                for k in stride(from: -x.skip, to: x.length - 0.001, by: max(0.25, x.natural)) {
                    for var m in x.art.marks {
                        let a = max(0, m.x + k)
                        let z = min(x.length, m.x + k + m.w)
                        guard z > a else { continue }
                        m.x = a + d
                        m.w = z - a
                        m.y = (row + m.y * 0.8 + 0.1) / n
                        open!.art.marks.append(m)
                    }
                    for var w in x.art.waves {
                        let a = max(0, w.x + k)
                        let z = min(x.length, w.x + k + w.w)
                        guard z > a else { continue }
                        w.from += (a - w.x - k) * 60 / w.tempo * (w.back ? -1 : 1)
                        w.x = a + d
                        w.w = z - a
                        w.y = (row + w.y) / n
                        w.h /= n
                        open!.art.waves.append(w)
                    }
                }
            }
            if let open { o.append(open) }
        }
        return o
    }
}
/// Above the track names: adding a track, and how the lanes look.
struct TracksCorner: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        HStack(spacing: 6) {
            Menu("Add Track", systemImage: "plus") { AddTrackItems() }.menuStyle(.borderlessButton).labelStyle(.titleAndIcon).fixedSize()
            Spacer()
            Toggle("Scenes", systemImage: "play.square.stack", isOn: $app.scenes).toggleStyle(.button).labelStyle(.iconOnly).controlSize(
                .small
            )
            .buttonStyle(.borderless).help("Play the parts of the song live, in any order and mix")
            Menu("View Options", systemImage: "slider.horizontal.3") {
                Picker("Snap", selection: $app.regionSnap) {
                    Text("Automatic").tag(0.0)
                    Text("Bar").tag(app.head.bar)
                    Text("Beat").tag(app.head.unit == app.head.bar ? app.head.unit * 0.999 : app.head.unit)
                    Text("1/8").tag(0.5)
                    Text("1/16").tag(0.25)
                    Text("1/32").tag(0.125)
                }.pickerStyle(.inline)
                Divider()
                Picker("Track Height", selection: $app.trackHeight) {
                    Text("Small").tag(CGFloat(38))
                    Text("Medium").tag(CGFloat(60))
                    Text("Large").tag(CGFloat(104))
                }.pickerStyle(.inline)
                Divider()
                Toggle("Show Automation", isOn: $app.showsCurves)
                Toggle("Move Automation with Regions", isOn: $app.curvesFollow)
                let away = app.song.parts.filter { $0.hidden == true }.count
                if away > 0 {
                    Divider()
                    Toggle("Show \(away) Hidden Track\(away == 1 ? "" : "s")", isOn: $app.showsHidden)
                }
            }.menuStyle(.borderlessButton).labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().help(
                "What regions snap to, and how tall the tracks are")
        }.padding(.horizontal, 10).frame(width: 232, height: TracksCanvas.top).background(Look.desk).overlay(alignment: .bottom) {
            Divider()
        }
    }
}
struct AddTrackItems: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Button("Voice", systemImage: "music.mic") { app.addVoice() }
        Button("Drums", systemImage: "circle.grid.2x2") { app.addPlain(.drums) }
        Button("Instrument", systemImage: "pianokeys") { app.addPlain(.instrument) }
        Button("Guide Melody", systemImage: "music.quarternote.3") { app.openGuide() }.disabled(app.song.guide != nil)
        Divider()
        Button("Choose Sound…", systemImage: "waveform") {
            app.browsing = true
            app.browser.kind = .sounds
            app.browser.cursor = .search
        }
        Button("Audio File…", systemImage: "folder") { app.importPanel() }
        Divider()
        Button("Effects Bus", systemImage: "arrow.triangle.branch") {
            app.addTrack(.bus)
            app.screen = .mix
        }
    }
}
struct TrackHeaders: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let tracks = app.rows
        let groups = app.song.groups
        let kinds = Dictionary(app.song.sections.compactMap { x in x.track.map { ($0, 1) } }) { a, _ in a }
        VStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.1.id) { i, t in
                let all = app.stack(t).map(\.id)
                let of = all.count
                TrackHeader(
                    t: t, all: all, groups: groups, folded: of > 1 ? of : 0, first: of > 1 || app.leads(t), on: app.trackID == t.id,
                    also: app.tracksPicked.contains(t.id), number: i + 1, tall: app.trackHeight,
                    empty: kinds[t.id] == nil,
                    armed: app.armed.contains(t.id)
                ).equatable()
            }
            let away = app.song.parts.filter { $0.hidden == true }.count
            if away > 0 {
                Button(
                    app.showsHidden ? "Hide Them Again" : "\(away) Hidden Track\(away == 1 ? "" : "s")",
                    systemImage: app.showsHidden ? "eye.slash" : "eye"
                ) { app.showsHidden.toggle() }.buttonStyle(.borderless).controlSize(.small).foregroundStyle(.secondary).padding(
                    .vertical, 8
                ).help(
                    "Hidden tracks still play. Control-click one to stop hiding it")
            }
            Spacer(minLength: 0)
        }.padding(.top, TracksCanvas.top).frame(width: 232).frame(maxHeight: .infinity, alignment: .top).overlay(alignment: .trailing) {
            Rectangle().fill(Look.line).frame(width: 1)
        }
    }
}
/// Name, record, input monitoring, mute, solo and volume, always in the same places.
/// Drawn again only when something about this track changed: like a channel in the mixer, it never looks at the song while it draws.
struct TrackHeader: View, @MainActor Equatable {
    @Environment(AppModel.self) private var app
    var t: Track
    /// The tracks this row stands for, and the names of the song's groups.
    var all: [ID], groups: [String]
    /// How many tracks this row stands for, when its group is folded. And whether it's the first of a group, which can be folded.
    var folded = 0, first = false
    var on: Bool, also = false, number: Int, tall: CGFloat, empty: Bool, armed = false
    @State private var naming = false
    @State private var over = false
    static func == (a: Self, b: Self) -> Bool {
        a.on == b.on && a.folded == b.folded && a.first == b.first && a.also == b.also && a.number == b.number && a.tall == b.tall
            && a.empty == b.empty && a.armed == b.armed && a.all == b.all && a.groups == b.groups
            && a.t == b.t
    }
    var body: some View {
        framed.contentShape(Rectangle())
            .onTapGesture(count: 2) { if folded > 0, let g = t.group { app.fold(g, false) } else { naming = true } }.simultaneousGesture(
                TapGesture().onEnded { app.pick(track: t.id, NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags) }
            )
            .onDrag { NSItemProvider(object: "composr-channel:\(t.id)" as NSString) }
            .onDrop(of: [.fileURL, .plainText], isTargeted: $over) { take($0) }
            .contextMenu { menu }.accessibilityElement(children: .contain).accessibilityLabel(t.name).accessibilityAddTraits(
                on || also ? .isSelected : [])
    }
    private var framed: some View {
        controls.padding(.horizontal, 8).frame(width: 232, height: tall).background(
            on || also ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)
        ).overlay(alignment: .bottom) { Divider() }.overlay { if over { Rectangle().strokeBorder(.tint, lineWidth: 2) } }
    }
    private var controls: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Look.hue(t.color)).frame(width: 4).padding(.vertical, 5)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    if first, let g = t.group {
                        Button(
                            folded > 0 ? "Show the Tracks of \(g)" : "Fold \(g)", systemImage: folded > 0 ? "chevron.right" : "chevron.down"
                        ) {
                            app.fold(g, folded == 0)
                        }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.system(size: 10, weight: .semibold)).foregroundStyle(
                            .secondary
                        )
                        .frame(width: 18).help(folded > 0 ? "Show the tracks of \(g)" : "Show \(g) as one row")
                    } else {
                        Image(systemName: icon).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                    }
                    if naming {
                        Field(value: t.name, small: true, first: true) { n in
                            naming = false
                            guard !n.isEmpty else { return false }
                            app.editTrack(t.id, label: "Rename Track") { $0.name = n }
                            return true
                        }
                    } else {
                        (family.map { Text("\(title)  \(Text($0).font(.caption).foregroundStyle(.secondary).fontWeight(.regular))") }
                            ?? title).lineLimit(1).truncationMode(.middle).fontWeight(on ? .semibold : .regular).frame(
                                maxWidth: .infinity, alignment: .leading
                            ).contentShape(Rectangle()).help(t.name)
                    }
                    if t.locked == true {
                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.secondary).help(
                            "Locked: its regions can\u{2019}t be changed. Control-click to unlock")
                    }
                    record
                    if folded == 0, t.kind == .audio { MonitorToggle(track: t) }
                    LetterToggle(letter: "M", name: "Mute", on: t.mute, tint: .cyan) {
                        let v = !t.mute
                        app.editTracks(t.id, label: "Mute") { $0.mute = v }
                    }
                    LetterToggle(letter: "S", name: "Solo", on: t.solo, tint: .yellow, about: "Solo. ⌥-click to hear only this track") {
                        if NSEvent.modifierFlags.contains(.option) { return app.soloAlone(t.id) }
                        let all = app.together(t.id)
                        let v = !t.solo
                        app.asOne("Solo") { for x in all where app.song.track(x)?.solo != v { app.solo(x) } }
                    }
                }
                if tall >= 54 {
                    HStack(spacing: 8) {
                        volume
                        if on, t.kind == .audio, app.engine.inputReady { InputLevel() }
                    }.padding(.leading, 23)
                }
            }
        }
    }
    /// With several versions of what's on it, also which one plays.
    private var title: Text {
        if folded > 0 { return Text("\(t.group ?? "") \(Text("\(folded) tracks").foregroundStyle(.secondary).fontWeight(.regular))") }
        guard let a = t.alternatives?.first(where: { $0.id == t.alternative }) else { return Text(t.name) }
        return Text("\(t.name) \(Text(a.name).foregroundStyle(.secondary).fontWeight(.regular))")
    }
    /// The name of the group, beside its first track.
    private var family: String? { first && folded == 0 ? t.group : nil }
    private var icon: String {
        switch t.kind {
        case .drums: "circle.grid.2x2.fill"
        case .audio: "music.mic"
        default: t.guide == true ? "music.quarternote.3" : t.sound?.sampler != nil ? "waveform" : "pianokeys"
        }
    }
    @ViewBuilder private var record: some View {
        let live = app.recording != nil && ((app.recordingTo ?? app.trackID) == t.id || app.recording == .audio && app.armed.contains(t.id))
        let armed = app.armed.contains(t.id)
        if folded == 0, on || live || t.kind == .audio {
            Button(
                live ? "Stop" : "Record on \(t.name)",
                systemImage: live ? "stop.circle.fill" : armed ? "record.circle.fill" : "record.circle"
            ) {
                if t.kind == .audio, app.recording == nil, NSEvent.modifierFlags.contains(.option) {
                    app.arm(t.id)
                } else if live, app.recordingTo != t.id {
                    app.record()
                } else {
                    app.record(on: t.id)
                }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.system(size: 14)).foregroundStyle(.red).disabled(
                app.recording != nil && !live
            )
            .help(
                live
                    ? "Stop recording"
                    : t.kind == .audio
                        ? armed
                            ? "Records along with the others. ⌥-click to leave it out"
                            : "Record on this track. ⌥-click to record several at once"
                        : "Record on this track")
        }
    }
    private var level: Binding<Double> {
        Binding(
            get: { () -> Double in (max(-48.0, t.volume) + 48.0) / 60.0 },
            set: { (x: Double) in
                let db: Double = abs(x - 0.8) < 0.012 ? 0 : x < 0.005 ? -60 : x * 60 - 48
                // Together they keep their balance: each moves by as much as the one in hand.
                let by = db - (app.song.track(t.id)?.volume ?? db)
                let id = t.id
                app.editTracks(id, "vol", label: "Change Volume") { $0.volume = $0.id == id ? db : min(12, max(-60, $0.volume + by)) }
            })
    }
    private var volume: some View {
        Following(
            track: t.id, target: "volume", automated: t.automation?.contains { $0.target == "volume" && !$0.points.isEmpty } == true
        ) { n in
            Slider(
                value: Binding(
                    get: { n.map { (max(-48.0, $0 * 72 - 60) + 48.0) / 60.0 } ?? level.wrappedValue }, set: { level.wrappedValue = $0 }),
                in: 0...1)
        }.controlSize(.mini).labelsHidden().resets {
            app.editTrack(t.id, "vol", label: "Change Volume") { $0.volume = 0 }
        }.help("Volume: \(dB(t.volume))").accessibilityLabel("\(t.name) volume")
    }
    private func take(_ items: [NSItemProvider]) -> Bool {
        guard let i = items.first else { return false }
        if i.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            // The first one goes here, the others below it.
            for (n, x) in items.enumerated() where x.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = x.loadObject(ofClass: URL.self) { u, _ in
                    if let u { Task { @MainActor in app.drop(u, at: 0, on: n == 0 ? t.id : nil) } }
                }
            }
            return true
        }
        _ = i.loadObject(ofClass: NSString.self) { x, _ in
            guard let x = x as? String else { return }
            Task { @MainActor in
                if x.hasPrefix("composr-channel:") {
                    app.moveTrack(String(x.dropFirst(16)), to: t.id)
                } else if x.hasPrefix("composr-" + AppModel.mine) {
                    app.useMine(String(x.dropFirst(8 + AppModel.mine.count)), on: t.id)
                } else if x.hasPrefix("composr-sound:") {
                    let p = Library.preset(String(x.dropFirst(14)))
                    if p.isDrums == (t.kind == .drums), t.kind != .audio { app.swap(t.id, p) } else { app.addTrack(sound: p) }
                }
            }
        }
        return true
    }
    @ViewBuilder private var menu: some View {
        if folded > 0, let g = t.group { groupMenu(g) } else { trackMenu }
    }
    /// A folded group is one thing: what's here is for all its tracks.
    @ViewBuilder private func groupMenu(_ g: String) -> some View {
        Button("Unfold \(g)") { app.fold(g, false) }
        Button("Rename Group…") {
            app.named = g
            app.naming = AppModel.Naming(title: "Rename Group", ask: "A name for this group, like Drums") { n in
                app.edit(label: "Rename Group") { $0.rename(group: g, to: n) }
            }
        }
        Button("Select All Regions") {
            app.regionsPicked = Set(all.flatMap { app.song.regions(on: $0).map(\.use.id) })
            app.span = nil
        }
        Divider()
        Menu("Color") {
            ForEach(0..<10, id: \.self) { i in
                Button(Look.hueNames[i]) { app.asOne("Change Color") { for x in all { app.color(track: x, i) } } }
            }
        }
        Divider()
        Button("Delete \(all.count) Tracks", role: .destructive) { app.asOne("Delete Tracks") { for x in all { app.deleteTrack(x) } } }
    }
    @ViewBuilder private var trackMenu: some View {
        Button("Rename…") { naming = true }
        Button("Sound and Effects…") {
            app.trackID = t.id
            app.side = .sound
            app.inspecting = true
        }
        if app.usesClaude {
            Button("Ask Claude About This…") {
                app.trackID = t.id
                app.assistant.point(at: t.name)
            }
        }
        if t.kind == .audio {
            Toggle("Record Along with Others", isOn: Binding(get: { app.armed.contains(t.id) }, set: { _ in app.arm(t.id) }))
        }
        Divider()
        Button("Select All Regions") {
            app.trackID = t.id
            app.regionsPicked = Set(app.song.regions(on: t.id).map(\.use.id))
            app.span = nil
        }
        if t.kind == .audio {
            Button("Save Channel Preset\u{2026}") { app.saveChannel(t.id) }
        } else {
            Button("Save Sound\u{2026}") { app.saveSound(t.id) }.disabled(!SavedSound.can(t))
        }
        Button("Duplicate Track") { app.duplicateTrack(t.id) }
        Button("New Track with the Same Sound") { app.duplicateTrack(t.id, regions: false) }
        Divider()
        Button(t.hidden == true ? "Unhide Track" : "Hide Track") { app.hide(t.id) }
        AlternativesMenu(track: t)
        if t.kind == .instrument {
            Toggle(
                "Guide Melody",
                isOn: Binding(
                    get: { t.guide == true },
                    set: { v in app.editTracks(t.id, label: "Guide Melody") { if $0.kind == .instrument { $0.guide = v ? true : nil } } })
            ).help("To sing along to: you hear it, and exports leave it out")
        }
        Button(t.locked == true ? "Unlock Track" : "Lock Track") {
            let v = t.locked != true
            app.editTracks(t.id, label: v ? "Lock Track" : "Unlock Track") { $0.locked = v ? true : nil }
        }
        Button("Move Up") { app.moveTrack(t.id, by: -1) }
        Button("Move Down") { app.moveTrack(t.id, by: 1) }
        Menu("Color") {
            ForEach(0..<10, id: \.self) { i in
                Button(Look.hueNames[i]) { app.asOne("Change Color") { for x in app.together(t.id) { app.color(track: x, i) } } }
            }
        }
        Divider()
        GroupMenu(track: t, groups: groups)
        Divider()
        let n = app.together(t.id).count
        Button(n > 1 ? "Delete \(n) Tracks" : "Delete Track", role: .destructive) {
            app.asOne(n > 1 ? "Delete Tracks" : "Delete Track") { for x in app.together(t.id) { app.deleteTrack(x) } }
        }
    }
}

/// Several versions of what's on a track, to switch between.
struct AlternativesMenu: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let l = track.alternatives ?? []
        Menu("Alternatives") {
            if !l.isEmpty {
                Picker("Alternative", selection: Binding(get: { track.alternative ?? "" }, set: { app.alternative(track.id, $0) })) {
                    ForEach(l) { Text($0.name).tag($0.id) }
                }.pickerStyle(.inline).labelsHidden()
                Divider()
            }
            Button("New Alternative") { app.newAlternative(track.id, copy: false) }
            Button("Duplicate Alternative") { app.newAlternative(track.id, copy: true) }
            if let a = l.first(where: { $0.id == track.alternative }) {
                Divider()
                Button("Rename \u{201C}\(a.name)\u{201D}\u{2026}") {
                    app.named = a.name
                    app.naming = AppModel.Naming(title: "Rename Alternative", ask: "A name for this version of \(track.name)") { n in
                        app.edit(label: "Rename Alternative") { $0.renameAlternative(of: track.id, a.id, to: n) }
                    }
                }
                Button("Delete \u{201C}\(a.name)\u{201D}", role: .destructive) {
                    app.edit(label: "Delete Alternative") { $0.deleteAlternative(of: track.id, a.id) }
                }
            }
        }
    }
}

extension AppModel {
    /// The first track in sight of a group with more than one.
    func leads(_ t: Track) -> Bool {
        guard let g = t.group else { return false }
        let l = song.parts.filter { $0.group == g && (showsHidden || $0.hidden != true) }
        return l.count > 1 && l[0].id == t.id
    }
    func newAlternative(_ t: ID, copy: Bool) {
        edit(label: copy ? "Duplicate Alternative" : "New Alternative") { $0.addAlternative(to: t, copy: copy) }
    }
    func alternative(_ t: ID, _ id: ID) { edit(label: "Switch Alternative") { $0.switchAlternative(of: t, to: id) } }
    /// Bars before the region that's open. Editors count like the song does, as long as the region begins with a bar.
    var barsBefore: Int { place.bars }
    /// How far past a bar line the open region begins, in beats. What's sung hardly ever starts on one.
    /// The editors used to give up there: they counted from 1, and their grid began where the region did, off the beat of the song.
    var leadIn: Double { place.lead }
    private var place: (bars: Int, lead: Double) {
        guard let o = useID.flatMap({ song.origin(of: $0) }) else { return (0, 0) }
        let line = song.barLines.down(o + 0.002)
        return (max(0, Int((song.bar(line) - 1).rounded())), max(0, o - line) < 0.002 ? 0 : o - line)
    }
    /// Opens the region that plays this, the one under the playhead if there are several.
    func open(content id: ID) {
        let b = engine.beat()
        let all = song.placed.filter { $0.use.section == id }
        if let p = all.first(where: { $0.start <= b && $0.end > b }) ?? all.first { open(region: p.use.id) }
    }
    /// Opens a region below, and chooses its track.
    func open(region id: ID) {
        guard song.region(id) != nil else { return }
        guard useID != id || trackID != song.region(id).flatMap({ song.track(of: $0.use) }) else { return }
        let t = song.arrangement.first { $0.id == id }.flatMap { song.track(of: $0) }
        useID = id
        if let t, trackID != t { trackID = t }
        if useID != id { useID = id }
        picked = []
        pasteAt = nil
        clipID = song.clip(in: id)?.id
        review = nil
        overlap = nil
        fitEditor()
    }
    /// The editor that fits the track that's chosen.
    func fitEditor() {
        let p: Pane = isDrums ? .steps : .roll
        // Only what's shown below changes. The keys stay with the tracks when that's where the click was.
        let keys = surface
        if pane != p { pane = p }
        if keys is TracksCanvas { surface = keys }
        if track?.kind == .audio, let c = part?.clips.first { clipID = c.id }
    }
    /// The region of a track to show when only the track was chosen: under the playhead, or the closest.
    func nearestRegion(on t: ID) -> ID? {
        let b = engine.beat()
        let r = song.regions(on: t)
        return (r.first { $0.start <= b && $0.end > b } ?? r.min { abs($0.start - b) < abs($1.start - b) })?.use.id
    }
    var chosenRegions: [ID] {
        if !regionsPicked.isEmpty { return song.placed.filter { regionsPicked.contains($0.use.id) }.map(\.use.id) }
        return useID.map { [$0] } ?? []
    }
    var seconds: [ID: Double] { Dictionary(song.files.map { ($0.id, $0.seconds) }) { a, _ in a } }

    /// What changes over time on a track.
    func automation(_ t: ID) -> [AutomationLane] {
        t == trackID ? track?.automation ?? [] : song.track(t)?.automation ?? []
    }
    var automationLength: Double {
        max(song.beat(bar: 17), song.barLines.moved(song.barLines.up(song.totalBeats), by: 4))
    }

    /// Ideas on a track that aren't in the song. Songs from before could have patterns that were never placed.
    func unused(_ t: ID) -> [SongSection] {
        let there = Set(song.arrangement.map(\.section))
        return song.sections.filter { $0.track == t && !there.contains($0.id) }
    }
    func place(unused id: ID, at b: Double) {
        let u = SectionUse(section: id, at: b)
        edit(label: "Place Region") {
            $0.arrangement.append(u)
            $0.makeRoom(for: [u.id])
        }
        regionsPicked = [u.id]
        open(region: u.id)
    }

    // MARK: Making and removing regions
    func newRegion(on t: ID, at b: Double) {
        guard let k = song.track(t), recording == nil else { return }
        guard k.kind == .instrument || k.kind == .drums else {
            notice = "Press the red button on \(k.name) to record here, or drop a sound file on it."
            return
        }
        let bar = song.barLength(at: b)
        let next = song.regions(on: t).first { $0.start > b + 0.01 }?.start ?? .infinity
        let last = song.regions(on: t).last { $0.start < b }?.length
        let long = min(next - b, k.kind == .drums ? min(last ?? bar, 4 * bar) : min(max(last ?? 4 * bar, bar), 8 * bar))
        var made: ID?
        asOne("New Region") {
            edit { made = $0.newRegion(on: t, at: b, length: max(0.25, long)) }
            guard let made else { return }
            open(region: made)
            if k.kind == .drums, part?.lanes.isEmpty != false { startRows(t) }
        }
        if let made {
            regionsPicked = [made]
            span = nil
        }
        showEditor()
    }
    @discardableResult func deleteSelection() -> Bool {
        if let t = span {
            edit(label: "Delete") { s in
                // Takes are deleted to be sung again. The level, EQ and echo drawn over that part of the song are its mix, and went with them.
                let sung = t.tracks.filter { k in s.track(k)?.kind == .audio && s.regions(on: k).contains { $0.start < t.b - 0.01 && $0.end > t.a + 0.01 } }
                if !sung.isEmpty { s.clear(t.a, t.b, tracks: sung, automation: false) }
                let rest = t.tracks.subtracting(sung)
                if !rest.isEmpty { s.clear(t.a, t.b, tracks: rest) }
            }
            return true
        }
        guard !regionsPicked.isEmpty else { return false }
        let ids = Array(regionsPicked)
        regionsPicked = []
        edit(label: ids.count == 1 ? "Delete Region" : "Delete Regions") { $0.delete(regions: ids) }
        return true
    }
    var canPasteRegions: Bool { regionClip != nil }
    @discardableResult func copySelection() -> Bool {
        if let t = span {
            regionClip = song.excerpt(t.a, t.b, tracks: t.tracks)
            return true
        }
        let p = song.placed.filter { regionsPicked.contains($0.use.id) }
        guard let a = p.map(\.start).min(), let b = p.map(\.end).max() else { return false }
        // Only the chosen regions, not what else lies between them.
        var s = song
        let keep = regionsPicked
        s.arrangement = s.arrangement.filter { keep.contains($0.id) }
        for i in s.tracks.indices { s.tracks[i].automation = nil }
        s.harmony = nil
        s.markers = nil
        s.tempoTrack = nil
        s.keyTrack = nil
        s.meterTrack = nil
        regionClip = s.excerpt(a, b, tracks: Set(p.compactMap { s.track(of: $0.use) }))
        return true
    }
    /// Puts what was copied where the last click was, or at the playhead. Time from all tracks brings its automation, chords and parts.
    @discardableResult func paste(at b: Double?, on t: ID?) -> Bool {
        guard let e = regionClip else { return false }
        let at = b ?? max(0, engine.beat())
        let one = e.tracks.count == 1 && t != nil
        var new: [ID] = []
        edit(label: "Paste") { new = $0.paste(e, at: at, onto: one ? t : nil, whole: true) }
        regionsPicked = Set(new)
        span = nil
        if new.isEmpty, e.regions.count > 0 {
            notice =
                "That doesn’t fit on this track. \(e.kinds.first == .audio ? "Recordings go on voice and audio tracks." : "Notes go on instruments and drums.")"
        }
        return true
    }
    /// The selection again, right after itself, so many times. Asked to make room, what follows moves along.
    @discardableResult func repeatSelection(_ n: Int, linked: Bool = false, moving: Bool? = nil) -> Bool {
        if let t = span {
            // A whole part of the song makes room for itself. Over single tracks it goes on over what's there.
            let all = song.parts.allSatisfy { t.tracks.contains($0.id) }
            let moving = moving ?? (all && t.b < song.totalBeats - 0.01)
            edit(label: "Repeat") { $0.repeatTime(t.a, t.b, tracks: t.tracks, times: n, moving: moving, linked: linked) }
            span = TimeSpan(a: t.b, b: t.b + t.length * Double(n), tracks: t.tracks)
            return true
        }
        guard !regionsPicked.isEmpty else { return false }
        let ids = Array(regionsPicked)
        var new: [ID] = []
        edit(label: "Repeat") { new = $0.repeated(ids, times: n, linked: linked, curves: curvesFollow) }
        regionsPicked = Set(new)
        // The editor below goes along to the first of them, or one would go on changing the original.
        let on = trackID
        if let f = new.compactMap(song.region).filter({ song.track(of: $0.use) == on }).min(by: { $0.start < $1.start }) {
            open(region: f.use.id)
        }
        return true
    }
    func insertBars(_ n: Int, at b: Double) {
        edit(label: n == 1 ? "Insert a Bar" : "Insert Bars") { $0.insertTime(at: b, Double(n) * song.barLength(at: b)) }
    }
    /// Takes the selected time out of the song. What follows moves up.
    func removeTime() {
        guard let t = span else { return }
        edit(label: "Remove Time") { $0.deleteTime(t.a, t.b) }
        span = nil
    }
    func splitRegions(at b: Double) {
        let ids =
            span.map { t in song.placed.filter { song.track(of: $0.use).map(t.tracks.contains) == true }.map(\.use.id) } ?? chosenRegions
        var new: [ID] = []
        let spots = span.map { [$0.a, $0.b] } ?? [b]
        edit(label: "Split") { s in
            for x in spots { for u in ids + new { if let n = s.split(u, at: x) { new.append(n) } } }
            // Each piece is its own from now on, with just what's heard in it, so changing one leaves the others alone.
            if !new.isEmpty { for u in ids + new { s.crop(u) } }
        }
        if new.isEmpty {
            notice = "The playhead isn’t inside the selected region."
        } else if span == nil {
            regionsPicked = Set(new)
            open(region: new[0])
        }
    }
    /// What a region plays again and again becomes regions that can be changed one by one.
    func unloopPicked() {
        let ids = chosenRegions
        var all: [ID] = []
        edit(label: "Turn Repeats into Regions") { s in all = ids.flatMap { s.unloop($0) } }
        regionsPicked = Set(all)
    }
    func joinRegions() {
        let ids = chosenRegions
        guard ids.count > 1 else { return }
        var made: [ID] = []
        var failed = false
        edit(label: "Join") { s in
            let by = Dictionary(grouping: ids) { u in s.region(u).flatMap { s.track(of: $0.use) } ?? "" }
            for (_, l) in by where l.count > 1 { if let j = s.join(l) { made.append(j) } else { failed = true } }
        }
        if failed { joinAsRecording(ids) } else if !made.isEmpty { regionsPicked = Set(made) }
    }
    /// Pieces of different recordings become one new recording that sounds the same.
    private func joinAsRecording(_ ids: [ID]) {
        let p = song.placed.filter { ids.contains($0.use.id) }
        guard let a = p.map(\.start).min(), let b = p.map(\.end).max(), let t = p.first.flatMap({ song.track(of: $0.use) }),
            p.allSatisfy({ song.track(of: $0.use) == t })
        else { return }
        bounce(a, b, track: t, only: Set(ids), effects: false, name: song.track(t)?.name ?? "Joined", replace: true)
    }
    /// Plays a stretch of a track into a new recording. Without effects it takes the place of what it was made from.
    @discardableResult func bounce(
        _ a: Double, _ b: Double, track t: ID, only: Set<ID>? = nil, effects: Bool, name: String, replace: Bool, mutes: Bool = true
    ) -> Task<Bool, Never>? {
        guard let folder = store?.audio, let k = song.track(t) else { return nil }
        let part = alone(a, b, track: t, only: only, effects: effects)
        let st = engine.store
        let id = newID()
        let mono = k.kind == .audio && !effects
        let here = sitting
        notice = nil
        return Task {
            var y = await Task.detached { Exporter.render(part, store: st, stem: t, tail: effects ? 4 : 0.02) }.value
            guard sitting == here, song.track(t) != nil else { return false }
            if mono, zip(y[0], y[1]).allSatisfy({ abs($0 - $1) < 1e-5 }) { y = [y[0]] }
            do {
                try AudioFiles.write(y, to: folder.appendingPathComponent(id + ".wav"))
                st.insert(id, y)
            } catch {
                notice = "Couldn’t write the recording: \(error.localizedDescription)"
                return false
            }
            asOne(replace ? "Join" : "Bounce in Place") {
                var made: ID?
                edit { s in
                    s.files.append(AudioFile(id: id, name: name, seconds: Double(y[0].count) / engineRate, channels: y.count))
                    var to = t
                    if k.kind != .audio || !replace {
                        var n = Track(name: freeName("\(k.name) Bounced"), kind: .audio, color: k.color, volume: effects ? 0 : k.volume)
                        if !effects {
                            n.effects = k.effects.map {
                                EffectSlot($0.type, $0.params, bypass: $0.bypass, sidechain: $0.sidechain, sidechainPad: $0.sidechainPad)
                            }
                            n.pan = k.pan
                        }
                        n.sends = k.sends
                        s.tracks.insert(n, at: s.trackIndex(t)! + 1)
                        to = n.id
                        // What was bounced is silent from now on, or both would be heard.
                        if !mutes {
                        } else if let i = s.trackIndex(t), only == nil {
                            s.tracks[i].mute = true
                        } else if !replace, let only {
                            for i in s.arrangement.indices where only.contains(s.arrangement[i].id) { s.arrangement[i].muted = true }
                        }
                    }
                    if replace, let only { s.delete(regions: Array(only)) }
                    let bpm = s.bpm(at: a)
                    var c = AudioClip(
                        name: name, start: 0, length: Double(y[0].count) / engineRate * bpm / 60,
                        takes: [Take(name: name, file: id, offset: 0)],
                        tempo: bpm)
                    if !effects { c.length = min(c.length, b - a) }
                    made = s.newRecording(c, on: to, at: a, name: name)
                }
                if let made {
                    regionsPicked = [made]
                    open(region: made)
                }
            }
            return true
        }
    }
    /// The chosen regions as new recordings, one for each track they're on.
    /// - Parameter only: just this track. What's chosen on others goes on playing.
    func bouncePicked(on only: ID? = nil) {
        let ids = Set(chosenRegions)
        let p = song.placed.filter { ids.contains($0.use.id) }
        let on = song.parts.map(\.id).filter { t in (only == nil || only == t) && p.contains { song.track(of: $0.use) == t } }
        let here = sitting
        Task {
            for t in on {
                guard sitting == here else { return }
                let mine = p.filter { song.track(of: $0.use) == t }
                guard let a = mine.map(\.start).min(), let b = mine.map(\.end).max() else { continue }
                let name = mine.count == 1 ? song.section(mine[0].use.section)?.name : song.track(t)?.name
                _ = await bounce(a, b, track: t, only: Set(mine.map(\.use.id)), effects: true, name: name ?? "Bounce", replace: false)?
                    .value
            }
        }
    }
    /// Only one stretch of one track, or some of its regions, the way it's played into a new recording.
    private func alone(_ a: Double, _ b: Double, track t: ID, only: Set<ID>?, effects: Bool) -> Song {
        var s = song
        if let only { s.arrangement = s.arrangement.filter { only.contains($0.id) } }
        for i in s.tracks.indices {
            s.tracks[i].solo = false
            if s.tracks[i].id == t {
                s.tracks[i].mute = false
                if !effects {
                    s.tracks[i].effects = []
                    s.tracks[i].automation = nil
                    s.tracks[i].volume = 0
                    s.tracks[i].pan = 0
                }
                s.tracks[i].sends = [:]
                s.tracks[i].output = nil
            }
        }
        if let i = s.trackIndex(Song.masterID) {
            s.tracks[i].effects = []
            s.tracks[i].volume = 0
            s.tracks[i].automation = nil
        }
        return s.excerptForBounce(a, b)
    }
    /// Takes a recording apart into voice, drums, bass and what else plays in it, each on a track of its own at the same place. The original stays, muted.
    /// - Returns: the names of the new tracks.
    func split(recording u: ID) async throws -> [String] {
        guard let p = song.region(u), let t = song.track(of: p.use), let k = song.track(t), k.kind == .audio, let folder = store?.audio
        else {
            throw AssistError("Only a recording can be split into its instruments.")
        }
        guard finishing == nil else { throw AssistError("Something else is being worked out right now.") }
        finishing = "Splitting \(k.name)…"
        defer { finishing = nil }
        let part = alone(p.start, p.end, track: t, only: [u], effects: false)
        let st = engine.store
        let here = sitting
        let work = Task.detached { () -> [(name: String, sound: [[Float]])] in
            var y = Exporter.render(part, store: st, stem: t, tail: 0.02)
            if zip(y[0], y[1]).allSatisfy({ abs($0 - $1) < 1e-5 }) { y = [y[0]] }
            return try Splitting.run(y) { v in
                Task { @MainActor in if let a = AppModel.shared, a.stopFinishing != nil { a.finished = max(a.finished ?? 0, v) } }
            }
        }
        stopFinishing = { [weak self] in
            work.cancel()
            self?.stopFinishing = nil
            self?.finished = nil
            self?.finishing = "Stopping…"
        }
        // Whoever asked for it can also give it up: a chat that's stopped takes its work along.
        let got = try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
        try Task.checkCancellation()
        guard !work.isCancelled else { throw CancellationError() }
        Memory.giveBack()
        guard sitting == here, song.region(u) != nil else {
            throw AssistError("The song changed in the meantime, so nothing was added.")
        }
        guard got.count > 1 else { throw AssistError("Only one instrument plays in \(k.name), so there’s nothing to take apart.") }
        var files: [(ID, String, [[Float]])] = []
        for (n, x) in got {
            let id = newID()
            try AudioFiles.write(x, to: folder.appendingPathComponent(id + ".wav"))
            st.insert(id, x)
            files.append((id, n, x))
        }
        var names: [String] = []
        let bpm = song.bpm(at: p.start)
        let together = newID()
        edit(label: "Split into Instruments") { s in
            var at = s.trackIndex(t)! + 1
            for (id, n, x) in files {
                var new = Track(name: self.freeName(n), kind: .audio, color: (k.color + names.count + 1) % 10, volume: k.volume)
                new.pan = k.pan
                names.append(new.name)
                s.files.append(
                    AudioFile(id: id, name: new.name, seconds: Double(x[0].count) / engineRate, channels: x.count, split: together))
                s.tracks.insert(new, at: at)
                at += 1
                let c = AudioClip(
                    name: new.name, start: 0, length: min(p.end - p.start, Double(x[0].count) / engineRate * bpm / 60),
                    takes: [Take(name: new.name, file: id, offset: 0)], tempo: bpm,
                    // Only a voice that's known as one is listened to as one, and stretched like one.
                    stretch: n == "Voice" ? .voice : .instrument)
                _ = s.newRecording(c, on: new.id, at: p.start, name: new.name)
            }
            if let i = s.arrangement.firstIndex(where: { $0.id == u }) { s.arrangement[i].muted = true }
        }
        return names
    }
    func splitPicked(_ u: ID? = nil) {
        guard let u = u ?? chosenRegions.first else { return }
        Task {
            do {
                let n = try await split(recording: u)
                notice = "Split into \(n.joined(separator: ", ")). The original is muted."
            } catch is CancellationError {
            } catch let e as AssistError { notice = e.message } catch { notice = "It couldn’t be split: \(error.localizedDescription)" }
        }
    }

    /// Writes down what a recording plays, as notes or drums on a new track at the same place. The original stays, muted.
    /// - Parameter kind: nil listens for what it is.
    /// - Returns: what was found, in words.
    @discardableResult func notes(from u: ID, as kind: AudioToNotes.Kind? = nil) async throws -> String {
        guard let p = song.region(u), let t = song.track(of: p.use), let k = song.track(t), let c = song.clip(in: u) else {
            throw AssistError("Only a recording can be turned into notes.")
        }
        guard finishing == nil else { throw AssistError("Something else is being worked out right now.") }
        finishing = "Listening for notes…"
        defer { finishing = nil }
        let st = engine.store
        let here = sitting
        let key = song.key(at: p.start)
        let (what, got) = try await Task.detached { () -> (AudioToNotes.Kind, [AudioToNotes.Note]) in
            let x = st.flatten(c)
            let what = kind ?? AudioToNotes.kind(x[0])
            return (what, what == .drums ? try AudioToNotes.drums(x) : AudioToNotes.melody(st.sung(c).notes, in: x[0], key: key))
        }.value
        guard sitting == here, song.region(u) != nil else {
            throw AssistError("The song changed in the meantime, so nothing was added.")
        }
        guard !got.isEmpty else {
            throw AssistError(what == .drums ? "No clear hits were heard in \(k.name)." : "No held notes were heard in \(k.name).")
        }
        let beats = c.tempo / 60
        let played = got.map { PlayedNote(pitch: $0.pitch, start: $0.start * beats, length: $0.length * beats, velocity: $0.velocity) }
            .filter { $0.start < p.length - 0.02 }
        let preset = Library.preset(what == .drums ? "808 Kit" : "Grand Piano")
        var new = Track(
            name: freeName(k.name + (what == .drums ? " Drums" : " Notes")), kind: what == .drums ? .drums : .instrument,
            color: (k.color + 1) % 10, sound: Sound(preset: preset.name), volume: -6)
        new.effects = freshEffects(preset)
        if what == .melody { new.sends = song.track("reverb") == nil ? [:] : ["reverb": -20] }
        var made: ID?
        edit(label: "Audio to Notes") { s in
            s.tracks.insert(new, at: s.trackIndex(t)! + 1)
            guard let r = s.newRegion(on: new.id, at: p.start, length: p.length, name: new.name), let q = s.region(r),
                let i = s.sectionIndex(q.use.section), let cx = s.regionContext(r)
            else { return }
            made = r
            var part = Part(feel: "straight")
            if what == .drums {
                for (pitch, hits) in Dictionary(grouping: played, by: \.pitch).sorted(by: { $0.key < $1.key }) {
                    let name = DrumKit.slots.first { $0.0 == pitch }?.1 ?? "Pad"
                    let y = Rhythm(
                        name: name, length: p.length, grid: 0.25, hits: hits.map { Hit($0.start, velocity: $0.velocity, exact: true) })
                    s.rhythms.append(y)
                    part.lanes.append(
                        Lane(name: name, steps: [NoteStep([pitch])], rhythm: y.id, articulation: Articulation(.ring), follow: .off))
                }
            } else {
                let l = Lane(name: "Played", rhythm: "", articulation: Articulation(.played), follow: .off)
                let (l2, y) = NoteEdit.write(
                    played.map {
                        GridNote(lane: l.id, time: $0.start, pitch: $0.pitch, velocity: $0.velocity, length: $0.length, exact: true)
                    }, to: l, in: cx, grid: 0.25, name: "Played")
                s.rhythms.append(y)
                part.lanes = [l2]
            }
            s.sections[i].parts[new.id] = part
            if let i = s.arrangement.firstIndex(where: { $0.id == u }) { s.arrangement[i].muted = true }
        }
        if let made {
            regionsPicked = [made]
            span = nil
            open(region: made)
        }
        return "\(played.count) \(what == .drums ? "hits" : "notes") on the new track \(new.name)"
    }
    func notesFromPicked(as kind: AudioToNotes.Kind? = nil, _ u: ID? = nil) {
        guard let u = u ?? chosenRegions.first else { return }
        Task {
            do { notice = try await notes(from: u, as: kind) + ". The recording is muted. Choose any sound for it." } catch let e
                as AssistError
            {
                notice = e.message
            } catch { notice = "It couldn’t be turned into notes: \(error.localizedDescription)" }
        }
    }

    /// Makes a groove out of how a region was played, for any other track to follow.
    func takeGroove(_ u: ID? = nil) {
        guard let u = u ?? useID ?? chosenRegions.first,
            let n = song.region(u).flatMap({ song.track(of: $0.use) }).flatMap({ song.track($0) })?.name
        else { return }
        let s = song
        let st = engine.store
        let here = sitting
        Task {
            let f = await Task.detached(operation: { st.groove(of: u, in: s, named: "\(n) Groove") }).value
            guard sitting == here else { return }
            guard let f else {
                notice = "There’s too little in this region to hear a groove."
                return
            }
            edit(label: "Make Groove") { $0.feels.append(f) }
            notice = "\(f.name) is in the Groove menu of every track now."
        }
    }

    /// From where to where the chosen bars or regions reach.
    var selectedTime: (a: Double, b: Double)? {
        if let t = span { return (t.a, t.b) }
        let p = song.placed.filter { regionsPicked.contains($0.use.id) }
        guard let a = p.map(\.start).min(), let b = p.map(\.end).max() else { return nil }
        return (a, b)
    }
    func zoomToSelection() {
        guard let t = selectedTime else { return }
        tracksCanvas?.zoom(to: t.a, t.b)
    }

    // MARK: Getting around
    func step(bars n: Int) {
        let l = song.barLines
        let now = engine.beat()
        let k = l.number(max(0, now) + 0.01).rounded(.down)
        // Back goes to the start of this bar first, unless the playhead is about there already.
        seek(l.beat(max(0, n < 0 && now - l.beat(k) > (playing ? 0.8 : 0.05) ? k : k + Double(n))))
    }
    func step(parts n: Int) {
        let now = engine.beat()
        let all = ([0] + (song.markers ?? []).flatMap { [$0.at, $0.end] }).sorted()
        if let b = n < 0 ? all.last(where: { $0 < now - (playing ? 0.8 : 0.05) }) : all.first(where: { $0 > now + 0.05 }) { seek(b) }
    }
    func askPosition() {
        named = "\(Int(song.bar(max(0, engine.beat())) + 0.001))"
        naming = Naming(title: "Go to Position", ask: "A bar like 17, a beat in it like 17.3, or a part like Hook") { [weak self] t in
            guard let self else { return }
            guard let b = song.position(t) else {
                beep()
                return
            }
            seek(b)
        }
    }
    // MARK: Tempo
    func askTempo(at b: Double) {
        named = Notation.short(song.bpm(at: b), 2)
        naming = Naming(title: "Tempo from Bar \(Int(song.bar(b) + 0.001))", ask: "Beats per minute, from 20 to 300") { [weak self] t in
            guard let self, let v = number(t), (20...300).contains(v) else {
                beep()
                return
            }
            self.edit(label: "Change Tempo") { $0.setTempo(v, from: b) }
        }
    }
    /// Whether the tempo moves evenly up to a change, or jumps there.
    func glides(to b: Double) -> Bool {
        let t = song.tempoTrack ?? []
        return t.last { $0.beat < b - 0.01 }?.glide == true
    }
    func glide(to b: Double) {
        edit(label: "Even Tempo Change") { s in
            if let i = s.tempoTrack?.lastIndex(where: { $0.beat < b - 0.01 }) {
                s.tempoTrack![i].glide = s.tempoTrack![i].glide == true ? nil : true
            }
        }
    }
    func removeTempo(at b: Double) {
        edit(label: "Remove Tempo Change") { $0.remove(.tempo, at: b) }
    }

    // MARK: Parts of the song
    var freePartName: String { freePartName(at: 0) }
    /// An intro is where the song begins, nowhere else.
    func freePartName(at b: Double) -> String {
        let used = Set((song.markers ?? []).map(\.name))
        return ((b < 0.01 ? ["Intro"] : []) + ["Verse", "Hook", "Bridge", "Outro"]).first { !used.contains($0) }
            ?? "Part \((song.markers?.count ?? 0) + 1)"
    }
    func rename(marker id: ID, new: Bool = false) {
        guard let m = song.markers?.first(where: { $0.id == id }) else { return }
        named = m.name
        let step = stepMark
        naming = Naming(
            title: "Name This Part", ask: "Like Intro, Verse or Hook",
            drop: new ? { [weak self] in if self?.stepMark == step { self?.undo() } } : nil
        ) { [weak self] n in
            self?.edit(label: "Rename Part") { s in if let i = s.markers?.firstIndex(where: { $0.id == id }) { s.markers![i].name = n } }
        }
    }
    func addPart(at b: Double) {
        let bar = song.barLength(at: b)
        let next = (song.markers ?? []).filter { $0.at > b + 0.01 }.map(\.at).min() ?? .infinity
        let m = Marker(name: freePartName(at: b), at: b, length: min(8 * bar, next - b), color: song.markers?.count ?? 0)
        edit(label: "Add Part") { $0.place([m]) }
        rename(marker: m.id, new: true)
    }
    func repeatPart(_ id: ID) {
        guard let m = song.markers?.first(where: { $0.id == id }) else { return }
        edit(label: "Repeat \(m.name)") { $0.copy(part: id, to: m.end, linked: false) }
    }
    func color(marker id: ID, _ c: Int) {
        edit(label: "Change Color") { s in if let i = s.markers?.firstIndex(where: { $0.id == id }) { s.markers![i].color = c } }
    }
    /// A track's color goes for its regions too, unless they were given one of their own.
    func color(track id: ID, _ c: Int) {
        edit(label: "Change Color") { s in
            guard let i = s.trackIndex(id) else { return }
            let was = s.tracks[i].color
            s.tracks[i].color = c
            for k in s.sections.indices where s.sections[k].track == id && s.sections[k].color == was { s.sections[k].color = c }
        }
    }

    // MARK: Tracks and files
    /// A new track with the sound such tracks start with: one of your own if you chose one, otherwise a plain one.
    func addPlain(_ k: TrackKind) {
        if let n = Shelf.now.starts?[k.rawValue], Shelf.now.firstSound(k) != nil {
            useMine(n)
            useID = nil
            fitEditor()
        } else {
            addTrack(sound: Library.preset(k == .drums ? "808 Kit" : "Grand Piano"))
        }
    }
    func addTrack(sound p: Preset) {
        addTrack(p.isDrums ? .drums : .instrument, preset: p.name)
        useID = nil
        fitEditor()
        if !playing, let t = trackID { engine.audition(t, p.isDrums ? 36 : p.center, seconds: 0.5) }
    }
    /// A sound file on a track, or on a new one. Loops take the song's tempo and key.
    func drop(_ url: URL, at b: Double, on t: ID?) {
        if MIDIFile.isMIDI(url) {
            importMIDI(url, at: b)
            return
        }
        if let t, let k = song.track(t), k.kind == .drums, SampleKit(url) != nil {
            use(kit: url, on: t)
            return
        }
        guard let folder = store?.audio else { return }
        do {
            let r = try AudioFiles.read(url)
            let id = newID()
            let name = url.deletingPathExtension().lastPathComponent
            try AudioFiles.write(r.channels, to: folder.appendingPathComponent(id + ".wav"))
            engine.store.insert(id, r.channels)
            let tags = SampleTags.read(url)
            let fit = tags.isLoop ? LoopFit(tags, tempo: song.tempo, key: song.key) : nil
            place(AudioFile(id: id, name: name, seconds: r.seconds, channels: r.channels.count), fit, at: b, on: t)
        } catch { notice = "Couldn’t use \(url.lastPathComponent): \(error.localizedDescription)" }
    }
    /// A sound file that's in the song's folder already, as a region on a track or on a new one.
    func place(_ f: AudioFile, _ fit: LoopFit? = nil, at b: Double, on t: ID?) {
        let name = f.name
        let bpm = song.bpm(at: b)
        var c = AudioClip(
            name: name, start: 0, length: fit?.beats ?? f.seconds * bpm / 60, takes: [Take(name: name, file: f.id, offset: 0)],
            tempo: fit?.tempo ?? bpm)
        c.tuning.transpose = Double(fit?.semitones ?? 0)
        let have = t.flatMap { song.track($0) }.flatMap { $0.kind == .audio ? $0 : nil }
        var n = have ?? Track(name: freeName(String(name.prefix(32))), kind: .audio, color: song.tracks.count % 10, volume: -4)
        if have == nil { n.sends = [:] }
        var made: ID?
        edit(label: "Add \(name)") { s in
            if !s.files.contains(where: { $0.id == f.id }) { s.files.append(f) }
            if have == nil { s.tracks.insert(n, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count) }
            made = s.newRecording(c, on: n.id, at: b, name: name)
        }
        if let made {
            regionsPicked = [made]
            span = nil
            open(region: made)
        }
    }

    /// Everything that can be done with what's selected, for the menu under the pointer.
    func regionMenu(_ m: NSMenu, at b: Double, on t: ID?, region: ID?) {
        let some = span != nil || !regionsPicked.isEmpty
        if some {
            m.add("Cut") { [weak self] in
                self?.copySelection()
                self?.deleteSelection()
            }
            m.add("Copy") { [weak self] in self?.copySelection() }
        }
        m.add("Paste", on: canPasteRegions) { [weak self] in self?.paste(at: b, on: t) }
        let rest = t.map(unused) ?? []
        if region == nil, span == nil, !rest.isEmpty {
            m.sub("Place Unused Region") { n in for x in rest { n.add(x.name) { [weak self] in self?.place(unused: x.id, at: b) } } }
        }
        if some {
            m.add("Repeat") { [weak self] in self?.repeatSelection(1) }
            m.add("Repeat…") { [weak self] in self?.repeating = true }
            m.line()
        }
        if let span {
            m.add("Split at the Edges") { [weak self] in self?.splitRegions(at: b) }
            m.add("Loop Selection") { [weak self] in self?.loop(span.a...span.b) }
            m.line()
            m.add("Insert as Much Empty Time") { [weak self] in self?.edit(label: "Insert Time") { $0.insertTime(at: span.a, span.length) }
            }
            m.add("Remove This Time from the Song") { [weak self] in self?.removeTime() }
            m.line()
            m.add("Name This Part…") { [weak self] in
                guard let self else { return }
                let k = Marker(name: self.freePartName, at: span.a, length: span.length, color: self.song.markers?.count ?? 0)
                self.edit(label: "Add Part") { $0.place([k]) }
                self.rename(marker: k.id, new: true)
            }
            if usesClaude {
                m.add("Ask Claude About This…") { [weak self] in
                    guard let self else { return }
                    self.assistant.point(
                        at: "bars \(Int(self.song.bar(span.a) + 0.001)) to \(Int((self.song.bar(span.b) - 1.001).rounded(.up)))")
                }
            }
        } else if let region, let p = song.region(region) {
            let ids = chosenRegions
            let sound = song.clip(in: region) != nil
            m.add("Split Here", on: b > p.start + 0.01 && b < p.end - 0.01) { [weak self] in self?.splitRegions(at: b) }
            m.add("Join", on: ids.count > 1) { [weak self] in self?.joinRegions() }
            m.add(p.use.muted == true ? "Unmute" : "Mute") { [weak self] in
                let v = p.use.muted != true
                self?.edit(label: v ? "Mute Region" : "Unmute Region") { s in
                    for i in s.arrangement.indices where ids.contains(s.arrangement[i].id) { s.arrangement[i].muted = v ? true : nil }
                }
            }
            if ids.contains(where: { u in song.region(u).map { song.isLinked($0.use.section) } == true }) {
                m.add("Unlink from Its Copies") { [weak self] in self?.edit(label: "Unlink") { s in for u in ids { s.unlink(u) } } }
            }
            m.add("Linked Copy After") { [weak self] in self?.repeatSelection(1, linked: true) }
            if !sound || song.track(t ?? "")?.kind == .audio {
                m.sub("Transpose") { n in
                    for d in [12, 7, 5, 3, 2, 1, 0, -1, -2, -3, -5, -7, -12] {
                        n.add(
                            d == 0 ? "None" : String(format: "%+d", d),
                            check: (sound ? Int(self.song.clip(in: region)!.tuning.transpose) : p.use.variation.transpose) == d
                        ) {
                            [weak self] in
                            self?.edit(label: "Transpose Region") { s in
                                for u in ids {
                                    if s.clip(in: u) != nil {
                                        s.change(clipIn: u) { $0.tuning.transpose = Double(d) }
                                    } else if let i = s.arrangement.firstIndex(where: { $0.id == u }) {
                                        s.arrangement[i].variation.transpose = d
                                    }
                                }
                            }
                        }
                    }
                }
            }
            m.add("Bounce in Place") { [weak self] in self?.bouncePicked() }
            if ids.contains(where: { u in song.region(u).map { $0.skip + $0.length > $0.natural + 0.01 } == true }) {
                m.add("Turn Repeats into Regions") { [weak self] in self?.unloopPicked() }
            }
            m.add("Make a Groove from This") { [weak self] in self?.takeGroove(region) }
            if song.clip(in: region) != nil {
                m.add("Split into Instruments") { [weak self] in self?.splitPicked(region) }
                m.add("Line Up with Song") { [weak self] in self?.lineUp(region) }
                m.sub("Audio to Notes") { n in
                    n.add("Melody") { [weak self] in self?.notesFromPicked(as: .melody, region) }
                    n.add("Drums") { [weak self] in self?.notesFromPicked(as: .drums, region) }
                }
            }
            m.add("Save as Sample") { [weak self] in
                guard let self else { return }
                self.keepSample { await self.saveSample(use: region) }
            }
            m.line()
            m.add("Rename…") { [weak self] in
                guard let self, let x = self.song.section(p.use.section) else { return }
                self.named = x.name
                self.naming = Naming(title: "Rename Region", ask: "A name for this region") { n in
                    self.edit(label: "Rename Region") { s in if let i = s.sectionIndex(x.id) { s.sections[i].name = n } }
                }
            }
            m.sub("Color") { n in
                for (i, c) in Look.hueNames.enumerated() {
                    n.add(c, check: song.section(p.use.section)?.color == i) { [weak self] in
                        self?.edit(label: "Change Color") { s in
                            for u in ids { if let k = s.region(u).flatMap({ s.sectionIndex($0.use.section) }) { s.sections[k].color = i } }
                        }
                    }
                }
            }
            if usesClaude {
                m.add("Ask Claude About This…") { [weak self] in
                    guard let self else { return }
                    self.assistant.point(at: "\(self.track?.name ?? "") at bar \(Int(self.song.bar(p.start) + 0.001))")
                }
            }
        } else {
            if let t, let k = song.track(t), k.kind == .instrument || k.kind == .drums {
                m.add("New Region") { [weak self] in self?.newRegion(on: t, at: b) }
            }
            m.add("Play from Here") { [weak self] in self?.play(from: b) }
            m.add("Import Audio or MIDI…") { [weak self] in self?.importPanel() }
            m.add("Zoom to Fit") { [weak self] in self?.surface?.zoomToFit() }
        }
        if some {
            m.line()
            m.add("Delete") { [weak self] in self?.deleteSelection() }
        }
    }
}
/// How many times, and whether the rest of the song moves along.
struct RepeatSheet: View {
    @Environment(AppModel.self) private var app
    @State private var times = 1
    @State private var moving = true
    @State private var linked = false
    var body: some View {
        Form {
            Stepper("Times: \(times)", value: $times, in: 1...64)
            if app.span != nil {
                Toggle("Move What Follows", isOn: $moving)
            }
            Toggle("Linked", isOn: $linked)
            Text(linked ? "Changing one of the copies changes all of them." : "Every copy can be changed on its own.").font(.callout)
                .foregroundStyle(
                    .secondary)
        }.formStyle(.grouped).frame(width: 360).safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { app.repeating = false }.keyboardShortcut(.cancelAction)
                Button("Repeat") {
                    app.repeating = false
                    app.repeatSelection(times, linked: linked, moving: app.span == nil ? false : moving)
                }.keyboardShortcut(.defaultAction)
            }.padding([.horizontal, .bottom], Look.edge).padding(.top, 8)
        }
    }
}
/// Another drum for the kit that's open, or a sound of your own in a row beside it.
struct AddDrum: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.track?.sound?.sampler == nil {
            Menu("Add Drum", systemImage: "plus") {
                let there = Set((app.part?.lanes ?? []).compactMap { $0.steps.first?.notes.first?.pitch })
                ForEach(DrumKit.slots.filter { !there.contains($0.0) }, id: \.0) { s in Button(s.1) { app.addDrumRow(s.0, s.1) } }
            }.fixedSize()
        }
    }
}
