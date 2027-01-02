import ComposrCore
import ComposrEngine
import Foundation

/// Finds what makes a beat sound wrong or unfinished, from the notes alone. Only judges what an assistant wrote, never the musician's playing.
/// It looks for mistakes an ear catches at once: clashes, a bass off its chord, a groove that never settles. Loops repeating is how beats work, so that's never held against one.
public enum Critic {
    public struct Verdict: Sendable {
        public var serious: [String] = [], minor: [String] = []
        public var isClean: Bool { serious.isEmpty && minor.isEmpty }
    }
    /// Requests that write music, as opposed to mixing or arranging it.
    static let creative: Set<String> = ["drums", "notes", "chords", "move_notes"]

    /// Compares a song before and after some requests and judges the parts they wrote.
    public static func review(_ ops: [JSON], from old: Song, to new: Song) -> Verdict {
        var v = Verdict()
        if new.isTracked {
            // Judged as it sounds together: the patterns that were just written, or the parts of the song.
            let loose = new.sections.contains { $0.track == nil }
            return review(ops, from: old.isTracked ? old.asPatterns(loose: loose) : old, to: new.asPatterns(loose: loose))
        }
        if ops.contains(where: { $0["op"].text == "playlist" }), let x = stuck(new) { v.serious.append(x) }
        guard ops.contains(where: { creative.contains($0["op"].text ?? "") }) else { return v }
        for sec in new.sections {
            let was = old.section(sec.id)
            func same(_ t: ID) -> Bool {
                let a = was?.parts[t]?.lanes ?? []
                let b = sec.parts[t]?.lanes ?? []
                return a.count == b.count
                    && zip(a, b).allSatisfy {
                        $0.steps == $1.steps && $0.source == $1.source && old.rhythm($0.rhythm)?.hits == new.rhythm($1.rhythm)?.hits
                    }
            }
            let mine = Set(new.parts.filter { sec.parts[$0.id]?.lanes.isEmpty == false && !same($0.id) }.map(\.id))
            if mine.isEmpty { continue }
            let one = judge(new, sec, mine)
            let where_ = new.sections.count > 1 ? "\(sec.name): " : ""
            // The same part copied to several patterns is one problem, not five.
            func add(_ x: String, _ l: inout [String]) { if !l.contains(where: { $0.hasSuffix(x) }) { l.append(where_ + x) } }
            for x in one.serious { add(x, &v.serious) }
            for x in one.minor { add(x, &v.minor) }
            for l in lines(new, sec) where mine.contains(l.track.id) && !l.bass {
                if let x = Habits.stale(l.notes, bars: sec.bars, bar: new.barLength) {
                    add("\(l.track.name) \(x)", &v.serious)
                }
                if let x = Habits.climbs(l.notes, bars: sec.bars, bar: new.barLength) { add("\(l.track.name) \(x)", &v.minor) }
            }
        }
        return v
    }
    /// Stretches where nothing at all changes for sixteen bars or more: a loop on repeat instead of a song.
    static func stuck(_ s: Song) -> String? {
        let bar = s.barLength
        let end = Int((s.totalBeats / bar).rounded(.up))
        // With time signatures that change, bars aren't alike and can't be compared one by one.
        guard end >= 24, s.meterTrack == nil else { return nil }
        var said: [String] = []
        said.reserveCapacity(end)
        let placed = s.placed.filter { $0.use.muted != true }
        // What each bar plays, written down, so two bars that sound the same read the same.
        var known: [String: String] = [:]
        func plays(_ p: Song.Placed, _ b: Int) -> String {
            let sec = s.effective(p.use) ?? s.section(p.use.section)!
            let n = max(1, sec.bars)
            let k = Int(((Double(b) * bar - p.origin) / bar).rounded())
            let i = ((k % n) + n) % n
            let key = "\(p.use.id)|\(i)"
            if let x = known[key] { return x }
            let cx = SectionContext(song: s, section: sec)
            let a = Double(i) * bar
            let t = s.parts.compactMap { t -> String? in
                guard !t.mute, t.guide != true, let q = sec.parts[t.id], !q.muted else { return nil }
                let hits =
                    q.lanes.filter { !$0.muted }.flatMap { l -> [String] in
                        t.kind == .drums
                            ? (s.rhythm(l.rhythm).map { NoteEdit.repeated($0, to: cx.length).hits } ?? []).filter {
                                $0.time >= a - 0.03 && $0.time < a + bar - 0.03
                            }.map { "\(l.name)\(Int((($0.time - a) * 24).rounded()))" } : []
                    }
                    + (t.kind == .instrument
                        ? NoteEdit.solid(q, in: cx, rhythms: s.rhythms, feels: s.feels).filter {
                            $0.time >= a - 0.03 && $0.time < a + bar - 0.03
                        }.map { "\($0.pitch + p.use.variation.transpose)@\(Int((($0.time - a) * 24).rounded()))" } : [])
                // A filter that opens or a fade is a change too.
                let moves = q.automation.contains { l in Set(l.points.map(\.value)).count > 1 } ? "~\(b)" : ""
                return hits.isEmpty && moves.isEmpty ? nil : t.id + hits.sorted().joined(separator: ",") + moves
            }.joined(separator: ";")
            known[key] = t
            return t
        }
        for b in 0..<end {
            let m = Double(b) * bar + 0.01
            said.append(
                placed.filter { $0.start <= m && $0.end > m }.map { plays($0, b) }.filter { !$0.isEmpty }.sorted().joined(separator: "/"))
        }
        var worst = (from: 0, bars: 0, loop: 4)
        for l in [1, 2, 4] {
            var i = 0
            while i + l < end {
                guard !said[i].isEmpty else {
                    i += 1
                    continue
                }
                var j = i + l
                while j < end, said[j] == said[j - l] { j += 1 }
                if j - i > worst.bars { worst = (i, j - i, l) }
                i = max(i + 1, j - l + 1)
            }
        }
        guard worst.bars >= 16 else { return nil }
        return
            "Bars \(worst.from + 1) to \(worst.from + worst.bars) are the same \(worst.loop == 1 ? "bar" : "\(worst.loop) bars") again and again, with nothing new. Records loop too, but something comes or goes every 8 bars. Double that pattern (edit_pattern, double) and give its second half an answer: a second voice or a layer that enters, a last bar that turns around, drums out for a beat, a fill. Keep the loop itself."
    }

