import ComposrCore
import Foundation
import Testing

@testable import ComposrEngine

/// Best lines, layers, the key finder and the mix of all voices.
@Suite struct VocalSessionTests {
    /// Notes with their length in seconds; 0 is silence. Loud enough to count, with a little room noise.
    static func sing(_ n: [(Double, Double)], _ g: Float = 0.25) -> [Float] {
        var ph = 0.0
        return n.flatMap { m, long -> [Float] in
            let c = Int(long * engineRate)
            return (0..<c).map { i in
                guard m > 0 else { return Float((i * 7919) % 100 - 50) * 0.000004 }
                ph += Pitch.frequency(m) / engineRate
                let p = ph * 2 * .pi
                let e = Float(min(1, Double(min(i, c - i)) / 1200))
                return g * e * Float(sin(p) + 0.5 * sin(2 * p) + 0.35 * sin(3 * p) + 0.25 * sin(5 * p) + 0.15 * sin(9 * p)) * 0.5
            }
        }
    }
    static func song() -> Song {
        var s = Song(name: "t")
        s.tracked = true
        s.key = Key(0, .minor)
        s.tempo = 120
        s.tracks = [
            Track(id: "v", name: "Vocals", kind: .audio, effects: Song.vocalChain), Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano"), volume: -6),
            Track(id: "reverb", name: "Reverb", kind: .bus), Track(id: "echo", name: "Echo", kind: .bus), Track(id: Song.masterID, name: "M", kind: .master),
        ]
        return s
    }
    static func put(_ s: inout Song, _ st: AudioStore, _ f: String, _ x: [Float], on t: ID = "v", at b: Double) -> ID {
        st.insert(f, [x])
        if !s.files.contains(where: { $0.id == f }) { s.files.append(AudioFile(id: f, name: f, seconds: Double(x.count) / engineRate, channels: 1)) }
        let c = AudioClip(name: f, start: 0, length: Double(x.count) / engineRate * 2, takes: [Take(name: "Take 1", file: f, offset: 0)], tempo: 120, stretch: .voice)
        return s.newRecording(c, on: t, at: b, name: f)
    }

    @Test func everyLineComesFromTheTakeThatSangItBest() throws {
        var s = Self.song()
        let st = AudioStore()
        // Three lines. The second is flat in the first take; in the other, the first is flat and the last is missing.
        let one = Self.sing([(0, 0.3), (48, 0.8), (51, 0.8), (0, 0.5), (50.45, 0.8), (52.55, 0.8), (0, 0.5), (48, 0.8), (51, 0.8), (0, 0.3)])
        let two = Self.sing([(0, 0.3), (48.45, 0.8), (50.5, 0.8), (0, 0.5), (50, 0.8), (53, 0.8), (0, 0.5), (48, 0.4), (0, 1.5)])
        let u = Self.put(&s, st, "one", one, at: 0)
        st.insert("two", [two])
        s.change(clipIn: u) { $0.takes.append(Take(name: "Take 2", file: "two", offset: 0)) }
        var c = try #require(s.clip(in: u))
        let b = try #require(BestLines(c, at: 0, song: s, store: st))
        #expect(b.lines.map(\.name) == ["Take 1", "Take 2", "Take 1"], "\(b.lines)")
        // The cuts lie in the gaps, which are at 1.9 to 2.4 and 4.0 to 4.5 seconds, or twice that in beats.
        #expect((3.8...4.8).contains(b.lines[1].start) && (8...9).contains(b.lines[2].start), "\(b.lines.map(\.start))")
        b.apply(to: &c)
        #expect(c.compRegions.map(\.take.name) == ["Take 1", "Take 2", "Take 1"] && !b.changes(c))
        // What was layered on purpose isn't a choice.
        c.hear(c.takes[1].id, true)
        #expect(BestLines(c, at: 0, song: s, store: st) == nil)
    }

