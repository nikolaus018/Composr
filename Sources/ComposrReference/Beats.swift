import Accelerate
import ComposrAssist
import CoreML
import Foundation

/// Where a trained model hears beats and first beats: Beat This! (Foscarin, Schlüter and Widmer, 2024).
enum BeatListener {
    private static let hop = 441, bins = 513, chunk = 1500, border = 6
    static func listen(_ mono: [Float]) throws -> (beats: [Double], firsts: [Double]) {
        let model = try Models.load("BeatThis")
        let x = thinned(mono, by: 2)
        guard x.count > 1024 else { return ([], []) }
        let frames = 1 + x.count / hop
        let sp = Spectrum(size: 1024)
        let scale = 1 / Float(1024).squareRoot()
        var spec = [Float](repeating: 0, count: frames * bins)
        x.withUnsafeBufferPointer { p in
            for f in 0..<frames {
                sp.look(p, at: f * hop, mirror: true)
                for k in 0..<bins { spec[f * bins + k] = sp.mags[k] * scale }
            }
        }
        var beat = [Float](repeating: -1000, count: frames)
        var first = beat
        var starts = Array(stride(from: -border, to: frames - border, by: chunk - 2 * border))
        if frames > chunk - 2 * border { starts[starts.count - 1] = frames - (chunk - border) }
        let input = try MLMultiArray(shape: [1, NSNumber(value: chunk), NSNumber(value: bins)], dataType: .float32)
        let p = input.dataPointer.assumingMemoryBound(to: Float.self)
        for s in starts.reversed() {
            vDSP_vclr(p, 1, vDSP_Length(chunk * bins))
            let a = max(s, 0)
            let b = min(s + chunk, frames)
            spec.withUnsafeBufferPointer { (p + (a - s) * bins).update(from: $0.baseAddress! + a * bins, count: (b - a) * bins) }
            let o = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["spect": input]))
            guard let x = o.featureValue(for: "beat")?.multiArrayValue, let y = o.featureValue(for: "downbeat")?.multiArrayValue else {
                throw AssistError("The beat couldn't be found.")
            }
            for k in border..<(chunk - border) where s + k >= 0 && s + k < frames {
                beat[s + k] = x[k].floatValue
                first[s + k] = y[k].floatValue
            }
        }
        func peaks(_ x: [Float]) -> [Double] {
            var o: [[Int]] = []
            for i in x.indices where x[i] > 0 && x[i] >= x[max(0, i - 3)...min(x.count - 1, i + 3)].max()! {
                if let l = o.last?.last, i - l <= 1 { o[o.count - 1].append(i) } else { o.append([i]) }
            }
            return o.map { Double($0.reduce(0, +)) / Double($0.count) / 50 }
        }
        let b = peaks(beat)
        return (b, b.isEmpty ? [] : peaks(first).map { t in b.min { abs($0 - t) < abs($1 - t) }! })
    }
}

/// Beats in time. Beat 0 is the first beat of bar 1.
public struct BeatGrid: Codable, Sendable {
    var beats: [Double], period: Double
    public var meter: Int, steady: Bool
    public var tempo: Double { 60 / period }
    func time(_ b: Double) -> Double {
        let n = beats.count
        if b <= 0 { return beats[0] + b * period }
        if b >= Double(n - 1) { return beats[n - 1] + (b - Double(n - 1)) * period }
        let i = Int(b)
        return beats[i] + (b - Double(i)) * (beats[i + 1] - beats[i])
    }
    func beat(_ t: Double) -> Double {
        let n = beats.count
        if t <= beats[0] { return (t - beats[0]) / period }
        if t >= beats[n - 1] { return Double(n - 1) + (t - beats[n - 1]) / period }
        var lo = 0
        var hi = n - 1
        while hi - lo > 1 {
            let m = (lo + hi) / 2
            if beats[m] <= t { lo = m } else { hi = m }
        }
        return Double(lo) + (t - beats[lo]) / (beats[hi] - beats[lo])
    }
    /// The same song with its beats a little later or earlier.
    func moved(_ by: Double) -> BeatGrid {
        BeatGrid(beats: beats.indices.map { time(Double($0) + by) }, period: period, meter: meter, steady: steady)
    }
    /// The same song counted twice as fast or half as fast.
    func counted(_ k: Double) -> BeatGrid {
        guard k != 1 else { return self }
        let n = Int(Double(beats.count - 1) * k)
        var from = 0
        // Counted faster, a whole bar may fit in before what was only half of one.
        while time(Double(from - meter) / k) > -0.6 * period / k { from -= meter }
        return BeatGrid(beats: (from...max(1, n)).map { time(Double($0) / k) }, period: period / k, meter: meter, steady: steady)
    }

