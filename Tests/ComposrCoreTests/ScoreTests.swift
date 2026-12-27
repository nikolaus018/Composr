import Foundation
import Testing

@testable import ComposrCore

@Suite struct ScoreTests {
    static func song(
        _ steps: String, _ pitches: [Int] = [60], key: Key = Key(0, .major), grid: Double = 0.25, bars: Int = 1,
        _ a: Articulation = Articulation(.legato)
    )
        -> Song
    {
        var s = Song(name: "t", tempo: 120, key: key)
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        s.tracked = true
        let r = Rhythm(name: "r", pattern: steps, grid: grid)!
        s.rhythms = [r]
        var x = Section(name: "a", bars: bars)
        x.track = "k"
        x.parts["k"] = Part(
            lanes: [Lane(steps: pitches.map { NoteStep([$0]) }, rhythm: r.id, articulation: a, follow: .off)], feel: "straight")
        s.sections = [x]
        s.arrangement = [SectionUse(section: x.id, at: 0)]
        return s
    }
    /// "4" is a quarter, "8." a dotted eighth, "r2" a half rest, "~" goes on into the next, "3" after a slash a triplet.
    static func text(_ s: Score, _ staff: Int = 0) -> [String] {
        s.bars.map { b in
            b.staves[staff].map { e in
                (e.isRest ? "r" : "") + ["1", "2", "4", "8", "16", "32"][e.value] + String(repeating: ".", count: e.dots)
                    + (e.triplet ? "/3" : "")
                    + (e.heads.first?.tied == true ? "~" : "")
            }.joined(separator: " ")
        }
    }
    /// Whatever is written fills the bar exactly.
    static func full(_ s: Score) -> Bool {
        s.bars.allSatisfy { b in b.staves.allSatisfy { $0.isEmpty || abs($0.reduce(0) { $0 + $1.long } - b.length) < 0.02 } }
    }
    @Test func rhythmsAreWrittenAsPeopleReadThem() throws {
        for (steps, want) in [
            ("x...x...x...x...", "4 4 4 4"), ("x.......x.......", "2 2"), ("x...............", "1"), ("x.x.x.x.x...x...", "8 8 8 8 4 4"),
            ("x..x..x.x...x...", "8. 16~ 8 8 4 4"), ("x.x...x.x...x...", "8 4 8 4 4"), ("..x.x...x...x...", "r8 8 4 4 4"),
            ("........x.......", "r2 2"), ("xxxxx...x.......", "16 16 16 16 4 2"),
        ] {
            let s = try #require(Self.song(steps).score(of: "k"))
            #expect(Self.text(s) == [want], "\(steps): \(Self.text(s))")
            #expect(Self.full(s), "\(steps)")
        }
        let t = try #require(Self.song("xxxxxx......", grid: 1.0 / 3).score(of: "k"))
        #expect(Self.text(t)[0].hasPrefix("8/3 8/3 8/3 8/3 8/3 8/3"), "\(Self.text(t))")
        #expect(Self.full(t))
    }
    @Test func notesGoOnOverTheBarLine() throws {
        // On the last beat of the first bar, held into the second.
        let s = try #require(Self.song("............x...................", bars: 2).score(of: "k"))
        #expect(Self.text(s) == ["r2 r4 4~", "1"], "\(Self.text(s))")
    }
    @Test func theKeySpellsTheNotes() throws {
        #expect(Score.fifths(Key(7, .major)) == 1 && Score.fifths(Key(3, .major)) == -3 && Score.fifths(Key(0, .minor)) == -3)
        // C minor: E flat is in the key, B natural isn't.
        let s = try #require(Self.song("x...x...x...x...", [63, 71, 71, 70], key: Key(0, .minor)).score(of: "k"))
        let h = s.bars[0].staves[0].compactMap(\.heads.first)
        #expect(h.map(\.sign) == [nil, 0, nil, -1], "\(h.map(\.sign))")
        #expect(h.map { $0.step % 7 } == [2, 6, 6, 6])
        // In E major the same black key is D sharp.
        #expect(Score.spell(63, Key(4, .major)).step % 7 == 1 && Score.spell(61, Key(5, .major)).alter == -1)
        for p in 21...108 {
            for t in 0..<12 {
                let w = Score.spell(p, Key(t, t % 2 == 0 ? .major : .minor))
                #expect(w.step / 7 * 12 + Score.letters[w.step % 7] + w.alter == p, "\(p) in \(t)")
            }
        }
    }
    @Test func bothHandsGetAStaffAndSixEighthsBeamByThrees() throws {
        let s = try #require(Self.song("x...x...x...x...", [40, 76]).score(of: "k"))
        #expect(s.clefs == [.treble, .bass] && s.bars[0].staves.count == 2 && Self.full(s))
        var t = Self.song("x.x.x.x.x.x.")
        t.setMeter(6, 8)
        t.sections[0].bars = 1
        let six = try #require(t.score(of: "k"))
        #expect(six.bars[0].group == 1.5 && six.bars[0].meter?.top == 6 && Self.text(six) == ["8 8 8 8 8 8"], "\(Self.text(six))")
    }
}
