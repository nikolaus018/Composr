import AVKit
import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

/// The movie that belongs to the song, kept in step with it.
@MainActor @Observable final class MoviePlayer {
    @ObservationIgnored let player = AVPlayer()
    private(set) var url: URL?
    private(set) var facts: Movies.Facts?
    /// Where the picture is, in seconds.
    private(set) var time = 0.0
    var hears = false { didSet { player.isMuted = !hears } }
    var busy: String?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var shown = -1.0
    init() {
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
    }
    func open(_ a: AppModel) {
        let p = a.song.movie.map { URL(fileURLWithPath: $0.path) }
        guard p != url else { return }
        url = p
        facts = nil
        shown = -1
        guard let p, FileManager.default.fileExists(atPath: p.path) else {
            player.replaceCurrentItem(with: nil)
            return
        }
        player.replaceCurrentItem(with: AVPlayerItem(url: p))
        Task { facts = try? await Movies.look(p) }
    }
    func follow(_ a: AppModel, _ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else {
            player.pause()
            return
        }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self, weak a] _ in
            MainActor.assumeIsolated { if let a { self?.step(a) } }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    /// Puts the picture where the song is. It runs by itself from there, and is only moved when it drifted by more than a frame.
    private func step(_ a: AppModel) {
        open(a)
        guard let m = a.song.movie, player.currentItem?.status == .readyToPlay else { return }
        let want = a.seconds(at: a.engine.beat()) + m.offset
        let end = facts?.seconds ?? .infinity
        let frame = 1 / (facts?.rate ?? 25)
        if a.playing, want >= 0, want < end - frame {
            let now = player.currentTime().seconds
            if player.rate == 0 || abs(now - want) > max(0.045, frame * 1.2) {
                let ahead = 0.06
                let host = CMClockMakeHostTimeFromSystemUnits(HostTime.now + HostTime.host(ahead))
                player.setRate(1, time: CMTime(seconds: want + ahead, preferredTimescale: 90000), atHostTime: host)
            }
            shown = -1
        } else {
            if player.rate != 0 { player.pause() }
            let to = max(0, min(want, end - frame))
            if abs(to - shown) > 0.004 {
                shown = to
                player.seek(to: CMTime(seconds: to, preferredTimescale: 90000), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        let t = max(0, want)
        if abs(t - time) > 0.001 { time = t }
    }
}
extension AppModel {
    /// Seconds from the beginning of the song to a beat.
    func seconds(at b: Double) -> Double { engine.currentPlan().map { $0.tempo.sample(b) / engineRate } ?? b * 60 / song.tempo }
    func beat(atSecond s: Double) -> Double {
        max(0, engine.currentPlan().map { $0.tempo.beat(max(0, s) * engineRate) } ?? s * song.tempo / 60)
    }
    func chooseMovie() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie]
        p.message = "Choose a movie to write music for. It stays where it is."
        if p.runModal() == .OK, let u = p.url { setMovie(u) }
    }
    func setMovie(_ u: URL?, offset: Double? = nil) {
        edit(label: u == nil ? "Remove Movie" : "Add Movie") { s in
            s.movie = u.map { SongMovie(path: $0.path, offset: offset ?? (s.movie?.path == $0.path ? s.movie!.offset : 0)) }
        }
    }
    /// Its own sound on a track, at the place where the movie begins.
    func movieSound() {
        guard let m = song.movie else { return }
        movie.busy = "Taking Out the Sound"
        let here = sitting
        Task {
            defer { movie.busy = nil }
            let u = URL(fileURLWithPath: m.path)
            let t = FileManager.default.temporaryDirectory.appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".m4a")
            try? FileManager.default.removeItem(at: t)
            defer { try? FileManager.default.removeItem(at: t) }
            do {
                try await Movies.sound(of: u, to: t)
                guard sitting == here else { return }
                drop(t, at: beat(atSecond: -m.offset), on: nil)
            } catch { notice = "There\u{2019}s no sound in this movie that can be read." }
        }
    }
    /// - Returns: what went wrong, or nil.
    func exportMovie(to out: URL) async -> String? {
        guard let m = song.movie else { return "The song has no movie." }
        let s = song
        let st = engine.store
        movie.busy = "Writing the Movie"
        defer { movie.busy = nil }
        do {
            let x = await Task.detached { Exporter.render(s, store: st, tail: 6) }.value
            try await Movies.join(URL(fileURLWithPath: m.path), song: x, offset: m.offset, to: out)
            return nil
        } catch { return error.localizedDescription }
    }
}
struct MovieView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let m = app.movie
        Group {
            if let r = app.song.movie {
                if FileManager.default.fileExists(atPath: r.path) {
                    VStack(spacing: 0) {
                        Picture(player: m.player).frame(minHeight: 160)
                        Divider()
                        HStack(spacing: 14) {
                            Text(Movies.timecode(m.time, rate: m.facts?.rate ?? 25)).font(.body.monospacedDigit())
                            LabeledContent("Song Starts at") {
                                Field(value: String(format: "%.2f s", r.offset), width: 72) { t in
                                    guard let v = number(t.replacingOccurrences(of: "s", with: "")), abs(v) < 36000 else { return false }
                                    app.edit("movie", label: "Move Movie") { $0.movie?.offset = v }
                                    return true
                                }
                            }.help("Seconds into the movie where the song begins. Below zero the movie starts in the middle of the song")
                            Toggle("Movie Sound", isOn: Bindable(m).hears).disabled(m.facts?.sound == false)
                            Spacer()
                            if let b = m.busy {
                                ProgressView().controlSize(.small)
                                Text(b).foregroundStyle(.secondary)
                            }
                            Menu("Movie", systemImage: "ellipsis.circle") {
                                Button("Add Part Here") { app.addPart(at: app.barAtHead) }
                                Button("Put Its Sound on a Track") { app.movieSound() }.disabled(m.facts?.sound == false || m.busy != nil)
                                Divider()
                                Button("Export Movie with This Song\u{2026}") { export(r) }.disabled(m.busy != nil)
                                Divider()
                                Button("Choose Another\u{2026}") { app.chooseMovie() }
                                Button("Remove from the Song") { app.setMovie(nil) }
                            }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }.controlSize(.small).padding(.horizontal, 14).frame(height: 40)
                    }
                } else {
                    ContentUnavailableView {
                        Label("The Movie Is Gone", systemImage: "film")
                    } description: {
                        Text("\((r.path as NSString).lastPathComponent) isn\u{2019}t where it was.")
                    } actions: {
                        Button("Choose It Again\u{2026}") { app.chooseMovie() }
                        Button("Remove from the Song") { app.setMovie(nil) }
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("No Movie", systemImage: "film")
                } description: {
                    Text("Choose a movie, and it plays along with the song. When you\u{2019}re done, export it with your music.")
                } actions: {
                    Button("Choose Movie\u{2026}") { app.chooseMovie() }.disabled(!app.isOpen)
                }
            }
        }.onAppear { m.follow(app, true) }.onDisappear {
            m.follow(app, false)
            app.watching = false
        }
    }
    private func export(_ r: SongMovie) {
        let p = NSSavePanel()
        p.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie]
        p.nameFieldStringValue = app.song.name + ".mov"
        guard p.runModal() == .OK, let u = p.url else { return }
        Task {
            let bad = await app.exportMovie(to: u)
            app.notice = bad ?? "\(u.lastPathComponent) is saved, with your song in it."
        }
    }
    private struct Picture: NSViewRepresentable {
        var player: AVPlayer
        func makeNSView(context: Context) -> AVPlayerView {
            let v = AVPlayerView()
            v.controlsStyle = .none
            v.player = player
            v.videoGravity = .resizeAspect
            return v
        }
        func updateNSView(_ v: AVPlayerView, context: Context) {}
    }
}