    /// `hits` are the strong attacks of the drums: the model answers to 20 ms, they say it to the millisecond.
    init?(beats all: [Double], firsts: [Double], hits: [Double], seconds: Double) {
        guard all.count >= 8 else { return nil }
        let gaps = zip(all, all.dropFirst()).map { $1 - $0 }
        let mid = gaps.sorted()[gaps.count / 2]
        func even(_ g: Double) -> Bool { abs(g - mid) < max(0.021, mid * 0.08) }
        let same = gaps.filter(even)
        guard !same.isEmpty else { return nil }
        let p0 = same.reduce(0, +) / Double(same.count)
        // Starts from the longest even run. Beats that fall between its beats, where the tracker briefly counted twice as fast, are left out.
        var run = (0, 0)
        var at0 = 0
        for (i, g) in gaps.enumerated() { if even(g) { if i + 1 - at0 > run.1 - run.0 { run = (at0, i + 1) } } else { at0 = i + 1 } }
        var kept = (run.0...run.1).map { (all[$0], $0 - run.0) }
        for t in all[(run.1 + 1)...] {
            let l = kept.last!
            let k = (t - l.0) / p0
            let n = k.rounded()
            if n >= 1, abs(k - n) < 0.2 { kept.append((t, l.1 + Int(n))) }
        }
        for t in all[..<run.0].reversed() {
            let l = kept[0]
            let k = (l.0 - t) / p0
            let n = k.rounded()
            if n >= 1, abs(k - n) < 0.2 { kept.insert((t, l.1 - Int(n)), at: 0) }
        }
        let b = kept.map(\.0)
        let idx = kept.map { $0.1 - kept[0].1 }
        // A straight line through all beats, twice, the second time without those far off it.
        var a = b[0]
        var p = p0
        var use = Array(b.indices)
        for _ in 0..<3 {
            let n = Double(use.count)
            let sx = use.reduce(0.0) { $0 + Double(idx[$1]) }
            let sy = use.reduce(0) { $0 + b[$1] }
            let sxx = use.reduce(0.0) { $0 + Double(idx[$1] * idx[$1]) }
            let sxy = use.reduce(0) { $0 + Double(idx[$1]) * b[$1] }
            let d = n * sxx - sx * sx
            guard d > 0 else { break }
            p = (n * sxy - sx * sy) / d
            a = (sy - p * sx) / n
            let keep = b.indices.filter { abs(b[$0] - a - p * Double(idx[$0])) < 0.05 }
            if keep.count < b.count / 2 { break }
            use = keep
        }
        // Programmed drums sit on an even grid, so they show whether the tracker counted right. It sometimes hears three beats in a bar of four, or a drift that isn't there.
        func fit(_ q: Double) -> (share: Double, at: Double) {
            var x = 0.0
            var y = 0.0
            for t in hits {
                let w = 2 * .pi * t / q
                x += cos(w)
                y += sin(w)
            }
            return ((x * x + y * y).squareRoot() / Double(max(1, hits.count)), atan2(y, x) / (2 * .pi) * q)
        }
        var fixed: Double?
        var ratio = 1.0
        if hits.count >= 24 {
            func best(_ c: Double, _ n: Double) -> (p: Double, n: Double, share: Double) {
                var o = (c, n, 0.0)
                for (span, step) in [(0.012, 0.00004), (0.00006, 0.000002)] {
                    let m = o.0
                    for d in stride(from: -span, through: span, by: step) {
                        let q = m * (1 + d)
                        let f = fit(q / n).share
                        if f > o.2 { o = (q, n, f) }
                    }
                }
                return o
            }
            // Sixteenths or triplets of the tracker's own beat. If neither fits, the coarsest grid that does: a fine enough one fits anything.
            let four = best(p, 4)
            let three = best(p, 3)
            let own = four.share >= three.share ? four : three
            var use: (Double, (p: Double, n: Double, share: Double)) = (1, own)
            if own.share <= 0.75 {
                var fits = [(1.0, best(p, 8))]
                for r in [0.75, 4.0 / 3, 1.5, 2.0 / 3] { fits.append((r, best(p * r, 4))) }
                if let wide = fits.filter({ $0.1.share > 0.75 }).max(by: { $0.1.p / $0.1.n < $1.1.p / $1.1.n }) { use = wide }
            }
            if use.1.share > 0.75 {
                p = use.1.p
                ratio = use.0
                let n = use.1.n
                let step = p / n
                let line = fit(step).at
                // Which of the lines are beats: the tracker's own when it counted right, otherwise where its first beats lie.
                let from = ratio == 1 ? b.filter { abs($0 - a - p * (($0 - a) / p).rounded()) < 0.06 } : firsts
                var votes = [Int](repeating: 0, count: Int(n))
                for t in from { votes[((Int(((t - line) / step).rounded()) % Int(n)) + Int(n)) % Int(n)] += 1 }
                a = line + Double(votes.indices.max { votes[$0] < votes[$1] }!) * step
                fixed = a - (a / p).rounded(.down) * p
            }
        }
        let off = b.indices.map { abs(b[$0] - a - p * Double(idx[$0])) }.sorted()
        steady = fixed != nil || off[off.count * 8 / 10] < 0.035
        var at: [Double]
        if let f = fixed {
            at = stride(from: f, to: seconds, by: p).map { $0 }
        } else if steady {
            let near = hits.compactMap { t -> Double? in
                let k = (t - a) / p
                let d = (k - k.rounded()) * p
                return abs(d) < 0.04 ? d : nil
            }.sorted()
            if near.count > 12 { a += near[near.count / 2] }
            at = (0...idx.last!).map { a + p * Double($0) }
        } else {
            at = []
            for (i, t) in b.enumerated() {
                if i > 0 {
                    let k = idx[i] - idx[i - 1]
                    for j in 1..<max(1, k) { at.append(b[i - 1] + (t - b[i - 1]) * Double(j) / Double(k)) }
                }
                at.append(t)
            }
        }
        // Which beat is the one, and how many there are to a bar: what most of the model's first beats agree on.
        let one = firsts.map { t in at.indices.min { abs(at[$0] - t) < abs(at[$1] - t) }! }
        let steps = zip(one, one.dropFirst()).map { $1 - $0 }
        meter = ratio == 1 && steps.filter { $0 == 3 || $0 == 6 }.count > steps.count / 2 ? 3 : 4
        let m = meter
        var votes = [Int](repeating: 0, count: m)
        for i in one { votes[i % m] += 1 }
        var lead = votes.indices.max { votes[$0] < votes[$1] }!
        // Whole bars before that, back to where the song starts.
        var pre: [Double] = []
        while at[0] + Double(lead - m) * p > -0.6 * p { lead -= m }
        if lead < 0 {
            pre = (lead..<0).map { at[0] + Double($0) * p }
            lead = 0
        }
        at = pre + at
        at.removeFirst(lead)
        while let l = at.last, l < seconds { at.append(l + p) }
        guard at.count > m else { return nil }
        self.beats = at
        period = p
    }
    private init(beats: [Double], period: Double, meter: Int, steady: Bool) {
        self.beats = beats
        self.period = period
        self.meter = meter
        self.steady = steady
    }
}

