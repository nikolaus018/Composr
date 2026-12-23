import SwiftUI
import ComposrCore
import ComposrEngine

private let headerWidth: CGFloat = 214

struct WriteView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("editorHeight") private var editorHeight = 372.0
    @State private var start: Double?
    var body: some View {
        VStack(spacing: 0) {
            SectionBar()
            GeometryReader { g in
                let e = min(max(250, editorHeight), max(250, g.size.height - 150))
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { Text("Chords").label().padding(.leading, 14).frame(width: headerWidth, alignment: .leading); ChordRow() }.frame(height: 40).padding(.trailing, 12)
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(app.song.tracks.filter { $0.kind != .master && $0.kind != .bus }) { TrackRow(track: $0) }
                                HStack(spacing: 6) { Menu { Button("Instrument") { app.addTrack(.instrument) }; Button("Drums") { app.addTrack(.drums) }; Button("Audio (voice or instrument)") { app.addTrack(.audio) }; Divider(); Button("Import audio…") { app.importPanel() }; Button("Instrument from an audio file…") { app.importPanel(asSampler: true) } } label: { Label("Add track", systemImage: "plus") }.menuStyle(.button).buttonStyle(Soft()).menuIndicator(.hidden).fixedSize(); Spacer() }.padding(.leading, 12).padding(.vertical, 6)
                            }.padding(.trailing, 12)
                        }.overlay(alignment: .topLeading) { GeometryReader { q in SectionPlayhead(width: q.size.width - headerWidth - 12, height: q.size.height).offset(x: headerWidth) }.allowsHitTesting(false) }
                    }.frame(height: g.size.height - e)
                    Editor().frame(height: e).overlay(alignment: .top) {
                        Color.clear.frame(height: 8).contentShape(Rectangle()).onHover { $0 ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
                            .gesture(DragGesture(coordinateSpace: .global).onChanged { d in if start == nil { start = e }; editorHeight = start! - d.translation.height }.onEnded { _ in start = nil }).offset(y: -4)
                    }
                }
            }
        }
    }
}

struct SectionBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let s = app.section {
            HStack(spacing: 10) {
                Circle().fill(Look.hue(s.color)).frame(width: 9, height: 9)
                Field(value: s.name, width: 130) { t in guard !t.isEmpty else { return false }; if app.editsHere { app.edit { d in if let i = d.arrangement.firstIndex(where: { $0.id == app.useID }) { d.arrangement[i].variation.name = t } } } else { app.editSection { $0.name = t } }; return true }.accessibilityLabel("Section name")
                Stepper(value: Binding(get: { s.bars }, set: { v in app.editSection("bars") { $0.bars = min(64, max(1, v)) } }), in: 1...64) { Text("\(s.bars) bar\(s.bars == 1 ? "" : "s")").readout() }.fixedSize()
                Menu(s.tempo.map { String(format: "%.0f bpm here", $0) } ?? "Song tempo") {
                    Button("Song tempo") { setTempo(nil) }
                    ForEach([-20, -10, -5, 5, 10, 20], id: \.self) { d in Button(String(format: "%+d bpm (%.0f)", d, app.song.tempo + Double(d))) { setTempo(app.song.tempo + Double(d)) } }
                    Button("Half time (\(Int(app.song.tempo / 2)))") { setTempo(app.song.tempo / 2) }; Button("Double time (\(Int(app.song.tempo * 2)))") { setTempo(min(300, app.song.tempo * 2)) }
                }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize()
                Spacer()
                if app.useCount > 1 || app.onlyHere {
                    Text("Changes apply to").label()
                    Picks(items: [(false, "All \(app.useCount) uses"), (true, "Only this block")], value: app.onlyHere, tint: Look.hue(s.color)) { app.onlyHere = $0 }
                }
            }.padding(.horizontal, 14).frame(height: 38)
        }
    }
    private func setTempo(_ t: Double?) { if app.editsHere { app.edit { d in if let i = d.arrangement.firstIndex(where: { $0.id == app.useID }) { d.arrangement[i].variation.tempo = t } } } else { app.editSection { $0.tempo = t } } }
}

struct SectionPlayhead: View {
    @Environment(AppModel.self) private var app
    var width: CGFloat, height: CGFloat
    var body: some View {
        if app.playing {
            TimelineView(.animation) { _ in
                if let b = local(app) { Rectangle().fill(Look.now).frame(width: 1.5, height: height).offset(x: max(0, b / max(0.1, app.sectionLength) * width)) }
            }
        }
    }
}
/// Beat inside the open section, or nil while the song is elsewhere.
@MainActor func local(_ app: AppModel) -> Double? {
    let b = app.engine.beat()
    if app.loopSection { return b < 0 ? nil : b }
    guard let u = app.useID, let s = app.song.startBeat(of: u), b >= s, b < s + app.sectionLength else { return nil }
    return b - s
}

// MARK: Chords

