import ComposrCore
import Foundation

/// Time bent by hand: turning moved and held notes into something the stretcher can follow.
extension AudioStore {
    /// Whether time was bent by hand anywhere.
    static func bent(_ c: AudioClip) -> Bool { c.timing?.isEmpty == false }

    /// The map a recording follows anyway, with the edits made by hand on top.
    /// - Parameter track: the pitch of the voice, when there is one. Held notes then go back and forth through their steadiest part, because one frozen moment buzzes.
    static func bend(_ base: TimeMap, _ b: Bend, ratio: Double, track: PitchTrack?) -> TimeMap {
        guard !b.isStraight else { return base }
        let back = TimeMap(out: base.src, src: base.out)
        let end = base.src.last ?? 0
        func place(_ s: Double) -> Double {
            (s > end ? (base.out.last ?? 0) + (s - end) * ratio : back.source(s)) + (b.heard(s) - s) * ratio
        }
        let all = Set(base.src.filter { $0 <= max(end, b.length) } + b.ends.map(\.at)).sorted()
        var o: [Double] = []
        var s: [Double] = []
        for t in all {
            let x = place(t)
            guard let was = o.last, let at = s.last else {
                o.append(x)
                s.append(t)
                continue
            }
            // What has no room left isn't heard.
            guard x > was + 0.001 else { continue }
            if let track, t - at >= 0.08, (x - was) / ratio > (t - at) * 1.7, let w = steady(track, at, t) {
                let long = x - was
                let part = w.upperBound - w.lowerBound
                let rounds = max(1, ((long / ratio - (t - at)) / (2 * part)).rounded())
                let speed = (t - at + 2 * part * rounds) / long
                var out = was
                var here = at
                for p in [w.upperBound] + (0..<Int(rounds)).flatMap({ _ in [w.lowerBound, w.upperBound] }) {
                    out += abs(p - here) / speed
                    here = p
                    if out < x - 0.002 {
                        o.append(out)
                        s.append(p)
                    }
                }
            }
            o.append(x)
            s.append(t)
        }
        return TimeMap(out: o, src: s)
    }
    /// The part of a held note where pitch and level change least. Nil where nobody sings.
    private static func steady(_ t: PitchTrack, _ a: Double, _ b: Double) -> ClosedRange<Double>? {
        let h = Double(PitchTrack.hop) / engineRate
        let i = Int((a / h).rounded(.up))
        let j = min(t.midi.count, Int(b / h))
        guard j - i > 12, t.midi[i..<j].filter({ $0 > 0 }).count * 10 >= (j - i) * 9 else { return nil }
        let n = min(j - i, max(12, min(Int(0.35 / h), (j - i) * 3 / 5)))
        func rough(_ k: Int) -> Double {
            let m = t.midi[k..<k + n].filter { $0 > 0 }.map(Double.init)
            let l = t.level[k..<k + n].map { 20 * log10(Double(max($0, 1e-5))) }
            func spread(_ x: [Double]) -> Double {
                let mid = x.reduce(0, +) / Double(max(1, x.count))
                return (x.reduce(0) { $0 + ($1 - mid) * ($1 - mid) } / Double(max(1, x.count))).squareRoot()
            }
            return spread(m) * 4 + spread(l)
        }
        let k = stride(from: i, through: j - n, by: 2).min { rough($0) < rough($1) } ?? i
        return Double(k) * h...Double(k + n) * h
    }
    /// The sung notes of one voice, with the consonants before them.
    public func sung(_ clip: AudioClip, voice n: Int = 0) -> (track: PitchTrack, notes: [SungNote]) {
        let t = pitch(clip, voice: n)
        let v = clip.voices
        guard v.indices.contains(n) else { return (t, []) }
        var clip = clip
        clip.levels = clip.levels?.filter { $0.mend == true }
        return (t, VoiceAnalysis.entries(VoiceAnalysis.notes(t, clip.marks(in: v[n])), in: flatten(clip, v[n])[0]))
    }
}

extension VoiceAnalysis {
    /// Finds where the consonant or breath of sound that leads into each note begins.
    static func entries(_ notes: [SungNote], in x: [Float]) -> [SungNote] {
        let hop = 240
        let n = x.count / hop
        guard n > 4 else { return notes }
        let e = (0..<n).map { i -> Double in
            var a: Float = 0
            for k in i * hop..<(i + 1) * hop { a += x[k] * x[k] }
            return 10 * log10(Double(a) / Double(hop) + 1e-10)
        }
        let quiet = e.sorted()[n / 5] + 9
        var out = notes
        for i in notes.indices {
            let from = Int(notes[i].start * engineRate) / hop
            let to = min(n, Int(notes[i].end * engineRate) / hop)
            guard from < to, from > 0 else { continue }
            let floor = max(quiet, (e[from..<to].max() ?? -90) - 34)
            let first = max(0, from - 44, i > 0 ? Int((notes[i - 1].end * engineRate).rounded(.up)) / hop + 1 : 0)
            var k = min(from, n - 1)
            while k > first, e[k - 1] > floor { k -= 1 }
            out[i].entry = min(notes[i].start, Double(k * hop) / engineRate)
        }
        return out
    }
}
extension SungNote {
    public var span: SungSpan { SungSpan(entry: entry, start: start, end: end) }
}

extension AudioStore {
    /// The loudest moment of what's heard in a recording, in decibels, without the level set for all of it.
    public func peak(_ c: AudioClip) -> Double? {
        let p = flatten(c).reduce(Float(0)) { max($0, $1.reduce(0) { max($0, abs($1)) }) }
        return p > 1e-4 ? 20 * log10(Double(p)) : nil
    }
    /// The parts of a recording where something is heard, in beats from its start. A short breath between words doesn't end one.
    public func phrases(_ c: AudioClip, gap: Double = 0.4) -> [ClosedRange<Double>] {
        let x = flatten(c)[0]
        let hop = 480
        let n = x.count / hop
        guard n > 20 else { return [] }
        let e = (0..<n).map { i -> Double in
            var a: Float = 0
            for k in i * hop..<(i + 1) * hop { a += x[k] * x[k] }
            return 10 * log10(Double(a) / Double(hop) + 1e-10)
        }
        let s = e.sorted()
        let floor = max(min(s[n / 10] + 12, s[n * 95 / 100] - 18), s[n * 95 / 100] - 42)
        var out: [ClosedRange<Double>] = []
        var i = 0
        while i < n {
            guard e[i] > floor else {
                i += 1
                continue
            }
            var j = i
            var last = i
            while j < n, Double(j - last) * 0.01 < gap {
                if e[j] > floor { last = j }
                j += 1
            }
            // A click isn't a phrase.
            if last - i > 6 {
                let a = max(out.last.map { $0.upperBound + 0.01 } ?? 0, Double(i) * 0.01 - 0.08)
                out.append(a...min(Double(n) * 0.01, Double(last) * 0.01 + 0.18))
            }
            i = j
        }
        let bend = c.bend
        return out.map { bend.heard($0.lowerBound) * c.tempo / 60...min(c.length, bend.heard($0.upperBound) * c.tempo / 60) }
    }
}
