import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

/// Songs that were damaged on the disk or written by something else. Whatever can still be read has to open, play and be saved without taking the app down.
@Suite struct DamagedTests {
    static func song() -> Song {
        var s = Song(name: "x", tempo: 120, key: Key(0, .minor))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano"), effects: [EffectSlot("comp", ["threshold": -20]), EffectSlot("delay")]),
            Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "808 Kit")), Track(id: "v", name: "Voice", kind: .audio),
            Track(id: "reverb", name: "Reverb", kind: .bus, effects: [EffectSlot("reverb")]), Track(id: Song.masterID, name: "M", kind: .master),
        ]
        s.tracks[0].sends = ["reverb": -20]
        s.tracks[0].automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 0.5), AutomationPoint(8, 0.8, hold: true)])]
        _ = s.newRegion(on: "k", at: 0, length: 8)
        s.write([GridNote(lane: "", time: 0, pitch: 60, length: 1), GridNote(lane: "", time: 2, pitch: 64, length: 2)], on: "k", from: 0, to: 8)
        let r = Rhythm(name: "Kick", length: 4, grid: 0.25, hits: [Hit(0), Hit(1.5, chance: 0.5, roll: 3)])
        s.rhythms.append(r)
        var x = Section(name: "Beat", bars: 2)
        x.track = "d"
        x.parts["d"] = Part(lanes: [Lane(name: "Kick", steps: [NoteStep([36])], rhythm: r.id)])
        s.sections.append(x)
        s.arrangement.append(SectionUse(section: x.id, at: 0))
        s.files = [AudioFile(id: "f", name: "f", seconds: 2, channels: 1)]
        var c = AudioClip(name: "v", start: 0, length: 4, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
        c.timing = [TimeEdit(at: 0.5, to: 0.6)]
        c.levels = [LevelEdit(from: 1, to: 1.5, gain: -6)]
        s.newRecording(c, on: "v", at: 4, name: "v")
        s.harmony = [ChordEvent(beat: 0, chord: Chord(root: 0, suffix: "m"))]
        s.markers = [Marker(name: "Verse", at: 0, length: 8)]
        s.tempoTrack = [TempoChange(beat: 0, bpm: 120, glide: true), TempoChange(beat: 4, bpm: 90)]
        s.meterTrack = [MeterChange(beat: 4, top: 3, bottom: 4)]
        s.lyrics = "▸1.1 one"
        return s
    }
    /// Changes one thing somewhere.
    static func hurt(_ j: Any, _ d: inout Dice) -> Any {
        let odd: [Any] = [0, -1, 1, 1e9, -1e9, 1e300, 0.000001, 99999999999, -0.5, "", "x", NSNull(), [Any](), [String: Any](), true, 4294967296, 9.2e18]
        if var o = j as? [String: Any], !o.isEmpty {
            let k = o.keys.sorted().randomElement(using: &d)!
            switch Int.random(in: 0..<12, using: &d) {
            case 0: o[k] = nil
            case 1: o[k] = odd.randomElement(using: &d)!
            default: o[k] = hurt(o[k]!, &d)
            }
            return o
        }
        if var l = j as? [Any], !l.isEmpty {
            let i = Int.random(in: 0..<l.count, using: &d)
            switch Int.random(in: 0..<12, using: &d) {
            case 0: l.remove(at: i)
            case 1: l.append(l[i])
            default: l[i] = hurt(l[i], &d)
            }
            return l
        }
        if j is NSNumber { return odd.filter { $0 is NSNumber || $0 is Int || $0 is Double }.randomElement(using: &d)! }
        return odd.randomElement(using: &d)!
    }
    @Test func damagedSongsOpenOrSaySo() throws {
        let env = ProcessInfo.processInfo.environment
        let n = env["COMPOSR_DAMAGED"].flatMap(Int.init) ?? 400
        let first = env["COMPOSR_SEED"].flatMap(Int.init) ?? 1
        let whole = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.song()))
        let st = AudioStore()
        st.insert("f", [(0..<96000).map { Float(sin(Double($0) * 0.05)) * 0.2 }])
        var opened = 0
        for k in first..<first + n {
            var d = Dice(seed: UInt64(k) &* 0x9E37_79B9_7F4A_7C15)
            var j = whole
            for _ in 0..<Int.random(in: 1...3, using: &d) { j = Self.hurt(j, &d) }
            let data = try JSONSerialization.data(withJSONObject: j, options: [.sortedKeys])
            if let f = env["COMPOSR_LAST"] { try? data.write(to: URL(fileURLWithPath: f)) }
            guard var s = try? JSONDecoder().decode(Song.self, from: data) else { continue }
            opened += 1
            s.repair()
            s.numberTakes()
            s.absorb()
            s.prune()
            _ = s.duration
            _ = s.barLines
            _ = Lyrics.cues(s.lyrics ?? "", s.barLines)
            guard s.totalBeats < 5000 else { continue }
            let p = Compiler(store: st).compile(s, CompileOptions(wait: true))
            let r = Renderer()
            r.publish(p)
            r.commands.push(Command(.play, 0))
            var l = [Float](repeating: 0, count: 512), q = l
            for _ in 0..<40 { l.withUnsafeMutableBufferPointer { a in q.withUnsafeMutableBufferPointer { b in r.render(a.baseAddress!, b.baseAddress!, 512) } } }
            let sound = l.allSatisfy { $0.isFinite }
            #expect(sound, "seed \(k)")
            _ = MIDIFile.data(s)
            let saved = try? JSONEncoder().encode(s)
            #expect(saved != nil, "seed \(k) can't be saved")
            for t in s.tracks { _ = s.score(of: t.id) }
        }
        print("damaged: \(opened) of \(n) opened")
        #expect(opened > n / 6)
    }
    /// Songs Composr wrote itself aren't damaged, so nothing in them may change. COMPOSR_SONGS is a folder with some.
    @Test func whatsFinePassesUnchanged() throws {
        var a = Self.song()
        let was = a
        a.repair()
        #expect(a == was)
        for x in Starter.all {
            var s = x.song()
            let was = s
            s.repair()
            #expect(s == was, "\(x.name)")
        }
        guard let f = ProcessInfo.processInfo.environment["COMPOSR_SONGS"] else { return }
        var n = 0
        for u in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: f), includingPropertiesForKeys: nil) where u.pathExtension == "composr" {
            guard let d = try? Data(contentsOf: u.appendingPathComponent("song.json")), var s = try? JSONDecoder().decode(Song.self, from: d) else { continue }
            let was = s
            s.repair()
            n += 1
            #expect(s == was, "\(u.lastPathComponent)")
        }
        print("damaged: \(n) real songs unchanged")
    }
}
