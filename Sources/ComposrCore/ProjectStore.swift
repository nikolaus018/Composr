import Foundation

/// A song on disk: a folder holding the working song, its history and its recordings.
///
///     My Song.composr/
///       song.json          working state, saved continuously
///       history.json       versions and branches
///       objects/<hash>     compressed snapshots
///       audio/<id>.wav     recordings, never modified after writing
public final class ProjectStore: @unchecked Sendable {
    public let url: URL
    public var audio: URL { url.appendingPathComponent("audio") }
    private var objects: URL { url.appendingPathComponent("objects") }
    private var written = Set<String>()
    private let queue = DispatchQueue(label: "composr.save")

    /// A song that's already there. Never creates anything, so a song that was deleted doesn't come back as an empty folder, and one that isn't a song stays as it is.
    public convenience init(opening url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("song.json").path) else { throw Missing.song }
        try self.init(url: url)
    }
    public enum Missing: LocalizedError {
        case song
        public var errorDescription: String? { "There's no Composr song there." }
    }
    public init(url: URL) throws {
        self.url = url
        for d in [url, url.appendingPathComponent("audio"), url.appendingPathComponent("objects")] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        written = Set(try FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("objects").path))
    }
    public func load() throws -> (Song, History) {
        var h = History()
        damage = nil
        if let d = try? Data(contentsOf: url.appendingPathComponent("history.json")) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .secondsSince1970
            // Damaged versions mustn't keep the song itself from opening. The file is set aside, not thrown away.
            do { h = try dec.decode(History.self, from: d) } catch {
                aside("history")
                damage = .versions
            }
            for c in h.commits.values where h.objects[c.object] == nil {
                if let z = try? Data(contentsOf: objects.appendingPathComponent(c.object)),
                    let raw = try? (z as NSData).decompressed(using: .zlib)
                {
                    h.objects[c.object] = raw as Data
                }
            }
        }
        var song: Song
        var whole = true
        do {
            song = try JSONDecoder().decode(Song.self, from: Data(contentsOf: url.appendingPathComponent("song.json")))
        } catch {
            // The working song can't be read: its newest version still can. What was damaged is set aside.
            let l = h.commits.values.sorted { $0.date > $1.date }
            guard let (c, s) = l.lazy.compactMap({ c in (try? h.song(at: c.id)).map { (c, $0) } }).first else { throw error }
            aside("song")
            damage = .song(c.date)
            song = s
            whole = false
        }
        song.keepItsSound()
        song.repair()
        song.numberTakes()
        queue.sync {
            saved = whole ? song : nil
            index = try? ProjectStore.index(h)
        }
        return (song, h)
    }
    /// What couldn't be read when the song was opened last.
    public enum Damage: Equatable, Sendable {
        case versions
        case song(Date)
    }
    public private(set) var damage: Damage?
    /// Keeps a damaged file under another name. One that was set aside before stays too.
    private func aside(_ name: String) {
        let m = FileManager.default
        var to = url.appendingPathComponent(name + "-damaged.json")
        var n = 2
        while m.fileExists(atPath: to.path) {
            to = url.appendingPathComponent("\(name)-damaged \(n).json")
            n += 1
        }
        try? m.copyItem(at: url.appendingPathComponent(name + ".json"), to: to)
    }
    /// What's on disk. A song that was only looked at isn't written again, so the date it was last worked on stays true.
    private var saved: Song?, index: Data?
    /// Something was worked out again that isn't a change to the song, so it needn't be written until something else is.
    public func expect(_ song: Song) { queue.sync { saved = song } }
    private static func index(_ h: History) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        return try e.encode(h)
    }
    public func save(_ song: Song, _ history: History) throws { try queue.sync { try write(song, history) } }
    public func saveLater(_ song: Song, _ history: History, done: @escaping @Sendable (Error?) -> Void) {
        queue.async {
            do {
                try self.write(song, history)
                done(nil)
            } catch { done(error) }
        }
    }
    /// Waits for saves under way and refuses later ones, before the song's folder is removed.
    public func finish() { queue.sync { closed = true } }
    private var closed = false
    private func write(_ song: Song, _ history: History) throws {
        if closed { return }
        // Snapshots go first, so the index never points at something missing.
        for (h, d) in history.objects where !written.contains(h) {
            try ((d as NSData).compressed(using: .zlib) as Data).write(to: objects.appendingPathComponent(h), options: .atomic)
            written.insert(h)
        }
        let i = try ProjectStore.index(history)
        if i != index {
            try i.write(to: url.appendingPathComponent("history.json"), options: .atomic)
            index = i
        }
        // The name is the file's, so a new one alone is no change to the music.
        var same = saved
        same?.name = song.name
        if same == song, FileManager.default.fileExists(atPath: url.appendingPathComponent("song.json").path) { return }
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        try e.encode(song).write(to: url.appendingPathComponent("song.json"), options: .atomic)
        saved = song
    }
}