/// Which stretch is the verse and which the hook: All-In-One (Kim and Nam, 2023), on the separated instruments.
enum LayoutListener {
    static let labels = ["start", "end", "intro", "outro", "break", "bridge", "instrumental", "solo", "verse", "hook"]
    private static let bands: [(from: Int, w: [Float])] = {
        var seen = Set<Int>()
        var bins: [Int] = []
        for k in Int(ceil(12 * log2(30.0 / 440)))...Int(floor(12 * log2(17000.0 / 440))) {
            let b = Int((440 * pow(2, Double(k) / 12) * 2048 / listenRate).rounded())
            if b < 1024, seen.insert(b).inserted { bins.append(b) }
        }
        bins.sort()
        return (0..<bins.count - 2).map { i in
            let l = bins[i]
            let c = bins[i + 1]
            let r = bins[i + 2]
            var w = (l...r).map { b in b <= c ? Float(b - l) / Float(c - l) : Float(r - b) / Float(r - c) }
            let s = w.reduce(0, +)
            w = w.map { $0 / s }
            return (l, w)
        }
    }()
    private static func picture(_ x: [Float]) -> [Float] {
        let hop = 441
        let frames = (x.count + hop - 1) / hop
        let sp = Spectrum(size: 2048, symmetric: true)
        var o = [Float](repeating: 0, count: frames * bands.count)
        x.withUnsafeBufferPointer { p in
            for f in 0..<frames {
                sp.look(p, at: f * hop)
                for (b, e) in bands.enumerated() {
                    var s: Float = 0
                    for (j, w) in e.w.enumerated() { s += sp.mags[e.from + j] * w }
                    o[f * bands.count + b] = log10f(s + 1)
                }
            }
        }
        return o
    }
    /// For every hundredth of a second: how likely a new part starts, and what kind it is.
    static func listen(bass: [Float], drums: [Float], other: [Float], voice: [Float]) throws -> (turn: [Float], kind: [[Float]]) {
        let model = try Models.load("Structure")
        let all = parallel([bass, drums, other, voice]) { picture($0) }
        let n = bands.count
        let frames = all[0].count / n
        let fixed =
            (model.modelDescription.metadata[.creatorDefinedKey] as? [String: String])?["fixed_frames"].flatMap { Int($0) } ?? frames
        let use = min(frames, fixed)
        let input = try MLMultiArray(shape: [1, 4, NSNumber(value: fixed), NSNumber(value: n)], dataType: .float32)
        let p = input.dataPointer.assumingMemoryBound(to: Float.self)
        vDSP_vclr(p, 1, vDSP_Length(4 * fixed * n))
        for k in 0..<4 { all[k].withUnsafeBufferPointer { (p + k * fixed * n).update(from: $0.baseAddress!, count: use * n) } }
        let o = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["spec": input]))
        guard let s = o.featureValue(for: "section")?.multiArrayValue, let f = o.featureValue(for: "function")?.multiArrayValue else {
            throw AssistError("The song's layout couldn't be read.")
        }
        // Rows may be padded, so values are read by index and never by a running offset.
        let a = [NSNumber](repeating: 0, count: s.shape.count - 1)
        let b = [NSNumber](repeating: 0, count: f.shape.count - 2)
        return (
            (0..<use).map { s[a + [NSNumber(value: $0)]].floatValue },
            (0..<labels.count).map { c in (0..<use).map { f[b + [NSNumber(value: c), NSNumber(value: $0)]].floatValue } }
        )
    }
}
/// Does the same to everything at once.
func parallel<A, B>(_ x: [A], _ f: @escaping (A) -> B) -> [B] {
    var o = [B?](repeating: nil, count: x.count)
    nonisolated(unsafe) let x = x
    nonisolated(unsafe) let f = f
    o.withUnsafeMutableBufferPointer { p in
        nonisolated(unsafe) let p = p
        DispatchQueue.concurrentPerform(iterations: x.count) { p[$0] = f(x[$0]) }
    }
    return o.map { $0! }
}
