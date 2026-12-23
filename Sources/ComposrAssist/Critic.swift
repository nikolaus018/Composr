import Foundation
import ComposrCore
import ComposrEngine

/// Hears what makes a beat sound machine-made, from the notes alone. Only judges what an assistant wrote, never the musician's playing.
public enum Critic {
    public struct Verdict: Sendable { public var serious: [String] = [], minor: [String] = []; public var isClean: Bool { serious.isEmpty && minor.isEmpty } }
    /// Requests that write music, as opposed to mixing or arranging it.
    static let creative: Set<String> = ["drums", "notes", "comp", "pattern", "chords"]

    /// Compares a song before and after some requests and judges the parts they wrote.
    public static func review(_ ops: [JSON], from old: Song, to new: Song) -> Verdict {
        guard ops.contains(where: { creative.contains($0["op"].text ?? "") }) else { return Verdict() }
        var v = Verdict()
        for sec in new.sections {
            let was = old.section(sec.id)
            func same(_ t: ID) -> Bool { let a = was?.parts[t]?.lanes ?? [], b = sec.parts[t]?.lanes ?? []; return a.count == b.count && zip(a, b).allSatisfy { $0.steps == $1.steps && $0.source == $1.source && old.rhythm($0.rhythm)?.hits == new.rhythm($1.rhythm)?.hits } }
            let mine = new.parts.filter { sec.parts[$0.id]?.lanes.isEmpty == false && !same($0.id) }, chords = !sec.chords.isEmpty && was?.chords != sec.chords && ops.contains { $0["op"].text == "chords" || !$0["chords"].isNull }
            if mine.isEmpty && !chords { continue }
            let one = judge(new, sec, Set(mine.map(\.id)), chords: chords); for x in one.serious where !v.serious.contains(x) { v.serious.append(x) }; for x in one.minor where !v.minor.contains(x) { v.minor.append(x) }
        }
        return v
    }

