import Foundation

extension Part {
    /// Rounds recorded while the pattern repeats. They join the takes that are there, also when the pattern has got longer or shorter since, and the last one is heard. Nothing that was sung before goes missing.
    /// - Parameters: `length` is how long the pattern is now, in beats. `new` is the recording as it would be on its own, with all rounds in it.
    /// - Returns: the recording they're in.
    @discardableResult public mutating func keep(rounds new: AudioClip, length: Double) -> ID {
        let spb = 60 / new.tempo
        func meets(_ c: AudioClip) -> Bool { c.recorded && c.start < length - 0.01 && c.start + c.length > 0.01 }
        func same(_ c: AudioClip) -> Bool { meets(c) && abs(c.tempo - new.tempo) < 1e-6 }
        guard let k = clips.indices.filter({ same(clips[$0]) }).max(by: { clips[$0].length < clips[$1].length }) else {
            // Sung at another tempo, it can't share a recording with these. It's kept, but it doesn't sound underneath.
            for i in clips.indices where meets(clips[i]) { for t in clips[i].takes.indices { clips[i].takes[t].hear = false } }
            clips.append(new)
            return new.id
        }
        var c = clips[k]
        let more = c.start
        let long = c.length
        // Where a take ends, its file may go on with the next round.
        for q in c.takes.indices where c.takes[q].sung == nil {
            c.takes[q].sung = Take.Stretch(max(0, c.takes[q].offset), c.takes[q].offset + long * spb)
        }
        if more > 1e-9 {
            c.start = 0
            c.length += more
            for q in c.takes.indices { c.takes[q].offset -= more * spb }
            c.comp = c.comp.enumerated().map { CompSpan(start: $0.offset == 0 ? 0 : $0.element.start + more, take: $0.element.take) }
            c.shiftEdits(by: more * spb)
            c.harmonies?.shift(more)
        }
        c.length = max(c.length, length - c.start)
        // Other recordings under it become takes of this one, or they'd sound along with it.
        let others = clips.filter { $0.id != c.id && same($0) }
        for var o in others {
            o.claimEdits()
            for var t in o.takes {
                let old = t.id
                let at = (o.start - c.start) * spb
                if c.takes.contains(where: { $0.id == t.id }) { t.id = newID() }
                if c.takes.contains(where: { $0.name == t.name }) { t.name = "Take \(c.nextTake)" }
                t.offset -= at
                let g = (t.gain ?? 0) + o.gain - c.gain
                t.gain = abs(g) < 1e-9 ? nil : g
                t.hear = nil
                if t.sung == nil { t.sung = Take.Stretch(max(0, t.offset + at), t.offset + at + o.length * spb) }
                c.takes.append(t)
                c.addEdits(from: o, at: at) { $0 == old ? .some(t.id) : nil }
            }
        }
        c.tuning.edits.sort { $0.time < $1.time }
        c.claimEdits()
        for var t in new.takes {
            t.name = "Take \(c.nextTake)"
            t.offset += c.start * spb
            c.takes.append(t)
        }
        if let last = c.takes.last { c.choose(take: last.id, from: -c.start, to: length - c.start) }
        clips[k] = c
        clips.removeAll { x in others.contains { $0.id == x.id } }
        return c.id
    }
}

