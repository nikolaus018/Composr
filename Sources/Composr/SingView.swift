import ComposrCore
import ComposrEngine
import SwiftUI

extension AppModel {
    /// Where the song is, in beats.
    var songBeat: Double { engine.beat() }
    var cues: [Lyrics.Cue] { Lyrics.cues(lyrics ?? "", song.barLines) }
    func setCues(_ c: [Int: Double?], label: String = "Time the Lyrics") {
        edit(label: label) { s in s.lyrics = Lyrics.setting(c, in: s.lyrics ?? "", s.barLines) }
    }
    /// Plays the song from a bar before a line, so there's time to breathe in.
    func sing(from beat: Double) {
        guard recording == nil else { return }
        let b = max(0, song.barLines.moved(song.barStart(beat), by: -1))
        reload(jump: b)
        play(from: b)
    }

    /// Says for a single line when it's sung. The others stay where they are.
    func time(line i: Int, _ m: SingLines.Move) {
        let now = cues.first { $0.line == i }?.beat
        switch m {
        case .here: setCues([i: max(0, (songBeat * 4).rounded() / 4)], label: "Time a Line")
        case .by(let d): if let now { setCues([i: max(0, now + d)], label: "Time a Line") }
        case .nowhere: setCues([i: Double?.none], label: "Time a Line")
        }
    }

    // Tapping the lines in while the song plays.
    func startTiming() {
        guard recording == nil else { return }
        let l = (lyrics ?? "").components(separatedBy: "\n")
        timingLines = l.indices.filter { !Lyrics.isHeading(l[$0]) && !Lyrics.words(l[$0]).trimmingCharacters(in: .whitespaces).isEmpty }
        guard !timingLines!.isEmpty else {
            timingLines = nil
            return
        }
        timed = [:]
        reload(jump: 0)
        play(from: 0)
    }
    func tapLine() {
        guard let l = timingLines, timed.count < l.count else { return }
        timed[l[timed.count]] = max(0, (songBeat * 2).rounded() / 2)
        if timed.count == l.count { finishTiming() }
    }
    func cancelTiming() {
        timingLines = nil
        timed = [:]
        stop()
    }
    func finishTiming() {
        let t = timed
        timingLines = nil
        timed = [:]
        stop()
        if !t.isEmpty { setCues(t.mapValues { $0 }) }
    }
    /// Has to match what's sung to: the line to sing now, and the next one with the beats left until it, when there's a pause to count.
    func prompt(at b: Double) -> (now: Int?, next: Int?, left: Double) {
        let unit = song.beatUnit
        let c = cues.sorted { $0.beat < $1.beat }
        let i = c.lastIndex { $0.beat <= b + 0.05 }
        let n = c.first { $0.beat > b + 0.05 }
        // Only a pause is counted. Between lines that follow each other closely the numbers would never stop.
        let sung = i.flatMap { guideNotes.byLine[c[$0].line]?.last }.map { $0.time + ($0.length ?? 0.25) }
        let pause =
            n.map { n in sung.map { n.beat - $0 >= 2 * unit - 0.01 && b >= $0 } ?? (i.map { n.beat - c[$0].beat > 4 * unit + 0.01 } ?? true)
            } ?? false
        return (i.map { c[$0].line }, n?.line, pause ? n.map { ($0.beat - b) / unit } ?? .infinity : .infinity)
    }
}

