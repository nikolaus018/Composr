import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

private func db(_ x: some Collection<Float>) -> Double {
    10 * log10(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(1, x.count)) + 1e-12)
}
/// How much of one frequency there is, in dB.
private func level(_ x: [Float], _ hz: Double, _ r: Range<Int>) -> Double {
    var a = 0.0
    var b = 0.0
    for i in r {
        let p = Double(i) * hz * 2 * .pi / engineRate
        a += Double(x[i]) * cos(p)
        b += Double(x[i]) * sin(p)
    }
    return 10 * log10((a * a + b * b) * 4 / pow(Double(r.count), 2) + 1e-12)
}
/// A made-up singer: a buzzing source through three formants. `tune` is a note for every beat of half a second, 0 is a pause.
func singer(_ tune: [Double], gap: Double = 0.08, formants: [Float] = [620, 1180, 2600], late: (Int) -> Double = { _ in 0 }) -> [Float] {
    let n = Int((Double(tune.count) * 0.5 + 0.6) * engineRate)
    var ph = 0.0
    var f = formants.map { h in
        var s = SVF()
        s.set(h, 6)
        return s
    }
    var out = [Float](repeating: 0, count: n)
    for i in 0..<n {
        let t = Double(i) / engineRate
        var v: Float = 0
        for k in Int(t / 0.5) - 1...Int(t / 0.5) + 1 where tune.indices.contains(k) && tune[k] > 0 {
            let s = t - Double(k) * 0.5 - late(k)
            let long = 0.5 - gap
            if s >= 0, s < long {
                ph += Pitch.frequency(tune[k]) / engineRate
                ph -= ph.rounded(.down)
                v = Float(1 - 2 * ph) * 0.3 * Float(min(1, s / 0.01) * min(1, (long - s) / 0.03))
            }
        }
        var y: Float = v * 0.12
        for q in f.indices { y += f[q].tick(v).bp * (0.6 / Float(q + 1)) }
        out[i] = y
    }
    return out
}
private func run(_ id: String, _ v: [String: Float], _ x: [Float], chord: UInt16 = 0, side: [Float]? = nil) -> ([Float], [Float]) {
    let k = EffectKind.find(id)!
    let e = k.make(k)
    e.params.apply(v)
    var l = x
    var r = x
    var s = side ?? []
    l.withUnsafeMutableBufferPointer { a in
        r.withUnsafeMutableBufferPointer { b in
            s.withUnsafeMutableBufferPointer { c in
                var at = 0
                while at + 64 <= a.count {
                    var cx = FXContext(tempo: 120, playing: true)
                    cx.chord = chord
                    if side != nil {
                        cx.sideL = c.baseAddress! + at
                        cx.sideR = c.baseAddress! + at
                    }
                    e.params.smooth()
                    e.process(a.baseAddress! + at, b.baseAddress! + at, 64, cx)
                    at += 64
                }
            }
        }
    }
    return (l, r)
}
private let scale = [57.0, 59, 60, 62, 64, 62, 60, 59, 57, 60, 64, 60]

