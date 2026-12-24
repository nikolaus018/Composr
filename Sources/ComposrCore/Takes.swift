import Foundation

extension Song {
    /// Where a new recording across the song ended up.
    public struct Kept: Equatable, Sendable { public var use: ID, section: ID, clip: ID, take: Int }
    /// The first row under the beat with nothing in the way.
    func freeRow(_ a: Double, _ b: Double) -> Int { let busy = placed; var row = 1; while busy.contains(where: { ($0.use.row ?? 0) == row && $0.start < b - 0.01 && $0.end > a + 0.01 }) { row += 1 }; return row }
    /// Keeps something recorded across the song. Singing over an earlier take adds another take to it, and only the part that was sung again is replaced.
    /// It goes into the pattern that's open, if that one is for this voice. Then into another take that's there, then into an empty pattern waiting there. Only then is a new one made.
    /// - Parameters: `open` is the pattern being looked at, `block` its place in the playlist. `offset` is where in the file, in seconds, `start` was heard. `start` and `beats` are places in the song.
    @discardableResult public mutating func keep(take file: AudioFile, on t: Track, offset: Double, start: Double, beats: Double, tempo: Double, gain: Double? = nil, open: ID? = nil, block: ID? = nil) -> Kept {
        pin(); files.append(file); let spb = 60 / tempo, bar = barLength; var one = Take(name: "Take 1", file: file.id, offset: offset); one.gain = gain
        func clip(_ at: Double) -> AudioClip { var c = AudioClip(name: t.name, start: at, length: beats, takes: [one], tempo: tempo, stretch: .voice); c.fadeOut = 0.02; return c }
        // Going on where the last part ends: a breath of the old one under the new one isn't a second voice, so it stops there.
        for p in placed where p.use.muted != true && p.use.section != open && arrangement.filter({ $0.section == p.use.section }).count == 1 {
            guard let i = sectionIndex(p.use.section), var q = sections[i].parts[t.id] else { continue }; var cut = false
            for k in q.clips.indices { let a = p.start + q.clips[k].start, b = a + q.clips[k].length; if a < start - bar / 2, b > start + 0.02, b - start <= bar, start + beats > b { q.clips[k].trimEnd(to: start - a); q.clips[k].fadeOut = 0.04; cut = true } }
            if cut { sections[i].parts[t.id] = q }
        }
        func silent(_ i: Int, but id: ID? = nil) -> Bool { sections[i].parts.allSatisfy { k, q in k == id || q.clips.isEmpty && q.lanes.allSatisfy { rhythm($0.rhythm)?.hits.isEmpty != false } } }
        // The open pattern isn't in the playlist yet: it goes where it was sung.
        if let open, let i = sectionIndex(open), silent(i), !arrangement.contains(where: { $0.section == open }) { let at = (start / bar + 1e-6).rounded(.down) * bar; arrangement.append(SectionUse(section: open, at: at, row: freeRow(at, at + max(length(of: sections[i]), beats)))) }
        func plain(_ u: SectionUse) -> Bool { u.muted != true && u.variation.parts[t.id] == nil && (u.section == open || arrangement.filter { $0.section == u.section }.count == 1) }
        func rank(_ u: SectionUse) -> Int { u.id == block ? 0 : u.section == open ? 1 : 2 }
        let order = placed.enumerated().sorted { (rank($0.element.use), $0.offset) < (rank($1.element.use), $1.offset) }.map(\.element)
        // The open pattern comes first in everything: its own takes, then its empty room.
        for wave in [0, 1] { let order = order.filter { (rank($0.use) < 2) == (wave == 0) }
        for p in order where plain(p.use) {
            guard let i = sectionIndex(p.use.section), let u = arrangement.firstIndex(where: { $0.id == p.use.id }), var part = sections[i].parts[t.id], let k = part.clips.firstIndex(where: { c in abs(c.tempo - tempo) < 1e-6 && (rank(p.use) < 2 && silent(i, but: t.id) || start < p.start + c.start + c.length + bar && start + beats > p.start + c.start - bar) }) else { continue }
            var c = part.clips[k], from = p.start
            // Started earlier than last time: the pattern grows to the front, in whole bars.
            if start < from + c.start - 1e-6 {
                let only = sections[i].parts.allSatisfy { $0.key == t.id || $0.value.isEmpty }, more = from + c.start - start, room = c.start, bars = more > room ? ((more - room) / bar - 1e-6).rounded(.up) * bar : 0
                if bars > 0 { guard only, from - bars > -1e-6 else { continue }; from -= bars; arrangement[u].at = from; for q in part.clips.indices { part.clips[q].start += bars }; for a in part.automation.indices { for x in part.automation[a].points.indices { part.automation[a].points[x].beat += bars } }; c.start += bars; sections[i].bars += Int((bars / bar).rounded()) }
                c.start -= more; c.length += more; for q in c.takes.indices { c.takes[q].offset -= more * spb }; c.comp = c.comp.enumerated().map { CompSpan(start: $0.offset == 0 ? 0 : $0.element.start + more, take: $0.element.take) }; for q in c.tuning.edits.indices { c.tuning.edits[q].time += more * spb }
            }
            let at = start - from - c.start, had = c.length; c.length = max(had, at + beats)
            var new = Take(name: "Take \(c.takes.count + 1)", file: file.id, offset: offset - at * spb); new.gain = gain; c.takes.append(new); c.choose(take: new.id, from: at, to: at + beats)
            part.clips[k] = c; sections[i].parts[t.id] = part; let need = Int(((c.start + c.length) / bar - 0.02).rounded(.up)); if need > sections[i].bars { setBars(need, section: sections[i].id) }
            if let s = arrangement[u].span, s < length(of: sections[i]) { arrangement[u].span = nil }; return Kept(use: p.use.id, section: sections[i].id, clip: c.id, take: c.takes.count)
        }
        for p in order where plain(p.use) && start >= p.start - 1e-6 && (start < p.end || rank(p.use) < 2) {
            guard let i = sectionIndex(p.use.section), silent(i), let u = arrangement.firstIndex(where: { $0.id == p.use.id }) else { continue }
            let c = clip(start - p.start); sections[i].parts[t.id] = Part(clips: [c]); setBars(max(sections[i].bars, Int(((c.start + beats) / bar - 0.02).rounded(.up))), section: sections[i].id); arrangement[u].span = nil; return Kept(use: p.use.id, section: sections[i].id, clip: c.id, take: 1)
        } }
        let used = Set(sections.map { $0.name.lowercased() }); var name = t.name, n = 2; while used.contains(name.lowercased()) { name = "\(t.name) \(n)"; n += 1 }
        // Patterns sit on bars, so a take begun in the middle of one keeps its place inside.
        let first = (start / bar + 1e-6).rounded(.down) * bar, c = clip(start - first); var x = Section(name: name, bars: max(1, Int(((c.start + beats) / bar - 0.02).rounded(.up))), color: t.color); x.parts[t.id] = Part(clips: [c])
        let u = SectionUse(section: x.id, at: first, row: freeRow(first, first + Double(x.bars) * bar)); sections.append(x); arrangement.append(u); return Kept(use: u.id, section: x.id, clip: c.id, take: 1)
    }
}
