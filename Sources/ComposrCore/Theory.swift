import Foundation

public typealias ID = String

public func newID() -> ID {
    let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
    return String((0..<10).map { _ in alphabet.randomElement()! })
}

@inlinable public func mod(_ a: Int, _ n: Int) -> Int { let r = a % n; return r < 0 ? r + n : r }

// MARK: - Pitch names

public enum Pitch {
    static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]
    static let letters: [Character: Int] = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11]

    public static func className(_ pc: Int, flats useFlats: Bool = false) -> String {
        (useFlats ? flats : sharps)[mod(pc, 12)]
    }
    /// Middle C (60) is C4.
    public static func name(_ midi: Int, flats: Bool = false) -> String {
        className(midi, flats: flats) + String(Int((Double(midi) / 12).rounded(.down)) - 1)
    }
    /// Reads a letter plus accidentals from the front of `s`, returning the pitch class and characters used.
    public static func parseClass(_ s: [Character]) -> (pc: Int, used: Int)? {
        guard let f = s.first, let base = letters[Character(f.lowercased())] else { return nil }
        var pc = base, i = 1
        while i < s.count {
            if s[i] == "#" || s[i] == "♯" { pc += 1 } else if s[i] == "b" || s[i] == "♭" { pc -= 1 } else { break }
            i += 1
        }
        return (mod(pc, 12), i)
    }
    public static func frequency(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }
}

// MARK: - Scales and keys

public enum Scale: String, Codable, CaseIterable, Sendable {
    case major, minor, dorian, phrygian, lydian, mixolydian, locrian
    case harmonicMinor, melodicMinor, majorPentatonic, minorPentatonic, blues, phrygianDominant, chromatic

    public var steps: [Int] {
        switch self {
        case .major: [0, 2, 4, 5, 7, 9, 11]
        case .minor: [0, 2, 3, 5, 7, 8, 10]
        case .dorian: [0, 2, 3, 5, 7, 9, 10]
        case .phrygian: [0, 1, 3, 5, 7, 8, 10]
        case .lydian: [0, 2, 4, 6, 7, 9, 11]
        case .mixolydian: [0, 2, 4, 5, 7, 9, 10]
        case .locrian: [0, 1, 3, 5, 6, 8, 10]
        case .harmonicMinor: [0, 2, 3, 5, 7, 8, 11]
        case .melodicMinor: [0, 2, 3, 5, 7, 9, 11]
        case .majorPentatonic: [0, 2, 4, 7, 9]
        case .minorPentatonic: [0, 3, 5, 7, 10]
        case .blues: [0, 3, 5, 6, 7, 10]
        case .phrygianDominant: [0, 1, 4, 5, 7, 8, 10]
        case .chromatic: Array(0..<12)
        }
    }
    public var title: String {
        switch self {
        case .harmonicMinor: "harmonic minor"
        case .melodicMinor: "melodic minor"
        case .majorPentatonic: "major pentatonic"
        case .minorPentatonic: "minor pentatonic"
        case .phrygianDominant: "phrygian dominant"
        default: rawValue
        }
    }
    /// Seven-note scale used to build chords when the scale itself has fewer notes.
    var harmonySteps: [Int] {
        switch self {
        case .majorPentatonic, .chromatic: Scale.major.steps
        case .minorPentatonic, .blues: Scale.minor.steps
        default: steps
        }
    }
    public var isMinorish: Bool { steps.contains(3) && !steps.contains(4) }
}

public struct Key: Codable, Hashable, Sendable {
    public var tonic: Int
    public var scale: Scale
    public init(_ tonic: Int, _ scale: Scale) { self.tonic = mod(tonic, 12); self.scale = scale }

    public func contains(_ midi: Int) -> Bool { scale.steps.contains(mod(midi - tonic, 12)) }
    public var prefersFlats: Bool {
        let relativeMajor = scale.isMinorish ? mod(tonic + 3, 12) : tonic
        // Six sharps and six flats are equally many; players say E flat minor, but F sharp major.
        return [5, 10, 3, 8, 1].contains(relativeMajor) || scale.isMinorish && relativeMajor == 6
    }
    public var name: String { Pitch.className(tonic, flats: prefersFlats) + " " + scale.title }

