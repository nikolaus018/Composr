import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

/// Every channel of the pattern under each other: steps for drums and samples, a small picture of the notes for the rest.
struct RackView: View {
    @Environment(AppModel.self) private var app
    static let row: CGFloat = 38, gap: CGFloat = 4, names: CGFloat = 236
    @State private var room: CGFloat = 0
    var body: some View {
        let voices = !app.isTracked && app.voiceOnly && app.track.map(app.song.isVoice) == true && app.allRowsIn != app.sectionID
        let rows = rows.filter { r in !voices || app.song.track(r.track).map(app.song.isVoice) == true }
        let tall: CGFloat =
            voices
            ? min(66, max(Self.row, ((room - 150 - TimeRuler.height) / CGFloat(max(1, rows.count)) - Self.gap).rounded(.down))) : Self.row
        let h = CGFloat(rows.count) * (tall + Self.gap)
        let _ = app.moves
        let tracks = Dictionary(app.song.tracks.map { ($0.id, $0) }) { a, _ in a }
        let kits = app.song.parts.filter { $0.kind == .drums && $0.sound?.sampler == nil }.count
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(spacing: Self.gap) {
                        ForEach(rows, id: \.id) { r in
                            ChannelName(
                                row: r, t: tracks[r.track], on: app.trackID == r.track && (r.lane == nil || app.laneID == r.lane),
                                kits: kits > 1, tall: tall
                            ).equatable()
                        }
                    }.frame(width: Self.names).padding(.top, TimeRuler.height)
                    Timeline(
                        app: app,
                        state: RackState(
                            rows: rows, length: app.sectionLength, bar: app.song.barLength, playing: app.playing,
                            live: app.recording == .notes && app.isDrums ? app.liveNotes : [], liveTrack: app.trackID ?? "", tall: tall),
                        make: { RackCanvas(app: $0) }
                    ) { $0.show($1) }.frame(height: max(Self.row, h) + TimeRuler.height)
                }
                if app.recording == .audio { LiveTape().frame(height: 90).padding(.horizontal, -16).padding(.top, 8) }
                HStack(spacing: 14) {
                    if voices {
                        Button("Add Voice", systemImage: "plus") { app.addVoice() }.help(
                            "Another voice, for ad-libs, doubles or harmonies. It sounds like the one you have.")
                        Button("Show All Tracks") { app.allRowsIn = app.sectionID }.buttonStyle(.link)
                    } else if app.isTracked {
                        AddDrum()
                    } else {
                        AddChannel()
                    }
                    if app.isBlank, app.recording == nil {
                        Text("Click a step to add a hit, then press Space to hear it.").foregroundStyle(.secondary)
                    }
                }.padding(.top, 8)
                if voices { MicChoice().padding(.top, 12) }
                if voices {
                    Text(hint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                }
            }.padding(.horizontal, 14).padding(.vertical, 8)
        }.onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            room = $0
        }.contentShape(Rectangle()).onDrop(of: [.fileURL, .plainText], isTargeted: nil) { items in
            for i in items {
                if i.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in app.use(sample: u) } } }
                } else {
                    _ = i.loadObject(ofClass: NSString.self) { t, _ in
                        if let t = t as? String, t.hasPrefix("composr-sound:") {
                            Task { @MainActor in app.addSound(Library.preset(String(t.dropFirst(14)))) }
                        }
                    }
                }
            }
            return true
        }
    }
    /// What pressing a red button does right now.
    private var hint: String {
        if app.recording == .audio {
            return "Recording \(app.song.track(app.recordingTo ?? "")?.name ?? "your voice"). Press the red button again when you're done."
        }
        let bar = Int(app.voiceStart / app.song.barLength + 0.01) + 1
        let placed = app.song.arrangement.contains { $0.section == app.sectionID }
        return "Press the red button next to a voice to sing. The song plays along from bar \(bar)."
            + (placed ? "" : " It isn't in the song yet, so it goes in there.")
            + " To start somewhere else, click the bar numbers above the \(app.isTracked ? "tracks" : "playlist")."
    }
    private var rows: [RackState.Row] {
        let s = app.song
        let len = app.sectionLength
        guard let x = app.section else { return [] }
        let cx = SectionContext(song: s, section: x)
        let soloing = s.tracks.contains { $0.solo }
        return s.parts.filter { x.track == nil || x.track == $0.id }.flatMap { t -> [RackState.Row] in
            let p = x.parts[t.id]
            if t.kind == .drums {
                // A drum track with nothing in this pattern still shows its usual rows.
                let lanes = p?.lanes ?? []
                if lanes.isEmpty {
                    return [
                        RackState.Row(
                            id: t.id, track: t.id, lane: nil, name: t.name, pitch: 36, rhythm: Rhythm(name: "", length: len),
                            muted: t.mute || soloing && !t.solo, hue: t.color, kind: .none, off: t.mute)
                    ]
                }
                return lanes.map { l in
                    RackState.Row(
                        id: l.id, track: t.id, lane: l.id, name: l.name, pitch: l.steps.first?.notes.first?.pitch ?? 36,
                        rhythm: s.rhythm(l.rhythm).map { NoteEdit.repeated($0, to: len) } ?? Rhythm(name: "", length: len),
                        muted: l.muted || t.mute
                            || soloing && !app.isSoloed(t, pad: t.sound?.sampler == nil ? l.steps.first?.notes.first?.pitch : nil),
                        hue: t.color, kind: .steps, off: l.muted || t.mute)
                }
            }
            var m: [RackState.Mini] = []
            if let p {
                var q = p
                q.muted = false
                let n = Resolver.resolve(q, in: cx, rhythms: s.rhythms, feels: [])
                if let a = n.map(\.pitch).min(), let b = n.map(\.pitch).max() {
                    let span = Double(max(12, b - a))
                    m = n.map { RackState.Mini(x: $0.start, w: $0.length, y: 1 - Double($0.pitch - a) / span) }
                }
                m += p.clips.map { RackState.Mini(x: $0.start, w: $0.length, y: -1) }
            }
            return [
                RackState.Row(
                    id: t.id, track: t.id, lane: nil, name: t.name, pitch: 60, rhythm: Rhythm(name: "", length: len),
                    muted: t.mute || soloing && !t.solo, hue: t.color, kind: t.kind == .audio ? .audio : .notes, minis: m,
                    clips: p?.clips ?? [], off: t.mute)
            ]
        }
    }
}
struct RackState: Equatable {
    enum Kind { case steps, notes, audio, none }
    struct Mini: Equatable { var x: Double, w: Double, y: Double }
    struct Row: Equatable {
        var id: ID, track: ID, lane: ID?, name: String, pitch: Int, rhythm: Rhythm, muted: Bool, hue: Int, kind: Kind, minis: [Mini] = [],
            clips: [AudioClip] = [], off = false
    }
    var rows: [Row] = [], length = 4.0, bar = 4.0, playing = false, live: [GridNote] = [], liveTrack = "", tall: CGFloat = RackView.row
}

