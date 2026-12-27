import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrReference

@Suite struct TempoTests {
    @Test func countsThroughGapsAndSloppyHands() {
        // 87 bpm from 0.4 seconds on, a few beats missing, each up to 12 ms off.
        var g = FinishingTests.SystemRandom(5)
        let per = 60 / 87.0
        let b = (0..<60).filter { ![7, 8, 21, 40].contains($0) }.map { 0.4 + Double($0) * per + Double(g.next()) * 0.012 }
        let f = TempoFinder.count(b)
        #expect(f?.tempo == 87 && abs((f?.first ?? 0) - 0.4) < 0.01 && (f?.stray ?? 99) < 12, "\(String(describing: f))")
        // Half as fast is counted double, and what has no beat has no tempo.
        #expect(TempoFinder.count((0..<30).map { Double($0) * 60 / 45 })?.tempo == 90)
        #expect(TempoFinder.count((0..<40).map { Double($0) * 0.5 + Double(g.next()) * 0.24 }) == nil)
        #expect(TempoFinder.count([1, 2, 3]) == nil)
    }
}
