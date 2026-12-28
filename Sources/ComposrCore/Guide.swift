import Foundation

// A guide melody: notes that carry the syllables of the lyrics, on a track of their own, to sing along to. You hear it while you play and record.
// It's never part of the song itself: exports, stems and everything that measures the mix leave it out.

extension Lyrics {
    /// Consonants that begin a syllable together.
    private static let together: Set<String> = [
        "ch", "sh", "th", "ph", "ck", "wh", "qu", "sch", "bl", "br", "cl", "cr", "dr", "fl", "fr", "gl", "gr", "kl", "kr", "pl", "pr", "tr", "zw", "schr", "schl",
        "schw", "schm", "schn", "str", "spr", "spl", "thr", "chr",
    ]
    /// A word cut into its syllables, as many as are counted beside the line. "walking" is "walk" and "ing"; every letter stays where it is.
    static func cut(word w: Substring) -> [String] {
        let n = syllables(inWord: w)
        let all = Array(w)
        guard n > 1 else { return n == 1 ? [String(w)] : [] }
        let at = all.indices.filter { all[$0].isLetter }
        let c = at.map { Character(all[$0].lowercased().first.map(String.init) ?? " ") }
        // Where each run of vowels begins and ends. A silent ending has none of its own.
        var runs: [(from: Int, to: Int)] = []
        for i in c.indices where sounds(c, i) {
            if let l = runs.last, l.to == i - 1 { runs[runs.count - 1].to = i } else { runs.append((i, i)) }
        }
        guard runs.count >= n else { return [String(w)] }
        var cuts: [Int] = []
        for k in 1..<n {
            let a = runs[k - 1].to + 1
            let b = runs[k].from
            // One consonant goes with what follows, and so do those that belong together. Of others, the last does.
            var from = max(a, b - 1)
            // English endings keep off the word: "walk-ing", but "run-ning". "ling" is mostly one of its own: "Früh-ling".
            if k == n - 1, b > a, c[b...] == ["i", "n", "g"], c[b - 1] != "l", b - a < 2 || c[b - 1] != c[b - 2] {
                cuts.append(at[b])
                continue
            }
            for l in [4, 3, 2] where b - l >= a && together.contains(String(c[(b - l)..<b])) {
                from = b - l
                break
            }
            cuts.append(at[from])
        }
        var out: [String] = []
        var last = 0
        for x in cuts + [all.count] {
            out.append(String(all[last..<x]))
            last = x
        }
        return out
    }
    /// What a line has for each note that sings it: "walk-", "ing", "home". A hyphen says that the word goes on.
    public static func split(_ line: String) -> [String] {
        let l = words(line)
        guard !isHeading(l) else { return [] }
        var out: [String] = []
        for w in l.split(whereSeparator: \.isWhitespace) {
            let parts = w.split(omittingEmptySubsequences: true) { "-–/".contains($0) }
            var mine: [String] = []
            for p in parts {
                let s = cut(word: p)
                // A sign by itself isn't sung. It stays with the word before it.
                if s.isEmpty { if mine.isEmpty { continue } else { mine[mine.count - 1] += p } } else { mine += s }
            }
            out += mine.enumerated().map { $0.offset + 1 < mine.count ? $0.element + "-" : $0.element }
        }
        return out
    }
    /// What somebody typed for some notes: a space or a hyphen goes on to the next one, and _ holds the syllable before it.
    public static func typed(_ t: String) -> [String?] {
        t.split(whereSeparator: \.isWhitespace).flatMap { w -> [String?] in
            if w.allSatisfy({ $0 == "_" }) { return w.map { _ in nil } }
            var out: [String?] = []
            var now = ""
            for c in w {
                now.append(c)
                if c == "-" {
                    if now == "-", let l = out.indices.last { out[l]? += "-" } else { out.append(now) }
                    now = ""
                }
            }
            if !now.isEmpty { out.append(now) }
            return out.filter { $0 != "-" }
        }
    }
    /// Syllables as they'd be typed again.
    public static func typed(_ s: [String?]) -> String {
        s.reduce(into: "") { o, x in
            guard let x else {
                o += o.isEmpty || o.hasSuffix(" ") ? "_" : " _"
                return
            }
            o += (o.isEmpty || o.hasSuffix("-") ? "" : " ") + x
        }
    }
    /// Several syllables as one: "walk-" and "ing" are "walking".
    public static func joined(_ s: [String]) -> String? {
        let t = s.reduce(into: "") { o, x in
            if o.hasSuffix("-") { o.removeLast() } else if !o.isEmpty { o += " " }
            o += x
        }
        return t.isEmpty ? nil : t
    }
    /// Which letters of a line each syllable is, so the one that's being sung can light up. Nil where it isn't in the line.
    public static func places(of s: [String?], in line: String) -> [Range<String.Index>?] {
        var from = line.startIndex
        return s.map { x in
            guard let x, case let t = x.hasSuffix("-") ? String(x.dropLast()) : x, !t.isEmpty,
                let r = line.range(of: t, options: [.caseInsensitive, .diacriticInsensitive], range: from..<line.endIndex)
            else { return nil }
            from = r.upperBound
            return r
        }
    }
    /// Lines that are sung: with words in them, and no headings.
    public static func isSung(_ l: String) -> Bool { !isHeading(l) && !words(l).trimmingCharacters(in: .whitespaces).isEmpty }
}

