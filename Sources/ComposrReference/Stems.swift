import Accelerate
import ComposrAssist
import ComposrCore
import CoreML
import Foundation

/// Left and right at 44.1 kHz, the rate the models were trained at.
struct Stereo {
    var left: [Float], right: [Float]
    var count: Int { left.count }
    var mono: [Float] {
        var o = [Float](repeating: 0, count: count)
        var h: Float = 0.5
        vDSP_vasm(left, 1, right, 1, &h, &o, 1, vDSP_Length(count))
        return o
    }
}
let listenRate = 44_100.0

/// The trained models. They're inside the app, so nothing else has to be installed for them.
public enum Models {
    static let names = ["StemRoformer", "BeatThis", "Structure"]
    static var places: [URL] {
        // The command-line tool has no app around it. It takes them from the project folder it's run in.
        (ProcessInfo.processInfo.environment["COMPOSR_MODELS"].map { [URL(fileURLWithPath: $0)] } ?? [])
            + [Bundle.main.resourceURL?.appendingPathComponent("Models"), URL(fileURLWithPath: "Models")].compactMap { $0 }
    }
    static func find(_ n: String) -> URL? {
        places.map { $0.appendingPathComponent(n + ".mlmodelc") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    /// They're too big for the repository, so a copy built from the source alone doesn't have them.
    static let missing = AssistError(
        "This copy of Composr was built without the models that listen to songs, so it can't hear references. The README says how to add them. Everything else works."
    )
    public static var ready: Bool { names.allSatisfy { find($0) != nil } }
    /// Core ML translates the models for this Mac's chip when they're first used and keeps the result, a third of a gigabyte. It does so again after every update of Composr, and never throws the old ones away: 14 updates had left almost 5 GB behind.
    /// - Returns: whether something was cleared.
    @discardableResult static func clear(_ caches: URL, for now: String) -> Bool {
        let mark = caches.appendingPathComponent("models.txt")
        guard (try? String(contentsOf: mark, encoding: .utf8)) != now else { return false }
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("com.apple.e5rt.e5bundlecache"))
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try? now.write(to: mark, atomically: true, encoding: .utf8)
        return true
    }
    /// Once, before the first model is loaded. What this version needs is made anew right after that.
    private static let cleared: Void = {
        guard Bundle.main.bundleURL.pathExtension == "app", let id = Bundle.main.bundleIdentifier, let u = find(names[0]),
            let c = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return }
        let made = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        clear(c.appendingPathComponent(id), for: "\(MCP.version) \(Int(made))")
    }()
    static func load(_ n: String) throws -> MLModel {
        guard let u = find(n) else { throw missing }
        _ = cleared
        let c = MLModelConfiguration()
        c.computeUnits = .cpuAndGPU
        return try MLModel(contentsOf: u, configuration: c)
    }
}

