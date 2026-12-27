import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

@Suite struct TuningTests {
    /// One sound of every kind of instrument.
    static var kinds: [String] {
        var seen = Set<String>()
        // Recorded sounds and ones whose pitch wobbles by design are measured by others of their kind.
        return Library.presets.filter { !$0.isDrums && !["Textures", "Bass"].contains($0.category) && !$0.tags.contains("chord") }
            .compactMap {
                seen.insert($0.engineName).inserted ? $0.name : nil
            }
    }
    static func cents(_ s: Song) -> Double? {
        let x = Exporter.render(s, store: AudioStore(), tail: 0)[0]
        guard x.count > 40000 else { return nil }
        return PitchMeter.read(Array(x[24000..<32192]), rate: 48000)
    }
    @Test func everyInstrumentFollowsTheSongsTuning() throws {
        var checked = 0
        for name in Self.kinds {
            var s = ControllerTests.held([], preset: name)
            s.tracks[0].effects = []
            guard let a = Self.cents(s), abs(a - 69) < 0.2 || abs(a - 57) < 0.2 || abs(a - 81) < 0.2 else { continue }
            s.tuning = SongTuning(a4: 432)
            let b = try #require(Self.cents(s), "\(name)")
            #expect(abs((b - a) * 100 + 31.77) < 2.5, "\(name): \((b - a) * 100) cents")
            checked += 1
        }
        #expect(checked >= 3, "\(checked) of \(Self.kinds)")
    }
    /// A pure fifth and third above the song's tonic, and A where it was asked to be.
    @Test func temperamentsKeepTheirIntervals() {
        let j = SongTuning(temperament: .just).offsets(tonic: 0)
        #expect(abs(j[9]) < 1e-9)
        func between(_ o: [Double], _ a: Int, _ b: Int) -> Double { Double(b - a) + o[b] - o[a] }
        #expect(abs(between(j, 0, 4) - 12 * log2(1.25)) < 1e-9 && abs(between(j, 0, 7) - 12 * log2(1.5)) < 1e-9)
        #expect(SongTuning(a4: 440).offsets(tonic: 5).allSatisfy { $0 == 0 } && SongTuning().isStandard)
        for t in SongTuning.Temperament.allCases {
            #expect(SongTuning(a4: 442, temperament: t).offsets(tonic: 3).allSatisfy { abs($0) < 0.4 })
        }
    }
}