extension Song {
    /// Where a new recording across the song ended up.
    public struct Kept: Equatable, Sendable {
        public var use: ID, section: ID, clip: ID, take: Int
        /// It ends where the next part begins, although the singing went on.
        public var stopped = false
    }
    /// Nothing to hear in this part: no recording, no hit, no note.
    public func silent(_ q: Part) -> Bool {
        q.clips.isEmpty && q.lanes.allSatisfy { $0.source == .written && ($0.steps.isEmpty || rhythm($0.rhythm)?.hits.isEmpty != false) }
    }
    /// A pattern for singing: nothing in it but recordings, or nothing at all yet. It can hold as many voices as you like, each on its own channel.
    /// `on` is a channel that counts as a voice whatever is on it, such as one an acapella was dropped on.
    public func forVoices(_ x: Section, on own: ID? = nil) -> Bool {
        x.parts.allSatisfy { k, q in silent(q) || q.lanes.isEmpty && (k == own || track(k).map(isVoice) == true) }
    }
    /// A channel someone sings on, or could. Loops and samples have audio channels too.
    public func isVoice(_ t: Track) -> Bool {
        guard t.kind == .audio else { return false }
        let c = sections.flatMap { $0.parts[t.id]?.clips ?? [] }
        return c.isEmpty || c.contains { $0.stretch == .voice || $0.takes.contains { $0.name.hasPrefix("Take ") } }
    }
    /// A channel for another voice that sounds like this one: same effects, level and input, nothing sung on it yet.
    public func voice(like t: Track?, named n: String? = nil) -> Track {
        var v = (t ?? Track(name: "Voice", kind: .audio, effects: Song.vocalChain, volume: 0)).copied()
        v.monitor = t?.monitor ?? false
        // Its curves were drawn for what was sung there, and it's meant to be seen.
        v.automation = nil
        v.hidden = nil
        v.notes = nil
        if t == nil, track("reverb") != nil { v.sends = ["reverb": -20] }
        let base =
            n ?? t.map { x in
                let w = x.name.split(separator: " ")
                return w.count > 1 && Int(w.last!) != nil ? w.dropLast().joined(separator: " ") : x.name
            } ?? "Voice"
        let used = Set(tracks.map { $0.name.lowercased() })
        v.takes = t.flatMap { takeStyle(of: $0.id) }
        v.takes?.harmonies = nil
        v.takes?.align = nil  // they belong to the one voice they were set for
        v.mute = false
        v.solo = false
        v.color = tracks.count % 10
        v.name = base
        var k = 2
        while used.contains(v.name.lowercased()) {
            v.name = "\(base) \(k)"
            k += 1
        }
        return v
    }
    /// What every recorded voice needs before anything else: no rumble, no boxiness, a steady level and soft S sounds. Plain on purpose.
    public static var vocalChain: [EffectSlot] {
        [
            // Nothing is lifted before anybody has sung. Takes from a close condenser have too much at 3.5 kHz already; a vocal preset fits the EQ to the voice later.
            EffectSlot("eq", ["lowCut": 90, "midF": 300, "midG": -2, "mid2F": 3500, "mid2G": 0]),
            EffectSlot("comp", ["threshold": -20, "ratio": 3]), EffectSlot("deess"),
        ]
    }
    /// How recordings on this channel sound: like the newest one on it. Setting up a voice once is enough, also for the parts sung next.
    public func takeStyle(of t: ID) -> TakeStyle? {
        let order = Dictionary(files.enumerated().map { ($1.id, $0) }) { a, _ in a }
        let mine = sections.flatMap { $0.parts[t]?.clips ?? [] }.filter { $0.stretch == .voice }
        guard
            var s = mine.max(by: { a, b in
                (a.takes.compactMap { order[$0.file] }.max() ?? -1) < (b.takes.compactMap { order[$0.file] }.max() ?? -1)
            }).map(TakeStyle.init)
        else { return track(t)?.takes }
        // Harmonies in the hook only are part of the arrangement, not of the voice. They once came along onto the next verse.
        if s.harmonies != nil, mine.contains(where: { TakeStyle($0).harmonies != s.harmonies }) { s.harmonies = nil }
        return s
    }
    /// The tracks somebody has sung on.
    private var sungOn: Set<ID> {
        sections.reduce(into: []) { o, x in
            for (t, p) in x.parts where p.clips.contains(where: { $0.stretch == .voice }) { o.insert(t) }
        }
    }
    /// A voice keeps its setup when its last recording goes. Whoever deletes a take to sing it again wants the same mix on the new one:
    /// it once came in untuned and at another level, right after Claude had promised the opposite.
    public mutating func keepSetups(from old: Song) {
        let gone = old.sungOn.subtracting(sungOn)
        guard !gone.isEmpty else { return }
        for i in tracks.indices where gone.contains(tracks[i].id) { tracks[i].takes = old.usualStyle(of: tracks[i].id) }
    }
    /// How most of a voice was set up, by how long it's heard. One odd take, sung last, once gave its setup to a whole song that was sung again.
    private func usualStyle(of t: ID) -> TakeStyle? {
        let newest = takeStyle(of: t)
        var long: [TakeStyle: Double] = [:]
        // Levels differ from take to take, so they don't make another setup.
        func plain(_ s: TakeStyle) -> TakeStyle {
            var s = s
            s.gain = 0
            return s
        }
        for c in sections.flatMap({ $0.parts[t]?.clips ?? [] }) where c.stretch == .voice {
            long[plain(TakeStyle(c)), default: 0] += c.length
        }
        guard let most = long.values.max(), let newest, long[plain(newest)] ?? 0 < most - 0.01 else { return newest }
        // Of the recordings set up that way, the longest gives the level.
        return sections.flatMap { $0.parts[t]?.clips ?? [] }.filter { $0.stretch == .voice && long[plain(TakeStyle($0))] == most }
            .max { $0.length < $1.length }.map(TakeStyle.init) ?? newest
    }
    /// Two takes that should be heard together, like a canon or a double. The newer one moves to a voice of its own, and what it covered is heard again.
    /// - Parameter was: which takes were heard before this one came, if that's still known.
    /// - Returns: the new channel, or nil when there's nothing to separate.
    @discardableResult public mutating func layer(
        take id: ID, of clip: ID, on t: ID, in section: ID, was: [CompSpan]? = nil, length: Double? = nil
    ) -> ID? {
        guard let i = sectionIndex(section), let ti = trackIndex(t),
            let k = sections[i].parts[t]?.clips.firstIndex(where: { $0.id == clip }), let c = sections[i].parts[t]?.clips[k],
            c.takes.count > 1, let take = c.takes.first(where: { $0.id == id })
        else { return nil }
        let spb = 60 / c.tempo
        let secs = Dictionary(files.map { ($0.id, $0.seconds) }) { a, _ in a }
        func reach(_ q: Take) -> ClosedRange<Double> {
            if q.sung != nil { return c.reach(of: q) }
            let a = max(0, -q.offset / spb)
            return a...max(a, min(c.length, ((secs[q.file] ?? .infinity) - q.offset) / spb))
        }
        // All of it, if all of it is heard or none. Otherwise just the stretches that were.
        let some = c.compRegions.filter { $0.take.id == id }
        let all = take.hear == true || some.isEmpty ? c.reach(of: take) : nil
        let mine = all.map { [(start: $0.lowerBound, end: $0.upperBound, take: take)] } ?? some
        let lo = mine.map(\.start).min() ?? reach(take).lowerBound
        let hi = mine.map(\.end).max() ?? reach(take).upperBound
        guard hi - lo > 0.05 else { return nil }
        // The new voice plays just the stretch this take was heard in.
        var own = c
        own.harmonies = nil
        own.align = nil
        own.id = newID()
        own.takes = [take]
        own.takes[0].name = "Take 1"
        own.takes[0].hear = nil
        own.keepEdits { $0 == id }
        own.comp = [CompSpan(start: 0, take: id)]
        own.trimEnd(to: hi)
        own.trimStart(by: lo)
        own.fadeOut = max(own.fadeOut, 0.02)
        var v = voice(like: tracks[ti])
        own.name = v.name
        v.mute = tracks[ti].mute
        tracks.insert(v, at: ti + 1)
        if isTracked {
            // On its own track it's a region of its own, wherever this one is heard.
            for p in placed where p.use.section == section { newRecording(own, on: v.id, at: p.origin + own.start, name: sections[i].name) }
        } else {
            sections[i].parts[v.id] = Part(clips: [own])
        }
        var rest = c
        rest.takes.removeAll { $0.id == id }
        rest.dropEdits(of: id)
        let left = Set(rest.takes.map(\.id))
        if let was, !was.isEmpty, was.allSatisfy({ left.contains($0.take) }) {
            rest.comp = was
        } else {
            rest.comp.removeAll { $0.take == id }
            for m in some {
                // The newest take that has something there fills the hole, then the one before it, and so on.
                var at = m.start
                while at < m.end - 0.01 {
                    guard let q = rest.takes.last(where: { reach($0).contains(at + 0.005) }) else { break }
                    let to = min(m.end, reach(q).upperBound)
                    rest.comp.append(CompSpan(start: at, take: q.id))
                    if to <= at + 0.005 { break }
                    at = to
                }
            }
            rest.comp.sort { $0.start < $1.start }
            if rest.comp.isEmpty { rest.comp = [CompSpan(start: 0, take: rest.takes.last!.id)] }
            rest.comp[0].start = 0
            rest.comp = rest.comp.reduce(into: []) { if $0.last?.take != $1.take { $0.append($1) } }
        }
        // It ends where the takes left in it end.
        rest.length = min(length ?? rest.length, max(0.1, rest.takes.map { reach($0).upperBound }.max() ?? rest.length))
        rest.comp = rest.comp.enumerated().filter { $0.offset == 0 || $0.element.start < rest.length - 0.01 }.map(\.element)
        sections[i].parts[t]!.clips[k] = rest
        return v.id
    }
    /// The other way round from `layer`: a recording on one channel becomes takes of the recording on another, and is heard where it was, together with what's there. A channel left with nothing goes.
    /// - Returns: false when there's nothing to move.
    @discardableResult public mutating func join(clip id: ID, of from: ID, into t: ID, in section: ID) -> Bool {
        if isTracked { return joinTracked(from: from, into: t, section) }
        guard from != t, track(t)?.kind == .audio, let i = sectionIndex(section), var source = sections[i].parts[from],
            let n = source.clips.firstIndex(where: { $0.id == id })
        else { return false }
        let own = source.clips.remove(at: n)
        var part = sections[i].parts[t] ?? Part()
        func shared(_ c: AudioClip) -> Double { min(c.start + c.length, own.start + own.length) - max(c.start, own.start) }
        if let k = part.clips.indices.filter({ abs(part.clips[$0].tempo - own.tempo) < 1e-6 && shared(part.clips[$0]) > 0 }).max(by: {
            shared(part.clips[$0]) < shared(part.clips[$1])
        }) {
            part.clips[k] = AudioClip.joined(own, into: part.clips[k])
        } else {
            part.clips.append(own)
        }
        sections[i].parts[t] = part
        sections[i].parts[from] = source
        if sections.allSatisfy({ $0.parts[from]?.isEmpty != false }) { remove(track: from) }
        return true
    }
    /// The same for songs made of tracks, where every recording is a region of its own.
    private mutating func joinTracked(from: ID, into t: ID, _ section: ID) -> Bool {
        guard from != t, track(t)?.kind == .audio else { return false }
        var done = false
        for u in placed.filter({ $0.use.section == section && track(of: $0.use) == from }).map(\.use.id) {
            for r in regions(on: t) { bake(r.use.id) }
            bake(u)
            guard let p = region(u), var own = clip(in: u) else { continue }
            own.start = p.start
            func shared(_ r: Placed) -> Double { min(r.end, p.end) - max(r.start, p.start) }
            let over = regions(on: t).filter { shared($0) > 0 && clip(in: $0.use.id).map { abs($0.tempo - own.tempo) < 1e-6 } == true }
            if let r = over.max(by: { shared($0) < shared($1) }), var c = clip(in: r.use.id) {
                c.start = r.start
                let both = AudioClip.joined(own, into: c)
                delete(regions: [u, r.use.id])
                newRecording(both, on: t, at: both.start, name: both.name)
            } else {
                let name = self.section(p.use.section)?.name ?? own.name
                delete(regions: [u])
                newRecording(own, on: t, at: own.start, name: name)
            }
            done = true
        }
        if done, regions(on: from).isEmpty { remove(track: from) }
        return done
    }
    /// The first row under the beat with nothing in the way.
    func freeRow(_ a: Double, _ b: Double) -> Int {
        let busy = placed
        var row = 1
        while busy.contains(where: { ($0.use.row ?? 0) == row && $0.start < b - 0.01 && $0.end > a + 0.01 }) { row += 1 }
        return row
    }
    /// Keeps something recorded across the song. Singing over an earlier take adds another take to it, and only the part that was sung again is replaced.
    /// It goes into the pattern that's open, if that one is for this voice. Then into another take that's there, then into an empty pattern waiting there. Only then is a new one made.
    /// - Parameters: `open` is the pattern being looked at, `block` its place in the playlist. `offset` is where in the file, in seconds, `start` was heard. `start` and `beats` are places in the song. Without `use` the take is kept, but earlier ones go on playing.
    @discardableResult public mutating func keep(
        take file: AudioFile, on t: Track, offset: Double, start: Double, beats: Double, tempo: Double, gain: Double? = nil,
        open: ID? = nil, block: ID? = nil, use choose: Bool = true
    ) -> Kept {
        pin()
        if !files.contains(where: { $0.id == file.id }) { files.append(file) }
        let spb = 60 / tempo
        let bar = barLength
        let style = takeStyle(of: t.id)
        var one = Take(name: "Take 1", file: file.id, offset: offset)
        one.gain = gain
        one.sung = Take.Stretch(offset, offset + beats * spb)
        func clip(_ at: Double) -> AudioClip {
            var c = AudioClip(name: t.name, start: at, length: beats, takes: [one], tempo: tempo, stretch: .voice).styled(style)
            c.fadeOut = 0.02
            return c
        }
        // Going on where the last part ends: a breath of the old one under the new one isn't a second voice, so it stops there.
        for p in placed where p.use.muted != true && p.use.section != open && arrangement.filter({ $0.section == p.use.section }).count == 1
        {
            guard let i = sectionIndex(p.use.section), var q = sections[i].parts[t.id] else { continue }
            var cut = false
            for k in q.clips.indices {
                let a = p.origin + q.clips[k].start
                let b = a + q.clips[k].length
                if a < start - bar / 2, b > start + 0.02, b - start <= bar, start + beats > b {
                    q.clips[k].trimEnd(to: start - a)
                    q.clips[k].fadeOut = 0.04
                    cut = true
                }
            }
            if cut { sections[i].parts[t.id] = q }
        }
        /// The pattern begins earlier. Everything in it stays where it is in the song.
        func grow(_ i: Int, _ u: Int, _ bars: Double, to at: Double) {
            for k in Array(sections[i].parts.keys) {
                var q = sections[i].parts[k]!
                for n in q.clips.indices { q.clips[n].start += bars }
                for a in q.automation.indices { for x in q.automation[a].points.indices { q.automation[a].points[x].beat += bars } }
                sections[i].parts[k] = q
            }
            sections[i].bars += Int((bars / bar).rounded())
            if let s = arrangement[u].span { arrangement[u].span = s + bars + (arrangement[u].skip ?? 0) }
            arrangement[u].at = at
            arrangement[u].skip = nil
            let end = at + (arrangement[u].span ?? length(of: sections[i]))
            let row = arrangement[u].row ?? 0
            let id = arrangement[u].id
            if placed.contains(where: { $0.use.id != id && ($0.use.row ?? 0) == row && $0.start < end - 0.01 && $0.end > at + 0.01 }) {
                arrangement[u].row = freeRow(at, end)
            }
        }
        /// What was sung begins in the part cut off at the front, so that much of it comes back.
        func uncover(_ u: Int, _ p: Placed) {
            guard p.skip > 0, start < p.start - 1e-6, start >= p.origin - 1e-6 else { return }
            let at = max(p.origin, (start / bar + 1e-6).rounded(.down) * bar)
            let k = at - p.origin
            arrangement[u].at = at
            arrangement[u].skip = k < 1e-6 ? nil : k
            if let s = arrangement[u].span { arrangement[u].span = s + p.start - at }
        }
        func sung(_ i: Int) -> Bool { forVoices(sections[i], on: t.id) }
        // The open pattern isn't in the playlist yet: it goes where it was sung.
        if let open, let i = sectionIndex(open), sung(i), !arrangement.contains(where: { $0.section == open }) {
            let at = (start / bar + 1e-6).rounded(.down) * bar
            arrangement.append(SectionUse(section: open, at: at, row: freeRow(at, at + max(length(of: sections[i]), beats))))
        }
        func plain(_ u: SectionUse) -> Bool {
            u.muted != true && u.variation.parts[t.id] == nil
                && (u.section == open || arrangement.filter { $0.section == u.section }.count == 1)
        }
        func rank(_ u: SectionUse) -> Int { u.id == block ? 0 : u.section == open ? 1 : 2 }
        let order = placed.enumerated().sorted { (rank($0.element.use), $0.offset) < (rank($1.element.use), $1.offset) }.map(\.element)
        // The open pattern comes first in everything: its own takes, then its empty room.
        for wave in [0, 1] {
            let order = order.filter { (rank($0.use) < 2) == (wave == 0) }
            for p in order where plain(p.use) {
                guard let i = sectionIndex(p.use.section), let u = arrangement.firstIndex(where: { $0.id == p.use.id }),
                    var part = sections[i].parts[t.id],
                    let k = part.clips.firstIndex(where: { c in
                        abs(c.tempo - tempo) < 1e-6
                            && (rank(p.use) < 2 && sung(i)
                                || start < p.origin + c.start + c.length + bar && start + beats > p.origin + c.start - bar)
                    })
                else { continue }
                var c = part.clips[k]
                var from = p.origin
                // Started earlier than last time: the pattern grows to the front, in whole bars.
                if start < from + c.start - 1e-6 {
                    let only = sung(i)
                    let more = from + c.start - start
                    let room = c.start
                    let bars = more > room ? ((more - room) / bar - 1e-6).rounded(.up) * bar : 0
                    if bars > 0 {
                        guard only, from - bars > -1e-6 else { continue }
                        from -= bars
                        grow(i, u, bars, to: from)
                        part = sections[i].parts[t.id]!
                        c.start += bars
                    }
                    c.start -= more
                    c.length += more
                    for q in c.takes.indices { c.takes[q].offset -= more * spb }
                    c.comp = c.comp.enumerated().map {
                        CompSpan(start: $0.offset == 0 ? 0 : $0.element.start + more, take: $0.element.take)
                    }
                    c.shiftEdits(by: more * spb)
                    c.harmonies?.shift(more)
                }
                uncover(u, p)
                let at = start - from - c.start
                let had = c.length
                c.length = max(had, at + beats)
                var new = Take(name: "Take \(c.nextTake)", file: file.id, offset: offset - at * spb)
                new.gain = gain
                new.sung = one.sung
                c.takes.append(new)
                if choose { c.choose(take: new.id, from: at, to: at + beats) }
                part.clips[k] = c
                sections[i].parts[t.id] = part
                let need = Int(((c.start + c.length) / bar - 0.02).rounded(.up))
                if need > sections[i].bars { setBars(need, section: sections[i].id) }
                if let s = arrangement[u].span, s < length(of: sections[i]) - (arrangement[u].skip ?? 0) { arrangement[u].span = nil }
                return Kept(use: p.use.id, section: sections[i].id, clip: c.id, take: c.takes.count)
            }
            for p in order where plain(p.use) && (rank(p.use) < 2 || start < p.end && start + beats > p.start) {
                guard let i = sectionIndex(p.use.section), sung(i), let u = arrangement.firstIndex(where: { $0.id == p.use.id }) else {
                    continue
                }
                let more = start < p.origin - 1e-6 ? ((p.origin - start) / bar - 1e-6).rounded(.up) * bar : 0
                guard p.origin - more > -1e-6 else { continue }
                if more > 0 { grow(i, u, more, to: p.origin - more) } else { uncover(u, p) }
                let c = clip(start - p.origin + more)
                var q = sections[i].parts[t.id] ?? Part()
                q.clips.append(c)
                sections[i].parts[t.id] = q
                setBars(max(sections[i].bars, Int(((c.start + beats) / bar - 0.02).rounded(.up))), section: sections[i].id)
                arrangement[u].span = nil
                return Kept(use: p.use.id, section: sections[i].id, clip: c.id, take: 1)
            }
        }
        let used = Set(sections.map { $0.name.lowercased() })
        var name = t.name
        var n = 2
        while used.contains(name.lowercased()) {
            name = "\(t.name) \(n)"
            n += 1
        }
        // Patterns sit on bars, so a take begun in the middle of one keeps its place inside.
        let first = (start / bar + 1e-6).rounded(.down) * bar
        let c = clip(start - first)
        var x = Section(name: name, bars: max(1, Int(((c.start + beats) / bar - 0.02).rounded(.up))), color: t.color)
        x.parts[t.id] = Part(clips: [c])
        let u = SectionUse(section: x.id, at: first, row: freeRow(first, first + Double(x.bars) * bar))
        sections.append(x)
        arrangement.append(u)
        return Kept(use: u.id, section: x.id, clip: c.id, take: 1)
    }
}