    static func hooks(_ st: AudioStore) -> (Song, [ID]) {
        var s = song()
        s.markers = [Marker(name: "Hook", at: 0, length: 16), Marker(name: "Verse", at: 16, length: 16), Marker(name: "Hook", at: 32, length: 16), Marker(name: "Hook", at: 48, length: 16)]
        let x = sing([(0, 0.2), (48, 1.5), (51, 1.5), (55, 1.5), (0, 1), (51, 1)])
        let a = put(&s, st, "hook", x, at: 1)
        _ = put(&s, st, "verse", sing([(48, 1), (50, 1), (51, 1), (50, 1), (48, 1)], 0.12), at: 17)
        let more = s.copy([a], by: 32, curves: false) + s.copy([a], by: 48, curves: false)
        return (s, [a] + more)
    }
    @Test func aLayerIsSetUpBehindTheLead() throws {
        let st = AudioStore()
        var (s, _) = Self.hooks(st)
        #expect(s.sungParts(of: "v").map(\.name) == ["Hook", "Verse"])
        s.tracks[0].effects.append(EffectSlot("doubler"))
        s.tracks[0].automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 54.0 / 72), AutomationPoint(64, 54.0 / 72)])]
        let m1 = s.addLayer(.doubleLeft, of: "v")
        let d = try #require(m1)
        let t = try #require(s.track(d))
        let m2 = s.addLayer(.doubleLeft, of: "v")
        #expect(m2 == d && s.layers(of: "v").count == 1)
        #expect(t.pan < -0.5 && abs(t.volume + 14) < 0.01 && t.takes?.align == ComposrCore.Alignment(to: "v", amount: 0.85) && t.takes?.tuning.on == true)
        #expect(!t.effects.contains { $0.type == "doubler" } && Set(t.effects.map(\.id)).isDisjoint(with: s.tracks[0].effects.map(\.id)))
        #expect(s.lead(of: d)?.id == "v" && s.lead(of: "v")?.id == "v" && s.lead(of: "k") == nil)
        #expect(s.trackIndex(d) == 1)
    }
    @Test func aLayerGoesIntoEveryCopyOfTheLead() throws {
        let st = AudioStore()
        var (s, _) = Self.hooks(st)
        let m3 = s.addLayer(.doubleLeft, of: "v")
        let d = try #require(m3)
        let r = try #require(s.sungReach(of: "v", in: s.sungParts(of: "v")[0]))
        #expect(r.lowerBound < 1 && r.upperBound > 14 && r.upperBound < 18, "\(r)")
        let u = Self.put(&s, st, "double", Self.sing([(0, 0.2), (48, 1.5), (51, 1.5), (55, 1.5), (0, 1), (51, 1)]), on: d, at: 1)
        let m4 = s.followCopies(of: u)
        #expect(m4 == 2)
        #expect(s.regions(on: d).map(\.start) == [1, 33, 49])
        // Another take of it goes there too, in place of the old copies.
        s.change(clipIn: u) { $0.takes.append(Take(name: "Take 2", file: "hook", offset: 0)) }
        let m5 = s.followCopies(of: u)
        #expect(m5 == 2 && s.regions(on: d).count == 3)
        #expect(s.regions(on: d).allSatisfy { s.clip(in: $0.use.id)?.takes.count == 2 })
        // What was really sung at the last hook stays.
        let last = try #require(s.regions(on: d).last)
        s.delete(regions: [last.use.id])
        _ = Self.put(&s, st, "own", Self.sing([(55, 2)]), on: d, at: 50)
        let m6 = s.followCopies(of: u)
        #expect(m6 == 1 && s.clip(in: s.regions(on: d).last!.use.id)?.takes[0].file == "own")
    }
    @Test func aHarmonyGetsAGuideToSingTo() throws {
        let st = AudioStore()
        var (s, _) = Self.hooks(st)
        let m7 = s.guideHarmony(.harmonyAbove, of: "v", from: 0, to: 16, store: st)
        #expect(m7 == 4)
        let g = try #require(s.guide)
        // C, Eb, G, Eb in C minor: a third above is Eb, G, Bb, G.
        #expect(s.melody(on: g.id).map(\.pitch) == [51, 55, 58, 55])
        let m8 = s.guideHarmony(.harmonyBelow, of: "v", from: 0, to: 16, store: st)
        #expect(m8 == 4)
        #expect(s.guides.count == 2 && s.guides.filter { !$0.mute }.map(\.name) == ["Low Harmony Guide"])
        // Once more, and nothing piles up.
        _ = s.guideHarmony(.harmonyBelow, of: "v", from: 0, to: 16, store: st)
        let m9 = s.guideHarmony(.doubleLeft, of: "v", from: 0, to: 16, store: st)
        #expect(s.melody(on: s.guide!.id).count == 4 && m9 == 0)
    }

    @Test func theRangeIsFoundAndTheKeyFollows() throws {
        // From E2 to E4. Below C3 the voice gets weak, and above C4 as well.
        let x = (40...64).flatMap { p in Self.sing([(Double(p), 0.4), (0, 0.15)], p < 48 || p > 60 ? 0.05 : 0.25) }
        let r = try #require(VoiceRange([x]))
        #expect(abs(r.low - 40) <= 1 && abs(r.high - 64) <= 1, "\(r)")
        #expect(abs(r.strongLow - 48) <= 1 && abs(r.strongHigh - 60) <= 1, "\(r)")
        #expect(r.comfort.lowerBound > r.low + 2 && r.comfort.upperBound < r.high - 4, "\(r.comfort)")
        #expect(VoiceRange([Self.sing([(50, 1)])]) == nil && VoiceRange([[]]) == nil)
    }
    /// B minor was suggested for a song in F minor, because of the hook alone and the loudest notes. Verse 2 would have gone up to A3.
    @Test func theKeyFitsTheWholeSong() {
        let hook = [41, 44, 46, 48].map { (pitch: $0, length: 8.0) }
        let verse = [44, 48, 51].map { (pitch: $0, length: 6.0) }
        let c = 45...53  // A2 to F3
        let f = VoiceRange.fit(hook + verse, key: Key(5, .minor), comfort: c)
        #expect(f.shift == 2 && f.key.name == "G minor" && f.high == 53 && f.over == 0 && f.move == "2 semitones up", "\(f)")
        // A top note that's only sung three times counts all the same. It was 2 percent of the song.
        let rare = hook.flatMap { n in (0..<10).map { _ in n } } + [(51, 0.7), (51, 0.6), (51, 0.5), (37, 0.3), (39, 0.8)]
        #expect(VoiceRange.fit(rare, key: Key(5, .minor), comfort: c).shift == 2)
        // What fits already stays. A single wrong blip doesn't decide.
        #expect(VoiceRange.fit([46, 48, 51, 53].map { ($0, 4) } + [(30, 0.1), (70, 0.1)], key: Key(5, .minor), comfort: c).shift == 0)
        #expect(VoiceRange.fit([53, 55, 58, 60].map { ($0, 4) }, key: Key(5, .minor), comfort: c).move == "6 semitones down")
        // More than a voice has: the top is kept, and it's said what stays too low.
        let wide = VoiceRange.fit([41, 46, 51, 58].map { ($0, 4) }, key: Key(5, .minor), comfort: c)
        #expect(wide.over + wide.under > 5 && wide.over <= wide.under, "\(wide)")
        #expect(!VoiceRange.fit([], key: Key(0, .minor), comfort: c).known)
    }
    @Test func aNotedRangeIsRead() {
        #expect(VoiceRange.noted(in: "Likes tea.\nComfortable vocal range is A2–F3; higher notes feel thin.") == 45...53)
        #expect(VoiceRange.noted(in: "comfortable from F#2 to Bb3") == 42...58 && VoiceRange.noted(in: "Comfortable: G♯2 - E♭3") == 44...51)
        #expect(VoiceRange.noted(in: "low notes around G#2–Bb2 sound rough") == nil && VoiceRange.noted(in: "") == nil)
    }

    @Test func theMixFollowsTheSong() throws {
        let st = AudioStore()
        var (s, _) = Self.hooks(st)
        let m10 = s.newRegion(on: "k", at: 0, length: 64)
        let k = try #require(m10)
        _ = k
        s.write((0..<64).map { GridNote(lane: "", time: Double($0), pitch: [48, 55, 60, 63][$0 % 4], velocity: 0.8, length: 1) }, on: "k", from: 0, to: 64)
        let keys = s.track("k")!
        let p = try #require(VocalPreset.find("Emo Rap"))
        let r = try #require(ProducerMix.run(s, style: p, store: st))
        let v = r.song.track("v")!
        for l in v.automation ?? [] { #expect(l.points.allSatisfy { (0...1).contains($0.value) } && l.points == l.points.sorted { $0.beat < $1.beat }, "\(l)") }
        #expect(Set((v.automation ?? []).map(\.target)) == ["volume", "send.reverb", "send.echo"])
        let beat = Exporter.render(Exporter.backing(r.song), store: st, tail: 0)
        let sung = Exporter.render(ProducerMix.bare(r.song), store: st, stem: "v", tail: 0)
        let hook = try #require(ProducerMix.over(sung, beat, from: 0, to: 16, in: r.song))
        let verse = try #require(ProducerMix.over(sung, beat, from: 16, to: 32, in: r.song))
        // The verse was sung at half the strength, and both lie where they belong.
        #expect(abs(hook + 3.5) < 1 && abs(verse + 4.75) < 1, "hook \(hook), verse \(verse)")
        #expect(r.missing.first?.contains("Double Left") == true)
        // A real double makes the effect unnecessary.
        var d = s
        let m11 = d.addLayer(.doubleLeft, of: "v")
        let t = try #require(m11)
        _ = Self.put(&d, st, "double", Self.sing([(0, 0.2), (48, 1.5), (51, 1.5), (55, 1.5), (0, 1), (51, 1)], 0.1), on: t, at: 1)
        let q = try #require(ProducerMix.run(d, style: p, store: st))
        #expect(!q.song.track("v")!.effects.contains { $0.type == "doubler" } && v.effects.contains { $0.type == "doubler" })
        let lead = Exporter.render(ProducerMix.bare(q.song), store: st, stem: "v", tail: 0)
        let two = Exporter.render(ProducerMix.bare(q.song), store: st, stem: t, tail: 0)
        #expect(abs(try #require(ProducerMix.over(two, lead, from: 0, to: 16, in: q.song)) + 8) < 1)
        // Mixed twice it's the same mix.
        let again = try #require(ProducerMix.run(r.song, style: p, store: st))
        #expect(abs(again.song.track("v")!.volume - v.volume) < 0.6 && again.song.track("k")!.effects.count == r.song.track("k")!.effects.count)
        #expect(r.song.track("k")!.volume == keys.volume && r.song.track("k")!.automation == keys.automation)
        // Something changed while it was worked out: that stays.
        var now = s
        now.tracks[0].name = "Me"
        now.delete(regions: [now.regions(on: "k")[0].use.id])
        ProducerMix.bring(r.song, into: &now)
        #expect(now.tracks[0].name == "Me" && now.regions(on: "k").isEmpty && now.tracks[0].effects == v.effects)
    }
    /// Words that come in only here and there were set up by hand. The mix leaves them alone.
    @Test func whatOnlyAnswersIsLeftAlone() {
        let st = AudioStore()
        var (s, _) = Self.hooks(st)
        var t = Track(id: "r", name: "Repeats", kind: .audio, volume: -11)
        t.automation = [AutomationLane(target: "volume", points: [AutomationPoint(0, 0.5), AutomationPoint(4, 0.2)])]
        s.tracks.insert(t, at: 1)
        _ = Self.put(&s, st, "word", Self.sing([(50, 0.6)]), on: "r", at: 28)
        #expect(ProducerMix.leads(s).map(\.id) == ["v"])
        #expect(ProducerMix.leads(Self.song()).isEmpty)
    }
}