/// The words, big, following the song. The line to sing is bright, and after a pause the last beats before the next one are counted down.
struct SingView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let lines = (app.lyrics ?? "").components(separatedBy: "\n")
        let cues = app.cues
        let at = Dictionary(cues.map { ($0.line, $0.beat) }) { a, _ in a }
        if app.timingLines != nil {
            TimingView(lines: lines)
        } else if (app.lyrics ?? "").isEmpty {
            ContentUnavailableView(
                "No Lyrics Yet", systemImage: "music.mic", description: Text("Write your words first. Then they follow the song here."))
        } else {
            GuideBar()
            let melody = app.guideNotes.byLine
            TimelineView(.periodic(from: .now, by: app.playing ? 0.05 : 0.5)) { _ in
                let b = app.songBeat
                let p = app.prompt(at: b)
                let now = app.playing || b > 0.01 ? p.now : nil
                let notes = now.flatMap { melody[$0] } ?? []
                SingLines(
                    lines: lines, at: at, now: now, next: p.next, left: app.playing && p.left <= 4 ? Int(p.left.rounded(.up)) : nil,
                    notes: notes, step: notes.lastIndex { $0.time <= b + 0.03 }, sing: { app.sing(from: $0) },
                    ask: app.usesClaude ? { app.askForMelody(line: $0) } : nil, set: { app.time(line: $0, $1) }
                ).equatable()
            }
            if cues.isEmpty {
                VStack(spacing: 8) {
                    Text("These lines don’t know yet when they’re sung.").foregroundStyle(.secondary)
                    HStack {
                        Button("Tap Them In…") { app.startTiming() }
                        if app.usesClaude { Button("Ask Claude for a Melody") { app.askForMelody() }.buttonStyle(.borderedProminent) }
                    }
                }.font(.callout).padding(14)
            }
        }
    }
}
struct SingTools: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.timingLines != nil {
            Button("Cancel") { app.cancelTiming() }
        } else {
            Menu("Timing", systemImage: "metronome") {
                Button("Tap the Lines In…") { app.startTiming() }
                if app.usesClaude {
                    Button("Ask Claude to Time Them") {
                        app.assistant.open = true
                        app.assistant.chat.ask(
                            "Time my lyrics to the song with the cues mode, one place for every line, so I can follow them in the Sing view while it plays.",
                            shown: "Time my lyrics to the song")
                    }
                }
                Divider()
                Button("Remove All Times", role: .destructive) {
                    app.setCues(Dictionary(uniqueKeysWithValues: app.cues.map { ($0.line, Double?.none) }), label: "Remove Lyric Times")
                }.disabled(app.cues.isEmpty)
            }
            .labelStyle(.titleAndIcon).menuStyle(.button).buttonStyle(.bordered).fixedSize().help(
                "When each line is sung")
        }
    }
}
/// Drawn again only when the line or the count changes, not at every tick.
struct SingLines: View, Equatable {
    var lines: [String], at: [Int: Double], now: Int?, next: Int?, left: Int?
    /// The melody of the line that's sung now, and how far it has come.
    var notes: [GridNote] = [], step: Int?
    var sing: (Double) -> Void, ask: ((Int) -> Void)?
    /// One line sung somewhere else.
    enum Move {
        case here
        case by(Double)
        case nowhere
    }
    var set: (Int, Move) -> Void = { _, _ in }
    /// Which lines can be seen whole. Nothing is drawn again when that changes.
    final class Seen { var lines: Set<Int> = [] }
    @State private var seen = Seen()
    /// How often the page was turned.
    @State private var turns = 0
    static func == (a: Self, b: Self) -> Bool {
        a.lines == b.lines && (a.ask == nil) == (b.ask == nil) && a.at == b.at && a.now == b.now && a.next == b.next && a.left == b.left
            && a.step == b.step
            && a.notes == b.notes
    }
    var body: some View {
        ScrollViewReader { sv in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(lines.enumerated()), id: \.0) { i, raw in
                        let l = Lyrics.words(raw)
                        let t = l.trimmingCharacters(in: .whitespaces)
                        if Lyrics.isHeading(t) {
                            Text(t.dropFirst().dropLast()).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(
                                .top, 14)
                        } else if !t.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Group {
                                    if i == now, let step, notes.indices.contains(step) {
                                        Text(Lyrics.lit(t, notes, at: notes[step].time))
                                    } else {
                                        Text(t).foregroundStyle(Color.primary.opacity(i == now ? 1 : i == next ? 0.6 : 0.32))
                                    }
                                }.font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                // The number has its place all the time, so the words never move for it.
                                Text("0").font(.title2.weight(.bold)).monospacedDigit().hidden().overlay {
                                    if i == next, let left {
                                        Text("\(max(1, left))").font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(.tint)
                                            .accessibilityLabel("in \(max(1, left)) beats")
                                    }
                                }
                            }.contentShape(Rectangle()).onTapGesture { if let b = at[i] { sing(b) } }.help(
                                at[i] == nil ? "This line has no place in the song yet" : "Sing from here"
                            ).id(i).accessibilityElement(children: .combine).accessibilityAddTraits(at[i] == nil ? [] : .isButton)
                                .contextMenu {
                                    if let b = at[i] { Button("Sing from Here") { sing(b) } }
                                    Button("Starts at the Playhead") { set(i, .here) }
                                    if at[i] != nil {
                                        Button("Half a Beat Earlier") { set(i, .by(-0.5)) }
                                        Button("Half a Beat Later") { set(i, .by(0.5)) }
                                        Button("Remove Its Time") { set(i, .nowhere) }
                                    }
                                    Divider()
                                    if let ask { Button("Ask Claude for a Melody for This Line") { ask(i) } }
                                }.onScrollVisibilityChange(threshold: 0.95) { v in
                                    if v { seen.lines.insert(i) } else { seen.lines.remove(i) }
                                }
                                .onDisappear { seen.lines.remove(i) }
                        }
                    }
                }.padding(.horizontal, 16).padding(.vertical, 12).padding(.bottom, 160)
            }
            // The words stand still while you sing down the page. At its end the page is turned: it fades, nothing slides.
            .keyframeAnimator(initialValue: 1.0, trigger: turns) { v, o in
                v.opacity(o)
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.35)
            }
            .onChange(of: now) {
                guard let now, !seen.lines.contains(now) || next.map({ $0 > now && !seen.lines.contains($0) }) ?? false else { return }
                sv.scrollTo(now, anchor: UnitPoint(x: 0.5, y: 0.06))
                turns += 1
            }.onAppear { if let now { sv.scrollTo(now, anchor: UnitPoint(x: 0.5, y: 0.06)) } }
        }
    }
}
/// Plays the song while you tap once at the start of every line.
struct TimingView: View {
    @Environment(AppModel.self) private var app
    var lines: [String]
    var body: some View {
        let todo = app.timingLines ?? []
        let k = app.timed.count
        VStack(spacing: 16) {
            Spacer()
            Text(app.playing ? "Press Space when this line starts" : "Press Space to go on").foregroundStyle(.secondary)
            Text(k < todo.count ? Lyrics.words(lines.indices.contains(todo[k]) ? lines[todo[k]] : "") : "").font(.title2.weight(.bold))
                .multilineTextAlignment(.center).frame(minHeight: 70)
            Button {
                app.tapLine()
            } label: {
                Text("Tap").frame(maxWidth: .infinity).padding(.vertical, 14)
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!app.playing)
            if k + 1 < todo.count {
                Text("Then: " + Lyrics.words(lines.indices.contains(todo[k + 1]) ? lines[todo[k + 1]] : "")).font(.callout).foregroundStyle(
                    .tertiary
                ).lineLimit(2).multilineTextAlignment(.center)
            }
            Spacer()
            HStack {
                Text("\(k) of \(todo.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("One Back") { if k > 0 { app.timed[todo[k - 1]] = nil } }.disabled(k == 0)
                Button("Done") { app.finishTiming() }.disabled(k == 0)
            }.font(.callout)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
/// Two lines over the recording: what to sing now, and what comes next.
struct Prompter: View {
    @Environment(AppModel.self) private var app
    private func line(_ i: Int?, _ l: [String]) -> String { i.flatMap { l.indices.contains($0) ? Lyrics.words(l[$0]) : nil } ?? "" }
    var body: some View {
        if !app.cues.isEmpty {
            let g = app.guideNotes
            // Once is enough: with the Sing view open it runs there.
            if app.hearsGuide, !g.notes.isEmpty, !(app.writing && app.singing) { GuideStrip(height: 112).padding(.horizontal, 14) }
            TimelineView(.periodic(from: .now, by: 0.05)) { _ in
                let b = app.songBeat
                let p = app.prompt(at: b)
                let l = (app.lyrics ?? "").components(separatedBy: "\n")
                VStack(spacing: 3) {
                    Group {
                        if let i = p.now, let n = g.byLine[i], n[0].time <= b + 0.03 {
                            Text(Lyrics.lit(line(i, l), n, at: b))
                        } else {
                            Text(p.now == nil ? " " : line(p.now, l))
                        }
                    }.font(.title2.weight(.bold))
                    Text(p.next == nil ? " " : line(p.next, l)).font(.body).foregroundStyle(.secondary).padding(.horizontal, 20)
                        .overlay(alignment: .leading) {
                            if p.left <= 4 {
                                Text("\(max(1, Int(p.left.rounded(.up))))").font(.headline).monospacedDigit().foregroundStyle(.tint)
                            }
                        }
                }
                .lineLimit(1).minimumScaleFactor(0.6).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 8)
                .padding(.horizontal, 16)
            }.accessibilityHidden(true)
        }
    }
}
/// How it went, in a few plain sentences. The same ears Claude has.
struct SungSection: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip
    @State private var said: [String] = []
    @State private var noisy = false
    var body: some View {
        SwiftUI.Section("Vocal Feedback") {
            if noisy, clip.denoise ?? 0 == 0 {
                LabeledContent("There’s noise behind your voice.") {
                    Button("Reduce Noise") {
                        app.editPart(label: "Reduce Noise") { p, _ in
                            if let i = p.clips.firstIndex(where: { $0.id == clip.id }) { p.clips[i].denoise = 0.6 }
                        }
                    }
                }
            }
            if said.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Listening…").foregroundStyle(.secondary)
                }
            } else {
                ForEach(said, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                if app.usesClaude {
                    Button("Ask Claude for Feedback") {
                        app.assistant.open = true
                        app.assistant.chat.ask(
                            "Listen to my singing in \(app.section?.name ?? "this part") and give me feedback: what was good, and what to sing again.",
                            shown: "How did I sing?")
                    }
                }
            }
        }.task(
            id:
                "\(app.useID ?? "")\(app.use?.skip ?? 0)\(app.use?.span ?? 0)\(clip.id)\(clip.comp)\(clip.takes)\(clip.start)\(clip.denoise ?? 0)\(clip.repair?.hashValue ?? 0)\(app.lyrics ?? "")\(app.head.key)\(app.guideNotes.notes.hashValue)"
        ) {
            let c = clip
            let s = app.song
            let st = app.engine.store
            let at = (app.useID.flatMap { s.origin(of: $0) } ?? 0) + c.start
            let t = app.section?.tempo
            let here = s.placed.first { $0.use.id == app.useID && $0.use.section == app.sectionID }.map { $0.start...$0.end }
            let r = await Task.detached { () -> ([String], Bool) in
                let r = Singing(c, at: at, song: s, tempo: t, store: st, within: here)
                return (r.summary, r.noisy)
            }.value
            if !Task.isCancelled {
                said = r.0
                noisy = r.1
            }
        }
    }
}
