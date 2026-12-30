import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

@Suite struct FinishingTests {
    /// Something like a voice: tones that come and go, with noise for the consonants.
    static func voice(_ secs: Double, _ seed: UInt64, hiss: Float = 0) -> [Float] {
        var g = SystemRandom(seed)
        return (0..<Int(secs * 48000)).map { i in
            let t = Double(i) / 48000
            let word = max(0, sin(t * 5)) > 0.25 ? 1.0 : 0
            let p = 2 * .pi * 196 * t
            let v = (1...30).reduce(0.0) { $0 + sin(p * Double($1)) / Double($1) } * 0.12 * word
            return Float(v) + g.next() * (0.006 * Float(word) + hiss)
        }
    }
    struct SystemRandom {
        var s: UInt64
        init(_ x: UInt64) { s = x | 1 }
        mutating func next() -> Float {
            s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(s >> 40) / Float(1 << 24) * 2 - 1
        }
    }
    /// Further away: quieter, and duller on top.
    static func far(_ x: [Float]) -> [Float] {
        var y: Float = 0
        return x.map {
            y += ($0 - y) * 0.2
            return y * 0.3
        }
    }
    static func song(_ files: [(String, [Float])]) -> (Song, AudioStore) {
        let st = AudioStore()
        var s = Song(name: "t", tempo: 120)
        s.tracked = true
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        for (i, f) in files.enumerated() {
            st.insert(f.0, [f.1])
            let secs = Double(f.1.count) / 48000
            _ = s.keep(
                onTrack: "v", take: AudioFile(id: f.0, name: f.0, seconds: secs, channels: 1), offset: 0, start: Double(i) * 32,
                beats: secs * 2,
                tempo: 120, gain: nil)
        }
        return (s, st)
    }
    @Test func takesFromElsewhereSoundAlike() throws {
        let a = Self.voice(12, 1)
        let (s, st) = Self.song([("near", a), ("far", Self.far(Self.voice(12, 2))), ("near2", Self.voice(12, 3))])
        let t = s.clips(of: "v").flatMap(\.takes)
        #expect(t.count == 3)
        func heard(_ s: Song) -> [(tone: [Double], loud: Double)] {
            s.clips(of: "v").map { c in
                let x = st.flatten(c)[0]
                return (VoiceTone.spectrum(x)!, Exporter.measure([x, x]).integrated)
            }
        }
        func apart(_ h: [(tone: [Double], loud: Double)]) -> (Double, Double) {
            (zip(h[0].tone, h[1].tone).map { abs($0 - $1) }.reduce(0, +) / 22, abs(h[0].loud - h[1].loud))
        }
        let was = apart(heard(s))
        #expect(was.0 > 3 && was.1 > 8, "\(was)")
        var m = s
        m.set(takes: TakeMatch.run(s.clips(of: "v"), store: st, like: t[0].id)!, on: "v")
        let now = apart(heard(m))
        #expect(now.0 < was.0 * 0.5 && now.1 < 0.6, "\(was) to \(now)")
        // The one the others follow keeps its colour, and a take alone has nothing to follow.
        #expect(m.clips(of: "v")[0].takes[0].tone == nil)
        #expect(TakeMatch.run([s.clips(of: "v")[0]], store: st) == nil)
        // And it can be taken back.
        _ = try Changes.apply([["op": "match_takes", "track": "Voice", "off": true]], to: &m, Focus())
        #expect(m.clips(of: "v").flatMap(\.takes).allSatisfy { $0.tone == nil })
    }
    @Test func masteringReachesItsLoudnessCleanly() {
        let s = Library.song(Starter.all[1]).toTracks()
        let st = AudioStore()
        for want in [-14.0, -9, -20] {
            let r = Mastering.run(s, store: st, loudness: want)!
            var m = s
            let i = m.tracks.firstIndex { $0.kind == .master }!
            m.tracks[i].effects = r.effects
            m.tracks[i].volume = r.volume
            let x = Exporter.render(m, store: st, tail: 2)
            let l = Exporter.measure(x).integrated
            #expect(abs(l - want) < 0.6 && abs(l - r.after.integrated) < 0.5, "\(want): \(l), said \(r.after.integrated)")
            #expect(20 * log10(x.map(LoudnessMeter.truePeak).max()!) < -0.8, "\(want)")
            #expect(
                r.effects.map(\.type).last == "limiter"
                    && r.effects.first { $0.type == "match" }?.params.values.allSatisfy { abs($0) <= 3 } != false)
        }
        var empty = s
        empty.arrangement = []
        #expect(Mastering.run(empty, store: st, loudness: -14) == nil)
    }
    @Test func theCheckFindsWhatsWrong() {
        let clean = Self.song([("a", Self.voice(12, 1))])
        let fine = ReleaseCheck.run(clean.0, store: clean.1)
        #expect(
            fine.contains { $0.mark == .good && $0.title.contains("recorded cleanly") } && !fine.contains { $0.mark == .bad },
            "\(ReleaseCheck.text(fine))")
        var hot = Self.voice(12, 1)
        for i in hot.indices { hot[i] = min(0.999, max(-0.999, hot[i] * 6)) }
        let loud = Self.song([("a", hot)])
        let t = ReleaseCheck.text(ReleaseCheck.run(loud.0, store: loud.1))
        #expect(t.contains("distorted") && t.contains("PROBLEM: Peaks reach"), "\(t)")
        let noisy = Self.song([("a", Self.voice(12, 1, hiss: 0.01))])
        #expect(ReleaseCheck.text(ReleaseCheck.run(noisy.0, store: noisy.1)).contains("noise between the words"))
        var solo = clean.0
        solo.tracks[0].solo = true
        #expect(ReleaseCheck.run(solo, store: clean.1).first?.title == "Voice is soloed")
        solo.arrangement = []
        #expect(ReleaseCheck.run(solo, store: clean.1).first?.title == "The song is silent")
    }
    /// A take nobody hears any more was called noisy for ever, whatever was done to the others.
    @Test func theReleaseCheckLeavesOutWhatIsntHeard() throws {
        var (s, st) = Self.song([("a", Self.voice(6, 1, hiss: 0.05)), ("b", Self.voice(6, 2, hiss: 0.05))])
        func hiss() -> String { ReleaseCheck.run(s, store: st).first { $0.title.contains("noise between") }?.detail ?? "" }
        #expect(hiss().components(separatedBy: "Take").count == 3, "\(hiss())")
        // One region goes and leaves its pattern behind, the other gets noise reduction.
        let gone = s.regions(on: "v")[0]
        s.arrangement.removeAll { $0.id == gone.use.id }
        #expect(s.section(gone.use.section) != nil && s.clips(of: "v").count == 2 && s.heardClips(of: "v").count == 1)
        let k = s.sectionIndex(s.regions(on: "v")[0].use.section)!
        s.sections[k].parts["v"]!.clips[0].denoise = 0.5
        #expect(hiss().isEmpty, "\(hiss())")
        // Muted regions aren't heard either.
        s.sections[k].parts["v"]!.clips[0].denoise = nil
        #expect(!hiss().isEmpty)
        s.arrangement[0].muted = true
        #expect(s.heardClips(of: "v").isEmpty)
    }
    /// With one recording, "all" is that one, also for what has a place in it.
    @Test func allMeansTheOnlyRecording() throws {
        var (s, st) = Self.song([("a", Self.voice(8, 1))])
        let op = JSON.object(["op": "recording", "track": "Voice", "bar": "all", "level_at": [["from": "2:1", "to": "2:2", "level": -6]]])
        try Changes.apply([op], to: &s, Focus(track: "v"), store: st)
        #expect(s.clips(of: "v")[0].levels?.count == 1)
        var (two, st2) = Self.song([("a", Self.voice(6, 1)), ("b", Self.voice(6, 2))])
        #expect(throws: AssistError.self) { try Changes.apply([op], to: &two, Focus(track: "v"), store: st2) }
    }
    /// Copies of a voice don't listen to the microphone as well, but a new voice like it does.
    @Test func onlyOneOfThemListens() throws {
        var (s, st) = Self.song([("a", Self.voice(6, 1))])
        s.tracks[0].monitor = true
        try Changes.apply(
            [
                .object(["op": "duplicate_track", "track": "Voice", "name": "Double"]),
                .object(["op": "add_track", "name": "New", "like": "Voice"]),
            ],
            to: &s, Focus(track: "v"), store: st)
        #expect(s.tracks.first { $0.name == "Double" }?.monitor == false)
        #expect(s.tracks.first { $0.name == "New" }?.monitor == true && s.tracks[0].monitor)
    }
    /// Asked for in the hooks, harmonies sound there and nowhere else, also in a copied hook and after the intro was cut. They're panned out, so they're what's heard at the sides.
    @Test func harmoniesAreHeardWhereTheyWereAskedFor() throws {
        var ph = 0.0
        let x = (0..<Int(engineRate * 16)).map { i -> Float in
            ph += 196 / engineRate
            let v = (1...8).reduce(0.0) { $0 + sin(2 * .pi * ph * Double($1)) / Double($1) }
            return Float(v * 0.2)
        }
        let st = AudioStore()
        st.insert("f", [x])
        var s = Song(name: "h", tempo: 120, key: Key(7, .minor))
        s.tracked = true
        s.tracks = [Track(id: "v", name: "Vocals", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        s.keep(
            onTrack: "v", take: AudioFile(id: "f", name: "f", seconds: 16, channels: 1), offset: 0, start: 32, beats: 32, tempo: 120,
            gain: nil)
        func run(_ o: [JSON]) throws { try Changes.apply(o, to: &s, Focus(), store: st) }
        /// Which bars have something at the sides.
        func wide() -> [Int] {
            let y = Exporter.render(s, store: st, tail: 0)
            let bar = Int(engineRate * 2)
            return (0..<y[0].count / bar).filter { b in
                // Away from the edges, where fades overlap.
                let r = b * bar + bar / 4..<(b + 1) * bar - bar / 4
                return r.reduce(0.0) { $0 + pow(Double(y[0][$1] - y[1][$1]), 2) } / Double(r.count) > 1e-5
            }.map { $0 + 1 }
        }
        #expect(wide().isEmpty)
        try run([
            [
                "op": "recording", "track": "Vocals", "bar": 9, "harmonies": [["steps": 2, "pan": 100, "level": 0]],
                "harmonies_bars": "11-14",
            ]
        ])
        #expect(wide() == [11, 12, 13, 14], "\(wide())")
        try run([["op": "region", "track": "Vocals", "bar": 9, "copy": true, "to_bar": 25]])
        #expect(wide() == [11, 12, 13, 14, 27, 28, 29, 30], "\(wide())")
        s.deleteTime(0, 16)
        #expect(wide() == [7, 8, 9, 10, 23, 24, 25, 26], "\(wide())")
        // The copy alone, somewhere else: that's the case that stayed silent.
        try run([["op": "recording", "track": "Vocals", "bar": 21, "harmonies_bars": "21-22"]])
        #expect(wide() == [7, 8, 9, 10, 21, 22], "\(wide())")
    }
}
