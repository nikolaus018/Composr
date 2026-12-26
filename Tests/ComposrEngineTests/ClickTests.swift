import Foundation
import Testing
import ComposrCore
@testable import ComposrEngine

/// A sudden step in the sound is heard as a click. None may come from changing something while it plays.
@Suite struct ClickTests {
    static func song(_ change: (inout AudioClip) -> Void = { _ in }) -> (Song, AudioStore) {
        let st = AudioStore(); st.insert("low", [(0..<480_000).map { Float(sin(Double($0) * 2 * .pi * 200 / 48000)) * 0.2 }]); st.insert("other", [(0..<480_000).map { Float(sin(Double($0) * 2 * .pi * 170 / 48000 + 1)) * 0.2 }])
        var s = Song(name: "s", tempo: 120); s.tracks = [Track(id: "v", name: "v", kind: .audio), Track(id: Song.masterID, name: "M", kind: .master)]
        var c = AudioClip(id: "c", name: "c", start: 0, length: 16, takes: [Take(id: "1", name: "1", file: "low", offset: 0)], tempo: 120); c.fadeIn = 0; change(&c)
        var x = Section(id: "a", name: "a", bars: 4); x.parts["v"] = Part(clips: [c]); s.sections = [x]; s.arrangement = [SectionUse(section: "a", at: 0, row: 0)]; return (s, st)
    }
    /// Plays the first song, swaps in the second in the middle of the sound, and says how big the biggest step was there and elsewhere.
    static func step(from a: Song, to b: Song, _ st: AudioStore) -> (there: Float, elsewhere: Float) {
        let k = Compiler(store: st), r = Renderer(); r.publish(k.compile(a, CompileOptions(wait: true))); r.commands.push(Command(.play, 0)); var l = [Float](repeating: 0, count: 96_000), q = l; let at = 48_037
        l.withUnsafeMutableBufferPointer { x in q.withUnsafeMutableBufferPointer { y in r.render(x.baseAddress!, y.baseAddress!, at); r.publish(k.compile(b, CompileOptions(wait: true))); r.render(x.baseAddress! + at, y.baseAddress! + at, 96_000 - at) } }
        func most(_ i: Range<Int>) -> Float { i.reduce(Float(0)) { max($0, abs(l[$1] - l[$1 - 1])) } }; return (most(at - 4..<at + 200), most(30_000..<40_000))
    }
    @Test func changingARecordingWhileItPlaysDoesntClick() {
        let (a, st) = Self.song()
        for (what, change) in [("louder", { $0.gain = 12 }), ("quieter", { $0.gain = -20 }), ("another take", { $0.takes = [Take(id: "2", name: "2", file: "other", offset: 0.3)]; $0.comp = [CompSpan(start: 0, take: "2")] }), ("moved", { $0.start = 0.11 }), ("gone", { $0.start = 8 }), ("deleted", { $0.takes = []; $0.comp = [] })] as [(String, (inout AudioClip) -> Void)] {
            let r = Self.step(from: a, to: Self.song(change).0, st); print("click \(what): step \(r.there), otherwise \(r.elsewhere)"); #expect(r.there < 0.03, "\(what): a step of \(r.there)")
        }
        // And what hasn't changed goes on untouched, to the last bit.
        let same = Self.step(from: a, to: a, st); #expect(abs(same.there - same.elsewhere) < 1e-4)
    }
    @Test func switchingEffectsWhilePlayingDoesntClick() {
        let (plain, st) = Self.song(); func with(_ e: [EffectSlot], master: Bool = false) -> Song { var s = plain; s.tracks[master ? 1 : 0].effects = e; return s }
        let eq = EffectSlot(id: "e", "eq", ["lowG": 12, "lowF": 250]), drive = EffectSlot(id: "d", "drive", ["drive": 0.7]), rev = EffectSlot(id: "r", "reverb", ["mix": 0.5]), lim = EffectSlot(id: "l", "limiter", ["gain": 6]), comp = EffectSlot(id: "c", "comp", ["threshold": -30, "ratio": 6, "makeup": 9])
        func off(_ e: EffectSlot) -> EffectSlot { var x = e; x.bypass = true; return x }
        for (what, a, b) in [("eq on", with([]), with([eq])), ("eq off", with([eq]), with([off(eq)])), ("drive off", with([drive]), with([])), ("reverb on", with([]), with([rev])), ("comp off", with([comp]), with([off(comp)])), ("limiter on the master", with([], master: true), with([lim], master: true)), ("limiter off the master", with([lim], master: true), with([], master: true)), ("order", with([drive, eq]), with([eq, drive]))] {
            let r = Self.step(from: a, to: b, st); print("click \(what): step \(r.there), otherwise \(r.elsewhere)"); #expect(r.there < max(0.03, r.elsewhere * 4), "\(what): a step of \(r.there)")
        }
    }
    @Test func theTurnOfALoopDoesntClick() {
        let (s, st) = Self.song(), r = Renderer(); r.publish(Compiler(store: st).compile(s, CompileOptions(loop: 0...3.37, wait: true))); r.commands.push(Command(.play, 0)); var l = [Float](repeating: 0, count: 240_000), q = l
        l.withUnsafeMutableBufferPointer { x in q.withUnsafeMutableBufferPointer { y in r.render(x.baseAddress!, y.baseAddress!, 240_000) } }; let most = l.indices.dropFirst(100).reduce(Float(0)) { max($0, abs(l[$1] - l[$1 - 1])) }; print("click loop: \(most)"); #expect(most < 0.02)
    }
}
