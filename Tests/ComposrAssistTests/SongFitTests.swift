import ComposrAssist
import ComposrCore
import Foundation
import Testing

@testable import ComposrReference

/// A finished song brought into one of yours.
@Suite struct SongFitTests {
    @Test func barsMeetTheSongs() {
        // At its own tempo nothing is stretched, and what comes before bar 1 is left out.
        let a = SongFit(tempo: 82.5, firstBar: 0.4, song: 82.5)
        #expect(a.tempo == 82.5 && a.skip == 0.4 && a.wait == 0 && a.stretch == .tape)
        // One that starts in the middle of its first bar waits for the place it had there.
        let b = SongFit(tempo: 120, firstBar: -0.5, song: 120)
        #expect(b.skip == 0 && abs(b.wait - 1) < 1e-9)
        // Counted half as fast it's the same song.
        #expect(SongFit(tempo: 82.5, firstBar: 0, song: 165).tempo == 165)
        #expect(SongFit(tempo: 174, firstBar: 0, song: 87).tempo == 87)
        // Another tempo is stretched, not sped up with its pitch.
        #expect(SongFit(tempo: 100, firstBar: 0, song: 110).stretch == nil)
        #expect(SongFit(tempo: 139.04, firstBar: 0, song: 139).stretch == .tape)
    }
    @Test func attacksAreFoundWhereTheyBegin() {
        // Kicks on known places, heard 26 ms late, as the detector does it.
        var x = [Float](repeating: 0, count: 48000 * 20)
        let true_ = (0..<32).map { 0.5 + Double($0) * 0.55 }
        for t in true_ {
            for i in 0..<9600 { x[Int(t * 48000) + i] += Float(0.8 * sin(2 * .pi * 55 * Double(i) / 48000 + 1) * exp(-Double(i) / 4000)) }
        }
        #expect(abs(Score.lag(of: true_.map { $0 + 0.026 }, in: [x, x]) + 0.026) < 0.003)
        #expect(abs(Score.lag(of: true_, in: [x])) < 0.003)
        // Too little to go by changes nothing.
        #expect(Score.lag(of: [1, 2], in: [x]) == 0 && Score.lag(of: true_, in: [[Float](repeating: 0, count: 48000 * 20)]) == 0)
    }
    @Test func partsAreFoundByName() throws {
        let got = [("Voice", 1), ("Drums", 2), ("Guitar", 4), ("Rest", 8)].map { (name: $0.0, sound: [[Float($0.1)], [Float($0.1)]]) }
        #expect(try SongParts([]).pick(got).map(\.name) == ["Voice", "Drums", "Guitar", "Rest"])
        #expect(try SongParts(["Drums", "drums"]).pick(got).map(\.name) == ["Drums"])
        let m = try SongParts(["melody"]).pick(got)
        #expect(m.map(\.name) == ["Melody"] && m[0].sound == [[12], [12]])
        // What isn't there is named with what is.
        #expect(throws: AssistError.self) { try SongParts(["piano"]).pick(got) }
        #expect(throws: AssistError.self) { try SongParts(["melody"]).pick([(name: "Drums", sound: [[1]])]) }
        #expect(throws: AssistError.self) { _ = try SongParts(["kazoo"]) }
        #expect(throws: AssistError.self) { _ = try SongParts(["whole", "drums"]) }
        #expect(try SongParts(["whole"]).whole)
    }
}