/// Splits a song into drums, bass, guitar, piano, voice and the rest: BS-RoFormer SW.
/// Chunks of the model's own length, half overlapping, faded over a tenth of a chunk, the song reflected past both ends.
final class StemSplitter {
    private let model: MLModel, stft: RoformerSTFT, chunk: Int
    let instruments: [String]
    init() throws {
        model = try Models.load("StemRoformer")
        let m = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String] ?? [:]
        instruments = (m["instruments"] ?? "").split(separator: ",").map(String.init)
        chunk = Int(m["chunk"] ?? "") ?? 588_800
        guard !instruments.isEmpty else { throw AssistError("The model that separates instruments is damaged. Install Composr again.") }
        stft = RoformerSTFT(chunk: chunk, hop: Int(m["hop"] ?? "") ?? 512)
    }
    func split(_ mix: Stereo, progress: (Double) -> Void) throws -> [String: Stereo] {
        let size = chunk
        let step = chunk / 2
        let fade = chunk / 10
        let length = mix.count
        let border = size - step
        let padded = length > 2 * border
        let source = padded ? [mix.left, mix.right].map { Self.reflect($0, by: border) } : [mix.left, mix.right]
        let total = source[0].count
        let count = instruments.count
        var window = [Float](repeating: 1, count: size)
        for i in 0..<fade {
            window[i] = Float(i) / Float(fade - 1)
            window[size - 1 - i] = window[i]
        }
        let out = UnsafeMutablePointer<Float>.allocate(capacity: count * 2 * total)
        out.initialize(repeating: 0, count: count * 2 * total)
        defer { out.deallocate() }
        var weight = [Float](repeating: 0, count: total)
        let frames = stft.frames
        let rows = 2 * RoformerSTFT.bins
        let input = try MLMultiArray(shape: [1, NSNumber(value: rows), NSNumber(value: frames), 2], dataType: .float32)
        let spec = input.dataPointer.assumingMemoryBound(to: Float.self)
        var part = [Float](repeating: 0, count: size)
        var raw = [Float]()
        nonisolated(unsafe) let inverses = (0..<count).map { _ in RoformerSTFT(chunk: chunk, hop: stft.hop) }
        let starts = Array(stride(from: 0, to: total, by: step))
        for (n, start) in starts.enumerated() {
            try Task.checkCancellation()
            let len = min(size, total - start)
            for c in 0..<2 {
                Self.fill(&part, from: source[c], start: start, count: len)
                stft.forward(part, channel: c, into: spec)
            }
            // Core ML hands back objects that only go away with the pool.
            try autoreleasepool {
                let o = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["spec": MLFeatureValue(multiArray: input)]))
                guard let masks = o.featureValue(for: "masks")?.multiArrayValue, masks.shape.count == 5 else {
                    throw AssistError("The instruments couldn't be separated.")
                }
                let n = zip(masks.shape, masks.strides).reduce(1) { $0 + ($1.0.intValue - 1) * $1.1.intValue }
                if raw.count != n { raw = [Float](repeating: 0, count: n) }
                raw.withUnsafeMutableBufferPointer { r in
                    if masks.dataType == .float16 {
                        var a = vImage_Buffer(data: masks.dataPointer, height: 1, width: vImagePixelCount(n), rowBytes: n * 2)
                        var b = vImage_Buffer(data: r.baseAddress!, height: 1, width: vImagePixelCount(n), rowBytes: n * 4)
                        vImageConvert_Planar16FtoPlanarF(&a, &b, 0)
                    } else {
                        r.baseAddress!.update(from: masks.dataPointer.assumingMemoryBound(to: Float.self), count: n)
                    }
                }
                let st = masks.strides.map(\.intValue)
                var w = window
                if start == 0 { for i in 0..<fade { w[i] = 1 } }
                if start + size >= total { for i in 0..<fade { w[size - 1 - i] = 1 } }
                let win = w
                raw.withUnsafeBufferPointer { r in
                    nonisolated(unsafe) let m = r.baseAddress!
                    nonisolated(unsafe) let out = out
                    nonisolated(unsafe) let spec = spec
                    DispatchQueue.concurrentPerform(iterations: count) { s in
                        var mask = [Float](repeating: 0, count: rows * frames * 2)
                        var y = [Float](repeating: 0, count: size)
                        // The lowest bin (two rows, left and right) stays silent, as in training.
                        for row in 2..<rows {
                            var at = s * st[1] + row * st[3]
                            let b = row * frames * 2
                            for t in 0..<frames {
                                mask[b + 2 * t] = m[at]
                                mask[b + 2 * t + 1] = m[at + st[4]]
                                at += st[2]
                            }
                        }
                        for c in 0..<2 {
                            inverses[s].inverse(spec: spec, mask: mask, channel: c, into: &y)
                            let o = out + (s * 2 + c) * total + start
                            vDSP_vma(y, 1, win, 1, o, 1, o, 1, vDSP_Length(len))
                        }
                    }
                }
                weight.withUnsafeMutableBufferPointer { o in
                    vDSP_vadd(o.baseAddress! + start, 1, w, 1, o.baseAddress! + start, 1, vDSP_Length(len))
                }
            }
            progress(Double(n + 1) / Double(starts.count))
        }
        let from = padded ? border : 0
        return Dictionary(
            uniqueKeysWithValues: instruments.enumerated().map { s, name in
                let v = (0..<2).map { c -> [Float] in
                    var v = [Float](repeating: 0, count: length)
                    weight.withUnsafeBufferPointer { w in
                        vDSP_vdiv(w.baseAddress! + from, 1, out + (s * 2 + c) * total + from, 1, &v, 1, vDSP_Length(length))
                    }
                    return v
                }
                return (name, Stereo(left: v[0], right: v[1]))
            })
    }
    static func reflect(_ x: [Float], by pad: Int) -> [Float] {
        let n = x.count
        var y = [Float](repeating: 0, count: n + 2 * pad)
        for i in 0..<pad {
            y[i] = x[pad - i]
            y[pad + n + i] = x[n - 2 - i]
        }
        y.replaceSubrange(pad..<(pad + n), with: x)
        return y
    }
    private static func fill(_ p: inout [Float], from s: [Float], start: Int, count: Int) {
        for i in 0..<count { p[i] = s[start + i] }
        guard count < p.count else { return }
        if count > p.count / 2 + 1 {
            for i in count..<p.count { p[i] = s[start + 2 * (count - 1) - i] }
        } else {
            for i in count..<p.count { p[i] = 0 }
        }
    }
}

