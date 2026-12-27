import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

// MARK: Helpers

/// Song with one track playing one rhythm of a dry sound with an instant attack.
private func song(
    _ r: Rhythm, preset: String = "909 Kit", pitch: Int = 75, tempo: Double = 120, bars: Int = 1, feel: Feel? = nil,
    art: Articulation = Articulation(.ring), effects: [EffectSlot] = [], tail: [Track] = []
) -> Song {
    var s = Song(name: "t", tempo: tempo, key: Key(0, .major))
    s.rhythms = [r]
    if let feel { s.feels = [feel] }
    s.tracks =
        [
            Track(
                id: "t", name: "t", kind: Library.preset(preset).isDrums ? .drums : .instrument, sound: Sound(preset: preset),
                effects: effects)
        ] + tail + [Track(id: Song.masterID, name: "M", kind: .master)]
    var sec = Section(id: "s", name: "s", bars: bars)
    sec.parts["t"] = Part(lanes: [Lane(steps: [NoteStep([pitch])], rhythm: r.id, articulation: art, follow: .off)], feel: feel?.id)
    s.sections = [sec]
    s.arrangement = [SectionUse(id: "u", section: "s")]
    return s
}
/// Samples where the signal rises out of silence.
private func onsets(_ x: [Float], quiet: Int = 1500, level: Float = 1e-4) -> [Int] {
    var out: [Int] = []
    var silent = quiet
    for (i, v) in x.enumerated() {
        if abs(v) > level {
            if silent >= quiet { out.append(i) }
            silent = 0
        } else {
            silent += 1
        }
    }
    return out
}
private final class Player {
    let r = Renderer(), c = Compiler(store: AudioStore())
    var l: [Float] = []
    func load(_ s: Song, _ o: CompileOptions = CompileOptions()) { r.publish(c.compile(s, o)) }
    func run(_ n: Int, block: Int = 512) {
        var a = [Float](repeating: 0, count: n)
        var b = a
        var at = 0
        a.withUnsafeMutableBufferPointer { p in
            b.withUnsafeMutableBufferPointer { q in
                while at < n {
                    let m = min(block, n - at)
                    r.render(p.baseAddress! + at, q.baseAddress! + at, m)
                    at += m
                }
            }
        }
        l += a
    }
}

