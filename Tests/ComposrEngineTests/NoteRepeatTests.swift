import Foundation
import Testing

@testable import ComposrEngine

@Suite struct NoteRepeatTests {
    private final class Log: @unchecked Sendable {
        let lock = NSLock()
        var on: [UInt64] = [], off = 0
        func add(_ isOn: Bool, _ h: UInt64) { lock.withLock { if isOn { on.append(h) } else { off += 1 } } }
    }
    /// A song that plays at 120 bpm, and a key pressed a little late: it goes on exactly on the sixteenths, also around a loop.
    @Test func repeatsFallOnTheGrid() async throws {
        let zero = HostTime.now
        let l = Log()
        let r = NoteRepeat(
            moment: { h in
                let b = (HostTime.seconds(h) - HostTime.seconds(zero)) * 2
                return NoteRepeat.Moment(beat: b.truncatingRemainder(dividingBy: 1), playing: true, speed: 2, loop: 0...1)
            }, lag: { 0.01 }, play: { on, _, _, _, h in l.add(on, h) })
        let start = HostTime.host(HostTime.seconds(zero) + 0.01)
        r.press(1, track: "t", pitch: 40, velocity: 0.8, grid: 0.25, host: start)
        try await Task.sleep(for: .milliseconds(1100))
        let end = HostTime.now
        let h = try #require(r.release(1, host: end))
        // However long a busy Mac took to wake up again.
        let want = (HostTime.seconds(end) - HostTime.seconds(start)) / 0.125
        #expect(abs(Double(h.count) - want) < 2.5, "\(h.count) of \(want)")
        // Sent earlier by the way to the ear, so it's heard on the line.
        for x in h.dropFirst() {
            let heard = (HostTime.seconds(x.on) + 0.01 - HostTime.seconds(zero)) * 2
            #expect(abs(heard / 0.25 - (heard / 0.25).rounded()) < 0.02, "\(heard)")
            #expect([0, 0.25, 0.5, 0.75].contains { abs($0 - x.beat) < 1e-6 }, "\(x.beat)")
        }
        // Everything that began has ended, the last one by letting go.
        #expect(l.on.count == h.count - 1 && l.off >= h.count - 1)
        #expect(r.release(1, host: HostTime.now) == nil)
    }
    @Test func withoutTheSongItCountsFromThePress() async throws {
        let l = Log()
        let r = NoteRepeat(
            moment: { _ in NoteRepeat.Moment(beat: 0, playing: false, speed: 2) }, lag: { 0.01 }, play: { on, _, _, _, h in l.add(on, h) })
        let t = HostTime.now
        r.press(5, track: "t", pitch: 40, velocity: 0.8, grid: 0.5, host: t)
        try await Task.sleep(for: .milliseconds(900))
        let end = HostTime.now
        let h = try #require(r.release(5, host: end))
        #expect(abs(Double(h.count) - (HostTime.seconds(end) - HostTime.seconds(t)) / 0.25) < 1.5, "\(h.count)")
        for (i, x) in h.enumerated() { #expect(abs(HostTime.seconds(x.on) - HostTime.seconds(t) - Double(i) * 0.25) < 0.001) }
    }
    @Test func pressingEarlyIsntHeardTwice() {
        #expect(NoteRepeat.line(after: 0.97, 0.25) == 1.25)
        #expect(NoteRepeat.line(after: 1.03, 0.25) == 1.25)
    }
}
