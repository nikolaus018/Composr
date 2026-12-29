import ComposrAssist
import ComposrCore
import Foundation

/// What was heard, put on bars and steps and written the way Composr writes music.
/// A loop comes round many times in a song. All its rounds are laid on top of each other, so what was misheard once is outvoted.
public struct Score {
    let h: Heard, g: BeatGrid, bar: Double, steps: Int, per: Double, triplets: Bool
    public let bars: Int
    public private(set) var key: Key
    struct Cell { var drum: Heard.Drum, step: Int, v: Double, off: Double }
    /// `at` and `len` in beats from bar 1, on the grid.
    struct Tone { var at: Double, len: Double, pitch: Int, v: Double }
    let cells: [Cell], tones: [String: [Tone]]
    private(set) var turns: [(bar: Int, kind: String)]
    static let sounds = ["guitar", "piano", "other"]
    /// How the song was counted compared with what the beat tracker said.
    let count: Double

    /// `count` 2 counts twice as fast, 0.5 half as fast, nil picks what producers would write: rap at 65 is written at 130.
    public init(_ h: Heard, count c: Double? = nil) {
        let auto = h.grid.tempo < 80 ? 2.0 : h.grid.tempo > 185 ? 0.5 : 1
        count = c.map { $0 * auto } ?? auto
        let g = Score.settled(h.grid.counted(count), h)
        self.h = h
        self.g = g
        bar = Double(g.meter)
        bars = max(1, Int((g.beat(h.seconds) / Double(g.meter) - 0.15).rounded(.up)))
        // Straight sixteenths or triplets: whichever the hits lie closer to.
        func miss(_ n: Double) -> Double {
            let d = h.hits.map { x -> Double in
                let b = g.beat(x.t) * n
                return abs(b - b.rounded()) / n
            }
            return d.isEmpty ? 0 : d.reduce(0, +) / Double(d.count)
        }
        triplets = h.hits.count > 40 && miss(3) < miss(4) * 0.62
        per = triplets ? 1.0 / 3 : 0.25
        steps = Int((bar / per).rounded())
        let per = per
        cells = h.hits.compactMap { x in
            let b = g.beat(x.t) / per
            let s = b.rounded()
            return s < 0 ? nil : Cell(drum: x.drum, step: Int(s), v: x.v, off: (b - s) * per)
        }
        var all: [String: [Tone]] = [:]
        for (n, p) in h.parts where !p.tones.isEmpty {
            all[n] = p.tones.compactMap { x in
                let a = (g.beat(x.t) / per).rounded() * per
                let z = (g.beat(x.end) / per).rounded() * per
                return a < 0 ? nil : Tone(at: a, len: max(per, z - a), pitch: x.pitch, v: x.v)
            }
        }
        tones = all
        key = Score.key(h)
        var t: [(Int, String)] = []
        for x in h.turns {
            let b = max(0, Int((g.beat(x.t) / Double(g.meter)).rounded()))
            if t.last?.0 != b { t.append((b, x.kind)) }
        }
        turns = t.isEmpty ? [(0, "song")] : t
        // Drums or a bass coming in or dropping out start a new part, whatever the model thinks.
        let beat = Set(cells.filter { $0.drum == .kick || $0.drum == .snare }.map { $0.step / steps })
        let low = Set((tones["bass"] ?? []).flatMap { x in Int(x.at / bar)...Int((x.at + x.len - 0.01) / bar) })
        // Parts last four bars or a multiple of that. A turn one bar off is a turn heard a little early or late.
        if let first = (1..<max(2, bars)).first(where: { beat.contains($0) && !beat.contains($0 - 1) }) ?? (beat.contains(0) ? 0 : nil) {
            var t: [(bar: Int, kind: String)] = []
            for x in turns {
                let d = mod(x.bar - first, 4)
                let b = max(0, x.bar == 0 ? 0 : d == 1 ? x.bar - 1 : d == 3 ? x.bar + 1 : x.bar)
                if t.last?.bar != b { t.append((b, x.kind)) }
            }
            turns = t
        }
        for s in [beat, low] {
            for b in stride(from: 2, to: bars - 1, by: 1)
            where s.contains(b) == s.contains(b + 1) && s.contains(b - 1) == s.contains(b - 2) && s.contains(b) != s.contains(b - 1) {
                if let i = turns.firstIndex(where: { abs($0.bar - b) < 2 }) {
                    if turns[i].bar > 0 { turns[i].bar = b }
                } else {
                    let k = turns.last { $0.bar < b }!.kind
                    turns.append((b, k))
                    turns.sort { $0.bar < $1.bar }
                }
            }
        }
        // A major key and its minor share all their notes. The chord a loop starts on, or the bass rests on, says which it is.
        let r = heart
        let l = loop(in: r).length
        let rounds = stride(from: r.lowerBound, to: max(r.lowerBound + 1, r.upperBound - l + 1), by: l).map { Double($0) * bar }
        let minor = key.scale == .minor ? key.tonic : mod(key.tonic + 9, 12)
        if let c = chord(0, bar, rounds: rounds)?.0.root {
            if c == minor { key = Key(minor, .minor) } else if c == mod(minor + 3, 12) { key = Key(c, .major) }
        }
    }

