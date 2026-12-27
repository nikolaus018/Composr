import Foundation

extension Song {
    /// Puts something that was just sung on its track. Where there's a recording already it becomes another take of it, otherwise it's a region of its own.
    /// - Parameters: `offset` is where it begins in the file, in seconds. `use` is false for something too quiet to replace what's there.
    @discardableResult public mutating func keep(
        onTrack t: ID, take file: AudioFile, offset: Double, start: Double, beats: Double, tempo: Double, gain: Double?,
        use choose: Bool = true, bent: [(at: Double, to: Double)] = []
    ) -> Kept? {
        guard isTracked, let k = track(t), k.kind == .audio, beats > 0.01 else { return nil }
        if !files.contains(where: { $0.id == file.id }) { files.append(file) }
        let spb = 60 / tempo
        let end = start + beats
        var one = Take(name: "Take 1", file: file.id, offset: offset)
        /// Sung while the tempo changed: which second belongs where.
        func bend(_ c: inout AudioClip, from s: Double) {
            guard !bent.isEmpty else { return }
            c.timing = (c.timing ?? []) + bent.map { TimeEdit(at: s + $0.at, to: s + $0.to, take: one.id) }
        }
        one.gain = gain
        one.sung = Take.Stretch(offset, offset + (bent.last?.at ?? beats * spb))
        // Going on where the last part ends: a breath of the old one under the new one isn't another take, so it stops there.
        for p in regions(on: t)
        where p.start < start - barLength(at: start) / 2 && p.end > start + 0.02 && p.end - start <= barLength(at: start) && end > p.end {
            trim(p.use.id, end: start)
            change(clipIn: p.use.id) { $0.fadeOut = 0.04 }
        }
        func shared(_ p: Placed) -> Double { min(p.end, end) - max(p.start, start) }
        let under = regions(on: t).filter { p in
            guard let c = clip(in: p.use.id), p.use.muted != true, p.length <= p.natural - p.skip + 0.001 else { return false }
            return shared(p) > 0.05 && abs(c.tempo - tempo) < 1e-6 && c.backwards != true
        }
        guard let main = under.max(by: { shared($0) < shared($1) }) else {
            var c = AudioClip(name: k.name, start: 0, length: beats, takes: [one], tempo: tempo, stretch: .voice).styled(takeStyle(of: t))
            c.fadeOut = 0.02
            bend(&c, from: 0)
            let u = newRecording(c, on: t, at: start, name: k.name)
            guard let p = region(u), let id = clip(in: u)?.id else { return nil }
            return Kept(use: u, section: p.use.section, clip: id, take: 1)
        }
        let u = main.use.id
        bake(u)
        guard let p = region(u), var c = clip(in: u) else { return nil }
        var from = p.start
        func widen(to a: Double) {
            guard a < from - 1e-6 else { return }
            let more = from - a
            c.length += more
            for q in c.takes.indices { c.takes[q].offset -= more * spb }
            c.comp = c.comp.enumerated().map { CompSpan(start: $0.offset == 0 ? 0 : $0.element.start + more, take: $0.element.take) }
            c.shiftEdits(by: more * spb)
            c.harmonies?.shift(more)
            from = a
        }
        // Where a take ends, its file may go on. Only what was sung belongs to it.
        for q in c.takes.indices where c.takes[q].sung == nil {
            c.takes[q].sung = Take.Stretch(max(0, c.takes[q].offset), c.takes[q].offset + c.length * spb)
        }
        widen(to: start)
        c.length = max(c.length, end - from)
        // Other recordings under it become takes of this one, still heard where nothing covers them.
        for o in under where o.use.id != u {
            bake(o.use.id)
            guard let r = region(o.use.id), let d = clip(in: o.use.id) else { continue }
            widen(to: r.start)
            c.length = max(c.length, r.end - from)
            let at = r.start - from
            var ids: [ID: ID] = [:]
            for var x in d.takes {
                let old = x.id
                x.id = newID()
                ids[old] = x.id
                x.name = "Take \(c.nextTake)"
                if x.sung == nil { x.sung = Take.Stretch(max(0, x.offset), x.offset + d.length * spb) }
                x.offset -= at * spb
                let g = (x.gain ?? 0) + d.gain - c.gain
                x.gain = abs(g) < 1e-9 ? nil : g
                c.takes.append(x)
            }
            for h in d.heard { if let n = ids[h.take.id] { c.choose(take: n, from: at + h.start, to: at + h.end) } }
            c.addEdits(from: d, at: at * spb) { .some($0.flatMap { ids[$0] }) }
            arrangement.removeAll { $0.id == o.use.id }
        }
        let at = start - from
        one.name = "Take \(c.nextTake)"
        one.offset = offset - at * spb
        c.takes.append(one)
        bend(&c, from: at * spb)
        if choose { c.choose(take: one.id, from: at, to: at + beats) }
        guard let k2 = arrangement.firstIndex(where: { $0.id == u }), let s = sectionIndex(arrangement[k2].section) else { return nil }
        c.start = 0
        sections[s].parts[t]!.clips = [c]
        sections[s].beats = c.length
        arrangement[k2].at = from
        makeRoom(for: [u])
        return Kept(use: u, section: sections[s].id, clip: c.id, take: c.takes.count)
    }
}
