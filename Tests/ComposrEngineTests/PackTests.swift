import AVFoundation
import Foundation
import Testing

@testable import ComposrEngine

/// Packs are read in pieces. Every note has to come out as when they're read whole.
/// macOS decodes the same file a little differently from core to core: two whole reads already differ by one step of 16 bit in some places. So one step is allowed, and no more.
@Suite struct PackTests {
    @Test func piecesGiveTheSameSoundAsTheWhole() throws {
        let all = ProcessInfo.processInfo.environment["COMPOSR_ALL_PACKS"] != nil
        let dir = try #require(SamplePack.folder)
        let ids = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }.map {
            String($0.dropLast(5))
        }.filter { all || ["piccolo", "glock", "rhodes"].contains($0) }.sorted()
        #expect(ids.count >= 3)
        for id in ids {
            let t0 = Date()
            let p = try #require(SamplePack.get(id))
            let took = Date().timeIntervalSince(t0)
            let a = try AudioFiles.read(dir.appendingPathComponent(id + ".m4a"))
            let head = a.channels[0].prefix(9600)
            let at = head.indices.max { abs(head[$0]) < abs(head[$1]) } ?? 4800
            let off = at - 4800
            #expect(p.count == a.channels[0].count - off, "\(id)")
            #expect((p.l == p.r) == (a.channels.count == 1), "\(id)")
            for (c, q) in zip(a.channels, [p.l, p.r]) {
                var wrong = 0
                for i in max(0, off)..<c.count where abs(Int(q[i - off]) - Int(max(-1, min(1, c[i])) * 32767)) > 1 { wrong += 1 }
                #expect(wrong == 0, "\(id): \(wrong) samples differ")
            }
            if all { print("pack \(id) \(Int(took * 1000)) ms, \(p.index.zones.count) zones, off \(off)") }
        }
    }
    /// Recordings load when a song first needs them, in up to a third of a second. A note that comes earlier used to stay silent, also a key you went on holding.
    @Test func aNoteDuringLoadingIsHeard() async throws {
        func play(_ length: Int, released: Bool = false) async throws -> (first: Int?, blocks: Int) {
            let ins = SampleInstrument(["harp"], wait: false)
            var l = [Float](repeating: 0, count: 512)
            var r = l
            var first: Int?
            var k = 0
            ins.send(NoteEvent(kind: .on, pitch: 60, value: 0.9, length: length))
            while k < (released ? 100 : 600), first == nil {
                l = .init(repeating: 0, count: 512)
                r = l
                if released, k == 0 { ins.send(NoteEvent(kind: .off, pitch: 60, offset: 100)) }
                l.withUnsafeMutableBufferPointer { a in
                    r.withUnsafeMutableBufferPointer { b in ins.process(a.baseAddress!, b.baseAddress!, 512) }
                }
                if l.contains(where: { abs($0) > 0.001 }) { first = k }
                k += 1
                try await Task.sleep(for: .milliseconds(10))
            }
            return (first, k)
        }
        let held = try await play(-1)
        let written = try await play(480_000)
        #expect(held.first != nil, "a held key never sounded")
        #expect(written.first != nil, "a written note never sounded")
        // Let go before the recordings were there, it's over.
        let gone = try await play(-1, released: true)
        #expect(gone.first == nil || gone.first == 0)
    }
    /// A mono take is held once: 4 bytes a sample.
    @Test func aRecordingIsHeldOnce() {
        let s = AudioStore()
        let x = (0..<48000).map { Float(sin(Double($0) * 0.05)) }
        s.insert("a", [x])
        s.insert("b", [x, x.map { -$0 }])
        #expect(s.stored == 48000 * 4 * 3)
        #expect(s.channels("a") == [x])
        #expect(s.channels("b")?[1][100] == -x[100])
        let d = s.data("a")
        #expect(d?.l == d?.r && d?.count == 48000)
    }
}