struct ChordRow: View {
    @Environment(AppModel.self) private var app
    @State private var editing: Int?
    @State private var adding: Double?
    var body: some View {
        GeometryReader { g in
            let ch = (app.section?.chords ?? []).sorted { $0.beat < $1.beat }, len = app.sectionLength, w = g.size.width / max(0.1, len), bar = app.song.barLength, flats = app.song.key.prefersFlats
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Look.well)
                ForEach(0..<max(1, Int((len / bar).rounded(.up))), id: \.self) { b in Look.line.frame(width: 1).offset(x: Double(b) * bar * w) }
                Color.clear.contentShape(Rectangle()).onTapGesture { p in adding = (p.x / w).rounded(.down) }
                if ch.isEmpty { Text("Click to add a chord, or pick a progression").label().padding(.leading, 10).frame(maxHeight: .infinity).allowsHitTesting(false) }
                ForEach(Array(ch.enumerated()), id: \.1.beat) { i, c in
                    let end = i + 1 < ch.count ? ch[i + 1].beat : len
                    Button { editing = i } label: {
                        HStack(spacing: 5) { Text(c.chord.symbol(flats: flats)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Look.text); if (end - c.beat) * w > 72 { Text(c.chord.roman(in: app.song.key)).font(.system(size: 11)).foregroundStyle(Look.dim) } }
                            .padding(.horizontal, 8).frame(width: max(16, (end - c.beat) * w - 3), height: 28, alignment: .leading).background(Look.raised, in: RoundedRectangle(cornerRadius: 5)).clipped().contentShape(Rectangle())
                    }.buttonStyle(Plain()).offset(x: c.beat * w + 1.5, y: 2)
                        .popover(isPresented: Binding(get: { editing == i }, set: { if !$0 { editing = nil } }), arrowEdge: .bottom) { ChordEditor(beat: c.beat, current: c.chord, previous: i > 0 ? ch[i - 1].chord : ch.last?.chord) { editing = nil } }
                }
                if let a = adding { Color.clear.frame(width: 2, height: 30).offset(x: a * w).popover(isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } }), arrowEdge: .bottom) { ChordEditor(beat: a, current: nil, previous: ch.last { $0.beat < a }?.chord) { adding = nil } } }
            }.frame(height: 32).padding(.vertical, 4)
        }.overlay(alignment: .trailing) { ProgressionMenu().padding(.trailing, 4) }
    }
}
struct ProgressionMenu: View {
    @Environment(AppModel.self) private var app
    @State private var typing = false
    var body: some View {
        Menu {
            Button("Type a progression…") { typing = true }; Divider()
            ForEach([false, true], id: \.self) { m in Menu(m ? "Minor progressions" : "Major progressions") { ForEach(ProgressionLibrary.all.filter { $0.minor == m }) { p in Button("\(p.name)   \(Progression.format(ProgressionLibrary.chords(p, in: app.song.key, barLength: 4), barLength: 4, length: Double(p.degrees.split(separator: "|").count) * 4, flats: app.song.key.prefersFlats))") { app.setChords(fit(ProgressionLibrary.chords(p, in: app.song.key, barLength: app.song.barLength))) } } } }
            Divider(); Button("Clear chords") { app.setChords([]) }
        } label: { Image(systemName: "text.badge.plus") }.menuStyle(.button).buttonStyle(Soft(compact: true)).menuIndicator(.hidden).fixedSize().help("Progressions").accessibilityLabel("Progressions")
            .popover(isPresented: $typing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Progression").heading(); Text("One chord per bar, or separate bars with | to fit several in a bar.").font(.system(size: 12)).foregroundStyle(Look.dim)
                    Field(prompt: "Am7 | F C/E | G", value: Progression.format(app.section?.chords ?? [], barLength: app.song.barLength, length: app.sectionLength, flats: app.song.key.prefersFlats), width: 420, big: true) { t in guard let c = Progression.parse(t, barLength: app.song.barLength) else { return false }; app.setChords(fit(c, repeating: false)); return true }
                }.padding(14)
            }
    }
    /// Repeats a short progression to fill the section and trims a long one.
    private func fit(_ c: [ChordEvent], repeating: Bool = true) -> [ChordEvent] {
        guard let last = c.last else { return [] }
        let bar = app.song.barLength, len = app.sectionLength, own = ((last.beat / bar).rounded(.down) + 1) * bar
        var o = c, k = 1.0; while repeating, own * k < len - 0.01 { o += c.map { ChordEvent(beat: $0.beat + own * k, chord: $0.chord) }; k += 1 }
        return o.filter { $0.beat < len - 0.01 }
    }
}
struct ChordEditor: View {
    @Environment(AppModel.self) private var app
    var beat: Double, current: Chord?, previous: Chord?, close: () -> Void
    var body: some View {
        let key = app.song.key, flats = key.prefersFlats
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Beat \(Int(beat) + 1)").heading(); Spacer(); if current != nil { Button("Remove") { set(nil); close() }.buttonStyle(Soft(compact: true)) } }
            Field(prompt: "Chord name, like F#m7", value: current?.symbol(flats: flats) ?? "", width: 300, big: true) { t in guard let c = Chord.parse(t) else { return false }; set(c); return true }
            group("In \(key.name)", key.diatonicChords()); group("With sevenths", key.diatonicChords(sevenths: true)); group("Good next", Array(Progression.suggestions(after: previous, key: key).prefix(7)))
            if let c = current { group("Colour it", ["", "m", "7", "maj7", "m7", "9", "add9", "sus4", "sus2", "dim", "6"].map { Chord(root: c.root, suffix: $0, bass: c.bass) }) }
        }.padding(14).frame(width: 330)
    }
    private func group(_ t: String, _ c: [Chord]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t).label()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 4)], spacing: 4) { ForEach(c, id: \.self) { x in Button(x.symbol(flats: app.song.key.prefersFlats)) { set(x); hear(x) }.buttonStyle(Soft(on: x == current, compact: true)).help(x.roman(in: app.song.key)) } }
        }
    }
    private func set(_ c: Chord?) { var e = (app.section?.chords ?? []).filter { abs($0.beat - beat) > 0.01 }; if let c { e.append(ChordEvent(beat: beat, chord: c)) }; app.setChords(e.sorted { $0.beat < $1.beat }) }
    /// Plays the chord on a harmony track so a choice can be heard straight away.
    private func hear(_ c: Chord) {
        guard !app.playing, let t = app.song.tracks.first(where: { t in app.section?.parts[t.id]?.lanes.contains { if case .chords = $0.source { true } else { false } } == true }) ?? app.song.tracks.first(where: { $0.kind == .instrument }) else { return }
        for p in Voicing.close.voice([c], center: 60)[0] { app.engine.audition(t.id, p, seconds: 0.9) }
    }
}

// MARK: Track rows