    /// A steady kick is the beat. When nearly all of them sit a sixteenth beside it, the tracker followed something else, and everything else was read a sixteenth late too.
    static func settled(_ g: BeatGrid, _ h: Heard) -> BeatGrid {
        let k = h.hits.filter { $0.drum == .kick }.map { mod(Int((g.beat($0.t) * 4).rounded()), 4) }
        guard k.count >= 24 else { return g }
        let share = (0..<4).map { p in Double(k.filter { $0 == p }.count) / Double(k.count) }
        guard share[0] < 0.2 else { return g }
        return share[1] > 0.6 ? g.moved(0.25) : share[3] > 0.6 ? g.moved(-0.25) : g
    }
    /// Where the voice starts a new phrase, in beats: after it was quiet for most of a beat.
    var phrases: [Double] {
        var o: [Double] = []
        var end = -9.0
        for x in (tones["vocals"] ?? []).filter({ $0.v > 0.25 }).sorted(by: { $0.at < $1.at }) {
            if x.at - end >= 0.75 { o.append(x.at) }
            end = max(end, x.at + x.len)
        }
        return o
    }
    /// What a beat in this spirit can be measured against. Without the voice, because a beat has none.
    public var target: Target {
        let p = h.parts.filter { $0.key != "vocals" }
        func sum(_ x: [Double]) -> Double { 10 * log10(max(1e-12, x.reduce(0) { $0 + pow(10, $1 / 10) })) }
        let all = sum(p.values.map(\.loud))
        func share(_ n: [String]) -> Double? {
            let x = n.compactMap { p[$0]?.loud }
            return x.isEmpty ? nil : sum(x) - all
        }
        return Target(
            name: h.title, loud: h.loud, bands: (0..<5).map { i in sum(p.values.map { $0.bands[i] }) }, width: h.width,
            drums: share(["drums"]), bass: share(["bass"]), tunes: share(Score.sounds), tune: h.tune, tempo: tempo)
    }
    var meter: Int { g.meter }
    /// The loop's melodic parts together, at most four bars, for other sounds to play.
    var loopNotes: (notes: [GridNote], bars: Int) {
        let r = heart
        let l = min(4, loop(in: r).length)
        let at = Double(r.lowerBound) * bar
        // One round as it was played: laying rounds over each other leaves out what differs, and here only the sound matters.
        let end = at + Double(l) * bar
        let played: [Tone] = Score.sounds.flatMap { tones[$0] ?? [] }.filter { $0.at >= at && $0.at < end && $0.v > 0.3 }
        var n: [GridNote] = played.map { x in
            let v = min(1.0, 0.3 + x.v * 0.7)
            return GridNote(lane: "", time: x.at - at, pitch: x.pitch, velocity: v, length: min(x.len, end - x.at), exact: true)
        }
        n.sort { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
        var seen = Set<Int>()
        return (n.filter { seen.insert(Int(($0.time * 12).rounded()) * 200 + $0.pitch).inserted }, l)
    }

    // MARK: Harmony

    private static func weights(_ t: [Heard.Tone]) -> [Double] {
        var w = [Double](repeating: 0, count: 12)
        for x in t { w[mod(x.pitch, 12)] += min(1.5, x.end - x.t) * x.v }
        let s = w.reduce(0, +)
        return s > 0 ? w.map { $0 / s } : w
    }
    /// The scale that holds most of the notes, then of its major and minor the one whose home notes are played most.
    static func key(_ h: Heard) -> Key {
        let a = weights(sounds.flatMap { h.parts[$0]?.tones ?? [] })
        let b = weights(h.parts["bass"]?.tones ?? [])
        let w = (0..<12).map { a[$0] + b[$0] * 0.8 }
        guard w.contains(where: { $0 > 0 }) else { return Key(0, .minor) }
        let major = [0, 2, 4, 5, 7, 9, 11]
        let t = (0..<12).max { x, y in major.reduce(0) { $0 + w[($1 + x) % 12] } < major.reduce(0) { $0 + w[($1 + y) % 12] } }!
        let r = (t + 9) % 12
        func home(_ k: Int, _ third: Int) -> Double { w[k] * 1.5 + w[(k + 7) % 12] + w[(k + third) % 12] * 0.5 + b[k] * 0.6 }
        return home(t, 4) > home(r, 3) ? Key(t, .major) : Key(r, .minor)
    }
    private static let shapes: [(String, [Int], Double)] = [
        ("", [0, 4, 7], 0), ("m", [0, 3, 7], 0), ("5", [0, 7], 0.05), ("sus2", [0, 2, 7], 0.07), ("sus4", [0, 5, 7], 0.07),
        ("maj7", [0, 4, 7, 11], 0.05), ("m7", [0, 3, 7, 10], 0.05), ("7", [0, 4, 7, 10], 0.07), ("add9", [0, 2, 4, 7], 0.08),
        ("madd9", [0, 2, 3, 7], 0.08), ("dim", [0, 3, 6], 0.08),
    ]
    /// The chord in a stretch of beats, over every round of the loop.
    private func chord(_ from: Double, _ to: Double, rounds: [Double]) -> (Chord, Double)? {
        var w = [Double](repeating: 0, count: 12)
        var low = w
        for r in rounds {
            let a = r + from
            let z = r + to
            for n in Score.sounds {
                for x in tones[n] ?? [] where x.at < z && x.at + x.len > a {
                    w[mod(x.pitch, 12)] += (min(z, x.at + x.len) - max(a, x.at)) * x.v * (x.pitch < 76 ? 1 : 0.5)
                }
            }
            for x in tones["bass"] ?? [] where x.at < z && x.at + x.len > a {
                low[mod(x.pitch, 12)] += (min(z, x.at + x.len) - max(a, x.at)) * x.v
            }
        }
        let s = w.reduce(0, +)
        let b = low.reduce(0, +)
        guard s + b > 0 else { return nil }
        if s > 0 { w = w.map { $0 / s } }
        if b > 0 { low = low.map { $0 / b } }
        let v = (0..<12).map { s > 0 ? w[$0] + low[$0] * 0.35 : low[$0] }
        let sum = v.reduce(0, +)
        var best: (Chord, Double) = (Chord(root: 0), -9)
        var next = -9.0
        for r in 0..<12 {
            for (q, p, cost) in Score.shapes {
                let tones = p.map { v[(r + $0) % 12] }
                var x = tones.reduce(0, +) / sum - cost + low[r] * 0.28 + (p.allSatisfy { key.contains(r + $0) } ? 0.05 : 0)
                if p.count > 2, tones[1] < sum * 0.035 { x -= 0.12 }
                if p.count == 4, tones.min()! < sum * 0.08 { x -= 0.1 }
                if x > best.1 {
                    if best.0.root != r { next = best.1 }
                    best = (Chord(root: r, suffix: q), x)
                } else if r != best.0.root {
                    next = max(next, x)
                }
            }
        }
        return best.1 > 0.5 ? (best.0, best.1 - next) : nil
    }

    // MARK: Loops

    /// What a bar holds, as numbers to compare bars by.
    private func face(_ b: Int) -> [Double] {
        var f = [Double](repeating: 0, count: 12 * 4 * 2 + steps * 2)
        let a = Double(b) * bar
        let q = bar / 4
        for (n, off) in [("guitar", 0), ("piano", 0), ("other", 0), ("bass", 48)] {
            for x in tones[n] ?? [] where x.at >= a && x.at < a + bar {
                f[off + min(3, Int((x.at - a) / q)) * 12 + mod(x.pitch, 12)] += x.v * min(2, x.len)
            }
        }
        for c in cells where c.step / steps == b && c.drum != .hat && c.drum != .open {
            f[96 + (c.drum == .kick ? 0 : steps) + c.step % steps] += 0.6
        }
        return f
    }
    /// How many bars go by before it repeats: the shortest length that is nearly as alike as the best.
    func loop(in r: Range<Int>) -> (length: Int, alike: Double) {
        let f = r.map(face)
        let n = f.map { $0.reduce(0) { $0 + $1 * $1 }.squareRoot() }
        func like(_ l: Int) -> Double? {
            guard r.count >= l * 2 else { return nil }
            let s = (0..<r.count - l).compactMap { i -> Double? in
                n[i] > 0 && n[i + l] > 0 ? zip(f[i], f[i + l]).reduce(0) { $0 + $1.0 * $1.1 } / (n[i] * n[i + l]) : nil
            }
            return s.isEmpty ? nil : s.reduce(0, +) / Double(s.count)
        }
        let all = [1, 2, 4, 8].compactMap { l in like(l).map { (l, $0) } }
        guard let top = all.map(\.1).max(), let b = all.first(where: { $0.1 > top - 0.06 }) else { return (min(4, max(1, r.count)), 0) }
        return b
    }
    /// Which half seconds an instrument can be heard in, as a share of a stretch.
    func plays(_ n: String, _ r: Range<Int>) -> Double {
        guard let on = h.parts[n]?.on, !on.isEmpty else { return 0 }
        let top = on.sorted()[on.count * 95 / 100]
        let a = max(0, Int(g.time(Double(r.lowerBound) * bar) * 2 + 0.5))
        let z = min(on.count, Int(g.time(Double(r.upperBound) * bar) * 2))
        guard z > a else { return 0 }
        return Double(on[a..<z].filter { $0 > top - 17 }.count) / Double(z - a)
    }
    /// All rounds of a loop as one: drum lines and notes that came back in at least half of them, and how well the rounds agree.
    struct Round {
        var drums: [(name: String, line: String)] = [], notes: [(part: String, text: String, count: Int)] = [], chords = "", sure = 0.0,
            rounds = 0
    }
    func round(_ r: Range<Int>, length l: Int) -> Round {
        let rounds = stride(from: r.lowerBound, to: max(r.lowerBound + 1, r.upperBound - l + 1), by: l).map { $0 }
        var o = Round(rounds: rounds.count)
        var agree: [Double] = []
        let many = l * steps
        for (d, name) in [(Heard.Drum.kick, "Kick"), (.snare, h.clap ? "Clap" : "Snare"), (.hat, "Closed hat"), (.open, "Open hat")] {
            var got = [[Double]](repeating: [], count: many)
            var twice = got
            var live = 0
            for b in rounds {
                let here = cells.filter { $0.drum == d && $0.step >= b * steps && $0.step < (b + l) * steps }
                if here.isEmpty { continue }
                live += 1
                for (s, c) in Dictionary(grouping: here, by: { $0.step - b * steps }) {
                    got[s].append(c.map(\.v).max()!)
                    twice[s].append(Double(c.count))
                }
            }
            guard live * 2 > rounds.count else { continue }
            let share = got.map { Double($0.count) / Double(live) }
            let need = live == 1 ? 0.9 : live == 2 ? 0.6 : 0.5
            for s in share where s > 0.15 { agree.append(max(s, 1 - s)) }
            let mid = got.flatMap { $0 }.sorted()
            let usual = mid.isEmpty ? 1 : mid[mid.count * 3 / 4]
            // A snare drowns the hat that plays with it. Hats on both sides mean there's one under it.
            func under(_ s: Int) -> Bool {
                guard d == .hat, !triplets else { return false }
                let hit = rounds.filter { b in cells.contains { $0.drum == .snare && $0.step == b * steps + s } }.count * 2 > rounds.count
                func on(_ i: Int) -> Bool { share[(i + many) % many] >= need }
                return hit && (on(s - 2) && on(s + 2) || on(s - 1) && on(s + 1))
            }
            let line = (0..<many).map { s -> Character in
                guard share[s] >= need else { return under(s) ? "x" : "." }
                let k = twice[s].sorted()[twice[s].count / 2]
                if k >= 2 { return Character(String(Int(min(4, k)))) }
                let v = got[s].sorted()[got[s].count / 2]
                return v > usual * 0.93 && d != .hat || v > usual * 1.12 ? "X" : v < usual * 0.55 ? "o" : "x"
            }
            guard line.contains(where: { $0 != "." }) else { continue }
            var bars = (0..<l).map { b in String(line[b * steps..<(b + 1) * steps]) }
            if Set(bars).count == 1 {
                bars = [bars[0]]
            } else if l == 4, bars[0] == bars[2], bars[1] == bars[3] {
                bars = Array(bars[0..<2])
            }
            o.drums.append(
                (
                    name,
                    bars.map { b in
                        let c = Array(b)
                        let w = triplets ? 3 : 4
                        return stride(from: 0, to: c.count, by: w).map { String(c[$0..<min(c.count, $0 + w)]) }.joined(separator: " ")
                    }.joined(separator: " | ")
                ))
        }
        for n in ["bass"] + Score.sounds {
            guard let t = tones[n] else { continue }
            var got: [Int: [Int: [Tone]]] = [:]
            var live = 0
            for b in rounds {
                let a = Double(b) * bar
                let here = t.filter { $0.at >= a - 1e-6 && $0.at < a + Double(l) * bar - 1e-6 }
                if here.isEmpty { continue }
                live += 1
                var seen = Set<Int>()
                for x in here {
                    let s = Int(((x.at - a) / per).rounded())
                    if seen.insert(s * 200 + x.pitch).inserted { got[x.pitch, default: [:]][s, default: []].append(x) }
                }
            }
            guard live * 2 > rounds.count else { continue }
            var out: [GridNote] = []
            let need = live <= 2 ? 1.0 : 0.5
            for (p, at) in got {
                var done = Set<Int>()
                // An attack that falls between two steps is written on either one. Together they count as one note.
                for (s, x) in at.sorted(by: { ($0.value.count, -$0.key) > ($1.value.count, -$1.key) }) where !done.contains(s) {
                    let near = (at[s - 1]?.count ?? 0) + (at[s + 1]?.count ?? 0)
                    let share = min(1, (Double(x.count) + Double(near) * 0.7) / Double(live))
                    agree.append(max(share, 1 - share))
                    guard share >= need, x.count * 3 >= live else { continue }
                    done.formUnion([s, s - 1, s + 1])
                    let len = x.map(\.len).sorted()[x.count / 2]
                    let v = x.map(\.v).sorted()[x.count / 2]
                    out.append(
                        GridNote(
                            lane: "", time: Double(s) * per, pitch: p, velocity: (min(1, 0.3 + v * 0.7) * 20).rounded() / 20,
                            length: min(len, Double(l) * bar - Double(s) * per), exact: true))
                }
            }
            guard !out.isEmpty else { continue }
            out = Score.tidy(out, one: n == "bass")
            guard !out.isEmpty else { continue }
            o.notes.append((n, Notation.text(out, bar: bar, flats: key.prefersFlats), out.count))
        }
        o.sure = agree.isEmpty ? 0 : agree.reduce(0, +) / Double(agree.count)
        o.chords = harmony(rounds, l)
        return o
    }
    /// Overtones that slipped through sit an octave or a twelfth above a louder note and start with it.
    private static func tidy(_ n: [GridNote], one: Bool) -> [GridNote] {
        var o = n.filter { x in
            x.velocity > 0.42 && !(x.velocity < 0.52 && (x.length ?? 1) < 0.3)
                && !(x.velocity < 0.65
                    && n.contains {
                        abs($0.pitch - x.pitch) == 1 && $0.time < x.time + (x.length ?? 0) && $0.time + ($0.length ?? 0) > x.time
                            && $0.velocity > x.velocity
                    })
        }
        o = o.filter { x in
            !o.contains { y in abs(y.time - x.time) < 0.01 && [12, 19, 24, 28].contains(x.pitch - y.pitch) && x.velocity < y.velocity * 0.8
            }
        }.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
        if one {
            var k: [GridNote] = []
            for x in o {
                if let l = k.last, abs(l.time - x.time) < 0.01 {
                    if x.velocity > l.velocity { k[k.count - 1] = x }
                    continue
                }
                if let l = k.last, let e = l.length, l.time + e > x.time { k[k.count - 1].length = x.time - l.time }
                k.append(x)
            }
            o = k
        }
        return o
    }
    /// A chord for every bar, or two where it changes in the middle.
    private func harmony(_ rounds: [Int], _ l: Int) -> String {
        let at = rounds.map { Double($0) * bar }
        return (0..<l).map { b in
            let a = Double(b) * bar
            let m = a + (g.meter == 4 ? 2 : bar)
            let z = a + bar
            let f = key.prefersFlats
            let all = chord(a, z, rounds: at)?.0.symbol(flats: f)
            guard g.meter == 4, let x = chord(a, m, rounds: at), let y = chord(m, z, rounds: at), x.0.root != y.0.root, x.1 > 0.12,
                y.1 > 0.12
            else { return all ?? "?" }
            return x.0.symbol(flats: f) + " " + y.0.symbol(flats: f)
        }.joined(separator: " | ")
    }

    // MARK: In words

    public static func names(_ p: String) -> String { ["other": "synths and other sounds", "vocals": "voice"][p] ?? p }
    /// Stretches of the song with what plays in each.
    public var layout: [(bars: Range<Int>, kind: String, plays: [String])] {
        turns.enumerated().compactMap { i, t in
            let z = i + 1 < turns.count ? turns[i + 1].bar : bars
            guard z > t.bar else { return nil }
            let r = t.bar..<z
            return (r, t.kind, ["drums", "bass", "guitar", "piano", "other", "vocals"].filter { plays($0, r) > 0.35 })
        }
    }
    /// The stretch that says most about the beat: everything plays, for as long as possible.
    public var heart: Range<Int> {
        let l = layout
        let b = l.max { a, b in
            func s(_ x: (bars: Range<Int>, kind: String, plays: [String])) -> Double {
                Double(x.plays.filter { $0 != "vocals" }.count) * 4 + Double(min(16, x.bars.count)) / 4 + (x.kind == "hook" ? 1 : 0)
            }
            return s(a) < s(b)
        }
        return b?.bars ?? 0..<bars
    }
    public var tempo: Double {
        let t = g.tempo
        return abs(t - t.rounded()) < 0.12 ? t.rounded() : (t * 10).rounded() / 10
    }
    /// Where bar 1 begins in the recording, in seconds. Before zero when the recording starts in the middle of it.
    public var firstBar: Double { g.time(0) }
    /// The tempo to a hundredth, for laying the recording itself on the bars: a tenth is a 32nd off by the end of a song.
    public var exactTempo: Double {
        let t = g.tempo
        return abs(t - t.rounded()) < 0.01 ? t.rounded() : (t * 100).rounded() / 100
    }
    /// Whether one tempo fits all of it.
    public var steady: Bool { h.grid.steady }
    public var chords: String {
        let r = heart
        return round(r, length: loop(in: r).length).chords
    }
    /// Where the sixteenths between the eighths fall: 50 is straight, 66 is a shuffle.
    var swing: Double {
        let o = cells.filter { ($0.drum == .hat || $0.drum == .open) && $0.step % 2 == 1 }.map(\.off).sorted()
        guard !triplets, o.count > 24 else { return 50 }
        return max(50, 50 + o[o.count / 2] / 0.5 * 100)
    }

    private func write(_ x: Round, _ l: Int, full: Bool = true) -> [String] {
        var o: [String] = []
        if !x.chords.isEmpty { o.append("Chords: \(x.chords)") }
        if !x.drums.isEmpty {
            o.append("Drums, 1/\(triplets ? "8T" : "16") steps:")
            o += x.drums.map { "  \($0.name): \($0.line)" }
        }
        for n in x.notes {
            let t = n.text
            o.append(
                "\(Score.names(n.part).capitalized(first: true)): "
                    + (t.count > 2600
                        ? String(t.prefix(t.prefix(2600).lastIndex(of: ",").map { t.distance(from: t.startIndex, to: $0) } ?? 2600)) + " …"
                        : t))
        }
        return o
    }
    private func sound(_ n: String) -> String {
        guard let p = h.parts[n] else { return "" }
        let top = p.bands.max()!
        var w: [String] = [
            String(format: "%+.0f dB against the whole mix", p.loud - h.loud),
            "balance "
                + zip(["sub", "low", "mid", "high", "air"], p.bands).map {
                    "\($0) \($1 - top < -40 ? "–" : String(format: "%.0f", $1 - top))"
                }.joined(separator: " "),
        ]
        if n != "bass" { w.append(p.width < 0.03 ? "mono" : p.width < 0.15 ? "a little wide" : "wide") }
        if n == "bass" {
            w.append(
                p.bands[0] > p.bands[1] + 6
                    ? "nearly all sub, like an 808 or sine"
                    : p.bands[1] > p.bands[0] + 3 ? "sits in the low mids, like a bass guitar or synth" : "sub with some harmonics")
            if h.glides > 0.12 { w.append("slides between notes") }
            if p.bands[2] > top - 14 { w.append("distorted or bright") }
        }
        if n != "drums" { w.append(p.hold > -5 ? "notes ring on" : p.hold > -12 ? "notes fade gently" : "short, plucked notes") }
        if Score.sounds.contains(n) {
            w.append(p.bright < 900 ? "dark" : p.bright < 2000 ? "warm" : p.bright < 3800 ? "clear" : "bright")
            if let t = p.tones.nilIfEmpty {
                let s = t.map(\.pitch).sorted()
                w.append(
                    "mostly \(Pitch.name(s[s.count / 10], flats: key.prefersFlats)) to \(Pitch.name(s[s.count * 9 / 10], flats: key.prefersFlats))"
                )
            }
        }
        if n == "vocals", let t = p.tones.nilIfEmpty {
            let s = t.map(\.pitch).sorted()
            w.append(
                "sung between \(Pitch.name(s[s.count / 20], flats: key.prefersFlats)) and \(Pitch.name(s[s.count * 19 / 20], flats: key.prefersFlats))"
            )
        }
        return "- \(Score.names(n).capitalized(first: true)): \(w.joined(separator: ", "))"
    }
    /// One line for people.
    public var summary: String { "\(Notation.short(tempo, 1)) bpm, \(key.name)" }
    /// Everything about the song, for an assistant to work from.
    public var text: String {
        let r = heart
        let l = loop(in: r)
        let x = round(r, length: l.length)
        func span(_ r: Range<Int>) -> String { r.count == 1 ? "bar \(r.lowerBound + 1)" : "bars \(r.lowerBound + 1)–\(r.upperBound)" }
        func clock(_ b: Int) -> String {
            let t = max(0, Int(g.time(Double(b) * bar)))
            return "\(t / 60):" + String(format: "%02d", t % 60)
        }
        var o = [
            "Heard \(h.name)\(h.cut ? ", the first seven minutes" : ""). Measured from the recording, so trust this over what websites say."
        ]
        var feel = triplets ? "triplets" : swing > 53 ? "swing about \(Int(swing.rounded()))" : "straight"
        if !h.grid.steady { feel += ", tempo drifts, as if played live" }
        o.append(
            "Tempo \(Notation.short(tempo, 1)) bpm (the same as \(Notation.short(tempo / 2, 1)) counted half as fast), \(key.name), \(g.meter)/4, \(feel).\(abs(h.cents) > 18 ? " The recording sits \(Int(abs(h.cents).rounded())) cents \(h.cents < 0 ? "below" : "above") concert pitch, as songs do when they or their sample were slowed down or sped up. Notes and key are the nearest ones." : "")"
        )
        o.append("\nLAYOUT, \(bars) bars:")
        o += layout.map {
            "- \(span($0.bars)) (\(clock($0.bars.lowerBound)))\(h.parts["vocals"] == nil ? "" : ", \($0.kind)"): \($0.plays.isEmpty ? "nearly silent" : $0.plays.map(Score.names).joined(separator: ", "))"
        }
        o.append(
            "\nTHE LOOP: \(l.length) bar\(l.length == 1 ? "" : "s"), from \(span(r)), \(x.rounds) round\(x.rounds == 1 ? "" : "s") laid over each other. The rounds agree \(Int((x.sure * 100).rounded()))%\(x.sure < 0.75 ? ", so single notes are uncertain" : "")."
        )
        o += write(x, l.length)
        // Other parts only where their drums or chords differ.
        var known = [x]
        for p in layout where p.bars != r && p.bars.count >= 2 {
            let q = loop(in: p.bars)
            let y = round(p.bars, length: q.length)
            if known.contains(where: { k in k.chords == y.chords && k.drums.map(\.line) == y.drums.map(\.line) })
                || y.drums.isEmpty && y.notes.isEmpty
            {
                continue
            }
            if known.count > 3 { break }
            known.append(y)
            o.append("\n\(span(p.bars).capitalized(first: true)), where it differs:")
            if y.chords != x.chords { o.append("Chords: \(y.chords)") }
            if y.drums.map(\.line) != x.drums.map(\.line) {
                o.append(y.drums.isEmpty ? "No drums" : "Drums:")
                o += y.drums.map { "  \($0.name): \($0.line)" }
            }
        }
        o.append("\nHOW IT SOUNDS")
        o += ["drums", "bass", "guitar", "piano", "other", "vocals"].filter { h.parts[$0] != nil }.map(sound)
        let top = h.bands.max()!
        o.append(
            "- Whole mix: \(String(format: "%.1f", h.loud)) LUFS, "
                + zip(["sub", "low", "mid", "high", "air"], h.bands).map { "\($0) \(String(format: "%.0f", $1 - top))" }.joined(
                    separator: " ") + ", \(h.width < 0.05 ? "narrow" : h.width < 0.18 ? "moderately wide" : "wide")")
        let f = phrases
        if f.count > 3 {
            o.append(
                "\nTHE VOICE starts a phrase at: " + f.prefix(170).map { Notation.position($0, bar: bar) }.joined(separator: ", ")
                    + ". To time the words of this song, give each line the next phrase that fits its place in the layout; long lines take two."
            )
        }
        return o.joined(separator: "\n")
    }
    /// Some bars exactly as they were played, no averaging.
    public func exactly(_ r: ClosedRange<Int>) -> String {
        let a = max(0, r.lowerBound - 1)
        let z = min(bars, max(a + 1, min(r.upperBound, a + 16)))
        guard a < bars else { return "The song has only \(bars) bars." }
        return "\(h.name), bars \(a + 1) to \(z), counted from bar 1 here, as played this once:\n"
            + write(round(a..<z, length: z - a), z - a).joined(separator: "\n")
    }
}
extension String { public func capitalized(first: Bool) -> String { prefix(1).uppercased() + dropFirst() } }
extension Array { var nilIfEmpty: Self? { isEmpty ? nil : self } }
