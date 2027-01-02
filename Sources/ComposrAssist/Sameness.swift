import ComposrCore
import ComposrEngine
import Foundation

/// What a whole song does over time, which neither loudness nor single notes show: recordings that are silent where they lie, one loop all the way through, and parts that are copies of each other.
public enum Sameness {
    /// What one track plays in one bar, written down so that two bars that sound the same read the same. Empty where it plays nothing.
    struct Bars {
        let song: Song
        private let on: [ID: [Song.Placed]]
        init(_ s: Song) {
            song = s
            var o: [ID: [Song.Placed]] = [:]
            for p in s.placed where p.use.muted != true {
                guard let x = s.section(p.use.section) else { continue }
                for t in x.parts.keys where x.parts[t]?.isEmpty == false && x.parts[t]?.muted != true { o[t, default: []].append(p) }
            }
            on = o
        }
        func plays(_ t: Track, from a: Double, to b: Double) -> String {
            var o: [String] = []
            for p in on[t.id] ?? [] where p.start < b - 0.01 && p.end > a + 0.01 {
                guard let sec = song.effective(p.use) ?? song.section(p.use.section), let q = sec.parts[t.id] else { continue }
                let n = max(0.25, p.natural)
                let cx = SectionContext(song: song, section: sec)
                // A region that's pulled longer goes round.
                var turn = p.origin + ((max(a, p.start) - p.origin) / n).rounded(.down) * n
                while turn < min(b, p.end) - 0.01 {
                    let lo = max(a, p.start, turn)
                    let hi = min(b, p.end, turn + n)
                    if hi > lo + 0.01 {
                        func at(_ x: Double) -> Int { Int(((turn + x - a) * 24).rounded()) }
                        func inside(_ x: Double) -> Bool { turn + x >= lo - 0.03 && turn + x < hi - 0.03 }
                        if t.kind == .drums {
                            for l in q.lanes where !l.muted {
                                for h in song.rhythm(l.rhythm).map({ NoteEdit.repeated($0, to: cx.length).hits }) ?? [] where inside(h.time) {
                                    o.append("\(l.name)\(at(h.time))")
                                }
                            }
                        } else if t.kind == .instrument {
                            for x in NoteEdit.solid(q, in: cx, rhythms: song.rhythms, feels: song.feels) where inside(x.time) {
                                o.append("\(x.pitch + p.use.variation.transpose)@\(at(x.time))")
                            }
                        }
                        for c in q.clips where turn + c.start < hi - 0.01 && turn + c.start + c.length > lo + 0.01 {
                            for r in c.heard {
                                // Where in the file this bar begins, in beats: the same loop, moved on by a bar, is something else.
                                let into = lo - turn - c.start + r.take.offset * c.tempo / 60
                                o.append(
                                    "\(r.take.file)\(Int((into * 24).rounded()))^\(Int(c.tuning.transpose * 10))\(c.backwards == true ? "<" : "")@\(Int(((lo - a) * 24).rounded()))"
                                )
                            }
                        }
                    }
                    turn += n
                }
            }
            return o.sorted().joined(separator: ",")
        }
    }
    /// Named parts that play exactly the same as an earlier one, on every track.
    static func copies(_ s: Song) -> [String] {
        guard let m = s.markers?.sorted(by: { $0.at < $1.at }), m.count > 2 else { return [] }
        let bars = Bars(s)
        let all = s.parts.filter { !$0.mute && $0.guide != true && !s.isVoice($0) }
        let L = s.barLength
        // A filter or a fade that moves makes a difference of its own.
        func moves(_ t: Track, _ k: Marker) -> Bool {
            t.automation?.contains { l in
                let v = l.points.filter { $0.beat > k.at + 0.01 && $0.beat < k.end - 0.01 }.map(\.value)
                return Set(v).count > 1
            } == true
        }
        let said = m.map { k -> String in
            let n = max(1, Int((k.length / L).rounded()))
            return all.map { t in
                (0..<n).map { bars.plays(t, from: k.at + Double($0) * L, to: k.at + Double($0 + 1) * L) }.joined(separator: "|")
                    + (moves(t, k) ? "~\(k.id)" : "")
            }.joined(separator: "#")
        }
        var groups: [[Int]] = []
        for i in m.indices where said[i].contains(where: { !"|#".contains($0) }) {
            if let g = groups.firstIndex(where: { said[$0[0]] == said[i] }) { groups[g].append(i) } else { groups.append([i]) }
        }
        return groups.filter { $0.count > 1 }.map { g in
            let n = g.map { m[$0].name }
            return
                "\(n.dropLast().joined(separator: ", ")) and \(n.last!) play exactly the same on every track. Under a voice that's common; if the song feels generated or boring, this is one reason, and a layer more, drums out for two bars or another ending is enough."
        }
    }
    /// A track that plays one stretch again and again with nothing changed, all through the song.
    static func loops(_ s: Song) -> [String] {
        let L = s.barLength
        let end = Int((s.totalBeats / L).rounded(.up))
        guard end >= 24, s.meterTrack == nil else { return [] }
        let bars = Bars(s)
        return s.parts.filter { !$0.mute && $0.guide != true && !s.isVoice($0) }.compactMap { t in
            let x = (0..<end).map { bars.plays(t, from: Double($0) * L, to: Double($0 + 1) * L) }
            let on = x.filter { !$0.isEmpty }.count
            guard on >= 24, t.automation?.contains(where: { Set($0.points.map(\.value)).count > 1 }) != true else { return nil }
            // How many different bars there are says how long its idea really is.
            let different = Set(x.filter { !$0.isEmpty }).count
            guard different <= 8, on >= different * 5 else { return nil }
            return
                "\(t.name) plays the same \(different == 1 ? "bar" : "\(different) bars") \(on / different) times through the song and nothing about it ever changes: no filter, no gap, no other ending."
        }
    }
    /// Bars in which a recording lies and can't be heard. `power` is what a track gives off every `step` seconds from the song's beginning.
    static func silent(_ s: Song, _ t: Track, power: [Double], step: Double) -> (bars: [Int], of: Int)? {
        guard t.kind == .audio, !s.isVoice(t), !t.mute else { return nil }
        let L = s.barLength
        let end = Int((s.totalBeats / L).rounded(.up))
        let lie = s.regions(on: t.id).filter { $0.use.muted != true }
        var level: [(Int, Double)] = []
        for b in 0..<end where lie.contains(where: { $0.start <= Double(b) * L + 0.01 && $0.end >= Double(b + 1) * L - 0.01 }) {
            let a = Int(s.seconds(until: Double(b) * L) / step)
            let z = min(power.count, Int(s.seconds(until: Double(b + 1) * L) / step))
            guard z > a else { continue }
            level.append((b + 1, power[a..<z].reduce(0, +) / Double(z - a)))
        }
        guard level.count >= 4 else { return nil }
        let loud = level.map(\.1).sorted()[level.count * 8 / 10]
        let gone = level.filter { $0.1 < loud * 0.0004 }.map(\.0)
        return gone.count * 10 >= level.count ? (gone, level.count) : nil
    }
    static func holes(_ s: Song, _ t: Track, power: [Double], step: Double) -> String? {
        silent(s, t, power: power, step: step).map { gone, all in
            "\(t.name) can't be heard in \(gone.count) of the \(all) bars where its recording lies (\(Gaps.told(Array(gone.prefix(40))))\(gone.count > 40 ? " …" : "")): the recording itself is silent there. Nothing takes its place, so the song has holes. Use another recording, or cut this one to where it plays."
        }
    }
    /// Bars in which drums or bass play and nothing carries a tune. A few are a drop, many are a hole.
    static func bare(_ s: Song, tunes: [[Double]], ground: [[Double]], step: Double) -> String? {
        let L = s.barLength
        let end = Int((s.totalBeats / L).rounded(.up))
        guard end >= 16, !tunes.isEmpty, !ground.isEmpty else { return nil }
        func at(_ p: [[Double]], _ b: Int) -> Double {
            let a = Int(s.seconds(until: Double(b) * L) / step)
            let z = Int(s.seconds(until: Double(b + 1) * L) / step)
            return p.reduce(0) { $0 + ($1.count > a ? $1[a..<min(z, $1.count)].reduce(0, +) : 0) }
        }
        let t = (0..<end).map { at(tunes, $0) }
        let g = (0..<end).map { at(ground, $0) }
        guard let top = t.max(), let low = g.max(), top > 0, low > 0 else { return nil }
        let empty = (0..<end).filter { t[$0] < top * 0.0004 && g[$0] > low * 0.01 }.map { $0 + 1 }
        guard empty.count * 8 >= end else { return nil }
        return
            "In \(empty.count) of \(end) bars only drums and bass are left and nothing carries a tune: \(Gaps.told(Array(empty.prefix(40)))). Two bars of that before a hook are a drop; this much sounds empty."
    }
    /// All of it, for a song that's long enough to have a shape.
    public static func report(_ s: Song) -> [String] { s.isTracked ? copies(s) + loops(s) : [] }
}