@Suite struct VoiceEffectTests {
    @Test func onlyWhatSticksOutIsTurnedDown() {
        // The same voice with a loud ring at 1 kHz for the second half.
        let x = singer(scale + scale)
        let half = x.count / 2
        var ring = SVF()
        ring.set(1016, 14)
        let y = x.indices.map { i in
            let b = ring.tick(x[i]).bp
            return x[i] + (i > half ? b * 0.5 : 0)
        }
        let (o, _) = run("resonance", ["amount": 0.8, "sense": 0.6], y)
        func band(_ v: [Float], _ hz: Float, _ r: Range<Int>) -> Double {
            var f = SVF()
            f.set(hz, 6)
            return db(v.map { f.tick($0).bp }[r])
        }
        let a = 48000..<half - 9600
        let b = half + 24000..<y.count - 30000
        let cutLater = band(y, 1016, b) - band(o, 1016, b)
        let cutBefore = band(y, 1016, a) - band(o, 1016, a)
        #expect(cutLater > 5 && cutLater > cutBefore + 3, "\(cutBefore) \(cutLater)")
        #expect(abs(band(y, 200, b) - band(o, 200, b)) < 1.5)
        let none = run("resonance", ["amount": 0], x).0
        #expect(zip(none, x).allSatisfy { abs($0 - $1) < 1e-5 })
    }
    @Test func quietWordsComeUpAndSilenceStaysDown() {
        let v = singer(scale + scale + scale)
        let x = v.indices.map { i in v[i] * (i / 144_000 % 2 == 0 ? 0.5 : 0.18) + (i % 2 == 0 ? 0.0003 : -0.0003) }
        let (o, _) = run("leveler", ["target": -22, "range": 12, "speed": 0.6], x)
        let a = 60_000..<140_000
        let b = 210_000..<285_000
        let was = db(x[a]) - db(x[b])
        let now = db(o[a]) - db(o[b])
        #expect(was > 8 && abs(now) < was - 5, "\(was) \(now)")
        let end = x.count - 9000..<x.count
        #expect(db(o[end]) - db(x[end]) < 13)
    }
    @Test func theExciterMakesHighsThatWerentThere() {
        var a = Biquad()
        var b = Biquad()
        a.set(.low, 5000, 0.7)
        b.set(.low, 5000, 0.7)
        let x = singer(scale).map { b.tick(a.tick($0)) }
        let (o, _) = run("exciter", ["amount": 0.6], x)
        func top(_ v: [Float]) -> Double {
            var f = SVF()
            var g = SVF()
            f.set(8500, 0.7)
            g.set(8500, 0.7)
            return db(v.map { g.tick(f.tick($0).hp).hp }[24000..<200_000])
        }
        #expect(top(o) > top(x) + 8, "\(top(x)) \(top(o))")
        #expect(abs(db(o) - db(x)) < 1.5)
    }
    @Test func theDoublerIsWideAndSurvivesMono() {
        let x = singer(scale)
        let (l, r) = run("doubler", ["mix": 0.6], x)
        let side = zip(l, r).map { ($0 - $1) / 2 }
        let mid = zip(l, r).map { ($0 + $1) / 2 }
        #expect(db(side) > db(mid) - 16, "\(db(side)) \(db(mid))")
        #expect(db(mid) > db(x) - 1.5)
        let mono = run("doubler", ["mix": 0.6, "width": 0], x)
        #expect(db(zip(mono.0, mono.1).map { $0 - $1 }) < -80)
    }
    @Test func pitchAndThroatMoveApart() {
        let x = singer([57, 57, 57, 57, 57, 57], gap: 0.02)
        let late = VocalTransformer.late
        let still = run("shifter", [:], x).0
        #expect(zip(still[late...], x).allSatisfy { abs($0 - $1) < 1e-4 }, "switched off it only waits")
        func pitch(_ v: [Float]) -> Float {
            let m = VoiceAnalysis.track(v).midi.filter { $0 > 0 }.sorted()
            return m.isEmpty ? 0 : m[m.count / 2]
        }
        func centre(_ v: [Float]) -> Double {
            let s = VoiceTone.spectrum(v)!
            let p = s.map { pow(10, $0 / 10) }
            return zip(p, VoiceTone.hz).reduce(0) { $0 + $1.0 * log2($1.1) } / p.reduce(0, +)
        }
        for up in [Float(4), -5] {
            let y = run("shifter", ["pitch": up], x).0
            #expect(abs(pitch(y) - 57 - up) < 0.25, "\(pitch(y))")
            #expect(abs(centre(y) - centre(x)) < 0.45, "\(centre(x)) \(centre(y))")
        }
        let deep = run("shifter", ["formant": -5], x).0
        #expect(abs(pitch(deep) - 57) < 0.25 && centre(deep) < centre(x) - 0.15, "\(pitch(deep)) \(centre(x)) \(centre(deep))")
        #expect(abs(db(deep[24000..<120_000]) - db(x[24000..<120_000])) < 4)
    }
    @Test func theVocoderSingsTheChord() {
        // C major, sung over with one low note. The words come from the voice, the notes from the chord.
        let x = singer([45, 45, 45, 45, 0, 0, 45, 45])
        let c = UInt16(1 << 0 | 1 << 4 | 1 << 7)
        let (l, r) = run("vocoder", ["width": 0, "sib": 0], x, chord: c)
        let m = zip(l, r).map { ($0 + $1) / 2 }
        let on = 24000..<90_000
        let c4 = level(m, Pitch.frequency(48), on)
        let d4 = level(m, Pitch.frequency(50), on)
        #expect(c4 > d4 + 12, "\(c4) \(d4)")
        #expect(db(m[110_000..<140_000]) < db(m[on]) - 35)
        let tone = (0..<x.count).map { Float(sin(Double($0) * 330 * 2 * .pi / 48000) + sin(Double($0) * 660 * 2 * .pi / 48000)) * 0.2 }
        let other = run("vocoder", ["width": 0, "sib": 0], x, chord: c, side: tone).0
        #expect(level(other, 330, on) > level(other, Pitch.frequency(48), on) + 15)
    }
    @Test func oneVoiceTakesOnTheToneOfAnother() {
        let x = singer(scale)
        var a = Biquad()
        var b = Biquad()
        a.set(.highShelf, 3000, 0.7, -7)
        b.set(.peak, 500, 1.2, 6)
        let dull = x.map { b.tick(a.tick($0)) }
        let s = VoiceTone.spectrum(dull)!
        let goal = VoiceTone.spectrum(x)!
        let v = VoiceTone.match(s, to: goal)
        let y = run("match", v.mapValues { Float($0) }, dull).0
        let now = VoiceTone.spectrum(y)!
        func off(_ q: [Double]) -> Double { zip(q[2...16], goal[2...16]).reduce(0) { $0 + abs($1.0 - $1.1) } / 15 }
        #expect(off(now) < off(s) * 0.4, "\(off(s)) \(off(now))")
        #expect(run("match", v.mapValues { Float($0) }.merging(["mix": 0]) { $1 }, dull).0[..<9000].elementsEqual(dull[..<9000]))
    }
    /// A close, hollow, edgy voice, as one singer's takes measured: too much below 200 Hz and at 3.5 kHz, too little around 750. No preset may add to that.
    @Test func presetsFitTheVoice() {
        var hollow = VoiceTone.balanced
        for i in 1...3 { hollow[i] += 9 }
        for i in 8...10 { hollow[i] -= 5 }
        for i in 14...17 { hollow[i] += 3.5 }
        for p in VocalPreset.all where ["Clean", "Emo Rap", "Dark Trap", "Pop", "Wide Hook"].contains(p.name) {
            let e = p.fitted(hollow).first { $0.0 == "eq" }!.1
            let own = p.effects.first { $0.0 == "eq" }!.1
            #expect(e["lowG"]! <= -6 && e["mid3G"]! >= 3.5 && e["mid2G"]! <= own["mid2G"]! - 3.5, "\(p.name) \(e)")
            // A voice that lies where released ones do gets the preset's character and nothing else.
            let fine = p.fitted(VoiceTone.balanced).first { $0.0 == "eq" }!.1
            #expect(fine["lowG"] == 0 && fine["mid3G"] == 0 && abs(fine["mid2G"]! - (own["mid2G"]! - 2)) < 0.01)
            let k = EffectKind.find("eq")!
            for (n, v) in e.merging(fine, uniquingKeysWith: { a, _ in a }) {
                let s = k.specs.first { $0.id == n }!
                #expect(Float(v) >= s.min && Float(v) <= s.max, "\(n) \(v)")
            }
        }
        #expect(VocalPreset.find("Telephone")!.fitted(hollow).first!.1["lowG"] == nil)
    }
    /// A take that had 5 to 6 dB too little around 2 kHz was called balanced.
    @Test func aHollowVoiceIsNamed() {
        let take = [0, 8.9, 0, -2, 9.1, 4.3, 5.4, 5.5, 3.3, -1.9, 0.5, 0.1, -2.5, -8.1, -6.2, -5.3, -2.2, -1.9, -0.3, 1.9, -2, -3.3]
        #expect(VoiceTone.traits(take).contains { $0.name == "hollow" })
        #expect(!VoiceTone.traits(VoiceTone.balanced).contains { $0.name == "hollow" })
    }
    /// The de-esser was set to where this microphone has its S. Another preset doesn't forget that.
    @Test func aPresetKeepsWhereTheSLies() {
        var s = Song(name: "t")
        s.tracks = [Track(id: "v", name: "V", kind: .audio, effects: [EffectSlot("deess", ["freq": 8000, "amount": 0.45])]), Track(id: Song.masterID, name: "M", kind: .master)]
        s.apply(VocalPreset.find("Emo Rap")!, to: "v")
        #expect(s.tracks[0].effects.first { $0.type == "deess" }?.params["freq"] == 8000 && s.tracks[0].effects.contains { $0.type == "doubler" })
    }
    @Test func everyPresetFitsItsEffects() {
        for p in VocalPreset.all {
            for (t, v) in p.effects {
                let k = EffectKind.find(t)
                #expect(k != nil, "\(p.name) \(t)")
                for (n, x) in v {
                    let s = k?.specs.first { $0.id == n }
                    #expect(s != nil && Float(x) >= s!.min && Float(x) <= s!.max, "\(p.name) \(t).\(n)")
                }
            }
        }
    }
}

