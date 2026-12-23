import SwiftUI
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine

/// Every track against every block. Click a cell to silence or bring back a part there.
struct ArrangeView: View {
    @Environment(AppModel.self) private var app
    @State private var zoom = 1.0
    var body: some View {
        let song = app.song, tracks = song.tracks.filter { $0.kind != .master && $0.kind != .bus }, blocks = song.arrangement.compactMap { u in song.effective(u).map { (u, $0) } }
        VStack(spacing: 0) {
            HStack(spacing: 10) { Text("\(blocks.count) block\(blocks.count == 1 ? "" : "s"), \(time(song))").label(); Text("Click a cell to silence that part in that block. Double-click to open it.").label(); Spacer(); Text("Zoom").label(); Slider(value: $zoom, in: 0.5...4).frame(width: 130).accessibilityLabel("Zoom") }.padding(.horizontal, 14).frame(height: 38)
            GeometryReader { g in
                let unit = max(4, (g.size.width - 200) / max(1, song.totalBeats)) * zoom
                ScrollView([.vertical, .horizontal]) {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 2) { Color.clear.frame(width: 180, height: 1); ForEach(blocks, id: \.0.id) { u, s in
                                VStack(alignment: .leading, spacing: 2) { Text(s.name).font(.system(size: 12, weight: .semibold)).lineLimit(1); HStack(spacing: 0) { ForEach(s.chords, id: \.beat) { c in Text(c.chord.symbol(flats: song.key.prefersFlats)).font(.system(size: 9.5)).lineLimit(1).opacity(0.75).frame(maxWidth: .infinity, alignment: .leading) } } }
                                    .padding(.horizontal, 7).frame(width: song.length(of: s) * unit - 2, height: 40, alignment: .leading).background(Look.hue(s.color).opacity(app.useID == u.id ? 0.6 : 0.28), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()).onTapGesture { app.select(use: u.id); if !app.loopSection { app.seek(song.startBeat(of: u.id) ?? 0) } } } }
                            ForEach(tracks) { t in HStack(spacing: 2) {
                                Button { app.trackID = t.id } label: { HStack(spacing: 7) { RoundedRectangle(cornerRadius: 2).fill(Look.hue(t.color)).frame(width: 4, height: 26); Text(t.name).font(.system(size: 12, weight: .medium)).lineLimit(1); Spacer() }.padding(.leading, 12).frame(width: 180, height: 40).background(app.trackID == t.id ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()) }.buttonStyle(Plain())
                                ForEach(blocks, id: \.0.id) { u, s in cell(t, u, s, unit) }
                            } }
                        }
                        TimelineView(.animation(paused: !app.playing)) { _ in
                            let b = app.loopSection ? (app.useID.flatMap { song.startBeat(of: $0) } ?? 0) + max(0, app.engine.beat()) : max(0, app.engine.beat())
                            Rectangle().fill(Look.now).frame(width: 1.5).offset(x: 182 + b * unit)
                        }.allowsHitTesting(false)
                    }.padding(.bottom, 20)
                }.defaultScrollAnchor(.topLeading, for: .alignment)
            }
        }
    }
    private func cell(_ t: Track, _ u: SectionUse, _ s: SongSection, _ unit: CGFloat) -> some View {
        let p = s.parts[t.id], off = p?.muted == true, own = u.variation.parts[t.id] != nil
        return ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 6).fill(p == nil || p!.isEmpty ? Look.panel.opacity(0.4) : off ? Look.panel : Look.hue(t.color).opacity(0.17))
            if let p, !p.isEmpty { PartPreview(part: p, track: t, context: SectionContext(song: app.song, section: s, transpose: u.variation.transpose), song: app.song, tint: Look.hue(t.color), dim: off || t.mute) }
            if own, !off { Circle().fill(Look.text).frame(width: 5, height: 5).padding(5).help("Different from the section") }
        }.frame(width: app.song.length(of: s) * unit - 2, height: 40).contentShape(Rectangle())
            .onTapGesture(count: 2) { app.select(use: u.id); app.trackID = t.id; app.screen = .write }.onTapGesture { if let p, !p.isEmpty { app.toggle(t.id, in: u.id) } }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(t.name) in \(s.name)").accessibilityValue(p == nil ? "Empty" : off ? "Silent" : "Playing").accessibilityAddTraits(.isButton).accessibilityAction { app.toggle(t.id, in: u.id) }
            .contextMenu { Button("Open") { app.select(use: u.id); app.trackID = t.id; app.screen = .write }; Button(off ? "Bring back" : "Silence here") { app.toggle(t.id, in: u.id) }; if own { Button("Match the section again") { app.select(use: u.id); app.resetUse(t.id) } } }
    }
    private func time(_ s: Song) -> String { let t = Int(s.arrangement.reduce(0.0) { a, u in guard let x = s.effective(u) else { return a }; return a + s.length(of: x) * 60 / (x.tempo ?? s.tempo) }); return "\(t / 60):" + String(format: "%02d", t % 60) }
}

