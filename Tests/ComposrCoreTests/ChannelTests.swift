import Foundation
import Testing

@testable import ComposrCore

/// Whole channels that are kept for other songs, and automation that goes where its region goes.
@Suite struct ChannelTests {
    static func song(_ n: Int = 1) -> Song {
        var s = Song(name: "t")
        s.tempo = 120
        s.tracked = true
        s.sections = []
        s.arrangement = []
        for i in 0..<n { s.tracks.append(Track(id: "v\(i)", name: "Voice \(i)", kind: .audio, volume: -6)) }
        s.tracks += [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: "reverb", name: "Reverb", kind: .bus, effects: [EffectSlot("reverb")]),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        return s
    }
    static func sing(_ s: inout Song, _ t: ID, _ at: Double, _ long: Double = 8) -> ID {
        let f = newID()
        s.files.append(AudioFile(id: f, name: "Take 1", seconds: long / 2, channels: 1))
        return s.newRecording(
            AudioClip(name: "Take 1", start: 0, length: long, takes: [Take(name: "Take 1", file: f, offset: 0)], tempo: 120, stretch: .voice),
            on: t, at: at, name: "Take 1")
    }
    @Test func aWholeChannelGoesToAnotherSong() throws {
        var a = Self.song()
        a.tracks.insert(Track(id: "slap", name: "Slap", kind: .bus, effects: [EffectSlot("delay", ["time": 0])], volume: -3), at: 2)
        a.tracks[0].effects = [EffectSlot("eq", ["lowCut": 90]), EffectSlot("comp", ["threshold": -20], sidechain: "k")]
        a.tracks[0].sends = ["reverb": -14, "slap": -10]
        a.tracks[0].preSends = ["slap"]
        a.tracks[0].volume = -2
        a.tracks[0].pan = 0.2
        let u = Self.sing(&a, "v0", 0)
        a.change(clipIn: u) {
            $0.gain = 5
            $0.denoise = 0.6
            $0.tuning.on = true
            $0.tuning.strength = 0.7
            $0.tuning.transpose = 3
            $0.tuning.edits = [PitchEdit(time: 1, pitch: 60)]
        }
        let c = try #require(a.saved(channel: "v0"))
        // It has to survive the disk.
        let kept = try JSONDecoder().decode(SavedChannel.self, from: JSONEncoder().encode(c))
        #expect(kept == c)
        var b = Self.song(2)
        let old = Self.sing(&b, "v1", 0)
        b.change(clipIn: old) {
            $0.gain = -4
            $0.tuning.transpose = 2
            $0.tuning.edits = [PitchEdit(time: 0.5, pitch: 55)]
        }
        b.tracks[1].volume = -11
        for t in ["v0", "v1"] { b.use(kept, on: t) }
        for t in ["v0", "v1"] {
            let k = try #require(b.track(t))
            #expect(k.effects.map(\.type) == ["eq", "comp"] && k.effects[1].sidechain == nil)
            let slap = try #require(b.buses.first { $0.name == "Slap" })
            #expect(k.sends == ["reverb": -14, slap.id: -10] && k.preSends == [slap.id] && slap.volume == -3)
        }
        #expect(b.buses.count == 2, "the bus came along once")
        #expect(b.tracks.last?.kind == .master)
        // The fader of an empty track, but not of one somebody mixed.
        #expect(b.track("v0")!.volume == -2 && b.track("v0")!.pan == 0.2 && b.track("v1")!.volume == -11)
        #expect(b.track("v0")!.takes?.denoise == 0.6 && b.track("v0")!.takes?.gain == 0 && b.track("v0")!.takes?.tuning.transpose == 0)
        let x = try #require(b.clip(in: old))
        #expect(x.gain == -4 && x.denoise == 0.6 && x.tuning.strength == 0.7 && x.tuning.transpose == 2)
        #expect(x.tuning.edits == [PitchEdit(time: 0.5, pitch: 55)])
        // Not onto something else.
        let was = b
        b.use(kept, on: "k")
        #expect(b == was)
    }
    @Test func aBusTakesItsEffectsAndKeepsItsFader() throws {
        var a = Self.song()
        a.tracks[a.trackIndex("reverb")!].volume = -3
        let c = try #require(a.saved(channel: "reverb"))
        var b = Self.song()
        b.tracks[b.trackIndex("reverb")!].effects = []
        b.tracks[b.trackIndex("reverb")!].volume = -12
        b.use(c, on: "reverb")
        #expect(b.track("reverb")!.effects.map(\.type) == ["reverb"] && b.track("reverb")!.volume == -12)
        #expect(a.saved(channel: "k") == nil)
    }
    private func curve(_ s: Song, _ t: ID, _ beat: Double, _ target: String = "volume") -> Double? {
        s.track(t)?.automation?.first { $0.target == target }.map { l in
            var l = l
            l.points.sort { $0.beat < $1.beat }
            return l.value(at: beat)!
        }
    }
    @Test func automationGoesWithItsRegion() throws {
        var s = Self.song(2)
        let u = Self.sing(&s, "v0", 8)
        s.tracks[0].automation = [
            AutomationLane(
                target: "volume", points: [AutomationPoint(0, 0.5), AutomationPoint(8, 0.5), AutomationPoint(12, 0.9), AutomationPoint(16, 0.5)]),
            AutomationLane(target: "pan", points: [AutomationPoint(0, 0.3), AutomationPoint(40, 0.3)]),
        ]
        var m = s
        let went = m.move([u], by: 16)
        #expect(went)
        #expect(abs(curve(m, "v0", 28)! - 0.9) < 0.01 && abs(curve(m, "v0", 26)! - 0.7) < 0.01, "the swell plays where the region is")
        #expect(abs(curve(m, "v0", 12)! - 0.5) < 0.01, "and no longer where it was")
        #expect(m.tracks[0].automation![1] == s.tracks[0].automation![1], "a curve without a point under the region stays")
        // There and back is where it was.
        m.move([u], by: -16)
        for b in stride(from: 0.0, to: 48, by: 0.5) { #expect(abs(curve(m, "v0", b)! - curve(s, "v0", b)!) < 0.02, "\(b)") }
        // Switched off, it stays.
        var o = s
        o.move([u], by: 16, curves: false)
        #expect(o.tracks[0].automation == s.tracks[0].automation)
        // A copy leaves the first one there.
        var c = s
        let made = c.copy([u], by: 16)
        #expect(made.count == 1)
        #expect(abs(curve(c, "v0", 12)! - 0.9) < 0.01 && abs(curve(c, "v0", 28)! - 0.9) < 0.01)
        var r = s
        r.repeated([u], times: 2)
        #expect([12.0, 20, 28].allSatisfy { abs(curve(r, "v0", $0)! - 0.9) < 0.01 })
        // Down a track, level goes along and an effect's control stays: that effect isn't there.
        s.tracks[0].effects = [EffectSlot(id: "e", "eq")]
        s.tracks[0].automation!.append(AutomationLane(target: "fx.e.lowG", points: [AutomationPoint(9, 0.1), AutomationPoint(10, 0.9)]))
        let down = s.move([u], by: 0, tracks: 1)
        #expect(down)
        #expect(abs(curve(s, "v1", 12)! - 0.9) < 0.01 && s.track("v1")!.automation!.map(\.target) == ["volume"])
        #expect(s.track("v0")!.automation!.contains { $0.target == "fx.e.lowG" })
    }
    /// Over random songs: under a region that was moved the curve is what it was there, and beside both places nothing changed.
    @Test func automationOfRandomRegionsGoesAlong() {
        var wrong: [String: String] = [:]
        var went = 0
        for n in 0..<500 * ShuffleTests.many {
            var d = ShuffleTests.Dice(n + 80000)
            let s = ShuffleTests.song(&d)
            guard let p = s.regions(on: "k").randomElement(using: &d), let l = s.tracks[0].automation?.first else { continue }
            func vol(_ x: Song, _ b: Double) -> String {
                let q = (x.tracks[0].automation?.first?.points ?? []).sorted { $0.beat < $1.beat }
                if q.last(where: { $0.beat <= b })?.off == true { return "off" }
                return "\(((AutomationLane(target: "", points: q).value(at: b) ?? -1) * 50).rounded() / 50)"
            }
            let under = l.points.contains { $0.beat >= p.start && $0.beat < p.end - 0.01 }
            let by = s.totalBeats.rounded(.up) + Double(Int.random(in: 0...9, using: &d)) - p.start
            for copy in [false, true] {
                var t = s
                if copy { t.copy([p.use.id], by: by) } else { t.move([p.use.id], by: by) }
                let what = copy ? "copied" : "moved"
                if under {
                    went += 1
                    for x in stride(from: 0.06, to: p.length - 0.06, by: 0.31) where vol(s, p.start + x) != vol(t, p.start + by + x) {
                        let (a, b) = (Double(vol(s, p.start + x)) ?? 9, Double(vol(t, p.start + by + x)) ?? 9)
                        if abs(a - b) > 0.045, wrong["\(what): under it"] == nil { wrong["\(what): under it"] = "song \(n) at \(x): \(a) became \(b)" }
                    }
                }
                for b in stride(from: 0.03, to: s.totalBeats + 40, by: 0.47) {
                    if !copy, under, b > p.start - 0.02, b < p.end + 0.02 { continue }
                    if under, b > p.start + by - 0.02, b < p.end + by + 0.02 { continue }
                    let (a, c) = (Double(vol(s, b)) ?? 9, Double(vol(t, b)) ?? 9)
                    if abs(a - c) > 0.045, wrong["\(what): beside it"] == nil { wrong["\(what): beside it"] = "song \(n), \(p.start)–\(p.end) by \(by), at \(b): \(a) became \(c)" }
                }
            }
        }
        #expect(went > 100)
        for (k, v) in wrong.sorted(by: { $0.key < $1.key }) { Issue.record("\(k), \(v)") }
    }
    /// A cut close to the end once left both halves overlapping, and that moment was heard twice.
    @Test func aCutIsWhereItWasMade() {
        for sound in [false, true] {
            for left in [sound ? 0.06 : 0.02, 0.1, 0.2, 0.24, 0.3, 3] {
                var s = Self.song()
                let u = sound ? Self.sing(&s, "v0", 4) : s.newRegion(on: "k", at: 4, length: 8)!
                let n = s.split(u, at: 12 - left)
                let r = s.regions(on: sound ? "v0" : "k")
                #expect(n != nil && r.count == 2 && abs(r[0].end - (12 - left)) < 1e-6 && abs(r[1].start - (12 - left)) < 1e-6 && abs(r[1].end - 12) < 1e-6, "\(left) \(r.map { [$0.start, $0.end] })")
            }
        }
    }
    /// Rounds that become regions sound like the rounds did.
    @Test func roundsBecomeRegions() {
        var wrong: String?
        var many = 0
        for n in 0..<300 * ShuffleTests.many {
            var d = ShuffleTests.Dice(n + 90000)
            var s = ShuffleTests.song(&d)
            guard let p = (s.regions(on: "k") + s.regions(on: "b")).randomElement(using: &d) else { continue }
            s.loop(p.use.id, until: p.end + p.natural * Double.random(in: 0.3...2.6, using: &d))
            s.makeRoom(for: [p.use.id])
            if Bool.random(using: &d) { s.trim(p.use.id, start: p.start + 1) }
            guard let now = s.region(p.use.id) else { continue }
            var t = s
            let all = t.unloop(p.use.id)
            t.prune()
            if all.count > 1 { many += 1 }
            let long = all.compactMap { t.region($0) }
            if abs(long.map(\.length).reduce(0, +) - now.length) > 0.01 { wrong = wrong ?? "song \(n): \(now.start) \(now.length) of \(now.natural) from \(now.skip) became \(long.map { [$0.start, $0.length, $0.natural, $0.skip] })" }
            if long.contains(where: { $0.length > $0.natural - $0.skip + 0.01 }) { wrong = wrong ?? "song \(n): one still goes round" }
            let (a, b) = (ShuffleTests.facts(s, 0, s.totalBeats), ShuffleTests.facts(t, 0, s.totalBeats))
            if a != b { wrong = wrong ?? "song \(n): \(ShuffleTests.odd(a, b))" }
        }
        #expect(many > 80 && wrong == nil, "\(wrong ?? "only \(many)")")
    }
    @Test func silentTakesGoAndTheRestStays() {
        for n in 0..<200 {
            var d = ShuffleTests.Dice(n + 70000)
            var s = ShuffleTests.recording(&d)
            let u = s.regions(on: "v")[0].use.id
            let was = ShuffleTests.sung(s)
            let silent = s.clip(in: u)!.silentTakes.count
            let all = s.clip(in: u)!.takes.count
            s.change(clipIn: u) { $0.dropSilentTakes() }
            let c = s.clip(in: u)!
            #expect(c.takes.count == all - silent && c.silentTakes.isEmpty && ShuffleTests.sung(s) == was, "recording \(n)")
        }
    }
    @Test func aVoiceSoundsLikeOneOfItsRecordings() throws {
        var s = Self.song()
        let a = Self.sing(&s, "v0", 0)
        let b = Self.sing(&s, "v0", 16)
        s.change(clipIn: a) {
            $0.tuning.on = true
            $0.tuning.strength = 0.5
            $0.denoise = 0.4
            $0.gain = 3
        }
        s.change(clipIn: b) { $0.tuning.edits = [PitchEdit(time: 1, pitch: 61)] }
        let one = try #require(s.clip(in: a)).id
        let n = s.spread(voiceOf: one, on: "v0")
        #expect(n == 1)
        let x = try #require(s.clip(in: b))
        #expect(x.tuning.strength == 0.5 && x.denoise == 0.4 && x.gain == 0 && x.tuning.edits.count == 1)
    }
}