@Suite struct RepairTests {
    private func hall(_ x: [Float], _ seconds: Double) -> [Float] {
        var g = Noise(9)
        let n = Int(seconds * 48000)
        let h = (0..<n).map { i in g.next() * Float(pow(10, -3 * Double(i) / Double(n))) * 0.018 * (i < 400 ? 0 : 1) }
        var o = x
        for i in stride(from: 0, to: n, by: 5) where h[i] != 0 {
            let q = h[i] * 2.2
            for k in i..<x.count { o[k] += x[k - i] * q }
        }
        return o
    }
    @Test func theRoomGoesAndTheVoiceStays() {
        let x = singer(scale.flatMap { [$0, 0] })
        let wet = hall(x, 0.7)
        let ring = Repair.ring(wet)
        let dry0 = Repair.ring(x)
        #expect(ring != nil && ring! > 0.35 && (dry0 ?? 0) < ring! * 0.7, "\(String(describing: dry0)) \(String(describing: ring))")
        let y = Repair.dry(wet, 0.8)
        var gaps = (0.0, 0.0)
        var words = (0.0, 0.0)
        for k in 0..<11 {
            let a = Int((Double(k) + 0.62) * 48000)
            let b = Int((Double(k) + 0.05) * 48000)
            gaps.0 += db(wet[a..<a + 14000])
            gaps.1 += db(y[a..<a + 14000])
            words.0 += db(wet[b..<b + 14000])
            words.1 += db(y[b..<b + 14000])
        }
        #expect((gaps.0 - gaps.1) / 11 > 7, "echo \((gaps.0 - gaps.1) / 11), rings \(ring!)")
        #expect((words.0 - words.1) / 11 < 2.5, "voice \((words.0 - words.1) / 11)")
        #expect(y.count == wet.count)
    }
    @Test func untouchedPicturesComeBackAsTheyWere() {
        let x = singer(scale)
        let y = Pictures.each(x) { _, _, _ in }
        #expect(zip(x, y).allSatisfy { abs($0 - $1) < 1e-5 })
    }
    @Test func breathsGoDownAndWordsAndSStay() {
        var g = Noise(4)
        var x = singer([57, 60, 0, 62, 64, 0, 60, 57, 0, 62, 60]).map { $0 + g.next() * 0.00015 }
        var lp = SVF()
        var hp = SVF()
        lp.set(2200, 0.7)
        hp.set(6500, 0.8)
        // A breath in the first two pauses, an S in the third.
        for (p, s) in [(2, false), (5, false), (8, true)] {
            let a = Int((Double(p) * 0.5 + 0.05) * 48000)
            let n = 15000
            for i in 0..<n {
                let w = Float(sin(Double(i) / Double(n) * .pi))
                let v = g.next()
                x[a + i] += s ? hp.tick(v).hp * 0.09 * w : lp.tick(v).lp * 0.022 * w
            }
        }
        let y = Repair.calm(x, 0.8)
        func change(_ p: Double) -> Double {
            let a = Int((p * 0.5 + 0.12) * 48000)
            return db(y[a..<a + 9000]) - db(x[a..<a + 9000])
        }
        #expect(change(2) < -12 && change(5) < -12, "\(change(2)) \(change(5))")
        #expect(abs(change(8)) < 1, "S \(change(8))")
        for k in [0.0, 1, 3, 4, 6, 7] { #expect(abs(change(k)) < 0.5, "word \(k): \(change(k))") }
    }
    @Test func popsAndClicksGo() {
        let x = singer([57, 60, 0, 62, 64, 60, 62, 60])
        var y = x
        for i in 0..<3800 { y[72_000 - 1900 + i] += Float(sin(Double(i) * 45 * 2 * .pi / 48000) * sin(Double(i) / 3800 * .pi)) * 0.35 }
        var g = Noise(8)
        for i in 0..<70 { y[56_000 + i] += g.next() * 0.06 }
        let z = Repair.smooth(y, 1)
        func left(_ r: Range<Int>, _ v: [Float]) -> Double { db(zip(v[r], x[r]).map { $0 - $1 }) }
        let pop = 70_000..<74_000
        let click = 55_990..<56_080
        #expect(left(pop, y) - left(pop, z) > 8, "pop \(left(pop, y)) \(left(pop, z))")
        #expect(left(click, y) - left(click, z) > 5, "click \(left(click, y)) \(left(click, z))")
        let clean = Repair.smooth(x, 1)
        #expect(db(zip(clean, x).map { $0 - $1 }) < db(x) - 24, "\(db(zip(clean, x).map { $0 - $1 }) - db(x))")
    }
    /// macOS brings the model. Where it's missing, the recording stays as it was.
    @Test func isolationStaysInTimeAndQuietensTheRest() {
        var g = Noise(3)
        let v = singer(scale.flatMap { [$0, $0 + 2, 0] })
        let x = v.map { $0 * 0.3 + g.next() * 0.006 }
        let y = Repair.isolate(x, 1)
        #expect(y.count == x.count)
        guard y != x else { return }
        #expect(abs(Repair.lag(x, y, near: 0)) <= 2, "\(Repair.lag(x, y, near: 0))")
        #expect(Repair.isolate(x, 0) == x)
    }
}

@Suite struct HarmonyTests {
    private let c = Key(0, .major)
    @Test func thirdsStayInTheScale() {
        #expect(
            [60.0, 62, 64, 65, 67, 69, 71].map { Tuner.harmony(to: $0, steps: 2, key: c, chord: nil) } == [64, 65, 67, 69, 71, 72, 74])
        #expect(Tuner.harmony(to: 60, steps: -3, key: c, chord: nil) == 55 && Tuner.harmony(to: 61, steps: 7, key: c, chord: nil) == 73)
        // Over F major the third above a D isn't the scale's F alone but whatever the chord has nearby.
        let f = Chord(root: 5)
        for p in [60.0, 62, 64, 65] {
            for s in HarmonyVoice.common where s % 7 != 0 {
                #expect(f.pitchClasses.contains(mod(Int(Tuner.harmony(to: p, steps: s, key: c, chord: f)), 12)))
            }
        }
        #expect(
            HarmonyVoice.name(2) == "Third Above" && HarmonyVoice.name(-7) == "Octave Below"
                && HarmonyVoice.name(9) == "Octave and Third Above")
    }
    private func job(_ clip: AudioClip, _ s: AudioStore, lead: [AudioClip] = []) -> [[Float]] {
        var j = AudioStore.Job(clip: clip, tempo: 120, feel: nil, chords: [], key: c, startInSection: clip.start)
        j.lead = lead
        let d = s.ready(j, wait: true)!
        return [Array(UnsafeBufferPointer(start: d.l, count: d.count)), Array(UnsafeBufferPointer(start: d.r, count: d.count))]
    }
    private func clip(_ x: [Float], _ id: String, _ s: AudioStore) -> AudioClip {
        s.insert(id, [x])
        return AudioClip(
            name: id, start: 0, length: Double(x.count) / engineRate * 2, takes: [Take(name: "Take 1", file: id, offset: 0)], tempo: 120,
            stretch: .voice)
    }
    @Test func aHarmonySingsAlong() {
        let s = AudioStore()
        let x = singer([60, 60, 60, 60, 60, 60], gap: 0.03)
        var k = clip(x, "a", s)
        k.harmonies = Harmonies([HarmonyVoice(steps: 2, level: -6, pan: -0.8), HarmonyVoice(steps: -3, level: -6, pan: 0.8)])
        let y = job(k, s)
        let r = 24_000..<120_000
        #expect(y[0].count == x.count)
        let e = level(y[0], Pitch.frequency(64), r)
        let e0 = level(x, Pitch.frequency(64), r)
        let g = level(y[1], Pitch.frequency(55), r)
        #expect(e > e0 + 15 && g > level(x, Pitch.frequency(55), r) + 15, "\(e0) \(e) \(g)")
        #expect(e > level(y[1], Pitch.frequency(64), r) + 5, "to the left")
        // The lead itself isn't touched.
        #expect(abs(level(y[0], Pitch.frequency(60), r) - level(x, Pitch.frequency(60), r)) < 1.5)
    }
    @Test func aDoubleFollowsTheLead() {
        let s = AudioStore()
        let tune = [57.0, 60, 62, 64, 0, 60, 62, 57, 64, 0, 62, 60]
        let shift = [0.0, 0.09, -0.07, 0.12, 0, -0.1, 0.08, 0.11, -0.06, 0, 0.1, -0.09]
        let lead = clip(singer(tune, gap: 0.16), "l", s)
        let raw = singer(tune.map { $0 == 0 ? 0 : $0 + 0.1 }, gap: 0.16) { shift[$0] }
        var d = clip(raw, "d", s)
        func starts(_ x: [Float]) -> [Double] {
            VoiceAnalysis.notes(VoiceAnalysis.track(x)).filter { $0.end - $0.start > 0.12 }.map(\.start)
        }
        func off(_ x: [Float]) -> Double {
            let a = starts(s.flatten(lead)[0])
            let b = starts(x)
            let q = a.map { t in b.map { abs($0 - t) }.min() ?? 1 }
            return q.reduce(0, +) / Double(max(1, q.count))
        }
        d.align = Alignment(to: "lead")
        let y = job(d, s, lead: [lead])[0]
        #expect(off(raw) > 0.05 && off(y) < 0.022, "\(off(raw)) \(off(y))")
        #expect(y.count == raw.count)
        d.align?.amount = 0
        #expect(job(d, s, lead: [lead])[0] == raw)
    }
    @Test func repairsBelongToTheVoice() throws {
        var a = AudioClip(name: "v", start: 0, length: 4, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
        a.repair = VoiceRepair(room: 0.5)
        a.harmonies = Harmonies([HarmonyVoice(steps: 2)])
        a.align = Alignment(to: "x")
        let b = AudioClip(name: "w", start: 0, length: 4, takes: [Take(name: "Take 2", file: "g", offset: 0)], tempo: 120).styled(
            TakeStyle(a))
        #expect(b.repair == a.repair && b.harmonies == a.harmonies && b.align == a.align)
        #expect(try JSONDecoder().decode(AudioClip.self, from: JSONEncoder().encode(a)) == a)
        #expect(try JSONDecoder().decode(VoiceRepair.self, from: Data(#"{"room":0.4}"#.utf8)) == VoiceRepair(room: 0.4))
        var s = Song(name: "s", tempo: 120, key: c)
        s.tracks = [Track(id: "v", name: "Lead", kind: .audio)]
        s.sections = [Section(id: "p", name: "p", parts: ["v": Part(clips: [a])])]
        let w = s.voice(like: s.tracks[0])
        #expect(w.takes?.repair == a.repair && w.takes?.harmonies == nil && w.takes?.align == nil)
    }
}

