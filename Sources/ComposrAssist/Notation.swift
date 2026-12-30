import ComposrCore
import ComposrEngine
import Foundation

/// Music as short text that people and language models both read easily.
///
///     1:1 C4 1            bar 1, beat 1, middle C, one beat long
///     1:2.5 [C3 Eb3] 0.5 v76    two notes together on the "and" of 2, half a beat, velocity 76
///     3:1 E3 0.5 "walk-"        a note with the syllable that's sung on it; the hyphen says the word goes on
public enum Notation {
    // MARK: Positions

    /// Beats of the song before the region that's being talked about, so its places are the ones on the ruler. 0 in a pattern, which counts from its own start.
    @TaskLocal public static var before = 0.0
    /// The song's bar lines, when its time signature changes on the way.
    @TaskLocal public static var lines: BarLines?
    public static func position(_ beat: Double, bar: Double) -> String {
        let b = ((beat + before) * 1000).rounded() / 1000
        if let l = lines {
            let k = (l.number(b) + 1e-6).rounded(.down)
            return "\(Int(k) + 1):\(short(b - l.beat(k) + 1))"
        }
        let k = Int((b / bar + 1e-6).rounded(.down))
        return "\(k + 1):\(short(b - Double(k) * bar + 1))"
    }
    public static func short(_ v: Double, _ digits: Int = 3) -> String {
        var s = String(format: "%.\(digits)f", v)
        while s.contains("."), s.hasSuffix("0") || s.hasSuffix(".") {
            let dot = s.hasSuffix(".")
            s.removeLast()
            if dot { break }
        }
        return s == "-0" ? "0" : s
    }
    /// "3:2.5" is bar 3, beat 2 and a half. A bar alone means its first beat.
    public static func beat(_ t: String, bar: Double) -> Double? {
        let p = t.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard p.count <= 2, let b = Int(p[0]), b >= 1 else { return nil }
        if let l = lines {
            let from = l.beat(Double(b - 1))
            guard p.count == 2 else { return from - before }
            guard let q = Double(p[1]), q >= 1, q < l.run(at: from).length + 1 - 1e-9 else { return nil }
            return from + tidy(q - 1) - before
        }
        guard p.count == 2 else { return Double(b - 1) * bar - before }
        guard let q = Double(p[1]), q >= 1, q < bar + 1 - 1e-9 else { return nil }
        return Double(b - 1) * bar + tidy(q - 1) - before
    }
    static func beat(_ t: String, _ l: BarLines) -> Double? { $lines.withValue(l.isOne ? lines : l) { beat(t, bar: l.runs[0].length) } }
    /// Rounded decimals for thirds and sixths become exact.
    public static func tidy(_ v: Double) -> Double {
        let t = (v * 12).rounded() / 12
        return abs(t - v) < 0.006 ? t : v
    }

    // MARK: Pitches

