import ComposrCore
import Foundation
import Testing

@testable import ComposrAssist
@testable import ComposrEngine
@testable import ComposrReference

@Suite struct AudioToNotesTests {
    /// Hummed: a sliding start, vibrato and a little off each note.
    static func hum(_ tune: [(at: Double, long: Double, pitch: Double)], seconds: Double) -> [Float] {
        var x = [Float](repeating: 0, count: Int(seconds * engineRate))
        for n in tune {
            var ph = 0.0
            let a = Int(n.at * engineRate)
            let m = Int(n.long * engineRate)
            for i in 0..<m where a + i < x.count {
                let t = Double(i) / engineRate
                let midi = n.pitch - 0.8 * exp(-t / 0.04) + 0.15 * sin(t * 34) * min(1, t * 4)
                ph += 440 * pow(2, (midi - 69) / 12) / engineRate * 2 * .pi
                let e = min(1, t * 40) * min(1, Double(m - i) / engineRate * 30)
                x[a + i] += Float((sin(ph) + 0.5 * sin(2 * ph) + 0.25 * sin(3 * ph)) * 0.25 * e)
            }
        }
        return x
    }
    @Test func aHummedMelodyBecomesItsNotes() {
        let tune = [(0.2, 0.45, 57.2), (0.7, 0.45, 59.8), (1.2, 0.9, 64.1), (2.2, 0.25, 62.0), (2.5, 0.25, 60.3), (2.8, 1.0, 56.8)]
        let x = Self.hum(tune, seconds: 4.2)
        #expect(AudioToNotes.kind(x) == .melody)
        let st = AudioStore()
        st.insert("f", [x])
        let c = AudioClip(name: "h", start: 0, length: 8.4, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120)
        let n = AudioToNotes.melody(st.sung(c).notes, in: st.flatten(c)[0], key: Key(9, .minor))
        #expect(n.map(\.pitch) == [57, 60, 64, 62, 60, 57], "\(n.map { "\($0.pitch)@\(String(format: "%.2f", $0.start))" })")
        for (a, b) in zip(n, tune) { #expect(abs(a.start - b.0) < 0.07 && abs(a.length - b.1) < 0.16, "\(a)") }
        // Between two keys: a B flat that's a bit low stays one, but a note just beside the scale goes into it.
        #expect(AudioToNotes.melody([SungNote(start: 0, end: 1, pitch: 60.55)], in: x, key: Key(9, .minor)).map(\.pitch) == [60])
        #expect(AudioToNotes.melody([SungNote(start: 0, end: 1, pitch: 60.95)], in: x, key: Key(9, .minor)).map(\.pitch) == [61])
    }
    @Test func aBeatBecomesDrums() throws {
        // The app's own kit, played and written down again.
        var s = Song(name: "b", tempo: 120)
        s.tracks = [
            Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "808 Kit")),
            Track(id: "master", name: "Master", kind: .master),
        ]
        var p = Part(feel: "straight")
        for (k, name, pat) in [(36, "Kick", "x.......x.x....."), (38, "Snare", "....x.......x..."), (42, "Hat", "x.x.x.x.x.x.x.x.")] {
            let r = Rhythm(name: name, pattern: pat)!
            s.rhythms.append(r)
            p.lanes.append(Lane(name: name, steps: [NoteStep([k])], rhythm: r.id, articulation: Articulation(.ring), follow: .off))
        }
        s.sections = [Section(id: "s", name: "A", bars: 4, parts: ["d": p])]
        s.arrangement = [SectionUse(section: "s", at: 0)]
        let x = Exporter.render(s, store: AudioStore(), tail: 0.5)
        #expect(AudioToNotes.kind(x[0]) == .drums)
        let n = try AudioToNotes.drums(x)
        func steps(_ k: Int) -> [Int] { n.filter { $0.pitch == k }.map { Int(($0.start / 0.125).rounded()) } }
        let bars = (0..<4).map { $0 * 16 }
        #expect(steps(36) == bars.flatMap { [$0, $0 + 8, $0 + 10] }, "\(steps(36))")
        #expect(steps(38) == bars.flatMap { [$0 + 4, $0 + 12] }, "\(steps(38))")
        #expect(n.allSatisfy { abs($0.start / 0.125 - ($0.start / 0.125).rounded()) < 0.2 })
    }

    @Test func sungNotesAreSplitJoinedAndSized() throws {
        // One long held A, then a C.
        var x = Self.hum([(0.2, 2.0, 57), (2.6, 0.8, 60)], seconds: 4)
        // A vowel, so there's a color that can go down.
        var vowel = SVF()
        vowel.set(660, 5)
        for i in x.indices { x[i] = x[i] * 0.3 + vowel.tick(x[i]).bp }
        let st = AudioStore()
        st.insert("f", [x])
        var s = Song(name: "s", tempo: 120)
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: 4, channels: 1)]
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: "master", name: "Master", kind: .master)]
        let c = AudioClip(
            name: "Take", start: 0, length: 8, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
        let u = s.newRecording(c, on: "v", at: 0, name: "Take")
        func clip() -> AudioClip { s.clip(in: u)! }
        #expect(st.sung(clip()).notes.count == 2)
        func say(_ o: JSON) throws {
            _ = try Changes.apply(
                [["op": "recording", "track": "Voice", "bar": 1, "sung_notes": .array([o])]], to: &s, Focus(), store: st)
        }
        try say(["at": "1:1.4", "split": "1:3"])
        var n = st.sung(clip()).notes
        #expect(n.count == 3 && abs(n[1].start - 1) < 0.01 && n.map { Int($0.pitch.rounded()) } == [57, 57, 60], "\(n)")
        // Each half has a pitch of its own now, and only the second one goes up.
        _ = try Changes.apply(
            [["op": "recording", "track": "Voice", "bar": 1, "tune": ["notes": "1:3 E3", "amount": 0]]], to: &s, Focus(), store: st)
        n = st.sung(clip()).notes
        #expect(n.count == 3, "tuning by hand keeps the cut")
        let y = AudioStore()
        y.insert("g", Exporter.render(s, store: st, tail: 0))
        let heard = VoiceAnalysis.notes(VoiceAnalysis.track(Exporter.render(s, store: st, tail: 0)[0]))
        #expect(heard.contains { abs($0.pitch - 57) < 0.4 && $0.start < 0.5 && $0.end < 1.15 }, "\(heard)")
        #expect(heard.contains { abs($0.pitch - 52) < 0.4 && $0.start > 0.9 && $0.end > 2 }, "\(heard)")
        try say(["at": "1:1.4", "join": true])
        #expect(st.sung(clip()).notes.count == 2)
        // A deeper voice on one note: its pitch stays, its color goes down, and the other note is untouched.
        s.change(clipIn: u) { $0.tuning = PitchCorrection() }
        func bright(_ a: Double, _ b: Double) -> Double {
            let z = Exporter.render(s, store: st, tail: 0)[0]
            let v = VoiceAnalysis.bands(Array(z[Int(a * engineRate)..<Int(b * engineRate)]))
            return v[2] - v[1]
        }
        let was = (bright(0.4, 2), bright(2.8, 3.2))
        try say(["at": "1:1.4", "formant": -5])
        let now = (bright(0.4, 2), bright(2.8, 3.2))
        #expect(now.0 < was.0 - 1 && abs(now.1 - was.1) < 1.5, "\(was) \(now)")
        #expect(abs((st.sung(clip()).notes.first?.pitch ?? 0) - 57) < 0.3)
    }

    /// Repairs and tuning belong to the voice: one change reaches every piece of a take, and says what's left to do.
    @Test func everyRecordingOnATrackAtOnce() throws {
        let x = Self.hum([(0.2, 1.2, 57.45), (1.8, 1.2, 60.4), (3.4, 1.2, 57.4), (5.0, 1.2, 60.45)], seconds: 7)
        let st = AudioStore()
        st.insert("f", [x])
        var s = Song(name: "s", tempo: 120, key: Key(9, .minor))
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: 7, channels: 1)]
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: "master", name: "Master", kind: .master)]
        let c = AudioClip(
            name: "Take", start: 0, length: 14, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
        let u = s.newRecording(c, on: "v", at: 0, name: "Take")
        _ = s.split(u, at: 6.4)
        #expect(s.regions(on: "v").count == 2)
        let said = try Changes.apply(
            [["op": "recording", "track": "Voice", "bar": "all", "s_sounds": 60, "tune": ["amount": 90, "retune": 10]]], to: &s, Focus(), store: st)
        let all = s.sections.flatMap { $0.parts["v"]?.clips ?? [] }
        #expect(all.count == 2 && all.allSatisfy { $0.repair?.sibilance == 0.6 && $0.tuning.on && $0.tuning.strength == 0.9 }, "\(said)")
        #expect(said[0].contains("all 2 recordings"))
        let r = Singing(all[0], at: 0, song: s, store: st)
        #expect(r.onPitch < 0.2 && (r.corrected?.onPitch ?? 0) > 0.95 && r.detail.contains("after pitch correction"), "\(r.onPitch) \(String(describing: r.corrected))")
        #expect(throws: AssistError.self) {
            try Changes.apply([["op": "recording", "track": "Voice", "bar": "all", "remove": true]], to: &s, Focus(), store: st)
        }
        // A place told roughly takes hold of the note beside it, and one where nobody sings is sent back.
        _ = try Changes.apply(
            [["op": "recording", "track": "Voice", "bar": 1, "tune": ["notes": "1:1.5 B2"]]], to: &s, Focus(), store: st)
        let e = s.sections.flatMap { $0.parts["v"]?.clips ?? [] }.flatMap(\.tuning.edits)
        #expect(e.count == 1 && abs(e[0].time - 0.2) < 0.03, "\(e)")
        #expect(throws: AssistError.self) {
            try Changes.apply([["op": "recording", "track": "Voice", "bar": 1, "tune": ["notes": "2:4.4 B2"]]], to: &s, Focus(), store: st)
        }
    }

    @Test func tapeStretchTakesThePitchAlong() throws {
        // An A at 120, played at 60: twice as long, an octave lower.
        let x = Self.hum([(0.1, 1.8, 69)], seconds: 2)
        let st = AudioStore()
        st.insert("f", [x])
        var s = Song(name: "s", tempo: 60)
        s.tracked = true
        s.files = [AudioFile(id: "f", name: "f", seconds: 2, channels: 1)]
        s.tracks = [Track(id: "v", name: "Loop", kind: .audio), Track(id: "master", name: "Master", kind: .master)]
        let u = s.newRecording(
            AudioClip(name: "Loop", start: 0, length: 4, takes: [Take(name: "L", file: "f", offset: 0)], tempo: 120, stretch: .instrument),
            on: "v", at: 0, name: "Loop")
        func heard() -> SungNote? {
            VoiceAnalysis.notes(VoiceAnalysis.track(Exporter.render(s, store: st, tail: 0)[0])).max {
                $0.end - $0.start < $1.end - $1.start
            }
        }
        #expect(abs((heard()?.pitch ?? 0) - 69) < 0.3)
        _ = try Changes.apply([["op": "recording", "track": "Loop", "bar": 1, "stretch": "tape"]], to: &s, Focus(), store: st)
        let n = heard()
        #expect(abs((n?.pitch ?? 0) - 57) < 0.3 && (n.map { $0.end - $0.start } ?? 0) > 3.2, "\(String(describing: n))")
        s.change(clipIn: u) { $0.tuning.transpose = 3 }
        #expect(abs((heard()?.pitch ?? 0) - 60) < 0.4)
    }

    @Test func aGrooveIsTakenFromHowSomethingWasPlayed() throws {
        // Hats whose second sixteenths come late and soft, and a straight piano that follows them.
        var s = Song(name: "s", tempo: 120)
        s.tracked = true
        s.tracks = [
            Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "808 Kit")),
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: "master", name: "Master", kind: .master),
        ]
        s.feels = FeelLibrary.all
        let u = s.newRegion(on: "d", at: 0, length: 8)!
        let i = s.sectionIndex(s.region(u)!.use.section)!
        var hats: [Hit] = []
        for k in 0..<32 {
            let late = k % 2 == 1
            hats.append(Hit(Double(k) / 4 + (late ? 0.05 : 0), velocity: late ? 0.4 : 0.8, exact: true))
        }
        let r = Rhythm(name: "Hat", length: 8, grid: 0.25, hits: hats)
        s.rhythms.append(r)
        s.sections[i].parts["d"] = Part(
            lanes: [Lane(name: "Hat", steps: [NoteStep([42])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)],
            feel: "straight")
        let st = AudioStore()
        let f = st.groove(of: u, in: s, named: "g")
        #expect(
            f?.groove.count == 16 && abs((f?.groove[0] ?? 1)) < 0.02 && abs((f?.groove[5] ?? 0) - 0.2) < 0.02,
            "\(String(describing: f?.groove))")
        #expect((f?.accents[0] ?? 0) > 1.2 && (f?.accents[1] ?? 1) < 0.8)
        // The same out of its sound.
        let x = Exporter.render(s, store: st, tail: 0)
        st.insert("f", x)
        s.files = [AudioFile(id: "f", name: "f", seconds: 4, channels: 2)]
        s.tracks.insert(Track(id: "l", name: "Loop", kind: .audio), at: 2)
        let l = s.newRecording(
            AudioClip(name: "Loop", start: 0, length: 8, takes: [Take(name: "L", file: "f", offset: 0)], tempo: 120), on: "l", at: 0,
            name: "L")
        let h = st.groove(of: l, in: s, named: "h")
        #expect(abs((h?.groove[5] ?? 0) - (h?.groove[4] ?? 0) - 0.2) < 0.06, "\(String(describing: h?.groove))")
        _ = try Changes.apply(
            [
                ["op": "notes", "track": "Keys", "bar": 1, "bars": 1, "notes": "1:1 C4 0.2, 1:1.25 D4 0.2, 1:1.5 E4 0.2, 1:1.75 F4 0.2"],
                ["op": "groove", "track": "Keys", "bar": 1, "like": "Drums"],
            ], to: &s, Focus(), store: st)
        let n = MIDIFile.read(MIDIFile.data(s))!.parts.first { $0.name.hasPrefix("Keys") }!.notes
        #expect(zip(n.map(\.start), [0, 0.3, 0.5, 0.8]).allSatisfy { abs($0 - $1) < 0.02 }, "\(n.map(\.start))")
    }
}
