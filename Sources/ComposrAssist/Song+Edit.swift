import ComposrCore
import ComposrEngine
import Foundation

/// Where an edit lands: a section everywhere it plays, or just one of its appearances.
public struct Place: Hashable, Sendable {
    public var section: ID, use: ID?
    public init(_ s: ID, use: ID? = nil) {
        section = s
        self.use = use
    }
}

/// What the musician has in front of them. Names left out of a request fall back to this.
public struct Focus: Sendable {
    public var track: ID?, section: ID?, use: ID?, onlyHere = false, picked: [GridNote] = []
    public var playing = false, looping = true, beat = 0.0
    /// Bars chosen across the tracks, and regions chosen there.
    public var range: ClosedRange<Double>?, rangeTracks: Set<ID> = [], regions: Set<ID> = []
    public init(track: ID? = nil, section: ID? = nil, use: ID? = nil) {
        self.track = track
        self.section = section
        self.use = use
    }
}

extension Song {
    public func part(_ t: ID, _ p: Place) -> Part? { seen(p)?.parts[t] }
    /// The section as it plays there.
    public func seen(_ p: Place) -> Section? {
        if let u = p.use, let x = arrangement.first(where: { $0.id == u }) { return effective(x) }
        return section(p.section)
    }
    public func context(_ p: Place) -> SectionContext? {
        seen(p).map { x in
            var c = SectionContext(song: self, section: x)
            if isTracked, c.chords.isEmpty, let u = p.use ?? arrangement.first(where: { $0.section == p.section })?.id,
                let r = regionContext(u)
            {
                c.chords = r.chords
            }
            return c
        }
    }
    public mutating func editPart(_ t: ID, _ at: Place, _ f: (inout Part, inout Song) throws -> Void) rethrows {
        guard let si = sectionIndex(at.section) else { return }
        if let u = at.use, let ui = arrangement.firstIndex(where: { $0.id == u }) {
            let base = sections[si].parts[t]
            var p = effective(arrangement[ui])?.parts[t] ?? Part(feel: groove(of: sections[si]))
            var s = self
            try f(&p, &s)
            s.arrangement[ui].variation.setPart(t, base: base, edited: p)
            self = s
        } else {
            var p = sections[si].parts[t] ?? Part(feel: groove(of: sections[si]))
            var s = self
            try f(&p, &s)
            s.sections[si].parts[t] = p.isEmpty ? nil : p
            self = s
        }
    }
    public var parts: [Track] { tracks.filter { $0.kind != .bus && $0.kind != .master } }
    /// Where new tracks go: after the others, before buses and the master.
    var insertion: Int { tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? tracks.count }

    // MARK: Finding things by name