extension Song {
    /// The tracks somebody sings along to. More than one when there are several voices.
    public var guides: [Track] { tracks.contains { $0.guide == true } ? tracks.filter { $0.guide == true } : [] }
    /// The one that's meant when nobody says which: the first that's heard.
    public var guide: Track? { guides.first { !$0.mute } ?? guides.first }
    public func isGuide(_ t: ID) -> Bool { track(t)?.guide == true }

    /// The song as others hear it, without anything that's only there to sing along to.
    public func withoutGuides() -> Song {
        let g = Set(guides.map(\.id))
        guard !g.isEmpty else { return self }
        var s = self
        s.tracks.removeAll { g.contains($0.id) }
        let gone = Set(sections.filter { $0.track.map(g.contains) == true }.map(\.id))
        s.sections.removeAll { gone.contains($0.id) }
        s.arrangement.removeAll { gone.contains($0.section) }
        for i in s.sections.indices { for t in g { s.sections[i].parts[t] = nil } }
        return s
    }
    /// A melody that's longer than a beat of a few bars: the beat goes on under it, as it does under a voice.
    public func carryingGuide() -> Song {
        let g = guides.filter { !$0.mute }
        guard isTracked, !g.isEmpty else { return self }
        let m = withoutGuides().totalBeats
        let all = totalBeats
        let round = barLines.up(m - 0.04)
        guard m > 0.1, all > round + 0.5, bar(round) <= 9.003 else { return self }
        var s = self
        s.repeatTime(
            0, round, tracks: everything.subtracting(guides.map(\.id)), times: Int((all / round - 0.02).rounded(.up)) - 1, moving: false,
            linked: true)
        return s
    }

    // MARK: Its notes

