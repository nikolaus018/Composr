import Foundation
import Testing

@testable import ComposrCore

/// Random songs, changed at random. Whatever is cut, moved or copied, the music that wasn't meant has to stay as it was.
@Suite struct ShuffleTests {
    /// COMPOSR_SHUFFLE is how many times as many songs.
    static let many = ProcessInfo.processInfo.environment["COMPOSR_SHUFFLE"].flatMap(Int.init) ?? 1
    static let first = ProcessInfo.processInfo.environment["COMPOSR_SEED"].flatMap(Int.init) ?? 0
    struct Dice: RandomNumberGenerator {
        var s: UInt64
        init(_ n: Int) { s = UInt64(n) &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678 }
        mutating func next() -> UInt64 {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
    static func song(_ d: inout Dice) -> Song {
        var s = Song(name: "x", tempo: Double(Int.random(in: 70...150, using: &d)), key: Key(Int.random(in: 0..<12, using: &d), .minor))
        s.tracked = true
        s.tracks = [
            Track(id: "k", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: "b", name: "Bass", kind: .instrument, sound: Sound(preset: "Grand Piano")), Track(id: "v", name: "Voice", kind: .audio),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        if Bool.random(using: &d) { s.setMeter([3, 5, 4, 6][Int.random(in: 0..<4, using: &d)], 4, from: s.barLines.beat(4)) }
        if Bool.random(using: &d) { s.setMeter(4, 4, from: s.barLines.beat(9)) }
        func bar(_ n: Int) -> Double { s.barLines.beat(Double(n)) }
        for t in ["k", "b"] {
            var n = 0
            while n < 12 {
                let long = Int.random(in: 1...4, using: &d)
                if Int.random(in: 0..<4, using: &d) > 0, let u = s.newRegion(on: t, at: bar(n), length: bar(n + long) - bar(n)) {
                    let p = s.region(u)!
                    let i = s.sectionIndex(p.use.section)!
                    let notes = (0..<Int.random(in: 1...10, using: &d)).map { _ in
                        GridNote(
                            lane: "", time: Double(Int.random(in: 0..<Int(p.length * 4), using: &d)) / 4, pitch: Int.random(in: 40...80, using: &d),
                            velocity: Double(Int.random(in: 3...9, using: &d)) / 10, length: Double(Int.random(in: 1...6, using: &d)) / 4, exact: true)
                    }
                    var unique: [NoteKey: GridNote] = [:]
                    for x in notes { unique[NoteKey(x)] = x }
                    let lane = Lane(name: "Notes", rhythm: "")
                    let (l, r) = NoteEdit.write(
                        unique.values.map {
                            var x = $0
                            x.lane = lane.id
                            return x
                        }, to: lane, in: SectionContext(song: s, section: s.sections[i]), grid: 0.25)
                    s.rhythms.append(r)
                    s.sections[i].parts[t]!.lanes = [l]
                    if Int.random(in: 0..<4, using: &d) == 0 { s.arrangement[s.arrangement.count - 1].variation.transpose = 12 }
                    if Int.random(in: 0..<5, using: &d) == 0 {
                        s.loop(u, until: p.end + p.length * 0.5)
                        s.makeRoom(for: [u])
                    }
                    if Int.random(in: 0..<5, using: &d) == 0 { s.copy([u], by: bar(n + long) - bar(n), linked: true) }
                }
                n += long
            }
        }
        for k in 0..<3 where Bool.random(using: &d) {
            let c = AudioClip(
                name: "Voice", start: 0, length: Double(Int.random(in: 6...14, using: &d)),
                takes: [Take(name: "Take 1", file: "f\(k)", offset: Double(k) * 0.5)], tempo: s.tempo, stretch: .voice)
            s.newRecording(c, on: "v", at: bar(k * 4), name: "Voice")
        }
        s.harmony = (0..<6).map { ChordEvent(beat: bar($0 * 2), chord: Chord(root: Int.random(in: 0..<12, using: &d), suffix: "m")) }
        s.markers = [Marker(id: "m0", name: "Intro", at: 0, length: bar(4)), Marker(id: "m1", name: "Verse", at: bar(4), length: bar(8) - bar(4)),
            Marker(id: "m2", name: "Hook", at: bar(8), length: bar(12) - bar(8))]
        if Bool.random(using: &d) { s.setKey(Key(Int.random(in: 0..<12, using: &d), .major), from: bar(6)) }
        if Bool.random(using: &d) { s.setTempo(Double(Int.random(in: 70...150, using: &d)), from: bar(5)) }
        s.tracks[0].automation = [
            AutomationLane(
                target: "volume",
                points: (0..<6).map {
                    AutomationPoint(bar($0 * 2) + Double.random(in: 0...2, using: &d), Double.random(in: 0...1, using: &d), hold: Bool.random(using: &d))
                })
        ]
        s.lyrics = Lyrics.setting(Dictionary(uniqueKeysWithValues: (0..<6).map { ($0, bar($0 * 2) + 1) }), in: (0..<6).map { "line \($0)" }.joined(separator: "\n"), s.barLines)
        return s
    }
    /// What's heard and seen between two beats, counted from the first.
    static func facts(_ s: Song, _ a: Double, _ b: Double, words: Bool = true) -> [String] {
        // Off the round numbers, so a millionth of a beat never decides between two of them.
        func r(_ x: Double) -> Double { ((x + 0.0037) * 50).rounded() / 50 + 0 }
        var o: [String] = []
        for p in s.placed where p.use.muted != true && p.natural > 0 {
            guard let x = s.effective(p.use), let t = x.track, let part = x.parts[t], let cx = s.regionContext(p.use.id) else { continue }
            for k in stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural) {
                for n in Resolver.resolve(part, in: cx, rhythms: s.rhythms, feels: []) {
                    let at = p.origin + k + n.start
                    guard at >= p.start - 0.001, at < p.end - 0.001, at >= a - 0.001, at < b - 0.001 else { continue }
                    o.append("\(t) note \(n.pitch + p.use.variation.transpose) at \(r(at - a)) v\(r(n.velocity))")
                }
            }
        }
        for z in stride(from: a + 0.26, to: b, by: 0.5) {
            var here = "at \(r(z - a)):"
            for q in s.placed where s.track(of: q.use) == "v" && q.start <= z && q.end > z {
                guard let c = s.clip(in: q.use.id) else { continue }
                here += " \(c.takes[0].file)@\(r(c.takes[0].offset + (z - q.origin) * 60 / c.tempo))"
            }
            if let l = s.tracks[0].automation?.first {
                let q = l.points.sorted { $0.beat < $1.beat }
                here += q.last { $0.beat <= z }?.off == true ? " off" : " vol \((AutomationLane(target: "", points: q).value(at: z)! * 20 + 0.137).rounded() / 20)"
            }
            here += " \(s.chords(from: z, to: z + 0.01).first?.chord.symbol() ?? "-") \(s.key(at: z).name) \(r(s.bpm(at: z))) \(s.barLines.run(at: z).top)"
            here += " beat \(r(z - s.barLines.down(z)))"
            here += " \(s.markers?.first { $0.at <= z && $0.end > z }?.name ?? "")"
            o.append(here)
        }
        if words { for c in Lyrics.cues(s.lyrics ?? "", s.barLines) where c.beat >= a - 0.01 && c.beat < b - 0.01 { o.append("words \(c.line) at \(r(c.beat - a))") } }
        return o.sorted()
    }
    static func odd(_ x: [String], _ y: [String]) -> String {
        let (a, b) = (Set(x), Set(y))
        return "lost: \(a.subtracting(b).sorted().prefix(3)) new: \(b.subtracting(a).sorted().prefix(3))"
    }
    /// A recording with everything on it that can be done to one.
    static func recording(_ d: inout Dice) -> Song {
        var s = Song(name: "x", tempo: Double(Int.random(in: 80...140, using: &d)), key: Key(0, .minor))
        s.tracked = true
        s.tracks = [Track(id: "v", name: "Voice", kind: .audio), Track(id: Song.masterID, name: "M", kind: .master)]
        let takes = (0..<Int.random(in: 1...3, using: &d)).map { Take(id: "t\($0)", name: "Take \($0 + 1)", file: "f\($0)", offset: Double(Int.random(in: 0...20, using: &d)) / 10) }
        var c = AudioClip(id: "c", name: "Voice", start: 0, length: 16, takes: takes, tempo: s.tempo, stretch: .voice)
        c.comp = [CompSpan(start: 0, take: takes[0].id)]
        for b in [5.0, 11] where Bool.random(using: &d) { c.comp.append(CompSpan(start: b + Double.random(in: -1...1, using: &d), take: takes.randomElement(using: &d)!.id)) }
        func whose() -> ID? { takes.count > 1 && Bool.random(using: &d) ? takes.randomElement(using: &d)!.id : nil }
        if Bool.random(using: &d) {
            c.timing = stride(from: 0.8, to: c.seconds - 0.6, by: 1.1).map { TimeEdit(at: $0, to: $0 + Double.random(in: -0.15...0.15, using: &d), take: nil) }
        }
        if Bool.random(using: &d) { c.levels = [LevelEdit(from: 1, to: 2.5, gain: -6, take: whose()), LevelEdit(from: 3, to: 4.2, gain: 3, take: whose())] }
        if Bool.random(using: &d) { c.tuning.edits = [PitchEdit(time: 0.6, pitch: 60, take: whose(), until: 1.9), PitchEdit(time: 3.3, pitch: 62, take: whose(), until: 5.1)] }
        if Bool.random(using: &d), c.timing == nil, c.tuning.edits.isEmpty { c.backwards = true }
        s.newRecording(c, on: "v", at: 8, name: "Voice")
        return s
    }
    /// Which moment of which take is heard, how loud and at which pitch.
    static func sung(_ s: Song) -> [String] {
        stride(from: 7.03, to: 26, by: 0.21).map { t in
            var o = "at \((t * 100).rounded() / 100):"
            for p in s.regions(on: "v") where p.start <= t && p.end > t {
                guard let c = s.clip(in: p.use.id) else { continue }
                let h = (t - p.origin) * 60 / c.tempo
                let q = c.bend.sung(h)
                // Which take it is counts from where the file begins, how loud from what's heard first.
                let r = c.compRegions.last { $0.start <= c.source(h, c.bend) * c.tempo / 60 + 1e-9 } ?? c.compRegions[0]
                let pin = c.tuning.edits.first { $0.time <= q && $0.until ?? 0 > q && ($0.take == nil || $0.take == r.take.id) }
                o += " \(r.take.file)@\(((r.take.offset + c.source(h, c.bend)) * 50).rounded() / 50) \(c.level(at: q, take: r.take.id)) \(pin?.pitch ?? 0)"
            }
            return o
        }
    }
    @Test func cuttingUpARecordingChangesNothingOfWhatsHeard() {
        var wrong: [String: String] = [:]
        for n in 0..<400 * Self.many {
            var d = Dice(n + 9000)
            let s = Self.recording(&d)
            let all = Self.sung(s)
            func same(_ what: String, _ t: Song, but: ClosedRange<Double>? = nil) {
                let now = Self.sung(t)
                let odd = zip(all, now).filter { a, b in
                    if a == b { return false }
                    // A hundredth of a second to either side is the same moment.
                    let x = a.split(separator: " "), y = b.split(separator: " ")
                    return !(x.count == y.count && zip(x, y).allSatisfy { p, q in
                        let u = p.split(separator: "@"), v = q.split(separator: "@")
                        return p == q || u.count == 2 && v.count == 2 && u[0] == v[0] && abs(Double(u[1])! - Double(v[1])!) < 0.025
                    })
                }
                // Right on an edge a thousandth decides, so one odd moment isn't a finding.
                if odd.count > 2, wrong[what] == nil { wrong[what] = "recording \(n): \(odd.count) moments, like \(odd[1])" }
            }
            let u = s.regions(on: "v")[0].use.id
            let a = Double.random(in: 9...15, using: &d)
            let b = Double.random(in: 16...23, using: &d)
            var t = s
            let second = t.split(u, at: a)
            same("cut", t)
            if let second { t.split(second, at: b) }
            same("cut twice", t)
            let whole = t.join(t.regions(on: "v").map(\.use.id))
            if whole != nil { same("cut and joined", t) }
            t = s
            t.trim(u, end: b)
            t.trim(u, end: 24, seconds: ["f0": 60, "f1": 60, "f2": 60])
            t.trim(u, start: a)
            t.trim(u, start: 8)
            if s.clip(in: u)!.timing == nil, s.clip(in: u)!.levels == nil, s.clip(in: u)!.tuning.edits.isEmpty, s.clip(in: u)!.comp.count == 1 { same("edges in and out", t) }
            t = s
            t.move([u], by: 32)
            t.move([u], by: -32)
            same("moved", t)
            t = s
            t.paste(s.excerpt(a, b, tracks: ["v"]), at: 100)
            t.delete(regions: t.regions(on: "v").filter { $0.start > 50 }.map(\.use.id))
            same("copied from", t)
        }
        for (k, v) in wrong.sorted(by: { $0.key < $1.key }) { Issue.record("\(k), \(v)") }
    }
    @Test func singingAgainLeavesTheRestAsItWas() {
        var wrong: [String: String] = [:]
        for n in 0..<400 * Self.many {
            var d = Dice(n + 20000)
            var s = Self.recording(&d)
            guard s.clip(in: s.regions(on: "v")[0].use.id)?.backwards != true else { continue }
            if Bool.random(using: &d) { s.split(s.regions(on: "v")[0].use.id, at: 14) }
            let a = (Double.random(in: 7.2...20, using: &d) * 4).rounded() / 4
            let long = (Double.random(in: 2...6, using: &d) * 4).rounded() / 4
            let all = Self.sung(s)
            var t = s
            let spb = 60 / s.tempo
            let f = AudioFile(id: "new", name: "new", seconds: 60, channels: 1)
            t.keep(onTrack: "v", take: f, offset: 5, start: a, beats: long, tempo: s.tempo, gain: nil)
            let now = Self.sung(t)
            // Next to it, words that were moved go back to where they were sung, up to the next one that's held.
            let near = s.regions(on: "v").contains { s.clip(in: $0.use.id)?.timing != nil } ? 3.0 : 0.1
            for (i, (x, y)) in zip(all, now).enumerated() {
                let at = 7.03 + Double(i) * 0.21
                if at > a + 0.1, at < a + long - 0.1 {
                    let q = 5 + (at - a) * spb
                    let ok = y.split(separator: " ").contains { $0.hasPrefix("new@") && abs(Double($0.dropFirst(4))! - q) < 0.03 }
                    if !ok, wrong["the new take"] == nil { wrong["the new take"] = "recording \(n), \(a) for \(long): \(y), not new@\(q)" }
                } else if at < a - near || at > a + long + near {
                    let p = x.split(separator: " "), r = y.split(separator: " ")
                    // A pinned note belongs to one take, so over a join of two only the place counts.
                    let one = s.clip(in: s.regions(on: "v")[0].use.id)!.takes.count == 1
                    let ok = x == y || p.count == r.count && zip(p, r).allSatisfy { u, v in
                        let g = u.split(separator: "@"), h = v.split(separator: "@")
                        return u == v || !one && g.count == 1 && h.count == 1 || g.count == 2 && h.count == 2 && g[0] == h[0] && abs(Double(g[1])! - Double(h[1])!) < 0.03
                    }
                    if !ok, wrong["what was there"] == nil { wrong["what was there"] = "recording \(n), \(a) for \(long): \(x) became \(y)" }
                }
            }
        }
        for (k, v) in wrong.sorted(by: { $0.key < $1.key }) { Issue.record("\(k), \(v)") }
    }
    @Test func aTakeOnATrackOfItsOwnSoundsWhereItWas() throws {
        var wrong: [String: String] = [:]
        /// Everything that's sung, on any track.
        func heard(_ s: Song) -> [Set<String>] {
            stride(from: 7.03, to: 26, by: 0.21).map { t in
                var o = Set<String>()
                for v in s.tracks where v.kind == .audio {
                    for p in s.regions(on: v.id) where p.start <= t && p.end > t {
                        guard let c = s.clip(in: p.use.id) else { continue }
                        let h = (t - p.origin) * 60 / c.tempo
                        for w in c.voices {
                            let q = c.bend(in: w).sung(h)
                            guard let r = w.last(where: { $0.start <= q * c.tempo / 60 && $0.end > q * c.tempo / 60 }) else { continue }
                            o.insert("\(r.take.file)@\(((r.take.offset + q) * 20 + 0.013).rounded() / 20) \(c.level(at: q, take: r.take.id))")
                        }
                    }
                }
                return o
            }
        }
        for n in 0..<300 * Self.many {
            var d = Dice(n + 40000)
            var s = Self.recording(&d)
            let u = s.regions(on: "v")[0].use
            guard let k = s.sectionIndex(u.section), let c = s.clip(in: u.id), c.takes.count > 1, c.backwards != true, c.timing == nil else { continue }
            _ = k
            let one = try #require(c.compRegions.last?.take.id)
            guard c.compRegions.contains(where: { $0.take.id != one }) else { continue }
            let was = heard(s)
            guard let v = s.layer(take: one, of: c.id, on: "v", in: u.section) else { continue }
            let there = heard(s)
            func compare(_ what: String, _ now: [Set<String>]) {
                let odd = zip(was, now).filter { !$0.0.isSubset(of: $0.1) }
                if odd.count > 2, wrong[what] == nil { wrong[what] = "recording \(n): \(odd.count) moments, like \(odd[1])" }
            }
            compare("on its own", there)
            guard let r = s.regions(on: v).first, let own = s.clip(in: r.use.id) else { continue }
            let back = s.join(clip: own.id, of: v, into: "v", in: r.use.section)
            #expect(back)
            compare("and back", heard(s))
        }
        for (k, v) in wrong.sorted(by: { $0.key < $1.key }) { Issue.record("\(k), \(v)") }
    }
    /// The notes, recordings and settings of one track.
    static func track(_ s: Song, _ t: ID, as name: ID? = nil) -> [String] {
        s.regions(on: t).flatMap { p -> [String] in
            guard let x = s.effective(p.use)?.parts[t], let cx = s.regionContext(p.use.id) else { return [] }
            let rounds = Array(stride(from: 0, to: p.end - p.origin - 0.001, by: p.natural))
            return ["region \(p.start) \(p.length) \(p.use.muted == true)"] + rounds.flatMap { k in
                Resolver.resolve(x, in: cx, rhythms: s.rhythms, feels: s.feels).filter { p.origin + k + $0.start >= p.start - 0.001 && p.origin + k + $0.start < p.end - 0.001 }.map {
                    "\($0.pitch + p.use.variation.transpose) \((($0.start + k + p.origin) * 1000).rounded()) \(($0.velocity * 1000).rounded())"
                }
            } + x.clips.map { "\($0.takes.map(\.file)) \($0.length) \($0.comp.map(\.start))" }
        }.sorted()
    }
    /// Something a person might do to a song.
    static func change(_ s: inout Song, _ d: inout Dice) {
        let r = s.arrangement.map(\.id)
        guard let u = r.randomElement(using: &d), let p = s.region(u), let t = s.track(of: p.use) else { return }
        switch Int.random(in: 0..<12, using: &d) {
        case 0: s.split(u, at: p.start + p.length * 0.4)
        case 1: s.move([u], by: Double(Int.random(in: -8...16, using: &d)))
        case 2: s.copy([u], by: Double(Int.random(in: 4...24, using: &d)), linked: Bool.random(using: &d))
        case 3: s.delete(regions: [u])
        case 4: s.trim(u, end: p.start + p.length * 0.7)
        case 5: s.crop(u)
        case 6: s.tracks[s.trackIndex(t)!].volume = Double(Int.random(in: -30...0, using: &d))
        case 7: s.insertTime(at: s.barLines.beat(3), 8)
        case 8: s.transpose(2)
        case 9: s.addAlternative(to: t, copy: Bool.random(using: &d))
        case 10: s.join(s.regions(on: t).prefix(2).map(\.use.id))
        default: s.unlink(u)
        }
        s.prune()
    }
    @Test func whatsBroughtBackIsWhatItWas() throws {
        var wrong: [String: String] = [:]
        for n in 0..<200 * Self.many {
            var d = Dice(n + 60000)
            let a = Self.song(&d)
            var b = a
            for _ in 0..<Int.random(in: 1...8, using: &d) { Self.change(&b, &d) }
            for t in ["k", "b", "v"] {
                var c = SongDiff.take(track: t, from: a, into: b)
                c.prune()
                if Self.track(c, t) != Self.track(a, t), wrong["a track from a version"] == nil { wrong["a track from a version"] = "song \(n), \(t): \(Self.odd(Self.track(a, t), Self.track(c, t)))" }
                if c.track(t)?.volume != a.track(t)?.volume { wrong["its volume"] = "song \(n)" }
                for o in ["k", "b", "v"] where o != t && Self.track(c, o) != Self.track(b, o) && wrong["the other tracks"] == nil {
                    wrong["the other tracks"] = "song \(n), \(o) for \(t): \(Self.odd(Self.track(b, o), Self.track(c, o)))"
                }
                // Into another song, with everything on it.
                var e = Song(name: "new", tempo: a.tempo, key: a.key)
                e.tracked = true
                e.tracks = [Track(id: Song.masterID, name: "M", kind: .master)]
                e.meterTop = a.meterTop
                e.meterBottom = a.meterBottom
                guard let new = e.bring(track: t, from: b, content: true)?.track else {
                    wrong["a track for another song"] = "song \(n), \(t): nothing came"
                    continue
                }
                e.prune()
                e.harmony = b.harmony
                e.keyTrack = b.keyTrack
                e.meterTrack = b.meterTrack
                e.key = b.key
                if Self.track(e, new) != Self.track(b, t), wrong["a track for another song"] == nil { wrong["a track for another song"] = "song \(n), \(t): \(Self.odd(Self.track(b, t), Self.track(e, new)))" }
            }
            // One region that was changed or deleted.
            for x in a.sections.shuffled(using: &d).prefix(2) {
                guard let t = x.track else { continue }
                var c = SongDiff.take(section: x.id, from: a, into: b)
                c.prune()
                let then = a.sections.first { $0.id == x.id }!, now = c.section(x.id)
                if now?.parts[t]?.lanes.count != then.parts[t]?.lanes.count || now.map({ c.length(of: $0) }) != a.length(of: then), wrong["a region from a version"] == nil {
                    wrong["a region from a version"] = "song \(n), \(x.name): \(now.map { "\(c.length(of: $0))" } ?? "gone") instead of \(a.length(of: then))"
                }
            }
        }
        for (k, v) in wrong.sorted(by: { $0.key < $1.key }) { Issue.record("\(k), \(v)") }
    }
    /// What a file for other programs and the sheet music say about a song.
    @Test func filesAndSheetsHoldTheWholeSong() {
        var wrong: [String: String] = [:]
        var notes = 0
        var bars = 0
        func say(_ k: String, _ n: Int, _ t: String) { if wrong[k] == nil { wrong[k] = "song \(n): \(t)" } }
        for n in 0..<150 * Self.many {
            var d = Dice(n + 5000)
            let s = Self.song(&d)
            guard let m = MIDIFile.read(MIDIFile.data(s)) else {
                say("MIDI", n, "can't be read")
                continue
            }
            for t in ["k", "b"] {
                let name = s.track(t)!.name
                func key(_ p: Int, _ b: Double) -> String { "\(p)@\(((b + 0.01) * 24).rounded() / 24)" }
                let was = s.played(on: t)
                notes += was.count
                let now = m.parts.first { $0.name == name }?.notes ?? []
                let (x, y) = (Set(was.map { key($0.pitch, $0.start) }), Set(now.map { key($0.pitch, $0.start) }))
                if x != y { say("MIDI notes", n, "\(name): lost \(x.subtracting(y).sorted().prefix(4)) new \(y.subtracting(x).sorted().prefix(4))") }
                guard let sheet = s.score(of: t) else {
                    if !was.isEmpty { say("sheet", n, "none for \(name)") }
                    continue
                }
                var heads = Set<String>()
                for b in sheet.bars {
                    bars += 1
                    for staff in b.staves {
                        var at = b.at
                        for e in staff {
                            if abs(e.at - at) > 0.02, abs(e.at - (at - b.at)) > 0.02 { say("sheet: bar in order", n, "\(name) bar \(b.number): \(e.at) instead of \(at)") }
                            at += e.long
                            for h in e.heads { heads.insert("\(h.pitch)") }
                        }
                        if !staff.isEmpty, abs(at - b.at - b.length) > 0.02 { say("sheet: bar is full", n, "\(name) bar \(b.number) holds \(at - b.at) of \(b.length)") }
                    }
                }
                let missing = Set(was.map { "\($0.pitch)" }).subtracting(heads)
                if !missing.isEmpty { say("sheet: notes", n, "\(name) misses \(missing.sorted())") }
            }
            if let t = m.tempo, abs(t - s.tempo) > 0.01 { say("MIDI tempo", n, "\(t) \(s.tempo)") }
            let k = [KeyChange(beat: 0, key: s.key)] + (s.keyTrack ?? [])
            if m.keys.map({ "\($0.key.tonic) \($0.beat)" }) != k.map({ "\($0.key.tonic) \($0.beat)" }) { say("MIDI keys", n, "\(m.keys) \(k)") }
            let q = [MeterChange(beat: 0, top: s.meterTop, bottom: s.meterBottom)] + (s.meterTrack ?? [])
            if m.meters.map({ "\($0.top) \($0.beat)" }) != q.map({ "\($0.top) \($0.beat)" }) { say("MIDI time signatures", n, "\(m.meters) \(q)") }
            if m.names.map(\.name) != (s.markers ?? []).map(\.name) { say("MIDI parts", n, "\(m.names)") }
        }
        #expect(notes > 3000 && bars > 2000, "compared \(notes) notes, \(bars) bars")
        for (k, v) in wrong.sorted(by: { $0.key < $1.key }) { Issue.record("\(k), \(v)") }
    }
    @Test func whatIsntMeantStaysAsItWas() {
        var wrong: [String: (Int, String)] = [:]
        func same(_ what: String, _ n: Int, _ x: [String], _ y: [String]) { if x != y, wrong[what] == nil { wrong[what] = (n, Self.odd(x, y)) } }
        for n in Self.first..<Self.first + 150 * Self.many {
            var d = Dice(n)
            let s = Self.song(&d)
            let end = max(s.totalBeats, s.barLines.beat(12))
            let all = Self.facts(s, 0, end)
            let a = s.barLines.beat(Double(Int.random(in: 1...5, using: &d)))
            let b = s.barLines.beat(Double(Int.random(in: 6...10, using: &d)))
            var t = s
            t.split(tracks: t.everything, at: a + Double(Int.random(in: 0...7, using: &d)) / 2)
            same("split", n, all, Self.facts(t, 0, end))
            t = s
            for u in t.arrangement.map(\.id) { t.crop(u) }
            same("crop", n, all, Self.facts(t, 0, end))
            t = s
            let room = 3 * s.barLength(at: a)
            t.insertTime(at: a, room)
            same("room made: before", n, Self.facts(s, 0, a), Self.facts(t, 0, a))
            same("room made: after", n, Self.facts(s, a, end), Self.facts(t, a + room, end + room))
            t.deleteTime(a, a + room)
            same("room made and taken again", n, all, Self.facts(t, 0, end))
            t = s
            t.deleteTime(a, b)
            same("time cut: before", n, Self.facts(s, 0, a), Self.facts(t, 0, a))
            same("time cut: after", n, Self.facts(s, b, end), Self.facts(t, a, end - b + a))
            t = s
            t.repeatTime(a, b, tracks: t.everything, times: 1, moving: true)
            same("repeated: first", n, Self.facts(s, 0, b), Self.facts(t, 0, b))
            same("repeated: again", n, Self.facts(s, a, b, words: false), Self.facts(t, b, 2 * b - a, words: false))
            same("repeated: after", n, Self.facts(s, b, end), Self.facts(t, 2 * b - a, end + b - a))
            t = s
            let v = s.markers![1]
            t.move(part: "m1", to: 0)
            same("part moved: itself", n, Self.facts(s, v.at, v.end), Self.facts(t, 0, v.length))
            same("part moved: what it jumped", n, Self.facts(s, 0, v.at), Self.facts(t, v.length, v.end))
            same("part moved: after", n, Self.facts(s, v.end, end), Self.facts(t, v.end, end))
            t = s
            t.move(part: "m1", to: s.markers![2].end)
            let h = s.markers![2]
            same("part moved later: itself", n, Self.facts(s, v.at, v.end), Self.facts(t, v.at + h.length, h.end))
            same("part moved later: what it jumped", n, Self.facts(s, h.at, h.end), Self.facts(t, v.at, v.at + h.length))
            t = s
            t.prune()
            t.absorb()
            same("tidied", n, all, Self.facts(t, 0, end))
            if let x = try? JSONEncoder().encode(s), let y = try? JSONDecoder().decode(Song.self, from: x) { same("saved", n, all, Self.facts(y, 0, end)) }
            t = s
            t.deleteTime(0, a)
            same("beginning cut", n, Self.facts(s, a, end), Self.facts(t, 0, end - a))
            t = s
            t.copy(part: "m1", to: s.markers![0].end)
            same("part copied: itself", n, Self.facts(s, v.at, v.end, words: false), Self.facts(t, v.at, v.end, words: false))
            same("part copied: after", n, Self.facts(s, v.at, end), Self.facts(t, v.end, end + v.length))
            t = s
            t.copy(part: "m1", to: 0, linked: false)
            same("part copied to the front", n, Self.facts(s, v.at, v.end, words: false), Self.facts(t, 0, v.length, words: false))
            same("part copied to the front: after", n, all, Self.facts(t, v.length, end + v.length))
            t = s
            // Recordings fade into what they were put on, so only the notes.
            t.paste(s.excerpt(a, b, tracks: ["k", "b"]), at: a)
            same("pasted onto itself", n, all, Self.facts(t, 0, end))
            t = s
            for u in t.arrangement.map(\.id) { t.unlink(u) }
            same("unlinked", n, all, Self.facts(t, 0, end))
            for track in ["k", "b"] {
                let l = s.regions(on: track)
                guard let last = l.last, let one = l.randomElement(using: &d) else { continue }
                t = s
                t.join(l.map(\.use.id))
                same("joined", n, all, Self.facts(t, 0, end))
                t = s
                t.move([last.use.id], by: 64)
                t.move([last.use.id], by: -64)
                same("moved there and back", n, all, Self.facts(t, 0, end))
                // Pulled in to less than one round, it doesn't go round any more.
                guard one.skip + one.length < one.natural + 0.001 else { continue }
                t = s
                t.trim(one.use.id, end: one.start + one.length * 0.5)
                t.trim(one.use.id, end: one.end)
                same("end pulled in and out", n, all, Self.facts(t, 0, end))
                t = s
                t.trim(one.use.id, start: one.start + one.length * 0.5)
                t.trim(one.use.id, start: one.start)
                same("front pulled in and out", n, all, Self.facts(t, 0, end))
                t = s
                t.addAlternative(to: track, copy: true)
                same("alternative copied", n, all, Self.facts(t, 0, end))
                if let was = t.track(track)?.alternatives?.first?.id {
                    t.addAlternative(to: track, copy: false)
                    t.switchAlternative(of: track, to: was)
                    same("alternative there and back", n, all, Self.facts(t, 0, end))
                }
            }
            let quiet = s.barLines.beat(3)
            if s.meterTrack?.contains(where: { abs($0.beat - quiet) < 0.01 }) != true {
                t = s
                t.setMeter(7, 8, from: quiet)
                t.remove(.meter, at: quiet)
                same("time signature there and gone", n, all, Self.facts(t, 0, end))
            }
        }
        for (k, v) in wrong.sorted(by: { $0.key < $1.key }) { Issue.record("\(k), song \(v.0): \(v.1)") }
    }
}