struct TrackRow: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let on = app.trackID == track.id, tint = Look.hue(track.color), part = app.section?.parts[track.id], changed = app.use?.variation.parts[track.id]
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 4, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).foregroundStyle(track.mute ? Look.faint : Look.text)
                    Text(track.kind == .audio ? "Audio" : track.sound?.sampler != nil ? "Your audio" : track.sound?.preset ?? "").font(.system(size: 10.5)).foregroundStyle(Look.dim).lineLimit(1)
                }
                Spacer(minLength: 2)
                Meter(strip: app.engine.currentPlan()?.strip(track.id)).frame(width: 7, height: 32)
                Button("M") { app.editTrack(track.id) { $0.mute.toggle() } }.buttonStyle(Soft(on: track.mute, tint: Look.hues[4], compact: true)).help("Mute").accessibilityLabel("Mute \(track.name)")
                Button("S") { app.editTrack(track.id) { $0.solo.toggle() } }.buttonStyle(Soft(on: track.solo, tint: Look.hues[5], compact: true)).help("Solo").accessibilityLabel("Solo \(track.name)")
            }.padding(.leading, 12).padding(.trailing, 8).frame(width: headerWidth, height: 46)
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6).fill(on ? tint.opacity(0.13) : Look.panel.opacity(0.6))
                    PartPreview(part: part, track: track, context: app.context, song: app.song, tint: tint, dim: track.mute || part?.muted == true)
                    if let c = changed { Text("Differs here: \(c.changedFields.joined(separator: ", "))").font(.system(size: 9.5, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2).background(Look.raised, in: Capsule()).foregroundStyle(Look.text).padding(4) }
                    if app.recording == .audio, on { Waveform(peaks: app.liveTape, tint: Look.rec).padding(.vertical, 5) }
                }.overlay { if on { RoundedRectangle(cornerRadius: 6).strokeBorder(tint.opacity(0.75), lineWidth: 1.2) } }
            }.frame(height: 46)
        }.contentShape(Rectangle()).onTapGesture { app.trackID = track.id }
            .accessibilityElement(children: .contain).accessibilityLabel(track.name).accessibilityAddTraits(on ? .isSelected : [])
            .contextMenu {
                if changed != nil { Button("Match the section again") { app.resetUse(track.id) }; Divider() }
                Button(part?.muted == true ? "Bring back in this section" : "Silence in this section") { app.editPart(track.id) { p, _ in p.muted.toggle() } }
                Menu("Copy this part to") { ForEach(app.song.sections.filter { $0.id != app.sectionID }) { s in Button(s.name) { if let p = part { app.edit { d in if let i = d.sectionIndex(s.id) { d.sections[i].parts[track.id] = p } } } } } }
                Button("Clear this part") { app.editPart(track.id) { p, _ in p.lanes = []; p.clips = []; p.automation = [] } }; Divider()
                Menu("Colour") { ForEach(0..<10, id: \.self) { i in Button { app.editTrack(track.id) { $0.color = i } } label: { Label(["Coral", "Sky", "Green", "Violet", "Amber", "Teal", "Pink", "Olive", "Indigo", "Sand"][i], systemImage: "circle.fill") } } }
                Button("Move up") { app.moveTrack(track.id, by: -1) }; Button("Move down") { app.moveTrack(track.id, by: 1) }; Button("Duplicate") { app.duplicateTrack(track.id) }; Button("Delete", role: .destructive) { app.deleteTrack(track.id) }
            }
    }
}
/// The part's resolved notes and audio at a glance.
struct PartPreview: View {
    @Environment(AppModel.self) private var app
    var part: Part?, track: Track, context: SectionContext?, song: Song, tint: Color, dim = false
    var body: some View {
        if let part, let cx = context {
            Canvas { g, s in
                let w = s.width / max(0.1, cx.length)
                for b in 1..<max(2, Int((cx.length / cx.bar).rounded(.up))) { g.fill(Path(CGRect(x: Double(b) * cx.bar * w, y: 0, width: 1, height: s.height)), with: .color(Look.line)) }
                var show = part; show.muted = false
                let n = Resolver.resolve(show, in: cx, rhythms: song.rhythms, feels: song.feels), c = tint.opacity(dim || part.muted ? 0.3 : 0.95)
                if track.kind == .drums {
                    let rows = part.lanes.map(\.id), h = min(7, (s.height - 8) / CGFloat(max(1, rows.count)))
                    for x in n { guard let i = rows.firstIndex(of: x.lane) else { continue }; g.fill(Path(roundedRect: CGRect(x: x.start * w, y: s.height - 4 - CGFloat(i + 1) * h, width: 3, height: max(2, h - 1.5)), cornerRadius: 1), with: .color(c.opacity(0.4 + x.velocity * 0.6))) }
                } else if let lo = n.map(\.pitch).min(), let hi = n.map(\.pitch).max() {
                    let span = max(12, hi - lo), h = max(2.2, (s.height - 12) / CGFloat(span + 1)), off = CGFloat(span - (hi - lo)) / 2
                    for x in n { g.fill(Path(roundedRect: CGRect(x: x.start * w, y: s.height - 6 - (CGFloat(x.pitch - lo) + off + 1) * h, width: max(2, min(x.length, cx.length - x.start) * w - 1), height: h), cornerRadius: 1), with: .color(c.opacity(0.45 + x.velocity * 0.55))) }
                }
            }
            ForEach(part.clips) { c in GeometryReader { g in let w = g.size.width / max(0.1, cx.length); ClipWave(clip: c, tint: tint).frame(width: max(4, c.length * w)).offset(x: c.start * w).opacity(dim ? 0.35 : 1) }.clipped() }
        }
    }
}
struct Waveform: View {
    var peaks: [Float], tint: Color, gain: CGFloat = 1
    var body: some View {
        Canvas { g, s in
            guard !peaks.isEmpty else { return }
            let step = max(1, Double(peaks.count) / max(1, s.width)), gain = gain * 0.92 / CGFloat(max(0.08, peaks.max() ?? 1))   // quiet recordings still fill the lane
            var p = Path()
            for x in 0..<min(Int(s.width), Int(Double(peaks.count) / step)) { let a = Int(Double(x) * step), b = min(peaks.count, max(a + 1, Int(Double(x + 1) * step))), v = CGFloat(peaks[a..<b].max() ?? 0), h = max(1, min(1, v * gain) * s.height); p.addRect(CGRect(x: CGFloat(x), y: (s.height - h) / 2, width: 1, height: h)) }
            g.fill(p, with: .color(tint))
        }
    }
}
struct ClipWave: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, tint: Color, take: ID? = nil
    @State private var peaks: [Float] = []
    var body: some View {
        Waveform(peaks: peaks, tint: tint).padding(.vertical, 3).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            .task(id: key) {
                var c = clip; if let take { c.comp = [CompSpan(start: 0, take: take)] }
                let st = app.engine.store, q = c
                peaks = await Task.detached { let x = st.flatten(q)[0]; return stride(from: 0, to: x.count, by: 256).map { i in var m: Float = 0; for k in i..<min(x.count, i + 256) { m = max(m, abs(x[k])) }; return m } }.value
            }
    }
    private var key: String { "\(clip.takes.count)\(clip.comp)\(clip.length)\(take ?? "")\(clip.takes.first?.offset ?? 0)\(clip.takes.last?.offset ?? 0)" }
}

// MARK: Editor