    /// The notes of a region as they're written, at their places in the song.
    public func written(in p: Placed) -> [GridNote] {
        guard p.natural > 0, let s = effective(p.use), let t = s.track, let part = s.parts[t], !part.muted else { return [] }
        let silent = Set(part.lanes.filter(\.muted).map(\.id))
        let l = NoteEdit.solid(part, in: SectionContext(song: self, section: s), rhythms: rhythms, feels: feels).filter { !silent.contains($0.lane) }
        let up = transposes(t) ? p.use.variation.transpose : 0
        return stride(from: p.origin, to: p.end - 0.001, by: p.natural).flatMap { k in
            l.compactMap { n in
                var n = n
                n.time += k
                guard n.time >= p.start - 0.001, n.time < p.end - 0.001 else { return nil }
                n.pitch += up
                n.length = min(n.length ?? 0.25, p.end - n.time)
                return n
            }
        }
    }
    /// The melody of a guide, one note after the other. Of notes struck together the highest is the one to sing.
    public func melody(on t: ID) -> [GridNote] {
        let all = regions(on: t).filter { $0.use.muted != true }.flatMap(written).filter { !$0.muted }.sorted { ($0.time, -$0.pitch) < ($1.time, -$1.pitch) }
        return all.reduce(into: []) { o, n in
            if let l = o.last, n.time - l.time < 0.03 {
                if l.lyric == nil { o[o.count - 1].lyric = n.lyric }
            } else {
                o.append(n)
            }
        }
    }
    /// The notes that sing each line, by the places the lines have.
    public func melody(byLine m: [GridNote]) -> [Int: [GridNote]] {
        let c = Lyrics.cues(lyrics ?? "", barLines).sorted { $0.beat < $1.beat }
        var o: [Int: [GridNote]] = [:]
        // A place is written roughly, so a line begins with the note nearest to it. The one before that still belongs to the line before.
        let from = c.map { q in
            m.filter { abs($0.time - q.beat) <= 0.26 }.min { abs($0.time - q.beat) < abs($1.time - q.beat) }.map { $0.time - 0.001 } ?? q.beat - 0.26
        }
        for (i, q) in c.enumerated() {
            let to = i + 1 < c.count ? from[i + 1] : .infinity
            let mine = m.filter { $0.time >= from[i] && $0.time < to }
            // A line that comes back has its place only once. Notes long after it belong to nobody.
            var n: [GridNote] = []
            for x in mine {
                if let l = n.last, x.time - l.time - (l.length ?? 0) > barLength(at: x.time) * 2 { break }
                n.append(x)
            }
            if !n.isEmpty { o[q.line] = n }
        }
        return o
    }

    /// As much of a melody as stands in one row, to be read like a line of text.
    public struct Phrase: Equatable, Sendable {
        public var notes: [GridNote]
        /// How wide a beat is.
        public var beat = 0.0
        /// Where the word of each note begins. Mostly under its note; after a long word on a short note a little later, so they never touch.
        public var words: [Double] = []
        public var start: Double { notes.first?.time ?? 0 }
        public var end: Double { notes.map { $0.time + ($0.length ?? 0.25) }.max() ?? 0 }
    }
    /// A melody in rows of a width: whole lines of the lyrics, as many as can be read side by side. A line that's too long is cut where it pauses.
    /// `room` says how wide the word of a note is.
    public static func phrases(_ m: [GridNote], byLine: [Int: [GridNote]], width: Double, room: (GridNote) -> Double) -> [Phrase] {
        func made(_ n: [GridNote]) -> Phrase {
            var p = Phrase(notes: n)
            p.beat = min(130, width / max(0.25, p.end - p.start))
            var free = 0.0
            for x in n {
                let at = (x.time - p.start) * p.beat
                guard x.lyric != nil else {
                    p.words.append(at)
                    continue
                }
                p.words.append(max(free, at + min(0, ((x.length ?? 0.25) * p.beat - room(x)) / 2)))
                free = p.words.last! + room(x)
            }
            return p
        }
        func fits(_ p: Phrase) -> Bool {
            zip(p.notes, p.words).allSatisfy { n, w in n.lyric == nil || w + room(n) <= width + 4 && w - (n.time - p.start) * p.beat <= 14 }
        }
        func cut(_ n: [GridNote]) -> [[GridNote]] {
            guard n.count >= 6, !fits(made(n)) else { return [n] }
            // The longest pause near the middle, and never inside a word.
            let at = (2...(n.count - 2)).max { a, b in worth(n, a) < worth(n, b) }!
            return cut(Array(n[..<at])) + cut(Array(n[at...]))
        }
        func worth(_ n: [GridNote], _ i: Int) -> Double {
            let pause = n[i].time - n[i - 1].time - (n[i - 1].length ?? 0.25)
            let off = abs((n[i].time + n[i - 1].time) / 2 - (n[0].time + n[n.count - 1].time) / 2) / max(0.01, n[n.count - 1].time - n[0].time)
            return pause - off * 2 - (n[i - 1].lyric?.hasSuffix("-") == true || n[i].lyric == nil ? 4 : 0)
        }
        // Which line each note sings; notes without one belong together until they pause.
        var line: [Double: Int] = [:]
        for (l, n) in byLine { for x in n { line[x.time] = l } }
        var lines: [(line: Int?, notes: [GridNote])] = []
        for x in m.sorted(by: { ($0.time, $0.pitch) < ($1.time, $1.pitch) }) {
            let l = line[x.time]
            if let o = lines.last, let z = o.notes.last, o.line == l, l != nil || x.time - z.time - (z.length ?? 0.25) < 1 {
                lines[lines.count - 1].notes.append(x)
            } else {
                lines.append((l, [x]))
            }
        }
        var o: [(line: Int?, phrase: Phrase)] = []
        for (l, n) in lines {
            for p in cut(n).map(made) {
                if let had = o.last, p.start - had.phrase.end <= 2, p.end - had.phrase.start <= 8.01, had.line == l || l.map({ $0 - 1 == had.line }) ?? false,
                    case let both = made(had.phrase.notes + p.notes), fits(both)
                {
                    o[o.count - 1] = (l, both)
                } else {
                    o.append((l, p))
                }
            }
        }
        return o.map(\.phrase)
    }

