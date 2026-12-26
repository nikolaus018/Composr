import Testing
import Foundation
import AVFoundation
@testable import ComposrEngine

/// Packs are read in pieces. Every note has to come out as when they're read whole.
/// macOS decodes the same file a little differently from core to core: two whole reads already differ by one step of 16 bit in some places. So one step is allowed, and no more.
@Suite struct PackTests {
    @Test func piecesGiveTheSameSoundAsTheWhole() throws {
        let all = ProcessInfo.processInfo.environment["COMPOSR_ALL_PACKS"] != nil, dir = try #require(SamplePack.folder)
        let ids = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.filter { all || ["piccolo", "glock", "rhodes"].contains($0) }.sorted(); #expect(ids.count >= 3)
        for id in ids {
            let t0 = Date(), p = try #require(SamplePack.get(id)), took = Date().timeIntervalSince(t0), a = try AudioFiles.read(dir.appendingPathComponent(id + ".m4a"))
            let head = a.channels[0].prefix(9600), at = head.indices.max { abs(head[$0]) < abs(head[$1]) } ?? 4800, off = at - 4800
            #expect(p.count == a.channels[0].count - off, "\(id)"); #expect((p.l == p.r) == (a.channels.count == 1), "\(id)")
            for (c, q) in zip(a.channels, [p.l, p.r]) { var wrong = 0; for i in max(0, off)..<c.count where abs(Int(q[i - off]) - Int(max(-1, min(1, c[i])) * 32767)) > 1 { wrong += 1 }; #expect(wrong == 0, "\(id): \(wrong) samples differ") }
            if all { print("pack \(id) \(Int(took * 1000)) ms, \(p.index.zones.count) zones, off \(off)") }
        }
    }
    /// A mono take is held once: 4 bytes a sample.
    @Test func aRecordingIsHeldOnce() {
        let s = AudioStore(), x = (0..<48000).map { Float(sin(Double($0) * 0.05)) }; s.insert("a", [x]); s.insert("b", [x, x.map { -$0 }])
        #expect(s.stored == 48000 * 4 * 3); #expect(s.channels("a") == [x]); #expect(s.channels("b")?[1][100] == -x[100]); let d = s.data("a"); #expect(d?.l == d?.r && d?.count == 48000)
    }
}