struct Editor: View {
    @Environment(AppModel.self) private var app
    /// Buses and the master play nothing themselves; audio tracks have no instrument.
    private var tabs: [PartTab] { switch app.track?.kind { case .audio: [.part, .effects, .automation]; case .bus, .master: [.effects, .automation]; default: PartTab.allCases } }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let t = app.track {
                    RoundedRectangle(cornerRadius: 2).fill(Look.hue(t.color)).frame(width: 4, height: 18)
                    Field(value: t.name, width: 140) { n in guard !n.isEmpty else { return false }; app.editTrack { $0.name = n }; return true }.accessibilityLabel("Track name")
                }
                Picks(items: tabs.map { ($0, $0.title) }, value: tabs.contains(app.tab) ? app.tab : tabs[0], tint: Look.hue(app.track?.color ?? 0)) { app.tab = $0 }
                Spacer()
                if app.tab == .part { PlayInButtons() }
            }.padding(.horizontal, 14).frame(height: 42)
            Group {
                if let t = app.track {
                    switch tabs.contains(app.tab) ? app.tab : tabs[0] {
                    case .part: if t.kind == .audio { AudioEditor() } else if t.kind == .drums { DrumEditor() } else { NoteEditor() }
                    case .sound: if t.kind == .audio { AudioEditor() } else { SoundEditor() }
                    case .effects: EffectsEditor(track: t)
                    case .automation: AutomationEditor(track: t)
                    }
                } else { Text("Choose a track to work on it.").label().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(Look.panel.opacity(0.75)).overlay(alignment: .top) { Look.line.frame(height: 1) }
    }
}
struct PlayInButtons: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 6) {
            if app.track?.kind == .instrument || app.track?.kind == .drums {
                if app.track?.kind == .instrument { Button { app.entry == .notes ? app.endEntry() : app.beginNotes() } label: { Label(app.entry == .notes ? "Done" : "Play notes", systemImage: "pianokeys") }.buttonStyle(Soft(on: app.entry == .notes)).help("Play or type the pitches, in your own time (N)") }
                Button { app.entry == .tap ? app.endEntry() : app.beginTap() } label: { Label(app.entry == .tap ? "Done" : "Tap rhythm", systemImage: "hand.tap") }.buttonStyle(Soft(on: app.entry == .tap)).help("Tap any key in time. Each tap plays your next note (T)").disabled(app.lane == nil)
                Button { app.keepRecent() } label: { Text("Keep last playing") }.buttonStyle(Soft()).help("Turn what you just played into this part, even if you weren't recording (⇧R)")
            }
        }
    }
}

struct LanePicker: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let lanes = app.part?.lanes ?? []
        HStack(spacing: 4) {
            ForEach(lanes) { l in
                Button(l.name) { app.laneID = l.id }.buttonStyle(Soft(on: app.lane?.id == l.id, tint: Look.hue(app.track?.color ?? 0), compact: true)).opacity(l.muted ? 0.5 : 1)
                    .contextMenu { Button(l.muted ? "Unmute line" : "Mute line") { app.editLane(l.id) { $0.muted.toggle() } }; Button("Duplicate line") { var c = l; c.id = newID(); c.name += " 2"; app.editPart { p, _ in p.lanes.append(c) } }; Button("Delete line") { app.editPart { p, _ in p.lanes.removeAll { $0.id == l.id } } } }
            }
            Button { app.addLane(.written) } label: { Image(systemName: "plus") }.buttonStyle(Soft(compact: true)).help("Add another line with its own rhythm").accessibilityLabel("Add line")
        }
    }
}