struct MixView: View {
    @Environment(AppModel.self) private var app
    @State private var moves = false
    var body: some View {
        VStack(spacing: 0) {
            ScrollView([.horizontal, .vertical]) { HStack(alignment: .top, spacing: 4) { ForEach(app.song.tracks.filter { $0.kind != .master }) { ChannelStrip(track: $0) }; if let m = app.song.master { ChannelStrip(track: m) }; Button { app.addTrack(.bus) } label: { Label("Bus", systemImage: "plus") }.buttonStyle(Soft()).padding(.top, 8) }.padding(12) }.defaultScrollAnchor(.topLeading, for: .alignment).frame(maxHeight: .infinity)
            if let t = app.track { VStack(alignment: .leading, spacing: 8) { HStack { RoundedRectangle(cornerRadius: 2).fill(Look.hue(t.color)).frame(width: 4, height: 18); Text(t.name).heading(); Picks(items: [(false, "Effects"), (true, "Automation")], value: moves, tint: t.kind == .master ? Look.now : Look.hue(t.color)) { moves = $0 }; if moves { Text("in \(app.section?.name ?? "this section")").label() } else if t.kind == .master { Text("The last stop before your speakers. The limiter sets how loud the song is.").label() } }.padding(.horizontal, 14).padding(.top, 10); if moves { AutomationEditor(track: t).id(t.id) } else { EffectsEditor(track: t) } }.frame(height: 250).background(Look.panel.opacity(0.75)).overlay(alignment: .top) { Look.line.frame(height: 1) } }
        }
    }
}
struct ChannelStrip: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let on = app.trackID == track.id, tint = track.kind == .master ? Look.now : Look.hue(track.color)
        VStack(spacing: 8) {
            VStack(spacing: 3) { ForEach(track.effects) { e in Button { app.editTrack(track.id) { t in if let i = t.effects.firstIndex(where: { $0.id == e.id }) { t.effects[i].bypass.toggle() } } } label: { Text(EffectKind.find(e.type)?.name ?? "").font(.system(size: 10.5, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity).frame(height: 18).background(e.bypass ? Look.well : Look.raised, in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(e.bypass ? Look.faint : Look.text) }.buttonStyle(Plain()).help(e.bypass ? "Turn on" : "Turn off") } }.frame(minHeight: 62, alignment: .top)
            if track.kind != .master { HStack(spacing: 2) { ForEach(app.song.buses.filter { $0.id != track.id }.prefix(2)) { b in let db = track.sends[b.id] ?? -60; Knob(name: b.name, value: (db + 60) / 66, reset: 0, text: db <= -59 ? "Off" : String(format: "%.0f", db), tint: Look.hue(b.color), size: 28) { n in app.editTrack(track.id, "send" + b.id) { $0.sends[b.id] = n < 0.01 ? nil : n * 66 - 60 } }.frame(width: 46) } }.frame(height: 46) } else { Loud().frame(height: 46) }
            Knob(name: "Pan", value: (track.pan + 1) / 2, reset: 0.5, text: abs(track.pan) < 0.02 ? "Centre" : "\(Int(abs(track.pan) * 100))\(track.pan < 0 ? "L" : "R")", tint: tint, size: 30, bipolar: true) { v in app.editTrack(track.id, "pan") { $0.pan = abs(v - 0.5) < 0.02 ? 0 : v * 2 - 1 } }
            HStack(spacing: 6) { Fader(db: track.volume, tint: tint) { v in app.editTrack(track.id, "vol") { $0.volume = v } }; Meter(strip: app.engine.currentPlan()?.strip(track.id)).frame(width: 13) }.frame(height: 138)
            Text(track.volume <= -59.5 ? "−∞" : String(format: "%+.1f", track.volume)).readout()
            if track.kind != .master { HStack(spacing: 3) { Button("M") { app.editTrack(track.id) { $0.mute.toggle() } }.buttonStyle(Soft(on: track.mute, tint: Look.hues[4], compact: true)).accessibilityLabel("Mute \(track.name)"); Button("S") { app.editTrack(track.id) { $0.solo.toggle() } }.buttonStyle(Soft(on: track.solo, tint: Look.hues[5], compact: true)).accessibilityLabel("Solo \(track.name)") } } else { Color.clear.frame(height: 22) }
            Text(track.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 4).background(tint.opacity(on ? 0.9 : 0.25), in: RoundedRectangle(cornerRadius: 5)).foregroundStyle(on ? Color.black.opacity(0.85) : Look.text)
            if track.kind != .master, app.song.buses.count > 0 { Menu(track.output.flatMap { app.song.track($0)?.name } ?? "Master") { Button("Master") { app.editTrack(track.id) { $0.output = nil } }; ForEach(app.song.buses.filter { $0.id != track.id }) { b in Button(b.name) { app.editTrack(track.id) { $0.output = b.id } } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).font(.system(size: 10)).frame(width: 96).help("Where this goes") }
        }.padding(8).frame(width: 112).background(on ? Look.raised.opacity(0.55) : Look.panel, in: RoundedRectangle(cornerRadius: Look.radius)).contentShape(Rectangle()).onTapGesture { app.trackID = track.id }
            .contextMenu { Button("Duplicate") { app.duplicateTrack(track.id) }; if track.kind != .master { Button("Delete") { app.deleteTrack(track.id) } } }
    }
}
struct Fader: View {
    var db: Double, tint: Color, set: (Double) -> Void
    @State private var from: Double?
    /// More travel around unity, where it matters.
    static func pos(_ d: Double) -> Double { pow(max(0, (d + 60) / 72), 1.9) }
    static func db(_ p: Double) -> Double { pow(min(1, max(0, p)), 1 / 1.9) * 72 - 60 }
    var body: some View {
        GeometryReader { g in
            let H = g.size.height - 22, y = (1 - Fader.pos(db)) * H
            ZStack(alignment: .top) {
                Capsule().fill(Look.well).frame(width: 5).padding(.vertical, 11)
                Rectangle().fill(Color.white.opacity(0.3)).frame(width: 18, height: 1).offset(y: (1 - Fader.pos(0)) * H + 11)
                RoundedRectangle(cornerRadius: 4).fill(Look.text).overlay { Rectangle().fill(tint).frame(height: 2.5) }.frame(width: 30, height: 22).offset(y: y)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { d in if from == nil { from = Fader.pos(db) }; set(Fader.db(from! - d.translation.height / H * (NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1))) }.onEnded { _ in from = nil }).simultaneousGesture(TapGesture(count: 2).onEnded { set(0) })
        }.accessibilityElement().accessibilityLabel("Volume").accessibilityValue(String(format: "%.1f decibels", db)).accessibilityAdjustableAction { set(min(12, max(-60, db + ($0 == .increment ? 1 : -1)))) }
    }
}
/// Measures the loudness of the open section with the export's own meter.
struct Loud: View {
    @Environment(AppModel.self) private var app
    @State private var value: Double?
    @State private var busy = false
    var body: some View {
        Button { busy = true; let s = app.song, st = app.engine.store, sc = PlayScope.section(app.sectionID ?? "", use: app.useID); Task { let v = await Task.detached { Exporter.measure(Exporter.render(s, store: st, scope: sc, tail: 0)).integrated }.value; value = v; busy = false } } label: { VStack(spacing: 1) { Text(busy ? "…" : value.map { String(format: "%.1f", $0) } ?? "LUFS").font(.system(size: 13, weight: .semibold).monospacedDigit()); Text(value == nil ? "Measure" : "LUFS").font(.system(size: 9.5)).foregroundStyle(Look.dim) } }.buttonStyle(Soft()).help("Measure how loud this section is. Streaming services play at about −14.")
    }
}

struct VersionsView: View {
    @Environment(AppModel.self) private var app
    @State private var name = ""
    @State private var alt = ""
    var body: some View {
        let h = app.history, clean = h.isClean(app.song), head = h.headCommit?.id, near = head.map { h.ancestors(of: $0) } ?? []
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Save where you are").heading()
                    TextField(clean ? "No changes since the last version" : app.defaultVersionName(), text: $name).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 9).frame(height: 30).well().onSubmit(save)
                    Button("Save version") { save() }.buttonStyle(Soft(on: !clean)).disabled(clean)
                }.card()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Alternates").heading(); Text("Try something bold without losing what you have.").font(.system(size: 12)).foregroundStyle(Look.dim)
                    ForEach(h.branches.keys.sorted { $0 == "main" || ($1 != "main" && $0 < $1) }, id: \.self) { b in
                        Button { if b != h.head { app.switchTo(branch: b) } } label: { HStack { Image(systemName: b == h.head ? "largecircle.fill.circle" : "circle").foregroundStyle(b == h.head ? Look.now : Look.faint); Text(b == "main" ? "Main version" : b).font(.system(size: 13, weight: .medium)); Spacer(); if b != h.head, let c = h.branches[b].flatMap({ h.commits[$0] }) { Button("Compare") { app.startCompare(c) }.buttonStyle(Soft(compact: true)) } }.frame(height: 26).contentShape(Rectangle()) }.buttonStyle(Plain()).contextMenu { if b != h.head { Button("Delete this alternate") { _ = app.history.deleteBranch(b); app.saveNow() } } }
                    }
                    HStack { TextField("Name a new alternate", text: $alt).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 9).frame(height: 28).well().onSubmit(branch); Button("Start") { branch() }.buttonStyle(Soft()).disabled(alt.trimmingCharacters(in: .whitespaces).isEmpty) }
                }.card()
            }.frame(width: 320)
            VStack(alignment: .leading, spacing: 8) {
                Text("History").heading()
                ScrollView { LazyVStack(spacing: 3) { ForEach(h.log) { c in
                    let on = app.compare?.id == c.id
                    HStack(spacing: 10) {
                        Circle().fill(c.id == head ? Look.now : near.contains(c.id) ? Look.dim : Look.faint.opacity(0.5)).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) { Text(c.message).font(.system(size: 13, weight: .medium)).lineLimit(1); Text(c.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 11)).foregroundStyle(Look.dim) }
                        Spacer(); ForEach(h.branchNames(at: c.id), id: \.self) { b in Text(b == "main" ? "Main" : b).font(.system(size: 10.5, weight: .medium)).padding(.horizontal, 7).padding(.vertical, 2).background(Look.raised, in: Capsule()) }
                        Button(on ? "Comparing" : "Compare") { on ? app.endCompare() : app.startCompare(c) }.buttonStyle(Soft(on: on, compact: true))
                    }.padding(.horizontal, 10).frame(height: 42).background(on ? Look.raised : Look.panel, in: RoundedRectangle(cornerRadius: 7))
                } } }
            }.frame(maxWidth: .infinity)
            if let o = app.compare {
                let ch = SongDiff.changes(from: app.song, to: o.song)
                VStack(alignment: .leading, spacing: 8) {
                    Text("What's different there").heading(); if ch.isEmpty { Text("Nothing. The two are identical.").label() }
                    ScrollView { VStack(spacing: 3) { ForEach(ch) { c in HStack { VStack(alignment: .leading, spacing: 1) { Text(c.what).font(.system(size: 12.5, weight: .medium)).lineLimit(1); Text(c.kind == .added ? "Only there\(c.detail.isEmpty ? "" : ", " + c.detail)" : c.kind == .removed ? "Not there" : c.detail).font(.system(size: 11)).foregroundStyle(Look.dim).lineLimit(2) }; Spacer(); Button("Bring over") { app.bring(c) }.buttonStyle(Soft(compact: true)).help(c.track != nil ? "Take this track from that version" : "Take this from that version") }.padding(.horizontal, 10).padding(.vertical, 6).background(Look.panel, in: RoundedRectangle(cornerRadius: 7)) } } }
                }.frame(width: 320)
            }
        }.padding(14)
    }
    private func save() { app.saveVersion(name); name = "" }
    private func branch() { let n = alt.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }; app.branch(n); alt = "" }
}

