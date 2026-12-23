import SwiftUI
import ComposrCore
import ComposrEngine

private let headW: CGFloat = 232

/// The whole song: sections across, tracks down, chords along the top.
struct SongCanvas: View {
    @Environment(AppModel.self) private var app
    @State private var scrollX: CGFloat = 0
    @State private var zoom = 1.0
    @State private var chordAt: ChordSpot?
    struct ChordSpot: Equatable, Identifiable { var use: ID, beat: Double; var id: String { "\(use)\(beat)" } }
    struct Block: Identifiable { var use: SectionUse, section: SongSection, start: Double, length: Double; var id: ID { use.id } }
    private var blocks: [Block] { var at = 0.0; return app.song.arrangement.compactMap { u in guard let s = app.song.effective(u) else { return nil }; let l = app.song.length(of: s); defer { at += l }; return Block(use: u, section: s, start: at, length: l) } }

    var body: some View {
        let blocks = blocks, tracks = app.song.tracks.filter { $0.kind != .master && $0.kind != .bus }, total = max(1, blocks.last.map { $0.start + $0.length } ?? 1)
        GeometryReader { g in
            let room = g.size.width - headW - 58, unit = max(room / total, 34 / app.song.barLength) * zoom, width = total * unit
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack { Text("Song").heading(); Spacer(); if width > room + 1 || zoom > 1 { Button { zoom = max(1, zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(Soft(compact: true)).accessibilityLabel("Zoom out") }; Button { zoom = min(8, zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(Soft(compact: true)).accessibilityLabel("Zoom in") }.padding(.leading, 14).padding(.trailing, 10).frame(width: headW)
                    ZStack(alignment: .topLeading) { ForEach(blocks) { b in header(b, unit) } }.frame(width: width, height: 44, alignment: .topLeading).offset(x: -scrollX).frame(width: min(room, width), alignment: .leading).clipped()
                    addSection.padding(.leading, 8); Spacer(minLength: 0)
                }.frame(height: 50)
                HStack(spacing: 0) {
                    HStack { Text("Chords").label(); Spacer(); ProgressionMenu() }.padding(.leading, 14).padding(.trailing, 10).frame(width: headW)
                    ZStack(alignment: .topLeading) { ForEach(blocks) { b in chords(b, unit) } }.frame(width: width, height: 30, alignment: .topLeading).offset(x: -scrollX).frame(width: min(room, width), alignment: .leading).clipped()
                    Spacer(minLength: 0)
                }.frame(height: 34)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 0) {
                            VStack(spacing: 4) { ForEach(tracks) { TrackHead(track: $0) } }.frame(width: headW)
                            ScrollView(.horizontal) {
                                ZStack(alignment: .topLeading) {
                                    VStack(alignment: .leading, spacing: 4) { ForEach(tracks) { t in ZStack(alignment: .topLeading) { ForEach(blocks) { b in Cell(track: t, use: b.use, section: b.section).frame(width: b.length * unit - 4, height: 54).offset(x: b.start * unit) } }.frame(width: width, height: 54, alignment: .topLeading) } }
                                    playhead(blocks, unit)
                                }
                            }.scrollDisabled(width <= room + 1).onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in scrollX = x }.frame(width: min(room, width))
                        }
                        AddRow(first: tracks.isEmpty).padding(.leading, 14).padding(.top, 8).padding(.bottom, 12)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.background(Look.desk)
    }

    private var addSection: some View {
        Menu {
            Button("New section with the same parts") { app.addSection(copying: true) }; Button("New empty section") { app.addSection() }
            Divider(); ForEach(app.song.sections) { s in Button("\(s.name) again") { app.place(section: s.id) } }
        } label: { Image(systemName: "plus") }.menuStyle(.button).buttonStyle(Soft()).menuIndicator(.hidden).fixedSize().help("Add a section").accessibilityLabel("Add a section")
    }
    private func header(_ b: Block, _ unit: CGFloat) -> some View {
        let on = app.useID == b.id, c = Look.hue(b.section.color)
        return SectionHead(use: b.use, section: b.section, on: on, tint: c).frame(width: b.length * unit - 4, height: 40).offset(x: b.start * unit, y: 5)
    }
    private func chords(_ b: Block, _ unit: CGFloat) -> some View {
        let ch = b.section.chords.sorted { $0.beat < $1.beat }, flats = app.song.key.prefersFlats
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5).fill(Look.well).contentShape(Rectangle()).onTapGesture { p in app.select(use: b.id); chordAt = ChordSpot(use: b.id, beat: (p.x / unit).rounded(.down)) }
            if ch.isEmpty, b.length * unit > 150 { Text("Click to add chords").font(.system(size: 11.5)).foregroundStyle(Look.faint).padding(.leading, 9).frame(height: 28).allowsHitTesting(false) }
            ForEach(Array(ch.enumerated()), id: \.1.beat) { i, e in
                let end = i + 1 < ch.count ? ch[i + 1].beat : b.length, w = (end - e.beat) * unit - 3
                Button { app.select(use: b.id); chordAt = ChordSpot(use: b.id, beat: e.beat) } label: { Text(e.chord.symbol(flats: flats)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Look.text).padding(.horizontal, 6).frame(width: max(12, w), height: 24, alignment: .leading).background(Look.raised, in: RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle()) }.buttonStyle(Plain()).offset(x: e.beat * unit + 1.5, y: 2)
            }
            if let s = chordAt, s.use == b.id { Color.clear.frame(width: 4, height: 28).offset(x: s.beat * unit + 8).popover(isPresented: Binding(get: { chordAt == s }, set: { if !$0, chordAt == s { chordAt = nil } }), arrowEdge: .bottom) {
                ChordEditor(beat: s.beat, current: ch.first { abs($0.beat - s.beat) < 0.01 }?.chord, previous: ch.last { $0.beat < s.beat - 0.01 }?.chord ?? ch.last?.chord) { chordAt = nil } } }
        }.frame(width: b.length * unit - 4, height: 28).offset(x: b.start * unit)
    }
    private func playhead(_ blocks: [Block], _ unit: CGFloat) -> some View {
        TimelineView(.animation(paused: !app.playing)) { _ in
            let b = app.engine.beat(), base = app.loopSection ? blocks.first { $0.id == app.useID }?.start ?? 0 : 0
            if b >= 0, !(app.openEnded && app.recording != nil) { Rectangle().fill(Look.head).frame(width: 1.5).offset(x: (base + b) * unit - 0.75) }
        }.allowsHitTesting(false)
    }
}

