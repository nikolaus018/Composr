import ComposrCore
import ComposrEngine
import SwiftUI

/// Playing the parts of the song live: what's going on, and what it adds up to.
@MainActor @Observable final class LiveSet {
    /// When something that was started really starts.
    enum Wait: String, CaseIterable {
        case bar = "Next Bar"
        case part = "End of the Part"
        case beat = "Next Beat"
    }
    var wait = Wait(rawValue: UserDefaults.standard.string(forKey: "sceneWait") ?? "") ?? .bar {
        didSet { UserDefaults.standard.set(wait.rawValue, forKey: "sceneWait") }
    }
    fileprivate(set) var show = Performance()
    fileprivate(set) var on = false
    /// The performance as a song, as far ahead as it's written out.
    @ObservationIgnored fileprivate(set) var song: Song?
    @ObservationIgnored fileprivate var until = 0.0
    /// Counts bars, so the cells know when what was waiting has begun.
    fileprivate(set) var bars = 0
}
extension AppModel {
    /// Starts a part: all of its tracks together, or one track's cell over whatever else is playing. Without a part the track rests.
    func launch(_ part: ID?, on t: ID? = nil) {
        guard isOpen, recording == nil else { return }
        let m = part.flatMap { p in song.markers?.first { $0.id == p } }
        guard part == nil || m != nil else { return }
        let l = live
        if !l.on {
            guard m != nil else { return }
            Preview.shared.stop()
            l.show = Performance()
            l.until = 0
        }
        let at = l.on ? sceneStart() : 0
        for x in t.map({ [$0] }) ?? song.parts.map(\.id) {
            // What a part doesn't have rests while the others play it.
            let has = m.map { song.plays(x, in: $0) } ?? false
            l.show.start(has ? part : nil, on: x, at: at, whole: t == nil && has)
        }
        if l.on {
            loadLive()
        } else {
            l.on = true
            loadLive(jump: 0)
            engine.play(from: 0)
            playing = true
        }
        l.bars += 1
    }
    /// The next moment something can begin, a little ahead so it's never late.
    private func sceneStart() -> Double {
        let now = engine.beat() + 0.08 * beatsPerSecond
        let bar = song.barLength
        switch live.wait {
        case .beat: return song.beatUnit * (now / song.beatUnit).rounded(.up)
        case .bar: return bar * (now / bar).rounded(.up)
        case .part:
            // When the longest part that's playing comes round again.
            let next = live.show.turns.filter { $0.part != nil && ($0.to ?? .infinity) > now }.compactMap { x -> (Double, Double)? in
                guard let m = song.markers?.first(where: { $0.id == x.part }) else { return nil }
                return (m.length, x.from + max(1, ((now - x.from) / m.length).rounded(.up)) * m.length)
            }.max { $0.0 < $1.0 }?.1
            return next ?? bar * (now / bar).rounded(.up)
        }
    }
    /// Gives the engine the performance, written out for a while ahead.
    func loadLive(jump: Double? = nil) {
        live.until = max(live.until, engine.beat() * (jump == nil ? 1 : 0) + song.barLength * 48)
        let s = song.performed(live.show, until: live.until)
        live.song = s
        engine.load(s.played(at: pace), CompileOptions(scope: .song, slot: 0, jump: jump))
    }
    /// Now and then while it goes on: writes further ahead, and lets the cells know what has begun.
    func tickLive() {
        guard live.on else { return }
        let b = engine.beat()
        if b > live.until - song.barLength * 16 { loadLive() }
        let n = Int(b / song.beatUnit)
        if n != live.bars { live.bars = n }
    }
    func endLive() {
        guard live.on else { return }
        live.show.end(at: engine.beat())
        live.on = false
        live.song = nil
        reload(jump: 0)
    }
    /// Makes the performance part of the song: after everything there is, or in its place.
    func keepScenes(replace: Bool) {
        if live.on { stop() }
        let p = live.show
        let last = p.turns.compactMap(\.to).max() ?? 0
        let bar = song.barLength
        let end = (last / bar - 0.05).rounded(.up) * bar
        guard !p.isEmpty, end > 0.1 else { return }
        let made = song.performed(p, until: end)
        edit(label: replace ? "Replace with the Performance" : "Add the Performance") { s in
            guard !replace else {
                s = made
                return
            }
            let from = s.barLines.up(max(s.totalBeats, s.markers?.map(\.end).max() ?? 0) - 0.02)
            for var u in made.arrangement {
                u.at = from + (u.at ?? 0)
                s.arrangement.append(u)
            }
            if s.harmony != nil || made.harmony != nil {
                s.harmony =
                    (s.harmony ?? []).filter { $0.beat < from }
                    + (made.harmony ?? []).map { ChordEvent(beat: $0.beat + from, chord: $0.chord) }
            }
            for t in made.tracks {
                guard let i = s.trackIndex(t.id) else { continue }
                for l in t.automation ?? [] {
                    let pts = l.points.map { p in
                        var q = p
                        q.beat += from
                        return q
                    }
                    if let k = s.tracks[i].automation?.firstIndex(where: { $0.target == l.target }) {
                        s.tracks[i].automation![k].points += pts
                    }
                }
            }
            s.markers =
                (s.markers ?? []) + (made.markers ?? []).map { Marker(name: $0.name, at: $0.at + from, length: $0.length, color: $0.color) }
            s.end = nil
        }
        live.show = Performance()
        scenes = false
        notice =
            replace ? "The song is what you just performed. Undo brings the old order back." : "Your performance is at the end of the song."
    }
    func dropScenes() { live.show = Performance() }
}

