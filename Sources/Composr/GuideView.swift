import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

// A melody for the lyrics, to sing along to. You write it, you play it, or Claude does: it's the same track with the same notes.
extension AppModel {
    /// The guide's notes and which line each belongs to. Asked for many times a second while the song plays, so it's kept until something changes.
    struct GuideNotes {
        var notes: [GridNote] = [], byLine: [Int: [GridNote]] = [:], low = 0, high = 0, track: Track?
    }
    var guideNotes: GuideNotes {
        guard let t = song.guide else { return GuideNotes() }
        if let m = guideMemo, m.edits == edits, m.sitting == sitting, m.notes.track?.id == t.id { return m.notes }
        let n = song.melody(on: t.id)
        let g = GuideNotes(
            notes: n, byLine: song.melody(byLine: n), low: n.map(\.pitch).min() ?? 0, high: n.map(\.pitch).max() ?? 0, track: t)
        guideMemo = (edits, sitting, g)
        return g
    }
    /// Whether anything to sing along to is heard.
    var hearsGuide: Bool { song.guides.contains { !$0.mute } }
    func hearGuide(_ on: Bool) {
        guard hearsGuide != on else { return }
        edit(label: on ? "Play Guide Melody" : "Mute Guide Melody") { s in
            for i in s.tracks.indices where s.tracks[i].guide == true { s.tracks[i].mute = !on }
        }
    }
    /// Opens the guide in the piano roll. Without one, it's made first, with a region to write or play into.
    func openGuide() {
        guard isOpen, recording == nil else { return }
        if let g = song.guide {
            trackID = g.id
        } else {
            var id: ID?
            edit(label: "Add Guide Melody") { id = $0.addGuide() }
            guard let id else { return }
            trackID = id
            newRegion(on: id, at: barAtHead)
            joinSteps(from: stepMark - 1)
        }
        screen = .song
        tab = .notes
        pane = .roll
    }
    /// Lays the lyrics over the guide's notes, a syllable for each: over the chosen regions, or over all of them.
    func putWords() {
        guard let g = track?.guide == true ? track : song.guide, recording == nil else { return }
        let all = song.regions(on: g.id).filter { $0.use.muted != true }
        let some = all.filter { regionsPicked.contains($0.use.id) }
        let on = some.isEmpty ? all : some
        guard let first = on.first, !on.flatMap(song.written).isEmpty else {
            notice = "\(g.name) has no notes yet. Write or play the melody first."
            return
        }
        let text = (lyrics ?? "").components(separatedBy: "\n")
        // Over everything it begins with the first line, over a later region with the line that comes next.
        guard let line = some.isEmpty ? text.firstIndex(where: Lyrics.isSung) : song.nextLine(on: g.id, before: first.start) else {
            notice = (lyrics ?? "").isEmpty ? "Write your lyrics first." : "Every line has its notes already."
            return
        }
        var r = Song.Worded()
        edit(label: "Put Lyrics on Notes") { r = $0.putWords(on: g.id, in: on.map(\.use.id), from: line) }
        if !r.left.isEmpty {
            notice = "\u{201C}\(Lyrics.typed(r.left))\u{201D} has no notes yet."
        } else if r.spare > 0 {
            notice = "\(r.spare) note\(r.spare == 1 ? "" : "s") had no words left."
        }
    }
    /// Asks for the words on the selected notes. With one note selected, they go on over the ones after it.
    func typeWords() {
        let all = solidNotes.sorted { ($0.time, -$0.pitch) < ($1.time, -$1.pitch) }
        guard track?.kind == .instrument, let from = all.firstIndex(where: { picked.contains(NoteKey($0)) }) else { return }
        // Of notes struck together, the highest is the one that's sung.
        let line = all[from...].reduce(into: [GridNote]()) { o, n in if o.last.map({ n.time - $0.time < 0.03 }) != true { o.append(n) } }
        let on = picked.count > 1 ? line.filter { picked.contains(NoteKey($0)) } : line
        let many = picked.count
        named = Lyrics.typed(picked.count > 1 ? on.map(\.lyric) : [on[0].lyric]).replacingOccurrences(of: "_", with: many > 1 ? "_" : "")
        naming = Naming(
            title: "Words", ask: "One syllable for each note, like \u{201C}walk-ing home\u{201D}. An underscore holds the one before."
        ) { [weak self] t in self?.write(words: t, on: many > 1 ? on : Array(on.prefix(Lyrics.typed(t).count))) }
    }
    func write(words t: String, on notes: [GridNote]) {
        let w = Lyrics.typed(t)
        let to = Dictionary(
            zip(notes.map(NoteKey.init), w.indices.map { Optional(w[$0]) } + Array(repeating: nil, count: max(0, notes.count - w.count)))
        ) {
            a, _ in a
        }
        let keep = picked
        asOne("Write Words") {
            setNotes(
                solidNotes.map {
                    var n = $0
                    if let x = to[NoteKey(n)] { n.lyric = x ?? nil }
                    return n
                })
        }
        picked = keep.intersection(gridNotes.map(NoteKey.init))
        if w.count > notes.count { notice = "\u{201C}\(Lyrics.typed(Array(w[notes.count...])))\u{201D} has no notes yet." }
    }
    /// Has Claude find a melody: for all the lyrics, or for one line of them.
    func askForMelody(line: Int? = nil) {
        guard let words = lyrics, !words.isEmpty else { return }
        assistant.open = true
        if let line {
            let t = Lyrics.words(words.components(separatedBy: "\n")[line]).trimmingCharacters(in: .whitespaces)
            assistant.chat.ask(
                "Write a guide melody for line \(line + 1) of my lyrics (\"\(t)\") with the guide op, so I hear how to sing it. If it has one already, find another. Leave the other lines as they are.",
                shown: "A melody for \u{201C}\(t)\u{201D}")
        } else {
            assistant.chat.ask(
                "Write a guide melody for my lyrics with the guide op: when each syllable comes and how high it is, so I can sing along while I record. Lines that have one already stay as they are. Then open the Sing view.",
                shown: "Show me how to sing my lyrics")
        }
    }
}