struct StartView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let recent = app.recents()
        ZStack {
            Look.desk.ignoresSafeArea()
            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Composr").font(.system(size: 34, weight: .semibold)); Text("Notes first, then rhythm, then feel.").font(.system(size: 14)).foregroundStyle(Look.dim)
                    if !recent.isEmpty { Text("Your songs").heading().padding(.top, 10); ScrollView { VStack(spacing: 3) { ForEach(recent, id: \.self) { u in Button { app.open(u) } label: { HStack { Text(u.deletingPathExtension().lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1); Spacer() }.padding(.horizontal, 12).frame(height: 34).background(Look.panel, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle()) }.buttonStyle(Plain()).contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } } } } } }
                    Spacer(); HStack { Button("Open…") { app.openPanel() }.buttonStyle(Soft()); if app.isOpen { Button("Back to \(app.song.name)") { app.showStart = false }.buttonStyle(Soft()) } }
                }.frame(width: 260)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Start something new").heading(); Text("Each one is a real, editable song: change any part or replace it all.").font(.system(size: 12)).foregroundStyle(Look.dim)
                    ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), spacing: 10)], spacing: 10) { ForEach(Array(Starter.all.enumerated()), id: \.1.id) { i, s in
                        Button { app.create(s) } label: { VStack(alignment: .leading, spacing: 4) { Text(s.name == "Empty" ? "Empty song" : s.name).font(.system(size: 15, weight: .semibold)); Text(s.name == "Empty" ? "A blank section and a mixer" : "\(Int(s.tempo)) bpm, \(s.key)").font(.system(size: 11.5)).opacity(0.7); Spacer(minLength: 0); Text(s.name == "Empty" ? " " : s.chords).font(.system(size: 11)).opacity(0.7).lineLimit(1) }.padding(12).frame(maxWidth: .infinity, alignment: .leading).frame(height: 88).foregroundStyle(Look.text).background(s.name == "Empty" ? Look.raised : Look.hue(i).opacity(0.24), in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle()) }.buttonStyle(Plain())
                    } } }
                }
            }.padding(.horizontal, 48).padding(.top, 64).padding(.bottom, 32)
        }
    }
}

