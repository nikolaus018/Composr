import Foundation
import Testing
@testable import ComposrCore

/// What you place is what you hear: a feel may tighten playing, never undo a decision.
@Suite struct PlacementTests {
    let cx = SectionContext(chords: [], length: 4, bar: 4, tempo: 100, key: Key(0, .major))
    let straight = FeelLibrary.all.first { $0.id == "straight" }!

    @Test func fineAndTripletStepsStayWhereTheyAre() {
        for (grid, cells) in [(0.125, "xx..............x..............."), (1.0 / 3, "xxxx.x.x.xxx")] {
            let r = Rhythm(name: "r", pattern: cells, grid: grid)!
            let p = Part(lanes: [Lane(steps: [NoteStep([36])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)], feel: straight.id)
            let out = Resolver.resolve(p, in: cx, rhythms: [r], feels: [straight]).map(\.start)
            #expect(zip(out, r.hits.map(\.time)).allSatisfy { abs($0 - $1) < 0.001 }, "grid \(grid): \(out)")
        }
    }
    @Test func aNotePlacedOffTheGridStaysThere() {
        let lane = Lane(id: "l", rhythm: "", follow: .off)
        let at = [0.0, 0.125, 1.0 / 3, 1.61, 2.9]
        let (l, r) = NoteEdit.write(at.map { GridNote(lane: "l", time: $0, pitch: 60, length: 0.1, exact: true) }, to: lane, in: cx, grid: 0.25)
        let out = Resolver.resolve(Part(lanes: [l], feel: straight.id), in: cx, rhythms: [r], feels: [straight]).map(\.start)
        #expect(zip(out, at).allSatisfy { abs($0 - $1) < 0.001 }, "\(out)")
        // Reading them back keeps the decision.
        #expect(NoteEdit.notes(Part(lanes: [l], feel: straight.id), in: cx, rhythms: [r]).allSatisfy { $0.exact })
    }
    @Test func playedNotesStillTighten() {
        let lane = Lane(id: "l", rhythm: "", follow: .off)
        let (l, r) = NoteEdit.write([0.04, 0.97, 2.06].map { GridNote(lane: "l", time: $0, pitch: 60, held: 0.4) }, to: lane, in: cx, grid: 0.25)
        let out = Resolver.resolve(Part(lanes: [l], feel: straight.id), in: cx, rhythms: [r], feels: [straight]).map(\.start)
        #expect(zip(out, [0.0, 1, 2]).allSatisfy { abs($0 - $1) < 0.001 }, "\(out)")
    }
    @Test func keysAreNamedTheWayPlayersSayThem() { #expect(Key(3, .minor).name == "Eb minor"); #expect(Key(6, .major).name == "F# major"); #expect(Key(6, .minor).name == "F# minor") }
    @Test func olderSongsStillOpen() throws {
        let h = try JSONDecoder().decode(Hit.self, from: Data(#"{"time":1,"velocity":0.8,"chance":1,"roll":1}"#.utf8))
        #expect(h.time == 1 && h.exact == nil)
    }
}