    public func find(track q: String?, _ f: Focus, any: Bool = false) throws -> Track {
        let all = any ? tracks : parts
        guard let q, !q.isEmpty else {
            if let t = f.track.flatMap({ track($0) }), any || t.kind != .bus && t.kind != .master { return t }
            throw AssistError("Say which track. Tracks: \(names(all)).")
        }
        if let t = all.first(where: { $0.id == q }) { return t }
        let hit = match(q, all) { $0.name }
        if hit.count == 1 { return hit[0] }
        if hit.count > 1 {
            throw AssistError(
                "\"\(q)\" could be several tracks: \(hit.map { "\($0.name) (id \($0.id))" }.joined(separator: ", ")). Use the id.")
        }
        throw AssistError("There's no track called \"\(q)\". Tracks: \(names(all)).")
    }
    private func names(_ t: [Track]) -> String { t.isEmpty ? "none yet" : t.map(\.name).joined(separator: ", ") }
    /// "Verse" is every Verse. "Verse@2" is only the second time it plays.
    public func find(section q: String?, _ f: Focus) throws -> Place {
        guard let q, !q.isEmpty else {
            if let s = f.section, section(s) != nil { return Place(s, use: f.onlyHere ? f.use : nil) }
            if let s = sections.first { return Place(s.id) }
            throw AssistError("This song has no patterns.")
        }
        let bits = q.split(separator: "@", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let name = bits.first ?? q
        let played = arrangement.map { ($0, effective($0)?.name ?? "") }
        if bits.count == 2 {
            guard let n = Int(bits[1]), n >= 1 else { throw AssistError("After @ comes a number.") }
            let hits = match(name, played) { $0.1 }
            guard hits.indices.contains(n - 1) else {
                throw AssistError("\(name) plays \(hits.count) time\(hits.count == 1 ? "" : "s"), so there's no \"\(q)\".")
            }
            return Place(hits[n - 1].0.section, use: hits[n - 1].0.id)
        }
        if let s = section(name) { return Place(s.id) }
        let hit = match(name, sections) { $0.name }
        if let exact = hit.first(where: { $0.name.lowercased() == name.lowercased() }) ?? (hit.count == 1 ? hit[0] : nil) {
            return Place(exact.id)
        }
        // A block can have a name of its own, like an Intro made from the Verse.
        let own = match(name, played) { $0.1 }
        if own.count == 1 { return Place(own[0].0.section, use: own[0].0.id) }
        throw AssistError(
            "\(hit.count + own.count > 1 ? "\"\(q)\" could be several patterns" : "There's no pattern called \"\(q)\""). Patterns: \(sections.map(\.name).joined(separator: ", "))."
        )
    }
    public func title(_ p: Place) -> String {
        let n = seen(p)?.name ?? "?"
        if isTracked, let r = placed.first(where: { $0.use.section == p.section && (p.use == nil || $0.use.id == p.use) }) {
            return "bars \(Changes.span(r, self))"
        }
        guard let u = p.use else { return n }
        let same = arrangement.filter { effective($0)?.name == n }
        return same.count > 1
            ? "\(n)@\((same.firstIndex { $0.id == u } ?? 0) + 1)"
            : arrangement.filter { $0.section == p.section }.count > 1 ? "\(n) (only here)" : n
    }
}

