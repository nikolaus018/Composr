import ComposrCore
import ComposrEngine
import Foundation

/// Writes down what a recording plays: a hummed melody as notes, a beatboxed or tapped rhythm as drums.
public enum AudioToNotes {
    public enum Kind: String, CaseIterable, Sendable { case melody, drums }
    /// One note, in seconds from the beginning of what was heard. For drums the pitch is the drum's key.
    public struct Note: Sendable, Equatable {
        public var start: Double, length: Double, pitch: Int, velocity: Double
    }
    /// What it sounds like: a voice or one instrument holds its pitch, drums don't.
    public static func kind(_ x: [Float]) -> Kind {
        let t = VoiceAnalysis.track(x)
        let held = VoiceAnalysis.notes(t).reduce(0) { $0 + ($1.end - $1.start) }
        // Against the time something sounds at all, so pauses don't count.
        let hop = 480
        let e = stride(from: 0, to: max(0, x.count - hop), by: hop).map { i -> Float in
            var s: Float = 0
            for k in i..<i + hop { s += x[k] * x[k] }
            return s
        }
        let top = e.max() ?? 0
        let loud = Double(e.filter { $0 > top * 0.002 }.count) * Double(hop) / engineRate
        return loud > 0 && held / loud > 0.35 ? .melody : .drums
    }
    /// - Parameter key: notes between two keys of the piano go to the one that's in it, as long as that isn't further than two thirds of a semitone.
    public static func melody(_ sung: [SungNote], in x: [Float], key: Key?) -> [Note] {
        func level(_ a: Double, _ b: Double) -> Double {
            let i = max(0, Int(a * engineRate))
            let j = min(x.count, Int(b * engineRate))
            guard j > i else { return 0 }
            var s: Float = 0
            for k in i..<j { s += x[k] * x[k] }
            return Double((s / Float(j - i)).squareRoot())
        }
        var o: [(n: SungNote, pitch: Int, level: Double)] = []
        for n in sung where n.end - n.start > 0.05 {
            var p = Int(n.pitch.rounded())
            if let key, !key.contains(p) {
                let q = n.pitch > Double(p) ? p + 1 : p - 1
                if key.contains(q), abs(n.pitch - Double(q)) < 0.67 { p = q }
            }
            // A slide into a note, or a wobble at its end, is no note of its own.
            if let l = o.last, l.pitch == p, n.start - l.n.end < 0.04 {
                o[o.count - 1].n.end = n.end
                continue
            }
            o.append((n, p, level(n.start, n.end)))
        }
        let top = o.map(\.level).max() ?? 1
        return o.map { n, p, l in
            let v = 1 + 20 * log10(max(1e-4, l / max(1e-9, top))) / 40
            return Note(
                start: max(0, min(n.entry, n.start)), length: max(0.06, n.end - min(n.entry, n.start)), pitch: p,
                velocity: min(0.95, max(0.35, v * 0.95)))
        }
    }
    public static func drums(_ x: [[Float]]) throws -> [Note] {
        let mono = x.count > 1 ? zip(x[0], x[1]).map { ($0 + $1) / 2 } : x[0]
        // A little silence around it: a first hit right at the beginning has to come out of something.
        let lead = 0.1
        let pad = [Float](repeating: 0, count: Int(lead * engineRate))
        let y = try AudioFiles.convert([pad + mono + pad], from: engineRate, to: listenRate)[0]
        return Hearing.hits(y, close: true).0.map {
            Note(start: max(0, $0.t - lead), length: 0.1, pitch: [36, 38, 42, 46][$0.drum.rawValue], velocity: min(1, max(0.2, $0.v)))
        }
    }
}
