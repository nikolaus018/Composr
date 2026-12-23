import Foundation
import Testing
import ComposrCore
@testable import ComposrEngine

/// Patterns go anywhere, on top of each other, for as long as they're drawn.
@Suite struct PlaylistTests {
    private func song() -> Song {
        var s = Song(name: "t", tempo: 120, key: Key(0, .major)); let r = Rhythm(id: "r", name: "r", pattern: "x...x...x...x...")!; s.rhythms = [r]
        s.tracks = [Track(id: "a", name: "a", kind: .drums, sound: Sound(preset: "909 Kit")), Track(id: "b", name: "b", kind: .drums, sound: Sound(preset: "909 Kit")), Track(id: Song.masterID, name: "M", kind: .master)]
        for t in ["a", "b"] { var x = Section(id: t, name: t, bars: 1); x.parts[t] = Part(lanes: [Lane(steps: [NoteStep([t == "a" ? 36 : 75])], rhythm: "r", articulation: Articulation(.ring), follow: .off)]); s.sections.append(x) }
        return s
    }
    private func starts(_ s: Song, _ t: String) -> [Double] { let p = Compiler(store: AudioStore()).compile(s, CompileOptions()), q = p.tracks.first { $0.key == trackKey(t) }!; return (0..<q.notes.count).map { Double(q.notes.p[$0].start) / 24000 } }
    @Test func patternsLayerRepeatAndCut() {
        var s = song(); s.arrangement = [SectionUse(section: "a", at: 4, row: 0, span: 10), SectionUse(section: "b", at: 6, row: 1)]
        #expect(starts(s, "a") == [4, 5, 6, 7, 8, 9, 10, 11, 12, 13]); #expect(starts(s, "b") == [6, 7, 8, 9]); #expect(s.totalBeats == 14)
        s.arrangement[1].muted = true; #expect(starts(s, "b").isEmpty)
        #expect(MIDIFile.data(s).count > 60)
    }
    @Test func olderSongsKeepTheirOrder() {
        var s = song(); s.arrangement = ["a", "b", "a"].map { SectionUse(section: $0) }; let was = (starts(s, "a"), starts(s, "b")); #expect(was.0 == [0, 1, 2, 3, 8, 9, 10, 11] && was.1 == [4, 5, 6, 7])
        s.pin(); #expect(s.arrangement.map(\.at) == [0, 4, 8]); #expect(starts(s, "a") == was.0 && starts(s, "b") == was.1)
    }
}