    public static func parse(_ text: String) -> Key? {
        let t = Array(text.trimmingCharacters(in: .whitespaces))
        guard let (pc, used) = Pitch.parseClass(t) else { return nil }
        let rest = String(t[used...]).trimmingCharacters(in: .whitespaces).lowercased()
        if rest.isEmpty || rest == "maj" { return Key(pc, .major) }
        if rest == "m" || rest == "min" { return Key(pc, .minor) }
        guard let s = Scale.allCases.first(where: { $0.title == rest || $0.rawValue.lowercased() == rest }) else { return nil }
        return Key(pc, s)
    }
    public func nearestInScale(_ midi: Int) -> Int {
        if contains(midi) { return midi }
        for d in 1...6 { if contains(midi - d) { return midi - d }; if contains(midi + d) { return midi + d } }
        return midi
    }
    public func moveInScale(_ midi: Int, by n: Int) -> Int {
        var p = nearestInScale(midi), left = abs(n)
        while left > 0 { p += n.signum(); if contains(p) { left -= 1 } }
        return p
    }
    /// Diatonic chords, triads or sevenths.
    public func diatonicChords(sevenths: Bool = false) -> [Chord] {
        let s = scale.harmonySteps
        return (0..<7).map { d in
            func iv(_ k: Int) -> Int { s[(d + k) % 7] + ((d + k) / 7) * 12 - s[d] }
            var ivs = [0, iv(2), iv(4)]
            if sevenths { ivs.append(iv(6)) }
            let suffix = Chord.qualities.first { $0.1 == ivs }?.0 ?? (ivs[1] == 3 ? "m" : "")
            return Chord(root: tonic + s[d], suffix: suffix)
        }
    }
}

// MARK: - Chords

public struct Chord: Hashable, Sendable, Codable {
    public var root: Int
    public var suffix: String
    public var bass: Int?

    public init(root: Int, suffix: String = "", bass: Int? = nil) {
        self.root = mod(root, 12); self.suffix = suffix
        self.bass = bass.map { mod($0, 12) }
    }

    public static let qualities: [(String, [Int])] = [
        ("", [0, 4, 7]), ("m", [0, 3, 7]), ("7", [0, 4, 7, 10]), ("maj7", [0, 4, 7, 11]), ("m7", [0, 3, 7, 10]),
        ("m7b5", [0, 3, 6, 10]), ("dim", [0, 3, 6]), ("dim7", [0, 3, 6, 9]), ("aug", [0, 4, 8]),
        ("sus2", [0, 2, 7]), ("sus4", [0, 5, 7]), ("7sus4", [0, 5, 7, 10]), ("6", [0, 4, 7, 9]), ("m6", [0, 3, 7, 9]),
        ("9", [0, 4, 7, 10, 14]), ("maj9", [0, 4, 7, 11, 14]), ("m9", [0, 3, 7, 10, 14]), ("add9", [0, 4, 7, 14]),
        ("madd9", [0, 3, 7, 14]), ("11", [0, 4, 7, 10, 14, 17]), ("m11", [0, 3, 7, 10, 14, 17]),
        ("13", [0, 4, 7, 10, 14, 21]), ("maj13", [0, 4, 7, 11, 14, 21]), ("m13", [0, 3, 7, 10, 14, 21]),
        ("7b9", [0, 4, 7, 10, 13]), ("7#9", [0, 4, 7, 10, 15]), ("7b5", [0, 4, 6, 10]), ("7#5", [0, 4, 8, 10]),
        ("mMaj7", [0, 3, 7, 11]), ("augMaj7", [0, 4, 8, 11]), ("maj7#11", [0, 4, 7, 11, 18]), ("69", [0, 4, 7, 9, 14]), ("5", [0, 7]),
        ("9sus4", [0, 5, 7, 10, 14]),
    ]
    static let table = Dictionary(uniqueKeysWithValues: qualities)
    static let aliases: [String: String] = [
        "maj": "", "M": "", "min": "m", "-": "m", "M7": "maj7", "Maj7": "maj7", "Δ": "maj7", "Δ7": "maj7", "min7": "m7", "-7": "m7",
        "ø": "m7b5", "ø7": "m7b5", "min7b5": "m7b5", "o": "dim", "°": "dim", "o7": "dim7", "°7": "dim7", "+": "aug", "sus": "sus4",
        "7sus": "7sus4", "9sus": "9sus4", "min9": "m9", "M9": "maj9", "min11": "m11", "min6": "m6", "mM7": "mMaj7", "7+": "7#5", "aug7": "7#5",
        "6/9": "69", "m(maj7)": "mMaj7", "2": "sus2",
    ]

