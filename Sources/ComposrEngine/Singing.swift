import Foundation
import ComposrCore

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
    /// How far each cued line came in from its place, in beats.
    public var entries: [Entry] = []
    public var late = 0.0
    public var clipped = 0, loudness = -120.0, peak = -120.0
    public var seconds = 0.0
    public var key = Key(0, .minor), bar = 4.0, tempo = 120.0

    /// - Parameter at: where the recording starts in the song, in beats.
    public init(_ clip: AudioClip, at: Double, song: Song, tempo now: Double? = nil, store: AudioStore) {
        let x = store.flatten(clip), one = x[0], spb = 60 / clip.tempo; key = song.key; bar = song.barLength; tempo = now ?? song.tempo; let track = store.pitch(clip); var time = 0.0, good = 0.0, leans: [(Double, Double)] = []
        // A line begins with its first sound after a breath, however short.
        var starts: [Double] = [], last = -1.0; for n in VoiceAnalysis.notes(track) { if n.start - last > 0.13 { starts.append(at + n.start / spb) }; last = n.end }
        for n in VoiceAnalysis.notes(track) where n.end - n.start >= 0.13 {
            let to = Int(Tuner.target(n.pitch, .key, key, nil)), c = (n.pitch - Double(to)) * 100, w = min(1, n.end - n.start); notes.append(Note(beat: at + n.start / spb, length: (n.end - n.start) / spb, pitch: n.pitch, cents: c, to: to)); time += w; if abs(c) <= 33 { good += w }; leans.append((c, w))
        }
        seconds = time; onPitch = time > 0 ? good / time : 0
        func middle(_ v: [(Double, Double)], _ q: Double = 0.5) -> Double { let s = v.sorted { $0.0 < $1.0 }, all = s.reduce(0) { $0 + $1.1 }; var run = 0.0; for p in s { run += p.1; if run >= all * q { return p.0 } }; return s.last?.0 ?? 0 }
        lean = middle(leans); let p = notes.map { ($0.pitch, $0.length) }; low = Int(middle(p, 0.04).rounded()); high = Int(middle(p, 0.96).rounded())
        // How loud it was in the file itself, before anything evens it out.
        var over = 0, run = 0; for f in Set(clip.compRegions.map(\.take.file)) { for c in store.channels(f) ?? [] { for v in c { if abs(v) > 0.985 { run += 1; if run == 3 { over += 1 } } else { run = 0 } } } }; clipped = over
        let m = Exporter.measure([one, x.last!]); loudness = m.integrated; peak = m.peak
        let lines = (song.lyrics ?? "").components(separatedBy: "\n"), end = at + clip.length
        for q in Lyrics.cues(song.lyrics ?? "", bar: bar) where q.beat >= at - 1 && q.beat < end - 0.5 { if let n = starts.filter({ abs($0 - q.beat) <= 2.5 }).min(by: { abs($0 - q.beat) < abs($1 - q.beat) }) { entries.append(Entry(beat: q.beat, words: Lyrics.words(lines[q.line]), late: n - q.beat)) } }
        late = middle(entries.map { ($0.late, 1) })
    }
    public var heard: Bool { seconds > 1.5 }
    private func place(_ b: Double) -> String { let n = Int((b / bar + 1e-6).rounded(.down)); return "bar \(n + 1), beat \(String(format: "%g", ((b - Double(n) * bar + 1) * 2).rounded() / 2))" }
    private func name(_ p: Int) -> String { Pitch.name(p, flats: key.prefersFlats) }
    /// Held notes that missed, the longest misses first.
    public var misses: [Note] { notes.filter { abs($0.cents) > 40 && $0.length * 60 / tempo >= 0.22 }.sorted { abs($0.cents) * $0.length > abs($1.cents) * $1.length } }

    /// A few plain sentences for the person who sang.
    public var summary: [String] {
        guard heard else { return ["There isn't enough singing here to judge."] }; let p = Int((onPitch * 100).rounded()); var o: [String] = []
        o.append("\(p >= 80 ? "Very close to pitch" : p >= 65 ? "Good pitch" : p >= 50 ? "Pitch is a bit loose" : "Often off pitch"): on the note \(p)% of the time.")
        if abs(lean) >= 12 { o.append("You lean \(lean < 0 ? "flat" : "sharp") by about \(Int(abs(lean).rounded())) cents.") }
        if low < high { o.append("You sang from \(name(low)) to \(name(high)).") }
        if let m = misses.first { o.append("Listen again to \(place(m.beat)): \(name(m.to)) came out \(Int(abs(m.cents).rounded())) cents \(m.cents < 0 ? "low" : "high").") }
        if entries.count >= 3 { let ms = Int((abs(late) * 60 / tempo * 1000).rounded()); o.append(abs(late) < 0.3 ? "You come in on time." : "You come in \(late < 0 ? "early" : "late"), by about \(String(format: "%.1f", abs(late))) beats (\(ms) ms).") }
        if clipped > 0 { o.append("The microphone was too loud in \(clipped) place\(clipped == 1 ? "" : "s"), which crackles. Turn the input down a little.") } else if loudness < -45 { o.append("It was recorded very quietly. Move closer or turn the input up.") }
        return o
    }
    /// The same, with every held note, for an assistant to coach from.
    public var detail: String {
        guard heard else { return "Too little singing to judge." }
        var o = ["Sung, measured before pitch correction:"] + summary.map { "- " + $0 }
        o.append("- Pitch leans \(String(format: "%+.0f", lean)) cents overall; under 25 cents is hard to hear, over 40 sounds off. Quick slides aren't counted.")
        if !misses.isEmpty { o.append("- Held notes that missed: " + misses.prefix(12).map { "\(place($0.beat)) \(name($0.to)) \(String(format: "%+.0f", $0.cents))" }.joined(separator: "; ")) }
        if !entries.isEmpty { o.append("- Entries against the lyric cues, in beats (+ is late): " + entries.map { "\(place($0.beat)) \(String(format: "%+.1f", $0.late))" }.joined(separator: "; ")) }
        o.append("- Notes held, with cents off: " + notes.filter { $0.length * 60 / tempo >= 0.2 }.prefix(90).map { let n = Int(($0.beat / bar + 1e-6).rounded(.down)); return "\(n + 1):\(String(format: "%.1f", $0.beat - Double(n) * bar + 1)) \(name($0.to))\(abs($0.cents) < 15 ? "" : String(format: "%+.0f", $0.cents))" }.joined(separator: " "))
        return o.joined(separator: "\n")
    }
}

