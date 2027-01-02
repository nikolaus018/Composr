import ComposrCore
import Foundation

/// What was sung in a recording, judged the way a vocal coach would: which notes, how close to pitch, how in time, how loud.
/// Always measured on the voice itself, before any pitch correction.
public struct Singing: Sendable {
    public struct Note: Sendable { public var beat: Double, length: Double, pitch: Double, cents: Double, to: Int }
    public struct Entry: Sendable { public var beat: Double, words: String, late: Double }
    /// Held notes with the nearest note of the key each was aiming for. Quick slides between notes are left out.
    public var notes: [Note] = []
    /// Of the time spent on held notes, how much was within a third of a semitone.
    public var onPitch = 0.0
    /// Which way it leans as a whole, in cents. Below zero is flat.
    public var lean = 0.0
    public var low = 0, high = 0
    /// How far each cued line came in from its place, in beats. The cues are a rough guide for reading along, so this never says whether someone was in time.
    public var entries: [Entry] = []
    /// How the notes compare with the guide melody that was there to sing along to, an octave lower or higher counting as the same. Nil without one.
    public struct Against: Sendable {
        /// Notes that were hit, and those that were sung at all.
        public var hit = 0, of = 0
        /// Where it was another note: what's sung there, and by how many semitones it was off.
        public var other: [(beat: Double, word: String, by: Double)] = []
    }
    public var guide: Against?
    /// Against the beat itself: how far the attacks sit behind it (above zero) or ahead, in milliseconds, and how closely they agree, from 0 to 1. Nil when there are too few to tell.
    public var timing: (late: Double, tight: Double)?
    /// Whether the attacks agree more than chance would make them. A verse was once moved by 45 ms because of a number that meant nothing.
    public var timed = false
    /// Notes that swing around their pitch, their usual speed (per second) and depth (cents).
    public var vibrato: (share: Double, rate: Double, depth: Double)?
    /// How many held notes begin more than half a semitone below and slide up.
    public var scooped = 0.0
    /// Decibels between the quiet and the loud notes.
    public var dynamics = 0.0
    /// The longest stretch without a breath, in seconds.
    public var breath = 0.0
    /// How far the background noise lies under the voice, in decibels, if there's enough to tell.
    public var room: Double?
    /// What's off about the sound of the recording, and how long the room rings, in seconds.
    public var traits: [VoiceTone.Trait] = [], ring: Double?
    /// What's left once pitch correction has done its work: how much of the time is on the note, and the held notes that still aren't. Nil without any.
    public var corrected: (onPitch: Double, off: [Note])?
    public var clipped = 0, loudness = -120.0, peak = -120.0
    public var seconds = 0.0
    public var key = Key(0, .minor), bar = 4.0, tempo = 120.0
    /// The bars of the whole song, also where the time signature changes on the way.
    public var lines = BarLines(bar: 4)
    /// Beats of the song left of what was listened to, so places are told as the ruler has them.
    public var before = 0.0

