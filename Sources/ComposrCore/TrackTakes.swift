import Foundation

extension Song {
    /// A recording that was only cut in two there: the region before it ends where this one goes on. Somebody who sings a line again across the cut means both.
    private func goesOn(into p: Placed, on t: ID) -> Bool {
        guard let c = clip(in: p.use.id) else { return false }
        return regions(on: t).contains { q in
            guard abs(q.end - p.start) < 0.01, let d = clip(in: q.use.id) else { return false }
            // About the same moment of the same file, counted from both sides. Words moved by hand shift it a little, and at the cut another take may begin.
            return d.takes.contains { a in
                c.takes.contains { b in
                    a.file == b.file && abs(a.offset + (p.start - q.start - d.start) * 60 / d.tempo - b.offset + c.start * 60 / c.tempo) < 1
                }
            }
        }
    }
    /// Puts something that was just sung on its track. Where there's a recording already it becomes another take of it, otherwise it's a region of its own.
    /// - Parameters: `offset` is where it begins in the file, in seconds. `use` is false for something too quiet to replace what's there. `style` is how a region of its own is set up, otherwise like the newest one. `exact` is for bars somebody chose: they're filled to the end, whatever comes after.
    @discardableResult public mutating func keep(
        onTrack t: ID, take file: AudioFile, offset: Double, start: Double, beats: Double, tempo: Double, gain: Double?,
        use choose: Bool = true, bent: [(at: Double, to: Double)] = [], style: TakeStyle? = nil, exact: Bool = false
    ) -> Kept? {
        guard isTracked, let k = track(t), k.kind == .audio, beats > 0.01 else { return nil }
        if !files.contains(where: { $0.id == file.id }) { files.append(file) }
        let spb = 60 / tempo
        let sang = beats
        // The last word of a verse often runs into the hook that's there already. It covered the hook's first word, and both became one region. The take stops where the next part begins; its edge can be pulled to hear the rest.
        let bar = barLength(at: start)
        let next =
            exact || !choose
            ? nil
            : regions(on: t).filter { p in
                let over = start + sang - p.start
                return p.use.muted != true && over > 0.02 && over <= bar && p.end > start + sang + 0.02
                    && p.start - start >= max(bar / 2, over * 2) && !goesOn(into: p, on: t)
            }.map(\.start).min()
        let beats = next.map { $0 - start } ?? beats
        let end = start + beats
        var one = Take(name: "Take 1", file: file.id, offset: offset)
        /// Sung while the tempo changed: which second belongs where.
        func bend(_ c: inout AudioClip, from s: Double) {
            guard !bent.isEmpty else { return }
            c.timing = (c.timing ?? []) + bent.map { TimeEdit(at: s + $0.at, to: s + $0.to, take: one.id) }
        }
        one.gain = gain
        one.sung = Take.Stretch(offset, offset + (bent.last?.at ?? sang * spb))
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
            var c = AudioClip(name: k.name, start: 0, length: beats, takes: [one], tempo: tempo, stretch: .voice).styled(
                style ?? takeStyle(of: t))
            c.fadeOut = next == nil ? 0.02 : 0.04
            bend(&c, from: 0)
            let u = newRecording(c, on: t, at: start, name: k.name)
            guard let p = region(u), let id = clip(in: u)?.id else { return nil }
            return Kept(use: u, section: p.use.section, clip: id, take: 1, stopped: next != nil)
        }
        let u = main.use.id
        bake(u)
        guard let p = region(u), var c = clip(in: u) else { return nil }
        c.claimEdits()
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
            guard let r = region(o.use.id), var d = clip(in: o.use.id) else { continue }
            d.claimEdits()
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
        // Between words that were moved in the takes around it, the new one stays where it was sung.
        if choose, bent.isEmpty, let t = c.timing, !t.isEmpty {
            let (a, b) = (at * spb, (at + beats) * spb)
            c.timing = t.compactMap { e in
                // A word that reaches over an edge of the new take is cut off there. One that begins right behind the edge isn't heard any more.
                // One that lies right on the edge would take the place of what holds the new take there, and pull it along by as far as that word was moved.
                if e.at < a - 0.002 { return TimeEdit(at: e.at, to: min(e.to, a - 0.002), take: e.take) }
                if e.at > b + 0.002 { return TimeEdit(at: e.at, to: max(e.to, b + 0.002), take: e.take) }
                return e.at < a + 0.07 || e.at > b - 0.07 ? nil : e
            }
            for s in [at * spb, (at + beats) * spb] { c.timing!.append(TimeEdit(at: s, to: s, take: one.id)) }
        }
        bend(&c, from: at * spb)
        if choose { c.choose(take: one.id, from: at, to: at + beats) }
        guard let k2 = arrangement.firstIndex(where: { $0.id == u }), let s = sectionIndex(arrangement[k2].section) else { return nil }
        c.start = 0
        sections[s].parts[t]!.clips = [c]
        sections[s].beats = c.length
        arrangement[k2].at = from
        makeRoom(for: [u])
        return Kept(use: u, section: sections[s].id, clip: c.id, take: c.takes.count, stopped: next != nil)
    }
}
