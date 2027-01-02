import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Recorded guitars, struck again and again the way riffs do it.
@Suite struct StrikeTests {
    /// One note a beat at 120 bpm, dry. Every second strike is another key when `between` is given, as in a picked pattern.
    static func play(_ p: String, _ key: Int, _ n: Int, between: Int? = nil, velocity: (Int) -> Double = { _ in 0.8 }) -> [[Float]] {
        let y = Exporter.render(song(p, key, n, between: between, velocity: velocity), store: AudioStore(), tail: 0)[0]
        let w = between == nil ? 24000 : 48000
        return (0..<n).map { Array(y[$0 * w..<$0 * w + 16000]) }
    }
    static func song(_ p: String, _ key: Int, _ n: Int, between: Int? = nil, velocity: (Int) -> Double = { _ in 0.8 }) -> Song {
        var s = Song(name: "t", tempo: 120, key: Key(0, .minor))
        let step = between == nil ? 1.0 : 2.0
        var lanes: [Lane] = []
        func lane(_ k: Int, _ off: Double, _ v: (Int) -> Double) {
            let r = Rhythm(name: "r\(k)", length: Double(n) * step, hits: (0..<n).map { Hit(Double($0) * step + off, velocity: v($0), length: 0.9) })
            s.rhythms.append(r)
            lanes.append(Lane(steps: [NoteStep([k])], rhythm: r.id, articulation: Articulation(.played), follow: .off))
        }
        lane(key, 0, velocity)
        if let between { lane(between, 1) { _ in 0.8 } }
        s.tracks = [
            Track(id: "t", name: "t", kind: .instrument, sound: Sound(preset: p), effects: []),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        var x = Section(name: "a", bars: Int((Double(n) * step / 4).rounded(.up)))
        x.parts["t"] = Part(lanes: lanes)
        s.sections = [x]
        s.arrangement = [SectionUse(section: x.id)]
        return s
    }
    /// How alike two strikes are: 1 is the same recording.
    static func alike(_ a: [Float], _ b: [Float]) -> Double {
        func dot(_ x: [Float], _ y: [Float]) -> Double { zip(x, y).reduce(0) { $0 + Double($1.0 * $1.1) } }
        return dot(a, b) / max(1e-12, (dot(a, a) * dot(b, b)).squareRoot())
    }
    @Test(arguments: ["Clean Electric", "Crunch Guitar", "Nylon Guitar", "Steel Guitar"])
    func repeatsDiffer(_ p: String) {
        for between in [nil, 50] {
            let x = Self.play(p, 60, 8, between: between)
            for i in 1..<x.count { #expect(Self.alike(x[i], x[i - 1]) < 0.98, "\(p) strike \(i), between \(between ?? 0): \(Self.alike(x[i], x[i - 1]))") }
        }
    }
    /// Counted out, not rolled: an export is what was heard.
    @Test func theSameEveryTime() {
        // One song, exported twice.
        for (p, vary) in [("Clean Electric", 1.0), ("Clean Electric", 0), ("Grand Piano", 1)] {
            var s = Self.song(p, 60, 6, between: 53)
            s.tracks[0].sound?.params["vary"] = vary
            let a = Exporter.render(s, store: AudioStore(), tail: 0)[0]
            let b = Exporter.render(s, store: AudioStore(), tail: 0)[0]
            let off = zip(a, b).map { abs($0 - $1) }.max() ?? 1
            // Inside the test program two renders sometimes differ by up to 0.00002, the piano too, which has no variation. `composr-cli twice` never shows it. Why isn't known.
            #expect(a.count == b.count && off < 3e-5, "\(p), variation \(vary): off by \(off)")
        }
    }
    /// They stay one guitar: no strike jumps out in strength, and all are in tune.
    @Test(arguments: ["Clean Electric", "Nylon Guitar", "Steel Guitar"])
    func repeatsBelongTogether(_ p: String) {
        for key in stride(from: 43, through: 76, by: 3) {
            let x = Self.play(p, key, 6)
            let l = x.map { q in 10 * log10(q.reduce(0.0) { $0 + Double($1 * $1) } / Double(q.count) + 1e-12) }
            #expect(l.max()! - l.min()! < 5, "\(p) \(key): \(l.map { ($0 * 10).rounded() / 10 })")
        }
    }
    /// Soft picking is duller. Only quieter, it sounds typed in.
    @Test(arguments: ["Clean Electric", "Nylon Guitar"])
    func softIsDuller(_ p: String) {
        let x = Self.play(p, 55, 8) { $0 < 4 ? 0.95 : 0.35 }
        func top(_ q: [Float]) -> Double {
            let b = VoiceAnalysis.bands(q)
            return b[3] - b[1]
        }
        let loud = (0..<4).map { top(x[$0]) }.reduce(0, +) / 4
        let soft = (4..<8).map { top(x[$0]) }.reduce(0, +) / 4
        #expect(soft < loud - 3, "\(p): loud \(loud), soft \(soft)")
    }
    /// Instruments recorded softly and loudly keep to one of them while the strength stays the same.
    @Test(arguments: ["Steel Guitar", "Upright Piano", "Cellos", "Grand Piano", "Spiccato Strings"])
    func oneStrengthOneColour(_ p: String) {
        for v in [0.3, 0.45, 0.7] {
            let x = Self.play(p, 57, 6) { _ in v }
            let b = x.map { q in let b = VoiceAnalysis.bands(q); return b[3] - b[1] }
            #expect(b.max()! - b.min()! < 9, "\(p) at \(v): \(b.map { $0.rounded() })")
        }
    }
    /// A finished song doesn't change by itself.
    @Test func songsFromBeforeKeepTheirSound() throws {
        let own = Set(Library.presets.filter { if case .samples(let i) = $0.engine { i.allSatisfy(SampleInstrument.plucked.contains) } else { false } }.map(\.name))
        #expect(own == Song.strung, "\(own.symmetricDifference(Song.strung))")
        var old = Song(name: "t")
        old.tracks = [Track(id: "a", name: "a", kind: .instrument, sound: Sound(preset: "Clean Electric")), Track(id: "b", name: "b", kind: .instrument, sound: Sound(preset: "Grand Piano"))]
        old.made = nil
        var s = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(old))
        s.keepItsSound()
        #expect(s.tracks[0].sound?.params["vary"] == 0 && s.tracks[1].sound?.params.isEmpty == true && s.made == 1)
        // What's added to it afterwards is new.
        s.tracks.append(Track(id: "c", name: "c", kind: .instrument, sound: Sound(preset: "Clean Electric")))
        s.keepItsSound()
        #expect(s.tracks[2].sound?.params.isEmpty == true)
        #expect(Library.preset("Clean Electric").shown(Sound(preset: "Clean Electric")).contains { $0.id == "vary" })
        #expect(!Library.preset("Grand Piano").shown(Sound(preset: "Grand Piano")).contains { $0.id == "vary" })
    }
}
