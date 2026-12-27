import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// One track by itself is worked out without the others, and still sounds and lies exactly as it does among them.
struct AloneTests {
    @Test func aTrackAloneIsWhatItIsInTheSong() {
        var s = Library.song(Starter.all.first { $0.name == "Trap" } ?? Starter.all[1]).toTracks()
        let parts = s.tracks.filter { $0.kind != .bus && $0.kind != .master }
        // One of them ducks to another, and one looks ahead, so the rest has to wait for it.
        let a = parts[0].id
        let b = parts[1].id
        s.tracks[s.trackIndex(b)!].effects.append(EffectSlot("comp", ["threshold": -40, "ratio": 10], sidechain: a))
        s.tracks[s.trackIndex(parts[2].id)!].effects.append(EffectSlot("limiter", [:]))
        s.tracks[s.trackIndex(Song.masterID)!].effects = []
        let st = AudioStore()
        for t in parts {
            // The slow way: everything plays, and the others are turned down after their effects heard each other.
            var q = s
            for i in q.tracks.indices where q.tracks[i].id != t.id && q.tracks[i].kind != .bus && q.tracks[i].kind != .master {
                q.tracks[i].output = nil
                q.tracks[i].sends = [:]
                q.tracks[i].automation = nil
                q.tracks[i].volume = -200
            }
            q.tracks[q.trackIndex(Song.masterID)!].volume = 0
            let x = Exporter.render(s, store: st, stem: t.id, tail: 1)
            let y = Exporter.render(q, store: st, tail: 1)
            let n = min(x[0].count, y[0].count)
            var off: Float = 0
            var top: Float = 0
            for i in 0..<n {
                off = max(off, abs(x[0][i] - y[0][i]))
                top = max(top, abs(y[0][i]))
            }
            #expect(top > 0.001 && off < top * 0.02, "\(t.name): \(off) of \(top)")
        }
    }
    /// While somebody plays along, a voice transformer on another track mustn't hold everything back.
    @Test func nothingComesLateWhileRecording() {
        var s = Library.song(Starter.all[1]).toTracks()
        s.tracks[0].effects.append(EffectSlot("shifter", [:]))
        let c = Compiler(store: AudioStore())
        let was = c.compile(s, CompileOptions()).latency
        var o = CompileOptions()
        o.direct = true
        let now = c.compile(s, o).latency
        #expect(was > 1500 && now < 300, "\(was) \(now)")
        #expect(c.compile(s, CompileOptions()).latency == was)
    }
    /// Played at another speed, everything goes along, and the song itself stays as it is.
    @Test func everythingGoesAlongWithTheSpeed() {
        let (s, st, _) = CorrectionTests.sung()
        let slow = CorrectionTests.heard(s.played(at: 0.8), st)
        let was = CorrectionTests.heard(s, st)
        #expect(
            slow.count == was.count
                && zip(slow, was).allSatisfy { abs($0.start - $1.start / 0.8) < 0.06 && abs($0.pitch - $1.pitch) < 0.2 }, "\(slow)")
        #expect(s.played(at: 1) == s)
    }
    @Test func monoIsOnlyForListening() {
        let r = Renderer()
        let s = Library.song(Starter.all[1]).toTracks()
        r.publish(Compiler(store: AudioStore()).compile(s, CompileOptions(wait: true)))
        r.monoCheck.store(true, ordering: .relaxed)
        r.commands.push(Command(.play, 0))
        var l = [Float](repeating: 0, count: 96000)
        var q = l
        l.withUnsafeMutableBufferPointer { a in
            q.withUnsafeMutableBufferPointer { b in
                for k in stride(from: 0, to: 96000 - 512, by: 512) { r.render(a.baseAddress! + k, b.baseAddress! + k, 512) }
            }
        }
        #expect(l.map(abs).max()! > 0.01 && zip(l.dropFirst(512), q.dropFirst(512)).allSatisfy { abs($0 - $1) < 1e-5 })
    }
}
