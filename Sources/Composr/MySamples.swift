import AppKit
import ComposrCore
import ComposrEngine

/// Sounds you made yourself and want in every song, like a producer tag. They're ordinary files in Music, under Composr, Samples.
extension AppModel {
    static var mySamples: URL { home.appendingPathComponent("Samples") }
    static var hasSamples: Bool { FileManager.default.fileExists(atPath: mySamples.path) }

    /// Saves what one block of the playlist plays, with its effects and without the silence around it. A muted block counts as if it weren't.
    func saveSample(block id: ID, named n: String? = nil) async -> URL? {
        guard let p = song.placed.first(where: { $0.use.id == id }), let x = song.section(p.use.section) else { return nil }
        var u = p.use
        u.muted = nil
        var s = song
        s.arrangement = [u]
        // Cut out where it is, so automation, tempo and key are the ones it's heard with.
        if s.isTracked, u.at != nil {
            s = s.excerptForBounce(p.start, p.end)
        } else {
            s.arrangement[0].at = 0
            s.arrangement[0].row = 0
        }
        return await saveSample(s, n ?? x.name)
    }
    func saveSample(use id: ID, named n: String? = nil) async -> URL? { await saveSample(block: id, named: n) }
    /// A recording, or the selected stretch of it.
    func saveSample(clip id: ID, range: ClosedRange<Double>?, named n: String? = nil) async -> URL? {
        guard let t = trackID, let x = section, var c = x.parts[t]?.clips.first(where: { $0.id == id }) else { return nil }
        if let r = range {
            c.trimEnd(to: r.upperBound)
            c.trimStart(by: r.lowerBound)
        }
        let place = c.start
        c.start = 0
        var y = SongSection(name: c.name, bars: max(1, Int((c.length / song.barLength).rounded(.up))))
        y.tempo = x.tempo
        y.parts[t] = Part(clips: [c])
        var s = song
        s.sections = [y]
        s.arrangement = [SectionUse(section: y.id, at: 0, row: 0)]
        // Cut out where it lies, so automation, tempo and key are the ones it's heard with.
        if s.isTracked, let u = useID, let o = song.origin(of: u) {
            let at = o + place
            s.arrangement[0].at = at
            s = s.excerptForBounce(at, at + max(1, c.length))
        }
        return await saveSample(s, n ?? (track?.name ?? c.name))
    }
    private func saveSample(_ given: Song, _ name: String) async -> URL? {
        var s = given
        let st = engine.store
        let plays = Set(
            s.sections.filter { x in s.arrangement.contains { $0.section == x.id } }.flatMap { $0.parts.filter { !$0.value.isEmpty }.keys })
        for i in s.tracks.indices {
            s.tracks[i].solo = false
            s.tracks[i].soloPads = nil
            if s.tracks[i].kind == .master {
                s.tracks[i].effects = []
                s.tracks[i].volume = 0
            }
        }
        if s.tracks.allSatisfy({ !plays.contains($0.id) || $0.mute }) { for i in s.tracks.indices { s.tracks[i].mute = false } }
        let dir = AppModel.mySamples
        let base = AppModel.fileName(name).isEmpty ? "Sample" : AppModel.fileName(name)
        let song = s
        do {
            let u = try await Task.detached { () -> URL? in
                var x = Exporter.render(song, store: st, tail: 3)
                let top = x.reduce(Float(0)) { max($0, $1.reduce(0) { max($0, abs($1)) }) }
                guard top > 0.001 else { return nil }
                func on(_ i: Int) -> Bool { abs(x[0][i]) > top * 0.006 || abs(x[1][i]) > top * 0.006 }
                let n = x[0].count
                let a = max(0, (x[0].indices.first(where: on) ?? 0) - 240)
                let b = min(n, (x[0].indices.last(where: on) ?? n - 1) + 2400)
                let g = min(8, 0.89 / top)
                x = x.map { c in
                    var o = c[a..<b].map { $0 * g }
                    let k = min(1200, o.count)
                    for i in 0..<k { o[o.count - 1 - i] *= Float(i) / Float(k) }
                    return o
                }
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                var f = dir.appendingPathComponent(base + ".wav")
                var k = 2
                while FileManager.default.fileExists(atPath: f.path) {
                    f = dir.appendingPathComponent("\(base) \(k).wav")
                    k += 1
                }
                try AudioFiles.write(x, to: f, format: .wav24)
                return f
            }.value
            guard let u else {
                notice = "Nothing can be heard in there, so there’s nothing to save."
                return nil
            }
            browser.saved += 1
            return u
        } catch {
            notice = "Couldn’t save the sample: \(error.localizedDescription)"
            return nil
        }
    }
    /// Saves it and shows where it went.
    func keepSample(_ make: @escaping () async -> URL?) {
        Task {
            guard let u = await make() else { return }
            if !browser.query.isEmpty {
                browser.query = ""
                browser.cursor = .list
            }
            browser.kind = .samples
            browsing = true
            notice = "\u{201C}\(u.deletingPathExtension().lastPathComponent)\u{201D} is under My Samples in the browser, for every song."
        }
    }
}