    public static func pitch(_ t: String) -> Int? {
        let c = Array(t.replacingOccurrences(of: "\u{266D}", with: "b").replacingOccurrences(of: "\u{266F}", with: "#"))
        guard let f = c.first, let base = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11][f.lowercased()] else {
            return Int(t).flatMap { (0...127).contains($0) ? $0 : nil }
        }
        var p = base
        var i = 1
        while i < c.count, let d = ["#": 1, "♯": 1, "b": -1, "♭": -1][String(c[i])] {
            p += d
            i += 1
        }
        guard let o = Int(String(c[i...])), (-1...9).contains(o) else { return nil }
        let m = (o + 1) * 12 + p
        return (0...127).contains(m) ? m : nil
    }

    // MARK: Notes

    public static func notes(_ text: String, lane: ID, bar: Double, length: Double) throws -> [GridNote] {
        var out: [GridNote] = []
        // Brackets may hold commas, so they're made into spaces before splitting.
        // Syllables in quotes are set aside first, since they may hold anything.
        var flat = ""
        var depth = 0
        var sung: [String] = []
        var word: String?
        for c in text {
            if "\"“”„".contains(c) {
                if let w = word {
                    flat += " \u{1}\(sung.count) "
                    sung.append(w.trimmingCharacters(in: .whitespaces))
                    word = nil
                } else {
                    word = ""
                }
                continue
            }
            if word != nil {
                word!.append(c)
                continue
            }
            if c == "[" { depth += 1 } else if c == "]" { depth -= 1 }
            flat.append(depth > 0 && c == "," ? " " : c)
        }
        guard word == nil else {
            throw AssistError("A syllable is missing its closing quote: \"\(word!.prefix(20))\". Write 1:1 E3 0.5 \"walk-\".")
        }
        for raw in flat.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }) {
            let item = raw.trimmingCharacters(in: .whitespaces)
            if item.isEmpty { continue }
            func bad(_ why: String) -> AssistError {
                let item = sung.indices.reduce(item) { $0.replacingOccurrences(of: "\u{1}\($1)", with: "'\(sung[$1])'") }
                return AssistError(
                    "Can't read the note \"\(item)\": \(why). Write bar:beat pitch length, like \"1:2.5 C4 0.5\", or \"1:1 [C3 Eb3 G3] 2 v70\"."
                )
            }
            var names: [String] = []
            var rest: [String] = []
            if let a = item.firstIndex(of: "["), let b = item.lastIndex(of: "]"), a < b {
                names = item[item.index(after: a)..<b].split(whereSeparator: \.isWhitespace).map(String.init)
                rest =
                    item[..<a].split(whereSeparator: \.isWhitespace).map(String.init)
                    + item[item.index(after: b)...].split(whereSeparator: \.isWhitespace).map(String.init)
            } else {
                rest = item.split(whereSeparator: \.isWhitespace).map(String.init)
                if rest.count > 1 { names = [rest.remove(at: 1)] }
            }
            guard let at = rest.first.flatMap({ beat($0, bar: bar) }) else {
                throw bad("the position isn't bar:beat, with beats from 1 to \(short(bar))")
            }
            guard !names.isEmpty else { throw bad("there's no pitch") }
            guard at < length - 1e-6 else { throw bad("it starts after the pattern ends (\(short(length / bar)) bars)") }
            var len: Double?
            var vel = 0.8
            var muted = false
            var lyric: String?
            for r in rest.dropFirst() {
                if r.hasPrefix("\u{1}"), let k = Int(r.dropFirst()) {
                    lyric = sung[k].isEmpty ? nil : sung[k]
                    continue
                }
                if r.lowercased() == "muted" {
                    muted = true
                    continue
                }
                if r.lowercased().hasPrefix("v") {
                    guard let v = Double(r.dropFirst()), v > 0, v <= 127 else { throw bad("velocity goes from v1 to v127") }
                    vel = v / 127
                } else if let l = Double(r), l > 0 {
                    len = tidy(l)
                } else {
                    throw bad("\"\(r)\" isn't a length in beats")
                }
            }
            guard let len else { throw bad("there's no length in beats") }
            for n in names {
                guard let p = pitch(n) else { throw bad("\"\(n)\" isn't a pitch with an octave, like F#3") }
                out.append(GridNote(lane: lane, time: at, pitch: p, velocity: vel, length: min(len, length - at), exact: true))
                out[out.count - 1].muted = muted
                out[out.count - 1].lyric = lyric
            }
        }
        return out
    }
    public static func text(_ notes: [GridNote], bar: Double, flats: Bool) -> String {
        var groups: [(at: Double, len: Double, vel: Double, pitches: [Int], muted: Bool, lyric: String?)] = []
        for n in notes.sorted(by: { ($0.time, $0.pitch) < ($1.time, $1.pitch) }) {
            let l = n.length ?? 0.25
            if let k = groups.lastIndex(where: {
                abs($0.at - n.time) < 0.02 && abs($0.len - l) < 0.03 && abs($0.vel - n.velocity) < 0.03 && $0.muted == n.muted
                    && $0.lyric == n.lyric
            }) {
                groups[k].pitches.append(n.pitch)
            } else {
                groups.append((n.time, l, n.velocity, [n.pitch], n.muted, n.lyric))
            }
        }
        return groups.map { g in
            let p = g.pitches.map { Pitch.name($0, flats: flats) }
            // The numbers on the screen. Without one a note is played at 102.
            let v = Int((g.vel * 127).rounded())
            return
                "\(position(g.at, bar: bar)) \(p.count == 1 ? p[0] : "[\(p.joined(separator: " "))]") \(short(g.len))\(v == 102 ? "" : " v\(v)")\(g.muted ? " muted" : "")\(g.lyric.map { " \"\($0.replacingOccurrences(of: "\"", with: "'"))\"" } ?? "")"
        }.joined(separator: ", ")
    }

    // MARK: Beats

    public static let grids: [(name: String, beats: Double)] = [
        ("1/4", 1), ("1/8", 0.5), ("1/16", 0.25), ("1/32", 0.125), ("1/8T", 1.0 / 3), ("1/16T", 1.0 / 6),
    ]
    public static func gridName(_ g: Double) -> String { grids.first { abs($0.beats - g) < 0.001 }?.name ?? "\(short(g)) beats" }
    public static func grid(_ s: String?) throws -> Double? {
        guard let s, !s.isEmpty else { return nil }
        if let g = grids.first(where: { $0.name.lowercased() == s.lowercased() }) { return g.beats }
        throw AssistError("Steps can be \(grids.map(\.name).joined(separator: ", ")), not \"\(s)\". T means triplets.")
    }
    public static func rhythm(_ text: String, name: String, grid: Double) throws -> Rhythm {
        let cells = text.filter { !$0.isWhitespace && $0 != "|" }
        if let c = cells.first(where: { !"xXo?.-23456789".contains($0) }) {
            throw AssistError(
                "\"\(c)\" isn't a step in \"\(text)\". Use X accent, x hit, o soft, . rest, - hold, 2 to 9 roll, ? half the time.")
        }
        guard cells.first != "-" else { throw AssistError("\"\(text)\" starts with a hold. A - continues the hit before it.") }
        guard let r = Rhythm(name: name, pattern: text, grid: grid) else { throw AssistError("The pattern for \(name) is empty.") }
        return r
    }
    /// True when a pattern says everything about a rhythm: nothing sits between the steps.
    static func fits(_ r: Rhythm) -> Bool {
        r.hits.allSatisfy { abs($0.time / r.grid - ($0.time / r.grid).rounded()) < 0.12 }
            && Set(r.hits.map { Int(($0.time / r.grid).rounded()) }).count == r.hits.count
    }

    /// Drum names as people type them.
    public static func drum(_ name: String, in part: Part?) throws -> (pitch: Int, name: String) {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        if let l = part?.lanes.first(where: { $0.name.lowercased() == n }), let p = l.steps.first?.notes.first?.pitch { return (p, l.name) }
        if let s = DrumKit.slots.first(where: { $0.1.lowercased() == n || String($0.0) == n }) { return s }
        let other: [String: Int] = [
            "bd": 36, "bass drum": 36, "kick drum": 36, "sd": 38, "snare drum": 38, "cp": 39, "claps": 39, "hh": 42, "ch": 42, "hat": 42,
            "hats": 42, "hihat": 42, "hi-hat": 42, "closed hihat": 42, "closed hi-hat": 42, "oh": 46, "open": 46, "open hihat": 46,
            "open hi-hat": 46,
            "rimshot": 37, "side stick": 37, "sidestick": 37, "tom": 45, "conga": 63, "perc": 63, "percussion": 63, "shakers": 70,
            "tamb": 54, "bell": 56, "fx": 55,
        ]
        if let p = other[n], let s = DrumKit.slots.first(where: { $0.0 == p }) { return s }
        throw AssistError("There's no drum called \"\(name)\". Drums: \(DrumKit.slots.map(\.1).joined(separator: ", ")).")
    }
}

