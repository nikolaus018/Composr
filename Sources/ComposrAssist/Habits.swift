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
}