/// Above the lyrics: the melody of the lines that are sung now, and whether it's played.
struct GuideBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let g = app.guideNotes
        VStack(spacing: 6) {
            if !g.notes.isEmpty {
                GuideStrip(height: 124).clipShape(RoundedRectangle(cornerRadius: 7)).background(
                    Look.well, in: RoundedRectangle(cornerRadius: 7))
            }
            HStack {
                if app.song.guide == nil {
                    Menu("Add Melody", systemImage: "music.note") {
                        if app.usesClaude { Button("Ask Claude for a Melody") { app.askForMelody() } }
                        Button("Write or Play It Yourself") { app.openGuide() }
                    }.labelStyle(.titleAndIcon).menuStyle(.button).buttonStyle(.bordered).fixedSize().help(
                        "Notes to sing along to while you record. Exports leave them out")
                    Spacer()
                } else {
                    Toggle("Play Melody", isOn: Binding(get: { app.hearsGuide }, set: { app.hearGuide($0) })).toggleStyle(.switch)
                        .help("Hear the melody while you play and record. Exports leave it out")
                    Spacer()
                    Menu("Melody", systemImage: "ellipsis.circle") {
                        Button("Edit in Piano Roll") { app.openGuide() }
                        Button("Put Lyrics on Notes") { app.putWords() }.disabled(g.notes.isEmpty)
                        if app.usesClaude { Button("Ask Claude for a Melody") { app.askForMelody() } }
                        Divider()
                        Button("Delete Guide Melody", role: .destructive) { if let t = app.song.guide { app.deleteTrack(t.id) } }
                    }.labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().help(
                        "Edit the melody, or ask for another")
                }
            }.controlSize(app.song.guide == nil ? .regular : .small).disabled(app.recording != nil && app.song.guide == nil)
        }.padding(.horizontal, 14).padding(.bottom, 8)
    }
}