extension AudioClip {
    /// A recording taken into another as takes of it, heard where it was. Both starts count from the same place.
    static func joined(_ own: AudioClip, into c: AudioClip) -> AudioClip {
        var c = c
        var own = own
        c.claimEdits()
        own.claimEdits()
        let spb = 60 / c.tempo
        // Sung before the other one began: that one now starts earlier, with everything in it left where it is.
        if own.start < c.start {
            let more = c.start - own.start
            c.start -= more
            c.length += more
            for q in c.takes.indices { c.takes[q].offset -= more * spb }
            c.comp = c.comp.enumerated().map { CompSpan(start: $0.offset == 0 ? 0 : $0.element.start + more, take: $0.element.take) }
            c.shiftEdits(by: more * spb)
            c.harmonies?.shift(more)
        }
        let at = own.start - c.start
        c.length = max(c.length, at + own.length)
        var ids: [ID: ID] = [:]
        for var take in own.takes {
            let old = take.id
            if c.takes.contains(where: { $0.id == take.id }) { take.id = newID() }
            ids[old] = take.id
            if c.takes.contains(where: { $0.name == take.name }) { take.name = "Take \(c.nextTake)" }
            take.offset -= at * spb
            let gain = (take.gain ?? 0) + own.gain - c.gain
            take.gain = abs(gain) < 1e-9 ? nil : gain
            c.takes.append(take)
        }
        // Moving it changes nothing you hear: where something already sounds on that channel, they go on playing together.
        func sounds(_ r: AudioClip.Region) -> (Double, Double) {
            let q = c.reach(of: r.take)
            return (max(r.start, q.lowerBound), min(r.end, q.upperBound))
        }
        let there = c.heard.filter { r in !ids.values.contains(r.take.id) }.map(sounds).filter { $0.1 - $0.0 > 0.05 }
        for old in own.takes {
            guard let id = ids[old.id], let n = c.takes.firstIndex(where: { $0.id == id }) else { continue }
            let r = own.heard.filter { $0.take.id == old.id }
            guard let a = r.map(\.start).min(), let b = r.map(\.end).max() else { continue }
            if there.contains(where: { q in r.contains { $0.start + at < q.1 - 0.05 && $0.end + at > q.0 + 0.05 } }) {
                c.takes[n].hear = true
                c.takes[n].sung = Take.Stretch(old.offset + a * spb, old.offset + b * spb)
            } else {
                c.takes[n].hear = nil
                for q in r { c.choose(take: id, from: at + q.start, to: at + q.end) }
            }
        }
        // Notes pinned by hand come along with their takes.
        c.addEdits(from: own, at: at * spb) { .some($0.flatMap { ids[$0] }) }
        c.sortTakes()
        return c
    }
}