@Suite struct TimingTests {
    @Test(arguments: [(120.0, 512), (93.7, 480), (174, 64), (61.3, 1000), (140, 37)]) func notesStartOnTheirSample(
        tempo: Double, block: Int
    ) {
        let r = Rhythm(name: "r", length: 4, grid: 0.25, hits: [0, 0.75, 1.5, 2.25, 3.5].map { Hit($0) })
        let p = Player()
        p.load(song(r, tempo: tempo))
        p.r.commands.push(Command(.play, 0))
        p.run(Int(4 * 60 / tempo * engineRate), block: block)
        // The clave's own first audible sample is a constant; measure against a note at zero.
        let got = onsets(p.l)
        let want = r.hits.map { Int(($0.time * 60 / tempo * engineRate).rounded()) }
        #expect(got.count == want.count, "\(got)")
        for (g, w) in zip(got, want) { #expect(abs(g - got[0] - w) <= 1, "want \(w), got \(g - got[0])") }
        #expect(got[0] <= 2)
    }
    @Test func panningBothSidesLosesNothing() throws {
        // A stereo sound with something else on each side, panned all the way.
        func out(_ whole: Bool?) -> [[Float]] {
            var s = Song(name: "t", tempo: 120)
            var t = Track(id: "v", name: "v", kind: .audio, volume: 0, pan: 1)
            t.panWhole = whole
            s.tracks = [t, Track(id: Song.masterID, name: "M", kind: .master)]
            s.tracked = true
            var x = Section(name: "a", bars: 1)
            x.track = "v"
            x.parts["v"] = Part(clips: [
                AudioClip(name: "c", start: 0, length: 4, takes: [Take(name: "1", file: "f", offset: 0)], tempo: 120, stretch: .off)
            ])
            s.sections = [x]
            s.arrangement = [SectionUse(section: x.id, at: 0)]
            let store = AudioStore()
            func tone(_ hz: Double) -> [Float] { (0..<96000).map { Float(sin(Double($0) * hz * 2 * .pi / 48000) * 0.2) } }
            store.insert("f", [tone(300), tone(3000)])
            return Exporter.render(s, store: store, tail: 0)
        }
        func level(_ x: [Float], _ hz: Double) -> Double { MoreEffectTests.level(x[20000..<60000], hz) }
        let one = out(nil)
        let both = out(true)
        #expect(level(one[1], 300) < 0.005 && level(one[1], 3000) > 0.15)
        #expect(level(both[1], 300) > 0.15 && level(both[1], 3000) > 0.15)
        #expect(level(both[0], 300) < 0.005 && level(both[0], 3000) < 0.005)
    }
    @Test func swingAndPushReachTheAudio() {
        let r = Rhythm(name: "r", pattern: "xxxx............")!
        let base = Player()
        base.load(song(r, tempo: 60))
        base.r.commands.push(Command(.play, 0))
        base.run(96000)
        let f = Player()
        f.load(song(r, tempo: 60, feel: Feel(id: "f", name: "", swing: 66, push: 10)))
        f.r.commands.push(Command(.play, 0))
        f.run(96000)
        let a = onsets(base.l)
        let b = onsets(f.l)
        #expect(a.count == 4 && b.count == 4)
        #expect(abs(b[0] - a[0] - 480) <= 1)
        #expect(abs(b[1] - a[0] - 480 - Int(0.33 * 48000)) <= 1)
        #expect(abs(b[2] - a[2] - 480) <= 1)
    }
    @Test func loopIsSeamless() {
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        let p = Player()
        // 100.1 bpm makes the loop length fall between samples.
        p.load(song(r, tempo: 100.1), CompileOptions(scope: .section("s", use: nil), loop: 0...4))
        p.r.commands.push(Command(.play, 0))
        p.run(48000 * 12)
        let o = onsets(p.l)
        let beat = 60 / 100.1 * engineRate
        let loop = Int((beat * 4).rounded())
        #expect(o.count >= 19)
        for (i, g) in o.enumerated() { #expect(abs(g - o[0] - (i / 4 * loop + Int((Double(i % 4) * beat).rounded()))) <= 1) }
    }
    @Test func editsWhilePlayingNeverShiftTime() {
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        let p = Player()
        var s = song(r, bars: 4)
        p.load(s)
        p.r.commands.push(Command(.play, 0))
        for k in 0..<40 {
            p.run(3001, block: 333)
            s.tracks[0].volume = -Double(k % 3)
            s.rhythms[0].name = "\(k)"
            p.load(s)
        }
        for (i, g) in onsets(p.l).enumerated() { #expect(abs(g - onsets(p.l)[0] - i * 24000) <= 1) }
    }
    @Test func tempoChangeKeepsTheBeat() {
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        let p = Player()
        var s = song(r, bars: 4)
        p.load(s)
        p.r.commands.push(Command(.play, 0))
        p.run(36000)
        s.tempo = 60
        p.load(s)
        p.run(100000)
        let o = onsets(p.l)
        #expect(abs(o[1] - 24000 - o[0]) <= 1)
        #expect(abs(o[2] - o[0] - (36000 + 24000)) <= 2, "\(o)")  // half a beat left, now twice as long
    }
    @Test func sectionsCanChangeTempo() {
        var s = song(Rhythm(name: "r", pattern: "x...x...x...x...")!)
        var u = SectionUse(id: "v", section: "s")
        u.variation.tempo = 60
        s.arrangement.append(u)
        let o = onsets(Exporter.render(s, store: AudioStore(), tail: 1)[0])
        #expect(o.count == 8)
        #expect(abs(o[4] - o[0] - 96000) <= 1)
        #expect(abs(o[5] - o[4] - 48000) <= 1)
    }
    @Test func noteLengthsAreExact() {
        // An organ-like sound with instant release: the end of the note is audible to within its release.
        let r = Rhythm(name: "r", pattern: "x...............")!
        var s = song(r, preset: "Pure Sub", pitch: 60, tempo: 60, art: Articulation(.short, amount: 0.5))
        s.tracks[0].sound!.params = ["ampR": 0.005, "ampA": 0.0005, "sub": 0]
        let x = Exporter.render(s, store: AudioStore(), tail: 1)[0]
        let last = x.lastIndex { abs($0) > 1e-3 }!
        #expect(abs(last - 24000) < 400, "\(last)")
    }
    @Test func countInDelaysTheSongByWholeBeats() {
        let r = Rhythm(name: "r", pattern: "x...............")!
        let p = Player()
        p.load(song(r))
        p.r.commands.push(Command(.clickGain, 0))
        p.r.commands.push(Command(.play, 0, 4))
        p.run(130000)
        let o = onsets(p.l)
        #expect(o.count == 1)
        #expect(abs(o[0] - 96000) <= 2)
    }
    @Test func metronomeClicksOnTheBeat() {
        let p = Player()
        p.load(song(Rhythm(name: "r", length: 4)))
        p.r.commands.push(Command(.metronome, 1))
        p.r.commands.push(Command(.play, 0))
        p.run(96000)
        let o = onsets(p.l, quiet: 6000)
        #expect(o.count == 4)
        for (i, g) in o.enumerated() { #expect(abs(g - o[0] - i * 24000) <= 2) }
    }
    /// In 7/8 a bar is three and a half quarter notes. Counted in quarters, every second bar line went by without a click.
    @Test func metronomeFollowsTheTimeSignature() {
        for (top, bottom) in [(7, 8), (6, 8), (3, 4), (5, 4), (12, 8)] {
            let p = Player()
            var s = song(Rhythm(name: "r", length: 4))
            s.setMeter(top, bottom)
            let beat = 96_000 / bottom
            p.load(s)
            p.r.commands.push(Command(.metronome, 1))
            p.r.commands.push(Command(.play, 0))
            p.run(beat * top * 3)
            let o = onsets(p.l, quiet: 3000)
            #expect(o.count == top * 3, "\(top)/\(bottom): \(o.count) clicks")
            for (i, g) in o.enumerated() { #expect(abs(g - o[0] - i * beat) <= 2, "\(top)/\(bottom), click \(i)") }
            // The first of every bar is the high one.
            func high(_ at: Int) -> Bool {
                var n = 0
                for i in at..<min(p.l.count - 1, at + 960) where p.l[i] <= 0 && p.l[i + 1] > 0 { n += 1 }
                return n > 34
            }
            for (i, g) in o.enumerated() { #expect(high(g) == (i % top == 0), "\(top)/\(bottom), click \(i)") }
        }
    }
    /// A bar of 4/4, one of 7/8, then 3/4: the count begins again at every change, also where it falls between two beats.
    @Test func metronomeCountsAcrossChanges() {
        let p = Player()
        var s = song(Rhythm(name: "r", length: 4)).toTracks()
        s.meterTrack = [MeterChange(beat: 4, top: 7, bottom: 8), MeterChange(beat: 7.5, top: 3, bottom: 4)]
        p.load(s)
        p.r.commands.push(Command(.metronome, 1))
        p.r.commands.push(Command(.play, 0))
        p.run(24000 * 14)
        let o = onsets(p.l, quiet: 3000)
        let want = [0, 1, 2, 3] + (0..<7).map { 4 + Double($0) / 2 } + (0..<6).map { 7.5 + Double($0) }
        #expect(o.count >= want.count, "\(o.count) clicks")
        for (g, w) in zip(o, want) { #expect(abs(g - o[0] - Int(w * 24000)) <= 2, "beat \(w)") }
        func high(_ at: Int) -> Bool {
            (at..<min(p.l.count - 1, at + 960)).filter { p.l[$0] <= 0 && p.l[$0 + 1] > 0 }.count > 34
        }
        let first: Set<Double> = [0, 4, 7.5, 10.5]
        for (g, w) in zip(o, want) { #expect(high(g) == first.contains(w), "beat \(w)") }
    }
    @Test func lookaheadOnOneTrackDoesNotShiftIt() {
        // Same hit on two tracks, one through a limiter: they must still land together.
        let r = Rhythm(name: "r", pattern: "x...............")!
        var s = song(r)
        var t2 = s.tracks[0]
        t2.id = "t2"
        t2.effects = [EffectSlot("limiter")]
        s.tracks.insert(t2, at: 1)
        s.sections[0].parts["t2"] = s.sections[0].parts["t"]
        func at(_ mute: Int) -> Int {
            var q = s
            q.tracks[mute].mute = true
            return onsets(Exporter.render(q, store: AudioStore(), tail: 1)[0])[0]
        }
        #expect(at(0) == at(1))
    }
    @Test func versionsSwitchAtTheSamePosition() {
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        let p = Player()
        let a = song(r, bars: 4)
        var b = a
        b.tracks[0].sound = Sound(preset: "8-bit Kit")
        p.load(a, CompileOptions(slot: 0))
        p.r.commands.push(Command(.play, 0))
        p.run(60000)
        p.load(b, CompileOptions(slot: 1))
        p.run(60000)
        p.load(a, CompileOptions(slot: 0))
        p.run(40000)
        let o = onsets(p.l, quiet: 900)
        #expect(o.contains { abs($0 - o[0] - 120000) <= 2 })
    }
    @Test func beatMapInverts() {
        let m = TempoMap([(0, 120), (8, 90), (16, 140)])
        for b in stride(from: 0.0, to: 30, by: 0.37) { #expect(abs(m.beat(m.sample(b)) - b) < 1e-9) }
    }
}

// Counts heap activity on the current thread.
nonisolated(unsafe) private var watched: pthread_t?
nonisolated(unsafe) private var allocations = 0
private typealias Logger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

@Suite(.serialized) struct RealTimeTests {
    @Test func audioThreadNeverAllocates() {
        let songs = ["Trap", "House", "Rock", "Cinematic", "Neo-soul", "Jazz trio", "Lo-fi", "Drum & bass"].map { n in
            Library.song(Starter.all.first { $0.name == n }!)
        }
        let slot = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")!.assumingMemoryBound(to: Logger?.self)
        let l = allocate(512)
        let r = allocate(512)
        for s in songs {
            let p = Player()
            p.load(s)
            p.r.commands.push(Command(.play, 0))
            p.run(4096)
            for t in s.tracks where t.kind == .instrument {
                p.r.play(live: NoteEvent(kind: .on, pitch: 64, value: 0.8), track: t.id, host: 0)
            }
            p.load(s)  // adopt a new plan while watched
            allocations = 0
            watched = pthread_self()
            slot.pointee = { _, _, _, _, _, _ in if let w = watched, pthread_equal(pthread_self(), w) != 0 { allocations += 1 } }
            for _ in 0..<1500 {
                p.r.render(l, r, 512)
                while p.r.master.pop() != nil {}
            }
            slot.pointee = nil
            watched = nil
            #expect(allocations == 0, "\(s.name): \(allocations) heap calls")
        }
    }
    @Test func everyEffectIsAllocationFreeAndStable() {
        let slot = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")!.assumingMemoryBound(to: Logger?.self)
        let l = allocate(64)
        let r = allocate(64)
        var nz = Noise(5)
        for k in EffectKind.all {
            for corner in 0..<5 {
                let e = k.make(k)
                var v: [String: Float] = [:]
                for s in k.specs { v[s.id] = corner == 0 ? s.def : corner == 1 ? s.min : corner == 2 ? s.max : s.value(nz.unit()) }
                e.params.apply(v)
                var peak: Float = 0
                allocations = 0
                watched = pthread_self()
                slot.pointee = { _, _, _, _, _, _ in if let w = watched, pthread_equal(pthread_self(), w) != 0 { allocations += 1 } }
                for b in 0..<1500 {
                    for i in 0..<64 {
                        let x = b < 700 ? nz.next() * 0.5 : 0
                        l[i] = x
                        r[i] = b < 700 ? nz.next() * 0.5 : 0
                    }
                    e.params.smooth()
                    e.process(l, r, 64, FXContext(tempo: 120, beat: Double(b) * 64 / 24000, playing: true))
                    for i in 0..<64 {
                        peak = max(peak, abs(l[i]))
                        if !l[i].isFinite || !r[i].isFinite { peak = .infinity }
                    }
                }
                slot.pointee = nil
                watched = nil
                #expect(allocations == 0, "\(k.id)")
                #expect(peak < 60, "\(k.id) corner \(corner): \(peak)")
            }
        }
    }
    @Test func ringKeepsOrderAcrossThreads() {
        let q = Ring<Int>(capacity: 64)
        let n = 200_000
        nonisolated(unsafe) var ok = true
        let t = Thread {
            var i = 0
            while i < n { if q.push(i) { i += 1 } }
        }
        t.start()
        var want = 0
        while want < n {
            if let v = q.pop() {
                if v != want {
                    ok = false
                    break
                }
                want += 1
            }
        }
        #expect(ok)
    }
}

@Suite struct SoundTests {
    @Test func everySoundPlaysAndStops() {
        let list = Library.presets
        let bad = UnsafeMutablePointer<String?>.allocate(capacity: list.count)
        bad.initialize(repeating: nil, count: list.count)
        nonisolated(unsafe) let o = bad
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let p = list[i]
            let x = Exporter.render(
                song(Rhythm(name: "r", pattern: "x...............")!, preset: p.name, pitch: p.isDrums ? 36 : p.center, effects: p.effects),
                store: AudioStore(), tail: 14)
            let pk = x[0].map(abs).max()!
            let late = 96000 + 12 * 48000
            let end = x[0].count > late ? x[0][late...].map(abs).max()! : 0  // exports drop trailing silence
            if !(pk > 0.01) {
                o[i] = "\(p.name) is silent (\(pk))"
            } else if !(pk < 2) {
                o[i] = "\(p.name) is too loud (\(pk))"
            } else if end > 0.003 {
                o[i] = "\(p.name) never stops (\(end))"
            }
        }
        for i in 0..<list.count {
            let b = bad[i]
            #expect(b == nil, "\(b ?? "")")
        }
        #expect(Set(list.map(\.name)).count == list.count)
    }
    @Test func pitchedSoundsAreInTune() {
        let skip: Set = ["Singing Bowl", "Church Bell", "Gamelan"]
        let pick = Library.presets.filter {
            !$0.isDrums && !skip.contains($0.name)
                && ["Keys", "Guitars", "Strings", "Winds", "Brass", "Voices", "Leads"].contains($0.category)
        }
        let jobs = pick.flatMap { p in [p.center - 5, p.center + 7].filter { $0 < 84 }.map { (p, $0) } }  // the detector reads up to about C6
        let off = UnsafeMutablePointer<Float?>.allocate(capacity: jobs.count)
        off.initialize(repeating: nil, count: jobs.count)
        nonisolated(unsafe) let o = off
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let (p, n) = jobs[i]
            let x = Exporter.render(
                song(Rhythm(name: "r", pattern: "x---------------")!, preset: p.name, pitch: n, tempo: 60, art: Articulation(.legato)),
                store: AudioStore(), tail: 0)[0]
            let f = VoiceAnalysis.track(x).midi.dropFirst(80).prefix(300).filter { $0 > 0 }.sorted()
            guard f.count > 60 else { return }
            var c = (f[f.count / 2] - Float(n)) * 100
            c -= (c / 1200).rounded() * 1200
            o[i] = c
        }
        for (i, j) in jobs.enumerated() { if let c = off[i] { #expect(abs(c) < 20, "\(j.0.name) at \(j.1): \(c) cents") } }
        #expect((0..<jobs.count).filter { off[$0] != nil }.count > jobs.count / 2)
    }
    @Test func startersUseRealSounds() {
        for st in Starter.all {
            for t in st.song().tracks {
                if let s = t.sound { #expect(Library.exists(s.preset), "\(st.name): \(s.preset)") }
                for e in t.effects { #expect(EffectKind.find(e.type) != nil) }
            }
        }
        for p in Library.presets {
            let ids = Set(p.specs.map(\.id))
            for k in p.params.keys { #expect(ids.contains(k), "\(p.name): \(k)") }
            for m in p.macros { for t in m.targets { #expect(ids.contains(t.param), "\(p.name) \(m.name): \(t.param)") } }
            for e in p.effects {
                let k = EffectKind.find(e.type)!
                for q in e.params.keys { #expect(k.specs.contains { $0.id == q }, "\(p.name) \(e.type).\(q)") }
            }
        }
    }
    @Test func macrosRestAtThePreset() {
        for p in Library.presets {
            var s = Sound(preset: p.name)
            let a = p.resolve(s)
            for i in p.macros.indices { s.macros[i] = Double(p.macroDefault(i, s)) }
            let b = p.resolve(s)
            for (k, v) in a { #expect(abs(v - b[k]!) <= max(0.51, abs(v) * 0.01), "\(p.name).\(k)") }
        }
    }
    @Test func liveNotesHoldUntilReleased() {
        let p = Player()
        p.load(song(Rhythm(name: "r"), preset: "Jazz Organ"))
        p.run(512)
        p.r.play(live: NoteEvent(kind: .on, pitch: 60, value: 0.8), track: "t", host: 0)
        p.run(96000)
        #expect(p.l.suffix(2000).map(abs).max()! > 0.01)
        p.r.play(live: NoteEvent(kind: .off, pitch: 60), track: "t", host: 0)
        p.run(96000)
        #expect(p.l.suffix(2000).map(abs).max()! < 0.001)
    }
    @Test func pedalSustains() {
        let p = Player()
        p.load(song(Rhythm(name: "r"), preset: "Jazz Organ"))
        p.run(512)
        for e in [NoteEvent(kind: .sustain, value: 1), NoteEvent(kind: .on, pitch: 60, value: 0.8)] {
            p.r.play(live: e, track: "t", host: 0)
        }
        p.run(9600)
        p.r.play(live: NoteEvent(kind: .off, pitch: 60), track: "t", host: 0)
        p.run(48000)
        #expect(p.l.suffix(2000).map(abs).max()! > 0.01)
        p.r.play(live: NoteEvent(kind: .sustain, value: 0), track: "t", host: 0)
        p.run(96000)
        #expect(p.l.suffix(2000).map(abs).max()! < 0.001)
    }
}

@Suite struct MixTests {
    let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
    private func peak(_ s: Song, _ ch: Int = 0) -> Float { Exporter.render(s, store: AudioStore(), tail: 1)[ch].map(abs).max()! }
    @Test func faderPanMuteSolo() {
        var s = song(r)
        let a = peak(s)
        s.tracks[0].volume = -6
        #expect(abs(peak(s) / a - 0.501) < 0.02)
        s.tracks[0].volume = 0
        let b = peak(s, 1)
        s.tracks[0].pan = 1
        #expect(peak(s, 0) < 0.001)
        #expect(abs(peak(s, 1) - b) < b * 0.02)
        s.tracks[0].pan = 0
        s.tracks[0].mute = true
        #expect(peak(s) == 0)
        s.tracks[0].mute = false
        var o = s.tracks[0]
        o.id = "o"
        o.solo = true
        s.tracks.insert(o, at: 1)
        #expect(peak(s) == 0)
    }
    @Test func sendsReachBuses() {
        var s = song(
            r, tail: [Track(id: "b", name: "b", kind: .bus, effects: [EffectSlot("delay", ["mix": 1, "time": 8, "feedback": 0])])])
        s.rhythms[0] = Rhythm(id: r.id, name: "one", pattern: "x...............")!
        #expect(onsets(Exporter.render(s, store: AudioStore(), tail: 1)[0]).count == 1)
        s.tracks[0].sends["b"] = 0
        #expect(onsets(Exporter.render(s, store: AudioStore(), tail: 1)[0]).count >= 2)
        s.tracks[0].sends = [:]
        s.tracks[0].output = "b"
        let o = onsets(Exporter.render(s, store: AudioStore(), tail: 1)[0])
        #expect(o.count == 1 && o[0] > 20000)
    }
    @Test func automationMovesTheFader() {
        var s = song(Rhythm(name: "r", pattern: "x---------------")!, preset: "Pure Sub", pitch: 60, art: Articulation(.legato))
        s.sections[0].parts["t"]!.automation = [
            AutomationLane(target: "volume", points: [AutomationPoint(0, 60.0 / 72), AutomationPoint(4, 30.0 / 72)])
        ]
        let x = Exporter.render(s, store: AudioStore(), tail: 0)[0]
        func rms(_ a: Int) -> Float { sqrt(x[a..<a + 4800].reduce(0) { $0 + $1 * $1 } / 4800) }
        let d = 20 * log10(rms(88000) / rms(8000))
        #expect(abs(d + 25) < 1.5, "\(d)")
    }
    @Test func macroAutomationReachesTheSound() {
        var s = song(Rhythm(name: "r", pattern: "x---------------")!, preset: "Saw Lead", pitch: 48, art: Articulation(.legato))
        s.sections[0].parts["t"]!.automation = [
            AutomationLane(target: "macro.0", points: [AutomationPoint(0, 0.1), AutomationPoint(4, 1)])
        ]
        let x = Exporter.render(s, store: AudioStore(), tail: 0)[0]
        func hf(_ a: Int) -> Float { (a..<a + 4800).reduce(0) { $0 + abs(x[$1] - x[$1 - 1]) } }
        #expect(hf(85000) > hf(9000) * 3)
    }
    @Test func sidechainDucks() {
        var s = song(Rhythm(name: "r", pattern: "X...............")!, pitch: 36)
        let q = Rhythm(name: "long", pattern: "x---------------")!
        s.rhythms.append(q)
        s.tracks.insert(
            Track(
                id: "p", name: "p", kind: .instrument, sound: Sound(preset: "Pure Sub"),
                effects: [EffectSlot("comp", ["threshold": -40, "ratio": 20, "attack": 0.001, "release": 0.1], sidechain: "t")]), at: 1)
        s.sections[0].parts["p"] = Part(lanes: [Lane(steps: [NoteStep([60])], rhythm: q.id, follow: .off)])
        let x = Exporter.render(s, store: AudioStore(), stem: "p", tail: 0)[0]
        func rms(_ a: Int) -> Float { sqrt(x[a..<a + 2400].reduce(0) { $0 + $1 * $1 }) }
        #expect(rms(3000) < rms(80000) * 0.4)
    }
    @Test func limiterHoldsItsCeiling() {
        var s = song(r, pitch: 36)
        s.tracks[1].effects = [EffectSlot("limiter", ["gain": 20, "ceiling": -3])]
        let p = peak(s)
        #expect(p <= pow(10, -3.0 / 20) + 1e-4)
        #expect(p > 0.6)
    }
    @Test func loudnessMeterMatchesTheStandard() {
        // A 997 Hz sine at −23 dBFS in both channels reads −23 LUFS.
        let a = Float(pow(10, -23.0 / 20))
        let x = (0..<480_000).map { a * sin(Float($0) * 2 * .pi * 997 / 48000) }
        #expect(abs(Exporter.measure([x, x]).integrated + 23) < 0.15)
    }
    @Test func exportHitsLoudnessTarget() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(newID() + ".wav")
        defer { try? FileManager.default.removeItem(at: u) }
        var o = ExportOptions()
        o.loudness = -14
        let st = Library.song(Starter.all.first { $0.name == "House" }!)
        let m = try Exporter.export(st, store: AudioStore(), to: u, o)
        #expect(abs(m.integrated + 14) < 0.5, "\(m)")
        #expect(m.peak <= -0.99)
        let back = try AudioFiles.read(u)
        #expect(back.channels.count == 2)
        #expect(abs(Exporter.measure(back.channels).integrated + 14) < 0.5)
    }
    @Test func allFormatsWrite() throws {
        let x = (0..<48000).map { sin(Float($0) * 0.05) * 0.5 }
        // MP3 goes through an encoder of its own: `FinishTests`.
        for f in AudioFiles.Format.here where f != .mp3 {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(newID() + "." + f.ext)
            defer { try? FileManager.default.removeItem(at: u) }
            try AudioFiles.write([x, x], to: u, format: f)
            let r = try AudioFiles.read(u)
            #expect(abs(r.seconds - 1) < 0.1, "\(f)")
            #expect(abs(r.channels[0].map(abs).max()! - 0.5) < 0.03, "\(f)")
        }
    }
}

@Suite struct AudioClipTests {
    static func sing(_ notes: [(Double, Double)]) -> [Float] {  // (midi, seconds), a buzzy voice-like tone
        var out: [Float] = []
        var ph = 0.0
        for (m, d) in notes {
            let n = Int(d * engineRate)
            for i in 0..<n {
                ph += Pitch.frequency(m) / engineRate
                var v = 0.0
                for h in 1...12 { v += sin(2 * .pi * ph * Double(h)) / Double(h) }
                let e = min(1, Double(min(i, n - i)) / 480)
                out.append(Float(v * 0.25 * e))
            }
        }
        return out
    }
    static func clip(_ x: [Float], tempo: Double = 120, stretch: AudioClip.Stretch = .instrument, _ store: AudioStore) -> AudioClip {
        store.insert("f", [x])
        return AudioClip(
            id: "c", name: "c", start: 0, length: Double(x.count) / engineRate * tempo / 60,
            takes: [Take(id: "a", name: "a", file: "f", offset: 0)], tempo: tempo, stretch: stretch)
    }
    static func out(_ c: AudioClip, _ store: AudioStore, tempo: Double = 120, feel: Feel? = nil, key: Key = Key(0, .major)) -> [Float] {
        let d = store.ready(AudioStore.Job(clip: c, tempo: tempo, feel: feel, chords: [], key: key, startInSection: 0), wait: true)!
        return Array(UnsafeBufferPointer(start: d.l, count: d.count))
    }

    @Test func detectsPitch() {
        let t = VoiceAnalysis.track(Self.sing([(57, 0.5), (60.4, 0.5), (69, 0.5)]))
        let n = VoiceAnalysis.notes(t)
        #expect(n.count == 3, "\(n)")
        for (a, b) in zip(n, [57, 60.4, 69]) { #expect(abs(a.pitch - b) < 0.12, "\(a.pitch)") }
    }
    @Test func correctionLandsOnTheNote() {
        let s = AudioStore()
        var c = Self.clip(Self.sing([(60.4, 0.8), (63.7, 0.8), (67.35, 0.8)]), stretch: .voice, s)
        c.tuning.on = true
        c.tuning.strength = 1
        c.tuning.glide = 5
        let n = VoiceAnalysis.notes(VoiceAnalysis.track(Self.out(c, s)))
        #expect(n.count == 3, "\(n)")
        for (a, b) in zip(n, [60.0, 64, 67]) { #expect(abs(a.pitch - b) < 0.12, "\(a.pitch) vs \(b)") }
        c.tuning.edits = [PitchEdit(time: 0, pitch: 62)]
        let m = VoiceAnalysis.notes(VoiceAnalysis.track(Self.out(c, s)))
        #expect(abs(m[0].pitch - 62) < 0.15, "\(m)")
        // A note moved by hand arrives where it was put, however gently the rest is corrected.
        for a in [0.8, 0.3, 0] {
            c.tuning.strength = a
            let m = VoiceAnalysis.notes(VoiceAnalysis.track(Self.out(c, s)))
            #expect(abs(m[0].pitch - 62) < 0.15, "at \(a) it's at \(m[0].pitch)")
        }
    }
    @Test func stretchKeepsPitchAndChangesLength() {
        for mode in [AudioClip.Stretch.voice, .instrument] {
            let s = AudioStore()
            let c = Self.clip(Self.sing([(60, 2)]), tempo: 120, stretch: mode, s)
            let x = Self.out(c, s, tempo: 90)
            #expect(abs(Double(x.count) / engineRate - 2 * 120 / 90) < 0.01)
            let n = VoiceAnalysis.notes(VoiceAnalysis.track(x))
            #expect(abs((n.max { $0.end - $0.start < $1.end - $1.start })!.pitch - 60) < 0.15, "\(mode)")
        }
    }
    @Test func feelTightensAudio() {
        // Clicks played loosely around 8th notes at 120 bpm (0.25 s apart).
        var x = [Float](repeating: 0, count: 96000)
        var nz = Noise(3)
        let at = [0.02, 0.29, 0.47, 0.78, 1.03, 1.22]
        for t in at {
            let a = Int(t * engineRate)
            for i in 0..<1800 { x[a + i] += nz.next() * exp(-Float(i) / 350) * 0.8 }
        }
        #expect(VoiceAnalysis.onsets(x).count == at.count, "\(VoiceAnalysis.onsets(x))")
        let s = AudioStore()
        var c = Self.clip(x, s)
        c.useFeel = true
        let o = VoiceAnalysis.onsets(Self.out(c, s, feel: Feel(id: "f", name: "", grid: 0.5)))
        for g in o.dropFirst() { #expect(abs(g - (g / 0.25).rounded() * 0.25) < 0.012, "\(o)") }
    }
    @Test func recordingsPlayBackExactlyWhereTheyWere() {
        let s = AudioStore()
        var x = [Float](repeating: 0, count: 60000)
        x[0] = 0.9
        x[24000] = 0.9
        s.insert("f", [x])
        var sg = song(Rhythm(name: "r", length: 4))
        sg.tracks[0].kind = .audio
        sg.tracks[0].sound = nil
        var c = AudioClip(name: "c", start: 1, length: 2, takes: [Take(name: "a", file: "f", offset: 0)], tempo: 120)
        c.fadeIn = 0
        c.fadeOut = 0
        sg.sections[0].parts["t"] = Part(clips: [c])
        let y = Exporter.render(sg, store: s, tail: 0)[0]
        let hits = y.indices.filter { abs(y[$0]) > 0.5 }
        #expect(hits == [24000, 48000])
    }
    @Test func loopPassesAlign() {
        // Recording began 0.5 s before the loop was heard; three and a bit passes of 2 s.
        let p = Alignment.passes(firstSample: 10, heardStart: 10.5, duration: 6.8, passLength: 2, looping: true)
        #expect(p == [0.5, 2.5, 4.5])
        #expect(Alignment.passes(firstSample: 10, heardStart: 10.5, duration: 7.3, passLength: 2, looping: true).count == 4)
        #expect(
            Alignment.passes(firstSample: 10, heardStart: 10.2, duration: 5, passLength: 0, looping: false)[0].rounded(toPlaces: 3) == 0.2)
    }
    @Test func delayIsMeasuredThroughNoise() {
        let r = Rhythm(name: "r", pattern: "x...x...x...x...")!
        let ref = Exporter.render(song(r), store: AudioStore(), tail: 0)[0]
        var nz = Noise(9)
        for d in [-1500, 0, 437, 2600] {
            let x = ref.indices.map { i -> Float in
                let k = i - d
                return (k >= 0 && k < ref.count ? ref[k] * 0.1 : 0) + nz.next() * 0.01
            }
            let l = Alignment.lag(x, ref)
            #expect(l != nil && abs(l! * engineRate - Double(d)) < 10, "\(d): \(l ?? 9)")
        }
        #expect(Alignment.lag(ref.map { _ in nz.next() * 0.1 }, ref) == nil)
    }
    @Test func compCrossfadesWithoutGaps() {
        let s = AudioStore()
        s.insert("a", [[Float](repeating: 0.5, count: 96000)])
        s.insert("b", [[Float](repeating: 0.5, count: 96000)])
        var c = AudioClip(
            name: "c", start: 0, length: 4,
            takes: [Take(id: "a", name: "", file: "a", offset: 0), Take(id: "b", name: "", file: "b", offset: 0)], tempo: 120)
        c.choose(take: "a", from: 1, to: 2)
        let x = s.flatten(c)[0]
        #expect(x.count == 96000)
        #expect(x.allSatisfy { $0 > 0.49 && $0 < 0.72 })
    }
    @Test func recordedKitsShareTheirHits() {
        let kits = Presets.kits.filter(\.recorded)
        #expect(kits.count > 2)
        for k in kits + kits {
            let r = KitCache.shared.get(k)
            for p in k.pads { #expect(r.layers[p.pitch]?.first?.isEmpty == false, "\(k.name) \(p.name)") }
            #expect(r.layers[36]!.count > 1, "\(k.name) uses the recorded kick")
        }
    }
    @Test func ownSampleReplacesOneDrum() {
        let st = AudioStore()
        st.insert("mine", [[Float](repeating: 0, count: 4800) + (0..<24000).map { sin(Float($0) * 0.2) * 0.1 }])
        var s = song(Rhythm(name: "r", pattern: "x...............")!, pitch: 36)
        let kit = Exporter.render(s, store: st, tail: 0)[0]
        s.tracks[0].sound?.pads = [36: "mine"]
        let own = Exporter.render(s, store: st, tail: 0)[0]
        #expect(kit != own)
        #expect(own[..<2000].map(abs).max()! > 0.2, "leading silence is skipped and quiet files are raised")
        s.sections[0].parts["t"]!.lanes[0].steps = [NoteStep([38])]
        let other = Exporter.render(s, store: st, tail: 0)[0]
        s.tracks[0].sound?.pads = nil
        #expect(other == Exporter.render(s, store: st, tail: 0)[0])
    }
    @Test func samplerPlaysSlices() {
        let s = AudioStore()
        var x = [Float](repeating: 0, count: 48000)
        for i in 0..<24000 {
            x[i] = 0.2
            x[i + 24000] = 0.6
        }
        s.insert("f", [x])
        let r = Rhythm(name: "r", pattern: "x...............")!
        var sg = song(r, pitch: 37)
        sg.tracks[0].kind = .instrument
        sg.tracks[0].sound = Sound(preset: "Your audio", sampler: SamplerSource(file: "f", slices: [0, 0.5]))
        let p = Exporter.render(sg, store: s, tail: 0)[0].map(abs).max()!
        #expect(p > 0.3)
    }
}
extension Double {
    fileprivate func rounded(toPlaces n: Int) -> Double {
        let m = pow(10, Double(n))
        return (self * m).rounded() / m
    }
}