struct SectionHead: View {
    @Environment(AppModel.self) private var app
    var use: SectionUse, section: SongSection, on: Bool, tint: Color
    @State private var renaming = false
    var body: some View {
        let copies = app.song.arrangement.filter { $0.section == use.section }.count
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(section.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text("\(section.bars) bar\(section.bars == 1 ? "" : "s")" + (use.variation.transpose != 0 ? String(format: ", %+d", use.variation.transpose) : "") + (use.variation.isEmpty ? "" : ", changed")).font(.system(size: 10.5)).opacity(0.75).lineLimit(1)
            }
            Spacer(minLength: 0)
            if on {
                if copies > 1 { Menu { Button { app.onlyHere = false } label: { Label("Change every \(app.song.section(use.section)?.name ?? "copy") together", systemImage: app.onlyHere ? "" : "checkmark") }; Button { app.onlyHere = true } label: { Label("Change only this one", systemImage: app.onlyHere ? "checkmark" : "") }; Divider(); Button("Make this a separate section") { app.makeSeparate(use.id) } } label: { Label(app.onlyHere ? "This one" : "All \(copies)", systemImage: app.onlyHere ? "1.square" : "link").font(.system(size: 11, weight: .medium)) }.menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().help("This section appears \(copies) times. Choose whether your changes apply to all of them.") }
                Menu { items } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().accessibilityLabel("Section options")
            }
        }.padding(.leading, 9).padding(.trailing, 5).frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(on ? Color.white : Look.text).tint(on ? .white : .accentColor).background(on ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.22)), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
            .onTapGesture(count: 2) { app.select(use: use.id); renaming = true }.simultaneousGesture(TapGesture().onEnded { if !on { app.select(use: use.id) } })
            .contextMenu { items }.accessibilityElement(children: .contain).accessibilityLabel(section.name)
            .popover(isPresented: $renaming, arrowEdge: .bottom) { VStack(alignment: .leading, spacing: 8) { Text("Section name").label(); Field(value: section.name, width: 200, big: true) { n in guard !n.isEmpty else { return false }; app.editSection { $0.name = n }; renaming = false; return true } }.padding(12) }
    }
    @ViewBuilder private var items: some View {
        Button("Play from here") { app.select(use: use.id); app.play(from: app.loopSection ? 0 : app.song.startBeat(of: use.id)) }
        Button("Rename…") { app.select(use: use.id); renaming = true }
        Menu("Length") { ForEach([1, 2, 4, 8, 12, 16, 32], id: \.self) { n in Button("\(n) bar\(n == 1 ? "" : "s")") { app.select(use: use.id); app.setBars(n) } }; Divider(); Button("Double it, repeating the parts") { app.select(use: use.id); app.doubleSection() } }
        Divider()
        Button("Repeat") { app.duplicateUse(use.id) }; Button("Move earlier") { move(-1) }; Button("Move later") { move(1) }; Button("Remove from the song") { app.removeUse(use.id) }
        Divider()
        Menu("Raise or lower this one") { ForEach([-5, -3, -2, -1, 0, 1, 2, 3, 5], id: \.self) { n in Button(n == 0 ? "As written" : String(format: "%+d semitones", n)) { app.edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == use.id }) { s.arrangement[i].variation.transpose = n } } } } }
        Menu("Tempo here") { Button("Same as the song") { tempo(nil) }; ForEach([-20, -10, -5, 5, 10, 20], id: \.self) { d in Button(String(format: "%.0f bpm (%+d)", app.song.tempo + Double(d), d)) { tempo(app.song.tempo + Double(d)) } }; Button("Half time") { tempo(app.song.tempo / 2) } }
        if !use.variation.isEmpty { Button("Undo this one's own changes") { app.edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == use.id }) { s.arrangement[i].variation = Variation() } } } }
    }
    private func move(_ d: Int) { if let i = app.song.arrangement.firstIndex(where: { $0.id == use.id }) { app.moveUse(use.id, to: i + d) } }
    private func tempo(_ t: Double?) { app.select(use: use.id); app.editSection { $0.tempo = t } }
}
struct TrackHead: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let on = app.trackID == track.id, tint = Look.hue(track.color)
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 5, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).foregroundStyle(track.mute ? Look.faint : Look.text)
                MiniFader(db: track.volume, tint: tint) { v in app.editTrack(track.id, "vol") { $0.volume = v } }.frame(height: 12)
            }
            Meter(strip: app.engine.currentPlan()?.strip(track.id)).frame(width: 7, height: 34)
            VStack(spacing: 3) {
                Button { app.editTrack(track.id) { $0.mute.toggle() } } label: { Image(systemName: track.mute ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 10)).frame(width: 18, height: 13) }.buttonStyle(Tiny(on: track.mute, tint: Look.rec)).help(track.mute ? "Unmute" : "Mute").accessibilityLabel("Mute \(track.name)")
                Button { app.editTrack(track.id) { $0.solo.toggle() } } label: { Image(systemName: "headphones").font(.system(size: 10)).frame(width: 18, height: 13) }.buttonStyle(Tiny(on: track.solo, tint: Look.now)).help("Hear only this").accessibilityLabel("Solo \(track.name)")
            }
        }.padding(.leading, 12).padding(.trailing, 8).frame(height: 54).background(on ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear)).contentShape(Rectangle()).onTapGesture { app.trackID = track.id }
            .contextMenu {
                Button("Duplicate") { app.duplicateTrack(track.id) }; Button("Move up") { app.moveTrack(track.id, by: -1) }; Button("Move down") { app.moveTrack(track.id, by: 1) }
                Menu("Colour") { ForEach(0..<10, id: \.self) { i in Button(Look.hueNames[i]) { app.editTrack(track.id) { $0.color = i } } } }
                Divider(); Button("Delete \(track.name)") { app.deleteTrack(track.id) }
            }.accessibilityElement(children: .contain).accessibilityLabel(track.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct MiniFader: View {
    var db: Double, tint: Color, set: (Double) -> Void
    var body: some View { Slider(value: Binding(get: { Fader.pos(db) }, set: { set(Fader.db($0)) }), in: 0...1).controlSize(.mini).labelsHidden().help(String(format: "Volume %+.1f dB", db)).accessibilityLabel("Volume").accessibilityValue(String(format: "%.1f decibels", db)) }
}

/// One track in one section.
struct Cell: View {
    @Environment(AppModel.self) private var app
    var track: Track, use: SectionUse, section: SongSection
    @State private var hover = false
    var body: some View {
        let p = section.parts[track.id], empty = p == nil || p!.isEmpty, off = p?.muted == true, tint = Look.hue(track.color), here = app.useID == use.id, on = here && app.trackID == track.id
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 6).fill(empty ? Look.panel.opacity(0.45) : tint.opacity(off ? 0.05 : on ? 0.26 : here ? 0.17 : 0.11))
            if let p, !empty { PartPreview(part: p, track: track, context: SectionContext(song: app.song, section: section, transpose: use.variation.transpose), song: app.song, tint: tint, dim: off || track.mute) }
            if on, app.recording == .audio { Waveform(peaks: app.liveTape, tint: Look.rec).padding(.vertical, 5) }
            if !empty, hover || off { Button { app.toggle(track.id, in: use.id) } label: { Image(systemName: off ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 10)).frame(width: 16, height: 12) }.buttonStyle(Tiny(on: off, tint: Look.rec)).padding(4).help(off ? "Bring \(track.name) back in \(section.name)" : "Leave \(track.name) out of this \(section.name)").accessibilityLabel(off ? "Bring back" : "Leave out") }
        }.clipShape(RoundedRectangle(cornerRadius: 6)).overlay { if on { RoundedRectangle(cornerRadius: 6).strokeBorder(tint, lineWidth: 1.6) } }.contentShape(Rectangle()).onHover { hover = $0 }
            .onTapGesture { if !here { app.select(use: use.id) }; app.trackID = track.id }
            .contextMenu {
                if !empty { Button(off ? "Bring back here" : "Leave out here") { app.toggle(track.id, in: use.id) }; Menu("Copy to") { ForEach(app.song.sections.filter { $0.id != use.section }) { s in Button(s.name) { app.edit { d in if let i = d.sectionIndex(s.id) { d.sections[i].parts[track.id] = p } } } } }; Button("Clear") { app.select(use: use.id); app.editPart(track.id) { q, _ in q.lanes = []; q.clips = []; q.automation = [] } } } else if let src = app.song.sections.first(where: { $0.id != use.section && $0.parts[track.id]?.isEmpty == false }) { Button("Copy from \(src.name)") { app.select(use: use.id); app.editPart(track.id) { q, _ in q = src.parts[track.id]! } } }
            }.accessibilityElement(children: .contain).accessibilityLabel("\(track.name) in \(section.name)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { app.select(use: use.id); app.trackID = track.id }
    }
}

struct AddRow: View {
    @Environment(AppModel.self) private var app
    var first: Bool
    var body: some View {
        Menu { ForEach(Add.allCases, id: \.self) { a in Button { app.add(a) } label: { Label(a.rawValue, systemImage: a.icon) } }; Divider(); Button("Empty Instrument") { app.addTrack(.instrument) }; Button("Import Audio…") { app.importPanel() }; Button("Instrument from Audio File…") { app.importPanel(asSampler: true) }; Button("Effects Bus") { app.addTrack(.bus); app.screen = .mix } } label: { Label("Add Track", systemImage: "plus") }.fixedSize()
    }
}