/// `torch.stft` and `torch.istft` as the model uses them: 2048 points, periodic Hann, centred with reflection.
final class RoformerSTFT {
    static let nfft = 2048, bins = nfft / 2 + 1
    let chunk: Int, hop: Int, frames: Int
    private let setup: FFTSetup, window: [Float], envelope: [Float]
    private var frame = [Float](repeating: 0, count: nfft), re = [Float](repeating: 0, count: nfft / 2),
        im = [Float](repeating: 0, count: nfft / 2), padded: [Float]
    init(chunk: Int, hop: Int) {
        self.chunk = chunk
        self.hop = hop
        frames = chunk / hop + 1
        padded = [Float](repeating: 0, count: chunk + Self.nfft)
        setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
        let w = (0..<Self.nfft).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(Self.nfft))) }
        window = w
        var e = [Float](repeating: 0, count: chunk + Self.nfft)
        for t in 0..<frames where t * hop + Self.nfft <= e.count { for i in 0..<Self.nfft { e[t * hop + i] += w[i] * w[i] } }
        envelope = e
    }
    deinit { vDSP_destroy_fftsetup(setup) }
    private func fft(_ dir: Int) {
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { m in
                var s = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                let half = vDSP_Length(Self.nfft / 2)
                if dir == FFT_FORWARD {
                    frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, half) }
                }
                vDSP_fft_zrip(setup, &s, 1, 11, FFTDirection(dir))
                if dir == FFT_INVERSE {
                    frame.withUnsafeMutableBytes { vDSP_ztoc(&s, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, half) }
                }
            }
        }
    }
    /// One channel into the model's input: row bin·2 + channel, then time, then real and imaginary.
    func forward(_ x: [Float], channel: Int, into spec: UnsafeMutablePointer<Float>) {
        let n = Self.nfft
        let half = n / 2
        for i in 0..<half {
            padded[i] = x[half - i]
            padded[half + chunk + i] = x[chunk - 2 - i]
        }
        padded.replaceSubrange(half..<(half + chunk), with: x)
        for t in 0..<frames {
            for i in 0..<n { frame[i] = padded[t * hop + i] * window[i] }
            fft(FFT_FORWARD)
            for k in 0..<Self.bins {
                let a = k == half ? im[0] : re[k]
                let b = k == 0 || k == half ? 0 : im[k]
                let at = ((k * 2 + channel) * frames + t) * 2
                spec[at] = a / 2
                spec[at + 1] = b / 2
            }
        }
    }
    /// One channel of the spectrum times a mask, back to sound.
    func inverse(spec: UnsafePointer<Float>, mask: [Float], channel: Int, into out: inout [Float]) {
        let n = Self.nfft
        let half = n / 2
        vDSP_vclr(&padded, 1, vDSP_Length(padded.count))
        mask.withUnsafeBufferPointer { mask in
            for t in 0..<frames {
                for k in 0..<Self.bins {
                    let at = ((k * 2 + channel) * frames + t) * 2
                    let a = spec[at]
                    let b = spec[at + 1]
                    let c = mask[at]
                    let d = mask[at + 1]
                    let x = a * c - b * d
                    let y = a * d + b * c
                    if k == 0 {
                        re[0] = x
                    } else if k == half {
                        im[0] = x
                    } else {
                        re[k] = x
                        im[k] = y
                    }
                }
                fft(FFT_INVERSE)
                let at = t * hop
                for i in 0..<n { padded[at + i] += frame[i] / Float(n) * window[i] }
            }
        }
        for i in 0..<chunk {
            let e = envelope[half + i]
            out[i] = e > 1e-11 ? padded[half + i] / e : 0
        }
    }
}

