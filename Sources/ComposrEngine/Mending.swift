import Foundation

/// Keeps a recording in time with the song when the two devices don't run evenly: a microphone that drops out for a moment, a Mac that was too busy to play, or two clocks that drift apart.
/// Everything here is worked out from timestamps after the take, never from the sound.
public enum Mending {
    /// At this frame of the recording, this was the time (seconds, any origin that's the same for both devices).
    public struct Stamp: Sendable, Equatable {
        public var frame: Double, at: Double
        public init(frame: Double, at: Double) {
            self.frame = frame
            self.at = at
        }
    }
    public struct Result: Sendable { public var channels: [[Float]], lost = 0.0, moved = 0.0 }
    private static func middle(_ v: ArraySlice<Double>) -> Double {
        let s = v.sorted()
        return s.isEmpty ? 0 : s[s.count / 2]
    }

    /// - Parameters:
    ///   - input: when each block of the recording reached the microphone. `song`: when each moment of the song, in seconds from where it began, was heard.
    ///   - lead: seconds into the file at which the song began.
    public static func mend(_ x: [[Float]], rate: Double = engineRate, input: [Stamp], song: [Stamp], lead: Double) -> Result {
        guard let count = x.first?.count, count > 0, input.count > 24 else { return Result(channels: x) }
        var out = Result(channels: x)
        var stamps = input
        // 1. Missing pieces of the recording become silence, so what comes after stays where it was sung.
        let off = stamps.map { $0.at - $0.frame / rate }
        var holes: [(frame: Int, frames: Int)] = []
        var base = middle(off[0..<12])
        var i = 12
        while i < off.count - 2 {
            // A block that's merely late is followed by ones on time. After a real gap everything stays later.
            let next = middle(off[i..<min(off.count, i + 9)])
            let jump = next - base
            if off[i] - base > 0.008, jump > 0.008 {
                let n = Int((jump * rate).rounded())
                let f = min(count, max(0, Int(stamps[i].frame)))
                holes.append((f, n))
                base = next
                i += 9
            } else {
                base += (off[i] - base) * (abs(off[i] - base) < 0.004 ? 0.02 : 0)
                i += 1
            }
        }
        if !holes.isEmpty {
            out.channels = x.map { c in
                var o: [Float] = []
                var at = 0
                o.reserveCapacity(c.count + holes.reduce(0) { $0 + $1.frames })
                for h in holes {
                    let edge = max(at, h.frame - 96)
                    o += c[at..<edge]
                    let n = h.frame - edge
                    for k in 0..<n { o.append(c[edge + k] * Float(n - k) / Float(n)) }
                    o += [Float](repeating: 0, count: h.frames)
                    at = h.frame
                }
                let a = o.count
                o += c[at...]
                for k in 0..<min(96, o.count - a) { o[a + k] *= Float(k) / 96 }
                return o
            }
            var add = 0
            var k = 0
            for j in stamps.indices {
                while k < holes.count, Int(stamps[j].frame) >= holes[k].frame {
                    add += holes[k].frames
                    k += 1
                }
                stamps[j].frame += Double(add)
            }
            out.lost = Double(holes.reduce(0) { $0 + $1.frames }) / rate
        }
        // 2. How far the recording runs ahead of or behind the song, over the whole take.
        guard song.count > 50 else { return out }
        var j = 0
        let gap = song.map { s -> Double in
            while j + 1 < stamps.count - 1, stamps[j + 1].at <= s.at { j += 1 }
            return (stamps[j].frame / rate + s.at - stamps[j].at) - s.frame / rate
        }
        let start = middle(gap[0..<min(gap.count, 40)])
        let late = gap.map { $0 - start }
        // Steps are moments when playback stood still. Between them only drift is left, and drift is a straight line.
        var parts: [(from: Int, to: Int)] = []
        var a = 0
        var k = 6
        while k < late.count - 6 {
            if abs(middle(late[k..<k + 6]) - middle(late[k - 6..<k])) > 0.006 {
                var best = k
                var most = 0.0
                for q in max(1, k - 6)..<min(late.count, k + 6) {
                    let d = abs(late[q] - late[q - 1])
                    if d > most {
                        most = d
                        best = q
                    }
                }
                if best > a {
                    parts.append((a, best))
                    a = best
                }
                k = max(k, best) + 7
            } else {
                k += 1
            }
        }
        parts.append((a, late.count))
        struct Line { var from: Double, to: Double, at: Double, slope: Double }  // in seconds of song; `at` is how late it is at `from`
        let lines = parts.map { p -> Line in
            let t0 = song[p.from].frame / rate
            let t1 = p.to < song.count ? song[p.to].frame / rate : .infinity
            let n = p.to - p.from
            let w = max(1, min(40, n / 3))
            let l0 = middle(late[p.from..<p.from + w])
            let l1 = middle(late[p.to - w..<p.to])
            let c0 = middle(song[p.from..<p.from + w].map { $0.frame / rate }[...])
            let c1 = middle(song[p.to - w..<p.to].map { $0.frame / rate }[...])
            // A short piece says nothing about drift. And no two clocks are further apart than a thousandth.
            let s = c1 - c0 > 8 ? max(-0.001, min(0.001, (l1 - l0) / (c1 - c0))) : 0
            return Line(
                from: p.from == 0 ? -.infinity : t0, to: t1, at: s == 0 ? middle(late[p.from..<p.to]) : l0 + s * (t0 - c0), slope: s)
        }
        let long = Double(out.channels[0].count) / rate - lead
        func slip(_ l: Line, _ t: Double) -> Double { l.at + l.slope * (t - (l.from.isFinite ? l.from : 0)) }
        let worst = lines.map { l in max(abs(slip(l, max(0, l.from.isFinite ? l.from : 0))), abs(slip(l, min(long, l.to)))) }.max() ?? 0
        guard worst > 0.003, lines.count < 200 else { return out }
        out.moved = worst
        let n = out.channels[0].count
        let total = Int(Double(n) - slip(lines.last!, long) * rate)
        out.channels = out.channels.map { c in
            var o = [Float](repeating: 0, count: max(1, total))
            c.withUnsafeBufferPointer { c in
                for l in lines {
                    let u0 = l.from.isFinite ? max(0, Int((l.from + lead) * rate)) : 0
                    let u1 = l.to.isFinite ? min(o.count, Int((l.to + lead) * rate)) : o.count
                    guard u1 > u0 else { continue }
                    let first = l.from.isFinite
                    let last = l.to.isFinite
                    let whole = Int((l.at * rate).rounded())
                    for u in u0..<u1 {
                        var v: Float = 0
                        if l.slope == 0 {
                            let q = u + whole
                            if q >= 0, q < n { v = c[q] }
                        } else {
                            let t = Double(u) / rate - lead
                            let p = Double(u) + (t < 0 && !first ? l.at : slip(l, t)) * rate
                            let b = Int(p.rounded(.down))
                            let f = Float(p - Double(b))
                            if b >= 1, b + 2 < n {
                                let y0 = c[b - 1]
                                let y1 = c[b]
                                let y2 = c[b + 1]
                                let y3 = c[b + 2]
                                v = y1 + 0.5 * f * (y2 - y0 + f * (2 * y0 - 5 * y1 + 4 * y2 - y3 + f * (3 * (y1 - y2) + y3 - y0)))
                            } else if b >= 0, b < n {
                                v = c[b]
                            }
                        }
                        if first, u - u0 < 240 { v *= Float(u - u0) / 240 }
                        if last, u1 - u < 240 { v *= Float(u1 - u) / 240 }
                        o[u] = v
                    }
                }
            }
            return o
        }
        return out
    }
}