    /// - Parameters:
    ///   - at: where the recording starts in the song, in beats. `within`: the part of the song it can be heard in, if some of it is cut away.
    public init(_ clip: AudioClip, at: Double, song: Song, tempo now: Double? = nil, store: AudioStore, within: ClosedRange<Double>? = nil)
    {
        let x = store.flatten(clip)
        let one = x[0]
        let spb = 60 / clip.tempo
        let track = store.pitch(clip)
        let h = Double(PitchTrack.hop) / engineRate
        key = song.key
        bar = song.barLength(at: at)
        let barLines = song.barLines
        lines = barLines
        tempo = now ?? song.tempo
        var time = 0.0
        var good = 0.0
        var leans: [(Double, Double)] = []
        // Notes that were moved or held by hand count where they're heard.
        let bend = clip.bend
        func heard(_ t: Double) -> Double { at + bend.heard(t) / spb }
        let from = bend.sung(max(0, ((within?.lowerBound ?? at) - at) * spb))
        let to = bend.sung(min(clip.seconds, ((within?.upperBound ?? .infinity) - at) * spb))
        let all = VoiceAnalysis.notes(track).filter {
            $0.end > from + 0.05 && $0.start < to - 0.05 && clip.level(at: ($0.start + $0.end) / 2, take: nil) > LevelEdit.silent
        }
        // A line begins with its first sound after a breath, however short.
        var starts: [Double] = []
        var last = -1.0
        var began = 0.0
        for n in all {
            if n.start - last > 0.13 {
                starts.append(heard(n.start))
                began = n.start
            }
            last = n.end
            breath = max(breath, last - began)
        }
        // How far pitch correction moves every moment.
        let moves: [Float]? =
            clip.tuning.on && !clip.voices.isEmpty
            ? {
                var u = clip.tuning
                u.transpose = 0
                u.edits = clip.marks(in: clip.voices[0])
                return Tuner.curve(track, tuning: u, key: song.key, chords: song.harmony ?? [], beat: heard)
            }() : nil
        var after: (good: Double, off: [Note]) = (0, [])
        var levels: [Double] = []
        var scoops = 0
        var swings: [(rate: Double, depth: Double)] = []
        var held = 0
        for n in all where n.end - n.start >= 0.13 {
            // The pitch someone was aiming for is where the note settles, not the slide into it or the fall at its end.
            let a = min(track.midi.count, max(0, Int(n.start / h)))
            let b = min(track.midi.count, Int(n.end / h))
            let f = Array(track.midi[a..<max(a, b)])
            let core = f[(f.count / 5)..<max(f.count / 5 + 1, f.count * 17 / 20)].filter { $0 > 0 }.sorted()
            guard !core.isEmpty else { continue }
            let p = Double(core[core.count / 2])
            let to = Int(Tuner.target(p, .key, key, nil))
            let c = (p - Double(to)) * 100
            let w = min(1, n.end - n.start)
            notes.append(Note(beat: heard(n.start), length: heard(n.end) - heard(n.start), pitch: p, cents: c, to: to))
            time += w
            if abs(c) <= 33 { good += w }
            leans.append((c, w))
            if let moves, b > a {
                let mid = moves[(a + (b - a) / 5)..<max(a + (b - a) / 5 + 1, a + (b - a) * 17 / 20)].sorted()
                let q = p + Double(mid[mid.count / 2])
                let near = Tuner.target(q, .key, key, nil)
                let d = (q - near) * 100
                if abs(d) <= 33 {
                    after.good += w
                } else {
                    after.off.append(Note(beat: heard(n.start), length: heard(n.end) - heard(n.start), pitch: q, cents: d, to: Int(near)))
                }
            }
            let l = track.level[a..<max(a, b)].max() ?? 0
            if l > 0 { levels.append(20 * log10(Double(l))) }
            // After a breath or a consonant: does the voice arrive from below? Coming straight from another note is no slide.
            var k = a
            while k > 0, a - k < 24, track.midi[k - 1] > 0 { k -= 1 }
            if n.end - n.start > 0.25, a - k < 24 {
                held += 1
                if let q = track.midi[k..<min(b, a + 9)].min(), (0.5...5).contains(p - Double(q)) { scoops += 1 }
            }
            if n.end - n.start >= 0.45, let v = Singing.swing(Array(f[(f.count / 4)...]), h) { swings.append(v) }
        }
        seconds = time
        if moves != nil, time > 0 { corrected = (after.good / time, after.off) }
        onPitch = time > 0 ? good / time : 0
        scooped = held > 0 ? Double(scoops) / Double(held) : 0
        func middle(_ v: [(Double, Double)], _ q: Double = 0.5) -> Double {
            let s = v.sorted { $0.0 < $1.0 }
            let all = s.reduce(0) { $0 + $1.1 }
            var run = 0.0
            for p in s {
                run += p.1
                if run >= all * q { return p.0 }
            }
            return s.last?.0 ?? 0
        }
        lean = middle(leans)
        let p = notes.map { ($0.pitch, $0.length) }
        low = Int(middle(p, 0.04).rounded())
        high = Int(middle(p, 0.96).rounded())
        let lv = levels.map { ($0, 1.0) }
        dynamics = middle(lv, 0.9) - middle(lv, 0.1)
        let long = notes.filter { $0.length * spb >= 0.45 }.count
        if long >= 4, swings.count >= 2 {
            vibrato = (Double(swings.count) / Double(long), middle(swings.map { ($0.rate, 1) }), middle(swings.map { ($0.depth, 1) }))
        }
        // How loud it was in the file itself, before anything evens it out.
        var over = 0
        for r in clip.compRegions {
            let a = Int((max(from, r.start * spb) + r.take.offset) * engineRate)
            let b = Int((min(to, r.end * spb) + r.take.offset) * engineRate)
            for c in store.channels(r.take.file) ?? [] {
                var run = 0
                for i in max(0, a)..<max(0, a, min(c.count, b)) {
                    if abs(c[i]) > 0.985 {
                        run += 1
                        if run == 3 { over += 1 }
                    } else {
                        run = 0
                    }
                }
            }
        }
        clipped = over
        if clip.denoise ?? 0 == 0, clip.repair?.isolate ?? 0 == 0, let f = clip.heard.first?.take.file, let c = store.channels(f) {
            room = Denoiser.room(c[0])
        }
        // The end of a take, worked out in seconds or in beats, can differ by one sample. One in three takes asked for one that isn't there, and the app went down.
        let i0 = min(one.count, max(0, Int(from * engineRate)))
        let i1 = min(one.count, max(i0, Int(to * engineRate)))
        let m = Exporter.measure([Array(one[i0..<i1]), Array(x.last![i0..<i1])])
        loudness = m.integrated
        peak = m.peak
        let part = Array(one[i0..<i1])
        traits = VoiceTone.spectrum(part).map(VoiceTone.traits) ?? []
        ring = Repair.ring(part)
        let lines = (song.lyrics ?? "").components(separatedBy: "\n")
        let end = min(at + clip.length, within?.upperBound ?? .infinity)
        for q in Lyrics.cues(song.lyrics ?? "", barLines) where q.beat >= at + from / spb - 1 && q.beat < end - 0.5 {
            if let n = starts.filter({ abs($0 - q.beat) <= 2.5 }).min(by: { abs($0 - q.beat) < abs($1 - q.beat) }) {
                entries.append(Entry(beat: q.beat, words: Lyrics.words(lines[q.line]), late: n - q.beat))
            }
        }
        if let g = song.guide {
            var sung: [(note: GridNote, by: Double)] = []
            for n in song.melody(on: g.id) where n.time >= at - 0.01 && n.time < end - 0.1 {
                let a = bend.sung((n.time - at) * spb)
                let b = bend.sung((n.time + (n.length ?? 0.25) - at) * spb)
                guard b > from, a < to, b > a else { continue }
                // Nobody comes in to the millisecond, so what's a little early or late still belongs to its note.
                let f = track.midi[min(track.midi.count, max(0, Int((a + 0.02) / h)))..<min(track.midi.count, max(0, Int((b + 0.06) / h)))]
                    .filter { $0 > 0 }.sorted()
                guard Double(f.count) * h > min(0.09, (b - a) * 0.3) else { continue }
                sung.append((n, Double(f[f.count / 2]) - Double(n.pitch)))
            }
            if !sung.isEmpty {
                let d = sung.map(\.by).sorted()
                let octave = (d[d.count / 2] / 12).rounded() * 12
                var o = Against(of: sung.count)
                for (n, by) in sung {
                    let off = by - octave
                    if abs(off) < 0.75 {
                        o.hit += 1
                    } else {
                        o.other.append((n.time, (n.lyric ?? "").replacingOccurrences(of: "-", with: ""), off))
                    }
                }
                guide = o
            }
        }
        // Every attack against the nearest eighth or sixteenth. Those that agree add up, random ones cancel out.
        let grid = tempo < 105 ? 0.25 : 0.5
        let hits = VoiceAnalysis.onsets(one).filter { $0 >= from && $0 < to }.map { (at + $0 / spb) / grid * 2 * .pi }
        if hits.count >= 16 {
            let c = hits.reduce(0) { $0 + cos($1) } / Double(hits.count)
            let s = hits.reduce(0) { $0 + sin($1) } / Double(hits.count)
            timing = (atan2(s, c) / (2 * .pi) * grid * 60 / tempo * 1000, (c * c + s * s).squareRoot())
            // Rayleigh's test for a direction in angles, at one in a hundred.
            timed = timing!.tight >= 0.12 && Double(hits.count) * (c * c + s * s) > 4.6
        }
    }
    /// The speed and depth of a vibrato, if a held note has one.
    static func swing(_ f: [Float], _ hop: Double) -> (rate: Double, depth: Double)? {
        guard f.count > 40, f.allSatisfy({ $0 > 0 }) else { return nil }
        let w = 24
        // What's left once slow movement is taken out.
        let d = f.indices.map { i -> Double in
            let q = f[max(0, i - w)..<min(f.count, i + w + 1)]
            return Double(f[i] - q.reduce(0, +) / Float(q.count))
        }
        var turns: [Int] = []
        for i in 1..<d.count where d[i - 1] <= 0 && d[i] > 0 { turns.append(i) }
        guard turns.count >= 3 else { return nil }
        let gaps = zip(turns.dropFirst(), turns).map { Double($0 - $1) * hop }
        let rate = 1 / (gaps.reduce(0, +) / Double(gaps.count))
        let depth = (d.reduce(0) { $0 + $1 * $1 } / Double(d.count)).squareRoot() * 2.0.squareRoot() * 100
        return (3.8...8.5).contains(rate) && depth > 12 && depth < 200 && gaps.allSatisfy { abs($0 * rate - 1) < 0.5 } ? (rate, depth) : nil
    }
    public var heard: Bool { seconds > 1.5 }
    /// Loud enough to hear between the words once the voice is compressed.
    public var noisy: Bool { room.map { $0 < 42 } ?? false }
    private func place(_ b: Double) -> String {
        let (n, q) = spot((b * 2).rounded() / 2)
        return "bar \(n), beat \(String(format: "%g", q))"
    }
    /// The bar a beat of what was listened to is in, and the beat of that bar, counted from 1.
    private func spot(_ b: Double) -> (bar: Int, beat: Double) {
        let x = max(0, b + before)
        let k = (lines.number(x) + 1e-6).rounded(.down)
        return (Int(k) + 1, x - lines.beat(k) + 1)
    }
    private static func steps(_ d: Double) -> String {
        let n = max(1, Int(abs(d).rounded()))
        return "\(n) semitone\(n == 1 ? "" : "s") too \(d < 0 ? "low" : "high")"
    }
    private func name(_ p: Int) -> String { Pitch.name(p, flats: key.prefersFlats) }
    /// Held notes that missed, the longest misses first.
    public var misses: [Note] {
        notes.filter { abs($0.cents) > 40 && $0.length * 60 / tempo >= 0.22 }.sorted {
            abs($0.cents) * $0.length > abs($1.cents) * $1.length
        }
    }

