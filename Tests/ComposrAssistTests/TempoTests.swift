import ComposrAssist
import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrReference

@Suite struct TempoTests {
    @Test func countsThroughGapsAndSloppyHands() {
        // 87 bpm from 0.4 seconds on, a few beats missing, each up to 12 ms off.
        var g = FinishingTests.SystemRandom(5)
        let per = 60 / 87.0
        let b = (0..<60).filter { ![7, 8, 21, 40].contains($0) }.map { 0.4 + Double($0) * per + Double(g.next()) * 0.012 }
        let f = TempoFinder.count(b)
        #expect(f?.tempo == 87 && abs((f?.first ?? 0) - 0.4) < 0.01 && (f?.stray ?? 99) < 12, "\(String(describing: f))")
        // Half as fast is counted double, and what has no beat has no tempo.
        #expect(TempoFinder.count((0..<30).map { Double($0) * 60 / 45 })?.tempo == 90)
        #expect(TempoFinder.count((0..<40).map { Double($0) * 0.5 + Double(g.next()) * 0.24 }) == nil)
        #expect(TempoFinder.count([1, 2, 3]) == nil)
    }
}

/// A sample out of a song at another tempo: its speed, and its bars on the bars of the song.
@Suite struct LineUpTests {
    @Test func barsAreCountedAndHalvesFit() {
        // 123 bpm with a bar line on the third beat heard.
        let b = (0..<64).map { 0.3 + Double($0) * 60 / 123 }
        let f = TempoFinder.count(b, bars: stride(from: 2, to: 64, by: 4).map { b[$0] })!
        #expect(f.tempo == 123 && abs((f.bar ?? 0) - b[2]) < 0.001 && abs(f.bars - 240.0 / 123) < 0.001)
        // Bars that begin anywhere say nothing.
        #expect(TempoFinder.count(b, bars: [0, 3, 5, 10, 12, 17].map { b[$0] })?.bar == nil)
        let half = TempoFinder.Found(tempo: 66, first: 0, stray: 0)
        #expect(
            half.near(130).tempo == 132 && half.near(70).tempo == 66
                && TempoFinder.Found(tempo: 150, first: 0, stray: 0).near(76).tempo == 75)
    }
    private func song(tempo: Double, split: ID? = nil) -> Song {
        var s = Song(name: "s", tempo: tempo, key: Key(0, .minor))
        s.tracked = true
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "Master", kind: .master)]
        s.files = [
            AudioFile(id: "voice", name: "Voice", seconds: 60, channels: 1, split: split),
            AudioFile(id: "drums", name: "Drums", seconds: 60, channels: 1, split: split),
            AudioFile(id: "x", name: "x", seconds: 61, channels: 1),
        ]
        return s
    }
    @Test func partsOfOneRecordingKnowEachOther() {
        #expect(song(tempo: 120, split: "a").splitTogether(with: "voice") == ["voice", "drums"])
        #expect(song(tempo: 120).splitTogether(with: "voice") == ["voice", "drums"], "older songs only have the length to go by")
        #expect(song(tempo: 120).splitTogether(with: "x") == ["x"])
    }
    @Test func theSampleLandsOnTheBars() throws {
        // Sung at 100 bpm in its own song, whose bars begin at 0.6 s; cut out from 9 s on, which is 2 beats after a line of its own.
        var s = song(tempo: 125, split: "a")
        let c = AudioClip(
            name: "Voice", start: 0, length: 20, takes: [Take(name: "Voice", file: "voice", offset: 9)], tempo: 125, stretch: .voice)
        let u = s.newRecording(c, on: "v", at: 16.3, name: "Voice")
        let f = TempoFinder.Found(tempo: 100, first: 0, stray: 0, bar: 0.6, bars: 2.4)
        let p = f.place(9, bars: true)
        #expect(abs(p.every - 4) < 1e-9 && abs(p.at.truncatingRemainder(dividingBy: 4) - 2) < 1e-9)
        let said = try Changes.apply(
            [
                .object([
                    "op": "recording", "track": "Voice", "bar": 5, "tempo": 100,
                    "line_up": ["at": .number(p.at), "every": .number(p.every)],
                ])
            ],
            to: &s, Focus())[0]
        let r = s.region(u)!
        #expect(abs(r.start - 18) < 1e-6, "two beats after a bar line, the nearest: \(r.start) \(said)")
        #expect(abs(r.length - 16) < 1e-6 && abs(s.clip(in: u)!.length - 16) < 1e-6, "9.6 seconds are 16 beats at 100: \(r.length)")
        // The other way it gets longer, and nothing of it is cut off.
        _ = try Changes.apply([.object(["op": "recording", "track": "Voice", "bar": 5, "tempo": 150])], to: &s, Focus())
        #expect(abs(s.region(u)!.length - 24) < 1e-6)
        #expect(throws: AssistError.self) {
            try Changes.apply([.object(["op": "recording", "track": "Voice", "bar": 5, "line_up": "bar"])], to: &s, Focus())
        }
        // At the front of the song there's only one way to go.
        s.arrangement[0].at = 0.1
        #expect(s.lineUp(u, at: 3, every: 4) == 2.9 || abs(s.region(u)!.start - 3) < 1e-6)
    }
    /// What Claude is told must not hold it back from what people do with their own songs.
    @Test func composrForbidsNoSamples() {
        #expect(!Tools.how.contains("someone else's song") && Tools.how.contains("Composr has no rules about that"))
    }
}