struct HurtTests {
    /// A held tone for two seconds with one hiss, an S as loud as the singing, in the middle.
    private func voice() -> [Float] {
        var seed: UInt64 = 7
        var f = SVF()
        f.set(6500, 0.7)
        return (0..<96000).map { i in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            let noise = Float(Int64(bitPattern: seed) >> 40) / Float(1 << 23)
            let tone = Float(sin(Double(i) * 2 * .pi * 220 / engineRate)) * 0.25
            return (48000..<52800).contains(i) ? f.tick(noise).hp * 0.5 : tone
        }
    }
    @Test func theSharpMomentIsFoundWhereItIs() {
        let found = Hurts.find(voice())
        #expect(found.count == 1, "\(found)")
        guard let q = found.first else { return }
        #expect(q.kind == .hiss && abs(q.from - 1) < 0.04 && abs(q.to - 1.1) < 0.04)
    }
    @Test func softeningTouchesOnlyThatMoment() {
        let x = voice()
        var y = x
        Hurts.soften(&y, 48000, 52800, above: 4200, gain: -10)
        #expect(Array(y[..<48000]) == Array(x[..<48000]) && Array(y[52800...]) == Array(x[52800...]))
        #expect(db(y[49000..<52000]) < db(x[49000..<52000]) - 5)
        #expect(Hurts.find(y).allSatisfy { $0.over < Hurts.find(x)[0].over })
    }
    @Test func anotherVoicesColourCantSpoilThisOne() {
        var nasal = VoiceTone.balanced
        for i in 9...12 { nasal[i] += 10 }
        let v = VoiceTone.match(VoiceTone.balanced, to: nasal)
        #expect(!VoiceTone.spoils(VoiceTone.balanced, VoiceEffects.matchBands.indices.map { v["b\($0)"] ?? 0 }))
    }
}