extension VoiceAnalysis {
    /// The stretch of a recording where someone really sings, in seconds, with a little air on both sides. Nil when nobody does.
    /// Listening to the song before coming in isn't part of a take.
    public static func voiced(_ x: [Float], from: Double = 0, to: Double? = nil) -> ClosedRange<Double>? {
        let hop = 960, a = max(0, Int(from * engineRate)), z = min(x.count, to.map { Int($0 * engineRate) } ?? x.count), n = (z - a) / hop; guard n > 6 else { return nil }
        let e = (0..<n).map { k -> Float in var s: Float = 0; for i in (a + k * hop)..<(a + (k + 1) * hop) { s += x[i] * x[i] }; return (s / Float(hop)).squareRoot() }, loud = e.sorted()[Int(Double(n) * 0.95)], floor = max(0.0025, loud * 0.07)
        func on(_ k: Int) -> Bool { (k..<min(n, k + 5)).filter { e[$0] > floor }.count >= 4 }
        guard let first = (0..<n).first(where: on), let last = (0..<n).last(where: { k in e[k] > floor && (max(0, k - 4)...k).filter { e[$0] > floor }.count >= 4 }) else { return nil }
        let t0 = max(from, Double(a + first * hop) / engineRate - 0.12), t1 = min(Double(z) / engineRate, Double(a + (last + 1) * hop) / engineRate + 0.3); return t1 > t0 ? t0...t1 : nil
    }
}
extension Exporter {
    /// What brings a recorded voice to a steady level, in decibels, so every take comes in equally loud. Nothing for silence.
    public static func evening(_ x: [[Float]], to target: Double = -20) -> Double? { let m = measure(x.count > 1 ? x : [x[0], x[0]]).integrated; guard m > -58 else { return nil }; return (min(18, max(-14, target - m)) * 10).rounded() / 10 }
}
