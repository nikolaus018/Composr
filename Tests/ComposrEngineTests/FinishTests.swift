import AVFoundation
import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

@Suite struct FinishTests {
    static let sound: [[Float]] = [
        (0..<96000).map { Float(sin(2 * .pi * 1000 * Double($0) / 48000)) * 0.5 },
        (0..<96000).map { Float(sin(2 * .pi * 1000 * Double($0) / 48000)) * 0.25 },
    ]
    private func dir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("composr-finish-\(newID())")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// Every format at every rate, in one and two channels: as long, as loud and at the same pitch as what went in, with its title inside.
    @Test func everyFormatIsWhole() async throws {
        let d = dir()
        defer { try? FileManager.default.removeItem(at: d) }
        for f in AudioFiles.Format.here {
            for (rate, mono) in [(44100.0, false), (48000, true), (96000, false)] where rate <= f.most {
                var o = ExportOptions()
                o.format = f
                o.rate = rate
                o.mono = mono
                o.tags = SongTags(title: "Nächte & Café", artist: "Someone", album: "First")
                let u = d.appendingPathComponent("\(f.rawValue)-\(Int(rate))-\(mono).\(f.ext)")
                do { try AudioFiles.finish(Self.sound, to: u, o) } catch {
                    Issue.record("\(u.lastPathComponent): \(error)")
                    continue
                }
                let a = try AVAudioFile(forReading: u)
                #expect(a.fileFormat.sampleRate == rate && a.fileFormat.channelCount == (mono ? 1 : 2), "\(u.lastPathComponent)")
                let r = try AudioFiles.read(u)
                #expect(abs(r.seconds - 2) < 0.08, "\(u.lastPathComponent): \(r.seconds)")
                let x = Array(r.channels[0][24000..<72000])
                let want = mono ? 0.375 : 0.5
                #expect(abs(Double(x.map(abs).max()!) - want) < 0.02, "\(u.lastPathComponent)")
                #expect(abs((PitchMeter.read(Array(x.prefix(8192)), rate: 48000) ?? 0) - 83.213) < 0.03, "\(u.lastPathComponent)")
                if f == .wav24 || f == .m4a || f == .mp3 {
                    let m = try await AVURLAsset(url: u).load(.commonMetadata)
                    let t = try await m.first { $0.commonKey == .commonKeyTitle }?.load(.stringValue)
                    let info = try Data(contentsOf: u).range(of: Data("INAM".utf8)) != nil
                    #expect(t == "Nächte & Café" || f == .wav24 && info, "\(u.lastPathComponent): \(t ?? "")")
                }
                if f == .flac { #expect(try Data(contentsOf: u).range(of: Data("ARTIST=Someone".utf8)) != nil) }
            }
        }
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: d.path).allSatisfy { !$0.hasPrefix(".") }, "nothing is left lying around")
    }
    /// The cover is found by macOS itself, and the sound is as long as before.
    @Test func theCoverIsInside() async throws {
        let d = dir()
        defer { try? FileManager.default.removeItem(at: d) }
        // The smallest picture there is that's still whole.
        let c = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let j = NSMutableData()
        let to = CGImageDestinationCreateWithData(j, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(to, c.makeImage()!, nil)
        CGImageDestinationFinalize(to)
        for f in AudioFiles.Format.here where [.m4a, .flac, .mp3].contains(f) {
            var o = ExportOptions()
            o.format = f
            o.tags = SongTags(title: "A")
            o.tags.cover = j as Data
            let u = d.appendingPathComponent("c.\(f.ext)")
            try AudioFiles.finish(Self.sound, to: u, o)
            #expect(abs(try AudioFiles.read(u).seconds - 2) < 0.08, "\(f)")
            if f == .flac {
                #expect(try Data(contentsOf: u).range(of: j as Data) != nil)
            } else {
                let m = try await AVURLAsset(url: u).load(.commonMetadata)
                let art = try await m.first { $0.commonKey == .commonKeyArtwork }?.load(.dataValue)
                #expect(art == j as Data, "\(f)")
            }
        }
    }
    /// Going to 44.1 kHz lets nothing above hearing fold down into the sound.
    @Test func convertingIsClean() throws {
        let x = (0..<96000).map { Float(sin(2 * .pi * 23000 * Double($0) / 48000)) * 0.5 }
        let y = try AudioFiles.convert([x], from: 48000, to: 44100)[0]
        #expect(y.count == 88200 && y[10000..<80000].map(abs).max()! < 0.002)
        #expect(try AudioFiles.convert([x], from: 48000, to: 48000)[0] == x)
    }
    @Test func stemsCanBeDry() throws {
        let d = dir()
        defer { try? FileManager.default.removeItem(at: d) }
        var s = ControllerTests.held([], length: 1)
        s.tracks[0].effects = [EffectSlot("reverb", ["mix": 1, "decay": 6])]
        var o = ExportOptions()
        let wet = try AudioFiles.read(try Exporter.stems(s, store: AudioStore(), to: d.appendingPathComponent("wet"), o)[0]).channels[0]
        o.stemEffects = false
        let dry = try AudioFiles.read(try Exporter.stems(s, store: AudioStore(), to: d.appendingPathComponent("dry"), o)[0]).channels[0]
        #expect(MoreEffectTests.rms(wet[60000..<90000]) > 0.001 && MoreEffectTests.rms(dry[60000..<90000]) < 0.0001)
        #expect(MoreEffectTests.rms(dry[4000..<20000]) > 0.01)
    }
    @Test func tracksComeFromAnotherSong() {
        var o = TrackTakeTests.empty()
        _ = TrackTakeTests.sing(&o, "f1", 8, 4)
        o.files = [AudioFile(id: "f1", name: "f1", seconds: 60, channels: 1), AudioFile(id: "f2", name: "f2", seconds: 1, channels: 1)]
        o.tracks.insert(Track(id: "rb", name: "Reverb", kind: .bus), at: o.tracks.count - 1)
        o.tracks[0].sends = ["rb": -12]
        o.tracks[0].effects = [EffectSlot("comp", sidechain: "d")]
        var s = TrackTakeTests.empty()
        s.tracks.insert(Track(id: "mine", name: "reverb", kind: .bus), at: s.tracks.count - 1)
        let plain = s.bring(track: "v", from: o, content: false)!
        #expect(s.track(plain.track)!.name == "Voice 2" && plain.files.isEmpty && s.regions(on: plain.track).isEmpty)
        #expect(s.track(plain.track)!.sends == ["mine": -12] && s.track(plain.track)!.effects[0].sidechain == nil)
        let full = s.bring(track: "v", from: o, content: true)!
        #expect(full.files.map(\.id) == ["f1"] && s.usedFiles == ["f1"] && s.regions(on: full.track).map(\.start) == [8])
        #expect(s.regions(on: "v").isEmpty && s.bring(track: Song.masterID, from: o, content: true) == nil)
    }
}
