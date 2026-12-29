import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist

@Suite struct NightAssistTests {
    @Test func whatARegionIsPulledOverGivesWay() throws {
        var s = Song(name: "x", tempo: 120, key: Key(0, .minor))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")), Track(id: Song.masterID, name: "M", kind: .master),
        ]
        let a = s.newRegion(on: "k", at: 0, length: 8)!
        let b = s.newRegion(on: "k", at: 8, length: 8)!
        let c = s.newRegion(on: "k", at: 16, length: 8)!
        let st = AudioStore()
        func ends(_ s: Song) -> [[Double]] { s.regions(on: "k").map { [$0.start, $0.end] } }
        var t = s
        _ = try Changes.apply([["op": "region", "track": "Keys", "bar": 1, "loop_to": 4]], to: &t, Focus(), store: st)
        #expect(ends(t) == [[0, 12], [12, 16], [16, 24]])
        t = s
        _ = try Changes.apply([["op": "region", "track": "Keys", "bar": 1, "end_bar": 5]], to: &t, Focus(), store: st)
        #expect(ends(t) == [[0, 16], [16, 24]] && t.region(b) == nil && t.region(a) != nil && t.region(c) != nil)
    }
    @Test func askingForSeveralEffectsAtOnceFindsEach() throws {
        let t = try Catalog.find("effects", "EQ compressor width", track: nil, nil)
        #expect(t.contains("Compressor —") && t.contains("EQ —") && t.hasPrefix("Nothing matches all"), "\(t.prefix(200))")
        #expect(try Catalog.find("effects", "zzz qqq", track: nil, nil).hasPrefix("No effects match"))
        #expect(try !Catalog.find("effects", "compressor", track: nil, nil).hasPrefix("Nothing"))
    }
}
