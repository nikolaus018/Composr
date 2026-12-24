import Foundation

/// Hands-on edits to a recording. Times are in beats from the clip's start unless noted.
public extension AudioClip {
    private var secondsPerBeat: Double { 60 / tempo }

    /// Moves the left edge by `d` beats without moving the sound. Every take, join and tuned note stays where it was heard.
    mutating func trimStart(by d: Double) {
        let room = max(0, takes.map(\.offset).min() ?? 0) / secondsPerBeat, d = min(length - 0.05, max(-room, -start, d)); guard abs(d) > 1e-9 else { return }
        start += d; length -= d
        for i in takes.indices { takes[i].offset += d * secondsPerBeat }
        comp = comp.map { CompSpan(start: $0.start - d, take: $0.take) }
        while comp.count > 1, comp[1].start <= 1e-6 { comp.removeFirst() }
        if !comp.isEmpty { comp[0].start = 0 }
        for i in tuning.edits.indices { tuning.edits[i].time -= d * secondsPerBeat }
        tuning.edits.removeAll { $0.time < -0.05 }
    }
    /// Moves the right edge, never past the end of the recording. `seconds` is how much each file holds.
    mutating func trimEnd(to l: Double, seconds: [ID: Double] = [:]) {
        let most = takes.compactMap { t in seconds[t.file].map { ($0 - t.offset) / secondsPerBeat } }.max() ?? .infinity
        length = max(0.05, min(l, most)); comp = comp.enumerated().filter { $0.offset == 0 || $0.element.start < length - 0.01 }.map(\.element)
        let end = length * secondsPerBeat; tuning.edits.removeAll { $0.time > end }
    }
    /// The clip with a stretch taken out: what's left before it and after it.
    func cutting(_ lo: Double, _ hi: Double) -> [AudioClip] {
        var out: [AudioClip] = []
        if lo > 0.05 { var a = self; a.trimEnd(to: lo); a.fadeOut = 0.01; out.append(a) }
        if hi < length - 0.05 { var b = self; b.trimStart(by: max(0, hi)); b.fadeIn = 0.01; if !out.isEmpty { b.id = newID() }; out.append(b) }
        return out
    }
    /// Moves the point where one take hands over to the next.
    mutating func moveJoin(_ i: Int, to b: Double) {
        guard i > 0, comp.indices.contains(i) else { return }
        let hi = i + 1 < comp.count ? comp[i + 1].start : length; comp[i].start = min(hi - 0.05, max(comp[i - 1].start + 0.05, b))
    }
    mutating func removeTake(_ id: ID) {
        guard takes.count > 1 else { return }; takes.removeAll { $0.id == id }; comp.removeAll { $0.take == id }
        if comp.isEmpty { comp = [CompSpan(start: 0, take: takes.last!.id)] } else { comp[0].start = 0 }
    }
}

public extension Array where Element == AutomationPoint {
    /// Drops points a straight line would pass through anyway, so a hand-drawn curve stays easy to edit.
    func simplified(_ e: Double = 0.012, beatScale k: Double = 0.1) -> [AutomationPoint] {
        guard count > 2 else { return self }
        let a = self[0], b = self[count - 1], dx = (b.beat - a.beat) * k, dy = b.value - a.value, n = Swift.max(1e-9, (dx * dx + dy * dy).squareRoot())
        var far = 0.0, at = 0
        for i in 1..<count - 1 { let d = abs(dy * (self[i].beat - a.beat) * k - dx * (self[i].value - a.value)) / n; if d > far { far = d; at = i } }
        return far <= e ? [a, b] : Array(Array(self[0...at]).simplified(e, beatScale: k).dropLast()) + Array(self[at...]).simplified(e, beatScale: k)
    }
}