/// Sets every fader from how loud each part really is, and hears what key it's all in.
public enum Balancer {
    public static func key(_ s: Song) -> Key? {
        Listen.key(
            s.sections.flatMap { x in
                s.parts.filter { $0.kind == .instrument }.flatMap { t in
                    x.parts[t.id].map {
                        NoteEdit.solid($0, in: SectionContext(song: s, section: x), rhythms: s.rhythms, feels: s.feels).map {
                            PlayedNote(pitch: $0.pitch, start: $0.time, length: $0.length ?? 0.5, velocity: $0.velocity)
                        }
                    } ?? []
                }
            })
    }
    enum Role { case drums, bass, chords, lead, pad, voice, other }
    static func role(_ t: Track, _ p: Part?, _ s: Song) -> Role {
        if t.kind == .drums { return .drums }
        if t.kind == .audio { return s.isVoice(t) ? .voice : .lead }  // a loop isn't a singer
        let c = Library.preset(t.sound?.preset ?? "").category
        if c == "Bass" { return .bass }
        if ["Pads", "Voices", "Textures", "Strings"].contains(c) { return .pad }
        guard let l = p?.lanes.first else { return .other }
        if case .written = l.source {} else { return .chords }
        return l.steps.filter { $0.notes.count > 2 }.count * 2 > l.steps.count ? .chords : .lead
    }
    static func target(_ t: Track, _ p: Part?, _ s: Song) -> Double {
        switch role(t, p, s) {
        case .drums: -17
        case .bass: -19.5
        case .voice: -18
        case .lead, .chords, .other, .pad: -21  // set against the drums in levels
        }
    }
    /// How far what carries the tune lies from the drums, in decibels. Measured in 68 released songs, where one number for all of them fits nobody:
    /// songs built on a guitar or a piano (Lil Peep, t-low, Juice WRLD, Edwin Rosen, Berq) have it between 4 under and 3 over, dancehall and Berlin rap with synths and samples 6 to 14 under.
    static func distance(_ star: Track?, like: Target?) -> Double {
        if let t = like?.tunes, let d = like?.drums { return min(2, max(-9, t - d)) }
        guard let star else { return -4.5 }
        if star.kind == .audio { return -3 }
        return ["Guitars", "Keys"].contains(Library.preset(star.sound?.preset ?? "").category) ? -2.5 : -6
    }
    /// New volumes in decibels. Renders the busiest section, so call it off the main thread.
    /// - Parameter like: a real song the beat is modelled on. Its distance between tune and drums is taken over.
    public static func levels(_ all: Song, store: AudioStore, like: Target? = nil) -> [ID: Double] {
        let song = all.withoutGuides()
        guard
            let sec = song.sections.max(by: { a, b in
                a.parts.values.filter { !$0.isEmpty && !$0.muted }.count < b.parts.values.filter { !$0.isEmpty && !$0.muted }.count
            })
        else { return [:] }
        var out: [ID: Double] = [:]
        var jobs: [(Track, Section)] = []
        // On tracks every region stands alone. The one where most is played says how loud a track is, not a bare beginning.
        let there = Set(song.arrangement.filter { $0.muted != true }.map(\.section))
        func played(_ s: Section, _ t: ID) -> Double {
            guard let p = s.parts[t], !p.muted else { return 0 }
            let hits = p.lanes.filter { !$0.muted }.reduce(0.0) { n, l in
                n + (l.source == .written && l.steps.isEmpty ? 0 : (song.rhythm(l.rhythm)?.hits ?? []).reduce(0) { $0 + $1.velocity })
            }
            let sung = p.clips.reduce(0) { $0 + $1.length }
            return (hits + sung) / max(1, song.length(of: s))
        }
        for t in song.parts where !t.mute {
            if song.isTracked {
                let l = song.sections.filter { there.contains($0.id) }.map { ($0, played($0, t.id)) }.filter { $0.1 > 0 }
                if let s = l.max(by: { $0.1 < $1.1 }) { jobs.append((t, s.0)) }
            } else if let s = sec.parts[t.id]?.isEmpty == false ? sec : song.sections.first(where: { $0.parts[t.id]?.isEmpty == false }) {
                jobs.append((t, s))
            }
        }
        let drumRows = Double(jobs.filter { $0.0.kind == .drums }.count)
        let got = parallel(jobs) { t, s -> Double in
            Exporter.measure(Exporter.render(song, store: store, scope: .section(s.id, use: nil), stem: t.id, tail: 0)).integrated
        }
        // One part is the star, and the others stand behind it. Every further part used to push the star down as well, until the guitar a song is built on lay 8 dB under the drums.
        func tuneful(_ t: Track, _ x: Section) -> Bool { [.lead, .chords, .pad, .other].contains(role(t, x.parts[t.id], song)) }
        var long: [ID: Double] = [:]
        for p in song.placed where p.use.muted != true {
            for (t, q) in song.section(p.use.section)?.parts ?? [:] where !q.isEmpty && !q.muted { long[t, default: 0] += p.length }
        }
        let tunes = zip(jobs, got).filter { q, m in m > -70 && tuneful(q.0, q.1) }.map(\.0)
        // What plays longest carries the song. Pads only when there's nothing else.
        let star = tunes.max { a, b in
            func weight(_ x: (Track, Section)) -> Double {
                (long[x.0.id] ?? 0) * (role(x.0, x.1.parts[x.0.id], song) == .pad ? 0.3 : 1)
            }
            return weight(a) < weight(b)
        }?.0
        // Two hands of one part, left and right, are one star.
        func twin(_ t: Track) -> Bool {
            guard let star, t.id != star.id, t.kind == star.kind, t.sound?.preset == star.sound?.preset, t.sound != nil else { return false }
            return t.pan * star.pan < 0
        }
        func behind(_ t: Track, _ x: Section) -> Double {
            t.id == star?.id || twin(t) ? 0 : role(t, x.parts[t.id], song) == .pad ? -7 : -4.5
        }
        let drums = -17.0
        let away = distance(star, like: like)
        // Together they make the distance, the star alone a little less.
        let sum = 10 * log10(max(1e-9, tunes.reduce(0) { $0 + pow(10, behind($1.0, $1.1) / 10) }))
        let lift = drums + away - (tunes.isEmpty ? 0 : min(2.5, sum))
        for ((t, s), m) in zip(jobs, got) where m > -70 {
            // Several drum tracks share one drummer's place in the mix.
            let want =
                tuneful(t, s) ? lift + behind(t, s) : target(t, s.parts[t.id], song) - (t.kind == .drums && drumRows > 1 ? 10 * log10(drumRows) : 0)
            out[t.id] = tidy(t.volume + want - m)
        }
        return singing(over: out, song, store)
    }
    private static func tidy(_ v: Double) -> Double { ((min(9, max(-40, v))) * 10).rounded() / 10 }
    /// Voices are set against the beat they're sung over, by the same measure `listen` judges them with. The one that sings most leads, and of two that sing equally long the louder one.
    /// Doubles and ad-libs that sing along with it keep the distance they were given: how far back they sit is a choice.
    private static func singing(over levels: [ID: Double], _ song: Song, _ store: AudioStore) -> [ID: Double] {
        var out = levels
        var beat = song
        for i in beat.tracks.indices { if let v = out[beat.tracks[i].id], !song.isVoice(beat.tracks[i]) { beat.tracks[i].volume = v } }
        func sung(_ t: Track) -> [ClosedRange<Double>] {
            song.placed.filter { $0.use.muted != true }.flatMap { p in
                (song.effective(p.use)?.parts[t.id]?.clips ?? []).flatMap { c in
                    c.heard.map { r in
                        let q = c.reach(of: r.take)
                        let a = p.origin + c.start + max(r.start, q.lowerBound)
                        let b = p.origin + c.start + min(r.end, q.upperBound)
                        return a...max(a, b)
                    }
                }
            }
        }
        func long(_ x: [ClosedRange<Double>]) -> Double { x.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
        let voices = song.parts.filter { !$0.mute && song.isVoice($0) }.map { ($0, sung($0)) }.filter { long($0.1) > 1 }.sorted { a, b in
            let x = (long(a.1) / 4).rounded()
            let y = (long(b.1) / 4).rounded()
            return x == y ? a.0.volume > b.0.volume : x > y
        }
        var led: [(Track, [ClosedRange<Double>])] = []
        var with: [(Track, Track)] = []
        for (t, mine) in voices {
            let along = led.first { _, theirs in
                mine.reduce(0) { n, r in
                    n + theirs.reduce(0) { $0 + max(0, min($1.upperBound, r.upperBound) - max($1.lowerBound, r.lowerBound)) }
                } > long(mine) * 0.5
            }
            if let (lead, _) = along { with.append((t, lead)) } else { led.append((t, mine)) }
        }
        guard !led.isEmpty else { return out }
        // The beat is the same under all of them, so it's played through once.
        let whole = Exporter.render(Exporter.backing(beat), store: store, tail: 0)
        let by = parallel(led) { t, _ in
            Exporter.placing(voice: t.id, from: 0, to: song.totalBeats, in: beat, store: store, against: whole)
        }
        for ((t, _), d) in zip(led, by) { if let d { out[t.id] = tidy(t.volume + d) } }
        for (t, lead) in with { if let v = out[lead.id] { out[t.id] = tidy(v + t.volume - lead.volume) } }
        return out
    }
}
/// Runs `f` for every item at once, keeping the order.
public func parallel<A, B>(_ x: [A], _ f: (A) -> B) -> [B] {
    var out = [B?](repeating: nil, count: x.count)
    out.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        nonisolated(unsafe) let g = f
        nonisolated(unsafe) let q = x
        DispatchQueue.concurrentPerform(iterations: q.count) { o[$0] = g(q[$0]) }
    }
    return out.map { $0! }
}
