import Accelerate
import Foundation

/// Takes steady noise out of a recording: hiss, hum, a fan, a cheap microphone. It learns the noise from the recording's own quiet moments,
/// so there's nothing to select, and turns down only what isn't clearly louder than that, in every part of the sound on its own.
public enum Denoiser {
    private static let size = 2048, hop = 512, half = 1024
    /// - Parameter amount: from 0 to 1. The noise goes down by up to 30 dB.
    public static func clean(_ x: [[Float]], _ amount: Double) -> [[Float]] { amount <= 0 ? x : x.map { one($0, Float(min(1, amount))) } }
    /// How far the noise lies under the voice, in decibels. Nil when there's too little to tell.
    public static func room(_ x: [Float]) -> Double? {
        let n = 2400
        let e = stride(from: 0, to: max(0, x.count - n), by: n).map { i -> Float in
            var r: Float = 0
            x.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + i, 1, &r, vDSP_Length(n)) }
            return r
        }.filter { $0 > 1e-5 }.sorted()
        guard e.count >= 20 else { return nil }
        return Double(20 * log10(e[e.count * 9 / 10] / max(1e-6, e[e.count / 20])))
    }
    private static func one(_ x: [Float], _ amount: Float) -> [Float] {
        let frames = (x.count + size) / hop
        guard x.count > size * 4, let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2)) else { return x }
        defer { vDSP_destroy_fftsetup(setup) }
        // The square root of a Hann window on the way in and out, so untouched sound comes back exactly.
        let w = (0..<size).map { Float(sin(Double.pi * Double($0) / Double(size))) }
        var re = [Float](repeating: 0, count: half)
        var im = re
        var frame = [Float](repeating: 0, count: size)
        func spectrum(_ t: Int) {
            let at = t * hop - size + hop
            for i in 0..<size {
                let k = at + i
                frame[i] = k >= 0 && k < x.count ? x[k] * w[i] : 0
            }
            re.withUnsafeMutableBufferPointer { a in
                im.withUnsafeMutableBufferPointer { b in
                    var s = DSPSplitComplex(realp: a.baseAddress!, imagp: b.baseAddress!)
                    frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(half)) }
                    vDSP_fft_zrip(setup, &s, 1, 11, FFTDirection(FFT_FORWARD))
                }
            }
        }
        func power(_ k: Int) -> Float { k == 0 ? re[0] * re[0] : re[k] * re[k] + im[k] * im[k] }
        // What each part of the sound falls to when nobody sings: a low percentile over the whole recording.
        // A few gaps of digital silence say nothing about the noise. Many of them mean that there is none.
        let step = max(1, frames / 3000)
        var seen: [[Float]] = Array(repeating: [], count: half)
        var t = 0
        var empty = 0
        var looked = 0
        while t < frames {
            spectrum(t)
            var all: Float = 0
            for k in 1..<half { all += power(k) }
            looked += 1
            if all > 1e-6 { for k in 0..<half { seen[k].append(power(k)) } } else { empty += 1 }
            t += step
        }
        guard seen[0].count > 30, empty * 10 < looked else { return x }
        var noise = [Float](repeating: 0, count: half)
        for k in 0..<half {
            vDSP_vsort(&seen[k], vDSP_Length(seen[k].count), 1)
            noise[k] = seen[k][seen[k].count * 15 / 100] * 4
        }  // a low percentile of noise lies well under its average
        var smooth = noise
        for k in 1..<half - 1 { smooth[k] = (noise[k - 1] + noise[k] * 2 + noise[k + 1]) / 4 }
        let floor = pow(10, -(6 + 24 * amount) / 20)
        let over = 1 + 1.2 * amount
        var gain = [Float](repeating: 1, count: half)
        var last = [Float](repeating: 0, count: half)
        var out = [Float](repeating: 0, count: x.count + size * 2)
        for t in 0..<frames {
            spectrum(t)
            gain.withUnsafeMutableBufferPointer { gain in
                last.withUnsafeMutableBufferPointer { last in
                    smooth.withUnsafeBufferPointer { smooth in
                        re.withUnsafeMutableBufferPointer { re in
                            im.withUnsafeMutableBufferPointer { im in
                                for k in 0..<half {
                                    // How much louder than the noise this is now, steadied by how it was a moment ago. Without that, single dots of noise chirp.
                                    let q = k == 0 ? re[0] * re[0] : re[k] * re[k] + im[k] * im[k]
                                    let p = q / max(1e-12, smooth[k] * over)
                                    let prior = 0.96 * last[k] + 0.04 * max(0, p - 1)
                                    let v = prior / (1 + prior)
                                    last[k] = v * v * p
                                    gain[k] = max(floor, v)
                                }
                                for k in 0..<half {
                                    let a = max(0, k - 1)
                                    let b = min(half - 1, k + 1)
                                    let g = (gain[a] + gain[k] * 2 + gain[b]) / 4
                                    re[k] *= g
                                    if k > 0 { im[k] *= g } else { im[0] *= g }
                                }
                            }
                        }
                    }
                }
            }
            re.withUnsafeMutableBufferPointer { a in
                im.withUnsafeMutableBufferPointer { b in
                    var s = DSPSplitComplex(realp: a.baseAddress!, imagp: b.baseAddress!)
                    vDSP_fft_zrip(setup, &s, 1, 11, FFTDirection(FFT_INVERSE))
                    frame.withUnsafeMutableBytes { vDSP_ztoc(&s, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half)) }
                }
            }
            let at = t * hop - size + hop
            for i in 0..<size {
                let k = at + i
                if k >= 0, k < x.count { out[k] += frame[i] * w[i] }
            }
        }
        // Forward and back again doubles twice over, and four frames lie on top of each other.
        let k = 1 / Float(size * 2) / 2
        return (0..<x.count).map { out[$0] * k }
    }
}