    /// Puts notes between two beats of a track, over what was there. A region that's too short grows, and where there's none a new one begins on a bar line.
    public mutating func write(_ new: [GridNote], on t: ID, from a: Double, to b: Double) {
        guard isTracked, track(t)?.kind == .instrument else { return }
        let lo = barStart(a + 0.001)
        let hi = max(lo + barLength(at: lo), barLines.up(b - 0.02))
        let hit = regions(on: t).filter { $0.use.muted != true && $0.start < b - 0.001 && $0.end > a + 0.001 }
            // One that only shares the bar goes along, or the new region would cut it off.
            + (new.isEmpty ? [] : regions(on: t).filter { $0.use.muted != true && ($0.start >= b - 0.001 && $0.start < hi - 0.001 || $0.end <= a + 0.001 && $0.end > lo + 0.001) })
        guard !new.isEmpty || !hit.isEmpty else { return }
        let keep = hit.flatMap(written).filter { $0.time < a - 0.001 || $0.time >= b - 0.001 }
        let all = (keep + new).sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
        guard !all.isEmpty else { return delete(regions: hit.map(\.use.id)) }
        let from = hit.map(\.start).min().map { new.isEmpty ? $0 : min($0, lo) } ?? lo
        let to = hit.map(\.end).max().map { new.isEmpty ? $0 : max($0, hi) } ?? hi
        var u = hit.first?.use.id ?? ""
        let same = hit.count == 1 && abs(hit[0].start - from) < 1e-6 && abs(hit[0].end - to) < 1e-6 && hit[0].skip < 1e-6 && hit[0].use.variation.parts.isEmpty
            && hit[0].use.variation.transpose == 0 && abs(hit[0].length - hit[0].natural) < 1e-6
        if same {
            unlink(u)
        } else {
            let was = hit.first.flatMap { section($0.use.section)?.name }
            delete(regions: hit.map(\.use.id))
            guard let n = newRegion(on: t, at: from, length: to - from, name: was) else { return }
            u = n
        }
        guard let p = region(u), let k = sectionIndex(p.use.section), let cx = regionContext(u) else { return }
        var part = sections[k].parts[t] ?? Part(feel: "straight")
        let lane = part.lanes.first ?? Lane(name: track(t)?.name ?? "Line", rhythm: "", follow: .off)
        let (l, r) = NoteEdit.write(
            all.map {
                var n = $0
                n.lane = lane.id
                n.time = max(0, n.time - from)
                n.length = min(n.length ?? 0.25, cx.length - n.time)
                return n
            }, to: lane, in: cx, grid: 0.25)
        rhythms.append(r)
        part.lanes = [l]
        sections[k].parts[t] = part
    }
    /// A track for a guide melody, beside the voices. It plays along until it's muted.
    @discardableResult public mutating func addGuide(named n: String? = nil) -> ID {
        var t = Track(
            name: n ?? "Guide Melody", kind: .instrument, color: tracks.count % 10, sound: Sound(preset: Song.guideSound), volume: -6)
        let used = Set(tracks.map { $0.name.lowercased() })
        let base = t.name
        var k = 2
        while used.contains(t.name.lowercased()) {
            t.name = "\(base) \(k)"
            k += 1
        }
        t.guide = true
        // Right above the first voice, where the words are looked for.
        let end = tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? tracks.count
        tracks.insert(t, at: tracks.firstIndex(where: isVoice) ?? end)
        return t.id
    }
    /// Struck clearly and heard down to where a deep voice sings.
    public static let guideSound = "Electric Piano"