/// Notes, rhythm, length and feel for one line, with the result underneath.
struct NoteEditor: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.lane == nil {
            VStack(spacing: 12) {
                Text("Nothing here in this section yet").heading()
                HStack { Button("Follow the chords") { app.addLane(app.section?.chords.isEmpty == false ? .chords(.close) : .written) }.buttonStyle(Soft()); Button("Write notes") { app.addLane(.written); app.beginNotes() }.buttonStyle(Soft()); Button("Record a performance") { app.record() }.buttonStyle(Soft()) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 12) {
                ScrollView { VStack(alignment: .leading, spacing: 10) { HStack { LanePicker(); Spacer(); SourceMenu() }; NotesCard(); RhythmCard(); ResultCard() }.padding(.bottom, 12) }
                ScrollView { VStack(spacing: 10) { LengthCard(); FeelCard() }.padding(.bottom, 12) }.frame(width: 272)
            }.padding(.horizontal, 14)
        }
    }
}
struct SourceMenu: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let l = app.lane {
            HStack(spacing: 6) {
                Menu(title(l.source)) {
                    Button("Notes I write") { app.editLane { $0.source = .written } }; Button("Bass note of each chord") { app.editLane { $0.source = .root; if $0.center > 48 { $0.center = 38 } } }
                    Menu("The chords") { ForEach(Voicing.allCases, id: \.self) { v in Button(v.title) { app.editLane { $0.source = .chords(v) } } } }
                    Menu("Arpeggio of the chords") { ForEach([1, 2, 3], id: \.self) { o in Menu("\(o) octave\(o > 1 ? "s" : "")") { ForEach(ArpStyle.allCases, id: \.self) { s in Button(s.title) { app.editLane { $0.source = .arp(s, octaves: o) } } } } } }
                    if l.source != .written { Divider(); Button("Turn into notes I can edit") { freeze() } }
                }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize().help("Where this line's pitches come from")
                if l.source == .written {
                    Menu(l.follow.title) { ForEach(Follow.allCases, id: \.self) { f in Button(f.title) { app.editLane { $0.follow = f } } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize().help("What happens to these notes when the chords change")
                } else { Stepper(value: Binding(get: { l.center }, set: { v in app.editLane(nil, "center") { $0.center = v } }), in: 24...96) { Text("Around \(Pitch.name(l.center, flats: app.song.key.prefersFlats))").readout() }.fixedSize() }
                Menu(l.restart.title) { ForEach(NoteRestart.allCases, id: \.self) { r in Button(r.title) { app.editLane { $0.restart = r } } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize().help("When the note list starts again from its first note")
            }
        }
    }
    private func title(_ s: NoteSource) -> String { switch s { case .written: "Notes I write"; case .root: "Bass note of chord"; case .chords(let v): "Chords, \(v.rawValue)"; case .arp(let a, _): "Arpeggio, \(a.title.lowercased())" } }
    private func freeze() {
        guard let l = app.lane, let cx = app.context else { return }
        var c = cx; c.transpose = 0
        let n = Resolver.resolve(Part(lanes: [{ var x = l; x.tweaks = [:]; x.muted = false; return x }()]), in: c, rhythms: app.song.rhythms, feels: [])
        let steps = Dictionary(grouping: n, by: \.ordinal).sorted { $0.key < $1.key }.map { NoteStep($0.value.map(\.pitch).sorted(), over: cx.chord(at: $0.value[0].raw)) }
        app.editLane { $0.source = .written; $0.steps = steps; $0.restart = .flow; $0.follow = .line }
    }
}
struct NotesCard: View {
    @Environment(AppModel.self) private var app
    @State private var typing = false
    @State private var drag: (Int, [Int])?
    var body: some View {
        if let l = app.lane {
            let tint = Look.hue(app.track?.color ?? 0), flats = app.song.key.prefersFlats
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Notes").heading()
                    Text(l.source == .written ? l.steps.isEmpty ? "Play them on your keyboard, or type them" : "\(l.steps.count) step\(l.steps.count == 1 ? "" : "s")" : "Taken from the chord row").label()
                    Spacer()
                    if l.source == .written { Button(typing ? "Hide text" : "Type notes") { typing.toggle() }.buttonStyle(Soft(on: typing, compact: true)); if !l.steps.isEmpty { Button("Clear") { app.editLane { $0.steps = [] } }.buttonStyle(Soft(compact: true)) } }
                }
                if l.source == .written {
                    let ps = l.steps.flatMap { $0.notes.map(\.pitch) }, lo = (ps.min() ?? 60) - 3, hi = (ps.max() ?? 72) + 3
                    ScrollViewReader { sv in ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3) {
                            ForEach(Array(l.steps.enumerated()), id: \.0) { i, s in tile(i, s, lo, max(hi, lo + 14), tint, flats).id(i) }
                            Button { app.entry == .notes ? app.endEntry() : app.beginNotes() } label: { Image(systemName: app.entry == .notes ? "checkmark" : "plus").frame(width: 34, height: 82).background(Look.well, in: RoundedRectangle(cornerRadius: 6)) }.buttonStyle(Plain()).foregroundStyle(app.entry == .notes ? Look.now : Look.dim).accessibilityLabel(app.entry == .notes ? "Done" : "Add notes").id("end")
                        }
                    }.onChange(of: l.steps.count) { if app.stepIndex == nil { sv.scrollTo("end") } } }
                    if typing {
                        Field(prompt: "c4 eb g  [c5 e5 g5]  .  1 5 8", value: NoteText.format(l.steps, flats: flats), big: true) { t in
                            switch NoteText.parse(t, chord: app.context?.chords.first?.chord, start: l.center) { case .success(let n): app.editLane { $0.steps = NoteText.merge(n, into: $0.steps) }; return true; case .failure(let f): app.notice = "\"\(f.token)\" isn't a note. Try c4, eb, [c e g], a dot for a rest, or 1 3 5 for chord tones."; return false }
                        }
                    }
                } else { Text(describe(l)).font(.system(size: 12)).foregroundStyle(Look.dim) }
            }.card()
        }
    }
    private func describe(_ l: Lane) -> String {
        guard let cx = app.context, !cx.chords.isEmpty else { return "Add chords above and this line will play them." }
        switch l.source { case .root: return cx.chords.map { Pitch.className($0.chord.bassNote, flats: app.song.key.prefersFlats) }.joined(separator: "   "); default: return "Follows " + cx.chords.map { $0.chord.symbol(flats: app.song.key.prefersFlats) }.joined(separator: ", ") + ". Change the chords and it changes with them." }
    }
    private func tile(_ i: Int, _ s: NoteStep, _ lo: Int, _ hi: Int, _ tint: Color, _ flats: Bool) -> some View {
        let on = app.stepIndex == i
        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 6).fill(on ? tint.opacity(0.28) : Look.well)
            GeometryReader { g in
                ForEach(Array(s.notes.enumerated()), id: \.0) { _, n in
                    let y = (1 - CGFloat(n.pitch - lo) / CGFloat(hi - lo)) * (g.size.height - 24)
                    RoundedRectangle(cornerRadius: 2.5).fill(tint).frame(height: 6).padding(.horizontal, 5).offset(y: y + 4)
                }
                if s.isRest { Text("rest").font(.system(size: 10)).foregroundStyle(Look.faint).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            VStack { Spacer(); HStack(spacing: 2) { Text(s.isRest ? " " : s.notes.count == 1 ? Pitch.name(s.notes[0].pitch, flats: flats) : "\(s.notes.count) notes").font(.system(size: 10.5, weight: .medium)).lineLimit(1); if s.articulation != nil { Circle().fill(Look.now).frame(width: 4, height: 4) } }.padding(.bottom, 4) }
        }.frame(width: 46, height: 82).overlay { if on { RoundedRectangle(cornerRadius: 6).strokeBorder(tint, lineWidth: 1.4) } }.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                if drag == nil { drag = (i, s.notes.map(\.pitch)); app.stepIndex = i; app.ordinals = []; if !app.playing, let t = app.trackID { for n in s.notes { app.engine.audition(t, n.pitch, seconds: 0.35) } } }
                guard let g = drag, g.0 == i, abs(d.translation.height) > 4 else { return }
                let steps = Int((-d.translation.height / 7).rounded()), key = app.song.key, chromatic = NSEvent.modifierFlags.contains(.option)
                app.editLane(nil, "dragstep") { l in guard l.steps.indices.contains(i), l.steps[i].notes.count == g.1.count else { return }; for k in g.1.indices { l.steps[i].notes[k].pitch = min(120, max(12, chromatic ? g.1[k] + steps : steps == 0 ? g.1[k] : key.moveInScale(g.1[k], by: steps))) } }
            }.onEnded { _ in drag = nil })
            .contextMenu {
                Menu("Length for this note") { Button("Same as the part") { app.editLane { $0.steps[i].articulation = nil } }; ForEach(Articulation.Style.allCases, id: \.self) { a in Button(a.title) { app.editLane { $0.steps[i].articulation = Articulation(a) } } } }
                Button(s.accent ? "Remove accent" : "Accent") { app.editLane { $0.steps[i].accent.toggle() } }; Button("Make it a rest") { app.editLane { $0.steps[i].notes = [] } }; Button("Duplicate") { app.editLane { $0.steps.insert(s, at: i) } }; Button("Delete") { app.stepIndex = i; app.deleteStep() }
            }.accessibilityElement(children: .ignore).accessibilityLabel(s.isRest ? "Step \(i + 1), rest" : "Step \(i + 1), " + s.notes.map { Pitch.name($0.pitch, flats: flats) }.joined(separator: " ")).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { app.stepIndex = i }
    }
}
struct RhythmCard: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let l = app.lane, let r = app.rhythm {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { Text("Rhythm").heading(); RhythmMenu(lane: l, rhythm: r); Spacer(); RhythmTools(lane: l, rhythm: r) }
                StepRow(rhythm: r, tint: Look.hue(app.track?.color ?? 0), lane: l.id).frame(height: 40)
                if app.entry == .tap { Text("Tap any key along with the music. Each tap plays the next note. Press Return when it feels right.").font(.system(size: 12)).foregroundStyle(Look.now) }
            }.card()
        }
    }
}
struct RhythmMenu: View {
    @Environment(AppModel.self) private var app
    var lane: Lane, rhythm: Rhythm
    var body: some View {
        Menu(rhythm.name) {
            Menu("From this song") { ForEach(app.song.rhythms) { r in Button("\(r.name)   \(r.pattern.prefix(40))") { app.use(rhythm: r, lane: lane.id) } } }; Divider()
            ForEach(RhythmLibrary.categories, id: \.self) { c in Menu(c) { ForEach(RhythmLibrary.all.filter { $0.category == c }) { i in Button(i.name) { app.use(rhythm: i.make(), lane: lane.id) } } } }
            Divider(); Button("Empty") { app.editRhythm(lane.id) { $0.hits = [] } }
        }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize().help("Swap the rhythm under the same notes")
    }
}
struct RhythmTools: View {
    @Environment(AppModel.self) private var app
    var lane: Lane, rhythm: Rhythm
    var body: some View {
        @Bindable var app = app
        HStack(spacing: 6) {
            if app.song.usage(ofRhythm: rhythm.id) > 1 { Toggle("Change all \(app.song.usage(ofRhythm: rhythm.id)) uses", isOn: $app.linkRhythm).toggleStyle(.checkbox).font(.system(size: 11)).foregroundStyle(Look.dim) }
            Menu(gridName) { ForEach([(1.0, "Quarters"), (0.5, "8ths"), (0.25, "16ths"), (0.125, "32nds"), (1.0 / 3, "8th triplets"), (1.0 / 6, "16th triplets")], id: \.0) { g in Button(g.1) { app.editRhythm(lane.id) { $0.grid = g.0 } } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize().help("Step size")
            Menu(lengthName) { ForEach([0.5, 1, 2, 4, 8], id: \.self) { n in Button(n < 1 ? "Half a bar" : "\(Int(n)) bar\(n > 1 ? "s" : "")") { resize(n * app.song.barLength) } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize().help("Length before it repeats")
            Button { shift(-1) } label: { Image(systemName: "arrow.left") }.buttonStyle(Soft(compact: true)).help("Move everything one step earlier").accessibilityLabel("Move earlier"); Button { shift(1) } label: { Image(systemName: "arrow.right") }.buttonStyle(Soft(compact: true)).help("Move everything one step later").accessibilityLabel("Move later")
        }
    }
    private var gridName: String { [(1.0, "Quarters"), (0.5, "8ths"), (0.25, "16ths"), (0.125, "32nds"), (1.0 / 3, "Triplets"), (1.0 / 6, "16th triplets")].first { abs($0.0 - rhythm.grid) < 0.001 }?.1 ?? "Steps" }
    private var lengthName: String { let b = rhythm.length / app.song.barLength; return b == 0.5 ? "Half a bar" : b == b.rounded() ? "\(Int(b)) bar\(b > 1 ? "s" : "")" : String(format: "%.1f beats", rhythm.length) }
    private func resize(_ n: Double) { app.editRhythm(lane.id) { r in let old = r.length; if n > old { var h = r.hits, k = 1.0; while old * k < n - 0.01 { h += r.hits.map { var x = $0; x.time += old * k; return x }; k += 1 }; r.hits = h.filter { $0.time < n - 0.001 } } else { r.hits = r.hits.filter { $0.time < n - 0.001 } }; r.length = n } }
    private func shift(_ d: Double) { app.editRhythm(lane.id) { r in for i in r.hits.indices { var t = r.hits[i].time + d * r.grid; if t < -0.001 { t += r.length } else if t >= r.length - 0.001 { t -= r.length }; r.hits[i].time = max(0, t) }; r.hits.sort { $0.time < $1.time } } }
}
/// Steps of one rhythm. Click to add or remove, drag across to paint, drag up or down on a hit for its strength.
struct StepRow: View {
    @Environment(AppModel.self) private var app
    var rhythm: Rhythm, tint: Color, lane: ID
    @State private var mode: Mode?
    @State private var seen = Set<Int>()
    @State private var base = 0.0
    enum Mode { case add, pending(Int), velocity(Int), erase }
    var body: some View {
        GeometryReader { g in
            let n = rhythm.stepCount, w = g.size.width / CGFloat(n), per = max(1, Int((1 / rhythm.grid).rounded()))
            ZStack(alignment: .topLeading) {
                Canvas { c, s in
                    for i in 0..<n {
                        let r = CGRect(x: CGFloat(i) * w + 1, y: 0, width: w - 2, height: s.height)
                        c.fill(Path(roundedRect: r, cornerRadius: min(5, w * 0.2)), with: .color((i / per) % 2 == 0 ? Look.raised : Look.raised.opacity(0.6)))
                    }
                    for h in rhythm.hits {
                        let i = min(n - 1, max(0, Int((h.time / rhythm.grid).rounded()))), hh = s.height * (0.25 + 0.75 * h.velocity), r = CGRect(x: CGFloat(i) * w + 1, y: s.height - hh, width: w - 2, height: hh), p = Path(roundedRect: r, cornerRadius: min(5, w * 0.2))
                        c.fill(p, with: .color(tint.opacity(h.chance < 1 ? 0.45 : 0.55 + 0.45 * h.velocity)))
                        if h.roll > 1 { for k in 1..<h.roll { c.fill(Path(CGRect(x: r.minX + r.width * CGFloat(k) / CGFloat(h.roll) - 0.75, y: r.minY, width: 1.5, height: r.height)), with: .color(.black.opacity(0.55))) } }
                        if h.chance < 1, w > 22 { c.draw(Text("\(Int(h.chance * 100))%").font(.system(size: 9, weight: .semibold)).foregroundColor(.black.opacity(0.7)), at: CGPoint(x: r.midX, y: s.height - 9)) }
                        // Where it was really played, relative to the step.
                        let off = (h.time - Double(i) * rhythm.grid) / rhythm.grid; if abs(off) > 0.03 { c.fill(Path(ellipseIn: CGRect(x: r.midX + off * w - 2, y: s.height - 6, width: 4, height: 4)), with: .color(.black.opacity(0.7))) }
                    }
                }
                if app.playing { TimelineView(.animation) { _ in if let b = local(app) { let x = b.truncatingRemainder(dividingBy: rhythm.length) / rhythm.length; Rectangle().fill(Look.text.opacity(0.75)).frame(width: 1.5).offset(x: x * g.size.width) } } }
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    let i = min(n - 1, max(0, Int(d.location.x / w)))
                    if mode == nil { if let h = rhythm.hitIndex(atStep: i) { mode = .pending(i); base = rhythm.hits[h].velocity } else { mode = .add; seen = [i]; app.editRhythm(lane, "paint") { $0.toggle(step: i) }; tick() } }
                    switch mode! {
                    case .add: if seen.insert(i).inserted { app.editRhythm(lane, "paint") { if $0.hitIndex(atStep: i) == nil { $0.toggle(step: i) } } }
                    case .pending(let p): if abs(d.translation.height) > 5, abs(d.translation.height) > abs(d.translation.width) { mode = .velocity(p) } else if i != p { mode = .erase; seen = [p, i]; app.editRhythm(lane, "paint") { r in for q in [p, i] where r.hitIndex(atStep: q) != nil { r.toggle(step: q) } } }
                    case .velocity(let p): app.editRhythm(lane, "velocity") { if let h = $0.hitIndex(atStep: p) { $0.hits[h].velocity = min(1, max(0.08, base - d.translation.height / 70)) } }
                    case .erase: if seen.insert(i).inserted { app.editRhythm(lane, "paint") { if $0.hitIndex(atStep: i) != nil { $0.toggle(step: i) } } }
                    }
                }.onEnded { _ in if case .pending(let p) = mode { app.editRhythm(lane) { $0.toggle(step: p) } }; mode = nil; seen = [] })
                .contextMenu { StepMenu(rhythm: rhythm, lane: lane) }
                .accessibilityElement(children: .ignore).accessibilityLabel("Rhythm steps").accessibilityValue(rhythm.pattern)
        }
    }
    private func tick() { guard !app.playing, let t = app.trackID, app.track?.kind == .drums, let p = app.part?.lanes.first(where: { $0.id == lane })?.steps.first?.notes.first?.pitch else { return }; app.engine.audition(t, p, 0.8) }
}
/// Rolls and chance, by step.
struct StepMenu: View {
    @Environment(AppModel.self) private var app
    var rhythm: Rhythm, lane: ID
    var body: some View {
        ForEach(Array(rhythm.hits.sorted { $0.time < $1.time }.enumerated()), id: \.0) { _, h in
            let s = Int((h.time / rhythm.grid).rounded())
            Menu("Hit on step \(s + 1)") {
                Menu("Roll") { ForEach([1, 2, 3, 4, 6, 8], id: \.self) { n in Button(n == 1 ? "Single" : "\(n) hits") { set(s) { $0.roll = n } } } }
                Menu("Chance") { ForEach([1.0, 0.75, 0.5, 0.25], id: \.self) { c in Button("\(Int(c * 100))%") { set(s) { $0.chance = c } } } }
                Menu("Strength") { ForEach([1.0, 0.8, 0.6, 0.4, 0.2], id: \.self) { v in Button("\(Int(v * 100))%") { set(s) { $0.velocity = v } } } }
            }
        }
    }
    private func set(_ s: Int, _ f: @escaping (inout Hit) -> Void) { app.editRhythm(lane) { if let i = $0.hitIndex(atStep: s) { f(&$0.hits[i]) } } }
}

struct LengthCard: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let l = app.lane {
            VStack(alignment: .leading, spacing: 8) {
                Text("Length").heading()
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                    ForEach(Articulation.Style.allCases, id: \.self) { s in Button { app.editLane { $0.articulation.style = s } } label: { Text(s.title).frame(maxWidth: .infinity) }.buttonStyle(Soft(on: l.articulation.style == s, tint: Look.hue(app.track?.color ?? 0), compact: true)).help(s.help) }
                }
                if l.articulation.style == .short { Slide(name: "How short", value: l.articulation.amount, range: 0.05...0.98, reset: 0.4, text: "\(Int(l.articulation.amount * 100))%", tint: Look.hue(app.track?.color ?? 0)) { v in app.editLane(nil, "amount") { $0.articulation.amount = v } } } else { Text(l.articulation.style.help + ".").font(.system(size: 11.5)).foregroundStyle(Look.dim) }
                Slide(name: "Loudness of this line", value: l.velocity, range: 0.1...1.5, reset: 1, text: "\(Int(l.velocity * 100))%", tint: Look.hue(app.track?.color ?? 0)) { v in app.editLane(nil, "vel") { $0.velocity = v } }
            }.card()
        }
    }
}
struct FeelCard: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let p = app.part, let f = app.song.feel(p.feel) ?? app.song.feels.first {
            let tint = Look.hue(app.track?.color ?? 0)
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Feel").heading(); Spacer(); Menu(f.name) { ForEach(app.song.feels) { x in Button(x.name) { app.editPart { p, _ in p.feel = x.id } } }; Divider(); Button("Use this feel on every track here") { app.edit { s in if let i = s.sections.firstIndex(where: { $0.id == app.sectionID }) { for k in s.sections[i].parts.keys { s.sections[i].parts[k]?.feel = f.id } } } } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize() }
                Slide(name: "Tightness", value: f.tighten, range: 0...1, reset: 1, text: f.tighten == 0 ? "As played" : "\(Int(f.tighten * 100))%", tint: tint) { v in feel("tight") { $0.tighten = v } }
                Slide(name: "Swing", value: f.swing, range: 50...75, reset: 50, text: f.swing <= 50.2 ? "Straight" : String(format: "%.0f%%", f.swing), tint: tint) { v in feel("swing") { $0.swing = v < 50.4 ? 50 : v } }
                Picks(items: [(0.5, "8ths"), (0.25, "16ths")], value: f.swingGrid, tint: tint) { v in feel("sg") { $0.swingGrid = v } }
                Slide(name: "Ahead or behind the beat", value: p.push + f.push, range: -40...40, reset: 0, text: abs(p.push + f.push) < 0.5 ? "On the beat" : String(format: "%.0f ms %@", abs(p.push + f.push), p.push + f.push < 0 ? "ahead" : "behind"), tint: tint) { v in app.editPart(nil, "push") { p, _ in p.push = v - f.push } }
                Slide(name: "Human variation", value: f.human, range: 0...25, reset: 0, text: f.human < 0.5 ? "None" : String(format: "±%.0f ms", f.human), tint: tint) { v in feel("human") { $0.human = v; $0.humanVelocity = v / 120 } }
            }.card()
        }
    }
    /// Library feels stay as they are; changing one gives this part its own copy.
    private func feel(_ k: String, _ f: @escaping (inout Feel) -> Void) {
        app.editPart(nil, "feel" + k) { p, s in
            guard var x = s.feel(p.feel) ?? s.feels.first else { return }
            if let i = s.feels.firstIndex(where: { $0.id == x.id }), !FeelLibrary.all.contains(where: { $0.id == x.id }), uses(x.id, s) <= 1 { f(&s.feels[i]) } else { x.id = newID(); x.name = "\(app.track?.name ?? "Own") feel"; f(&x); s.feels.append(x); p.feel = x.id }
        }
    }
    private func uses(_ id: ID, _ s: Song) -> Int { s.sections.reduce(0) { $0 + $1.parts.values.filter { $0.feel == id }.count } + s.arrangement.reduce(0) { $0 + $1.variation.parts.values.filter { $0.feel == id }.count } }
}

