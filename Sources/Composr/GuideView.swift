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
        let to = Dictionary(zip(notes.map(NoteKey.init), w.indices.map { Optional(w[$0]) } + Array(repeating: nil, count: max(0, notes.count - w.count)))) {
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

/// Above the lyrics: the melody as it goes by, and whether it's played.
struct GuideBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let g = app.guideNotes
        VStack(spacing: 6) {
            if !g.notes.isEmpty {
                GuideStrip(height: 104).clipShape(RoundedRectangle(cornerRadius: 7)).background(
                    Look.well, in: RoundedRectangle(cornerRadius: 7))
            }
            HStack {
                if app.song.guide == nil {
                    Menu("Add Melody", systemImage: "music.note") {
                        Button("Ask Claude for a Melody") { app.askForMelody() }
                        Button("Write or Play It Yourself") { app.openGuide() }
                    }.labelStyle(.titleAndIcon).menuStyle(.button).buttonStyle(.bordered).fixedSize().help(
                        "Notes to sing along to while you record. Exports leave them out")
                    Spacer()
                } else {
                    Toggle("Play Melody", isOn: Binding(get: { app.hearsGuide }, set: { app.hearGuide($0) })).toggleStyle(.switch)
                        .help("Hear the melody while the song plays and while you record. Exports leave it out")
                    Spacer()
                    Menu("Melody", systemImage: "ellipsis.circle") {
                        Button("Edit in Piano Roll") { app.openGuide() }
                        Button("Put Lyrics on Notes") { app.putWords() }.disabled(g.notes.isEmpty)
                        Button("Ask Claude for a Melody") { app.askForMelody() }
                        Divider()
                        Button("Delete Guide Melody", role: .destructive) { if let t = app.song.guide { app.deleteTrack(t.id) } }
                    }.labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize().help(
                        "Edit the melody, or ask for another")
                }
            }.controlSize(.small).disabled(app.recording != nil && app.song.guide == nil)
        }.padding(.horizontal, 14).padding(.bottom, 8)
    }
}

