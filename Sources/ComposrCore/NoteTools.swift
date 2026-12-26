import Foundation

/// Things done to a handful of notes at once.
public enum NoteTool: String, CaseIterable, Sendable {
    case legato, overlaps, join, fit, reverse, invert, half, double, strumUp, strumDown, mute, unmute
    public var title: String {
        switch self {
        case .legato: "Make Legato"
        case .overlaps: "Remove Overlaps"
        case .join: "Join Notes"
        case .fit: "Move to Scale"
        case .reverse: "Reverse"
        case .invert: "Flip Pitches"
        case .half: "Half Speed"
        case .double: "Double Speed"
        case .strumUp: "Strum Up"
        case .strumDown: "Strum Down"
        case .mute: "Mute Notes"
        case .unmute: "Unmute Notes"
        }
    }
    /// How Claude calls it.
    public var word: String {
        switch self {
        case .overlaps: "remove_overlaps"
        case .fit: "fit_to_key"
        case .invert: "flip"
        case .half: "half_speed"
        case .double: "double_speed"
        case .strumUp: "strum_up"
        case .strumDown: "strum_down"
        default: rawValue
        }
    }
    /// Drums have hits, not pitches, so only what moves them in time makes sense there.
    public var forDrums: Bool { [.reverse, .half, .double].contains(self) }

    /// Applies it to some notes. They need lengths of their own (`NoteEdit.solid`).
    /// - Returns: the notes as they are afterwards. Those that would start past `length` are left out.
    public func apply(_ notes: [GridNote], key: Key, tempo: Double, length: Double) -> [GridNote] {
        guard !notes.isEmpty else { return [] }
        func len(_ n: GridNote) -> Double { n.length ?? 0.25 }
        let all = notes.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
        let a = all[0].time
        let b = all.map { $0.time + len($0) }.max()!
        // Notes struck together, rolled chords included.
        var chords: [[GridNote]] = []
        for n in all {
            if let f = chords.last?.first, n.time - f.time < 0.07 { chords[chords.count - 1].append(n) } else { chords.append([n]) }
        }
        func each(_ f: (inout GridNote) -> Void) -> [GridNote] {
            all.map {
                var n = $0
                f(&n)
                return n
            }
        }
        var out: [GridNote]
        switch self {
        case .legato, .overlaps:
            out = []
            for (i, c) in chords.enumerated() {
                let next = i + 1 < chords.count ? chords[i + 1][0].time : nil
                out += c.map {
                    var n = $0
                    if let next, self == .legato || n.time + len(n) > next { n.length = max(0.02, next - n.time) }
                    return n
                }
            }
        case .join:
            out = []
            for g in Dictionary(grouping: all, by: { "\($0.lane)|\($0.pitch)" }).values {
                var n = g[0]
                n.length = g.map { $0.time + len($0) }.max()! - n.time
                out.append(n)
            }
        case .fit: out = each { $0.pitch = key.nearestInScale($0.pitch) }
        case .reverse:
            out = each {
                $0.time = max(0, a + b - $0.time - len($0))
                $0.exact = true
            }
        case .invert:
            let lo = all.map(\.pitch).min()!
            let hi = all.map(\.pitch).max()!
            let inside = all.allSatisfy { key.contains($0.pitch) }
            out = each {
                let p = lo + hi - $0.pitch
                $0.pitch = inside ? key.nearestInScale(p) : p
            }
        case .half, .double:
            let k = self == .half ? 2.0 : 0.5
            out = each {
                $0.time = a + ($0.time - a) * k
                $0.length = max(0.02, len($0) * k)
                $0.exact = true
            }
        case .strumUp, .strumDown:
            // Rolled already, it's rolled wider, as long as it stays one chord.
            var wide: [[GridNote]] = []
            for n in all {
                if let f = wide.last?.first, n.time - f.time < 0.2, !wide.last!.contains(where: { $0.pitch == n.pitch }) {
                    wide[wide.count - 1].append(n)
                } else {
                    wide.append([n])
                }
            }
            out = []
            for c in wide {
                guard c.count > 1 else {
                    out += c
                    continue
                }
                let was = (c.last!.time - c[0].time) / Double(c.count - 1)
                let d = min(0.19 / Double(c.count - 1), was + 0.02 * tempo / 60)
                let q = c.sorted { self == .strumUp ? $0.pitch < $1.pitch : $0.pitch > $1.pitch }
                for (i, x) in q.enumerated() {
                    var n = x
                    let end = n.time + len(n)
                    n.time = c[0].time + Double(i) * d
                    n.length = max(0.05, end - n.time)
                    n.exact = true
                    out.append(n)
                }
            }
        case .mute, .unmute: out = each { $0.muted = self == .mute }
        }
        return out.filter { $0.time < length - 0.01 }.map {
            var n = $0
            n.pitch = min(127, max(0, n.pitch))
            n.length = min(len(n), length - n.time)
            return n
        }.sorted { ($0.time, $0.pitch) < ($1.time, $1.pitch) }
    }
    /// The same for the hits of one drum.
    public func apply(_ r: Rhythm) -> Rhythm {
        var r = r
        switch self {
        case .reverse: for i in r.hits.indices { r.hits[i].time = max(0, r.length - r.grid - r.hits[i].time) }
        case .half: for i in r.hits.indices { r.hits[i].time *= 2 }
        case .double:
            for i in r.hits.indices { r.hits[i].time /= 2 }
            r.grid = max(0.125, r.grid / 2)
        default: return r
        }
        r.hits = r.hits.filter { $0.time < r.length - 0.01 }.sorted { $0.time < $1.time }
        r.id = newID()
        return r
    }
}