    public var intervals: [Int] { Chord.table[suffix] ?? [0, 4, 7] }
    public var pitchClasses: [Int] { intervals.map { mod(root + $0, 12) } }
    public var bassNote: Int { bass ?? root }

    public func symbol(flats: Bool = false) -> String {
        Pitch.className(root, flats: flats) + suffix + (bass.map { "/" + Pitch.className($0, flats: flats) } ?? "")
    }

    public static func parse(_ text: String) -> Chord? {
        var body = text.trimmingCharacters(in: .whitespaces)
        var bass: Int?
        if let slash = body.lastIndex(of: "/"), !body.hasSuffix("6/9") {
            let tail = Array(body[body.index(after: slash)...])
            guard let (pc, used) = Pitch.parseClass(tail), used == tail.count else { return nil }
            bass = pc
            body = String(body[..<slash])
        }
        let chars = Array(body)
        guard let first = chars.first, first.isUppercase, let (pc, used) = Pitch.parseClass(chars) else { return nil }
        let raw = String(chars[used...])
        let suffix = aliases[raw] ?? raw
        guard table[suffix] != nil else { return nil }
        return Chord(root: pc, suffix: suffix, bass: bass)
    }

    public init(from d: Decoder) throws {
        let c = try d.singleValueContainer(), s = try c.decode(String.self)
        guard let ch = Chord.parse(s) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unknown chord \(s)") }
        self = ch
    }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(symbol()) }

    public func transposed(_ n: Int) -> Chord { Chord(root: root + n, suffix: suffix, bass: bass.map { $0 + n }) }

    public func roman(in key: Key) -> String {
        let names = ["I", "bII", "II", "bIII", "III", "IV", "#IV", "V", "bVI", "VI", "bVII", "VII"]
        var n = names[mod(root - key.tonic, 12)]
        if key.scale.isMinorish {
            // In minor keys the natural third, sixth and seventh are the unaltered numerals.
            n = ["I", "bII", "II", "III", "#III", "IV", "#IV", "V", "VI", "#VI", "VII", "#VII"][mod(root - key.tonic, 12)]
        }
        let ivs = intervals
        let minor = ivs.contains(3)
        var tail = suffix
        if minor { n = n.lowercased().replacingOccurrences(of: "B", with: "b") }
        if suffix == "m" { tail = "" } else if suffix.hasPrefix("m"), !suffix.hasPrefix("maj") { tail = String(suffix.dropFirst()) }
        if suffix == "dim" { tail = "°" }
        return n + tail
    }

    /// Chord degree family of an interval: 0 root, 1 third (or sus), 2 fifth, 3 sixth/seventh, 4 ninth, 5 eleventh, 6 thirteenth.
    static func slot(_ iv: Int) -> Int {
        switch iv {
        case 0: 0
        case 1...5: 1
        case 6...8: 2
        case 9...11: 3
        case 12...15: 4
        case 16...18: 5
        default: 6
        }
    }

    /// Chord tone by musical number: 1, 3, 5, 7, 9… as semitones above the root.
    public func tone(number: Int) -> Int {
        let octave = (number - 1) / 7, n = (number - 1) % 7   // 0-based degree within an octave
        let ivs = intervals
        switch n {
        case 0: return octave * 12
        case 2: return (ivs.first { Chord.slot($0) == 1 } ?? 4) + octave * 12
        case 4: return (ivs.first { Chord.slot($0) == 2 } ?? 7) + octave * 12
        case 6: return (ivs.first { Chord.slot($0) == 3 && $0 != 9 } ?? (ivs.contains(3) ? 10 : (suffix == "" ? 11 : 10))) + octave * 12
        case 1: return (ivs.first { Chord.slot($0) == 4 } ?? 14) - 12 + octave * 12
        case 3: return (ivs.first { Chord.slot($0) == 5 } ?? 17) - 12 + octave * 12
        default: return (ivs.first { Chord.slot($0) == 6 } ?? 21) - 12 + octave * 12
        }
    }

    // MARK: Following a progression

    /// Moves a pitch written over `from` so it does the same job over `to`: roots stay roots, thirds stay thirds,
    /// passing notes land in the key. The whole line shifts together, so its contour survives.
    public static func follow(_ p: Int, from: Chord, to: Chord, key: Key) -> Int {
        if from == to { return p }
        var shift = mod(to.root - from.root, 12)
        if shift > 6 { shift -= 12 }
        let rel = mod(p - from.root, 12)
        if let iv1 = from.intervals.first(where: { mod($0, 12) == rel }) {
            let s = slot(iv1)
            if let iv2 = to.intervals.first(where: { slot($0) == s }) { return p + shift + (iv2 - iv1) }
        }
        let moved = p + shift
        let allowed = Set(to.pitchClasses).union(key.scale.steps.map { mod($0 + key.tonic, 12) })
        if allowed.contains(mod(moved, 12)) || !key.contains(p) { return moved }
        // Prefer the direction that avoids a semitone clash with a chord tone.
        for d in [-1, 1] where allowed.contains(mod(moved + d, 12)) { return moved + d }
        return moved
    }

    /// Moves a set of notes with the least motion: each lands on the nearest free chord tone.
    public static func followSmooth(_ notes: [Int], to: Chord) -> [Int] {
        var taken = Set<Int>(), out: [Int] = []
        let pcs = Set(to.pitchClasses)
        for p in notes {
            var best = p
            search: for d in 0...12 {
                for q in d == 0 ? [p] : [p - d, p + d] where pcs.contains(mod(q, 12)) && !taken.contains(q) { best = q; break search }
            }
            taken.insert(best); out.append(best)
        }
        return out
    }
}