    /// A few plain sentences for the person who sang.
    public var summary: [String] {
        guard heard else { return ["There isn't enough singing here to judge."] }
        let p = Int((onPitch * 100).rounded())
        var o: [String] = []
        o.append(
            "\(p >= 80 ? "Very close to pitch" : p >= 65 ? "Good pitch" : p >= 50 ? "Pitch is a bit loose" : "Often off pitch"): on the note \(p)% of the time."
        )
        if let c = corrected { o.append("With pitch correction it's \(Int((c.onPitch * 100).rounded()))%.") }
        if abs(lean) >= 12 { o.append("You lean \(lean < 0 ? "flat" : "sharp") by about \(Int(abs(lean).rounded())) cents.") }
        if let g = guide, g.of > 2 {
            // What's half a semitone off is told above. Here it's about other notes than the melody's.
            let far = g.other.max { abs($0.by) < abs($1.by) }
            o.append(
                "You hit \(g.hit) of the \(g.of) notes of the guide melody you sang."
                    + (far.map {
                        " \($0.word.isEmpty ? "The note" : "\u{201C}\($0.word)\u{201D}") at \(place($0.beat)) was \(Singing.steps($0.by))."
                    } ?? ""))
        }
        if low < high { o.append("You sang from \(name(low)) to \(name(high)).") }
        if let m = misses.first {
            o.append(
                "Listen again to \(place(m.beat)): \(name(m.to)) came out \(Int(abs(m.cents).rounded())) cents \(m.cents < 0 ? "low" : "high")."
            )
        }
        if let t = timing {
            let ms = Int(abs(t.late).rounded())
            o.append(
                !timed
                    ? "Your timing is free: the words don't lean on the beat."
                    : ms <= 30
                        ? "You're on the beat."
                        : ms <= 70
                            ? "You sit a little \(t.late < 0 ? "ahead of" : "behind") the beat, by about \(ms) ms. That can be a style of its own."
                            : "You're \(t.late < 0 ? "ahead of" : "behind") the beat by about \(ms) ms.")
        }
        if clipped > 0 {
            o.append(
                "The microphone was too loud in \(clipped) place\(clipped == 1 ? "" : "s"), which crackles. Turn the input down a little.")
        } else if loudness < -45 {
            o.append("It was recorded very quietly. Move closer or turn the input up.")
        }
        if !traits.isEmpty {
            o.append("The recording sounds \(traits.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).")
        }
        if echoes { o.append("You can hear the room. Move closer to the microphone, or use Room Removal.") }
        return o
    }
    /// Dry rooms and a close microphone stay well under this.
    public var echoes: Bool { (ring ?? 0) > 0.38 }
    /// The same, with every held note, for an assistant to coach from.
    /// One line for a recording among many.
    public var brief: String {
        guard heard else { return "too little singing to judge" }
        var o = "on the note \(Int((onPitch * 100).rounded()))%"
        if let c = corrected {
            o += ", \(Int((c.onPitch * 100).rounded()))% with pitch correction"
            let far = c.off.filter { $0.length * 60 / tempo >= 0.2 }.sorted { abs($0.cents) * $0.length > abs($1.cents) * $1.length }
            if !far.isEmpty {
                o +=
                    ", still off at \(far.prefix(3).map { "\(place($0.beat)) \(name($0.to)) \(String(format: "%+.0f", $0.cents))" }.joined(separator: "; "))"
            }
        } else if let w = misses.first {
            o += ", furthest off at \(place(w.beat)) \(name(w.to)) \(String(format: "%+.0f", w.cents)) cents"
        }
        if noisy { o += ", noise behind it" }
        if clipped > 0 { o += ", crackles in \(clipped) place\(clipped == 1 ? "" : "s")" }
        if echoes { o += ", the room is heard" }
        let s = VoiceTone.describe(traits)
        if !s.hasPrefix("balanced") { o += ". Recording: " + s }
        return o
    }
    public var detail: String {
        guard heard else { return "Too little singing to judge." }
        // How the recording itself sounds comes further down, with what to do about it.
        var o = ["Sung, measured before pitch correction:"] + summary.filter { !$0.hasPrefix("The recording sounds") }.map { "- " + $0 }
        // Once pitch correction has caught every note, what it caught only fills the page.
        let caught = corrected.map { !$0.off.contains { $0.length * 60 / tempo >= 0.2 } } ?? false
        if !caught {
            o.append(
                "- Pitch leans \(String(format: "%+.0f", lean)) cents overall; under 25 cents is hard to hear, over 40 sounds off. Quick slides aren't counted."
            )
            if !misses.isEmpty {
                o.append(
                    "- Held notes that missed: "
                        + misses.prefix(12).map { "\(place($0.beat)) \(name($0.to)) \(String(format: "%+.0f", $0.cents))" }.joined(
                            separator: "; "))
            }
        }
        if let c = corrected {
            let far = c.off.filter { $0.length * 60 / tempo >= 0.2 }.sorted { abs($0.cents) * $0.length > abs($1.cents) * $1.length }
            o.append(
                "- As it's heard now, after pitch correction: on the note \(Int((c.onPitch * 100).rounded()))% of the time. "
                    + (far.isEmpty
                        ? "No held note is off any more."
                        : "Still off: "
                            + far.prefix(12).map {
                                let (n, b) = spot(($0.beat * 10).rounded() / 10)
                                return "\(n):\(String(format: "%.1f", b)) \(name($0.to)) \(String(format: "%+.0f", $0.cents))"
                            }.joined(separator: ", ")
                            + ". A higher amount or a shorter retune reaches them; tune's notes only where the note itself is wrong."))
        }
        if let g = guide, !g.other.isEmpty {
            o.append(
                "- Other notes than the guide melody's, in semitones: "
                    + g.other.prefix(16).map { "\(place($0.beat)) \($0.word) \(String(format: "%+.1f", $0.by))" }.joined(separator: "; ")
                    + ". They may have meant it that way, so ask before calling it wrong.")
        }
        if let t = timing {
            o.append(
                timed
                    ? "- Timing, measured from \(String(format: "%+.0f", t.late)) ms against the beat's grid (+ is behind), agreement \(String(format: "%.2f", t.tight)) of 1. Under 30 ms is on the beat. This, not the cues, says whether they were in time. A little early or late is how many sing and rap on purpose, so tell them, but move a take only when they say its timing is off."
                    : "- Timing: can't be told from the beat here, so that's no reason to move the take.")
        }
        var voice: [String] = []
        if let v = vibrato {
            voice.append(
                "vibrato on \(Int(v.share * 100))% of the long notes, \(String(format: "%.1f", v.rate)) times a second, ±\(Int(v.depth)) cents"
            )
        } else {
            voice.append("long notes held straight, without vibrato")
        }
        if scooped > 0.25 { voice.append("slides up into \(Int(scooped * 100))% of the held notes") }
        voice.append("\(Int(dynamics.rounded())) dB between quiet and loud notes")
        voice.append("longest stretch without a breath \(String(format: "%.1f", breath)) s")
        o.append("- Character: " + voice.joined(separator: "; ") + ".")
        if noisy, let room {
            o.append(
                "- Background noise only \(Int(room)) dB under the voice. noise_reduction in the recording op takes it out, also under the words."
            )
        }
        o.append("- Sound of the recording itself, before its effects: " + VoiceTone.describe(traits))
        if let ring {
            o.append(
                "- The room rings \(String(format: "%.2f", ring)) s"
                    + (echoes ? ", which you can hear. room in the recording op takes it out." : ", so it's dry."))
        }
        if !entries.isEmpty, entries.allSatisfy({ abs($0.late) < 0.35 }) {
            o.append("- All \(entries.count) lines come in where their lyric cues are.")
        } else if !entries.isEmpty {
            o.append(
                "- Lines against the lyric cues, in beats (+ is later). The cues are only a rough reading guide, so don't judge timing by this: "
                    + entries.map { "\(place($0.beat)) \(String(format: "%+.1f", $0.late))" }.joined(separator: "; "))
        }
        o.append(
            "- Notes held, with cents off: "
                + notes.filter { $0.length * 60 / tempo >= 0.2 }.prefix(90).map {
                    let (n, b) = spot(($0.beat * 10).rounded() / 10)
                    return
                        "\(n):\(String(format: "%.1f", b)) \(name($0.to))\(abs($0.cents) < 15 ? "" : String(format: "%+.0f", $0.cents))"
                }.joined(separator: " "))
        return o.joined(separator: "\n")
    }
}

