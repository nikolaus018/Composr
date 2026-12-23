import SwiftUI
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine

struct RootView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        ZStack {
            Look.desk.ignoresSafeArea()
            if app.isOpen {
                VStack(spacing: 0) {
                    TopBar()
                    SongStrip()
                    if app.compare != nil { CompareBar() }
                    HStack(spacing: 0) {
                        Group { switch app.screen { case .write: WriteView(); case .arrange: ArrangeView(); case .mix: MixView(); case .versions: VersionsView() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        if app.browser { SoundBrowser().frame(width: 330).transition(.move(edge: .trailing)) }
                    }
                    if app.keysOpen || app.entry == .notes { PianoKeys().frame(height: 104) }
                }.ignoresSafeArea(.container, edges: .top).disabled(app.showStart).animation(.easeOut(duration: 0.16), value: app.browser).animation(.easeOut(duration: 0.16), value: app.keysOpen)
            }
            if app.showStart { StartView() }
            if app.palette { Palette() }
            if let n = app.notice {
                VStack { Spacer(); HStack(spacing: 12) { Text(n).font(.system(size: 13)).foregroundStyle(Look.text); Button("OK") { app.notice = nil }.buttonStyle(Soft(compact: true)) }.padding(.horizontal, 16).padding(.vertical, 10).background(Look.raised, in: RoundedRectangle(cornerRadius: 10)).shadow(color: .black.opacity(0.4), radius: 14, y: 4).padding(.bottom, app.keysOpen ? 124 : 24) }
                    .task(id: n) { try? await Task.sleep(for: .seconds(6)); if app.notice == n { app.notice = nil } }.transition(.opacity)
            }
            if let l = app.learn { VStack { HStack(spacing: 12) { Text("Move a knob or slider on your controller to use it for \(l.hasPrefix("macro") ? "this control" : l).").font(.system(size: 13)); Button("Cancel") { app.learn = nil }.buttonStyle(Soft(compact: true)) }.card().padding(.top, 60); Spacer() } }
        }
        .sheet(isPresented: $app.exporting) { ExportView().environment(app).preferredColorScheme(.dark) }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in
            for i in items { _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in u.pathExtension == "composr" ? app.open(u) : app.importAudio(u) } } } }; return true
        }
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        HStack(spacing: 14) {
            Spacer().frame(width: 62)   // window buttons
            VStack(alignment: .leading, spacing: 1) {
                Text(app.song.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(app.history.head == "main" ? "Main version" : app.history.head).font(.system(size: 10.5)).foregroundStyle(Look.dim).lineLimit(1)
            }.frame(minWidth: 70, maxWidth: 130, alignment: .leading)
            Picks(items: Screen.allCases.map { ($0, $0.title) }, value: app.screen) { app.screen = $0 }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Button { app.rewind() } label: { Image(systemName: "backward.end.fill") }.buttonStyle(Soft()).help("Go to start (Return)").accessibilityLabel("Go to start")
                Button { app.togglePlay() } label: { Image(systemName: app.playing ? "stop.fill" : "play.fill").frame(width: 22) }.buttonStyle(Soft(on: app.playing)).help("Play or stop (Space)").accessibilityLabel(app.playing ? "Stop" : "Play")
                Button { app.record() } label: { Image(systemName: "circle.fill").foregroundStyle(app.recording != nil ? Color.white : Look.rec) }.buttonStyle(Soft(on: app.recording != nil, tint: Look.rec)).help("Record on this track (R)").accessibilityLabel("Record")
                Button { app.toggleLoop() } label: { Label(app.loopSection ? "Section" : "Song", systemImage: app.loopSection ? "repeat" : "arrow.right").frame(width: 74) }.buttonStyle(Soft()).help(app.loopSection ? "Looping this section. Click to play the whole song (L)" : "Playing the whole song. Click to loop this section (L)")
                Button { app.metronome.toggle() } label: { Image(systemName: "metronome") }.buttonStyle(Soft(on: app.metronome)).help("Metronome (M)").accessibilityLabel("Metronome")
                Position()
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                TempoField(); KeyMenu(); MeterMenu()
                Button { app.undo() } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(Soft()).disabled(!app.canUndo).help("Undo").accessibilityLabel("Undo")
                Button { app.palette = true } label: { Image(systemName: "magnifyingglass") }.buttonStyle(Soft()).help("Find anything (⌘K)").accessibilityLabel("Find anything")
                Button { app.browser.toggle() } label: { Text("Sounds") }.buttonStyle(Soft(on: app.browser)).fixedSize().help("Browse sounds (B)")
                MasterMeter()
            }
        }.padding(.horizontal, 12).frame(height: 52).background(Look.panel).overlay(alignment: .bottom) { Look.line.frame(height: 1) }
    }
}
struct Position: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 20)) { _ in
            let b = app.engine.beat(), bar = app.song.barLength, neg = b < -0.001, x = max(0, b + 0.003), k = Int(x / bar), q = Int(x.truncatingRemainder(dividingBy: bar))
            Text(neg ? "\(Int(b.rounded(.down)))" : "\(k + 1).\(q + 1)").font(.system(size: 17, weight: .semibold).monospacedDigit()).foregroundStyle(app.recording != nil ? Look.rec : Look.now).frame(width: 58).accessibilityLabel("Position, bar \(k + 1) beat \(q + 1)")
        }
    }
}
struct TempoField: View {
    @Environment(AppModel.self) private var app
    @State private var taps: [Date] = []
    var body: some View {
        HStack(spacing: 3) {
            Field(value: String(format: app.song.tempo == app.song.tempo.rounded() ? "%.0f" : "%.1f", app.song.tempo), width: 48) { t in guard let v = Double(t.replacingOccurrences(of: ",", with: ".")), (20...300).contains(v) else { return false }; app.edit("tempo") { $0.tempo = v }; return true }
            Button("bpm") { let n = Date(); taps = taps.filter { n.timeIntervalSince($0) < 3 } + [n]; if taps.count >= 4 { let v = 60 * Double(taps.count - 1) / n.timeIntervalSince(taps[0]); app.edit("tempo") { $0.tempo = min(300, max(20, v.rounded())) } } }.buttonStyle(Plain()).font(.system(size: 11)).foregroundStyle(Look.dim).fixedSize().help("Click four times in time to set the tempo")
        }.accessibilityLabel("Tempo")
    }
}
struct KeyMenu: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Menu {
            Menu("Tonic") { ForEach(0..<12, id: \.self) { i in Button(Pitch.className(i, flats: [1, 3, 8, 10].contains(i))) { set(Key(i, app.song.key.scale)) } } }
            Menu("Scale") { ForEach(Scale.allCases, id: \.self) { s in Button(s.title.capitalized) { set(Key(app.song.key.tonic, s)) } } }
            Divider()
            Button("Move the song up a semitone") { transpose(1) }; Button("Move the song down a semitone") { transpose(-1) }
        } label: { Text(app.song.key.name) }.menuStyle(.button).buttonStyle(Soft()).fixedSize().help("Key")
    }
    private func set(_ k: Key) { app.edit { $0.key = k } }
    /// Moves chords, written notes and the key together.
    private func transpose(_ n: Int) {
        app.edit { s in
            func lanes(_ l: inout [Lane], _ drums: Bool) { if drums { return }; for i in l.indices { for k in l[i].steps.indices { l[i].steps[k].over = l[i].steps[k].over?.transposed(n); for q in l[i].steps[k].notes.indices { l[i].steps[k].notes[q].pitch += n } } } }
            s.key = Key(s.key.tonic + n, s.key.scale)
            for i in s.sections.indices { s.sections[i].chords = s.sections[i].chords.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }; for (t, var p) in s.sections[i].parts { lanes(&p.lanes, s.track(t)?.kind == .drums || s.track(t)?.sound?.sampler?.slices.isEmpty == false); s.sections[i].parts[t] = p } }
            for i in s.arrangement.indices { s.arrangement[i].variation.chords = s.arrangement[i].variation.chords?.map { ChordEvent(beat: $0.beat, chord: $0.chord.transposed(n)) }; for (t, var p) in s.arrangement[i].variation.parts where s.track(t)?.kind != .drums { lanes(&p.added, false); for (l, var q) in p.lanes { if var st = q.steps { for k in st.indices { st[k].over = st[k].over?.transposed(n); for z in st[k].notes.indices { st[k].notes[z].pitch += n } }; q.steps = st }; p.lanes[l] = q }; s.arrangement[i].variation.parts[t] = p } }
        }
    }
}
struct MeterMenu: View {
    @Environment(AppModel.self) private var app
    var body: some View { Menu { ForEach([(4, 4), (3, 4), (2, 4), (5, 4), (7, 4), (6, 8), (7, 8), (9, 8), (12, 8)], id: \.0.description) { a in Button("\(a.0)/\(a.1)") { app.edit { $0.meterTop = a.0; $0.meterBottom = a.1 } } } } label: { Text("\(app.song.meterTop)/\(app.song.meterBottom)") }.menuStyle(.button).buttonStyle(Soft()).fixedSize().help("Time signature") }
}
struct MasterMeter: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let _ = app.song.tracks.count
        Meter(strip: app.engine.currentPlan()?.strip(app.song.master?.id ?? ""), horizontal: true).frame(width: 74, height: 10).help(String(format: "Processor load %.0f%%", app.engine.renderer.load.value * 100))
    }
}
struct CompareBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 12) {
            Text("Comparing").label()
            Picks(items: [(false, "Now"), (true, app.compare?.name.prefix(40).description ?? "")], value: app.hearingOther) { if $0 != app.hearingOther { app.flip() } }
            Text("Press C to switch while it plays").label()
            Spacer()
            Button("Use the other version") { app.adoptCompared() }.buttonStyle(Soft()); Button("Done") { app.endCompare() }.buttonStyle(Soft())
        }.padding(.horizontal, 14).frame(height: 40).background(Look.raised)
    }
}