/// Reading and writing one control, in the units it's shown in.
enum Value {
    static func parse(_ j: JSON, _ s: ParamSpec) throws -> Double {
        func bad() -> AssistError {
            AssistError("\(s.name) can't be \(j.text ?? j.bool.map { $0 ? "on" : "off" } ?? "that"). It takes \(range(s)).")
        }
        switch s.kind {
        case .choice(let o):
            if let t = j.text {
                if let i = o.firstIndex(where: { $0.lowercased() == t.lowercased() }) { return Double(i) }
                if let i = Int(t), o.indices.contains(i) { return Double(i) }
            }
            throw bad()
        case .toggle:
            guard let b = j.bool else { throw bad() }
            return b ? 1 : 0
        default: break
        }
        guard let t = j.text else { throw bad() }
        let low = t.lowercased().replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".")
        let num = low.prefix { $0.isNumber || "+-.".contains($0) }
        let unit = low.dropFirst(num.count).trimmingCharacters(in: .whitespaces)
        guard var v = Double(num.hasPrefix("+") ? String(num.dropFirst()) : String(num)) else { throw bad() }
        switch unit {
        case "ms": v /= 1000
        case "khz", "k": v *= 1000
        case "%": if s.unit == "%" { v /= 100 }
        case "":
            if s.unit == "%", abs(v) > 1 { v /= 100 }
            // "Pre-delay 10" means milliseconds, "Frequency 8" kilohertz: nothing else is possible there.
            if s.unit == "s", v > Double(s.max), v / 1000 <= Double(s.max) { v /= 1000 }
            if s.unit == "Hz", v > 0, v < Double(s.min), (Double(s.min)...Double(s.max)).contains(v * 1000) { v *= 1000 }
        default: break
        }
        guard v >= Double(s.min) - 0.0001 * abs(Double(s.min)) - 1e-6, v <= Double(s.max) * 1.0001 + 1e-6 else { throw bad() }
        return min(Double(s.max), max(Double(s.min), v))
    }
    static func range(_ s: ParamSpec) -> String {
        switch s.kind {
        case .choice(let o): "one of " + o.joined(separator: ", ")
        case .toggle: "on or off"
        default: "\(s.text(s.min)) to \(s.text(s.max))"
        }
    }
}
/// Finds the thing that was meant by name: exactly, then by its start, then anywhere, and only when that's unmistakable.
func match<T>(_ q: String, _ items: [T], _ name: (T) -> String) -> [T] {
    let n = q.lowercased().trimmingCharacters(in: .whitespaces)
    for test in [{ (s: String) in s == n }, { s in s.hasPrefix(n) }, { s in s.contains(n) }] {
        let hit = items.filter { test(name($0).lowercased()) }
        if !hit.isEmpty { return hit }
    }
    return []
}
