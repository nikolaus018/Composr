import Accelerate
import Foundation

/// Band-limited single-cycle waves: `frames` morph positions, each at eleven octave-spaced bandwidths.
final class Wavetable: @unchecked Sendable {
    static let size = 2048, mips = 11
    let frames: Int
    let data: Buf
    init(frames: Int, _ harmonic: @escaping (_ frame: Float, _ h: Int) -> (amp: Float, phase: Float)) {
        self.frames = frames
        let n = Wavetable.size
        let stride = n + 3
        data = allocate(frames * Wavetable.mips * stride)
        let log2n = vDSP_Length(11)
        let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        defer { vDSP_destroy_fftsetup(setup) }
        var re = [Float](repeating: 0, count: n)
        var im = re
        for f in 0..<frames {
            let pos = frames == 1 ? 0 : Float(f) / Float(frames - 1)
            let hs = (1..<n / 2).map { harmonic(pos, $0) }
            var scale: Float = 1
            for m in 0..<Wavetable.mips {
                for i in 0..<n {
                    re[i] = 0
                    im[i] = 0
                }
                let top = max(1, (n / 2 - 1) >> m)
                for h in 1...top {
                    let (a, p) = hs[h - 1]
                    // Real signal a·sin(hx + p) as a conjugate pair.
                    let c = a * 0.5
                    re[h] = c * sin(p)
                    im[h] = -c * cos(p)
                    re[n - h] = c * sin(p)
                    im[n - h] = c * cos(p)
                }
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { i in
                        var s = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                        vDSP_fft_zip(setup, &s, 1, log2n, FFTDirection(FFT_INVERSE))
                    }
                }
                if m == 0 {
                    var rms: Float = 0
                    vDSP_rmsqv(re, 1, &rms, vDSP_Length(n))
                    var peak: Float = 0
                    vDSP_maxmgv(re, 1, &peak, vDSP_Length(n))
                    // Equal loudness between waves matters more than equal peaks.
                    scale = min(0.5 / max(rms, 1e-6), 1.6 / max(peak, 1e-6))
                }
                let out = data + (f * Wavetable.mips + m) * stride
                for i in 0..<n { out[i] = re[i] * scale }
                out[n] = out[0]
                out[n + 1] = out[1]
                out[n + 2] = out[2]
            }
        }
    }
    @inline(__always) func pointer(frame: Int, mip: Int) -> Buf { data + (frame * Wavetable.mips + mip) * (Wavetable.size + 3) }
    /// Smallest table whose top harmonic stays below Nyquist.
    @inline(__always) static func mip(_ inc: Float) -> Int {  // inc = cycles per sample
        let harmonics = 0.5 / max(inc, 1e-6)
        if harmonics >= 1023 { return 0 }
        return min(mips - 1, Int(ceil(log2(1023 / harmonics))))
    }

    static let names = [
        "Sine", "Saw", "Pulse", "Triangle", "Organ", "Strings", "Brass", "Flute", "Clarinet", "Oboe", "Sax", "Voice", "Digital", "Glass",
        "Growl", "Stack",
    ]
    static let all: [Wavetable] = {
        func rnd(_ h: Int, _ k: Int) -> Float {
            var n = Noise(UInt32(truncatingIfNeeded: h &* 7919 &+ k &* 104729 &+ 17))
            _ = n.next()
            _ = n.next()
            return n.unit()
        }
        func bump(_ h: Float, _ c: Float, _ w: Float) -> Float { exp(-((h - c) / w) * ((h - c) / w)) }
        let make: [() -> Wavetable] = [
            { Wavetable(frames: 5) { p, h in (h == 1 ? 1 : p * p * exp(-Float(h) * (2.6 - 2.2 * p)) * (h % 2 == 1 ? 1.6 : 0.5), 0) } },
            { Wavetable(frames: 5) { p, h in (pow(Float(h), -1 - p * 1.2), 0) } },
            { Wavetable(frames: 9) { p, h in (sin(.pi * Float(h) * (0.5 - 0.45 * p)) / Float(h), .pi / 2) } },
            { Wavetable(frames: 3) { p, h in h % 2 == 1 ? (pow(Float(h), -2 + p * 0.9) * ((h / 2) % 2 == 0 ? 1 : -1), 0) : (0, 0) } },
            {
                Wavetable(frames: 5) { p, h in
                    // Drawbars 16' 5⅓' 8' 4' 2⅔' 2' 1⅗' 1⅓' 1' as harmonics of the 16' stop.
                    let bars: [[Float]] = [
                        [4, 0, 8, 3, 0, 0, 0, 0, 0], [8, 8, 8, 0, 0, 0, 0, 0, 0], [8, 8, 8, 4, 0, 0, 0, 0, 2], [8, 6, 8, 8, 6, 5, 4, 4, 6],
                        [8, 8, 8, 8, 8, 8, 8, 8, 8],
                    ]
                    guard let i = [1, 3, 2, 4, 6, 8, 10, 12, 16].firstIndex(of: h) else { return (0, 0) }
                    let b = bars[Int(p * 4 + 0.5)][i]
                    return (b == 0 ? 0 : pow(10, (b - 8) * 3 / 20), rnd(h, 1) * 6)
                }
            },
            {
                Wavetable(frames: 5) { p, h in
                    let H = Float(h)
                    return (
                        pow(H, -1.05 - (1 - p) * 0.9) * (0.55 + 0.9 * rnd(h, 2)) * (1 + 0.8 * bump(H, 4, 2) + 0.5 * bump(H, 9, 3)),
                        rnd(h, 3) * 6.28
                    )
                }
            },
            {
                Wavetable(frames: 7) { p, h in
                    let H = Float(h)
                    let edge = 2.5 + 26 * p * p
                    return ((1 / (1 + pow(H / edge, 3.2))) * (0.75 + 0.5 * bump(H, 5, 3)) * pow(H, -0.35), 0)
                }
            },
            {
                Wavetable(frames: 5) { p, h in
                    let t: [Float] = [1, 0.42, 0.16, 0.06, 0.03, 0.015, 0.008]
                    return (h <= 7 ? t[h - 1] * pow(1.4, p * Float(min(h, 5) - 1)) : pow(Float(h), -4), rnd(h, 5) * 2)
                }
            },
            {
                Wavetable(frames: 5) { p, h in
                    let H = Float(h)
                    let odd = h % 2 == 1
                    return (odd ? pow(H, -1.1 - (1 - p) * 0.8) : pow(H, -1.6) * (h > 8 ? 0.5 : 0.08), 0)
                }
            },
            {
                Wavetable(frames: 5) { p, h in
                    let H = Float(h)
                    return ((0.35 + bump(H, 3, 1.6) * 1.2 + bump(H, 8, 3) * 0.5 * (0.4 + p)) * pow(H, -0.75 - (1 - p) * 0.4), 0)
                }
            },
            {
                Wavetable(frames: 5) { p, h in
                    let H = Float(h)
                    return (
                        (0.8 + bump(H, 2.5, 1.5) + 0.7 * bump(H, 7, 3)) * exp(-H * (0.26 - 0.19 * p)) * (0.7 + 0.6 * rnd(h, 8)),
                        rnd(h, 9) * 1.5
                    )
                }
            },
            { Wavetable(frames: 5) { p, h in (pow(Float(h), -1.55 + p * 0.6), 0) } },
            {
                Wavetable(frames: 8) { p, h in
                    let k = Int(p * 7 + 0.5)
                    return (h <= 40 ? pow(rnd(h, 20 + k), 3) * pow(Float(h), -0.35) : 0, rnd(h, 40 + k) * 6.28)
                }
            },
            { Wavetable(frames: 5) { p, h in ([1, 4, 7, 11, 16, 22, 29].contains(h) ? pow(Float(h), -0.9 + 0.6 * p) : 0, 0) } },
            {
                Wavetable(frames: 9) { p, h in
                    let H = Float(h)
                    let c = 2 + p * 22
                    return (pow(H, -1) * 0.5 + bump(H, c, 2 + c * 0.15) * 0.7 + bump(H, c * 2.1, 3) * 0.25, 0)
                }
            },
            {
                Wavetable(frames: 5) { p, h in
                    var a = pow(Float(h), -1.1)
                    if h % 2 == 0 { a += pow(Float(h / 2), -1.1) * p }
                    if h % 3 == 0 { a += pow(Float(h / 3), -1.1) * p * 0.8 }
                    return (a, 0)
                }
            },
        ]
        let out = UnsafeMutablePointer<Wavetable?>.allocate(capacity: make.count)
        out.initialize(repeating: nil, count: make.count)
        defer {
            out.deinitialize(count: make.count)
            out.deallocate()
        }
        nonisolated(unsafe) let o = out
        nonisolated(unsafe) let m = make
        DispatchQueue.concurrentPerform(iterations: make.count) { o[$0] = m[$0]() }
        return (0..<make.count).map { out[$0]! }
    }()
    static let sine: Buf = {
        let p = allocate(4100)
        for i in 0..<4100 { p[i] = Float(sin(Double(i) / 4096 * 2 * .pi)) }
        return p
    }()
}

/// Table sine; `x` in cycles, any range.
@inline(__always) func sinCycles(_ x: Float, _ t: Buf) -> Float {
    let f = x - x.rounded(.down)
    let p = f * 4096
    let i = Int(p)
    return t[i] + (t[i + 1] - t[i]) * (p - Float(i))
}
