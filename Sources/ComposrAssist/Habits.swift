import ComposrCore
import Foundation

/// The rhythm a language model reaches for in every song when nothing better comes to mind, whatever the style.
/// Judged from the part alone. It used to be held against the last ten songs too, but then songs nobody was talking about decided what a new one could sound like.
enum Habits {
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
    /// What to say when a part does little else, or nil.
    static func stale(_ n: [GridNote], bars: Int, bar: Double) -> String? {
        let all = shapes(n, bars: bars, bar: bar).filter { !$0.isEmpty }
        guard !all.isEmpty, all.filter({ $0 == crutch }).count * 2 >= all.count else { return nil }
        let at = crutch.map { Notation.short(Double($0) / 4 + 1) }.joined(separator: ", ")
        return
            "strikes on \(at) in every bar, the rhythm that turns up whenever nobody has thought of one. Find it a rhythm of its own: sing it first, leave a real gap, start off the beat or hold a note, and let the second bar answer the first."
    }
    /// An even broken chord that climbs and falls through its notes, bar after bar: a music box, a castle in a video game. What makes a riff is a note that comes back and a rhythm that isn't even.
    static func climbs(_ n: [GridNote], bars: Int, bar: Double) -> String? {
        var even = 0
        var full = 0
        for b in 0..<max(1, bars) {
            let x = n.filter { $0.time >= Double(b) * bar - 0.06 && $0.time < Double(b + 1) * bar - 0.06 }.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
            guard x.count >= 6 else { continue }
            full += 1
            let gaps = zip(x, x.dropFirst()).map { $1.time - $0.time }
            guard let g = gaps.first, g > 0.2, gaps.allSatisfy({ abs($0 - g) < 0.05 }) else { continue }
            let steps = zip(x, x.dropFirst()).map { $1.pitch - $0.pitch }
            let wide = steps.filter { (3...9).contains(abs($0)) }.count
            let turns = zip(steps, steps.dropFirst()).filter { $0 * $1 < 0 }.count
            // One note that keeps coming back is the opposite of this, however even it is.
            let often = Dictionary(grouping: x, by: \.pitch).values.map(\.count).max() ?? 0
            if wide * 4 >= steps.count * 3, turns * 4 <= steps.count, often * 5 <= x.count * 2 { even += 1 }
        }
        guard full >= 2, even * 4 >= full * 3 else { return nil }
        return
            "is an even broken chord, up and down through its notes in every bar. That's how a music box or a castle in a video game sounds, whatever drums are under it. In trance or a ballad it can be right. For anything built on a riff, let one note come back again and again, move the low note under it, and break the even rhythm."
    }
}