/// Magnitudes of a windowed stretch. Not to be shared between threads.
final class Spectrum {
    let size: Int, window: [Float], width: Int
    private let log2n: vDSP_Length, setup: FFTSetup
    private var re: [Float], im: [Float], frame: [Float]
    private(set) var mags: [Float]
    /// `width` samples are looked at, padded with silence to `size` for finer steps between frequencies.
    init(size: Int, width: Int? = nil, symmetric: Bool = false) {
        self.size = size
        let w = width ?? size
        self.width = w
        log2n = vDSP_Length(log2(Double(size)))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = (0..<w).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(symmetric ? w - 1 : w))) }
        re = [Float](repeating: 0, count: size / 2)
        im = re
        mags = [Float](repeating: 0, count: size / 2 + 1)
        frame = [Float](repeating: 0, count: size)
    }
    deinit { vDSP_destroy_fftsetup(setup) }
    /// Centred on `at`, silence past both ends, or the sound mirrored there.
    func look(_ x: UnsafeBufferPointer<Float>, at c: Int, mirror: Bool = false) {
        let a = c - width / 2
        for k in 0..<width {
            var i = a + k
            if mirror {
                if i < 0 { i = -i }
                if i >= x.count { i = 2 * (x.count - 1) - i }
            }
            frame[k] = i >= 0 && i < x.count ? x[i] * window[k] : 0
        }
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { m in
                var s = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(size / 2)) }
                vDSP_fft_zrip(setup, &s, 1, log2n, FFTDirection(FFT_FORWARD))
                let dc = abs(r[0])
                let ny = abs(m[0])
                m[0] = 0
                vDSP_zvabs(&s, 1, &mags, 1, vDSP_Length(size / 2))
                mags[0] = dc
                mags[size / 2] = ny
            }
        }
        var h: Float = 0.5
        vDSP_vsmul(mags, 1, &h, &mags, 1, vDSP_Length(mags.count))
    }
}
/// Every n-th sample, with everything above the new limit taken out first.
func thinned(_ x: [Float], by n: Int) -> [Float] {
    let taps = 16 * n + 1
    let c = Double(taps - 1) / 2
    let cut = 0.45 / Double(n)
    var h = (0..<taps).map { i -> Float in
        let t = Double(i) - c
        let s = t == 0 ? 2 * cut : sin(2 * .pi * cut * t) / (.pi * t)
        return Float(s * (0.54 - 0.46 * cos(2 * .pi * Double(i) / Double(taps - 1))))
    }
    var sum: Float = 0
    vDSP_sve(h, 1, &sum, vDSP_Length(taps))
    vDSP_vsdiv(h, 1, &sum, &h, 1, vDSP_Length(taps))
    let pad = [Float](repeating: 0, count: taps / 2)
    let y = pad + x + pad + [Float](repeating: 0, count: n)
    let m = x.count / n
    var o = [Float](repeating: 0, count: m)
    vDSP_desamp(y, vDSP_Stride(n), h, &o, vDSP_Length(m), vDSP_Length(taps))
    return o
}
