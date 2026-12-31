import Foundation
import Testing

@testable import ComposrCore

/// What was found by reading the code for 5.20: things that were lost or moved along while something else was edited.
@Suite struct NightTests {
    /// Two recordings with words that light up in them.
    func voices() -> Song {
        var s = Song(name: "x", tempo: 120, key: Key(0, .major))
        s.tracked = true
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "M", kind: .master)]
        for (id, at) in [("verse", 0.0), ("hook", 24.0)] {
            let c = AudioClip(
                id: "c" + id, name: id, start: 0, length: 16, takes: [Take(id: "t" + id, name: "Take 1", file: "f" + id, offset: 0)],
                tempo: 120,
                stretch: .voice)
            var x = Section(id: "s" + id, name: id, bars: 4)
            x.track = "v"
            x.beats = 16
            x.parts["v"] = Part(clips: [c])
            s.sections.append(x)
            s.arrangement.append(SectionUse(id: id, section: x.id, at: at))
        }
        s.lyrics = "▸1.1 one\n▸3.1 two\n▸7.1 three"
        return s
    }
    func places(_ s: Song) -> [Double] { Lyrics.cues(s.lyrics ?? "", s.barLines).map(\.beat) }
    @Test func copyingAVoiceLeavesTheWordsWhereTheyAreSungFirst() {
        var s = voices()
        s.copy(["verse"], by: 48)
        #expect(places(s) == [0, 8, 24], "\(s.lyrics!)")
        s.repeated(["hook"], times: 2)
        #expect(places(s) == [0, 8, 24], "\(s.lyrics!)")
    }
    @Test func movingAPartTakesItsWordsAlong() {
        var s = voices()
        s.markers = [Marker(id: "a", name: "Verse", at: 0, length: 16), Marker(id: "b", name: "Hook", at: 24, length: 16)]
        s.move(part: "b", to: 0)
        #expect(places(s) == [16, 24, 0], "\(s.lyrics!)")
        s.move(part: "b", to: 40)
        #expect(places(s) == [0, 8, 24], "\(s.lyrics!)")
        // A place on a line of its own belongs to the words under it.
        s.lyrics = "▸1.1\none\n▸7.1\nthree"
        s.move(part: "b", to: 0)
        #expect(places(s) == [16, 0], "\(s.lyrics!)")
    }
    /// Steps at 0, 8, 16 and 24.
    var steps: AutomationLane {
        AutomationLane(
            target: "volume", points: [(0.0, 0.2), (8, 0.8), (16, 0.4), (24, 0.6)].map { AutomationPoint($0.0, $0.1, hold: true) })
    }
    @Test func stepsStayStepsWhenTimeIsCutOrMoved() {
        func at(_ l: AutomationLane, _ b: [Double]) -> [Double] { b.map { ((l.value(at: $0) ?? -1) * 1000).rounded() / 1000 } }
        // Taken out in the middle of one, and right at a step.
        var l = steps
        l.shift(from: 12, by: -4)
        #expect(at(l, [4, 7.9, 8.5, 11, 13]) == [0.2, 0.2, 0.8, 0.8, 0.4], "\(l.points)")
        l = steps
        l.shift(from: 8, by: -4)
        #expect(at(l, [2, 5, 11, 13]) == [0.2, 0.8, 0.8, 0.4], "\(l.points)")
        // Room made in the middle of one.
        l = steps
        l.shift(from: 12, by: 8)
        #expect(at(l, [9, 15, 21, 23, 25]) == [0.8, 0.8, 0.8, 0.8, 0.4], "\(l.points)")
        // Copied from the middle, and put into the middle of another one.
        let c = steps.slice(4, 20)!
        #expect(at(c, [0, 3, 5, 11, 13]) == [0.2, 0.2, 0.8, 0.8, 0.4], "\(c.points)")
        l = AutomationLane(target: "volume", points: [AutomationPoint(0, 1, hold: true), AutomationPoint(64, 0, hold: true)])
        l.replace(8, 24, with: c)
        #expect(at(l, [4, 9, 14, 23, 30, 60, 65]) == [1, 0.2, 0.8, 0.4, 1, 1, 0], "\(l.points)")
    }
    @Test func aBendStaysABendWhenTimeBeforeItGoes() {
        var l = AutomationLane(
            target: "volume", points: [AutomationPoint(0, 0), AutomationPoint(8, 0, curve: 0.8), AutomationPoint(16, 1)])
        let was = l.value(at: 12)!
        l.shift(from: 8, by: -4)
        #expect(abs(l.value(at: 8)! - was) < 1e-6, "\(l.points)")
    }
    @Test func aTempoThatGlidesGoesOnGliding() {
        var s = voices()
        s.tempoTrack = [TempoChange(beat: 0, bpm: 100, glide: true), TempoChange(beat: 32, bpm: 180)]
        let was = s.bpm(at: 24)
        s.deleteTime(8, 16)
        #expect(abs(s.bpm(at: 16) - was) < 0.5, "\(s.tempoTrack!)")
    }
    @Test func otherVersionsOfATrackKeepUpWithTheSong() throws {
        var s = Song(name: "x", tempo: 120, key: Key(0, .major))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        for at in [0.0, 16, 32] { _ = s.newRegion(on: "k", at: at, length: 16) }
        s.tracks[0].automation = [AutomationLane(target: "volume", points: [AutomationPoint(16, 0.2), AutomationPoint(32, 0.8)])]
        s.markers = [Marker(id: "a", name: "Verse", at: 0, length: 16), Marker(id: "b", name: "Hook", at: 16, length: 16)]
        s.addAlternative(to: "k", copy: true)
        s.delete(regions: s.regions(on: "k").map(\.use.id))
        let first = try #require(s.alternatives(of: "k").first?.id)
        func other(_ s: Song) -> (starts: [Double], curve: [Double]) {
            var t = s
            t.switchAlternative(of: "k", to: first)
            return (
                t.regions(on: "k").map(\.start), (t.track("k")?.automation?.first?.points.map(\.beat) ?? []).filter { $0 == $0.rounded() }
            )
        }
        #expect(other(s) == ([0, 16, 32], [16, 32]))
        var t = s
        t.insertTime(at: 0, 8)
        #expect(other(t) == ([8, 24, 40], [24, 40]))
        t = s
        t.deleteTime(0, 16)
        #expect(other(t).starts == [0, 16])
        t = s
        t.repeatTime(0, 16, tracks: t.everything, times: 1, moving: true)
        #expect(other(t).starts == [0, 16, 32, 48])
        t = s
        t.repeatTime(0, 16, tracks: t.everything, times: 1, moving: false)
        #expect(other(t).starts == [0, 16, 32], "only what plays was repeated")
        t = s
        t.move(part: "b", to: 0)
        #expect(other(t).starts == [0, 16, 32] && t.markers?.first?.name == "Hook")
        t = s
        t.setMeter(3, 4)
        #expect(other(t) == ([0, 12, 24], [12, 24]))
    }
    @Test func aReversedRecordingKeepsItsLoudSpotOnTheSameSound() {
        var c = voices().clip(in: "verse")!
        c.levels = [LevelEdit(from: 1, to: 2, gain: -9), LevelEdit(from: 6, to: 6.5, gain: 4)]
        let was = c
        c.reverse()
        #expect(c.levels?.map { [$0.from, $0.to, $0.gain] } == [[1.5, 2, 4], [6, 7, -9]], "\(c.levels ?? [])")
        c.reverse()
        #expect(c.levels == was.levels)
    }
    /// A fade that bends, cut in the middle: what's left bends on the way it did.
    @Test func aBendGoesOnAfterACut() {
        for curve in [-1, -0.6, 0.4, 1.0] {
            let l = AutomationLane(
                target: "volume", points: [AutomationPoint(4, 0.1, curve: curve), AutomationPoint(20, 0.9), AutomationPoint(30, 0.5)])
            func off(_ m: AutomationLane, _ at: (Double) -> Double, _ r: ClosedRange<Double>) -> Double {
                var q = m
                q.points.sort { $0.beat < $1.beat }
                return stride(from: r.lowerBound, through: r.upperBound, by: 0.05).map { abs(q.value(at: at($0))! - l.value(at: $0)!) }
                    .max()!
            }
            for cut in [5.0, 9, 12, 17, 19.9] {
                let s = l.slice(cut, 28)!
                #expect(off(s, { $0 - cut }, cut...27.9) < 0.012, "\(curve) from \(cut): \(off(s, { $0 - cut }, cut...27.9))")
                let t = l.slice(cut, cut + 0.08)!
                #expect(t.points.count >= 2 && off(t, { $0 - cut }, cut...cut + 0.05) < 0.012)
                var room = l
                room.shift(from: cut, by: 8)
                #expect(off(room, { $0 }, 0...cut - 0.01) < 0.012 && off(room, { $0 + 8 }, cut...32) < 0.012, "\(curve) at \(cut)")
                var gone = l
                gone.shift(from: cut, by: -3)
                #expect(off(gone, { $0 - 3 }, cut...32) < 0.012 && off(gone, { $0 }, 0...cut - 3.01) < 0.012)
            }
        }
    }
}