extension Song {
    /// A song from somewhere else, or one that was damaged, can hold numbers no song has. They'd stop the app when it works out where things are, so they're put right as it opens. Everything Composr writes itself passes unchanged.
    mutating func repair() {
        func ok(_ v: Double, _ r: ClosedRange<Double>, _ d: Double) -> Double { r.contains(v) ? v : d }
        let pace = 5.0...2000
        let long = 1e6
        tempo = ok(tempo, pace, 120)
        if !(1...64).contains(meterTop) || ![1, 2, 4, 8, 16, 32, 64].contains(meterBottom) {
            meterTop = 4
            meterBottom = 4
        }
        var seen = Set<ID>()
        tracks.removeAll { !seen.insert($0.id).inserted }
        seen = []
        arrangement.removeAll { !seen.insert($0.id).inserted }
        for i in rhythms.indices {
            rhythms[i].grid = ok(rhythms[i].grid, 0.001...long, 0.25)
            rhythms[i].length = ok(rhythms[i].length, 0...long, 4)
        }
        for i in sections.indices {
            if !(1...100_000).contains(sections[i].bars) { sections[i].bars = 4 }
            sections[i].tempo = sections[i].tempo.map { ok($0, pace, tempo) }
        }
        for i in arrangement.indices {
            arrangement[i].at = arrangement[i].at.map { ok($0, 0...long, 0) }
            arrangement[i].span = arrangement[i].span.flatMap { (0...long).contains($0) ? $0 : nil }
            arrangement[i].skip = arrangement[i].skip.flatMap { (0...long).contains($0) ? $0 : nil }
            arrangement[i].variation.tempo = arrangement[i].variation.tempo.map { ok($0, pace, tempo) }
        }
        mendNumbers()
    }
    /// Where the tempo changes along the playlist. When blocks overlap, the one that started first decides, the same as in playback.
    var tempos: [(Double, Double)] {
        if isTracked { return tempoTrack.map { t in (t[0].beat > 0.01 ? [(0, tempo)] : []) + t.map { ($0.beat, $0.bpm) } } ?? [(0, tempo)] }
        let p = placed.filter { $0.use.muted != true && $0.natural > 0 }
        var o: [(Double, Double)] = []
        for b in Set([0] + p.map(\.start) + p.map(\.end)).sorted() {
            let t =
                p.filter { $0.start <= b + 1e-6 && $0.end > b + 1e-6 }.sorted { $0.start < $1.start }.compactMap {
                    effective($0.use)?.tempo
                }.first ?? tempo
            if o.last?.1 != t { o.append((b, t)) }
        }
        return o
    }
}

