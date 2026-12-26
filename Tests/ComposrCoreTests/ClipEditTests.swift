import Testing

@testable import ComposrCore

@Suite struct ClipEditTests {
    private func clip() -> AudioClip {
        var c = AudioClip(
            name: "v", start: 4, length: 8,
            takes: [Take(id: "a", name: "1", file: "f", offset: 1), Take(id: "b", name: "2", file: "f", offset: 5)], tempo: 120)
        c.comp = [CompSpan(start: 0, take: "a"), CompSpan(start: 3, take: "b")]
        c.tuning.edits = [PitchEdit(time: 2, pitch: 60)]
        return c
    }
    /// The second of the file heard at a beat of the section.
    private func heard(_ c: AudioClip, _ beat: Double) -> Double? {
        let b = beat - c.start
        guard b >= 0, b < c.length, let r = c.compRegions.last(where: { $0.start <= b }) else { return nil }
        return r.take.offset + b * 60 / c.tempo
    }
    @Test func trimmingTheStartLeavesTheSoundInPlace() {
        let a = clip()
        var b = a
        b.trimStart(by: 1)
        #expect(b.start == 5 && b.length == 7)
        for x in stride(from: 5.0, to: 11.9, by: 0.5) { #expect(abs(heard(a, x)! - heard(b, x)!) < 1e-9) }
        #expect(abs(b.tuning.edits[0].time - 1.5) < 1e-9)
    }
    @Test func trimmingPastAJoinDropsIt() {
        var c = clip()
        c.trimStart(by: 4)
        #expect(c.comp.count == 1 && c.comp[0].take == "b" && c.comp[0].start == 0)
    }
    @Test func theStartCanBePulledBackOnlyAsFarAsTheRecording() {
        var c = clip()
        c.trimStart(by: -10)
        #expect(abs(c.start - 2) < 1e-9 && abs(c.length - 10) < 1e-9 && abs(c.takes[0].offset) < 1e-9)
    }
    @Test func theEndStopsAtTheRecordingsEnd() {
        var c = clip()
        c.trimEnd(to: 100, seconds: ["f": 7])
        #expect(abs(c.length - 12) < 1e-9)
    }
    @Test func cuttingKeepsBothSidesInPlace() {
        let a = clip()
        let p = a.cutting(2, 5)
        #expect(p.count == 2 && p[0].id != p[1].id)
        for x in [4.5, 5.9] { #expect(abs(heard(a, x)! - heard(p[0], x)!) < 1e-9) }
        for x in [9.2, 11.5] { #expect(abs(heard(a, x)! - heard(p[1], x)!) < 1e-9) }
        #expect(heard(p[0], 7) == nil && heard(p[1], 7) == nil)
        #expect(a.cutting(0, 5).count == 1 && a.cutting(0, 8).isEmpty)
    }
    @Test func joinsStayBetweenTheirNeighbours() {
        var c = clip()
        c.moveJoin(1, to: 5)
        #expect(c.comp[1].start == 5)
        c.moveJoin(1, to: 99)
        #expect(c.comp[1].start < 8)
        c.moveJoin(1, to: -3)
        #expect(c.comp[1].start > 0)
    }
    @Test func removingATakeLeavesAWholeClip() {
        var c = clip()
        c.removeTake("a")
        #expect(c.takes.count == 1 && c.comp.count == 1 && c.comp[0].start == 0)
        c.removeTake("b")
        #expect(c.takes.count == 1)
    }
    @Test func drawnCurvesKeepTheirShape() {
        let p: [AutomationPoint] = (0...200).map { i in
            let x = Double(i)
            let v: Double = i < 100 ? x / 100 : 1 - (x - 100) / 200
            return AutomationPoint(x / 25, v)
        }
        let q = p.simplified()
        #expect(q.count <= 5)
        let a = AutomationLane(target: "v", points: p)
        let b = AutomationLane(target: "v", points: q)
        for x in stride(from: 0.0, to: 8, by: 0.1) { #expect(abs(a.value(at: x)! - b.value(at: x)!) < 0.03) }
    }
}
