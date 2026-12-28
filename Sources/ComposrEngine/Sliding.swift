import Accelerate
import ComposrCore
import Foundation

extension Stretcher {
    /// Reads fractions of samples with everything up to the top of hearing intact.
    enum Fine {
        static let taps = 24
        static let phases = 1024
        /// The same, at a place that never moves, for the audio thread.
        static let flat: Buf = {
            let b = allocate(table.count)
            for (i, v) in table.enumerated() { b[i] = v }
            return b
        }()
        static let table: [Float] = {
            var t = [Float](repeating: 0, count: (phases + 1) * taps)
            for p in 0...phases {
                let f = Double(p) / Double(phases)
                var sum = 0.0
                var row = [Double](repeating: 0, count: taps)
                for k in 0..<taps {
                    let d = Double(k - taps / 2 + 1) - f
                    let s = abs(d) < 1e-9 ? 1 : sin(.pi * d) / (.pi * d)
                    let w = abs(d) >= Double(taps / 2) ? 0 : 0.5 + 0.5 * cos(2 * .pi * d / Double(taps))
                    row[k] = s * w
                    sum += row[k]
                }
                for k in 0..<taps { t[p * taps + k] = Float(row[k] / sum) }
            }
            return t
        }()
    }

    /// Moves pitch and time of a single voice by playing it a touch faster or slower, and leaving out or repeating a whole period
    /// whenever it has run ahead or fallen behind. Between those places nothing is touched, so breath and roughness stay as they were sung,
    /// and where there's nothing to correct it's the recording itself. The size of the voice goes along with the pitch; `voice` puts it back.
    static func sliding(_ chans: [[Float]], track: PitchTrack, map: TimeMap, length: Int, shift: (Double) -> Double) -> [[Float]] {
        let mono = chans[0]
        let n = mono.count
        var out = chans.map { _ in [Float](repeating: 0, count: length) }
        guard n > 64, length > 0 else { return out }
        let table = Fine.table
        let taps = Fine.taps
        let block = 32
        /// Where the voice is read, and while two places are blended, where it was read before.
        var r = map.source(0) * engineRate
        var old = 0.0
        var left = 0
        var fade = 1
        var look = 0
        var step = pow(2, shift(r / engineRate) / 12)

        func quiet(_ at: Double) -> Bool {
            let f = Int(at / Double(PitchTrack.hop))
            return !track.level.indices.contains(f) || track.level[f] < 0.004
        }
        /// How alike two places are over `w` samples.
        func alike(_ a: Int, _ b: Int, _ w: Int) -> Float {
            guard a >= 0, b >= 0, a + w <= n, b + w <= n else { return -1 }
            return mono.withUnsafeBufferPointer { p in
                var s: Float = 0
                var e0: Float = 0
                var e1: Float = 0
                vDSP_dotpr(p.baseAddress! + a, 1, p.baseAddress! + b, 1, &s, vDSP_Length(w))
                vDSP_svesq(p.baseAddress! + a, 1, &e0, vDSP_Length(w))
                vDSP_svesq(p.baseAddress! + b, 1, &e1, vDSP_Length(w))
                return s / max(1e-9, (e0 * e1).squareRoot())
            }
        }
        var i = 0
        while i < length {
            let m = min(block, length - i)
            let s = map.source(Double(i) / engineRate) * engineRate
            if left == 0, i >= look {
                let drift = r - s
                let pitch = track.at(r / engineRate)
                if pitch > 0 {
                    let p = engineRate / Pitch.frequency(Double(pitch))
                    if abs(drift) > p * 0.55 {
                        // Back or ahead by whole periods, to the place that looks most like this one.
                        let k = max(1, (abs(drift) / p).rounded())
                        let goal = r - (drift > 0 ? k : -k) * p
                        let w = Int(p * 1.5)
                        let reach = max(3, Int(p * 0.12))
                        let a = Int(r)
                        var best: Float = -2
                        var at = 0
                        for d in -reach...reach {
                            let q = alike(a, Int(goal) + d, w)
                            if q > best {
                                best = q
                                at = d
                            }
                        }
                        // A better place may come within a few periods, on a steadier part of the note.
                        if best > 0.93 || abs(drift) > p * (best > 0.8 ? 0.8 : 1.3) {
                            old = r
                            r += Double(Int(goal) + at - a)
                            fade = max(48, Int(p))
                            left = fade
                        } else {
                            look = i + Int(p * 0.25)
                        }
                    }
                } else if abs(drift) > (quiet(r) ? 48 : 240) {
                    // Breath, consonants and silence have no period: any place close by that joins on well. A pause is where lost time is made up unheard.
                    let a = Int(r)
                    var best: Float = -2
                    var at = 0
                    for d in stride(from: -160, through: 160, by: 4) {
                        let q = alike(a, Int(s) + d, 240)
                        if q > best {
                            best = q
                            at = d
                        }
                    }
                    old = r
                    r += Double(Int(s) + at - a)
                    fade = 240
                    left = fade
                }
            }
            let next = pow(2, shift(min(max(r, 0), Double(n)) / engineRate) / 12)
            let grow = (next - step) / Double(m)
            table.withUnsafeBufferPointer { t in
                func read(_ x: UnsafeBufferPointer<Float>, _ at: Double) -> Float {
                    let b = Int(at.rounded(.down))
                    let ph = Int(((at - Double(b)) * Double(Fine.phases)).rounded())
                    if ph == 0 { return b >= 0 && b < n ? x[b] : 0 }
                    let first = b - taps / 2 + 1
                    let row = t.baseAddress! + ph * taps
                    var y: Float = 0
                    if first >= 0, first + taps <= n {
                        vDSP_dotpr(x.baseAddress! + first, 1, row, 1, &y, vDSP_Length(taps))
                    } else {
                        for k in 0..<taps where first + k >= 0 && first + k < n { y += x[first + k] * row[k] }
                    }
                    return y
                }
                for c in chans.indices {
                    chans[c].withUnsafeBufferPointer { x in
                        var a = r
                        var b = old
                        var v = step
                        var l = left
                        for k in 0..<m {
                            var y = read(x, a)
                            if l > 0 {
                                let g = 0.5 - 0.5 * cos(Float(fade - l) / Float(fade) * .pi)
                                y = y * g + read(x, b) * (1 - g)
                                l -= 1
                            }
                            out[c][i + k] = y
                            v += grow
                            a += v
                            b += v
                        }
                    }
                }
            }
            for _ in 0..<m {
                step += grow
                r += step
                old += step
            }
            left = max(0, left - m)
            step = next
            i += m
        }
        return out
    }

