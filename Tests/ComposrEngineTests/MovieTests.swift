import AVFoundation
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct MovieTests {
    /// Two seconds of gray that gets lighter.
    static func movie(_ u: URL) async throws {
        let w = try AVAssetWriter(outputURL: u, fileType: .mov)
        let i = AVAssetWriterInput(
            mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48])
        let p = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: i,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, "Width": 64, "Height": 48])
        w.add(i)
        w.startWriting()
        w.startSession(atSourceTime: .zero)
        for f in 0..<50 {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32ARGB, nil, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            memset(CVPixelBufferGetBaseAddress(b!)!, Int32(f * 4), CVPixelBufferGetDataSize(b!))
            CVPixelBufferUnlockBaseAddress(b!, [])
            while !i.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            p.append(b!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 25))
        }
        i.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: 50, timescale: 25))
        await w.finishWriting()
    }
    @Test func theSongIsInTheMovieWhereItShouldBe() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("composr-movie-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        let m = d.appendingPathComponent("a.mov")
        try await Self.movie(m)
        let f = try await Movies.look(m)
        #expect(abs(f.seconds - 2) < 0.05 && abs(f.rate - 25) < 0.5 && !f.sound)
        // A song that begins with a beep, half a second into the movie, and is longer than it.
        var x = [Float](repeating: 0, count: 192000)
        for i in 0..<9600 { x[i] = sinf(Float(i) * 0.1309) * 0.5 }
        let out = d.appendingPathComponent("b.mov")
        try await Movies.join(m, song: [x, x], offset: 0.5, to: out)
        let g = try await Movies.look(out)
        // Written over the movie it's made from, both the picture and the new sound are there.
        let same = d.appendingPathComponent("same.mov")
        try FileManager.default.copyItem(at: m, to: same)
        try await Movies.join(same, song: [x, x], offset: 0.5, to: same)
        let again = try await Movies.look(same)
        #expect(abs(again.seconds - f.seconds) < 0.1 && again.sound)
        #expect(abs(g.seconds - 2) < 0.05 && g.sound)
        let s = d.appendingPathComponent("s.m4a")
        try await Movies.sound(of: out, to: s)
        let y = try AudioFiles.read(s).channels[0]
        let first = try #require(y.firstIndex { abs($0) > 0.2 })
        #expect(abs(Double(first) / engineRate - 0.5) < 0.06, "\(Double(first) / engineRate)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).allSatisfy { !$0.hasPrefix(".") })
    }
    @Test func timecodesCountFrames() {
        #expect(Movies.timecode(0, rate: 25) == "00:00:00:00" && Movies.timecode(3723.48, rate: 25) == "01:02:03:12")
        #expect(Movies.timecode(1, rate: 29.97) == "00:00:01:00")
    }
}
