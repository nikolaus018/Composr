import ComposrAssist
import ComposrCore
import ComposrEngine
import Foundation

/// Which sounds and loops on this Mac come closest to what carries a song. Measured, because names and tags don't say how something sounds.
public enum Alike {
    public struct Near: Sendable { public var name: String, detail: String, far: Double }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [URL: Timbre] = [:]

    /// Sounds nobody builds a song on. By colour alone a siren and a church bell came out as the closest thing to Lil Peep's guitars.
    static let novel: Set<String> = [
        "Siren", "Church Bell", "Tubular Bells", "Horror Bell", "Timpani", "Gamelan", "Celesta", "Glockenspiel", "Toy Piano", "Xylophone",
        "Ukulele", "Banjo", "Mandolin", "Engine Room", "Ocean", "Slow Weather", "Frozen Air", "Didgeridoo", "G-Funk Whistle", "Tuba",
    ]
    /// The instruments that carry a song, as they were heard, loudest first. What lies 7 dB under the loudest only leaked over from it or decorates.
    static func heard(_ h: Heard) -> [String] {
        let l = ["guitar", "piano", "other"].compactMap { k in h.parts[k].map { (k, $0.loud) } }.sorted { $0.1 > $1.1 }
        guard let top = l.first?.1 else { return [] }
        return l.filter { $0.1 > top - 7 }.map(\.0)
    }
    /// Whether a sound belongs to one of the instruments that were heard. Synths and samples can be anything.
    static func fits(_ p: Preset, _ heard: [String]) -> Bool {
        // Imitations of folk instruments and sounds out of games are close in colour to many things and in character to nothing. A dark rap song was answered with a koto, a mandolin and "Computer".
        if novel.contains(p.name) || p.category == "World" { return false }
        let about = SoundNotes.about(p).lowercased()
        if ["imitation", "game", "folk", "scifi", "cartoon", "fairy", "christmas"].contains(where: about.contains) { return false }
        if heard.isEmpty { return true }
        switch p.category {
        case "Guitars": return heard.contains("guitar")
        case "Keys": return heard.contains("piano") || heard == ["other"]
        default: return heard.contains("other") || heard.isEmpty
        }
    }
    /// Every melodic sound in Composr that could be meant plays the song's own loop, so register and rhythm are the same and only the sound differs.
    static func sounds(_ t: Timbre, notes: [GridNote], bars: Int, meter: Int, tempo: Double, heard: [String] = [], most: Int = 8) -> [Near] {
        guard !notes.isEmpty else { return [] }
        let list = Library.presets.filter { !$0.isDrums && !["Bass", "Effects", "FX", "Textures"].contains($0.category) && fits($0, heard) }
        let text = Notation.text(notes, bar: Double(meter), flats: false)
        var bare = Song(name: "alike", tempo: tempo, key: Key(0, .minor))
        bare.sections = [Section(name: "Loop", bars: bars)]
        bare.arrangement = [SectionUse(section: bare.sections[0].id)]
        return parallel(list) { p -> Near? in
            var s = bare
            s.tracks = [
                Track(id: "t", name: "t", kind: .instrument, sound: Sound(preset: p.name), effects: p.effects),
                Track(id: Song.masterID, name: "Master", kind: .master),
            ]
            guard (try? Changes.apply([["op": "notes", "track": "t", "notes": .string(text)]], to: &s, Focus(section: s.sections[0].id))) != nil,
                let x = Timbre(Exporter.render(s, store: AudioStore(), tail: 0.5))
            else { return nil }
            return Near(name: p.name, detail: SoundNotes.about(p), far: t.distance(to: x, notes: true))
        }.compactMap { $0 }.sorted { $0.far < $1.far }.prefix(most).map { $0 }
    }
    /// Whether a loop plays a tune or chords.
    static func melodic(_ e: SampleIndex.Entry) -> Bool {
        let w = (e.tags.family + " " + e.tags.instrument + " " + e.name).lowercased()
        return e.kind == .loop && e.tags.tonic != nil
            && !["drum", "beat", "percussion", "shaker", "bass", "vocal", "fx", "effect", "hat", "kick", "snare", "topper"].contains { w.contains($0) }
    }
    static func timbre(_ u: URL) -> Timbre? {
        if let t = lock.withLock({ known[u] }) { return t }
        guard let x = try? AudioFiles.read(u).channels else { return nil }
        // Twelve seconds say how it sounds.
        guard let t = Timbre(x.map { Array($0.prefix(Int(engineRate) * 12)) }) else { return nil }
        lock.withLock { known[u] = t }
        return t
    }
    /// Loops in the order of how close they sound once they're bent to this tempo and key.
    static func order(_ l: [SampleIndex.Entry], by t: Timbre, tempo: Double, key: Key?) -> [(SampleIndex.Entry, Double)] {
        parallel(l) { e -> (SampleIndex.Entry, Double)? in
            let f = LoopFit(e.tags, tempo: tempo, key: key)
            return timbre(e.url).map { (e, t.distance(to: $0, semitones: f.semitones, speed: f.speed)) }
        }.compactMap { $0 }.sorted { $0.1 < $1.1 }
    }
    /// Melodic loops among what was found, closest first, then the rest as it was. nil when there are none to compare.
    public static func sorted(_ hit: [SampleIndex.Entry], by t: Timbre, tempo: Double, key: Key?) -> [SampleIndex.Entry]? {
        // Those that bend least stand first already. Comparing several hundred takes a second or two.
        let l = hit.filter { melodic($0) && (0.8...1.25).contains(LoopFit($0.tags, tempo: tempo, key: key).speed) }.prefix(400)
        guard l.count > 1 else { return nil }
        let o = order(Array(l), by: t, tempo: tempo, key: key).map(\.0)
        let taken = Set(o.map(\.url))
        return o + hit.filter { !taken.contains($0.url) }
    }
    /// The same for a loop, by the instrument it's tagged with.
    static func fits(_ e: SampleIndex.Entry, _ heard: [String]) -> Bool {
        let w = (e.tags.instrument + " " + e.name).lowercased()
        if heard.isEmpty { return true }
        if w.contains("guitar") || w.contains("dobro") { return heard.contains("guitar") }
        if w.contains("piano") || w.contains("keys") { return heard.contains("piano") || heard == ["other"] }
        return heard.contains("other") || heard.isEmpty
    }
    /// How much of a loop is silent. One that's four strums and then nothing measures like any other.
    public static func empty(_ u: URL) -> Double {
        if let v = lock.withLock({ holes[u] }) { return v }
        guard let x = try? AudioFiles.read(u).channels, let n = x.first?.count, n > 0 else { return 1 }
        let k = max(4, Int(Double(n) / engineRate / 0.5))
        let q = Gaps.quiet(x, each: Double(n) / engineRate / Double(k), count: k)
        let v = Double(q.filter { $0 }.count) / Double(max(1, q.count))
        lock.withLock { holes[u] = v }
        return v
    }
    nonisolated(unsafe) private static var holes: [URL: Double] = [:]
    static func loops(_ t: Timbre, tempo: Double, key: Key?, _ roots: [String], heard: [String] = [], most: Int = 10) -> [Near] {
        let l = SampleIndex.shared.entries(roots).filter { e in
            guard melodic(e), fits(e, heard) else { return false }
            let f = LoopFit(e.tags, tempo: tempo, key: key)
            return (0.84...1.2).contains(f.speed) && abs(f.semitones) <= 3
        }
        return order(l, by: t, tempo: tempo, key: key).prefix(most * 3).filter { empty($0.0.url) < 0.25 }.prefix(most).map { e, d in
            Near(name: e.name, detail: SampleWords.fit(e, tempo: tempo, key: key), far: d)
        }
    }
    /// For `composr-cli alike`: takes the first half of a loop and looks for it among the second halves of all others. Then a sound that plays other notes among all sounds.
    public static func check(_ roots: [String]) -> String {
        let all = SampleIndex.shared.entries(roots).filter(melodic)
        let l = stride(from: 0, to: all.count, by: max(1, all.count / 300)).map { all[$0] }
        let h = parallel(l) { e -> (Timbre, Timbre)? in
            guard let x = try? AudioFiles.read(e.url).channels, x[0].count > Int(engineRate) * 6 else { return nil }
            let n = x[0].count / 2
            guard let a = Timbre(x.map { Array($0[..<n]) }), let b = Timbre(x.map { Array($0[n...]) }) else { return nil }
            return (a, b)
        }.compactMap { $0 }
        func rank(_ i: Int) -> Int {
            let d = h[i].0.distance(to: h[i].1)
            return h.filter { h[i].0.distance(to: $0.1) < d }.count
        }
        let r = parallel(Array(h.indices), rank)
        func far(_ x: [Double]) -> Double { x.sorted()[x.count / 2] }
        return
            "\(h.count) loops, second half found by the first: \(r.filter { $0 == 0 }.count * 100 / r.count)% at once, \(r.filter { $0 < 10 }.count * 100 / r.count)% in the first ten; by chance \(1000 / h.count)%. Halves lie \(String(format: "%.1f", far(h.map { $0.0.distance(to: $0.1) }))) dB apart, different loops \(String(format: "%.1f", far(h.indices.map { h[$0].0.distance(to: h[($0 + h.count / 2) % h.count].1) })))."
    }
    /// Said after what was heard.
    public static func text(_ s: Score, _ roots: [String]) -> String {
        guard let t = s.h.tune else { return "" }
        let n = s.loopNotes
        let on = heard(s.h)
        let a = sounds(t, notes: n.notes, bars: n.bars, meter: s.meter, tempo: s.tempo, heard: on)
        let b = roots.isEmpty ? [] : loops(t, tempo: s.tempo, key: s.key, roots, heard: on)
        func line(_ x: Near) -> String { "- \(x.name) (\(Int(x.far.rounded())) dB apart): \(x.detail)" }
        var o = [
            "\nWHAT COMES CLOSEST HERE to the parts that carry the tune, measured by colour, how notes die away and how busy it is. Under 5 dB is a close relative, over 10 something else. It doesn't know whether the playing or the mood fits, so choose among these, don't just take the first."
        ]
        if !a.isEmpty { o += ["Composr's sounds, playing this song's loop:"] + a.map(line) }
        if !b.isEmpty { o += ["Loops on this Mac that bend to this tempo and key:"] + b.map(line) }
        return o.count == 1 ? "" : o.joined(separator: "\n")
    }
}