    /// A voice moved in pitch and time. Playing it faster or slower makes the singer smaller or bigger, which can't be heard for a correction.
    /// From a semitone on, and where a size of its own is asked for, a filter puts the colour of the voice back to where it was sung.
    static func voice(
        _ chans: [[Float]], track: PitchTrack, map: TimeMap, length: Int, shift: (Double) -> Double, formant: (Double) -> Double
    ) -> [[Float]] {
        let h = Double(PitchTrack.hop) / engineRate
        var by = track.midi.indices.map { Float(shift((Double($0) + 0.5) * h)) }
        // An S or a breath has no pitch to move. Only short gaps inside a note go along.
        var i = 0
        while i < by.count {
            guard track.midi[i] <= 0 else {
                i += 1
                continue
            }
            var j = i
            while j < by.count, track.midi[j] <= 0 { j += 1 }
            if j - i > 8 { for k in i..<j { by[k] = 0 } }
            i = j
        }
        let y = sliding(chans, track: track, map: map, length: length, shift: { by.isEmpty ? 0 : Tuner.at(by, $0) })
        /// How much of the size that was lost is put back, and the size that's wanted, for a moment of the recording.
        func size(_ s: Double) -> (moved: Double, want: Double, pitch: Double) {
            let k = min(track.midi.count - 1, max(0, Int(s / h)))
            guard k >= 0 else { return (0, 0, 0) }
            let m = Double(by[k])
            let v = track.midi[k] > 0
            return (m, v ? formant(s) : 0, v ? Pitch.frequency(Double(track.midi[k]) + m) : 200)
        }
        let step = 512
        guard length > 4096,
            stride(from: 0, to: length, by: step).contains(where: {
                let z = size(map.source(Double($0) / engineRate))
                return abs(z.moved) > 1 || abs(z.want) > 0.01
            })
        else { return y }
        return y.map { c in
            let size2 = 2048
            let half = size2 / 2
            let hz = engineRate / Double(size2)
            var sum = [Double](repeating: 0, count: half + 1)
            var env = [Float](repeating: 0, count: half)
            return Pictures.each(c, size: size2) { t, re, im in
                let z = size(map.source(max(0, Double(t * step - size2 / 2 + step)) / engineRate))
                // The filter comes in between one and two semitones, so nothing switches.
                let back = z.moved * min(1, max(0, abs(z.moved) - 1))
                let ratio = pow(2, (back - z.want) / 12)
                guard abs(ratio - 1) > 1e-4 else { return }
                // The colour without the notes: what lies within one harmonic of every place, taken together.
                for k in 0..<half {
                    sum[k + 1] = sum[k] + (k == 0 ? Double(re[0] * re[0]) : Double(re[k] * re[k]) + Double(im[k] * im[k]))
                }
                let w = max(1.5, z.pitch / hz)
                /// Everything below a frequency, for the mean over a stretch.
                func total(_ v: [Double], _ at: Double) -> Double {
                    let a = min(Double(half), max(0, at))
                    let b = min(half - 1, Int(a))
                    return v[b] + (v[b + 1] - v[b]) * (a - Double(b))
                }
                // Twice, so between two harmonics it goes evenly from one to the other and not in a step.
                for turn in 0..<2 {
                    let v = sum
                    for k in 0..<half {
                        let lo = max(0, Double(k) + 0.5 - w / 2)
                        let hi = min(Double(half), Double(k) + 0.5 + w / 2)
                        env[k] = Float((total(v, hi) - total(v, lo)) / (hi - lo)) + 1e-12
                    }
                    if turn == 0 { for k in 0..<half { sum[k + 1] = sum[k] + Double(env[k]) } }
                }
                var last: Float = 1
                for k in 1..<half {
                    let from = Double(k) * ratio
                    if from < Double(half - 2) {
                        let b = Int(from)
                        let f = Float(from - Double(b))
                        last = min(8, max(0.125, ((env[b] * (1 - f) + env[b + 1] * f) / env[k]).squareRoot()))
                    }
                    re[k] *= last
                    im[k] *= last
                }
            }
        }
    }
}