/// Mute, solo, name and volume, always in the same places.
/// Drawn again only when something about this channel changed, not on every edit to the song.
struct ChannelName: View, @MainActor Equatable {
    @Environment(AppModel.self) private var app
    var row: RackState.Row, t: Track?, on: Bool, kits: Bool, tall: CGFloat = RackView.row
    static func == (a: ChannelName, b: ChannelName) -> Bool {
        a.on == b.on && a.kits == b.kits && a.tall == b.tall && a.t == b.t && a.row.id == b.row.id && a.row.name == b.row.name
            && a.row.pitch == b.row.pitch && a.row.lane == b.row.lane && a.row.muted == b.row.muted && a.row.off == b.row.off
            && a.row.hue == b.row.hue && a.row.kind == b.row.kind
    }
    @State private var naming = false
    @State private var over = false
    var body: some View {
        let kit = t?.kind == .drums && t?.sound?.sampler == nil && row.lane != nil
        let own = t?.sound?.pads?[row.pitch] != nil
        let alone = t.map { app.isSoloed($0, pad: kit ? row.pitch : nil) } == true
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2).fill(Look.hue(row.hue)).frame(width: 3, height: 20)
            HStack(spacing: 3) {
                LetterToggle(letter: "M", name: "Mute", on: row.off, tint: .red) { mute(kit) }
                LetterToggle(letter: "S", name: "Solo", on: alone, tint: .yellow) { app.solo(row.track, pad: kit ? row.pitch : nil) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name).lineLimit(1).fontWeight(on ? .semibold : .regular)
                if kit, kits, let t { Text(t.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }.foregroundStyle(row.muted ? .secondary : .primary).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .onDrag { NSItemProvider(object: "composr-channel:\(row.track)" as NSString) }
            if own { Image(systemName: "waveform").font(.caption2).foregroundStyle(.tint).help("Plays your own sound") }
            if app.keysOpen || app.recording != nil, kit {
                Text(Keys.padLabel(row.pitch)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            if let t, row.kind == .audio {
                if on, app.engine.inputReady { InputLevel() }
                let live = app.recording == .audio && app.recordingTo == t.id
                Button(live ? "Stop" : "Record \(t.name)", systemImage: live ? "stop.circle.fill" : "record.circle") {
                    app.record(on: t.id)
                }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.system(size: 17)).foregroundStyle(.red).disabled(
                    app.recording != nil && !live
                ).help(live ? "Stop recording" : "Record on this track")
            }
            volume(t, kit).frame(width: 62)
        }.padding(.horizontal, 8).frame(height: tall).background(
            on ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.quinary), in: RoundedRectangle(cornerRadius: 7)
        ).overlay { if over { RoundedRectangle(cornerRadius: 7).strokeBorder(.tint, lineWidth: 2) } }.contentShape(Rectangle())
            .onTapGesture(count: 2) {
                pick()
                naming = true
            }.simultaneousGesture(
                TapGesture().onEnded {
                    pick()
                    app.hearRow(row)
                }
            )
            .onDrop(of: [.fileURL, .plainText], isTargeted: $over) { items in
                guard let i = items.first else { return false }
                if !i.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    _ = i.loadObject(ofClass: NSString.self) { x, _ in
                        if let x = x as? String, x.hasPrefix("composr-channel:") {
                            let id = String(x.dropFirst(16))
                            Task { @MainActor in app.moveTrack(id, to: row.track) }
                        } else if let x = x as? String, x.hasPrefix("composr-sound:") {
                            let n = String(x.dropFirst(14))
                            Task { @MainActor in
                                let p = Library.preset(n)
                                if p.isDrums == (t?.kind == .drums), t?.sound?.sampler == nil, t?.kind != .audio {
                                    app.swap(row.track, p)
                                } else {
                                    app.addSound(p)
                                }
                            }
                        }
                    }
                    return true
                }
                _ = i.loadObject(ofClass: URL.self) { u, _ in
                    if let u {
                        Task { @MainActor in
                            if kit, SampleKit(u) != nil {
                                app.use(kit: u, on: row.track)
                            } else if kit {
                                pick()
                                app.usePad(u, row.pitch, row.name)
                            } else {
                                app.use(sample: u)
                            }
                        }
                    }
                }
                return true
            }
            .popover(isPresented: $naming, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Name").font(.headline)
                    Field(value: row.name, width: 200, big: true) { n in
                        guard !n.isEmpty else { return false }
                        if let l = row.lane {
                            app.editLane(l) { $0.name = n }
                            if !kit { app.editTrack(row.track) { $0.name = n } }
                        } else {
                            app.editTrack(row.track) { $0.name = n }
                        }
                        naming = false
                        return true
                    }
                }.padding(14)
            }
            .contextMenu { menu(t, kit, own) }.accessibilityElement(children: .contain).accessibilityLabel(
                kit ? "\(row.name), \(t?.name ?? "")" : row.name
            ).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func pick() {
        if app.trackID != row.track { app.trackID = row.track }
        if app.laneID != row.lane { app.laneID = row.lane }
    }
    private func mute(_ kit: Bool) {
        if kit, let l = row.lane, app.song.track(row.track)?.mute != true {
            pick()
            app.editLane(l) { $0.muted.toggle() }
        } else {
            app.editTrack(row.track, label: "Mute") { $0.mute.toggle() }
        }
    }
    @ViewBuilder private func volume(_ t: Track?, _ kit: Bool) -> some View {
        if kit, let t {
            let k = "p\(row.pitch).level"
            let v = t.sound?.params[k] ?? 0
            Slider(
                value: Binding(
                    get: { (v + 24) / 36 },
                    set: { x in
                        app.editTrack(t.id, k, label: "Change Volume") { $0.sound?.params[k] = abs(x - 2.0 / 3) < 0.02 ? nil : x * 36 - 24 }
                    }), in: 0...1
            ).controlSize(.mini).labelsHidden().resets { app.editTrack(t.id, k, label: "Change Volume") { $0.sound?.params[k] = nil } }
                .help("Volume of this drum: \(dB(v))").accessibilityLabel("\(row.name) volume")
        } else if let t {
            Slider(
                value: Binding(
                    get: { Fader.pos(t.volume) },
                    set: { v in app.editTrack(t.id, "vol", label: "Change Volume") { $0.volume = Fader.db(v) } }), in: 0...1
            ).controlSize(.mini).labelsHidden().resets { app.editTrack(t.id, "vol", label: "Change Volume") { $0.volume = 0 } }.help(
                "Volume: \(t.volume <= -59.5 ? "off" : dB(t.volume))"
            ).accessibilityLabel("\(row.name) volume").contextMenu {
                Button("Set to 0 dB") { app.editTrack(t.id) { $0.volume = 0 } }
                Button("Automate…") { app.automate("volume", t.id) }
            }
        }
    }
    @ViewBuilder private func menu(_ t: Track?, _ kit: Bool, _ own: Bool) -> some View {
        Button("Rename…") {
            pick()
            naming = true
        }
        if row.kind == .notes {
            Button("Open Piano Roll") {
                pick()
                app.pane = .roll
            }
        }
        Button("Ask Claude About This…") {
            pick()
            app.assistant.point(at: "\(row.name) in \(app.section?.name ?? "")")
        }
        Button("Sound and Effects…") {
            pick()
            app.side = .sound
            app.inspecting = true
            app.assistant.open = false
        }
        if kit {
            Button("Use Your Own Sound…") {
                pick()
                app.pickPad(row.pitch, row.name)
            }
            if own {
                Button("Back to the Kit's Sound") { app.editTrack(row.track, label: "Use Kit Sound") { $0.sound?.pads?[row.pitch] = nil } }
            }
            Menu("Change To") {
                ForEach(DrumKit.slots, id: \.0) { s in
                    Button(s.1) {
                        pick()
                        if let l = row.lane {
                            app.editLane(l) {
                                $0.steps = [NoteStep([s.0])]
                                $0.name = s.1
                            }
                        }
                    }
                }
            }
        }
        if row.kind == .steps {
            Divider()
            Menu("Fill Every") {
                ForEach([(1.0, "Beat"), (0.5, "2 Steps"), (0.75, "3 Steps"), (0.25, "Step")], id: \.0) { n in Button(n.1) { fill(n.0) } }
            }
            Button("Shift Right") { shift(1) }
            Button("Shift Left") { shift(-1) }
            Button("Clear Steps") { edit { $0.hits = [] } }
        }
        if row.kind != .none {
            Divider()
            Button("Copy") {
                pick()
                _ = app.copyRow()
            }
            Button("Paste") {
                pick()
                _ = app.pasteRow()
            }.disabled(app.rowClip == nil)
        }
        if t?.sound?.sampler != nil, t?.kind == .drums { Button("Use as Instrument") { app.playOnKeys(row.track) } }
        Divider()
        if row.lane == nil || !kit {
            Button("Move Up") { app.moveTrack(row.track, by: -1) }
            Button("Move Down") { app.moveTrack(row.track, by: 1) }
            Button("Duplicate Track") { app.duplicateTrack(row.track) }
            if let t, app.song.isVoice(t) { Button("Add Voice with the Same Sound") { app.addVoice(like: t.id) } }
        }
        Menu("Color") { ForEach(0..<10, id: \.self) { i in Button(Look.hueNames[i]) { app.editTrack(row.track) { $0.color = i } } } }
        Button("Delete \(row.name)", role: .destructive) {
            if kit, let l = row.lane,
                app.song.sections.contains(where: { x in x.parts[row.track]?.lanes.contains { x.id != app.sectionID || $0.id != l } == true
                })
            {
                pick()
                app.editPart(row.track, label: "Delete \(row.name)") { p, _ in p.lanes.removeAll { $0.id == l } }
            } else {
                app.deleteTrack(row.track)
            }
        }
    }
    private func edit(_ f: @escaping (inout Rhythm) -> Void) {
        pick()
        if let l = row.lane { app.editDrum(l) { f(&$0) } }
    }
    private func fill(_ n: Double) {
        edit { r in r.hits = stride(from: 0.0, to: r.length - 0.01, by: n).map { t in r.hits.first { abs($0.time - t) < 0.05 } ?? Hit(t) } }
    }
    private func shift(_ d: Double) {
        edit { r in
            for i in r.hits.indices { r.hits[i].time = (r.hits[i].time + d * r.grid + r.length).truncatingRemainder(dividingBy: r.length) }
            r.hits.sort { $0.time < $1.time }
        }
    }
}
/// How loud the microphone is right now, to set it before singing. Green is right, orange is nearly too loud.
struct InputLevel: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { t in
            Canvas { c, s in
                let v = InputPeak.shared.read(app.engine, t.date)
                let q = CGFloat(max(0, min(1, (20 * log10(max(v, 1e-5)) + 54) / 54)))
                let r = CGRect(origin: .zero, size: s)
                c.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(.primary.opacity(0.1)))
                c.fill(
                    Path(roundedRect: CGRect(x: 0, y: s.height * (1 - q), width: s.width, height: s.height * q), cornerRadius: 2),
                    with: .color(v > 0.98 ? .red : v > 0.7 ? .orange : .green))
            }
        }.frame(width: 5, height: 24).help("Microphone level. Aim for the upper half, without red.").accessibilityLabel("Microphone level")
    }
}
/// Which microphone is used and how loud it is, right where you're about to sing.
struct MicChoice: View {
    @Environment(AppModel.self) private var app
    // Asked for once and when something is plugged in. The system takes its time to answer, too long for every redraw.
    @State private var devices: [AudioDevice] = []
    @State private var name = "Microphone"
    @State private var inputs = 1
    @State private var ready = false
    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Microphone", selection: Binding(get: { app.audio.input }, set: { choose($0) })) {
                    Text("System Default").tag(String?.none)
                    ForEach(devices) { Text($0.name).tag(String?.some($0.uid)) }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                Label(name, systemImage: "mic")
            }.menuStyle(.button).buttonStyle(.bordered).fixedSize().help("The microphone you record with")
            if inputs > 1, let t = app.track, t.kind == .audio {
                Picker(
                    "Input",
                    selection: Binding(
                        get: { t.stereoInput ? 100 + t.input : t.input },
                        set: { v in
                            app.editTrack(label: "Change Input") {
                                $0.input = v % 100
                                $0.stereoInput = v >= 100
                            }
                        })
                ) {
                    ForEach(0..<max(inputs, t.input + 1), id: \.self) { Text("Input \($0 + 1)").tag($0) }
                    if t.stereoInput { Text("Inputs \(t.input + 1) and \(t.input + 2)").tag(100 + t.input) }
                }.labelsHidden().fixedSize().help("Which socket of the interface the microphone is in")
            }
            if ready {
                InputBar()
            } else {
                Button("Check Level") {
                    AudioEngine.requestMicrophone { ok in
                        Task { @MainActor in
                            if ok {
                                app.engine.openInput()
                                look()
                            } else {
                                app.notice =
                                    "Composr needs microphone access. Turn it on in System Settings › Privacy & Security › Microphone."
                            }
                        }
                    }
                }.help("Sing a little and see how loud it comes in")
            }
            Button("Tuner", systemImage: "tuningfork") { app.tuner() }.help("Shows which note comes in, and how far it's off")
        }.disabled(app.recording != nil).onAppear(perform: look).onChange(of: app.recording == nil, look).onChange(of: app.audio, look)
            .onReceive(NotificationCenter.default.publisher(for: AppModel.devicesChanged)) { _ in look() }
    }
    private func look() {
        devices = Devices.all().filter { $0.inputs > 0 }
        name = app.inputName
        inputs = app.engine.inputChannels
        ready = app.engine.inputReady
    }
    private func choose(_ v: String?) {
        var a = app.audio
        a.input = v
        app.use(audio: a)
        look()
        // The other microphone may not have the input this voice was recorded from.
        if let t = app.track, t.kind == .audio, t.input >= max(1, inputs) {
            app.editTrack(label: "Change Input") {
                $0.input = 0
                $0.stereoInput = false
            }
        }
    }
}
/// The same level as beside the record button, lying down and with a word about it.
struct InputBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { t in
            let v = InputPeak.shared.read(app.engine, t.date)
            let q = Double(max(0, min(1, (20 * log10(max(v, 1e-5)) + 54) / 54)))
            HStack(spacing: 8) {
                Canvas { c, s in
                    c.fill(Path(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: 3), with: .color(.primary.opacity(0.1)))
                    c.fill(
                        Path(roundedRect: CGRect(x: 0, y: 0, width: s.width * q, height: s.height), cornerRadius: 3),
                        with: .color(v > 0.98 ? .red : v > 0.7 ? .orange : .green))
                }.frame(width: 120, height: 6)
                Text(v > 0.98 ? "Too loud" : v > 0.05 ? "Good" : v > 0.004 ? "Quiet" : "").font(.callout).foregroundStyle(.secondary).frame(
                    width: 60, alignment: .leading)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Microphone level")
    }
}
@MainActor final class InputPeak {
    static let shared = InputPeak()
    private var v: Float = 0, at = Date.distantPast
    func read(_ e: AudioEngine, _ now: Date) -> Float {
        let dt = now.timeIntervalSince(at)
        guard dt > 0.01 else { return v }
        at = now
        v = max(e.inputLevel(AppModel.shared?.track?.input ?? 0), v * Float(pow(0.05, min(1, dt))))
        return v
    }
}
/// The M and S every mixer has.
struct LetterToggle: View {
    var letter: String, name: String, on: Bool, tint: Color, flip: () -> Void
    var body: some View {
        Button(action: flip) {
            Text(letter).font(.system(size: 10, weight: .bold)).foregroundStyle(
                on ? AnyShapeStyle(tint == .yellow ? Color.black : .white) : AnyShapeStyle(.secondary)
            ).frame(width: 18, height: 18).background(
                on ? AnyShapeStyle(tint) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 4)
            ).contentShape(Rectangle())
        }
        .buttonStyle(Plain()).help(on ? "Turn \(name.lowercased()) off" : name).accessibilityLabel(name).accessibilityAddTraits(
            on ? .isSelected : [])
    }
}
struct AddChannel: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let have = Set(
            (app.track?.kind == .drums ? app.part?.lanes : nil ?? []).map { $0.compactMap { $0.steps.first?.notes.first?.pitch } } ?? [])
        Menu {
            Menu("Drum") {
                ForEach(DrumKit.slots.filter { !have.contains($0.0) }, id: \.0) { s in Button(s.1) { app.addDrumRow(s.0, s.1) } }
            }
            Button("Sound…") {
                app.browsing = true
                app.browser.kind = .sounds
                app.browser.cursor = .search
            }
            Button("Sample from a File…") { app.samplePanel() }
            Button("Voice (Microphone)") { app.addVoice() }
        } label: {
            Label("Add Track", systemImage: "plus")
        }.menuStyle(.button).buttonStyle(.bordered).fixedSize().help("Or drag a sound in from the browser")
    }
}