// MARK: - Voicings

public enum Voicing: String, Codable, CaseIterable, Sendable {
    case close, open, shell, rootless, triad, power, wide
    public var title: String { rawValue.capitalized }

    func pitches(_ c: Chord, near center: Int) -> [Int] {
        let iv = c.intervals
        let third = iv.first { Chord.slot($0) == 1 }, fifth = iv.first { Chord.slot($0) == 2 } ?? 7
        let seventh = iv.first { Chord.slot($0) == 3 }, exts = iv.filter { Chord.slot($0) >= 4 }
        let shape: [Int]
        switch self {
        case .close: shape = iv
        case .open: shape = [0, fifth] + [third.map { $0 + 12 }, seventh.map { $0 + 12 }].compactMap { $0 } + exts.map { $0 + ($0 < 18 ? 12 : 0) }
        case .shell: shape = [0, third, seventh ?? fifth].compactMap { $0 }
        case .rootless: shape = [third, fifth, seventh ?? 12, exts.first ?? 14].compactMap { $0 }
        case .triad: shape = [0, third, fifth].compactMap { $0 }
        case .power: shape = [0, fifth, 12]
        case .wide: shape = [0, fifth, 12] + [third.map { $0 + 12 }, seventh.map { $0 + 12 }].compactMap { $0 } + exts.map { $0 + 12 }
        }
        var base = center - mod(center - c.root, 12)
        if center - base > 6 { base += 12 }
        return shape.map { $0 + base }.sorted()
    }

