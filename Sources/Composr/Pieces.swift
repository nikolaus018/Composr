import SwiftUI
import ComposrCore
import ComposrEngine

struct ProgressionMenu: View {
    @Environment(AppModel.self) private var app
    @State private var typing = false
    var body: some View {
        Menu {
            Button("Type a Progression…") { typing = true }; Divider()
            ForEach([false, true], id: \.self) { m in Menu(m ? "Minor progressions" : "Major progressions") { ForEach(ProgressionLibrary.all.filter { $0.minor == m }) { p in Button("\(p.name)   \(Progression.format(ProgressionLibrary.chords(p, in: app.song.key, barLength: 4), barLength: 4, length: Double(p.degrees.split(separator: "|").count) * 4, flats: app.song.key.prefersFlats))") { app.setChords(fit(ProgressionLibrary.chords(p, in: app.song.key, barLength: app.song.barLength))) } } } }
            Divider(); Button("Clear Chords") { app.setChords([]) }
        } label: { Label("Progressions", systemImage: "music.note.list") }.labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().help("Progressions").accessibilityLabel("Progressions")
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
    private static let types: [(String, String)] = [("", "Major"), ("m", "Minor"), ("7", "7"), ("maj7", "Major 7"), ("m7", "Minor 7"), ("9", "9"), ("maj9", "Major 9"), ("m9", "Minor 9"), ("add9", "Add 9"), ("sus2", "Sus 2"), ("sus4", "Sus 4"), ("6", "6"), ("dim", "Diminished"), ("m7b5", "Half-Diminished"), ("aug", "Augmented"), ("5", "Power")]
    var body: some View {
        let key = app.song.key, flats = key.prefersFlats
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) { ForEach(key.diatonicChords(), id: \.self) { c in Button { set(c); hear(c) } label: { Text(c.symbol(flats: flats)).frame(maxWidth: .infinity) }.buttonStyle(Soft(on: c.root == current?.root)).controlSize(.large) } }
            if let c = current { Picker("Type", selection: Binding(get: { c.suffix }, set: { v in let n = Chord(root: c.root, suffix: v, bass: c.bass); set(n); hear(n) })) { ForEach(Self.types, id: \.0) { Text($0.1).tag($0.0) }; if !Self.types.contains(where: { $0.0 == c.suffix }) { Text(c.suffix).tag(c.suffix) } } }
            HStack { Field(prompt: "Or type one, like F#m7", value: current?.symbol(flats: flats) ?? "") { t in guard let c = Chord.parse(t) else { return false }; set(c); hear(c); return true }; if current != nil { Button("Remove", systemImage: "trash") { set(nil); close() }.labelStyle(.iconOnly).help("Remove this chord") } }
        }.padding(16).frame(width: 290)
    }
    private func set(_ c: Chord?) { var e = (app.section?.chords ?? []).filter { abs($0.beat - beat) > 0.01 }; if let c { e.append(ChordEvent(beat: beat, chord: c)) }; app.setChords(e.sorted { $0.beat < $1.beat }) }
    /// Plays the chord on a harmony track so a choice can be heard straight away.
    private func hear(_ c: Chord) {
        guard !app.playing, let t = app.song.tracks.first(where: { t in app.section?.parts[t.id]?.lanes.contains { if case .chords = $0.source { true } else { false } } == true }) ?? app.song.tracks.first(where: { $0.kind == .instrument }) else { return }
        for p in Voicing.close.voice([c], center: 60)[0] { app.engine.audition(t.id, p, seconds: 0.9) }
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

struct CompareBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 12) {
            Text("Comparing").label()
            Picks(items: [(false, "Now"), (true, app.compare?.name.prefix(40).description ?? "")], value: app.hearingOther) { if $0 != app.hearingOther { app.flip() } }
            Text("Press C to switch while it plays").label()
            Spacer()
            Button("Use the Other Version") { app.adoptCompared() }.buttonStyle(Soft()); Button("Done") { app.endCompare() }.buttonStyle(Soft())
        }.padding(.horizontal, 14).padding(.vertical, 8).background(.bar)
    }
}