/// The melody running past: each note as high as it's sung, with its syllable. While you record, a line shows how high you are.
struct GuideStrip: View {
    @Environment(AppModel.self) private var app
    var height: CGFloat
    /// Where your voice was, in beats and notes.
    @State private var voice: [(beat: Double, pitch: Double)] = []
    private let clock = Timer.publish(every: 0.07, on: .main, in: .common).autoconnect()
    var body: some View {
        let g = app.guideNotes
        let _ = app.moves
        let hue = Look.hue(g.track?.color ?? 0)
        let ink = Color(nsColor: Look.ink(g.track?.color ?? 0, strong: true))
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !app.playing)) { _ in
            let now = app.songBeat
            Canvas { c, size in draw(c, size, g, now, hue, ink) }
        }.frame(height: height).accessibilityElement().accessibilityLabel(said(g)).onReceive(clock) { _ in listen(g) }.onChange(
            of: app.recording
        ) { voice = [] }
    }
    /// The next words and their notes, for VoiceOver.
    private func said(_ g: AppModel.GuideNotes) -> String {
        let b = app.songBeat
        let l = g.notes.filter { $0.time >= b - 0.01 && $0.lyric != nil }.prefix(8)
        return "Guide melody. "
            + l.map { "\($0.lyric!.replacingOccurrences(of: "-", with: "")) \(noteName($0.pitch, flats: app.song.key.prefersFlats))" }.joined(separator: ", ")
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
    private func draw(_ c: GraphicsContext, _ s: CGSize, _ g: AppModel.GuideNotes, _ now: Double, _ hue: Color, _ ink: Color) {
        let gaps = zip(g.notes, g.notes.dropFirst()).map { $1.time - $0.time }.filter { $0 < 4 }.sorted()
        // As far apart as it takes to read the words of quick lines, and never less than a couple of beats at once.
        let beats = min(10, max(3, Double(s.width) / 27 * (gaps.isEmpty ? 1 : max(0.2, gaps[gaps.count / 3]))))
        let w = s.width / beats
        let head = s.width * 0.22
        func x(_ b: Double) -> CGFloat { head + CGFloat(b - now) * w }
        let lo = Double(g.low) - 2.5
        let hi = max(Double(g.high) + 2.5, lo + 10)
        let tall = min(18, max(12, s.height / CGFloat(hi - lo) * 1.6))
        func y(_ p: Double) -> CGFloat { s.height - CGFloat((p - lo) / (hi - lo)) * (s.height - tall) - tall / 2 }
        // Bars and beats, faintly.
        let lines = app.head.lines
        let run = lines.run(at: max(0, now))
        var b = (max(0, now - head / w) / run.unit).rounded(.down) * run.unit
        while x(b) < s.width {
            c.fill(Path(CGRect(x: x(b), y: 0, width: 1, height: s.height)), with: .color(.primary.opacity(lines.isLine(b) ? 0.22 : 0.07)))
            b += run.unit
        }
        for n in g.notes {
            let r = CGRect(x: x(n.time), y: y(Double(n.pitch)) - tall / 2, width: max(5, CGFloat(n.length ?? 0.25) * w - 2), height: tall)
            guard r.maxX > -60, r.minX < s.width else { continue }
            let on = now >= n.time - 0.02 && now < n.time + (n.length ?? 0.25)
            let gone = !on && n.time < now
            c.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(hue.opacity(on ? 1 : gone ? 0.25 : 0.6)))
            guard let t = n.lyric else { continue }
            let text = c.resolve(
                Text(t).font(.system(size: 11, weight: on ? .bold : .semibold)).foregroundStyle(on ? ink : .primary.opacity(gone ? 0.4 : 1)))
            let z = text.measure(in: CGSize(width: 200, height: 40))
            // Inside its note when it fits, otherwise above or below it, where there's room.
            let inside = z.width + 6 <= r.width
            let above = r.minY > z.height + 1
            c.draw(
                inside ? text : c.resolve(Text(t).font(.system(size: 11, weight: on ? .bold : .semibold)).foregroundStyle(.primary.opacity(gone ? 0.4 : 1))),
                at: CGPoint(x: inside ? r.minX + 4 : r.minX, y: inside ? r.midY : above ? r.minY - z.height / 2 - 1 : r.maxY + z.height / 2 + 1),
                anchor: .leading)
        }
        if !voice.isEmpty {
            var p = Path()
            var last = -1.0
            for v in voice where x(v.beat) > -20 {
                let q = CGPoint(x: x(v.beat), y: min(s.height - 2, max(2, y(v.pitch))))
                if v.beat - last > 0.45 || p.isEmpty { p.move(to: q) } else { p.addLine(to: q) }
                last = v.beat
            }
            c.stroke(p, with: .color(.red), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        c.fill(Path(CGRect(x: head - 0.75, y: 0, width: 1.5, height: s.height)), with: .color(.primary))
    }
}

extension Lyrics {
    /// A line with what's sung of it so far. The syllable of the moment stands out.
    static func lit(_ line: String, _ notes: [GridNote], at b: Double) -> AttributedString {
        var a = AttributedString(line)
        let places = Lyrics.places(of: notes.map(\.lyric), in: line)
        guard places.contains(where: { $0 != nil }) else { return a }
        a.foregroundColor = .primary.opacity(0.45)
        let k = notes.lastIndex { $0.time <= b + 0.03 }
        // A note without words holds the syllable before it.
        let now = k.flatMap { k in places.indices.prefix(k + 1).last { places[$0] != nil } }
        guard let now, let r = places[now], let from = AttributedString.Index(r.lowerBound, within: a),
            let to = AttributedString.Index(r.upperBound, within: a)
        else { return a }
        a[a.startIndex..<from].foregroundColor = .primary
        a[from..<to].foregroundColor = .accentColor
        return a
    }
}