/// What you'll hear. For looking and small nudges, not for building.
struct ResultCard: View {
    @Environment(AppModel.self) private var app
    @State private var drag: (origin: [Int: Tweak], hit: Int)?
    var body: some View {
        if let l = app.lane, let cx = app.context, var part = app.part {
            let _ = part.muted = false
            let notes = Resolver.resolve(part, in: cx, rhythms: app.song.rhythms, feels: app.song.feels), mine = notes.filter { $0.lane == l.id }, tint = Look.hue(app.track?.color ?? 0)
            let lo = (notes.map(\.pitch).min() ?? 60) - 2, hi = max(lo + 12, (notes.map(\.pitch).max() ?? 72) + 2)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Result").heading(); Text(app.ordinals.isEmpty ? "Select a note to nudge it" : "Arrow keys or drag to nudge, Delete to silence").label(); Spacer()
                    if !app.ordinals.isEmpty { Menu("Length") { Button("Same as the part") { tweak { $0.length = nil; $0.articulation = nil } }; ForEach(Articulation.Style.allCases, id: \.self) { a in Button(a.title) { tweak { $0.articulation = Articulation(a); $0.length = nil } } }; Divider(); Button("Longer") { stretch(1.25) }; Button("Shorter") { stretch(0.8) } }.menuStyle(.button).buttonStyle(Soft(compact: true)).fixedSize() }
                    if !l.tweaks.isEmpty { Button("Clear \(l.tweaks.count) nudge\(l.tweaks.count == 1 ? "" : "s")") { app.editLane { $0.tweaks = [:] }; app.ordinals = [] }.buttonStyle(Soft(compact: true)) }
                }
                GeometryReader { g in
                    let w = g.size.width / cx.length, h = g.size.height / CGFloat(hi - lo + 1)
                    ZStack(alignment: .topLeading) {
                        Canvas { c, s in
                            for b in 0..<Int(cx.length.rounded(.up)) { c.fill(Path(CGRect(x: Double(b) * w, y: 0, width: 1, height: s.height)), with: .color(b % max(1, Int(cx.bar)) == 0 ? Color.white.opacity(0.16) : Look.line)) }
                            for n in notes { let own = n.lane == l.id, sel = own && app.ordinals.contains(n.ordinal), r = CGRect(x: n.start * w, y: CGFloat(hi - n.pitch) * h + 0.5, width: max(3, n.length * w - 1), height: max(3, h - 1)); c.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(sel ? Look.now : own ? tint.opacity(0.4 + 0.6 * n.velocity) : Look.faint.opacity(0.45))) }
                        }
                        SectionPlayhead(width: g.size.width, height: g.size.height)
                    }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { d in
                        if drag == nil {
                            let b = d.startLocation.x / w, p = hi - Int(d.startLocation.y / h), near = mine.filter { b >= $0.start - 5 / w && b <= $0.end + 2 / w }.min { abs($0.pitch - p) < abs($1.pitch - p) }
                            guard let n = near, abs(n.pitch - p) <= 2 else { app.ordinals = []; app.stepIndex = nil; return }
                            if NSEvent.modifierFlags.contains(.shift) { app.ordinals.formSymmetricDifference([n.ordinal]) } else if !app.ordinals.contains(n.ordinal) { app.ordinals = [n.ordinal] }
                            app.stepIndex = nil; drag = (l.tweaks, n.ordinal)
                        }
                        guard let q = drag, abs(d.translation.width) > 3 else { return }
                        app.editLane(nil, "dragnudge") { l in for o in app.ordinals { var t = q.origin[o] ?? Tweak(); t.shift += d.translation.width / w; if abs(t.shift) < 0.015 { t.shift = 0 }; l.tweaks[o] = t.isEmpty ? nil : t } }
                    }.onEnded { _ in drag = nil })
                }.frame(height: 116).padding(4).background(Look.well, in: RoundedRectangle(cornerRadius: 6)).accessibilityLabel("Resulting notes, \(mine.count)")
            }.card()
        }
    }
    private func tweak(_ f: @escaping (inout Tweak) -> Void) { let o = app.ordinals; app.editLane { l in for i in o { var t = l.tweaks[i] ?? Tweak(); f(&t); l.tweaks[i] = t.isEmpty ? nil : t } } }
    private func stretch(_ k: Double) { guard let cx = app.context, let p = app.part, let l = app.lane else { return }; let n = Resolver.resolve(p, in: cx, rhythms: app.song.rhythms, feels: app.song.feels); let o = app.ordinals; app.editLane { q in for i in o { if let x = n.first(where: { $0.lane == l.id && $0.ordinal == i }) { q.tweaks[i, default: Tweak()].length = max(0.05, x.length * k) } } } }
}

