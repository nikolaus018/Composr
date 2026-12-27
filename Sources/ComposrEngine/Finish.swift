import AVFoundation
import ComposrCore
import Foundation

/// What's written into a finished file besides the sound.
public struct SongTags: Sendable, Equatable {
    public var title = "", artist = "", album = ""
    /// The cover, as a JPEG.
    public var cover: Data?
    public init(title: String = "", artist: String = "", album: String = "") {
        self.title = title
        self.artist = artist
        self.album = album
    }
    var isEmpty: Bool { title.isEmpty && artist.isEmpty && album.isEmpty && cover == nil }
}

extension AudioFiles {
    /// macOS can play MP3 but not make it. The free LAME encoder can, when it's installed.
    public static let lame: URL? = ["/opt/homebrew/bin/lame", "/usr/local/bin/lame", "/opt/local/bin/lame"].map { URL(fileURLWithPath: $0) }
        .first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    /// The same sound at another sample rate, as good as macOS can.
    public static func convert(_ x: [[Float]], from a: Double, to b: Double) throws -> [[Float]] {
        guard a != b, let n = x.first?.count, n > 0 else { return x }
        guard let inF = AVAudioFormat(standardFormatWithSampleRate: a, channels: AVAudioChannelCount(x.count)),
            let outF = AVAudioFormat(standardFormatWithSampleRate: b, channels: AVAudioChannelCount(x.count)),
            let c = AVAudioConverter(from: inF, to: outF), let i = AVAudioPCMBuffer(pcmFormat: inF, frameCapacity: AVAudioFrameCount(n)),
            let o = AVAudioPCMBuffer(pcmFormat: outF, frameCapacity: AVAudioFrameCount(Double(n) * b / a) + 4096)
        else { throw AudioIOError.empty }
        c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        c.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        i.frameLength = AVAudioFrameCount(n)
        for (k, v) in x.enumerated() { v.withUnsafeBufferPointer { i.floatChannelData![k].update(from: $0.baseAddress!, count: n) } }
        nonisolated(unsafe) var fed = false
        nonisolated(unsafe) let src = i
        var err: NSError?
        c.convert(to: o, error: &err) { _, st in
            if fed {
                st.pointee = .endOfStream
                return nil
            }
            fed = true
            st.pointee = .haveData
            return src
        }
        if let err { throw err }
        let want = Int((Double(n) * b / a).rounded())
        return x.indices.map { k in
            let got = Array(UnsafeBufferPointer(start: o.floatChannelData![k], count: min(want, Int(o.frameLength))))
            return got + [Float](repeating: 0, count: want - got.count)
        }
    }
    /// Writes a finished file: at the chosen rate, in one or two channels, with its title and artist inside.
    public static func finish(_ x: [[Float]], to url: URL, _ o: ExportOptions) throws {
        var y = x
        if o.mono, y.count > 1 { y = [zip(y[0], y[1]).map { ($0 + $1) * 0.5 }] }
        y = try convert(y, from: engineRate, to: o.rate)
        if o.format == .mp3 {
            guard let lame else { throw FinishError.noMP3 }
            let t = url.deletingLastPathComponent().appendingPathComponent(".\(newID()).wav")
            defer { try? FileManager.default.removeItem(at: t) }
            try write(y, to: t, format: .wav24, rate: o.rate)
            let p = Process()
            p.executableURL = lame
            p.arguments =
                ["--silent", "-b", "320", "-q", "2", "--noreplaygain"] + (o.mono ? ["-m", "m"] : ["-m", "j"]) + [t.path, url.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw FinishError.failed }
            if !o.tags.isEmpty { try id3(url, o.tags) }
            return
        }
        try write(y, to: url, format: o.format, rate: o.rate)
        guard !o.tags.isEmpty else { return }
        switch o.format {
        case .wav16, .wav24, .wav32: try riff(url, o.tags)
        case .flac: try flac(url, o.tags)
        case .m4a: try m4a(url, o.tags)
        default: break
        }
    }
    /// The block at the front of an MP3 with its title and artist, in UTF-16 so every language comes through.
    private static func id3(_ u: URL, _ t: SongTags) throws {
        /// A number over four bytes, with so many bits in each.
        func four(_ n: Int, _ bits: Int) -> [UInt8] {
            (0..<4).reversed().map { k -> UInt8 in UInt8(truncatingIfNeeded: (n >> (k * bits)) & ((1 << bits) - 1)) }
        }
        var frames: [UInt8] = []
        for (k, v) in [("TIT2", t.title), ("TPE1", t.artist), ("TALB", t.album)] where !v.isEmpty {
            var b: [UInt8] = [1, 0xFF, 0xFE]
            for c in v.precomposedStringWithCanonicalMapping.utf16 {
                b.append(UInt8(c & 255))
                b.append(UInt8(c >> 8))
            }
            frames += Array(k.utf8)
            frames += four(b.count, 8)
            frames += [0, 0]
            frames += b
        }
        if let c = t.cover {
            let b = [0] + Array("image/jpeg".utf8) + [0, 3, 0] + [UInt8](c)
            frames += Array("APIC".utf8) + four(b.count, 8) + [0, 0] + b
        }
        var head = Array("ID3".utf8)
        head += [3, 0, 0]
        head += four(frames.count, 7)
        try (Data(head + frames) + Data(contentsOf: u)).write(to: u, options: .atomic)
    }
    private static func riff(_ u: URL, _ t: SongTags) throws {
        func le(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        var list = Array("INFO".utf8)
        for (k, v) in [("INAM", t.title), ("IART", t.artist), ("IPRD", t.album)] where !v.isEmpty {
            var b = Array(v.utf8) + [0]
            let n = b.count
            if b.count % 2 == 1 { b.append(0) }
            list += Array(k.utf8) + le(n) + b
        }
        let h = try FileHandle(forUpdating: u)
        defer { try? h.close() }
        guard let head = try h.read(upToCount: 4), Array(head) == Array("RIFF".utf8) else { return }
        let end = try h.seekToEnd()
        guard end < 0xFFFF_0000 else { return }
        if end % 2 == 1 { try h.write(contentsOf: [0]) }
        try h.write(contentsOf: Array("LIST".utf8) + le(list.count) + list)
        let all = try h.offset()
        try h.seek(toOffset: 4)
        try h.write(contentsOf: le(Int(all) - 8))
    }
    private static func flac(_ u: URL, _ t: SongTags) throws {
        var d = [UInt8](try Data(contentsOf: u))
        guard d.count > 42, Array(d[0..<4]) == Array("fLaC".utf8) else { return }
        func le(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        let who = Array("Composr".utf8)
        let c = [("TITLE", t.title), ("ARTIST", t.artist), ("ALBUM", t.album)].filter { !$0.1.isEmpty }.map {
            Array("\($0.0)=\($0.1)".utf8)
        }
        let body = le(who.count) + who + le(c.count) + c.flatMap { le($0.count) + $0 }
        // Behind the first block, which every file begins with. If that was the last one, this is now.
        let first = 4 + 4 + (Int(d[5]) << 16 | Int(d[6]) << 8 | Int(d[7]))
        let last = d[4] & 0x80
        d[4] &= 0x7F
        // Another comment from macOS would count twice.
        var at = first
        var out = Array(d[0..<first])
        var more = last == 0
        var rest: [UInt8] = []
        while more, at + 4 <= d.count {
            let n = 4 + (Int(d[at + 1]) << 16 | Int(d[at + 2]) << 8 | Int(d[at + 3]))
            more = d[at] & 0x80 == 0
            if d[at] & 0x7F != 4 { rest += [d[at] & 0x7F] + d[at + 1..<min(d.count, at + n)] }
            at += n
        }
        out += rest
        if let c = t.cover, c.count < 1 << 24 - 64 {
            func be(_ v: Int) -> [UInt8] { (0..<4).reversed().map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
            let kind = Array("image/jpeg".utf8)
            // Its size in pixels may be left at 0, for the picture itself to say.
            let p = be(3) + be(kind.count) + kind + be(0) + be(0) + be(0) + be(0) + be(0) + be(c.count) + [UInt8](c)
            out += [6, UInt8(p.count >> 16 & 255), UInt8(p.count >> 8 & 255), UInt8(p.count & 255)] + p
        }
        out += [0x84] + [UInt8(body.count >> 16 & 255), UInt8(body.count >> 8 & 255), UInt8(body.count & 255)] + body
        try Data(out + d[at...]).write(to: u, options: .atomic)
    }
    private static func m4a(_ u: URL, _ t: SongTags) throws {
        let to = u.deletingLastPathComponent().appendingPathComponent(".\(newID()).m4a")
        defer { try? FileManager.default.removeItem(at: to) }
        guard let s = AVAssetExportSession(asset: AVURLAsset(url: u), presetName: AVAssetExportPresetPassthrough) else { return }
        s.metadata = [
            (AVMetadataIdentifier.commonIdentifierTitle, t.title), (.commonIdentifierArtist, t.artist),
            (.commonIdentifierAlbumName, t.album),
        ]
        .filter { !$0.1.isEmpty }.map { k, v in
            let i = AVMutableMetadataItem()
            i.identifier = k
            i.value = v as NSString
            i.extendedLanguageTag = "und"
            return i
        }
        if let c = t.cover {
            let i = AVMutableMetadataItem()
            i.identifier = .commonIdentifierArtwork
            i.value = c as NSData
            i.dataType = kCMMetadataBaseDataType_JPEG as String
            s.metadata = (s.metadata ?? []) + [i]
        }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let x = s
        nonisolated(unsafe) var ok = false
        Task.detached {
            ok = (try? await x.export(to: to, as: .m4a)) != nil
            done.signal()
        }
        done.wait()
        // Without its tags the file is still whole, so it stays as it was.
        if ok { _ = try? FileManager.default.replaceItemAt(u, withItemAt: to) }
    }
    public enum FinishError: LocalizedError {
        case noMP3, failed
        public var errorDescription: String? {
            switch self {
            case .noMP3:
                "MP3 needs the free LAME encoder. Install it with Homebrew (brew install lame), or choose AAC, which plays everywhere too."
            case .failed: "The MP3 encoder couldn't write the file."
            }
        }
    }
}