/// How the recordings were set up that somebody took out, and where they lay. What's sung there again gets the same setup,
/// also when the rest of the voice is set up another way. Kept while a song is open.
public struct SungBefore: Sendable {
    private var places: [(track: ID, from: Double, to: Double, style: TakeStyle)] = []
    public init() {}
    /// Every region of a voice, by its place in the arrangement.
    private static func voices(_ s: Song) -> [ID: (track: ID, style: TakeStyle)] {
        var o: [ID: (track: ID, style: TakeStyle)] = [:]
        for x in s.sections {
            for (t, p) in x.parts { if let c = p.clips.first(where: { $0.stretch == .voice }) { o[x.id] = (t, TakeStyle(c)) } }
        }
        guard !o.isEmpty else { return [:] }
        return s.arrangement.reduce(into: [:]) { r, u in if let v = o[u.section] { r[u.id] = v } }
    }
    /// Called with every change. Whoever sets the voice up differently means what comes next as well, so then the old setups are forgotten.
    public mutating func follow(from old: Song, to new: Song) {
        guard old.isTracked else { return }
        let was = Self.voices(old)
        guard !was.isEmpty || !places.isEmpty else { return }
        let now = Self.voices(new)
        var anew = Set(was.compactMap { id, v in now[id].map { $0.style != v.style } == true ? v.track : nil })
        for t in old.tracks where t.kind == .audio { if new.track(t.id)?.takes != t.takes { anew.insert(t.id) } }
        places.removeAll { anew.contains($0.track) }
        let gone = was.filter { now[$0.key] == nil && !anew.contains($0.value.track) }
        guard !gone.isEmpty else { return }
        for p in old.placed { if let v = gone[p.use.id] { places.append((v.track, p.start, p.end, v.style)) } }
        if places.count > 200 { places.removeFirst(places.count - 200) }
    }
    /// The setup of what was sung there before. Of two that fit equally well, the newer one.
    public func style(on t: ID, from a: Double, to b: Double) -> TakeStyle? {
        var best = 0.05
        var found: TakeStyle?
        for p in places where p.track == t {
            let shared = min(p.to, b) - max(p.from, a)
            if shared >= best - 1e-6 { (best, found) = (shared, p.style) }
        }
        return found
    }
}