    struct Line { var track: Track, notes: [GridNote], bars: [[GridNote]], onsets: [Double], written: Bool }
    static func judge(_ s: Song, _ sec: Section, _ mine: Set<ID>, chords: Bool) -> Verdict {
        var v = Verdict(); let cx = SectionContext(song: s, section: sec), bar = s.barLength, B = sec.bars
        func line(_ t: Track) -> Line? {
            guard t.kind == .instrument, let p = sec.parts[t.id], !p.lanes.isEmpty else { return nil }; let n = NoteEdit.solid(p, in: cx, rhythms: s.rhythms, feels: s.feels); guard !n.isEmpty else { return nil }
            var on: [Double] = []; for x in n where x.time - (on.last ?? -1) > 0.06 { on.append(x.time) }
            return Line(track: t, notes: n, bars: (0..<B).map { b in n.filter { $0.time >= Double(b) * bar - 0.03 && $0.time < Double(b + 1) * bar - 0.03 } }, onsets: on, written: p.lanes.allSatisfy { $0.source == .written })
        }
        let all = s.parts.filter { !$0.mute }.compactMap(line), lines = all.filter { mine.contains($0.track.id) }, whole = mine.count >= 3
        func isBass(_ l: Line) -> Bool { Library.preset(l.track.sound?.preset ?? "").category == "Bass" }
        let tunes = lines.filter { !isBass($0) }

        // MARK: Harmony
        if chords, sec.chords.count > 1 {
            let c = sec.chords.sorted { $0.beat < $1.beat }, plain = c.allSatisfy { ["", "m"].contains($0.chord.suffix) && $0.chord.bass == nil }; var roots: [Int] = []; for x in c { roots.append(mod(x.chord.root - s.key.tonic, 12)) }
            if let k = (1...max(1, min(8, roots.count))).first(where: { n in roots.indices.allSatisfy { roots[$0] == roots[$0 % n] } }) { roots = Array(roots.prefix(k)) }
            let stock: [[Int]] = s.key.scale.isMinorish ? [[0, 8, 3, 10], [0, 3, 10, 8], [0, 10, 8, 10], [0, 8, 10], [0, 3, 8, 10], [0, 10, 8, 7]] : [[0, 7, 9, 5], [9, 5, 0, 7], [0, 9, 5, 7], [5, 7, 9, 0], [0, 5, 7], [0, 5, 9, 7]]
            if plain, stock.contains(roots) { v.serious.append("The chords are the most used loop there is, in plain triads. Pick a less obvious turn: borrow a chord, use color (9ths, maj7, sus), put another note in the bass, or stay on two chords and let the melody move.") }
        }
        // MARK: Parts that play themselves
        for l in tunes where s.part(l.track.id, Place(sec.id))?.lanes.contains(where: { if case .arp = $0.source { true } else { false } }) == true { v.serious.append("\(l.track.name) is an automatic arpeggio, which is what makes beats sound like a preset. Write its notes yourself: a figure with a shape, held notes, and gaps.") }
        if whole, !lines.isEmpty, lines.allSatisfy({ !$0.written }) { v.serious.append("No part was actually composed: they all follow the chords by themselves.") }
        // MARK: Something to remember
        if whole, !tunes.isEmpty, !all.contains(where: { !isBass($0) && $0.written && hook($0, bar: bar, bars: B) }) { v.serious.append("There's no hook. One part needs a short idea you could hum: a rhythm of three to six notes with a rest after it, that comes back and changes the second time.") }
        for l in tunes where l.written && B >= 4 {
            let per = Double(l.onsets.count) / Double(B), gaps = zip(l.onsets, l.onsets.dropFirst() + [cx.length]).filter { $1 - $0 >= 0.99 }.count
            if per >= bar * 1.6, gaps * 4 < B { v.serious.append("\(l.track.name) never stops for breath: about \(Int(per.rounded())) notes in every bar. Take out at least a third of them, and leave a beat or more empty somewhere in each two bars.") }
            let shapes = Set(l.bars.filter { !$0.isEmpty }.map { b in Set(b.map { Int(($0.time.truncatingRemainder(dividingBy: bar) * 8).rounded()) }) }); if shapes.count == 1, per > 1.5 { v.serious.append("\(l.track.name) has the same rhythm in all \(B) bars. Change it at least every second bar.") }
            let sig = l.bars.map { b in Set(b.map { "\(Int(($0.time.truncatingRemainder(dividingBy: bar) * 8).rounded()))|\($0.pitch)" }) }; var copies: [Int] = []; for k in sig.indices where !sig[k].isEmpty && sig[..<k].contains(sig[k]) { copies.append(k + 1) }
            if copies.count * 2 >= B { v.serious.append("\(l.track.name) is copy and paste: bars \(copies.map(String.init).joined(separator: ", ")) are exact repeats. Repeat the idea, but end it differently, drop a note, or answer it higher or lower.") } else if copies.count * 3 >= B { v.minor.append("\(l.track.name) repeats bars \(copies.map(String.init).joined(separator: ", ")) exactly. A changed ending would help.") }
            let vel = l.notes.map(\.velocity), mean = vel.reduce(0, +) / Double(vel.count), dev = (vel.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(vel.count)).squareRoot(); if vel.count >= 8, dev < 0.035 { v.minor.append("Every note of \(l.track.name) is equally strong. Lean on some and brush others (v45 to v95).") }
        }
        // MARK: Bass
        let kick = s.parts.filter { $0.kind == .drums && !$0.mute }.flatMap { t in (sec.parts[t.id]?.lanes ?? []).filter { !$0.muted && $0.steps.first?.notes.first?.pitch == 36 }.compactMap { s.rhythm($0.rhythm) } }.flatMap { NoteEdit.repeated($0, to: cx.length).hits.map(\.time) }
        for l in lines where isBass(l) {
            let low = l.notes.filter { $0.pitch < 28 }; if low.count * 5 >= l.notes.count { v.serious.append("\(l.track.name) goes down to \(Pitch.name(low.map(\.pitch).min()!, flats: s.key.prefersFlats)), too low to hear on most speakers. Keep it between E1 and about G2.") }
            if kick.count >= B, l.onsets.count >= B { let hit = l.onsets.filter { o in kick.contains { abs($0 - o) < 0.13 } }.count; if hit * 3 < l.onsets.count { v.minor.append("\(l.track.name) ignores the kick. Let most of its notes start with one.") } }
            if l.written, B >= 4 { let sig = l.bars.map { b in b.map { "\(Int(($0.time.truncatingRemainder(dividingBy: bar) * 8).rounded()))" }.joined(separator: ",") }; if Set(sig.filter { !$0.isEmpty }).count == 1, l.onsets.count > B { v.minor.append("\(l.track.name) has the same rhythm in every bar.") } }
        }
        // MARK: Drums
        for t in s.parts where t.kind == .drums && mine.contains(t.id) {
            let rows = (sec.parts[t.id]?.lanes ?? []).compactMap { l in s.rhythm(l.rhythm).map { (l, NoteEdit.repeated($0, to: cx.length)) } }; guard !rows.isEmpty else { continue }
            let sig = (0..<B).map { b in rows.map { _, r in r.hits.filter { $0.time >= Double(b) * bar - 0.03 && $0.time < Double(b + 1) * bar - 0.03 }.map { "\(Int(($0.time.truncatingRemainder(dividingBy: bar) * 8).rounded())).\($0.roll)" }.joined(separator: ",") }.joined(separator: "|") }, kinds = Set(sig).count
            if B >= 4, kinds == 1 { v.serious.append("\(t.name) plays the same bar \(B) times. Change something small in bar 2 or 4 and do more at the end of the section: the drums op takes \"bars\", like {\"bars\": [\(B)]}.") } else if B >= 8, kinds == 2 { v.minor.append("\(t.name) only alternates two bars. Give bar 4 and bar \(B) something of their own.") }
            for (l, r) in rows where [42, 44, 51, 70].contains(l.steps.first?.notes.first?.pitch ?? 0) {
                let h = r.hits; if Double(h.count) >= Double(B) * bar * 1.9, Set(h.map { Int($0.velocity * 20) }).count == 1 { v.minor.append("The \(l.name.lowercased()) hits equally hard every time. Mix X, x and o.") }
                let rolls = (0..<B).filter { b in h.filter { $0.roll > 1 && $0.time >= Double(b) * bar && $0.time < Double(b + 1) * bar }.count > 0 }.count; if B >= 4, rolls * 4 > B * 3 { v.minor.append("There's a \(l.name.lowercased()) roll in nearly every bar. They only surprise when they're rare.") }
            }
        }
        return v
    }
    /// A tune rather than a texture: few enough notes, a real rest, more than one rhythm, and somewhere to go.
    static func hook(_ l: Line, bar: Double, bars: Int) -> Bool {
        guard l.onsets.count >= 3 else { return false }; let end = Double(bars) * bar, active = Double(max(1, l.bars.filter { !$0.isEmpty }.count)), per = Double(l.onsets.count) / active
        let rests = zip(l.onsets, l.onsets.dropFirst() + [end]).filter { $1 - $0 >= 1.45 }.count, top = l.onsets.compactMap { o in l.notes.filter { abs($0.time - o) < 0.07 }.map(\.pitch).max() }
        return per <= bar * 1.75 && rests * 4 >= Int(active) && Set(top).count >= 3 && (bars < 4 || Set(l.bars.map { b in b.map { Int(($0.time.truncatingRemainder(dividingBy: bar) * 8).rounded()) } }).count > 1)
    }
}