/// One click adds or takes away a step. Paint along a row, drag a step up or down for strength, sideways to move it. Clicking a picture of notes opens the piano roll.
final class RackCanvas: TimeCanvas {
    private(set) var s = RackState()
    private enum Act { case none, paint, hit, move, strength, open }
    private var act = Act.none, row = 0, hit = 0, base: [Hit] = [], last = 0, seen = Set<Int>(), shown: Double?
    func show(_ n: RackState) {
        s = n
        length = n.length
        bar = n.bar
        snap = 0.25
        playing = n.playing
    }
    override var headBeat: Double? { super.headBeat.map { $0.truncatingRemainder(dividingBy: max(0.25, length)) } }
    /// Bar numbers on top, as in the other editors: a long pattern scrolls, and a click there moves the playhead.
    override var ruled: Bool { true }
    override var home: String? { "steps" }
    /// Thirteen points a step: comfortable on a trackpad.
    override var least: CGFloat {
        guard let g = s.rows.filter({ $0.kind == .steps }).map(\.rhythm.grid).min() else { return 0 }
        return min(80, 13 / max(0.1, g))
    }
    private var pitchY: CGFloat { s.tall + RackView.gap }
    private func top(_ i: Int) -> CGFloat { CGFloat(i) * pitchY }
    private func stepW(_ r: Rhythm) -> CGFloat { r.grid * beatW }
    private func step(_ x: CGFloat, _ r: Rhythm) -> Int { min(r.stepCount - 1, max(0, Int(x / stepW(r)))) }
    private func rowAt(_ y: CGFloat) -> Int? {
        let i = Int(y / pitchY)
        return y >= 0 && s.rows.indices.contains(i) && y - top(i) <= s.tall + 2 ? i : nil
    }
    private func box(_ i: Int, _ k: Int) -> NSRect {
        let w = stepW(s.rows[i].rhythm)
        let g: CGFloat = w > 12 ? 1.5 : 0.75
        return NSRect(x: CGFloat(k) * w + g, y: top(i) + 2, width: w - g * 2, height: s.tall - 4)
    }
    private func body(_ i: Int, _ h: Hit) -> NSRect {
        let b = box(i, min(s.rows[i].rhythm.stepCount - 1, Int((h.time / s.rows[i].rhythm.grid).rounded())))
        let t = b.height * (0.3 + 0.7 * h.velocity)
        return NSRect(x: b.minX, y: b.maxY - t, width: b.width, height: t)
    }
    private func index(_ i: Int, _ k: Int) -> Int? { s.rows[i].rhythm.hitIndex(atStep: k) }
    private func steps(_ i: Int) -> Bool { s.rows[i].kind == .steps }
    private func edge(_ p: CGPoint) -> Bool {
        guard let i = rowAt(p.y), steps(i), let h = index(i, step(p.x, s.rows[i].rhythm)) else { return false }
        return abs(p.y - body(i, s.rows[i].rhythm.hits[h]).minY) < 4
    }
    override func cursor(at p: CGPoint) -> NSCursor {
        if let i = rowAt(p.y), !steps(i) { return .pointingHand }
        return edge(p) ? .resizeUpDown : .arrow
    }
    private func choose(_ i: Int) {
        let r = s.rows[i]
        if app?.trackID != r.track { app?.trackID = r.track }
        if app?.laneID != r.lane { app?.laneID = r.lane }
    }
    private func put(_ h: [Hit]) {
        s.rows[row].rhythm.hits = h
        if let id = s.rows[row].lane { app?.editDrum(id, key) { $0.hits = h } }
    }
    private func hear(_ v: Double) { if let a = app, !a.playing { a.engine.audition(s.rows[row].track, s.rows[row].pitch, v) } }
    override func press(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        act = .none
        shown = nil
        guard let i = rowAt(p.y) else { return }
        row = i
        app?.picked = []
        choose(i)
        guard steps(i) else {
            act = .open
            return
        }
        let r = s.rows[i].rhythm
        let k = step(p.x, r)
        base = r.hits
        last = k
        seen = [k]
        if let h = index(i, k) {
            hit = h
            act = .hit
        } else {
            act = .paint
            haptic()
            hear(0.85)
            put((base + [Hit(Double(k) * r.grid, velocity: f.contains(.shift) ? 1 : 0.8)]).sorted { $0.time < $1.time })
        }
    }
    override func pull(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        guard s.rows.indices.contains(row), steps(row) else { return }
        let r = s.rows[row].rhythm
        let k = step(p.x, r)
        let dx = p.x - from.x
        let dy = p.y - from.y
        switch act {
        case .none, .open: break
        case .paint:
            guard k != last else { return }
            var h = r.hits
            for j in min(k, last)...max(k, last)
            where seen.insert(j).inserted && !h.contains(where: { Int(($0.time / r.grid).rounded()) == j }) {
                h.append(Hit(Double(j) * r.grid, velocity: 0.8))
            }
            last = k
            haptic()
            put(h.sorted { $0.time < $1.time })
        case .hit:
            if (edge(from) && abs(dy) > 4) || (abs(dy) > 7 && abs(dy) > abs(dx) * 1.3) {
                act = .strength
                pull(p, f)
            } else if abs(dx) > max(8, stepW(r) * 0.55) {
                act = .move
                pull(p, f)
            }
        case .move:
            let o = base[hit]
            let a = Int((o.time / r.grid).rounded())
            let to = min(r.stepCount - 1, max(0, a + Int((dx / stepW(r)).rounded())))
            let copy = f.contains(.option)
            (copy ? NSCursor.dragCopy : .closedHand).set()
            onStep("\(to)\(copy)") {
                var n = o
                n.time = max(0, o.time + Double(to - a) * r.grid)
                put(
                    (base.enumerated().filter { (copy || $0.offset != hit) && Int(($0.element.time / r.grid).rounded()) != to }.map(
                        \.element) + [n]).sorted { $0.time < $1.time })
            }
        case .strength:
            NSCursor.resizeUpDown.set()
            let v = min(1, max(0.08, base[hit].velocity - dy / 60))
            shown = v
            onStep("\(Int(v * 10))") {}
            var h = base
            h[hit].velocity = v
            put(h)
        }
    }
    override func release(_ p: CGPoint, _ f: NSEvent.ModifierFlags) {
        if case .open = act {
            if s.rows.indices.contains(row), s.rows[row].kind == .none { app?.startRows(s.rows[row].track) } else { app?.showEditor() }
        } else if case .hit = act {
            haptic(.levelChange)
            var h = base
            h.remove(at: hit)
            put(h)
        } else if case .strength = act {
            hear(shown ?? 0.8)
        }
        act = .none
        shown = nil
    }
    override func erase(at p: CGPoint) {
        guard let i = rowAt(p.y), steps(i), let h = index(i, step(p.x, s.rows[i].rhythm)) else { return }
        row = i
        choose(i)
        var q = s.rows[i].rhythm.hits
        q.remove(at: h)
        haptic(.levelChange)
        put(q)
        needsDisplay = true
    }
    override func fill(_ m: NSMenu, at p: CGPoint) {
        guard let i = rowAt(p.y) else { return }
        choose(i)
        guard steps(i) else {
            m.add("Open \(s.rows[i].name)") { [weak self] in self?.app?.showEditor() }
            return
        }
        let r = s.rows[i].rhythm
        let k = step(p.x, r)
        func edit(_ t: String, check: Bool = false, to n: NSMenu? = nil, _ g: @escaping (inout [Hit]) -> Void) {
            (n ?? m).add(t, check: check) { [weak self] in
                guard let self else { return }
                self.serial += 1
                self.row = i
                var h = self.s.rows[i].rhythm.hits
                g(&h)
                self.put(h.sorted { $0.time < $1.time })
                self.needsDisplay = true
            }
        }
        if let h = index(i, k) {
            let o = r.hits[h]
            edit("Delete") { $0.remove(at: h) }
            m.line()
            m.sub("Velocity") { n in
                for (t, v) in [("Ghost", 0.3), ("Soft", 0.5), ("Normal", 0.8), ("Accent", 1.0)] {
                    edit(t, check: abs(o.velocity - v) < 0.05, to: n) { $0[h].velocity = v }
                }
            }
            m.sub("Roll") { n in
                for q in [1, 2, 3, 4, 6, 8] { edit(q == 1 ? "Off" : "×\(q)", check: o.roll == q, to: n) { $0[h].roll = q } }
            }
            m.sub("Probability") { n in
                for c in [1.0, 0.75, 0.5, 0.25] { edit("\(Int(c * 100))%", check: o.chance == c, to: n) { $0[h].chance = c } }
            }
        } else {
            edit("Add Hit") { $0.append(Hit(Double(k) * r.grid)) }
        }
        if s.length > s.bar + 0.01 {
            m.line()
            let b = Int(p.x / beatW / s.bar)
            m.add("Copy Bar \(b + 1) of \(s.rows[i].name) to Every Bar") { [weak self] in
                guard let self else { return }
                self.serial += 1
                self.row = i
                let L = self.s.bar
                let all = self.s.length
                let one = self.s.rows[i].rhythm.hits.filter { $0.time >= Double(b) * L - 0.001 && $0.time < Double(b + 1) * L - 0.001 }
                self.put(
                    (0..<Int((all / L).rounded(.up))).flatMap { n in
                        one.map {
                            var h = $0
                            h.time += Double(n - b) * L
                            return h
                        }
                    }.filter { $0.time < all - 0.01 })
            }
        }
    }
    override func draw(_ r: NSRect) {
        let ink = NSColor.labelColor
        let spot = held ? nil : pointer
        for (i, q) in s.rows.enumerated() where NSRect(x: r.minX, y: top(i), width: r.width, height: s.tall).intersects(r) {
            let tint = NSColor(Look.hue(q.hue))
            let dim: CGFloat = q.muted ? 0.35 : 1
            guard q.kind == .steps else {
                let f = NSRect(x: 0, y: top(i) + 2, width: length * beatW, height: s.tall - 4)
                let path = NSBezierPath(roundedRect: f, xRadius: 6, yRadius: 6)
                let over = spot.map { rowAt($0.y) == i } ?? false
                ink.withAlphaComponent(over ? 0.1 : 0.055).setFill()
                path.fill()
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                grid(r, from: f.minY, to: f.maxY)
                for m in q.minis {
                    tint.withAlphaComponent((m.y < 0 ? 0.35 : 0.9) * dim).setFill()
                    (m.y < 0
                        ? NSRect(x: m.x * beatW, y: f.minY + 5, width: m.w * beatW - 1, height: f.height - 10)
                        : NSRect(x: m.x * beatW, y: f.minY + 4 + m.y * (f.height - 11), width: max(2, m.w * beatW - 1), height: 3)).fill(
                            using: .sourceOver)
                }
                // What was sung, so you see where the words are and where it's quiet.
                for c in q.clips {
                    for x in c.heard {
                        guard let p = ClipCanvas.wave(x.take.file, app?.engine.store, { [weak self] in self?.needsDisplay = true }),
                            !p.isEmpty
                        else { continue }
                        let a = max(r.minX.rounded(.down), (c.start + x.start) * beatW)
                        let b = min(r.maxX, (c.start + x.end) * beatW)
                        let per = 60 / c.tempo * engineRate / 128
                        let g = 1 / max(0.02, p.max() ?? 1)
                        let tall = f.height - 12
                        guard b > a else { continue }
                        tint.withAlphaComponent(0.95 * dim).setFill()
                        for px in stride(from: a, to: b, by: 1) {
                            let k0 = Int(x.take.offset * engineRate / 128 + (Double(px / beatW) - c.start) * per)
                            let k1 = max(k0 + 1, k0 + Int(per / Double(beatW)))
                            guard k0 < p.count, k1 > 0 else { continue }
                            let m = CGFloat(min(1, (p[max(0, k0)..<min(p.count, max(1, k1))].max() ?? 0) * g))
                            let h = max(1, m * tall)
                            NSRect(x: px, y: f.midY - h / 2, width: 1, height: h).fill(using: .sourceOver)
                        }
                    }
                }
                if q.minis.isEmpty {
                    NSAttributedString(
                        string: q.kind == .audio ? "Nothing recorded yet" : q.kind == .none ? "Click for steps" : "Click to write notes",
                        attributes: [.font: NSFont.preferredFont(forTextStyle: .callout), .foregroundColor: NSColor.tertiaryLabelColor]
                    ).draw(at: NSPoint(x: visibleRect.minX + 12, y: f.midY - 8))
                }
                NSGraphicsContext.restoreGraphicsState()
                continue
            }
            let w = stepW(q.rhythm)
            let per = max(1, Int(((app?.song.pulse ?? 1) / q.rhythm.grid).rounded()))
            let inBar = max(1, Int((s.bar / q.rhythm.grid).rounded()))
            let over = spot.flatMap { p in rowAt(p.y) == i ? step(p.x, q.rhythm) : nil }
            for k in max(0, Int(r.minX / w))...min(q.rhythm.stepCount - 1, max(0, Int(r.maxX / w))) {
                let b = box(i, k)
                let rad = min(5, w * 0.2)
                (over == k ? tint.withAlphaComponent(0.25) : ink.withAlphaComponent((k % inBar / per) % 2 == 0 ? 0.13 : 0.065)).setFill()
                NSBezierPath(roundedRect: b, xRadius: rad, yRadius: rad).fill()
                if k > 0, k % inBar == 0 {
                    ink.withAlphaComponent(0.45).setFill()
                    NSRect(x: b.minX - 2.5, y: b.minY, width: 2, height: b.height).fill(using: .sourceOver)
                }
            }
            for h in q.rhythm.hits {
                let b = body(i, h)
                let rad = min(5, w * 0.2)
                tint.withAlphaComponent((h.chance < 1 ? 0.45 : 0.5 + 0.5 * h.velocity) * dim).setFill()
                NSBezierPath(roundedRect: b, xRadius: rad, yRadius: rad).fill()
                if h.roll > 1 {
                    let one = b.width / CGFloat(h.roll)
                    let line = min(1.5, max(0.5, one * 0.3))
                    NSColor.windowBackgroundColor.withAlphaComponent(0.85).setFill()
                    for k in 1..<h.roll {
                        NSRect(x: b.minX + one * CGFloat(k) - line / 2, y: b.minY, width: line, height: b.height).fill(using: .sourceOver)
                    }
                }
            }
            if let k = over, let h = index(i, k), w > 16 {
                let b = body(i, q.rhythm.hits[h])
                NSColor.white.withAlphaComponent(0.9).setFill()
                NSBezierPath(
                    roundedRect: NSRect(x: b.midX - min(9, b.width * 0.3), y: b.minY + 2.5, width: min(18, b.width * 0.6), height: 2.5),
                    xRadius: 1.2, yRadius: 1.2
                ).fill()
            }
            NSColor.systemRed.setFill()
            if q.track == s.liveTrack {
                for n in s.live where n.pitch == q.pitch {
                    NSBezierPath(
                        roundedRect: NSRect(
                            x: n.time.truncatingRemainder(dividingBy: s.length) * beatW - 2, y: top(i) + 3, width: 5, height: s.tall - 6),
                        xRadius: 2, yRadius: 2
                    ).fill()
                }
            }
        }
        if let v = shown, let p = pointer {
            bubble("Velocity \(Int((v * 127).rounded()))", at: CGPoint(x: from.x, y: min(p.y, top(row) + s.tall)))
        }
    }
    // A row can be taken to another pattern, or onto another drum.
    override func copyOut() -> Bool { app?.copyRow() ?? false }
    override func pasteIn() -> Bool { app?.pasteRow() ?? false }
    override func cutOut() -> Bool {
        guard app?.copyRow() == true else { return false }
        app?.clearRow()
        return true
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override var spots: [Spot] {
        s.rows.enumerated().flatMap { i, q -> [Spot] in
            guard q.kind == .steps else {
                return [
                    Spot(NSRect(x: 0, y: top(i), width: length * beatW, height: s.tall), "\(q.name), \(q.minis.count) notes") {
                        [weak self] in
                        self?.choose(i)
                        self?.app?.showEditor()
                    }
                ]
            }
            return (0..<q.rhythm.stepCount).map { k in
                let h = index(i, k)
                return Spot(
                    box(i, k),
                    "\(q.name), bar \(Int(Double(k) * q.rhythm.grid / s.bar) + 1), step \(k % max(1, Int((s.bar / q.rhythm.grid).rounded())) + 1), \(h.map { "on, \(Int(q.rhythm.hits[$0].velocity * 100)) percent" } ?? "off")",
                    h != nil
                ) { [weak self] in
                    guard let self, self.s.rows.indices.contains(i) else { return }
                    self.serial += 1
                    self.row = i
                    self.choose(i)
                    var a = self.s.rows[i].rhythm.hits
                    if let h = self.index(i, k) {
                        a.remove(at: h)
                    } else {
                        a.append(Hit(Double(k) * q.rhythm.grid))
                        self.hear(0.85)
                    }
                    self.put(a.sorted { $0.time < $1.time })
                    self.needsDisplay = true
                }
            }
        }
    }
    override func accessibilityLabel() -> String? {
        "Steps, \(s.rows.map { "\($0.name) \($0.kind == .steps ? $0.rhythm.pattern : "\($0.minis.count) notes")" }.joined(separator: ", "))"
    }
}
