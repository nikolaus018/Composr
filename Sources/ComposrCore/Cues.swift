import Foundation

/// When each line of the lyrics is sung. A line starts with its place in the song, like "▸17.3 walking home": bar 17, beat 3.
/// It's part of the words, so it moves with a line, survives editing, and can be typed by hand.
extension Lyrics {
    public struct Cue: Equatable, Sendable {
        public var line: Int, beat: Double
        public init(line: Int, beat: Double) {
            self.line = line
            self.beat = beat
        }
    }
    nonisolated(unsafe) private static let mark =
        #/^\s*[▸►@]\s*(?:bar\s*)?(\d+)(?:(?:[.:]|,?\s*beat\s*)(\d+(?:\.\d+)?))?(?:\s*·\s*\d+:\d+)?\s*(.*)$/#
    /// The place a line names, and the words after it.
    public static func cue(_ l: String, _ grid: BarLines) -> (beat: Double, words: String)? {
        guard let m = l.wholeMatch(of: mark), let n = Int(m.1), n >= 1 else { return nil }
        let b = m.2.flatMap { Double($0) } ?? 1
        return (grid.beat(Double(n - 1)) + max(0, b - 1), String(m.3))
    }
    /// A line without its place: what's sung.
    public static func words(_ l: String) -> String { l.wholeMatch(of: mark).map { String($0.3) } ?? l }
    /// Every line that has a place, in the order they're written. A place on a line of its own belongs to the words under it.
    public static func cues(_ text: String, _ grid: BarLines) -> [Cue] {
        var o: [Cue] = []
        var next: Double?
        for (i, l) in text.components(separatedBy: "\n").enumerated() {
            if let c = cue(l, grid) {
                if c.words.isEmpty {
                    next = c.beat
                } else {
                    o.append(Cue(line: i, beat: c.beat))
                    next = nil
                }
            } else if let b = next, !isHeading(l), !l.trimmingCharacters(in: .whitespaces).isEmpty {
                o.append(Cue(line: i, beat: b))
                next = nil
            }
        }
        return o
    }
    static func written(_ beat: Double, _ grid: BarLines) -> String {
        let n = Int((grid.number(beat) + 1e-6).rounded(.down))
        let b = ((beat - grid.beat(Double(n)) + 1) * 100).rounded() / 100
        return "▸\(n + 1).\(b == b.rounded() ? String(Int(b)) : String(format: "%g", b))"
    }
    /// Gives lines a place, or takes it away with nil. Lines count as they are in `text`. Places on lines of their own move to the words they belong to.
    public static func setting(_ new: [Int: Double?], in text: String, _ grid: BarLines) -> String {
        let lines = text.components(separatedBy: "\n")
        var at = Dictionary(uniqueKeysWithValues: cues(text, grid).map { ($0.line, $0.beat) })
        for (i, b) in new { at[i] = b }
        return lines.enumerated().compactMap { i, l -> String? in
            if let c = cue(l, grid), c.words.isEmpty { return nil }
            let w = words(l)
            return at[i].map { "\(written($0, grid)) \(w)" } ?? w
        }.joined(separator: "\n")
    }
}
