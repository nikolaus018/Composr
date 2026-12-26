import Foundation

/// Hands-on edits to a recording. Times are in beats from the clip's start unless noted.
extension AudioClip {
    private var secondsPerBeat: Double { 60 / tempo }

    /// Moves the left edge by `d` beats without moving the sound. Every take, join and tuned note stays where it was heard.
    public mutating func trimStart(by d: Double) {
        let room = max(0, takes.map(\.offset).min() ?? 0) / secondsPerBeat
        let d = min(length - 0.05, max(-room, -start, d))
        guard abs(d) > 1e-9 else { return }
        start += d
        length -= d
        for i in takes.indices { takes[i].offset += d * secondsPerBeat }
        comp = comp.map { CompSpan(start: $0.start - d, take: $0.take) }
        while comp.count > 1, comp[1].start <= 1e-6 { comp.removeFirst() }
        if !comp.isEmpty { comp[0].start = 0 }
        for i in tuning.edits.indices { tuning.edits[i].time -= d * secondsPerBeat }
        tuning.edits.removeAll { $0.time < -0.05 }
        harmonies?.shift(-d)
    }
    /// Moves the right edge, never past the end of the recording. `seconds` is how much each file holds.
    public mutating func trimEnd(to l: Double, seconds: [ID: Double] = [:]) {
        let most = takes.compactMap { t in seconds[t.file].map { ($0 - t.offset) / secondsPerBeat } }.max() ?? .infinity
        length = max(0.05, min(l, most))
        comp = comp.enumerated().filter { $0.offset == 0 || $0.element.start < length - 0.01 }.map(\.element)
        let end = length * secondsPerBeat
        tuning.edits.removeAll { $0.time > end }
    }
    /// The tempo the recording was really made at. It lasts as long as before, so everything counted in beats moves along.
    public mutating func madeAt(_ bpm: Double) {
        let k = bpm / tempo
        length *= k
        comp = comp.map { CompSpan(start: $0.start * k, take: $0.take) }
        if let only = harmonies?.only { harmonies?.only = only.map { Harmonies.Stretch($0.from * k, $0.to * k) } }
        tempo = bpm
    }
    /// The clip with a stretch taken out: what's left before it and after it.
    public func cutting(_ lo: Double, _ hi: Double) -> [AudioClip] {
        var out: [AudioClip] = []
        if lo > 0.05 {
            var a = self
            a.trimEnd(to: lo)
            a.fadeOut = 0.01
            out.append(a)
        }
        if hi < length - 0.05 {
            var b = self
            b.trimStart(by: max(0, hi))
            b.fadeIn = 0.01
            if !out.isEmpty { b.id = newID() }
            out.append(b)
        }
        return out
    }
    /// Moves the point where one take hands over to the next.
    public mutating func moveJoin(_ i: Int, to b: Double) {
        guard i > 0, comp.indices.contains(i) else { return }
        let hi = i + 1 < comp.count ? comp[i + 1].start : length
        comp[i].start = min(hi - 0.05, max(comp[i - 1].start + 0.05, b))
    }
    /// The number for a take sung now. Counting what's there isn't enough: a take moved away leaves a gap, and two would share a name.
    public var nextTake: Int {
        max(takes.count, takes.compactMap { $0.name.hasPrefix("Take ") ? Int($0.name.dropFirst(5)) : nil }.max() ?? 0) + 1
    }
    /// Songs saved with two takes of one name: the later one gets a number of its own, so each can be asked for.
    public mutating func numberTakes() {
        var used = Set<String>()
        for i in takes.indices where !used.insert(takes[i].name).inserted {
            takes[i].name = "Take \(nextTake)"
            used.insert(takes[i].name)
        }
        sortTakes()
    }
    /// In the order they were sung, also when one went to another channel and came back.
    public mutating func sortTakes() {
        let n = takes.map { $0.name.hasPrefix("Take ") ? Int($0.name.dropFirst(5)) : nil }
        if n.allSatisfy({ $0 != nil }) {
            takes = zip(takes, n).enumerated().sorted { ($0.element.1!, $0.offset) < ($1.element.1!, $1.offset) }.map(\.element.0)
        }
    }
    /// Sung or played here, not brought in from a file.
    public var recorded: Bool { stretch == .voice && takes.contains { $0.name.hasPrefix("Take ") } }
    public mutating func removeTake(_ id: ID) {
        guard takes.count > 1 else { return }
        takes.removeAll { $0.id == id }
        comp.removeAll { $0.take == id }
        tuning.edits.removeAll { $0.take == id }
        if comp.isEmpty { comp = [CompSpan(start: 0, take: takes.last!.id)] } else { comp[0].start = 0 }
    }
}

extension Song {
    mutating func numberTakes() {
        for i in sections.indices {
            for k in Array(sections[i].parts.keys) {
                for n in sections[i].parts[k]!.clips.indices {
                    sections[i].parts[k]!.clips[n].numberTakes()
                    sections[i].parts[k]!.clips[n].claimPins()
                }
            }
        }
        nameClips()
    }
    /// A recording is called what its channel is called, also after the channel got another name.
    mutating func nameClips() {
        let names = Dictionary(tracks.filter { $0.kind == .audio }.map { ($0.id, $0.name) }) { a, _ in a }
        for i in sections.indices {
            for (t, n) in names {
                guard let c = sections[i].parts[t]?.clips, c.contains(where: { $0.recorded && $0.name != n }) else { continue }
                for k in c.indices where c[k].recorded { sections[i].parts[t]!.clips[k].name = n }
            }
        }
    }
}

extension Array where Element == AutomationPoint {
    /// Drops points a straight line would pass through anyway, so a hand-drawn curve stays easy to edit.
    public func simplified(_ e: Double = 0.012, beatScale k: Double = 0.1) -> [AutomationPoint] {
        guard count > 2 else { return self }
        let a = self[0]
        let b = self[count - 1]
        let dx = (b.beat - a.beat) * k
        let dy = b.value - a.value
        let n = Swift.max(1e-9, (dx * dx + dy * dy).squareRoot())
        var far = 0.0
        var at = 0
        for i in 1..<count - 1 {
            let d = abs(dy * (self[i].beat - a.beat) * k - dx * (self[i].value - a.value)) / n
            if d > far {
                far = d
                at = i
            }
        }
        return far <= e
            ? [a, b] : Array(Array(self[0...at]).simplified(e, beatScale: k).dropLast()) + Array(self[at...]).simplified(e, beatScale: k)
    }
}