/// Type to find any command, sound, rhythm, feel or section, or set the tempo, key or chords directly.
struct Palette: View {
    @Environment(AppModel.self) private var app
    @State private var q = ""
    @State private var at = 0
    @FocusState private var focus: Bool
    var body: some View {
        let list = results()
        ZStack(alignment: .top) {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { app.palette = false }
            VStack(spacing: 0) {
                TextField("Find anything, or type tempo 96, key F minor, Am | F | C | G", text: $q).textFieldStyle(.plain).font(.system(size: 16)).padding(.horizontal, 16).frame(height: 50).focused($focus)
                    .onSubmit { run(list) }.onChange(of: q) { at = 0 }.onKeyPress(.downArrow) { at = min(at + 1, list.count - 1); return .handled }.onKeyPress(.upArrow) { at = max(at - 1, 0); return .handled }.onExitCommand { app.palette = false }
                Look.line.frame(height: 1)
                ScrollViewReader { sv in ScrollView { LazyVStack(spacing: 1) { ForEach(Array(list.enumerated()), id: \.0) { i, a in
                    Button { at = i; run(list) } label: { HStack(spacing: 10) { Image(systemName: a.icon).frame(width: 18).foregroundStyle(i == at ? Color.black.opacity(0.7) : Look.dim); Text(a.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1); Spacer(); Text(a.group).font(.system(size: 11)).opacity(0.6); if !a.keys.isEmpty { Text(a.keys).font(.system(size: 11, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 4)) } }.padding(.horizontal, 12).frame(height: 32).foregroundStyle(i == at ? Color.black.opacity(0.85) : Look.text).background(i == at ? Look.now : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()) }.buttonStyle(Plain()).id(i)
                } }.padding(6) }.frame(maxHeight: 380).onChange(of: at) { sv.scrollTo(at) } }
            }.frame(width: 620).background(Look.panel, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line)).shadow(color: .black.opacity(0.5), radius: 30, y: 12).padding(.top, 110)
        }.onAppear { focus = true }.onDisappear { Keys.letGo() }
    }
    private func run(_ l: [Action]) { guard l.indices.contains(at) else { return }; app.palette = false; l[at].run(app) }
    private func results() -> [Action] {
        let t = q.trimmingCharacters(in: .whitespaces), low = t.lowercased()
        if t.isEmpty { return Action.all(app) }
        var o: [Action] = []
        let words = low.split(separator: " ").map(String.init)
        if words[0] == "tempo" || words[0] == "bpm", words.count > 1, let v = Double(words[1]), (20...300).contains(v) { o.append(Action(title: "Set the tempo to \(words[1])", group: "Song", icon: "metronome") { $0.edit { $0.tempo = v } }) } else if words.count == 1, let v = Double(low), (40...300).contains(v) { o.append(Action(title: "Set the tempo to \(low)", group: "Song", icon: "metronome") { $0.edit { $0.tempo = v } }) }
        if words[0] == "key", let k = Key.parse(String(t.dropFirst(3))) { o.append(Action(title: "Set the key to \(k.name)", group: "Song", icon: "music.note") { $0.edit { $0.key = k } }) }
        if t.contains("|") || t.split(separator: " ").count > 1, let c = Progression.parse(t, barLength: app.song.barLength), !c.isEmpty { o.append(Action(title: "Use the chords \(t)", group: "Chords", icon: "pianokeys") { $0.setChords(c) }) }
        var all = Action.all(app)
        all += app.song.tracks.map { t in Action(title: t.name, group: "Go to track", icon: "slider.vertical.3") { $0.trackID = t.id } }
        all += app.song.arrangement.compactMap { u in app.song.effective(u).map { s in Action(title: s.name, group: "Go to block", icon: "rectangle") { $0.select(use: u.id); $0.screen = .write } } }
        all += Library.presets.map { p in Action(title: p.name, group: p.category, icon: p.isDrums ? "circle.grid.2x2" : "pianokeys") { $0.choose(p) } }
        all += RhythmLibrary.all.map { r in Action(title: r.name, group: "\(r.category) rhythm", icon: "square.grid.4x3.fill") { $0.use(rhythm: r.make()) } }
        all += app.song.feels.map { f in Action(title: f.name, group: "Feel", icon: "waveform.path") { $0.editPart { p, _ in p.feel = f.id } } }
        all += EffectKind.all.map { k in Action(title: "Add \(k.name)", group: "Effect", icon: "wand.and.rays") { a in a.editTrack { $0.effects.append(EffectSlot(k.id)) }; a.screen = .write; a.tab = .effects } }
        all += ProgressionLibrary.all.map { p in Action(title: p.name, group: "Progression", icon: "text.badge.plus") { a in a.setChords(ProgressionLibrary.chords(p, in: a.song.key, barLength: a.song.barLength).filter { $0.beat < a.sectionLength }) } }
        func score(_ a: Action) -> Int? {
            let n = a.title.lowercased(), g = a.group.lowercased(); guard words.allSatisfy({ n.contains($0) || g.contains($0) }) else { return nil }
            return n == low ? 0 : n.hasPrefix(low) ? 1 : n.split(separator: " ").contains { $0.hasPrefix(words[0]) } ? 2 : n.contains(low) ? 3 : 4
        }
        return o + all.enumerated().compactMap { i, a in score(a).map { ($0, i, a) } }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.prefix(60).map(\.2)
    }
}