    /// Voices a whole progression so each chord moves as little as possible from the one before.
    public func voice(_ chords: [Chord], center: Int) -> [[Int]] {
        var out: [[Int]] = []
        for c in chords {
            let root = pitches(c, near: center)
            if self == .open || self == .wide || self == .power || self == .shell { out.append(root); continue }
            var best = root, bestCost = Double.infinity
            for inv in -root.count...root.count {
                var v = root
                if inv > 0 { for _ in 0..<inv { let f = v.removeFirst(); v.append(f + 12) } }
                if inv < 0 { for _ in 0..<(-inv) { let l = v.removeLast(); v.insert(l - 12, at: 0) } }
                v.sort()
                let mean = Double(v.reduce(0, +)) / Double(v.count)
                var cost = abs(mean - Double(center) - 3) * 0.35
                if let prev = out.last {
                    for n in v { cost += Double(prev.map { abs($0 - n) }.min() ?? 0) / Double(v.count) * 2 }
                } else { cost += Double(abs(inv)) * 0.5 }
                if cost < bestCost { bestCost = cost; best = v }
            }
            out.append(best)
        }
        return out
    }
}

// MARK: - Progressions

public enum Progression {
    /// "Am7 | F  C/E | G" — bars split by |, chords share their bar evenly. "%" repeats the bar before.
    public static func parse(_ text: String, barLength: Double) -> [ChordEvent]? {
        var out: [ChordEvent] = [], beat = 0.0
        var bars = text.split(separator: "|", omittingEmptySubsequences: false).map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        if bars.count == 1 { bars = bars[0].map { [$0] } }   // no bar lines: one chord per bar
        while bars.first?.isEmpty == true { bars.removeFirst() }
        while bars.last?.isEmpty == true { bars.removeLast() }
        guard !bars.isEmpty else { return [] }
        for bar in bars {
            let slot = barLength / Double(max(bar.count, 1))
            for (i, tok) in bar.enumerated() where tok != "%" && tok != "." {
                guard let c = Chord.parse(tok) else { return nil }
                out.append(ChordEvent(beat: beat + Double(i) * slot, chord: c))
            }
            beat += barLength
        }
        return out
    }
    public static func format(_ chords: [ChordEvent], barLength: Double, length: Double, flats: Bool) -> String {
        let bars = max(1, Int((length / barLength).rounded(.up)))
        return (0..<bars).map { b in
            let lo = Double(b) * barLength
            let inBar = chords.filter { $0.beat >= lo - 1e-6 && $0.beat < lo + barLength - 1e-6 }
            if inBar.isEmpty { return "%" }
            // Pick the coarsest even division that places every chord.
            for n in [1, 2, 3, 4, 6, 8] {
                let slot = barLength / Double(n)
                var cells = Array(repeating: ".", count: n), ok = true
                for c in inBar {
                    let i = Int(((c.beat - lo) / slot).rounded())
                    if i < n, abs(lo + Double(i) * slot - c.beat) < 1e-3 { cells[i] = c.chord.symbol(flats: flats) } else { ok = false }
                }
                if ok { return cells.joined(separator: " ") }
            }
            return inBar.map { $0.chord.symbol(flats: flats) }.joined(separator: " ")
        }.joined(separator: " | ")
    }
    /// Chords that work well next, best first: functional moves, then borrowed colours.
    public static func suggestions(after chord: Chord?, key: Key) -> [Chord] {
        let d = key.diatonicChords(sevenths: chord.map { $0.intervals.count > 3 } ?? false)
        guard let chord, let i = d.firstIndex(where: { $0.root == chord.root }) else { return d }
        let next: [[Int]] = [[3, 4, 5, 1], [4, 6, 0], [5, 3, 1], [4, 0, 1, 5], [0, 5, 3], [3, 1, 4, 2], [0, 2, 5]]
        var out = next[i].map { d[$0] }
        let t = key.tonic
        let borrowed = key.scale.isMinorish
            ? [Chord(root: t + 7, suffix: "7"), Chord(root: t + 5), Chord(root: t + 1), Chord(root: t + 2, suffix: "m7b5")]
            : [Chord(root: t + 5, suffix: "m"), Chord(root: t + 10), Chord(root: t + 8), Chord(root: t + 4, suffix: "7"), Chord(root: t + 2, suffix: "7")]
        out += borrowed + d
        var seen = Set<Chord>([chord])
        return out.filter { seen.insert($0).inserted }
    }
}
