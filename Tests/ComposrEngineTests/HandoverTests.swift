import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Automation belongs to the section it was drawn in. Everywhere else the fader is right.
@Suite struct HandoverTests {
    @Test func automationEndsWithItsSection() {
        var s = Song(name: "t", tempo: 120, key: Key(0, .major))
        let r = Rhythm(name: "r", pattern: "x---------------")!
        s.rhythms = [r]
        s.tracks = [
            Track(id: "t", name: "t", kind: .instrument, sound: Sound(preset: "Pure Sub"), volume: -6),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        for (n, a) in [("a", [AutomationPoint(0, 0), AutomationPoint(4, 0.1)]), ("b", []), ("c", [AutomationPoint(0, 0)])] {
            var x = Section(id: n, name: n, bars: 1)
            x.parts["t"] = Part(
                lanes: [Lane(steps: [NoteStep([48])], rhythm: r.id, follow: .off)],
                automation: a.isEmpty ? [] : [AutomationLane(target: "volume", points: a)])
            s.sections.append(x)
        }
        s.arrangement = ["b", "a", "b", "c", "b"].map { SectionUse(section: $0) }
        let x = Exporter.render(s, store: AudioStore(), tail: 0)[0]
        let bar = 96000
        func peak(_ i: Int) -> Float { x[(i * bar + 20000)..<(i * bar + 90000)].map(abs).max()! }
        let open = peak(0)
        #expect(open > 0.02)
        #expect(peak(1) < open * 0.05, "automated bar")
        #expect(abs(peak(2) - open) < open * 0.1, "after automation the fader counts again: \(peak(2)) vs \(open)")
        #expect(peak(3) < open * 0.05)
        #expect(abs(peak(4) - open) < open * 0.1, "\(peak(4)) vs \(open)")
    }

    /// The song and the command to play it arrive while the audio thread is anywhere. Once in a while it had looked for the song just before, and nothing ever played.
    @Test func playIsNeverLost() {
        var s = Song(name: "t", tempo: 120)
        s.tracks = [Track(id: Song.masterID, name: "M", kind: .master)]
        let c = Compiler(store: AudioStore())
        var lost = 0
        for _ in 0..<12000 {
            let r = Renderer()
            let p = c.compile(s, CompileOptions())
            let stop = Flag()
            let runs = Flag()
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                var l = [Float](repeating: 0, count: 8)
                var q = l
                while !stop.on {
                    r.render(&l, &q, 8)
                    runs.on = true
                }
                done.signal()
            }
            while !runs.on { usleep(1) }
            r.publish(p)
            r.commands.push(Command(.play, 0))
            usleep(20)
            stop.on = true
            done.wait()
            var l = [Float](repeating: 0, count: 8)
            var q = l
            r.render(&l, &q, 8)
            r.render(&l, &q, 8)
            if !r.clock.playing { lost += 1 }
        }
        #expect(lost == 0, "\(lost) of 12000")
    }
    private final class Flag: @unchecked Sendable { nonisolated(unsafe) var on = false }
}
