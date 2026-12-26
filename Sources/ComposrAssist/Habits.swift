import ComposrCore
import Foundation

/// What assistants wrote in the last few songs, so they notice when they're doing the same thing again.
/// Left alone, a language model reaches for the same bouncing rhythm in every song, whatever the style.
public struct Habits: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var song: String, at: Date, rhythms: [[Int]], chords: String, sounds: [String]
    }
    public var songs: [Entry] = []
    public init() {}

    /// 1, 1.75, 2.5, 3, 3.75, 4.5: right in a dancehall bass now and then, but it came up in four of six very different beats.
    static let crutch = [0, 3, 6, 8, 11, 14]
    /// The sixteenths a part strikes on, bar by bar. Plain eighths and long notes belong to everybody.
    static func shapes(_ n: [GridNote], bars: Int, bar: Double) -> [[Int]] {
        (0..<max(1, bars)).map { b in
            Set(
                n.filter { $0.time >= Double(b) * bar - 0.06 && $0.time < Double(b + 1) * bar - 0.06 }.map {
                    Int((($0.time - Double(b) * bar) * 4).rounded())
                }
            ).sorted()
        }
    }
    static func own(_ x: [Int]) -> Bool { x.count > 3 && x.contains { $0 % 2 == 1 } }
    /// What to say when a part repeats an old rhythm, or nil when it's fresh.
    func again(_ n: [GridNote], bars: Int, bar: Double, not here: String) -> String? {
        let all = Habits.shapes(n, bars: bars, bar: bar).filter { !$0.isEmpty }
        let x = all.filter(Habits.own)
        guard x.count * 2 >= all.count, !x.isEmpty else { return nil }
        func say(_ s: [Int]) -> String { s.map { Notation.short(Double($0) / 4 + 1) }.joined(separator: ", ") }
        let use =
            "Find it a rhythm of its own: sing it first, leave a real gap, start off the beat or hold a note, and let the second bar answer the first."
        if x.filter({ $0 == Habits.crutch }).count * 2 >= all.count {
            return "strikes on \(say(Habits.crutch)) in every bar, the rhythm that turns up whenever nobody has thought of one. \(use)"
        }
        guard let top = Dictionary(grouping: x, by: { $0 }).max(by: { ($0.value.count, $1.key.count) < ($1.value.count, $0.key.count) }),
            top.value.count * 2 >= all.count, let o = songs.last(where: { $0.song != here && $0.rhythms.contains(top.key) })
        else { return nil }
        return "has the same rhythm as a part in \"\(o.song)\" (\(say(top.key))). \(use)"
    }
    /// Takes down what a song is made of. Only the newest ten count: nobody remembers further back.
    public mutating func note(_ s: Song) {
        var r: [[Int]] = []
        var many: [[Int]: Int] = [:]
        let bar = s.barLength
        for sec in s.sections {
            for l in Critic.lines(s, sec) where !l.bass {
                for x in Habits.shapes(l.notes, bars: sec.bars, bar: bar) where Habits.own(x) { many[x, default: 0] += 1 }
            }
        }
        r = many.filter { $0.value > 1 }.sorted { ($0.value, $1.key.count) > ($1.value, $0.key.count) }.prefix(6).map(\.key)
        let c =
            s.sections.filter { x in !s.forVoices(x) || s.sections.count == 1 }.max { $0.chords.count < $1.chords.count }.map { x in
                Describe.brief(Progression.format(x.chords, barLength: bar, length: s.length(of: x), flats: s.key.prefersFlats))
            } ?? ""
        let sounds = s.parts.compactMap { $0.sound?.preset }
        guard !sounds.isEmpty, !r.isEmpty || !c.isEmpty else { return }
        let keep = songs.first { $0.song == s.name }
        songs.removeAll { $0.song == s.name }
        songs.append(
            Entry(
                song: s.name, at: keep?.at ?? Date(), rhythms: r, chords: c.isEmpty ? "" : "\(c) in \(s.key.name)",
                sounds: Array(sounds.prefix(8))))
        songs = Array(songs.sorted { $0.at < $1.at }.suffix(10))
    }
    /// For an assistant about to start something new.
    public var text: String? {
        let l = songs.suffix(5).reversed().map { e in
            "- \(e.song): "
                + [
                    e.chords.count > 160 ? Describe.brief(e.chords) : e.chords,
                    e.rhythms.first.map { "rhythm on " + $0.map { Notation.short(Double($0) / 4 + 1) }.joined(separator: ", ") } ?? "",
                    e.sounds.joined(separator: ", "),
                ].filter { !$0.isEmpty }.joined(separator: "; ")
        }
        return l.isEmpty ? nil : "Your last beats, so this one doesn't come out the same:\n" + l.joined(separator: "\n")
    }
}