struct ExportView: View {
    @Environment(AppModel.self) private var app
    enum What: Hashable { case song, section, stems, midi }
    @State private var what = What.song
    @State private var o = ExportOptions()
    @State private var loud = Loudest.streaming
    @State private var progress = 0.0
    @State private var busy = false
    @State private var done: (String, URL)?
    @State private var failed: String?
    @State private var cancel = Flag()
    enum Loudest: String, CaseIterable { case asMixed = "As mixed", streaming = "Streaming, −14 LUFS", loud = "Loud, −9 LUFS", quiet = "Quiet, −18 LUFS"; var target: Double? { switch self { case .asMixed: nil; case .streaming: -14; case .loud: -9; case .quiet: -18 } } }
    final class Flag: @unchecked Sendable { var on = false }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export \(app.song.name)").font(.system(size: 17, weight: .semibold))
            Picks(items: [(.song, "Song"), (.section, "This section"), (.stems, "Separate tracks"), (.midi, "MIDI")], value: what) { what = $0; done = nil }
            if what != .midi {
                Picker("Format", selection: $o.format) { ForEach(AudioFiles.Format.allCases, id: \.self) { Text($0.title).tag($0) } }
                if what != .stems { Picker("Loudness", selection: $loud) { ForEach(Loudest.allCases, id: \.self) { Text($0.rawValue).tag($0) } } } else { Text("One file per track, all starting together, before the master effects.").label() }
            } else { Text("Every part exactly as it plays, one MIDI track each, with tempo and section markers.").label() }
            if busy { ProgressView(value: progress).tint(Look.now) }
            if let d = done { HStack { Text(d.0).font(.system(size: 12.5)); Spacer(); Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.1]) }.buttonStyle(Soft()) } }
            if let f = failed { Text(f).font(.system(size: 12.5)).foregroundStyle(Look.rec) }
            HStack { Spacer(); Button(busy ? "Cancel" : "Close") { if busy { cancel.on = true } else { app.exporting = false } }.buttonStyle(Soft()).keyboardShortcut(.cancelAction); Button("Export") { go() }.buttonStyle(Soft(on: true)).disabled(busy).keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width: 470).background(Look.panel).font(.system(size: 13))
    }
    private func go() {
        failed = nil; done = nil
        let p = NSSavePanel(); p.canCreateDirectories = true; let base = what == .section ? "\(app.song.name) \(app.section?.name ?? "")" : app.song.name
        p.nameFieldStringValue = what == .midi ? base + ".mid" : what == .stems ? base + " tracks" : base + "." + o.format.ext
        guard p.runModal() == .OK, let u = p.url else { return }
        let song = app.song, st = app.engine.store, w = what, flag = Flag(); cancel = flag; var x = o; x.loudness = loud.target; x.scope = w == .section ? .section(app.sectionID ?? "", use: app.useID) : .song
        busy = true; progress = 0
        let tick: @Sendable (Double) -> Bool = { v in Task { @MainActor in progress = v }; return !flag.on }
        Task {
            let r: Result<(String, URL), Error> = await Task.detached { [x] in Result {
                switch w {
                case .midi: try MIDIFile.data(song).write(to: u); return ("Saved.", u)
                case .stems: let f = try Exporter.stems(song, store: st, to: u, x, progress: tick); return ("Saved \(f.count) tracks.", u)
                default: let m = try Exporter.export(song, store: st, to: u, x, progress: tick); return (String(format: "Saved. %.1f LUFS, peak %.1f dB.", m.integrated, m.peak), u)
                }
            } }.value
            busy = false
            if flag.on { if w != .stems { try? FileManager.default.removeItem(at: u) }; return }
            switch r { case .success(let d): done = d; case .failure(let e): failed = "Export failed: \(e.localizedDescription)" }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var devices: [AudioDevice] = []
    @State private var result = ""
    var body: some View {
        Form {
            SwiftUI.Section("Audio") {
                Picker("Output", selection: bind(\.output)) { Text("Follow the system").tag(String?.none); ForEach(devices.filter { $0.outputs > 0 }) { Text($0.name).tag(String?.some($0.uid)) } }
                Picker("Input", selection: bind(\.input)) { Text("Follow the system").tag(String?.none); ForEach(devices.filter { $0.inputs > 0 }) { Text("\($0.name) (\($0.inputs) channel\($0.inputs == 1 ? "" : "s"))").tag(String?.some($0.uid)) } }
                Picker("Response", selection: bind(\.buffer)) { ForEach([32, 64, 128, 256, 512, 1024], id: \.self) { n in Text(String(format: "%d samples, %.1f ms", n, Double(n) / 48)).tag(n) } }
                Text("Smaller feels more immediate when you play. Go larger if you hear crackles.").font(.caption).foregroundStyle(.secondary)
                LabeledContent("Processor load") { TimelineView(.periodic(from: .now, by: 0.5)) { _ in Text(String(format: "%.0f%%", app.engine.renderer.load.value * 100)).monospacedDigit() } }
            }
            SwiftUI.Section("Recording") {
                HStack { Text("Timing correction"); Slider(value: Binding(get: { app.trim }, set: { app.setTrim($0.rounded()) }), in: -100...100); Text(String(format: "%.1f ms", app.trim)).monospacedDigit().frame(width: 62) }
                HStack { Button(app.measuring ? "Listening…" : "Measure delay") { Task { result = await app.measureDelay().map { String(format: "Set to %.1f ms.", $0) } ?? "Couldn't hear the clicks clearly. Turn up the speakers and try again somewhere quiet." } }.disabled(app.measuring || app.recording != nil); Text(result).font(.caption).foregroundStyle(.secondary) }
                Text("Measuring plays a few clicks through your speakers and listens for them. Do it once for each microphone or interface, without headphones.").font(.caption).foregroundStyle(.secondary)
                Button("Test the input level") { AudioEngine.requestMicrophone { ok in Task { @MainActor in if ok { app.engine.openInput() } else { app.notice = "Microphone access is off. Turn it on in System Settings." } } } }
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in ProgressView(value: Double(min(1, app.engine.inputReady ? app.engine.inputLevel : 0))) }
            }
            SwiftUI.Section("MIDI") {
                if app.midiDevices.isEmpty { Text("No controllers connected. Plug one in and it works straight away.").foregroundStyle(.secondary) } else { ForEach(app.midiDevices, id: \.self) { Label($0, systemImage: "pianokeys") } }
                if !app.controllers.isEmpty { ForEach(app.controllers.sorted { $0.key < $1.key }, id: \.key) { c in LabeledContent("Knob or button \(c.key)", value: c.value.hasPrefix("macro.") ? "Control \((Int(c.value.dropFirst(6)) ?? 0) + 1)" : c.value.capitalized) }; Button("Forget these") { app.controllers = [:]; UserDefaults.standard.removeObject(forKey: "controllers") } }
                Button("Use a pad or button for Play…") { app.learn = "play" }; Button("Use a pad or button for Record…") { app.learn = "record" }
            }
        }.formStyle(.grouped).frame(width: 520, height: 620).onAppear { devices = Devices.all(); app.engine.onDevicesChanged = { Task { @MainActor in devices = Devices.all() } } }
    }
    private func bind<T>(_ k: WritableKeyPath<AudioSettings, T>) -> Binding<T> { Binding(get: { app.audio[keyPath: k] }, set: { var a = app.audio; a[keyPath: k] = $0; save(a) }) }
    private func save(_ a: AudioSettings) { let reopen = a.output != app.audio.output || a.input != app.audio.input || a.buffer != app.audio.buffer; app.audio = a; UserDefaults.standard.set(try? JSONEncoder().encode(a), forKey: "audio"); if reopen { app.engine.apply(a) } }
}
