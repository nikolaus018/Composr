import Foundation
import ComposrCore
import ComposrEngine

/// Finds what makes a beat sound wrong or unfinished, from the notes alone. Only judges what an assistant wrote, never the musician's playing.
/// It looks for mistakes an ear catches at once: clashes, a bass off its chord, a groove that never settles. Loops repeating is how beats work, so that's never held against one.
public enum Critic {
    public struct Verdict: Sendable { public var serious: [String] = [], minor: [String] = []; public var isClean: Bool { serious.isEmpty && minor.isEmpty } }
    /// Requests that write music, as opposed to mixing or arranging it.
    static let creative: Set<String> = ["drums", "notes", "chords", "move_notes"]

    /// Compares a song before and after some requests and judges the parts they wrote.
    public static func review(_ ops: [JSON], from old: Song, to new: Song) -> Verdict {
        guard ops.contains(where: { creative.contains($0["op"].text ?? "") }) else { return Verdict() }
        var v = Verdict()
        for sec in new.sections {
            let was = old.section(sec.id)
            func same(_ t: ID) -> Bool { let a = was?.parts[t]?.lanes ?? [], b = sec.parts[t]?.lanes ?? []; return a.count == b.count && zip(a, b).allSatisfy { $0.steps == $1.steps && $0.source == $1.source && old.rhythm($0.rhythm)?.hits == new.rhythm($1.rhythm)?.hits } }
            let mine = Set(new.parts.filter { sec.parts[$0.id]?.lanes.isEmpty == false && !same($0.id) }.map(\.id)); if mine.isEmpty { continue }
            let one = judge(new, sec, mine), where_ = new.sections.count > 1 ? "\(sec.name): " : ""
            // The same part copied to several patterns is one problem, not five.
            func add(_ x: String, _ l: inout [String]) { if !l.contains(where: { $0.hasSuffix(x) }) { l.append(where_ + x) } }
            for x in one.serious { add(x, &v.serious) }; for x in one.minor { add(x, &v.minor) }
        }
        return v
    }