/// The parts of the song side by side: every column a scene, every row a track.
struct ScenesView: View {
    @Environment(AppModel.self) private var app
    static let width: CGFloat = 132
    var body: some View {
        let l = (app.song.markers ?? []).sorted { $0.at < $1.at }
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    TrackHeaders().overlay(alignment: .top) { VStack(spacing: 0) { TracksCorner() } }
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(l) { SceneColumn(part: $0) }
                            Button("Add Scene", systemImage: "plus") { app.addScene() }.labelStyle(.iconOnly).buttonStyle(.borderless)
                                .frame(
                                    width: 44, height: TracksCanvas.top
                                ).help("Adds a part of four bars at the end of the song, for new loops")
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }.scrollBounceBehavior(.basedOnSize).overlay {
                if l.isEmpty {
                    ContentUnavailableView {
                        Label("No Scenes Yet", systemImage: "square.grid.2x2")
                    } description: {
                        Text(
                            "Every named part of the song is a scene. Name parts by dragging above the tracks, or start with an empty one.")
                    } actions: {
                        Button("Add Scene") { app.addScene() }
                    }.padding(.leading, 232)
                }
            }
            Divider()
            HStack(spacing: 14) {
                Picker("Start at", selection: Bindable(app.live).wait) {
                    ForEach(LiveSet.Wait.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .fixedSize().help("When a scene or a cell you click begins")
                Button("Stop All", systemImage: "stop.fill") { app.stop() }.disabled(!app.live.on)
                Spacer()
                if !app.live.show.isEmpty {
                    Menu(app.live.on ? "Stop and Keep" : "Keep This Performance") {
                        Button("Add It at the End of the Song") { app.keepScenes(replace: false) }
                        Button("Replace the Song with It") { app.keepScenes(replace: true) }
                        if !app.live.on {
                            Divider()
                            Button("Forget It") { app.dropScenes() }
                        }
                    }.fixedSize().help("Everything you started is written down. Put it into the tracks as you played it")
                }
            }.controlSize(.small).padding(.horizontal, 14).frame(height: 36)
        }.background(Look.desk)
    }
}
private struct SceneColumn: View {
    @Environment(AppModel.self) private var app
    var part: Marker
    var body: some View {
        let b = app.live.on ? app.engine.beat() : 0
        let _ = app.live.bars
        let rows = app.rows
        let turns = rows.map { app.live.on ? app.live.show.now($0.id, at: b) : nil }
        let mine = turns.filter { $0?.part == part.id }.count
        VStack(spacing: 0) {
            Button {
                app.launch(part.id)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: mine > 0 ? "play.circle.fill" : "play.circle").foregroundStyle(
                        mine > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    Text(part.name).lineLimit(1).fontWeight(.medium)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity).background(
                    Look.hue(part.color).opacity(0.35), in: RoundedRectangle(cornerRadius: 6)
                ).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(3).frame(height: TracksCanvas.top).help("Play \(part.name) on all tracks").contextMenu {
                Button("Rename\u{2026}") { app.rename(marker: part.id) }
                Button("Show in the Tracks") {
                    app.scenes = false
                    app.span = TimeSpan(a: part.at, b: part.end, tracks: Set(app.song.parts.map(\.id)))
                }
            }
            ForEach(Array(rows.enumerated()), id: \.1.id) { i, t in
                let next = app.live.on ? app.live.show.next(t.id, at: b) : nil
                SceneCell(
                    track: t, part: part, on: turns[i]?.part == part.id, soon: next?.part == part.id,
                    ending: turns[i]?.part == part.id && next != nil)
            }
        }.frame(width: ScenesView.width).overlay(alignment: .trailing) { Rectangle().fill(Look.line).frame(width: 1) }
    }
}
/// What one track plays in one part. A click starts it, another one stops it.
private struct SceneCell: View {
    @Environment(AppModel.self) private var app
    var track: Track, part: Marker, on: Bool, soon: Bool, ending: Bool
    var body: some View {
        let regions = app.song.regions(on: track.id).filter { $0.start < part.end - 0.01 && $0.end > part.at + 0.01 }
        let c = Look.hue(track.color)
        Group {
            if regions.isEmpty {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary).contentShape(Rectangle()).onTapGesture(count: 2) {
                    app.newRegion(on: track.id, at: part.at)
                }.help("Nothing here. Double-click to write something")
            } else {
                Button {
                    app.launch(on && !ending || soon ? nil : part.id, on: track.id)
                } label: {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 6).fill(c.opacity(on ? 0.55 : 0.25))
                        SceneArt(regions: regions, part: part).padding(.horizontal, 6).padding(.top, 20).padding(.bottom, 5)
                        HStack(spacing: 5) {
                            Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 9)).symbolEffect(
                                .pulse, isActive: soon || ending)
                            Text(app.song.section(regions[0].use.section)?.name ?? part.name).font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                        }.padding(.horizontal, 7).padding(.top, 4)
                        if on || soon { RoundedRectangle(cornerRadius: 6).strokeBorder(c, lineWidth: soon ? 1 : 2) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).contextMenu {
                    Button("Edit") {
                        app.open(region: regions[0].use.id)
                        app.showEditor()
                    }
                    Button("Play \(part.name) on All Tracks") { app.launch(part.id) }
                }.help(on ? "Stop \(track.name)" : "Play this on \(track.name)")
            }
        }.padding(3).frame(height: app.trackHeight).accessibilityLabel(
            "\(track.name) in \(part.name)\(on ? ", playing" : soon ? ", starts next" : "")")
    }
}
private struct SceneArt: View {
    @Environment(AppModel.self) private var app
    var regions: [Song.Placed], part: Marker
    var body: some View {
        let s = app.song
        let art = regions.compactMap { p in s.section(p.use.section).map { (p, PatternArt.of($0, s)) } }
        Canvas { c, size in
            let w = size.width / part.length
            for (p, a) in art {
                for k in stride(from: -p.skip, to: p.length - 0.001, by: max(0.25, p.natural)) {
                    let x0 = (p.start - part.at + k) * w
                    for m in a.marks {
                        let r = CGRect(x: x0 + m.x * w, y: m.y * (size.height - 2), width: max(1, m.w * w - 0.4), height: 2)
                        if r.minX >= -0.5, r.minX < size.width { c.fill(Path(r), with: .color(.primary.opacity(0.8))) }
                    }
                    for v in a.waves {
                        let r = CGRect(x: x0 + v.x * w, y: size.height / 2 - 3, width: v.w * w, height: 6).intersection(
                            CGRect(origin: .zero, size: size))
                        if !r.isNull { c.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(.primary.opacity(0.55))) }
                    }
                }
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
extension AppModel {
    /// Four empty bars with a name at the end of the song.
    func addScene() {
        let at = song.barLines.up(max(song.totalBeats, song.markers?.map(\.end).max() ?? 0) - 0.02)
        let m = Marker(name: freePartName(at: at), at: at, length: song.barLength * 4, color: (song.markers?.count ?? 0) % 10)
        edit(label: "Add Scene") { $0.place([m]) }
    }
}