@Suite struct GuideSungTests {
    /// A voice that sings some notes, half a second each.
    private func voice(_ p: [Double]) -> [Float] {
        var ph = 0.0
        return p.flatMap { m in
            (0..<Int(0.5 * engineRate)).map { i -> Float in
                let t = Double(i) / engineRate
                ph += 2 * .pi * 440 * pow(2, (m - 69) / 12) / engineRate
                return Float((sin(ph) + 0.5 * sin(2 * ph) + 0.25 * sin(3 * ph)) * 0.3 * min(1, t * 40) * min(1, max(0, (0.42 - t) * 40)))
            }
        }
    }
    @Test func aTakeIsHeldAgainstTheGuideMelody() throws {
        var s = Song(name: "x", tempo: 120, key: Key(4, .minor))
        s.tracked = true
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "M", kind: .master)]
        s.lyrics = "walking home to you"
        let want = [64, 67, 69, 67, 64]
        let g = s.addGuide()
        var n = want.enumerated().map { GridNote(lane: "", time: 4 + Double($0), pitch: $1, length: 1, exact: true) }
        for (i, w) in Lyrics.split(s.lyrics!).enumerated() { n[i].lyric = w }
        s.setMelody([0: n], on: g)
        // Sung an octave lower, and "home" two semitones too high.
        let x = voice([52, 55, 59, 55, 52])
        let st = AudioStore()
        st.insert("f", [x])
        s.files = [AudioFile(id: "f", name: "f", seconds: Double(x.count) / engineRate, channels: 1)]
        var c = AudioClip(name: "t", start: 0, length: 5, takes: [Take(name: "Take 1", file: "f", offset: 0)], tempo: 120, stretch: .voice)
        c.start = 0
        s.newRecording(c, on: "v", at: 4, name: "t")
        let r = Singing(c, at: 4, song: s, store: st)
        #expect(r.guide?.of == 5 && r.guide?.hit == 4)
        #expect(r.guide?.other.first?.word == "home" && abs((r.guide?.other.first?.by ?? 0) - 2) < 0.3)
        #expect(r.summary.contains { $0.contains("4 of the 5 notes") && $0.contains("“home” at bar 2, beat 3 was 2 semitones too high") }, "\(r.summary)")
        #expect(r.detail.contains("bar 2, beat 3 home +2.0"), "\(r.detail)")
        s.remove(track: g)
        #expect(Singing(c, at: 4, song: s, store: st).guide == nil)
    }
}
