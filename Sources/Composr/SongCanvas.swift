import SwiftUI
import ComposrCore
import ComposrEngine

private let headW: CGFloat = 190

/// The whole song: sections across, tracks down, chords along the top.
struct SongCanvas: View {
    @Environment(AppModel.self) private var app
    @State private var scrollX: CGFloat = 0
    @State private var zoom = 1.0
    @State private var pinch: (zoom: Double, x: CGFloat, at: CGFloat)?
    @State private var pos = ScrollPosition()
    @State private var held: (id: ID, x: CGFloat)?
    @State private var chordAt: ChordSpot?
    struct ChordSpot: Equatable, Identifiable { var use: ID, beat: Double; var id: String { "\(use)\(beat)" } }
    struct Block: Identifiable { var use: SectionUse, section: SongSection, start: Double, length: Double; var id: ID { use.id } }
    private var blocks: [Block] { var at = 0.0; return app.song.arrangement.compactMap { u in guard let s = app.song.effective(u) else { return nil }; let l = app.song.length(of: s); defer { at += l }; return Block(use: u, section: s, start: at, length: l) } }

    var body: some View {
        let blocks = blocks, tracks = app.song.tracks.filter { $0.kind != .master && $0.kind != .bus }, total = max(1, blocks.last.map { $0.start + $0.length } ?? 1)
        GeometryReader { g in
            let room = g.size.width - headW - 58, unit = max(room / total, 34 / app.song.barLength) * zoom, width = total * unit, size = chordSize(blocks, unit)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: headW)
                    ZStack(alignment: .topLeading) { ForEach(blocks) { b in header(b, unit, blocks) }; if let h = held { let k = slot(blocks, unit, h), rest = blocks.filter { $0.id != h.id }, x = k < rest.count ? rest[k].start : rest.last.map { $0.start + $0.length } ?? 0; Capsule().fill(Color.accentColor).frame(width: 3, height: 26).offset(x: x * unit - 3, y: 1) } }.frame(width: width, height: 28, alignment: .topLeading).offset(x: -scrollX).frame(width: min(room, width), alignment: .leading).clipped()
                    addSection.padding(.leading, 4); Spacer(minLength: 0)
                }.frame(height: 30).padding(.top, 8)
                if app.showChords || blocks.contains(where: { !$0.section.chords.isEmpty }) {
                    HStack(spacing: 0) {
                        HStack { Text("Chords").font(.callout).foregroundStyle(.secondary); Spacer(); ProgressionMenu() }.padding(.leading, 16).padding(.trailing, 8).frame(width: headW)
                        ZStack(alignment: .topLeading) { ForEach(blocks) { b in chords(b, unit, size) } }.frame(width: width, height: 26, alignment: .topLeading).offset(x: -scrollX).frame(width: min(room, width), alignment: .leading).clipped()
                        Spacer(minLength: 0)
                    }.frame(height: 30)
                }
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 0) {
                            VStack(spacing: 4) { ForEach(tracks) { TrackHead(track: $0) } }.frame(width: headW)
                            ScrollView(.horizontal) {
                                ZStack(alignment: .topLeading) {
                                    VStack(alignment: .leading, spacing: 4) { ForEach(tracks) { t in ZStack(alignment: .topLeading) { ForEach(blocks) { b in Cell(track: t, use: b.use, section: b.section).frame(width: b.length * unit - 4, height: 46).offset(x: b.start * unit) } }.frame(width: width, height: 46, alignment: .topLeading) } }
                                    playhead(blocks, unit)
                                }
                            }.scrollPosition($pos).scrollDisabled(width <= room + 1).onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in scrollX = x }.frame(width: min(room, width))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.scrollBounceBehavior(.basedOnSize)
                AddRow().padding(.leading, 16).frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
            }
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.01).onChanged { v in
                // Zoom around the fingers: the beat under them stays put.
                if pinch == nil { pinch = (zoom, scrollX, max(0, v.startLocation.x - headW)) }
                guard let p = pinch else { return }; zoom = min(12, max(1, p.zoom * v.magnification)); pos.scrollTo(x: max(0, (p.x + p.at) * zoom / p.zoom - p.at))
            }.onEnded { _ in pinch = nil })
        }.background(Look.desk)
    }
    /// Where a dragged section would land.
    private func slot(_ blocks: [Block], _ unit: CGFloat, _ h: (id: ID, x: CGFloat)) -> Int {
        guard let b = blocks.first(where: { $0.id == h.id }) else { return 0 }; let mid = b.start * unit + h.x + b.length * unit / 2
        return blocks.filter { $0.id != h.id && ($0.start + $0.length / 2) * unit < mid }.count
    }

    private var addSection: some View {
        Menu {
            Button("New Section with the Same Parts") { app.addSection(copying: true) }; Button("New Empty Section") { app.addSection() }
            Divider(); ForEach(app.song.sections) { s in Button("\(s.name) Again") { app.place(section: s.id) } }
        } label: { Label("Add a Section", systemImage: "plus") }.labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().help("Add a section").accessibilityLabel("Add a section")
    }
    private func header(_ b: Block, _ unit: CGFloat, _ blocks: [Block]) -> some View {
        let on = app.useID == b.id, c = Look.hue(b.section.color)
        return SectionHead(use: b.use, section: b.section, on: on, tint: c).frame(width: b.length * unit - 4, height: 26).offset(x: b.start * unit + (held?.id == b.id ? held!.x : 0), y: 1).zIndex(held?.id == b.id ? 1 : 0).opacity(held?.id == b.id ? 0.85 : 1)
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global).onChanged { d in
                guard blocks.count > 1 else { return }; let was = held.map { slot(blocks, unit, $0) }; held = (b.id, d.translation.width); if let was, let h = held, slot(blocks, unit, h) != was { haptic() }
            }.onEnded { _ in if let h = held { let k = slot(blocks, unit, h); if blocks.firstIndex(where: { $0.id == h.id }) != k { app.moveUse(h.id, to: k); app.select(use: h.id) } }; held = nil })
    }
    /// One text size for every chord, small enough for the tightest one.
    private func chordSize(_ blocks: [Block], _ unit: CGFloat) -> CGFloat {
        let flats = app.song.key.prefersFlats; var s: CGFloat = 12
        for b in blocks { let ch = b.section.chords.sorted { $0.beat < $1.beat }
            for (i, e) in ch.enumerated() { let w = ((i + 1 < ch.count ? ch[i + 1].beat : b.length) - e.beat) * unit - 11; s = min(s, w / (CGFloat(e.chord.symbol(flats: flats).count) * 0.6)) } }
        return max(8, s)
    }
    private func chords(_ b: Block, _ unit: CGFloat, _ size: CGFloat) -> some View {
        let ch = b.section.chords.sorted { $0.beat < $1.beat }, flats = app.song.key.prefersFlats
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5).fill(.quinary).contentShape(Rectangle()).onTapGesture { p in app.select(use: b.id); chordAt = ChordSpot(use: b.id, beat: (p.x / unit).rounded(.down)) }
            if ch.isEmpty, b.length * unit > 150 { Text("Click to add chords").font(.callout).foregroundStyle(.tertiary).padding(.leading, 9).frame(height: 28).allowsHitTesting(false) }
            ForEach(Array(ch.enumerated()), id: \.1.beat) { i, e in
                let end = i + 1 < ch.count ? ch[i + 1].beat : b.length, w = (end - e.beat) * unit - 3
                Button { app.select(use: b.id); chordAt = ChordSpot(use: b.id, beat: e.beat) } label: { Text(e.chord.symbol(flats: flats)).font(.system(size: size)).lineLimit(1).padding(.horizontal, size < 11 ? 3 : 6).frame(width: max(12, w), height: 22, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(Plain()).offset(x: e.beat * unit + 1.5, y: 2)
            }
            if let s = chordAt, s.use == b.id {
                Color.clear.frame(width: 30, height: 26).popover(isPresented: Binding(get: { chordAt == s }, set: { if !$0, chordAt == s { chordAt = nil } }), arrowEdge: .bottom) {
                    ChordEditor(beat: s.beat, current: ch.first { abs($0.beat - s.beat) < 0.01 }?.chord, previous: nil) { chordAt = nil }
                }.offset(x: s.beat * unit).allowsHitTesting(false)
            }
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
            Text(section.name).font(.callout.weight(on ? .semibold : .regular)).lineLimit(1).layoutPriority(1)
            if on, copies > 1 { Menu { Picker("Changes Apply To", selection: Binding(get: { app.onlyHere }, set: { app.onlyHere = $0 })) { Text("All \(copies) Copies").tag(false); Text("Only This One").tag(true) }.pickerStyle(.inline); Divider(); Button("Make a Separate Section") { app.makeSeparate(use.id) } } label: { ViewThatFits { Text(app.onlyHere ? "only this one" : "all \(copies) copies").font(.caption); Image(systemName: app.onlyHere ? "link.badge.plus" : "link").font(.caption) } }.menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).help("This section appears \(copies) times. Choose whether your changes apply to all of them.") }
            Spacer(minLength: 0)
            if on { Menu { items } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().accessibilityLabel("Section options") }
        }.padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(on ? .primary : .secondary).background(on ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.quinary), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            .onTapGesture(count: 2) { app.select(use: use.id); renaming = true }.simultaneousGesture(TapGesture().onEnded { if !on { app.select(use: use.id) } })
            .contextMenu { items }.accessibilityElement(children: .contain).accessibilityLabel(section.name)
            .popover(isPresented: $renaming, arrowEdge: .bottom) { VStack(alignment: .leading, spacing: 8) { Text("Name").font(.headline); Field(value: section.name, width: 200, big: true) { n in guard !n.isEmpty else { return false }; app.editSection { $0.name = n }; renaming = false; return true } }.padding(14) }
    }
    @ViewBuilder private var items: some View {
        Button("Play from Here") { app.select(use: use.id); app.play(from: app.loopSection ? 0 : app.song.startBeat(of: use.id)) }
        Button("Rename…") { app.select(use: use.id); renaming = true }
        Menu("Length") { ForEach([1, 2, 4, 8, 12, 16, 32], id: \.self) { n in Button("\(n) bar\(n == 1 ? "" : "s")") { app.select(use: use.id); app.setBars(n) } }; Divider(); Button("Double It, Repeating the Parts") { app.select(use: use.id); app.doubleSection() } }
        Divider()
        Button("Repeat") { app.duplicateUse(use.id) }; Button("Move Earlier") { move(-1) }; Button("Move Later") { move(1) }; Button("Remove from the Song") { app.removeUse(use.id) }
        Divider()
        Menu("Raise or Lower This One") { ForEach([-5, -3, -2, -1, 0, 1, 2, 3, 5], id: \.self) { n in Button(n == 0 ? "As Written" : String(format: "%+d semitones", n)) { app.edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == use.id }) { s.arrangement[i].variation.transpose = n } } } } }
        Menu("Tempo Here") { Button("Same as the Song") { tempo(nil) }; ForEach([-20, -10, -5, 5, 10, 20], id: \.self) { d in Button(String(format: "%.0f bpm (%+d)", app.song.tempo + Double(d), d)) { tempo(app.song.tempo + Double(d)) } }; Button("Half Time") { tempo(app.song.tempo / 2) } }
        if !use.variation.isEmpty { Button("Undo This One's Own Changes") { app.edit { s in if let i = s.arrangement.firstIndex(where: { $0.id == use.id }) { s.arrangement[i].variation = Variation() } } } }
    }
    private func move(_ d: Int) { if let i = app.song.arrangement.firstIndex(where: { $0.id == use.id }) { app.moveUse(use.id, to: i + d) } }
    private func tempo(_ t: Double?) { app.select(use: use.id); app.editSection { $0.tempo = t } }
}
struct TrackHead: View {
    @Environment(AppModel.self) private var app
    var track: Track
    @State private var hover = false
    @State private var lift: CGFloat?
    var body: some View {
        let on = app.trackID == track.id, tint = Look.hue(track.color)
        HStack(spacing: 9) {
            Image(systemName: icon).font(.body).foregroundStyle(track.mute ? AnyShapeStyle(.tertiary) : AnyShapeStyle(tint)).frame(width: 20)
            Text(track.name).font(.body.weight(on ? .medium : .regular)).lineLimit(1).foregroundStyle(track.mute ? .secondary : .primary); Spacer(minLength: 0)
            if hover || track.mute { Button(track.mute ? "Unmute" : "Mute", systemImage: track.mute ? "speaker.slash.fill" : "speaker.wave.2") { app.editTrack(track.id) { $0.mute.toggle() } }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(track.mute ? .red : .secondary).help(track.mute ? "Unmute" : "Mute") }
            if hover || track.solo { Button("Solo", systemImage: "headphones") { app.editTrack(track.id) { $0.solo.toggle() } }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(track.solo ? .yellow : .secondary).help("Hear only this") }
        }.padding(.leading, 14).padding(.trailing, 10).frame(height: 46).background(on ? AnyShapeStyle(.quinary) : AnyShapeStyle(.clear)).contentShape(Rectangle()).onHover { hover = $0 }.onTapGesture { app.trackID = track.id }
            .offset(y: lift ?? 0).zIndex(lift == nil ? 0 : 1).opacity(lift == nil ? 1 : 0.85)
            .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global).onChanged { d in let was = Int(((lift ?? 0) / 50).rounded()); lift = d.translation.height; if Int((d.translation.height / 50).rounded()) != was { haptic() } }.onEnded { d in let n = Int((d.translation.height / 50).rounded()); lift = nil; if n != 0 { app.moveTrack(track.id, by: n) } })
            .contextMenu {
                Button(track.mute ? "Unmute" : "Mute") { app.editTrack(track.id) { $0.mute.toggle() } }; Button("Solo") { app.editTrack(track.id) { $0.solo.toggle() } }; Divider()
                Button("Duplicate") { app.duplicateTrack(track.id) }; Button("Move Up") { app.moveTrack(track.id, by: -1) }; Button("Move Down") { app.moveTrack(track.id, by: 1) }
                Menu("Color") { ForEach(0..<10, id: \.self) { i in Button(Look.hueNames[i]) { app.editTrack(track.id) { $0.color = i } } } }
                Divider(); Button("Delete", role: .destructive) { app.deleteTrack(track.id) }
            }.accessibilityElement(children: .contain).accessibilityLabel(track.name).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var icon: String { if track.kind == .drums { return "circle.grid.2x2.fill" }; if track.kind == .audio { return "mic.fill" }; let c = track.sound.map { Library.preset($0.preset).category } ?? ""; return ["Keys": "pianokeys", "Organs": "pianokeys", "Guitars": "guitars.fill", "Bass": "guitars.fill", "Pads": "cloud.fill", "Voices": "person.2.fill", "Mallets": "bell.fill", "Plucks": "sparkles", "Leads": "bolt.fill", "Winds": "wind", "Brass": "horn.fill"][c] ?? "music.note" }
}
/// One track in one section.
struct Cell: View {
    @Environment(AppModel.self) private var app
    var track: Track, use: SectionUse, section: SongSection
    @State private var hover = false
    var body: some View {
        let p = section.parts[track.id], empty = p == nil || p!.isEmpty, off = p?.muted == true, tint = Look.hue(track.color), here = app.useID == use.id, on = here && app.trackID == track.id
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(empty ? 0.02 : on ? 0.09 : 0.045))
            if let p, !empty { PartPreview(part: p, track: track, context: SectionContext(song: app.song, section: section, transpose: use.variation.transpose), song: app.song, tint: tint, dim: off || track.mute) }
            if on, app.recording == .audio { Waveform(peaks: app.liveTape, tint: Look.rec).padding(.vertical, 5) }
            if !empty, hover || off { Button { app.toggle(track.id, in: use.id) } label: { Image(systemName: off ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 10)).frame(width: 16, height: 12) }.buttonStyle(Tiny(on: off, tint: Look.rec)).padding(4).help(off ? "Bring \(track.name) back in \(section.name)" : "Leave \(track.name) out of this \(section.name)").accessibilityLabel(off ? "Bring back" : "Leave out") }
        }.clipShape(RoundedRectangle(cornerRadius: 6)).overlay { if on { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1.5) } }.contentShape(Rectangle()).onHover { hover = $0 }
            .onTapGesture { if !here { app.select(use: use.id) }; app.trackID = track.id }
            .contextMenu {
                if !empty { Button(off ? "Bring back here" : "Leave out here") { app.toggle(track.id, in: use.id) }; Menu("Copy to") { ForEach(app.song.sections.filter { $0.id != use.section }) { s in Button(s.name) { app.edit { d in if let i = d.sectionIndex(s.id) { d.sections[i].parts[track.id] = p } } } } }; Button("Clear") { app.select(use: use.id); app.editPart(track.id) { q, _ in q.lanes = []; q.clips = []; q.automation = [] } } } else if let src = app.song.sections.first(where: { $0.id != use.section && $0.parts[track.id]?.isEmpty == false }) { Button("Copy from \(src.name)") { app.select(use: use.id); app.editPart(track.id) { q, _ in q = src.parts[track.id]! } } }
            }.accessibilityElement(children: .contain).accessibilityLabel("\(track.name) in \(section.name)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { app.select(use: use.id); app.trackID = track.id }
    }
}

/// What this song doesn't have yet, by name.
struct AddRow: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 14) {
            Text("Add").foregroundStyle(.secondary)
            ForEach([Add.drums, .bass, .chords, .melody, .voice], id: \.self) { a in Button(a == .voice ? "Voice" : a.rawValue) { app.add(a) }.buttonStyle(.link) }
            Menu("More") { ForEach(Add.allCases, id: \.self) { a in Button { app.add(a) } label: { Label(a.rawValue, systemImage: a.icon) } }; Divider(); Button("Empty Instrument") { app.addTrack(.instrument) }; Button("Import Audio…") { app.importPanel() }; Button("Instrument from Audio File…") { app.importPanel(asSampler: true) } }.menuStyle(.borderlessButton).fixedSize()
        }.font(.callout)
    }
}