    struct Line { var track: Track, notes: [GridNote], bass: Bool; func bar(_ b: Int, _ bar: Double) -> [GridNote] { notes.filter { $0.time >= Double(b) * bar - 0.03 && $0.time < Double(b + 1) * bar - 0.03 } } }
    static func lines(_ s: Song, _ sec: Section) -> [Line] {
        let cx = SectionContext(song: s, section: sec)
        return s.parts.filter { !$0.mute && $0.kind == .instrument && $0.sound?.sampler?.slices.isEmpty != false }.compactMap { t in
            guard let p = sec.parts[t.id], !p.muted, !p.lanes.isEmpty else { return nil }; let c = Library.preset(t.sound?.preset ?? ""), n = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels); guard !n.isEmpty, c.category != "Textures" else { return nil }
            return Line(track: t, notes: n, bass: c.category == "Bass" || (t.sound?.sampler?.root ?? 60) < 46)
        }
    }
    /// Notes a semitone apart, or a semitone and octaves, sounding together where the chord doesn't ask for it.
    static func clashes(_ s: Song, _ sec: Section, touching mine: Set<ID>? = nil) -> [String] {
        let all = lines(s, sec), cx = SectionContext(song: s, section: sec), bar = s.barLength, flats = s.key.prefersFlats; var o: [String] = []
        for i in all.indices { for j in all.indices.dropFirst(i + 1) where mine == nil || mine!.contains(all[i].track.id) || mine!.contains(all[j].track.id) {
            var at: [(Int, String)] = []
            for a in all[i].notes { for b in all[j].notes {
                let lo = max(a.time, b.time), hi = min(a.time + (a.length ?? 0.25), b.time + (b.length ?? 0.25)); guard hi - lo >= 0.45, min(a.velocity, b.velocity) > 0.25 else { continue }
                let (x, y) = a.pitch < b.pitch ? (a.pitch, b.pitch) : (b.pitch, a.pitch); guard mod(y - x, 12) == 1 else { continue }
                if let c = cx.chord(at: lo)?.pitchClasses, c.contains(mod(x, 12)), c.contains(mod(y, 12)) { continue }
                at.append((Int(lo / bar) + 1, "\(Pitch.name(a.pitch, flats: flats)) against \(Pitch.name(b.pitch, flats: flats)) at \(Notation.position(lo, bar: bar))"))
            } }
            if !at.isEmpty { o.append("\(all[i].track.name) and \(all[j].track.name) clash by a semitone: \(at.prefix(4).map(\.1).joined(separator: ", "))\(at.count > 4 ? " and \(at.count - 4) more" : "").") }
        } }
        return o
    }

    static func judge(_ s: Song, _ sec: Section, _ mine: Set<ID>) -> Verdict {
        var v = Verdict(); let cx = SectionContext(song: s, section: sec), bar = s.barLength, B = sec.bars, flats = s.key.prefersFlats, all = lines(s, sec), new = all.filter { mine.contains($0.track.id) }
        // MARK: Wrong notes
        for c in clashes(s, sec, touching: mine) { v.serious.append(c + " Move one of them to a note of the chord.") }
        if !sec.chords.isEmpty { for l in new where l.bass {
            let long = l.notes.filter { ($0.length ?? 0) >= 0.9 }, off = long.filter { n in cx.chord(at: n.time).map { !$0.pitchClasses.contains(mod(n.pitch, 12)) && $0.bass != mod(n.pitch, 12) } ?? false }
            if !off.isEmpty { let say = "\(l.track.name) holds notes that aren't in the chord: \(off.prefix(4).map { n in "\(Pitch.name(n.pitch, flats: flats)) over \(cx.chord(at: n.time)!.symbol(flats: flats)) at \(Notation.position(n.time, bar: bar))" }.joined(separator: ", ")). The bass decides what the harmony is, so either it or the chord is wrong."; if off.count * 4 >= long.count { v.serious.append(say) } else { v.minor.append(say) } }
        } }
        for l in new { let total = l.notes.reduce(0) { $0 + ($1.length ?? 0.25) }, out = l.notes.filter { n in !s.key.contains(n.pitch) && cx.chord(at: n.time)?.pitchClasses.contains(mod(n.pitch, 12)) != true }, w = out.reduce(0) { $0 + ($1.length ?? 0.25) }
            if w > total * 0.12, out.count > 1 { v.serious.append("\(l.track.name) spends \(Int(w / total * 100))% of its time on notes outside \(s.key.name) and its chords (\(Set(out.map { mod($0.pitch, 12) }).sorted().map { Pitch.className($0, flats: flats) }.joined(separator: ", "))). That sounds like mistakes. Is the key set right? If so, keep at most one such note, short.") } }
        // MARK: Bass
        for l in new where l.bass { let low = l.notes.filter { $0.pitch < 26 }; if low.count * 5 >= l.notes.count { v.serious.append("\(l.track.name) goes down to \(Pitch.name(low.map(\.pitch).min()!, flats: flats)), too low to hear on most speakers. Between E1 and G2 works.") }
            if Set(l.notes.map { Int(($0.time * 16).rounded()) }).count < l.notes.count { v.minor.append("\(l.track.name) plays two notes at once. Low notes together turn to mud.") } }
        // MARK: Something that comes back
        func shape(_ n: [GridNote], _ from: Double) -> Set<Int> { Set(n.map { Int((($0.time - from) * 4).rounded()) }) }
        func alike(_ a: Set<Int>, _ b: Set<Int>) -> Double { let u = a.union(b).count; return u == 0 ? 0 : Double(a.intersection(b).count) / Double(u) }
        for l in new where !l.bass && B >= 4 && Set(l.notes.map { Int(($0.time * 4).rounded()) }).count >= B * 2 {
            // Bars one, two or four apart: in a hook, some of them share their rhythm. A few long notes are one phrase, and the loop itself brings that back.
            var best = 0.0; for gap in [1, 2, 4] where gap < B { let r = (0..<B - gap).map { alike(shape(l.bar($0, bar), Double($0) * bar), shape(l.bar($0 + gap, bar), Double($0 + gap) * bar)) }; best = max(best, r.reduce(0, +) / Double(r.count)) }
            if best < 0.34 { v.serious.append("\(l.track.name) never comes back to anything: every bar has a new rhythm, so there's nothing to remember. Take its best one or two bars, repeat them, and change only the ending.") }
            let tops = Dictionary(grouping: l.notes) { Int(($0.time * 8).rounded()) }.sorted { $0.key < $1.key }.map { $0.value.map(\.pitch).max()! }, jumps = zip(tops, tops.dropFirst()).filter { abs($0 - $1) > 12 }.count
            if jumps * 5 > tops.count { v.minor.append("\(l.track.name) leaps more than an octave \(jumps) times. Tunes move mostly by small steps.") }
        }
        if mine.count >= 3, !all.contains(where: { !$0.bass }), !s.parts.contains(where: { sec.parts[$0.id]?.clips.isEmpty == false }) { v.serious.append("There are drums and bass but nothing to listen to. Add the one part people would hum.") }
        for l in new where sec.parts[l.track.id]?.lanes.contains(where: { if case .arp = $0.source { true } else { false } }) == true { v.serious.append("\(l.track.name) is an automatic arpeggio. Write its notes yourself.") }
        for l in new where B >= 2 && l.notes.count >= 12 && Set(l.notes.map { Int($0.velocity * 25) }).count == 1 { v.minor.append("Every note of \(l.track.name) is equally strong, which sounds typed in. Lean on the first of each group and play the ones between softer.") }
        let busy = new.filter { !$0.bass && Double($0.notes.count) / Double(B) > bar * 1.4 }; if busy.count > 1 { v.minor.append("\(busy.map(\.track.name).joined(separator: " and ")) are both busy. Let one play and the other answer in its gaps.") }
        // MARK: Drums
        for t in s.parts where t.kind == .drums && t.sound?.sampler == nil && mine.contains(t.id) {
            let rows = (sec.parts[t.id]?.lanes ?? []).filter { !$0.muted }.compactMap { l in s.rhythm(l.rhythm).map { (p: l.steps.first?.notes.first?.pitch ?? 0, name: l.name, hits: NoteEdit.repeated($0, to: cx.length).hits) } }
            func steps(_ p: Set<Int>, _ b: Int, loud: Double = 0) -> Set<Int> { Set(rows.filter { p.contains($0.p) }.flatMap(\.hits).filter { $0.velocity >= loud && $0.time >= Double(b) * bar - 0.03 && $0.time < Double(b + 1) * bar - 0.03 }.map { Int((($0.time - Double(b) * bar) * 4).rounded()) }) }
            guard B >= 4 else { continue }
            for (p, n, loud, need) in [(Set([36]), "kick", 0.0, 0.45), (Set([38, 39, 40]), "snare", 0.65, 0.6)] {
                guard (0..<B).contains(where: { !steps(p, $0, loud: loud).isEmpty }) else { continue }
                var best = 0.0; for gap in [1, 2] { let r = (0..<B - gap).map { alike(steps(p, $0, loud: loud), steps(p, $0 + gap, loud: loud)) }.sorted(); best = max(best, r[r.count / 2]) }
                if best < need { v.serious.append("The \(n) of \(t.name) is somewhere else in every bar, so nobody can nod to it. Settle on one or two bars and repeat them. Only the last bar may differ.") }
            }
            for r in rows where [42, 44, 70].contains(r.p) { if Double(r.hits.count) >= Double(B) * bar * 1.9, Set(r.hits.map { Int($0.velocity * 20) }).count == 1 { v.minor.append("The \(r.name.lowercased()) hits equally hard every time. Mix X, x and o.") }
                if (0..<B).filter({ b in r.hits.contains { $0.roll > 1 && $0.time >= Double(b) * bar && $0.time < Double(b + 1) * bar } }).count * 4 > B * 3 { v.minor.append("There's a \(r.name.lowercased()) roll in nearly every bar. They only surprise when they're rare.") } }
        }
        return v
    }
}