    struct Line {
        var track: Track, notes: [GridNote], bass: Bool
        func bar(_ b: Int, _ bar: Double) -> [GridNote] {
            notes.filter { $0.time >= Double(b) * bar - 0.03 && $0.time < Double(b + 1) * bar - 0.03 }
        }
    }
    static func lines(_ s: Song, _ sec: Section) -> [Line] {
        let cx = SectionContext(song: s, section: sec)
        return s.parts.filter { !$0.mute && $0.guide != true && $0.kind == .instrument && $0.sound?.sampler?.slices.isEmpty != false }.compactMap { t in
            guard let p = sec.parts[t.id], !p.muted, !p.lanes.isEmpty else { return nil }
            let c = Library.preset(t.sound?.preset ?? "")
            let n = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels)
            guard !n.isEmpty, c.category != "Textures" else { return nil }
            return Line(track: t, notes: n, bass: c.category == "Bass" || (t.sound?.sampler?.root ?? 60) < 46)
        }
    }
    /// Notes a semitone apart, or a semitone and octaves, sounding together where the chord doesn't ask for it.
    static func clashes(_ s: Song, _ sec: Section, touching mine: Set<ID>? = nil) -> [String] {
        let all = lines(s, sec)
        let cx = SectionContext(song: s, section: sec)
        let bar = s.barLength
        let flats = s.key.prefersFlats
        var o: [String] = []
        for i in all.indices {
            for j in all.indices.dropFirst(i + 1) where mine == nil || mine!.contains(all[i].track.id) || mine!.contains(all[j].track.id) {
                var at: [(Int, String)] = []
                for a in all[i].notes {
                    for b in all[j].notes {
                        let lo = max(a.time, b.time)
                        let hi = min(a.time + (a.length ?? 0.25), b.time + (b.length ?? 0.25))
                        guard hi - lo >= 0.45, min(a.velocity, b.velocity) > 0.25 else { continue }
                        let (x, y) = a.pitch < b.pitch ? (a.pitch, b.pitch) : (b.pitch, a.pitch)
                        guard mod(y - x, 12) == 1 else { continue }
                        if let c = cx.chord(at: lo)?.pitchClasses, c.contains(mod(x, 12)), c.contains(mod(y, 12)) { continue }
                        at.append(
                            (
                                Int(lo / bar) + 1,
                                "\(Pitch.name(a.pitch, flats: flats)) against \(Pitch.name(b.pitch, flats: flats)) at \(Notation.position(lo, bar: bar))"
                            ))
                    }
                }
                if !at.isEmpty {
                    o.append(
                        "\(all[i].track.name) and \(all[j].track.name) clash by a semitone: \(at.prefix(4).map(\.1).joined(separator: ", "))\(at.count > 4 ? " and \(at.count - 4) more" : "")."
                    )
                }
            }
        }
        return o
    }

    /// A bass note that only walks to the next one: short, not on the first beat, and a small step before it. Jazz basses live on these.
    private static func leads(_ n: GridNote, in all: [GridNote], _ bar: Double) -> Bool {
        let long = n.length ?? 0.25
        guard long <= 1.05, n.time.truncatingRemainder(dividingBy: bar) > 0.9,
            let m = all.filter({ $0.time > n.time + 0.05 }).min(by: { $0.time < $1.time })
        else { return false }
        return m.time - n.time - long < 0.3 && (1...2).contains(abs(m.pitch - n.pitch))
    }
    static func judge(_ s: Song, _ sec: Section, _ mine: Set<ID>) -> Verdict {
        var v = Verdict()
        let cx = SectionContext(song: s, section: sec)
        let bar = s.barLength
        let B = sec.bars
        let flats = s.key.prefersFlats
        let all = lines(s, sec)
        let new = all.filter { mine.contains($0.track.id) }
        // MARK: Wrong notes
        for c in clashes(s, sec, touching: mine) { v.serious.append(c + " Move one of them to a note of the chord.") }
        if !sec.chords.isEmpty {
            for l in new where l.bass {
                let long = l.notes.filter { ($0.length ?? 0) >= 0.9 }
                let off = long.filter { n in
                    !leads(n, in: l.notes, bar)
                        && cx.chord(at: n.time).map { !$0.pitchClasses.contains(mod(n.pitch, 12)) && $0.bass != mod(n.pitch, 12) } ?? false
                }
                if !off.isEmpty {
                    let say =
                        "\(l.track.name) holds notes that aren't in the chord: \(off.prefix(4).map { n in "\(Pitch.name(n.pitch, flats: flats)) over \(cx.chord(at: n.time)!.symbol(flats: flats)) at \(Notation.position(n.time, bar: bar))" }.joined(separator: ", ")). The bass decides what the harmony is, so either it or the chord is wrong."
                    if off.count * 4 >= long.count { v.serious.append(say) } else { v.minor.append(say) }
                }
            }
        }
        for l in new {
            let total = l.notes.reduce(0) { $0 + ($1.length ?? 0.25) }
            let out = l.notes.filter { n in
                !(l.bass && leads(n, in: l.notes, bar)) && !s.key.contains(n.pitch)
                    && cx.chord(at: n.time)?.pitchClasses.contains(mod(n.pitch, 12)) != true
            }
            let w = out.reduce(0) { $0 + ($1.length ?? 0.25) }
            if w > total * 0.12, out.count > 1 {
                v.serious.append(
                    "\(l.track.name) spends \(Int(w / total * 100))% of its time on notes outside \(s.key.name) and its chords (\(Set(out.map { mod($0.pitch, 12) }).sorted().map { Pitch.className($0, flats: flats) }.joined(separator: ", "))). That sounds like mistakes. Is the key set right? If so, keep at most one such note, short."
                )
            }
        }
        // MARK: Bass
        for l in new where l.bass {
            // Half of 36 released songs, rap most of all, go down to D1 or lower, and B0 and C1 are common. Below B♭0 hardly any does.
            let low = l.notes.filter { $0.pitch < 22 }
            if low.count * 5 >= l.notes.count {
                v.serious.append(
                    "\(l.track.name) goes down to \(Pitch.name(low.map(\.pitch).min()!, flats: flats)), lower than in nearly any song. Between B0 and G2 works; below E1 it needs harmonics (Drive, or a sound that has them) to be heard on small speakers."
                )
            }
            if Set(l.notes.map { Int(($0.time * 16).rounded()) }).count < l.notes.count {
                v.minor.append("\(l.track.name) plays two notes at once. Low notes together turn to mud.")
            }
        }
        // MARK: Something that comes back
        func shape(_ n: [GridNote], _ from: Double) -> Set<Int> { Set(n.map { Int((($0.time - from) * 4).rounded()) }) }
        func alike(_ a: Set<Int>, _ b: Set<Int>) -> Double {
            let u = a.union(b).count
            return u == 0 ? 0 : Double(a.intersection(b).count) / Double(u)
        }
        for l in new where !l.bass && B >= 4 && Set(l.notes.map { Int(($0.time * 4).rounded()) }).count >= B * 2 {
            // Bars one, two or four apart: in a hook, some of them share their rhythm. A few long notes are one phrase, and the loop itself brings that back.
            var best = 0.0
            for gap in [1, 2, 4] where gap < B {
                let r = (0..<B - gap).map {
                    alike(shape(l.bar($0, bar), Double($0) * bar), shape(l.bar($0 + gap, bar), Double($0 + gap) * bar))
                }
                best = max(best, r.reduce(0, +) / Double(r.count))
            }
            if best < 0.34 {
                v.serious.append(
                    "\(l.track.name) never comes back to anything: every bar has a new rhythm, so there's nothing to remember. Take its best one or two bars, repeat them, and change only the ending."
                )
            }
            let tops = Dictionary(grouping: l.notes) { Int(($0.time * 8).rounded()) }.sorted { $0.key < $1.key }.map {
                $0.value.map(\.pitch).max()!
            }
            let jumps = zip(tops, tops.dropFirst()).filter { abs($0 - $1) > 12 }.count
            if jumps * 5 > tops.count {
                v.minor.append("\(l.track.name) leaps more than an octave \(jumps) times. Tunes move mostly by small steps.")
            }
        }
        if mine.count >= 3, !all.contains(where: { !$0.bass }), !s.parts.contains(where: { sec.parts[$0.id]?.clips.isEmpty == false }) {
            v.serious.append("There are drums and bass but nothing to listen to. Add the one part people would hum.")
        }
        for l in new where sec.parts[l.track.id]?.lanes.contains(where: { if case .arp = $0.source { true } else { false } }) == true {
            v.serious.append("\(l.track.name) is an automatic arpeggio. Write its notes yourself.")
        }
        for l in new where B >= 2 && l.notes.count >= 12 && Set(l.notes.map { Int($0.velocity * 25) }).count == 1 {
            v.minor.append(
                "Every note of \(l.track.name) is equally strong, which sounds typed in. Lean on the first of each group and play the ones between softer."
            )
        }
        // Played twice for width, left and right, it's one part. Claude was told to thin out its own double.
        func double(_ a: Line, _ b: Line) -> Bool {
            guard a.track.sound?.preset == b.track.sound?.preset else { return false }
            let at = Set(b.notes.map { $0.pitch * 1000 + Int(($0.time * 4).rounded()) })
            return a.notes.filter { at.contains($0.pitch * 1000 + Int(($0.time * 4).rounded())) }.count * 10 > a.notes.count * 7
        }
        let busy = new.filter { !$0.bass && Double($0.notes.count) / Double(B) > bar * 1.4 }.reduce(into: [Line]()) { o, l in
            if !o.contains(where: { double(l, $0) }) { o.append(l) }
        }
        if busy.count > 1 {
            v.minor.append(
                "\(busy.map(\.track.name).joined(separator: " and ")) are both busy. If that crowds it, play one softer or thin it out where the other is loudest. Don't take a part away for this."
            )
        }
        // MARK: Mood
        // The sharpened seventh of a minor key, held high up, is what horror and Halloween music is made of. A key that is called harmonic minor asked for it. Lower down it's ordinary jazz, soul or Latin.
        if s.key.scale == .minor {
            let sharp = mod(s.key.tonic + 11, 12)
            let said = Pitch.className(sharp, flats: flats)
            for l in new where !l.bass {
                let up = l.notes.filter { mod($0.pitch, 12) == sharp && $0.pitch >= 76 && $0.velocity > 0.4 }
                let held = Set(up.map { Int(($0.time * 8).rounded()) }).count
                if held > 1 || up.contains(where: { ($0.length ?? 0) >= 0.9 }) {
                    v.serious.append(
                        "\(l.track.name) leans on \(said) high up. That isn't in \(s.key.name): it's the sharpened seventh, and it makes a hook sound like a scary film or Halloween. Use \(Pitch.className(sharp - 1, flats: flats)) there, over a chord from the key (\(Chord(root: mod(s.key.tonic + 7, 12), suffix: "m").symbol(flats: flats)) or \(Chord(root: mod(s.key.tonic + 10, 12), suffix: "").symbol(flats: flats))). If they asked for something sinister or Balkan, set the key to harmonic minor."
                    )
                }
            }
        }
        for l in new where !l.bass {
            let at = Dictionary(grouping: l.notes) { Int(($0.time * 16).rounded()) }.values
            let eight = at.filter { x in x.count == 2 && abs(x[0].pitch - x[1].pitch) == 12 && x.map(\.pitch).max()! >= 72 }
            if at.count >= 6, eight.count * 10 >= at.count * 7, l.notes.map(\.velocity).reduce(0, +) / Double(l.notes.count) > 0.76 {
                v.serious.append(
                    "\(l.track.name) hammers every note in octaves. That sounds like a film score, not a hook. Play the tune once, at v76–108, and keep the octave for one or two notes that should stand out."
                )
            }
        }
        // MARK: Drums
        for t in s.parts where t.kind == .drums && t.sound?.sampler == nil && mine.contains(t.id) {
            let rows = (sec.parts[t.id]?.lanes ?? []).filter { !$0.muted }.compactMap { l in
                s.rhythm(l.rhythm).map {
                    (p: l.steps.first?.notes.first?.pitch ?? 0, name: l.name, hits: NoteEdit.repeated($0, to: cx.length).hits)
                }
            }
            func steps(_ p: Set<Int>, _ b: Int, loud: Double = 0) -> Set<Int> {
                Set(
                    rows.filter { p.contains($0.p) }.flatMap(\.hits).filter {
                        $0.velocity >= loud && $0.time >= Double(b) * bar - 0.03 && $0.time < Double(b + 1) * bar - 0.03
                    }.map { Int((($0.time - Double(b) * bar) * 4).rounded()) })
            }
            guard B >= 4 else { continue }
            for (p, n, loud, need) in [(Set([36]), "kick", 0.0, 0.45), (Set([38, 39, 40]), "snare", 0.65, 0.6)] {
                // Rests, a drop, a fill in the last bar and a roll that builds up aren't a groove, so they aren't judged as one. Only bars that play are compared, and it takes three of them to say anything.
                let got = (0..<B).map { steps(p, $0, loud: loud) }
                let core = (0..<B - 1).filter { !got[$0].isEmpty }
                let many = core.map { got[$0].count }
                guard core.count >= 3 else { continue }
                if zip(many, many.dropFirst()).allSatisfy({ $0 <= $1 }), many.last! >= max(4, many.first! * 2) { continue }
                let best =
                    [1, 2, 4].compactMap { gap -> Double? in
                        let r = core.filter { core.contains($0 + gap) }.map { alike(got[$0], got[$0 + gap]) }.sorted()
                        return r.isEmpty ? nil : r[r.count / 2]
                    }.max() ?? 1
                if best < need {
                    v.serious.append(
                        "The \(n) of \(t.name) is somewhere else in every bar, so nobody can nod to it. Settle on one or two bars and repeat them. The last bar may differ."
                    )
                }
            }
            for r in rows where [42, 44, 70].contains(r.p) {
                if Double(r.hits.count) >= Double(B) * bar * 1.9, Set(r.hits.map { Int($0.velocity * 20) }).count == 1 {
                    v.minor.append("The \(r.name.lowercased()) hits equally hard every time. Mix X, x and o.")
                }
                if (0..<B).filter({ b in r.hits.contains { $0.roll > 1 && $0.time >= Double(b) * bar && $0.time < Double(b + 1) * bar } })
                    .count * 4 > B * 3
                {
                    v.minor.append("There's a \(r.name.lowercased()) roll in nearly every bar. They only surprise when they're rare.")
                }
            }
        }
        return v
    }
}
