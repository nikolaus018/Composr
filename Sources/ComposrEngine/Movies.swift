import AVFoundation
import ComposrCore
import Foundation

/// Movies the song is written to: their sound taken out, and the song put in.
public enum Movies {
    public enum MovieError: LocalizedError {
        case noPicture, failed
        public var errorDescription: String? {
            switch self {
            case .noPicture: "There\u{2019}s no picture in this file."
            case .failed: "The movie couldn\u{2019}t be written."
            }
        }
    }
    public struct Facts: Sendable { public var seconds: Double, rate: Double, sound: Bool }
    public static func look(_ u: URL) async throws -> Facts {
        let a = AVURLAsset(url: u)
        guard let v = try await a.loadTracks(withMediaType: .video).first else { throw MovieError.noPicture }
        let rate = Double(try await v.load(.nominalFrameRate))
        return Facts(
            seconds: try await a.load(.duration).seconds, rate: rate > 1 ? rate : 25,
            sound: try await !a.loadTracks(withMediaType: .audio).isEmpty)
    }
    /// The movie's own sound as a file of its own.
    public static func sound(of u: URL, to out: URL) async throws {
        guard let s = AVAssetExportSession(asset: AVURLAsset(url: u), presetName: AVAssetExportPresetAppleM4A) else {
            throw MovieError.failed
        }
        try await s.export(to: out, as: .m4a)
    }
    /// The picture as it is, with this sound in place of its own.
    /// - Parameter offset: where the song begins in the movie, in seconds. Below zero the movie begins in the middle of the song.
    public static func join(_ movie: URL, song x: [[Float]], offset: Double, to out: URL) async throws {
        let a = AVURLAsset(url: movie)
        guard let v = try await a.loadTracks(withMediaType: .video).first else { throw MovieError.noPicture }
        let long = try await v.load(.timeRange).duration
        // Cut or filled with silence to the length of the picture, so nothing has to be moved afterwards.
        let n = Int(long.seconds * engineRate)
        let skip = Int((offset * engineRate).rounded())
        let fade = min(n / 2, Int(engineRate * 0.5))
        let fit = x.map { c in
            (0..<n).map { i -> Float in
                let k = i - skip
                let y = k >= 0 && k < c.count ? c[k] : 0
                // A song that's longer than the movie goes out gently.
                return c.count + skip > n && i > n - fade ? y * Float(n - i) / Float(fade) : y
            }
        }
        let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(newID()).m4a")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try AudioFiles.write(fit, to: tmp, format: .m4a, rate: engineRate)
        let c = AVMutableComposition()
        guard let cv = c.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
            let ca = c.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MovieError.failed }
        try cv.insertTimeRange(try await v.load(.timeRange), of: v, at: .zero)
        cv.preferredTransform = try await v.load(.preferredTransform)
        let s = AVURLAsset(url: tmp)
        if let t = try await s.loadTracks(withMediaType: .audio).first {
            let d = try await s.load(.duration)
            try ca.insertTimeRange(CMTimeRange(start: .zero, duration: min(d, long)), of: t, at: .zero)
        }
        guard let e = AVAssetExportSession(asset: c, presetName: AVAssetExportPresetPassthrough) else { throw MovieError.failed }
        // Written beside it first: the file being replaced may be the very movie this is made from.
        let mp4 = out.pathExtension.lowercased() == "mp4"
        let new = out.deletingLastPathComponent().appendingPathComponent(".\(newID()).\(mp4 ? "mp4" : "mov")")
        defer { try? FileManager.default.removeItem(at: new) }
        try await e.export(to: new, as: mp4 ? .mp4 : .mov)
        if FileManager.default.fileExists(atPath: out.path) {
            _ = try FileManager.default.replaceItemAt(out, withItemAt: new)
        } else {
            try FileManager.default.moveItem(at: new, to: out)
        }
    }
    /// Hours, minutes, seconds and frames, as editors write them.
    public static func timecode(_ s: Double, rate: Double) -> String {
        let fps = max(1, Int(rate.rounded()))
        let f = Int((max(0, s) * Double(fps) + 1e-6).rounded(.down))
        return String(format: "%02d:%02d:%02d:%02d", f / fps / 3600, f / fps / 60 % 60, f / fps % 60, f % fps)
    }
}
