import Foundation

/// Notes as text, so a line can be typed and edited like code.
///
///     c4 eb g        pitches; without an octave, the nearest to the previous note
///     [c eb g]       played together
///     .              rest
///     1 5 8          tones of the current chord (1 root, 3 third…), "-1" one octave lower
///     {Am7}          a chord by name
///     c4' c4_ c4~    short, legato, let ring;   c4! accent;   c4*4 repeats
public enum NoteText {
    public struct Failure: Error, Equatable { public var token: String }

    public static func parse(_ text: String, chord: Chord?, start: Int = 60) -> Result<[NoteStep], Failure> {
        var steps: [NoteStep] = [], last = start
        var tokens: [String] = [], cur = "", depth = 0
        for c in text {
            if c == "[" || c == "{" { depth += 1 }
            if c == "]" || c == "}" { depth -= 1 }
            if (c.isWhitespace || c == ",") && depth == 0 { if !cur.isEmpty { tokens.append(cur); cur = "" } } else { cur.append(c) }
        }
        if !cur.isEmpty { tokens.append(cur) }

        func pitch(_ tok: String) -> Int? {
            let ch = Array(tok)
            if let n = Int(tok), n != 0, abs(n) <= 21 {
                guard let chord else { return nil }
                let anchor = start - mod(start - chord.root, 12)
                return anchor + chord.tone(number: abs(n)) - (n < 0 ? 12 : 0)
            }
            guard let (pc, used) = Pitch.parseClass(ch) else { return nil }
            if used == ch.count {
                var p = last - mod(last - pc, 12)
                if last - p > 6 { p += 12 }
                return p
            }
            guard let oct = Int(String(ch[used...])), (-1...9).contains(oct) else { return nil }
            // Accidentals can cross the octave line: Cb4 is B3.
            let natural = Pitch.letters[Character(ch[0].lowercased())]!
            let shift = ch[1..<used].reduce(0) { $0 + ($1 == "#" || $1 == "♯" ? 1 : -1) }
            let m = (oct + 1) * 12 + natural + shift
            return (0...127).contains(m) ? m : nil
        }

        for tok in tokens {
            var body = tok, times = 1, art: Articulation?, accent = false
            if let star = body.lastIndex(of: "*"), let n = Int(body[body.index(after: star)...]), (1...64).contains(n) { times = n; body = String(body[..<star]) }
            suffix: while let l = body.last, body.count > 1 {
                switch l {
                case "'": art = Articulation(.short)
                case "_": art = Articulation(.legato)
                case "~": art = Articulation(.ring)
                case "!": accent = true
                default: break suffix
                }
                body.removeLast()
            }
            var step: NoteStep
            if body == "." || body == "r" { step = NoteStep([], over: chord) } else if body.hasPrefix("{"), body.hasSuffix("}") {
                guard let c = Chord.parse(String(body.dropFirst().dropLast())) else { return .failure(Failure(token: tok)) }
                step = NoteStep(Voicing.close.voice([c], center: last)[0], over: c)
            } else if body.hasPrefix("["), body.hasSuffix("]") {
                var ps: [Int] = []
                for t in body.dropFirst().dropLast().split(whereSeparator: { $0.isWhitespace || $0 == "," }) {
                    guard let p = pitch(String(t)) else { return .failure(Failure(token: String(t))) }
                    ps.append(p); last = p
                }
                if let f = ps.first { last = f }
                step = NoteStep(ps, over: chord)
            } else {
                guard let p = pitch(body) else { return .failure(Failure(token: tok)) }
                last = p
                step = NoteStep([p], over: chord)
            }
            step.articulation = art; step.accent = accent
            steps += Array(repeating: step, count: times)
        }
        return .success(steps)
    }

    public static func format(_ steps: [NoteStep], flats: Bool = false) -> String {
        steps.map { s in
            var t: String
            if s.isRest { t = "." } else if s.notes.count == 1 { t = Pitch.name(s.notes[0].pitch, flats: flats).lowercased() } else {
                t = "[" + s.notes.map { Pitch.name($0.pitch, flats: flats).lowercased() }.joined(separator: " ") + "]"
            }
            switch s.articulation?.style { case .short: t += "'"; case .legato: t += "_"; case .ring: t += "~"; default: break }
            return s.accent ? t + "!" : t
        }.joined(separator: " ")
    }

    /// Re-reads edited text while keeping everything text can't show (original chord, rolled offsets, velocities) for unchanged steps.
    public static func merge(_ new: [NoteStep], into old: [NoteStep]) -> [NoteStep] {
        let diff = new.map(\.key).difference(from: old.map(\.key))
        var result = old.map(Optional.some)
        for c in diff { if case .remove(let i, _, _) = c { result[i] = nil } }
        var kept = result.compactMap { $0 }
        for c in diff { if case .insert(let i, _, _) = c { kept.insert(new[i], at: i) } }
        return kept
    }
}
private extension NoteStep {
    var key: String { NoteText.format([self]) }
}
