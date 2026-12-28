import Accelerate
import ComposrCore
import Foundation

extension Stretcher {
    /// Reads fractions of samples with everything up to the top of hearing intact.
    enum Fine {
        static let taps = 24
        static let phases = 1024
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
    /// and where there's nothing to correct it's the recording itself. The size of the voice goes along with the pitch: that can't be heard
    /// for a correction, but it can for a transposition, which `voice` is for.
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

    /// A corrected voice: slid along where it moves by up to two semitones, and rebuilt from its periods where it moves further or changes its size.
    static func corrected(
        _ chans: [[Float]], track: PitchTrack, map: TimeMap, length: Int, shift: (Double) -> Double, formant: (Double) -> Double
    ) -> [[Float]] {
        let block = 256
        let far = (0..<(length + block - 1) / block).map { k -> Bool in
            let s = map.source(Double(k * block) / engineRate)
            return abs(shift(s)) > 2 || abs(formant(s)) > 0.01
        }
        guard far.contains(true) else { return sliding(chans, track: track, map: map, length: length, shift: shift) }
        let big = voice(chans, track: track, map: map, length: length, shift: shift, formant: formant)
        guard far.contains(false) else { return big }
        var y = sliding(chans, track: track, map: map, length: length, shift: { min(2, max(-2, shift($0))) })
        var g: Float = far[0] ? 1 : 0
        for i in 0..<length {
            let want: Float = far[i / block] ? 1 : 0
            g += max(-1 / 480, min(1 / 480, want - g))
            if g > 0 { for c in y.indices { y[c][i] += (big[c][i] - y[c][i]) * g } }
        }
        return y
    }
}