extension VoiceAnalysis {
    /// The stretch of a recording where someone really sings, in seconds, with a little air on both sides. Nil when nobody does.
    /// Listening to the song before coming in isn't part of a take.
    public static func voiced(_ x: [Float], from: Double = 0, to: Double? = nil) -> ClosedRange<Double>? {
        let hop = 960
        let a = max(0, Int(from * engineRate))
        let z = min(x.count, to.map { Int($0 * engineRate) } ?? x.count)
        let n = (z - a) / hop
        guard n > 6 else { return nil }
        let e = (0..<n).map { k -> Float in
            var s: Float = 0
            for i in (a + k * hop)..<(a + (k + 1) * hop) { s += x[i] * x[i] }
            return (s / Float(hop)).squareRoot()
        }
        let loud = e.sorted()[Int(Double(n) * 0.95)]
        let floor = max(0.0025, loud * 0.07)
        func on(_ k: Int) -> Bool { (k..<min(n, k + 5)).filter { e[$0] > floor }.count >= 4 }
        guard let first = (0..<n).first(where: on),
            let last = (0..<n).last(where: { k in e[k] > floor && (max(0, k - 4)...k).filter { e[$0] > floor }.count >= 4 })
        else { return nil }
        let t0 = max(from, Double(a + first * hop) / engineRate - 0.12)
        let t1 = min(Double(z) / engineRate, Double(a + (last + 1) * hop) / engineRate + 0.3)
        return t1 > t0 ? t0...t1 : nil
    }
}
extension Song {
    /// How much later, in seconds, a new take should begin so that it doesn't cut off the last word of the one before it.
    /// A take begins with a little air before its first word. The held note of the line before often still sounds there: it was cut off, and no fade brought it back.
    /// - Parameters: `at` is the beat where the new take begins, `offset` the second of its file, `air` how many seconds of it come before the first word.
    public func joinLater(on t: ID, at: Double, file x: [Float], offset: Double, air: Double, store: AudioStore) -> Double {
        let bar = barLength(at: at)
        guard air > 0.02,
            let p = regions(on: t).first(where: { $0.use.muted != true && $0.start < at - bar / 2 && $0.end > at + 0.02 && $0.end - at <= bar }),
            let c = clip(in: p.use.id), c.backwards != true, c.timing?.isEmpty != false
        else { return 0 }
        let b = at - p.origin
        guard let h = c.heard.first(where: { $0.start <= b && $0.end > b }), let old = store.channels(h.take.file)?.first else { return 0 }
        let hop = Int(engineRate / 100)
        let from = Int((h.take.offset + b * 60 / c.tempo) * engineRate)
        let n = Int(min(air, (p.end - at) * 60 / c.tempo) * 100)
        guard n > 1 else { return 0 }
        func power(_ v: [Float], _ i: Int, _ g: Double) -> Float {
            guard i >= 0, i + hop <= v.count else { return 0 }
            return v[i..<(i + hop)].reduce(0) { $0 + $1 * $1 } * Float(pow(10, g / 10))
        }
        let was = (0..<n).map { power(old, from + $0 * hop, h.take.gain ?? 0) }
        let new = (0..<n).map { power(x, Int(offset * engineRate) + $0 * hop, h.take.gain ?? 0) }
        // What's lost is the old voice after the join and the new one, perhaps a breath, before it.
        let lost = (0...n).map { k in was[k...].reduce(0, +) + new[..<k].reduce(0, +) }
        let best = lost.indices.min { lost[$0] < lost[$1] }!
        return lost[best] < lost[0] * 0.7 ? Double(best) / 100 : 0
    }
}
extension Exporter {
    /// What brings a recorded voice to a steady level, in decibels, so every take comes in equally loud. Nothing for silence.
    public static func evening(_ x: [[Float]], to target: Double = -20) -> Double? {
        let m = measure(x.count > 1 ? x : [x[0], x[0]]).integrated
        guard m > -58 else { return nil }
        return (min(18, max(-14, target - m)) * 10).rounded() / 10
    }
}
extension Exporter {
    /// Everything but the voices, without the master's effects: what a voice is set against.
    public static func backing(_ song: Song) -> Song {
        var beat = song
        for i in beat.tracks.indices where beat.isVoice(beat.tracks[i]) { beat.tracks[i].mute = true }
        for i in beat.tracks.indices { beat.tracks[i].solo = false }
        for i in beat.tracks.indices where beat.tracks[i].kind == .master {
            beat.tracks[i].effects = []
            beat.tracks[i].volume = 0
        }
        return beat
    }
    /// How loud a voice is against everything else while it's singing, in decibels. Of 33 released songs half lie between -6 and -4, rap a little lower, and none above -1.
    /// It used to be half a decibel under the beat, which is louder than any of them: turned up, it hurt.
    public static let voice = -4.0
    /// - Parameter against: the backing, when it was rendered already.
    /// Decibels that would put a voice where it's usually mixed, against everything else while it's singing. Renders the song, so call it off the main thread.
    public static func placing(
        voice t: ID, from a: Double, to b: Double, in song: Song, store: AudioStore, target: Double = Exporter.voice,
        against: [[Float]]? = nil
    )
        -> Double?
    {
        let beat = backing(song)
        var solo = song
        for i in solo.tracks.indices where solo.tracks[i].id == t { solo.tracks[i].mute = false }
        // The master's effects lift everything together, so they're left out on both sides.
        for i in solo.tracks.indices where solo.tracks[i].kind == .master {
            solo.tracks[i].effects = []
            solo.tracks[i].volume = 0
        }
        guard beat.tracks.contains(where: { !$0.mute && $0.kind != .bus && $0.kind != .master }) else { return nil }
        let v = render(solo, store: store, stem: t, tail: 0)
        let m = against ?? render(beat, store: store, tail: 0)
        // Where the beats are, also when the tempo changes on the way.
        let map = Compiler.tempoMap(song, Compiler.placements(song, .song))
        let i0 = max(0, Int(map.sample(a)))
        let i1 = min(v[0].count, m[0].count, Int(map.sample(b)))
        let w = 9600
        guard i1 - i0 > w * 10 else { return nil }
        // Only the moments with singing in them count, for both.
        let e = stride(from: i0, to: i1 - w, by: w).map { k -> (Int, Float) in
            var s: Float = 0
            for i in k..<k + w { s += v[0][i] * v[0][i] }
            return (k, s / Float(w))
        }
        let top = e.map(\.1).max() ?? 0
        guard top > 1e-8 else { return nil }
        let on = e.filter { $0.1 > top * 0.01 }.map(\.0)
        func joined(_ x: [[Float]]) -> Double { measure(x.map { c in on.flatMap { c[$0..<$0 + w] } }).integrated }
        let lv = joined(v)
        let lm = joined(m)
        guard lv > -60, lm > -50 else { return nil }
        return ((min(20, max(-20, lm + target - lv))) * 2).rounded() / 2
    }
}