// MARK: Drums

struct DrumEditor: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let lanes = app.part?.lanes ?? [], tint = Look.hue(app.track?.color ?? 0), have = Set(lanes.compactMap { $0.steps.first?.notes.first?.pitch })
        HStack(alignment: .top, spacing: 12) {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(lanes) { l in
                        HStack(spacing: 6) {
                            Button { app.laneID = l.id; hit(l) } label: { HStack { Text(l.name).font(.system(size: 12, weight: .medium)).lineLimit(1); Spacer() }.padding(.horizontal, 8).frame(width: 104, height: 32).background(app.lane?.id == l.id ? tint.opacity(0.3) : Look.raised, in: RoundedRectangle(cornerRadius: 6)) }.buttonStyle(Plain()).opacity(l.muted ? 0.45 : 1).help("Play \(l.name)")
                                .contextMenu { Button(l.muted ? "Unmute" : "Mute") { app.editLane(l.id) { $0.muted.toggle() } }; Menu("Use a different pad") { ForEach(DrumKit.slots, id: \.0) { s in Button(s.1) { app.editLane(l.id) { $0.steps = [NoteStep([s.0])]; $0.name = s.1 } } } }; Button("Delete") { app.editPart { p, _ in p.lanes.removeAll { $0.id == l.id } } } }
                            if let r = app.song.rhythm(l.rhythm) { StepRow(rhythm: r, tint: tint, lane: l.id).opacity(l.muted ? 0.4 : 1) }
                        }.frame(height: 32)
                    }
                    HStack { Menu { ForEach(DrumKit.slots.filter { !have.contains($0.0) }, id: \.0) { s in Button(s.1) { app.addDrum(s.0, s.1) } } } label: { Label("Add drum", systemImage: "plus") }.menuStyle(.button).buttonStyle(Soft(compact: true)).menuIndicator(.hidden).fixedSize(); Spacer() }.padding(.top, 2)
                }.padding(.bottom, 12)
            }
            ScrollView { VStack(spacing: 10) {
                if let l = app.lane, let r = app.rhythm { VStack(alignment: .leading, spacing: 8) { Text(l.name).heading(); RhythmMenu(lane: l, rhythm: r); RhythmTools(lane: l, rhythm: r); if app.entry == .tap { Text("Tap any key in time. Return when done.").font(.system(size: 12)).foregroundStyle(Look.now) }
                    Slide(name: "Loudness", value: l.velocity, range: 0.1...1.5, reset: 1, text: "\(Int(l.velocity * 100))%", tint: tint) { v in app.editLane(nil, "vel") { $0.velocity = v } } }.card() }
                FeelCard()
            }.padding(.bottom, 12) }.frame(width: 300)
        }.padding(.horizontal, 14)
    }
    private func hit(_ l: Lane) { if let t = app.trackID, let p = l.steps.first?.notes.first?.pitch { app.engine.audition(t, p, 0.85) } }
}