    /// Gives lines of the lyrics their melody and their place in the song. What these lines had before goes, wherever it was.
    public mutating func setMelody(_ new: [Int: [GridNote]], on t: ID) {
        let had = melody(byLine: melody(on: t))
        for l in new.keys {
            if let o = had[l], let a = o.first?.time, let z = o.last { write([], on: t, from: a, to: z.time + (z.length ?? 0.25)) }
        }
        var at: [Int: Double?] = [:]
        for (l, n) in new.sorted(by: { ($0.value.first?.time ?? 0) < ($1.value.first?.time ?? 0) }) {
            at[l] = .some(n.first?.time)
            guard let a = n.first?.time, let z = n.last else { continue }
            write(n, on: t, from: a, to: z.time + (z.length ?? 0.25))
        }
        lyrics = Lyrics.setting(at, in: lyrics ?? "", barLines)
        nameByWords(on: t)
    }
    /// A region is called like the words it begins with, so the tracks can be read. One with a name of its own keeps it.
    private mutating func nameByWords(on t: ID) {
        for p in regions(on: t) {
            guard let k = sectionIndex(p.use.section), sections[k].name == track(t)?.name else { continue }
            if let n = Lyrics.joined(written(in: p).compactMap(\.lyric)) {
                sections[k].name = n.split(separator: " ").prefix(4).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "-,.;:"))
            }
        }
    }

    /// What came of putting words on notes.
    public struct Worded: Equatable, Sendable {
        /// The lines that have notes now, syllables of the last one that found none, and notes that were left over.
        public var lines: [Int], left: [String], spare: Int
        public init(lines: [Int] = [], left: [String] = [], spare: Int = 0) {
            self.lines = lines
            self.left = left
            self.spare = spare
        }
    }
    /// The first line that no note before a beat sings yet.
    public func nextLine(on t: ID, before b: Double) -> Int? {
        let l = (lyrics ?? "").components(separatedBy: "\n")
        let sung = melody(byLine: melody(on: t).filter { $0.lyric != nil }).filter { ($0.value.first?.time ?? 0) < b - 0.01 }.keys.max() ?? -1
        return l.indices.first { $0 > sung && Lyrics.isSung(l[$0]) }
    }
    /// Lays the words from a line on over the notes of some regions, a syllable for each note, and gives the lines their places. What doesn't fit is told.
    @discardableResult public mutating func putWords(on t: ID, in regions: [ID], from line: Int) -> Worded {
        let text = (lyrics ?? "").components(separatedBy: "\n")
        var todo = text.indices.filter { $0 >= line && Lyrics.isSung(text[$0]) }.map { (line: $0, words: Lyrics.split(text[$0])) }.filter { !$0.words.isEmpty }
        var o = Worded()
        var at: [Int: Double?] = [:]
        var k = 0
        for p in placed.filter({ regions.contains($0.use.id) && track(of: $0.use) == t }).sorted(by: { $0.start < $1.start }) {
            var n = written(in: p).sorted { ($0.time, -$0.pitch) < ($1.time, -$1.pitch) }
            var last = -1.0
            for i in n.indices {
                n[i].lyric = nil
                guard !n[i].muted, n[i].time - last >= 0.03 else { continue }  // of a chord only its highest note is sung
                last = n[i].time
                guard let l = todo.first else {
                    o.spare += 1
                    continue
                }
                if k == 0 {
                    at[l.line] = .some(n[i].time)
                    o.lines.append(l.line)
                }
                n[i].lyric = l.words[k]
                k += 1
                if k == l.words.count {
                    todo.removeFirst()
                    k = 0
                }
            }
            write(n, on: t, from: p.start, to: p.end)
        }
        if k > 0, let l = todo.first { o.left = Array(l.words[k...]) }
        if !at.isEmpty { lyrics = Lyrics.setting(at, in: lyrics ?? "", barLines) }
        nameByWords(on: t)
        return o
    }
}