/// Standard MIDI file export: one track per part, exactly as it plays.
public enum MIDIFile {
    public static func data(_ song: Song) -> Data {
        let ppq = 480
        func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        func vlq(_ v: Int) -> [UInt8] {
            var o = [UInt8(v & 127)]
            var x = v >> 7
            while x > 0 {
                o.insert(UInt8(x & 127) | 128, at: 0)
                x >>= 7
            }
            return o
        }
        func chunk(_ ev: [(Int, [UInt8])]) -> [UInt8] {
            var b: [UInt8] = []
            var last = 0
            // A note ends before the next one begins, and a syllable stands before the note that sings it.
            func rank(_ e: [UInt8]) -> Int { e[0] & 0xF0 == 0x80 ? 0 : e[0] == 0xFF ? 1 : 2 }
            for (t, e) in ev.sorted(by: { ($0.0, rank($0.1)) < ($1.0, rank($1.1)) }) {
                b += vlq(max(0, t - last)) + e
                last = max(last, t)
            }
            b += [0, 0xFF, 0x2F, 0]
            return Array("MTrk".utf8) + be(b.count, 4) + b
        }
        func text(_ k: UInt8, _ s: String) -> [UInt8] {
            var s = s
            while s.utf8.count > 127 { s.removeLast() }  // never through the middle of a letter
            let u = Array(s.utf8)
            return [0xFF, k, UInt8(u.count)] + u
        }
        var meta: [(Int, [UInt8])] = [(0, [0xFF, 0x58, 4, UInt8(song.meterTop), UInt8(log2(Double(song.meterBottom))), 24, 8])]
        for m in song.meterTrack ?? [] {
            meta.append((Int(m.beat * Double(ppq)), [0xFF, 0x58, 4, UInt8(m.top), UInt8(log2(Double(m.bottom))), 24, 8]))
        }
        var tracks: [ID: [(Int, [UInt8])]] = [:]
        for p in song.placed where p.use.muted != true {
            guard let s = song.effective(p.use), p.natural > 0 else { continue }
            for k in stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural) {
                let at = p.origin + k
                let skip = max(0, p.start - at)
                let limit = p.end - at < p.natural - 0.001 ? p.end - at : .infinity
                if !song.isTracked { meta.append((Int((at + skip) * Double(ppq)), text(6, s.name))) }
                for (id, part) in s.parts {
                    let cx = SectionContext(song: song, section: s, transpose: song.transposes(id) ? p.use.variation.transpose : 0)
                    let ch: UInt8 = song.track(id)?.kind == .drums ? 9 : 0
                    for l in part.muted ? [] : part.controls ?? [] {
                        for x in l.steps(from: skip, to: min(p.natural, limit), every: 1.0 / 48) {
                            let v = max(0, min(1, x.value))
                            let w = min(16383, Int((v * 16384).rounded()))
                            tracks[id, default: []].append(
                                (
                                    Int(((at + x.beat) * Double(ppq)).rounded()),
                                    l.kind == .bend
                                        ? [0xE0 | ch, UInt8(w & 127), UInt8(w >> 7)]
                                        : [0xB0 | ch, l.kind == .mod ? 1 : 64, UInt8((v * 127).rounded())]
                                ))
                        }
                    }
                    var sounding = Resolver.resolve(part, in: cx, rhythms: song.rhythms, feels: song.feels)
                    if song.track(id)?.kind == .instrument, let fx = NoteEffects(song.track(id)?.noteEffects, key: song.key(at: at + skip))
                    {
                        var feel = song.feel(part.feel)
                        feel?.push += part.push
                        sounding = fx.apply(sounding, at: at, length: cx.length, feel: feel, tempo: cx.tempo)
                    }
                    for n in sounding
                    where n.start < limit - 0.001 && (skip == 0 || n.start >= skip - 0.001) {
                        let a = Int(((at + n.start) * Double(ppq)).rounded())
                        let b = max(a + 1, Int(((at + min(n.end, limit)) * Double(ppq)).rounded()))
                        if let w = n.lyric { tracks[id, default: []].append((a, text(5, w))) }
                        tracks[id, default: []] += [
                            (a, [0x90 | ch, UInt8(n.pitch), UInt8(max(1, min(127, n.velocity * 127)))]),
                            (b, [0x80 | ch, UInt8(n.pitch), 0]),
                        ]
                    }
                }
            }
        }
        // The parts of the song by their names, and its keys.
        for m in song.markers ?? [] { meta.append((Int((m.at * Double(ppq)).rounded()), text(6, m.name))) }
        for k in [KeyChange(beat: 0, key: song.key)] + (song.keyTrack ?? []) {
            let minor = k.key.scale == .minor || k.key.scale.steps.contains(3) && !k.key.scale.steps.contains(4)
            // Sharps are counted up in fifths, flats down.
            var n = (k.key.tonic + (minor ? 3 : 0)) * 7 % 12
            if n > 6 || n == 6 && k.key.prefersFlats { n -= 12 }
            meta.append((Int((k.beat * Double(ppq)).rounded()), [0xFF, 0x59, 2, UInt8(bitPattern: Int8(n)), minor ? 1 : 0]))
        }
        var tempos = song.tempos
        // MIDI knows no even change, so one is written as steps of an eighth note.
        for (c, next) in zip(song.tempoTrack ?? [], (song.tempoTrack ?? []).dropFirst()) where song.isTracked && c.glide == true {
            for b in stride(from: c.beat + 0.5, to: next.beat - 0.25, by: 0.5) { tempos.append((b, song.bpm(at: b))) }
        }
        for (b, t) in tempos { meta.append((Int((b * Double(ppq)).rounded()), [0xFF, 0x51, 3] + be(Int((60_000_000 / t).rounded()), 3))) }
        let list = song.tracks.filter { tracks[$0.id] != nil }
        var out = Array("MThd".utf8) + be(6, 4) + be(1, 2) + be(list.count + 1, 2) + be(ppq, 2) + chunk(meta)
        for (i, t) in list.enumerated() {
            let ch = UInt8([0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15][i % 15])
            let ev = tracks[t.id]!.map { (time, e) -> (Int, [UInt8]) in t.kind == .drums || e[0] == 0xFF ? (time, e) : (time, [e[0] | ch] + e.dropFirst()) }
            out += chunk([(0, text(3, t.name))] + ev)
        }
        return Data(out)
    }
}
