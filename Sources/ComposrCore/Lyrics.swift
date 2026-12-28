import Foundation

/// Counting syllables and hearing rhymes, by ear rather than by dictionary, so it works for any language written with vowels.
public enum Lyrics {
    private static let vowels = Set("aeiouyäöüáàâãéèêëíìîïóòôõúùûýæœø")
    public static func isHeading(_ l: String) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("[") && t.hasSuffix("]")
    }
    static func plain(_ w: Substring) -> [Character] { w.lowercased().filter { $0.isLetter }.map { $0 } }

    /// Whether a letter is a vowel where it stands. A y before a vowel is a consonant, like in "you".
    static func sounds(_ c: [Character], _ i: Int) -> Bool {
        vowels.contains(c[i]) && !(c[i] == "y" && i + 1 < c.count && vowels.contains(c[i + 1]) && (i == 0 || !vowels.contains(c[i - 1])))
    }
    public static func syllables(inWord w: Substring) -> Int {
        let c = plain(w)
        guard !c.isEmpty else { return w.contains(where: \.isNumber) ? 1 : 0 }
        var n = 0
        var was = false
        for i in c.indices {
            let v = sounds(c, i)
            if v && !was { n += 1 }
            was = v
        }
        let s = String(c)
        // English silent endings: "make", "moved", "times", but not "table", "wanted" or "roses".
        if n > 1, s.hasSuffix("e"), !s.hasSuffix("le"), c.count > 2, !vowels.contains(c[c.count - 2]),
            s.unicodeScalars.allSatisfy(\.isASCII), silent(s)
        {
            n -= 1
        } else if n > 1, s.hasSuffix("ed"), c.count > 3, !["t", "d"].contains(c[c.count - 3]), !vowels.contains(c[c.count - 3]) {
            n -= 1
        } else if n > 1, s.hasSuffix("es"), c.count > 3, !["s", "z", "x", "h", "c", "g"].contains(c[c.count - 3]),
            !vowels.contains(c[c.count - 3]), !s.hasSuffix("les")
        {
            n -= 1
        }
        return max(1, n)
    }
    /// German endings like "Liebe" and "Straße" are spoken; English ones like "love" aren't. The letters before them tell most of them apart.
    private static func silent(_ s: String) -> Bool {
        let b = String(s.dropLast())
        return ![
            "ieb", "abb", "itt", "utt", "ass", "all", "ann", "onn", "ück", "ag", "eg", "ied", "eid", "eud", "und", "ind", "and", "ang",
            "ung", "ing", "ich", "ach", "och", "uch", "sch", "eh", "uh", "oh", "ah", "agg", "eck", "ück",
        ].contains { b.hasSuffix($0) }
            || ["change", "strange", "range", "orange", "hinge", "stage", "page", "cage", "rage", "age", "ache"].contains(s)
    }
    public static func syllables(_ line: String) -> Int {
        let line = words(line)
        return isHeading(line)
            ? 0
            : line.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "–" || $0 == "/" }).reduce(0) {
                $0 + syllables(inWord: $1)
            }
    }

    /// The sound a line ends on: from the last stressed-looking vowel to the end, spelled roughly the way it's said.
    static func ending(_ line: String) -> String? {
        guard !isHeading(line), let w = line.split(whereSeparator: { !$0.isLetter && $0 != "'" }).last else { return nil }
        var s = String(plain(w))
        guard !s.isEmpty else { return nil }
        for (a, b) in [
            ("ight", "ite"), ("eigh", "ay"), ("ough", "o"), ("tion", "shun"), ("ph", "f"), ("ck", "k"), ("ea", "ee"), ("ie", "ee"),
            ("ei", "ai"), ("ey", "ay"), ("oa", "o"), ("ow", "o"), ("ew", "oo"), ("ue", "oo"), ("äu", "oi"), ("eu", "oi"), ("ß", "ss"),
            ("dt", "t"), ("th", "t"), ("wh", "w"), ("kn", "n"),
        ] { s = s.replacingOccurrences(of: a, with: b) }
        var c = Array(s)
        if c.count > 2, c.last == "e", !vowels.contains(c[c.count - 2]) { c.removeLast() }
        if c.last == "s", c.count > 3 { c.removeLast() }
        guard let v = c.lastIndex(where: { vowels.contains($0) }) else { return nil }
        var i = v
        while i > 0, vowels.contains(c[i - 1]) { i -= 1 }
        return String(c[i...]).replacingOccurrences(of: "y", with: "i")
    }
    /// Which lines rhyme with each other: the same number for every line of a group, nil for lines on their own. A blank line starts afresh.
    public static func rhymes(_ lines: [String]) -> [Int?] {
        var out = [Int?](repeating: nil, count: lines.count)
        var next = 0
        var seen: [(String, Int, Int?)] = []
        for (i, raw) in lines.enumerated() {
            let l = words(raw)
            if l.isEmpty, !raw.isEmpty { continue }  // only a place in the song
            if l.trimmingCharacters(in: .whitespaces).isEmpty || isHeading(l) {
                seen = []
                continue
            }
            guard let e = ending(l) else { continue }
            if let k = seen.lastIndex(where: { near($0.0, e) }) {
                let g = seen[k].2 ?? next
                if seen[k].2 == nil {
                    next += 1
                    seen[k].2 = g
                    out[seen[k].1] = g
                }
                out[i] = g
                seen.append((e, i, g))
            } else {
                seen.append((e, i, nil))
            }
        }
        return out
    }
    static func near(_ a: String, _ b: String) -> Bool {
        a == b || (a.count > 1 && b.count > 1 && a.first == b.first && a.last == b.last && abs(a.count - b.count) <= 1)
    }
}
