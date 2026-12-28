import Foundation

/// How a fade gets louder.
public enum FadeCurve: String, Codable, CaseIterable, Sendable {
    /// Two recordings that hand over to each other, together as loud as one. Set by itself where they overlap.
    case cross
    case slow, fast, smooth
    public var title: String {
        switch self {
        case .cross: "Crossfade"
        case .slow: "Slow Start"
        case .fast: "Fast Start"
        case .smooth: "S-Curve"
        }
    }
    /// How loud it is at a point of the fade, both from 0 to 1. Without a curve it's a straight line.
    public static func gain(_ x: Double, _ c: FadeCurve?) -> Double {
        let x = min(1, max(0, x))
        switch c {
        case nil: return x
        case .cross: return sin(x * .pi / 2)
        case .slow: return x * x
        case .fast: return 1 - (1 - x) * (1 - x)
        case .smooth: return x * x * (3 - 2 * x)
        }
    }
}

extension AudioClip {
    public var end: Double { start + length }
    /// Seconds into the recording as it lies in its file, for a moment that's heard. `bend` is handed in, because it's asked for every point of a waveform.
    public func source(_ heard: Double, _ bend: Bend) -> Double {
        let s = bend.isStraight ? heard : bend.sung(heard)
        return backwards == true ? seconds - s : s
    }
    /// Plays it from the end to the start, or the right way round again.
    public mutating func reverse() {
        backwards = backwards == true ? nil : true
        // Where notes were moved or tuned belongs to the other direction.
        timing = nil
        tuning.edits = []
        // What was made louder, softened or repaired is a spot in the sound, and that's at the other end now.
        let all = seconds
        levels = levels?.map { $0.at(all - $0.to, all - $0.from, take: $0.take) }.sorted { $0.from < $1.from }
        swap(&fadeInCurve, &fadeOutCurve)
        (fadeIn, fadeOut) = (fadeOut, fadeIn)
    }
}

extension Array where Element == AudioClip {
    /// Recordings that overlap hand over to each other. Only where one of them was just moved: two that were laid over each other on purpose stay as they are.
    public func crossed(_ moved: ID) -> [AudioClip] {
        var o = self
        guard let k = o.firstIndex(where: { $0.id == moved }) else { return self }
        /// What reaches into the front or the end of a recording without covering it.
        func meets(_ i: Int, front: Bool) -> Int? {
            let c = o[i]
            return o.indices.filter { j in
                let d = o[j]
                return j != i
                    && (front
                        ? d.start < c.start - 1e-6 && d.end > c.start + 1e-6 && d.end < c.end - 1e-6
                        : d.start > c.start + 1e-6 && d.start < c.end - 1e-6 && d.end > c.end + 1e-6)
            }.max { front ? o[$0].end < o[$1].end : o[$0].start > o[$1].start }
        }
        for i in o.indices {
            let front = meets(i, front: true)
            let back = meets(i, front: false)
            guard i == k || front == k || back == k || o[i].fadeInCurve == .cross || o[i].fadeOutCurve == .cross else { continue }
            let per = 60 / o[i].tempo
            if let j = front, i == k || j == k || o[i].fadeInCurve == .cross {
                o[i].fadeIn = (o[j].end - o[i].start) * per
                o[i].fadeInCurve = .cross
            } else if front == nil, o[i].fadeInCurve == .cross {
                o[i].fadeIn = 0.005
                o[i].fadeInCurve = nil
            }
            if let j = back, i == k || j == k || o[i].fadeOutCurve == .cross {
                o[i].fadeOut = (o[i].end - o[j].start) * per
                o[i].fadeOutCurve = .cross
            } else if back == nil, o[i].fadeOutCurve == .cross {
                o[i].fadeOut = 0.01
                o[i].fadeOutCurve = nil
            }
        }
        return o
    }
}

extension AudioClip {
    /// One recording for each of these stretches, in beats from its start. What lies between them goes.
    public func split(into p: [ClosedRange<Double>]) -> [AudioClip] {
        p.enumerated().map { i, r in
            var c = self
            c.trimEnd(to: r.upperBound)
            c.trimStart(by: r.lowerBound)
            c.fadeIn = max(0.005, i == 0 ? fadeIn : 0)
            c.fadeOut = max(0.02, i == p.count - 1 ? fadeOut : 0)
            if i > 0 { c.id = newID() }
            return c
        }
    }
}
