import Foundation

extension Song {
    /// Where a new recording across the song ended up.
    public struct Kept: Equatable, Sendable { public var use: ID, section: ID, clip: ID, take: Int }
    /// Nothing to hear in this part: no recording, no hit, no note.
    func silent(_ q: Part) -> Bool { q.clips.isEmpty && q.lanes.allSatisfy { $0.source == .written && ($0.steps.isEmpty || rhythm($0.rhythm)?.hits.isEmpty != false) } }
    /// A pattern for singing: nothing in it but recordings, or nothing at all yet. It can hold as many voices as you like, each on its own channel.
    /// `on` is a channel that counts as a voice whatever is on it, such as one an acapella was dropped on.
    public func forVoices(_ x: Section, on own: ID? = nil) -> Bool { x.parts.allSatisfy { k, q in silent(q) || q.lanes.isEmpty && (k == own || track(k).map(isVoice) == true) } }
    /// A channel someone sings on, or could. Loops and samples have audio channels too.
    public func isVoice(_ t: Track) -> Bool { guard t.kind == .audio else { return false }; let c = sections.flatMap { $0.parts[t.id]?.clips ?? [] }; return c.isEmpty || c.contains { $0.stretch == .voice || $0.takes.contains { $0.name.hasPrefix("Take ") } } }
    /// A channel for another voice that sounds like this one: same effects, level and input, nothing sung on it yet.
    public func voice(like t: Track?, named n: String? = nil) -> Track {
        var v = t ?? Track(name: "Voice", kind: .audio, volume: -6); if t == nil, track("reverb") != nil { v.sends = ["reverb": -20] }
        let base = n ?? t.map { x in let w = x.name.split(separator: " "); return w.count > 1 && Int(w.last!) != nil ? w.dropLast().joined(separator: " ") : x.name } ?? "Voice", used = Set(tracks.map { $0.name.lowercased() })
        v.id = newID(); v.mute = false; v.solo = false; v.color = tracks.count % 10; v.name = base; var k = 2; while used.contains(v.name.lowercased()) { v.name = "\(base) \(k)"; k += 1 }; return v
    }
    /// The first row under the beat with nothing in the way.
    func freeRow(_ a: Double, _ b: Double) -> Int { let busy = placed; var row = 1; while busy.contains(where: { ($0.use.row ?? 0) == row && $0.start < b - 0.01 && $0.end > a + 0.01 }) { row += 1 }; return row }
    /// Keeps something recorded across the song. Singing over an earlier take adds another take to it, and only the part that was sung again is replaced.
    /// It goes into the pattern that's open, if that one is for this voice. Then into another take that's there, then into an empty pattern waiting there. Only then is a new one made.
    /// - Parameters: `open` is the pattern being looked at, `block` its place in the playlist. `offset` is where in the file, in seconds, `start` was heard. `start` and `beats` are places in the song. Without `use` the take is kept, but earlier ones go on playing.
    @discardableResult public mutating func keep(take file: AudioFile, on t: Track, offset: Double, start: Double, beats: Double, tempo: Double, gain: Double? = nil, open: ID? = nil, block: ID? = nil, use choose: Bool = true) -> Kept {
        pin(); if !files.contains(where: { $0.id == file.id }) { files.append(file) }; let spb = 60 / tempo, bar = barLength; var one = Take(name: "Take 1", file: file.id, offset: offset); one.gain = gain
        func clip(_ at: Double) -> AudioClip { var c = AudioClip(name: t.name, start: at, length: beats, takes: [one], tempo: tempo, stretch: .voice); c.fadeOut = 0.02; return c }
        // Going on where the last part ends: a breath of the old one under the new one isn't a second voice, so it stops there.
        for p in placed where p.use.muted != true && p.use.section != open && arrangement.filter({ $0.section == p.use.section }).count == 1 {
            guard let i = sectionIndex(p.use.section), var q = sections[i].parts[t.id] else { continue }; var cut = false
            for k in q.clips.indices { let a = p.origin + q.clips[k].start, b = a + q.clips[k].length; if a < start - bar / 2, b > start + 0.02, b - start <= bar, start + beats > b { q.clips[k].trimEnd(to: start - a); q.clips[k].fadeOut = 0.04; cut = true } }
            if cut { sections[i].parts[t.id] = q }
        }
        /// The pattern begins earlier. Everything in it stays where it is in the song.
        func grow(_ i: Int, _ u: Int, _ bars: Double, to at: Double) {
            for k in Array(sections[i].parts.keys) { var q = sections[i].parts[k]!; for n in q.clips.indices { q.clips[n].start += bars }; for a in q.automation.indices { for x in q.automation[a].points.indices { q.automation[a].points[x].beat += bars } }; sections[i].parts[k] = q }
            sections[i].bars += Int((bars / bar).rounded()); if let s = arrangement[u].span { arrangement[u].span = s + bars + (arrangement[u].skip ?? 0) }; arrangement[u].at = at; arrangement[u].skip = nil
            let end = at + (arrangement[u].span ?? length(of: sections[i])), row = arrangement[u].row ?? 0, id = arrangement[u].id; if placed.contains(where: { $0.use.id != id && ($0.use.row ?? 0) == row && $0.start < end - 0.01 && $0.end > at + 0.01 }) { arrangement[u].row = freeRow(at, end) }
        }
        /// What was sung begins in the part cut off at the front, so that much of it comes back.
        func uncover(_ u: Int, _ p: Placed) { guard p.skip > 0, start < p.start - 1e-6, start >= p.origin - 1e-6 else { return }; let at = max(p.origin, (start / bar + 1e-6).rounded(.down) * bar), k = at - p.origin; arrangement[u].at = at; arrangement[u].skip = k < 1e-6 ? nil : k; if let s = arrangement[u].span { arrangement[u].span = s + p.start - at } }
        func sung(_ i: Int) -> Bool { forVoices(sections[i], on: t.id) }
        // The open pattern isn't in the playlist yet: it goes where it was sung.
        if let open, let i = sectionIndex(open), sung(i), !arrangement.contains(where: { $0.section == open }) { let at = (start / bar + 1e-6).rounded(.down) * bar; arrangement.append(SectionUse(section: open, at: at, row: freeRow(at, at + max(length(of: sections[i]), beats)))) }
        func plain(_ u: SectionUse) -> Bool { u.muted != true && u.variation.parts[t.id] == nil && (u.section == open || arrangement.filter { $0.section == u.section }.count == 1) }
        func rank(_ u: SectionUse) -> Int { u.id == block ? 0 : u.section == open ? 1 : 2 }
        let order = placed.enumerated().sorted { (rank($0.element.use), $0.offset) < (rank($1.element.use), $1.offset) }.map(\.element)
        // The open pattern comes first in everything: its own takes, then its empty room.
        for wave in [0, 1] { let order = order.filter { (rank($0.use) < 2) == (wave == 0) }
        for p in order where plain(p.use) {
            guard let i = sectionIndex(p.use.section), let u = arrangement.firstIndex(where: { $0.id == p.use.id }), var part = sections[i].parts[t.id], let k = part.clips.firstIndex(where: { c in abs(c.tempo - tempo) < 1e-6 && (rank(p.use) < 2 && sung(i) || start < p.origin + c.start + c.length + bar && start + beats > p.origin + c.start - bar) }) else { continue }
            var c = part.clips[k], from = p.origin
            // Started earlier than last time: the pattern grows to the front, in whole bars.
            if start < from + c.start - 1e-6 {
                let only = sung(i), more = from + c.start - start, room = c.start, bars = more > room ? ((more - room) / bar - 1e-6).rounded(.up) * bar : 0
                if bars > 0 { guard only, from - bars > -1e-6 else { continue }; from -= bars; grow(i, u, bars, to: from); part = sections[i].parts[t.id]!; c.start += bars }
                c.start -= more; c.length += more; for q in c.takes.indices { c.takes[q].offset -= more * spb }; c.comp = c.comp.enumerated().map { CompSpan(start: $0.offset == 0 ? 0 : $0.element.start + more, take: $0.element.take) }; for q in c.tuning.edits.indices { c.tuning.edits[q].time += more * spb }
            }
            uncover(u, p); let at = start - from - c.start, had = c.length; c.length = max(had, at + beats)
            var new = Take(name: "Take \(c.takes.count + 1)", file: file.id, offset: offset - at * spb); new.gain = gain; c.takes.append(new); if choose { c.choose(take: new.id, from: at, to: at + beats) }
            part.clips[k] = c; sections[i].parts[t.id] = part; let need = Int(((c.start + c.length) / bar - 0.02).rounded(.up)); if need > sections[i].bars { setBars(need, section: sections[i].id) }
            if let s = arrangement[u].span, s < length(of: sections[i]) - (arrangement[u].skip ?? 0) { arrangement[u].span = nil }; return Kept(use: p.use.id, section: sections[i].id, clip: c.id, take: c.takes.count)
        }
        for p in order where plain(p.use) && (rank(p.use) < 2 || start < p.end && start + beats > p.start) {
            guard let i = sectionIndex(p.use.section), sung(i), let u = arrangement.firstIndex(where: { $0.id == p.use.id }) else { continue }
            let more = start < p.origin - 1e-6 ? ((p.origin - start) / bar - 1e-6).rounded(.up) * bar : 0; guard p.origin - more > -1e-6 else { continue }; if more > 0 { grow(i, u, more, to: p.origin - more) } else { uncover(u, p) }
            let c = clip(start - p.origin + more); var q = sections[i].parts[t.id] ?? Part(); q.clips.append(c); sections[i].parts[t.id] = q; setBars(max(sections[i].bars, Int(((c.start + beats) / bar - 0.02).rounded(.up))), section: sections[i].id); arrangement[u].span = nil; return Kept(use: p.use.id, section: sections[i].id, clip: c.id, take: 1)
        } }
        let used = Set(sections.map { $0.name.lowercased() }); var name = t.name, n = 2; while used.contains(name.lowercased()) { name = "\(t.name) \(n)"; n += 1 }
        // Patterns sit on bars, so a take begun in the middle of one keeps its place inside.
        let first = (start / bar + 1e-6).rounded(.down) * bar, c = clip(start - first); var x = Section(name: name, bars: max(1, Int(((c.start + beats) / bar - 0.02).rounded(.up))), color: t.color); x.parts[t.id] = Part(clips: [c])
        let u = SectionUse(section: x.id, at: first, row: freeRow(first, first + Double(x.bars) * bar)); sections.append(x); arrangement.append(u); return Kept(use: u.id, section: x.id, clip: c.id, take: 1)
    }
}