/// The song from left to right. Always visible; choosing a block opens it below.
struct SongStrip: View {
    @Environment(AppModel.self) private var app
    @State private var dragging: ID?
    @State private var dropAt: Int?
    var body: some View {
        let song = app.song, unused = song.sections.filter { s in !song.arrangement.contains { $0.section == s.id } }
        HStack(spacing: 8) {
            GeometryReader { g in
                let total = max(1, song.totalBeats), gaps = CGFloat(max(0, song.arrangement.count - 1)) * 3, unit = max((g.size.width - gaps) / total, 64 / (song.barLength * 4))
                ScrollView(.horizontal, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 3) {
                            ForEach(Array(song.arrangement.enumerated()), id: \.1.id) { i, u in
                                if let s = song.effective(u) { Block(use: u, section: s, width: max(30, song.length(of: s) * unit), marked: dropAt == i).onDrag { dragging = u.id; return NSItemProvider(object: u.id as NSString) }
                                    .onDrop(of: [.text], delegate: Reorder(index: i, dragging: $dragging, at: $dropAt, app: app)) }
                            }
                        }
                        if !app.loopSection || app.playing { StripPlayhead(unit: unit).allowsHitTesting(false) }
                    }
                }
            }
            if !unused.isEmpty { Menu("Unused") { ForEach(unused) { s in Button("Add \(s.name) to the song") { app.place(section: s.id) } } }.menuStyle(.button).buttonStyle(Soft()).fixedSize() }
            Menu { Button("New empty section") { app.addSection() }; Button("New section from this one") { app.addSection(copying: true) }; Divider(); ForEach(song.sections) { s in Button("Repeat \(s.name)") { app.place(section: s.id) } } } label: { Image(systemName: "plus") }.menuStyle(.button).buttonStyle(Soft()).menuIndicator(.hidden).fixedSize().help("Add to the song").accessibilityLabel("Add to the song")
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(height: 60).background(Look.desk).overlay(alignment: .bottom) { Look.line.frame(height: 1) }
    }
    struct Block: View {
        @Environment(AppModel.self) private var app
        var use: SectionUse, section: SongSection, width: CGFloat, marked: Bool
        var body: some View {
            let on = app.useID == use.id, c = Look.hue(section.color), sib = app.sectionID == use.section && !app.onlyHere
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) { Text(section.name).font(.system(size: 12, weight: .semibold)).lineLimit(1); if !use.variation.isEmpty { Circle().fill(on ? Color.black.opacity(0.6) : c).frame(width: 5, height: 5).help("Has its own changes") } }
                Text("\(section.bars) bar\(section.bars == 1 ? "" : "s")" + (use.variation.transpose != 0 ? String(format: "  %+d", use.variation.transpose) : "")).font(.system(size: 10)).opacity(0.7).lineLimit(1)
            }.padding(.horizontal, 8).frame(width: width, height: 42, alignment: .leading).foregroundStyle(on ? Color.black.opacity(0.85) : Look.text)
                .background(on ? c : c.opacity(sib ? 0.36 : 0.2), in: RoundedRectangle(cornerRadius: 7)).overlay(alignment: .leading) { if marked { Look.now.frame(width: 3) } }.contentShape(Rectangle())
                .onTapGesture { app.select(use: use.id) }.accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { app.select(use: use.id) }
                .contextMenu {
                    Button("Repeat") { app.duplicateUse(use.id) }; Button("Remove from song") { app.removeUse(use.id) }; Divider()
                    Menu("Transpose this block") { ForEach([-5, -3, -2, -1, 0, 1, 2, 3, 5], id: \.self) { n in Button(n == 0 ? "None" : String(format: "%+d semitones", n)) { app.edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == use.id }) { s.arrangement[i].variation.transpose = n } } } } }
                    if !use.variation.isEmpty { Button("Make this its own section") { app.makeSeparate(use.id) }; Button("Remove this block's changes") { app.edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == use.id }) { s.arrangement[i].variation = Variation() } } } }
                    Divider(); Button("Delete section \(section.name) everywhere") { app.deleteSection(use.section) }
                }
        }
    }
    struct Reorder: DropDelegate {
        var index: Int; @Binding var dragging: ID?; @Binding var at: Int?; var app: AppModel
        func dropEntered(info: DropInfo) { at = index }
        func dropExited(info: DropInfo) { if at == index { at = nil } }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
        func performDrop(info: DropInfo) -> Bool { if let d = dragging { app.moveUse(d, to: index) }; dragging = nil; at = nil; return true }
    }
}
struct StripPlayhead: View {
    @Environment(AppModel.self) private var app
    var unit: CGFloat
    var body: some View {
        TimelineView(.animation(paused: !app.playing)) { _ in
            let b = app.engine.beat(), base = app.loopSection ? app.useID.flatMap { app.song.startBeat(of: $0) } ?? 0 : 0
            let x = position(base + max(0, b))
            RoundedRectangle(cornerRadius: 1).fill(Look.text).frame(width: 2, height: 42).offset(x: x)
        }
    }
    private func position(_ b: Double) -> CGFloat {
        var at = 0.0, n: CGFloat = 0
        for u in app.song.arrangement { let l = app.song.section(u.section).map(app.song.length) ?? 0; if b < at + l { break }; at += l; n += 1 }
        return b * unit + n * 3
    }
}

