import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct ComparisonTests {
    static func tone(_ hz: Double, _ level: Float, _ seconds: Double) -> [Float] {
        (0..<Int(seconds * engineRate)).map { level * Float(sin(Double($0) * hz * 2 * .pi / engineRate)) }
    }
    /// A song playing a quiet tone, compared with a loud one: both are equally loud, and switching doesn't click.
    @Test func bothAreEquallyLoudAndSwitchWithoutAClick() throws {
        let mine = Self.tone(440, 0.1, 6)
        let other = try #require(Comparison([Self.tone(440, 0.8, 6)]))
        other.go(to: 0)
        let lufs = Exporter.measure([mine, mine]).integrated
        var l = mine
        var r = mine
        func run(_ a: Int, _ b: Int) {
            l.withUnsafeMutableBufferPointer { p in
                r.withUnsafeMutableBufferPointer { q in
                    for i in stride(from: a, to: b, by: 256) { other.mix(p.baseAddress! + i, q.baseAddress! + i, 256, playing: true) }
                }
            }
        }
        run(0, 48128)
        #expect(Array(l[..<48128]) == Array(mine[..<48128]), "switched off it changes nothing")
        other.hear(true, mine: lufs)
        run(48128, 144384)
        let there = l[60000..<140000].map(abs).max()!
        #expect(abs(there - 0.1) < 0.004, "\(there)")
        other.hear(false, mine: lufs)
        run(144384, 192512)
        #expect(Array(l[150000..<192512]) == Array(mine[150000..<192512]))
        let most = zip(l.dropFirst(), l).map { abs($0 - $1) }.max()!
        #expect(most < 0.02, "\(most)")
    }
    @Test func aQuietReferenceIsNeverPushedIntoDistortion() throws {
        let c = try #require(Comparison([Self.tone(200, 0.5, 3), Self.tone(200, 0.5, 3)]))
        c.go(to: 0)
        c.hear(true, mine: 0)
        var l = [Float](repeating: 0, count: 48128)
        var r = l
        l.withUnsafeMutableBufferPointer { p in
            r.withUnsafeMutableBufferPointer { q in
                for i in stride(from: 0, to: 48128, by: 256) { c.mix(p.baseAddress! + i, q.baseAddress! + i, 256, playing: true) }
            }
        }
        #expect(l.map(abs).max()! < 0.96)
    }
    @Test func theLoudestPartIsFound() throws {
        let x = Self.tone(300, 0.1, 50) + Self.tone(300, 0.7, 32) + Self.tone(300, 0.1, 20)
        let c = try #require(Comparison([x]))
        #expect((49...53).contains(c.best), "\(c.best)")
    }
}