/// The melody in two rows that stand still, each note as high as it's sung over its syllable. You sing one row while the other shows what comes next,
/// and a row only changes while you sing the other: words that slide past all the time make people dizzy. While you record, a line shows how high you are.
struct GuideStrip: View {
    @Environment(AppModel.self) private var app
    var height: CGFloat
    /// Where your voice was, in beats and notes.
    @State private var voice: [(beat: Double, pitch: Double)] = []
    @State private var rows = Rows()
    private let clock = Timer.publish(every: 0.07, on: .main, in: .common).autoconnect()
    /// The rows for a melody and a width, kept until one of them changes.
    @MainActor final class Rows {
        private var notes: [GridNote] = [], byLine: [Int: [GridNote]] = [:], width = 0.0, made: [Song.Phrase] = []
        static func letters(_ width: Double) -> CGFloat { width < 400 ? 10 : 11 }
        func rows(_ g: AppModel.GuideNotes, _ w: Double) -> [Song.Phrase] {
            if notes != g.notes || byLine != g.byLine || width != w {
                (notes, byLine, width) = (g.notes, g.byLine, w)
                let font = NSFont.systemFont(ofSize: Self.letters(w), weight: .semibold)
                made = Song.phrases(g.notes, byLine: g.byLine, width: w) { n in
                    ((n.lyric ?? "") as NSString).size(withAttributes: [.font: font]).width + 4
                }
            }
            return made
        }
    }
    var body: some View {
        let g = app.guideNotes
        let _ = app.moves
        let hue = Look.hue(g.track?.color ?? 0)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !app.playing)) { _ in
            let now = app.songBeat
            Canvas { c, size in draw(c, size, g, now, hue) }
        }.frame(height: height).accessibilityElement().accessibilityLabel(said(g)).onReceive(clock) { _ in listen(g) }.onChange(
            of: app.recording
        ) { voice = [] }
    }
    /// The next words and their notes, for VoiceOver.
    private func said(_ g: AppModel.GuideNotes) -> String {
        let b = app.songBeat
        let l = g.notes.filter { $0.time >= b - 0.01 && $0.lyric != nil }.prefix(8)
        return "Guide melody. "
            + l.map { "\($0.lyric!.replacingOccurrences(of: "-", with: "")) \(noteName($0.pitch, flats: app.song.key.prefersFlats))" }
            .joined(separator: ", ")
    }
    private func listen(_ g: AppModel.GuideNotes) {
        guard app.recording == .audio, app.playing else { return }
        let b = app.songBeat
        guard let p = app.engine.inputPitch(app.track?.input ?? 0) else { return }
        // What was read is a moment old by now.
        let at = b - 0.1 * app.beatsPerSecond
        // An octave lower or higher is the same melody, so it's shown beside the note that's meant.
        let to = g.notes.last { $0.time <= at + 0.1 }?.pitch ?? g.notes.first?.pitch ?? 60
        voice.append((at, p - ((p - Double(to)) / 12).rounded() * 12))
        if voice.count > 300 { voice.removeFirst(100) }
    }
    private func draw(_ c: GraphicsContext, _ s: CGSize, _ g: AppModel.GuideNotes, _ now: Double, _ hue: Color) {
        let edge: CGFloat = 6
        // Lines of a readable length, also where the window is wide.
        let width = min(900, s.width - 2 * edge)
        guard width > 40 else { return }
        let all = rows.rows(g, width)
        guard !all.isEmpty else { return }
        // A row's turn comes when the one before it is over, and a little before its own first note.
        func turn(_ k: Int) -> Double { k == 0 ? -.infinity : max(all[k - 1].end - 0.1, all[k].start - 0.5) }
        let k = all.indices.last { turn($0) <= now } ?? 0
        let since = app.playing ? (now - turn(k)) / app.beatsPerSecond : .infinity
        // The row that was sung fades into the one after next.
        let fresh = since >= 0.6
        let other = fresh || since >= 0.3 ? k + 1 : k - 1
        let fade = fresh ? 1 : since >= 0.3 ? (since - 0.3) / 0.3 : 1 - since / 0.3
        let tall = s.height / 2
        let left = (s.width - width) / 2
        for (i, seen) in [(k, 1), (other, 0.6 * fade)] where all.indices.contains(i) {
            var c = c
            c.opacity = seen
            row(c, CGRect(x: left, y: CGFloat(((i % 2) + 2) % 2) * tall, width: width, height: tall), all[i], g, now, hue, sung: i == k)
        }
        c.fill(Path(CGRect(x: 0, y: tall - 0.5, width: s.width, height: 1)), with: .color(.primary.opacity(0.08)))
    }
    private func row(_ c: GraphicsContext, _ r: CGRect, _ p: Song.Phrase, _ g: AppModel.GuideNotes, _ now: Double, _ hue: Color, sung: Bool)
    {
        let w = CGFloat(p.beat)
        func x(_ b: Double) -> CGFloat { r.minX + CGFloat(b - p.start) * w }
        // Words stand on one line below the notes.
        let words: CGFloat = 16
        let thick: CGFloat = 8
        let top = r.minY + 5
        let room = r.height - words - 7 - thick
        let low = p.notes.map(\.pitch).min() ?? 60
        let high = p.notes.map(\.pitch).max() ?? 60
        // As high as in the other rows, unless the melody is too wide for that.
        let span = max(high - low, min(12, g.high - g.low), 5)
        let from = Double(min(low, max(g.low, high - span)))
        func y(_ q: Double) -> CGFloat { top + thick / 2 + room - CGFloat((q - from) / Double(span)) * room }
        let lines = app.head.lines
        let run = lines.run(at: max(0, p.start))
        var b = (max(0, p.start) / run.unit).rounded(.up) * run.unit
        while b < p.end + 0.01 {
            c.fill(
                Path(CGRect(x: x(b) - 1, y: top, width: 1, height: room + thick)),
                with: .color(.primary.opacity(lines.isLine(b) ? 0.2 : 0.07)))
            b += run.unit
        }
        for (n, word) in zip(p.notes, p.words) {
            let long = n.length ?? 0.25
            let on = sung && now >= n.time - 0.02 && now < n.time + long
            let gone = sung && !on && n.time < now
            let q = CGRect(x: x(n.time), y: y(Double(n.pitch)) - thick / 2, width: max(4, CGFloat(long) * w - 2), height: thick)
            c.fill(Path(roundedRect: q, cornerRadius: 3), with: .color(hue.opacity(on ? 1 : gone ? 0.3 : 0.65)))
            if let t = n.lyric {
                c.draw(
                    Text(t).font(.system(size: Rows.letters(r.width), weight: .semibold)).foregroundStyle(
                        .primary.opacity(gone ? 0.45 : 1)),
                    at: CGPoint(x: r.minX + word, y: r.maxY - words / 2 - 1), anchor: .leading)
            }
        }
        guard sung else { return }
        var path = Path()
        var last = -1.0
        for v in voice where v.beat > p.start - 0.1 && v.beat < p.end + 0.3 {
            let q = CGPoint(x: x(v.beat), y: min(top + room + thick, max(top, y(v.pitch))))
            if v.beat - last > 0.45 || path.isEmpty { path.move(to: q) } else { path.addLine(to: q) }
            last = v.beat
        }
        if !path.isEmpty { c.stroke(path, with: .color(.red), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)) }
        if now >= p.start - 0.1, now <= p.end + 0.1 {
            c.fill(Path(CGRect(x: x(now) - 0.75, y: top, width: 1.5, height: room + thick)), with: .color(.primary.opacity(0.5)))
        }
    }
}

extension Lyrics {
    /// A line with what's sung of it so far, word by word. Single syllables in a color of their own would flash several times a second.
    static func lit(_ line: String, _ notes: [GridNote], at b: Double) -> AttributedString {
        var a = AttributedString(line)
        let places = Lyrics.places(of: notes.map(\.lyric), in: line)
        guard places.contains(where: { $0 != nil }) else { return a }
        a.foregroundColor = .primary.opacity(0.45)
        let k = notes.lastIndex { $0.time <= b + 0.03 }
        // A note without words holds the syllable before it.
        let now = k.flatMap { k in places.indices.prefix(k + 1).last { places[$0] != nil } }
        guard let now, let r = places[now], case let end = line[r.upperBound...].firstIndex(where: \.isWhitespace) ?? line.endIndex,
            let to = AttributedString.Index(end, within: a)
        else { return a }
        a[a.startIndex..<to].foregroundColor = .primary
        return a
    }
}