struct PianoKeys: View {
    @Environment(AppModel.self) private var app
    @State private var pressed: Int?
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(app.entry == .notes ? "Entering notes" : "Keyboard").heading()
                Text(app.entry == .notes ? "Tab adds a rest. Return when done." : "Letters A to ' play notes. Z and X change octave.").font(.system(size: 11)).foregroundStyle(Look.dim).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(spacing: 4) { Button { app.octave = max(12, app.octave - 12) } label: { Image(systemName: "chevron.left") }.buttonStyle(Soft(compact: true)).accessibilityLabel("Octave down"); Text(Pitch.name(app.octave)).readout().frame(width: 30); Button { app.octave = min(96, app.octave + 12) } label: { Image(systemName: "chevron.right") }.buttonStyle(Soft(compact: true)).accessibilityLabel("Octave up"); Button("Close") { app.endEntry(); app.keysOpen = false }.buttonStyle(Soft(compact: true)) }
            }.frame(width: 190, alignment: .leading)
            GeometryReader { g in
                let lo = 24, hi = 107, white = (lo...hi).filter { ![1, 3, 6, 8, 10].contains($0 % 12) }, w = g.size.width / CGFloat(white.count), h = g.size.height
                Canvas { c, s in
                    let tint = Look.hue(app.track?.color ?? 0), key = app.song.key
                    for (i, p) in white.enumerated() {
                        let r = CGRect(x: CGFloat(i) * w + 0.5, y: 0, width: w - 1, height: h)
                        c.fill(Path(roundedRect: r, cornerRadii: .init(bottomLeading: 3, bottomTrailing: 3)), with: .color(app.sounding[p] != nil ? tint : Color(white: key.contains(p) ? 0.9 : 0.72)))
                        if p % 12 == 0 { c.draw(Text(Pitch.name(p)).font(.system(size: 9)).foregroundColor(.black.opacity(0.5)), at: CGPoint(x: r.midX, y: h - 8)) }
                        let n = p - app.octave; if n >= 0, n < 18 { c.draw(Text(Keys.labels[n]).font(.system(size: 10, weight: .semibold)).foregroundColor(.black.opacity(0.65)), at: CGPoint(x: r.midX, y: h - 22)) }
                    }
                    for p in lo...hi where [1, 3, 6, 8, 10].contains(p % 12) {
                        let i = white.firstIndex { $0 > p }!, r = CGRect(x: CGFloat(i) * w - w * 0.3, y: 0, width: w * 0.6, height: h * 0.6)
                        c.fill(Path(roundedRect: r, cornerRadii: .init(bottomLeading: 2.5, bottomTrailing: 2.5)), with: .color(app.sounding[p] != nil ? tint : Color(white: key.contains(p) ? 0.17 : 0.3)))
                        let n = p - app.octave; if n >= 0, n < 18 { c.draw(Text(Keys.labels[n]).font(.system(size: 9, weight: .semibold)).foregroundColor(.white.opacity(0.8)), at: CGPoint(x: r.midX, y: h * 0.6 - 9)) }
                    }
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    let i = min(white.count - 1, max(0, Int(d.location.x / w)))
                    var p = white[i]
                    if d.location.y < h * 0.6 { let f = d.location.x / w - CGFloat(i); if f < 0.3, [1, 3, 6, 8, 10].contains((p - 1) % 12) { p -= 1 } else if f > 0.7, [1, 3, 6, 8, 10].contains((p + 1) % 12) { p += 1 } }
                    if p != pressed { if let q = pressed { app.up(q) }; pressed = p; app.down(p, min(1, 0.45 + 0.55 * d.location.y / h)) }
                }.onEnded { _ in if let q = pressed { app.up(q) }; pressed = nil }).accessibilityLabel("Piano keyboard")
            }
        }.padding(10).background(Look.panel).overlay(alignment: .top) { Look.line.frame(height: 1) }
    }
}
