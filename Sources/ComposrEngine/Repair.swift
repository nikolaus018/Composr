import AVFoundation
import Accelerate
import ComposrCore
import Foundation

/// Short pictures of the sound, changed one by one and put back together. Untouched, the sound comes back as it was.
enum Pictures {
    /// - Parameter change: gets the number of the picture and its spectrum, `size / 2` bins as real and imaginary parts, and may change it. The first bin holds the lowest and the highest frequency.
    static func each(_ x: [Float], size: Int = 1024, _ change: (Int, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Void)
        -> [Float]
    {
        let hop = size / 4
        let half = size / 2
        let log = vDSP_Length(size.trailingZeroBitCount)
        let frames = (x.count + size) / hop
        guard x.count > size, let fft = vDSP_create_fftsetup(log, FFTRadix(kFFTRadix2)) else { return x }
        defer { vDSP_destroy_fftsetup(fft) }
        let w = (0..<size).map { Float(sin(Double.pi * (Double($0) + 0.5) / Double(size))) }
        let re = allocate(half)
        let im = allocate(half)
        let f = allocate(size)
        defer {
            re.deallocate()
            im.deallocate()
            f.deallocate()
        }
        var out = [Float](repeating: 0, count: x.count)
        var s = DSPSplitComplex(realp: re, imagp: im)
        for t in 0..<frames {
            let at = t * hop - size + hop
            for i in 0..<size {
                let k = at + i
                f[i] = k >= 0 && k < x.count ? x[k] * w[i] : 0
            }
            f.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &s, 1, vDSP_Length(half)) }
            vDSP_fft_zrip(fft, &s, 1, log, FFTDirection(FFT_FORWARD))
            change(t, re, im)
            vDSP_fft_zrip(fft, &s, 1, log, FFTDirection(FFT_INVERSE))
            f.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&s, 1, $0, 2, vDSP_Length(half)) }
            for i in 0..<size {
                let k = at + i
                if k >= 0, k < x.count { out[k] += f[i] * w[i] }
            }
        }
        // Forward and back again doubles twice over, and four pictures lie on top of each other.
        var k = 1 / Float(size * 4)
        vDSP_vsmul(out, 1, &k, &out, 1, vDSP_Length(out.count))
        return out
    }
}

/// What can be mended in a recorded voice. Everything works ahead of time, so it knows what comes next, and nothing here makes up a sound that wasn't sung.
public enum Repair {
    // MARK: One spot

    /// Takes a bump, a click or a cough between two samples down to what sounds right before and after it. What isn't louder than its surroundings stays as it is, so a word it falls on is still there.
    static func mend(_ x: inout [Float], _ a: Int, _ b: Int) {
        let size = 2048
        let hop = size / 4
        let pad = Int(0.3 * engineRate)
        let lo = max(0, a - pad)
        let hi = min(x.count, b + pad)
        guard b - a > 48, hi - lo > size * 2 else { return }
        let part = Array(x[lo..<hi])
        let half = size / 2
        /// Where a picture begins and ends, in samples of the whole.
        func reach(_ t: Int) -> (Int, Int) { (lo + t * hop - size + hop, lo + t * hop + hop) }
        var before: [[Float]] = []
        var after: [[Float]] = []
        _ = Pictures.each(part, size: size) { t, re, im in
            let (p, q) = reach(t)
            guard p >= lo, q <= hi, q <= a || p >= b else { return }
            let m = (0..<half).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
            if q <= a { before.append(m) } else { after.append(m) }
        }
        /// What's usual there: the louder pictures count, and a tone may lie a little higher or lower.
        func usual(_ f: [[Float]]) -> [Float]? {
            guard !f.isEmpty else { return nil }
            let v = (0..<half).map { k in f.map { $0[k] }.sorted()[min(f.count - 1, f.count * 3 / 4)] }
            return (0..<half).map { k in
                let near = min(6, max(1, k / 16))
                return v[max(0, k - near)...min(half - 1, k + near)].max()!
            }
        }
        let u0 = usual(before)
        let u1 = usual(after)
        guard let first = u0 ?? u1, let last = u1 ?? u0 else { return }
        let y = Pictures.each(part, size: size) { t, re, im in
            let (p, q) = reach(t)
            guard q > a, p < b else { return }
            let at = Float(min(1, max(0, Double((p + q) / 2 - a) / Double(b - a))))
            for k in 0..<half {
                let most = first[k] * (1 - at) + last[k] * at
                let m = (re[k] * re[k] + im[k] * im[k]).squareRoot()
                if m > most, m > 1e-9 {
                    let g = most / m
                    re[k] *= g
                    im[k] *= g
                }
            }
        }
        let edge = min(240, (b - a) / 4)
        for i in max(0, a)..<min(x.count, b) {
            let k = min(1, Float(min(i - a, b - 1 - i)) / Float(max(1, edge)))
            x[i] += (y[i - lo] - x[i]) * k
        }
    }

    // MARK: Isolation

    /// Keeps the voice and takes out what isn't one, with the voice isolation that's part of macOS. A copy of the recording that comes out as it went in means it wasn't available.
    public static func isolate(_ x: [Float], _ amount: Double) -> [Float] {
        guard amount > 0.005, x.count > 4800, var y = isolated(x) else { return x }
        open(&y, x)
        let a = Float(min(1, amount))
        return x.indices.map { x[$0] + (y[$0] - x[$0]) * a }
    }
    /// The model that separates best stops at 11 kHz. What's above comes from the recording, as open as the model left the range just below.
    private static func open(_ y: inout [Float], _ x: [Float]) {
        func above(_ v: [Float], _ hz: Float) -> [Float] {
            var o = v
            for _ in 0..<2 {
                var f = SVF()
                f.set(hz, 0.7)
                for i in o.indices { o[i] = f.tick(o[i]).hp }
                o.reverse()
            }
            return o
        }
        let a = above(x, 5000)
        let b = above(y, 5000)
        let top = above(x, 10000)
        let old = above(y, 10000)
        var ea: Float = 0
        var eb: Float = 0
        var g: Float = 0
        let q = pole(0.004)
        for i in y.indices {
            let u = a[i] - top[i]
            let v = b[i] - old[i]
            ea += (u * u - ea) * q
            eb += (v * v - eb) * q
            let w = ea > 1e-12 ? min(1, eb / ea) : 0
            g += (w - g) * 0.01
            y[i] += top[i] * g - old[i]
        }
    }
    private static func isolated(_ x: [Float]) -> [Float]? {
        // It was made for speech at an ordinary level. Quiet takes are brought there first and taken back afterwards.
        var rms: Float = 0
        vDSP_rmsqv(x, 1, &rms, vDSP_Length(x.count))
        guard rms > 1e-6 else { return nil }
        let peak = max(x.max() ?? 0, -(x.min() ?? 0))
        let up = min(0.08 / rms, 0.9 / peak)
        let e = AVAudioEngine()
        let p = AVAudioPlayerNode()
        let u = AVAudioUnitEffect(
            audioComponentDescription: AudioComponentDescription(
                componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
                componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        guard let f = AVAudioFormat(standardFormatWithSampleRate: engineRate, channels: 1),
            let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(x.count)),
            let o = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 4096)
        else { return nil }
        b.frameLength = AVAudioFrameCount(x.count)
        for i in x.indices { b.floatChannelData![0][i] = x[i] * up }
        do {
            try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096)
            e.attach(p)
            e.attach(u)
            e.connect(p, to: u, format: f)
            e.connect(u, to: e.mainMixerNode, format: f)
            AudioUnitSetParameter(
                u.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0,
                Float(kAUSoundIsolationSoundType_Voice), 0)
            AudioUnitSetParameter(
                u.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
            try e.start()
            defer {
                p.stop()
                e.stop()
            }
            let late = Int((u.auAudioUnit.latency * engineRate).rounded())
            p.scheduleBuffer(b)
            p.play()
            var y: [Float] = []
            y.reserveCapacity(x.count + late + 4096)
            while y.count < x.count + late + 2400 {
                guard try e.renderOffline(4096, to: o) == .success, o.frameLength > 0 else { return nil }
                y += UnsafeBufferPointer(start: o.floatChannelData![0], count: Int(o.frameLength))
            }
            // It says how late it answers, but not always exactly. The two are laid on top of each other where they agree best.
            let off = lag(x, y, near: late)
            let back = 1 / up
            return x.indices.map {
                let k = $0 + off
                return k >= 0 && k < y.count ? y[k] * back : 0
            }
        } catch { return nil }
    }
    /// How many samples `y` runs behind `x`, looked for around a first guess.
    static func lag(_ x: [Float], _ y: [Float], near: Int, reach: Int = 2400) -> Int {
        let n = 48000
        let h = 4800
        guard x.count > n + 1 else { return near }
        // The loudest second says most.
        var at = 0
        var top: Float = 0
        for a in stride(from: 0, to: x.count - n, by: h) {
            var r: Float = 0
            x.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + a, 1, &r, vDSP_Length(n)) }
            if r > top {
                top = r
                at = a
            }
        }
        var best = near
        var most: Float = 0
        x.withUnsafeBufferPointer { a in
            y.withUnsafeBufferPointer { b in
                for d in (near - reach)...(near + reach) where at + d >= 0 && at + d + n <= b.count {
                    var s: Float = 0
                    vDSP_dotpr(a.baseAddress! + at, 1, b.baseAddress! + at + d, 1, &s, vDSP_Length(n))
                    if s > most {
                        most = s
                        best = d
                    }
                }
            }
        }
        return best
    }

    // MARK: Room

    /// How long the room rings, as the time to fall by 60 dB. Nothing dies away faster than the room lets it, so the quickest endings tell. Nil when there are too few.
    public static func ring(_ x: [Float]) -> Double? {
        let hop = 480
        let n = x.count / hop
        guard n > 100 else { return nil }
        var a = SVF()
        var b = SVF()
        a.set(500, 0.7)
        b.set(4000, 0.7)
        var e = [Float](repeating: -100, count: n)
        for i in 0..<n {
            var s: Float = 0
            for k in 0..<hop {
                let v = b.tick(a.tick(x[i * hop + k]).hp).lp
                s += v * v
            }
            e[i] = 10 * log10(s / Float(hop) + 1e-10)
        }
        let sorted = e.sorted()
        let loud = sorted[n * 95 / 100]
        let floor = max(sorted[n / 20] + 6, loud - 55)
        guard loud - floor > 26 else { return nil }
        var times: [Double] = []
        var i = 1
        while i < n - 8 {
            guard e[i] > loud - 14, e[i] >= e[i - 1], e[i + 1] < e[i] else {
                i += 1
                continue
            }
            // From here down to 25 dB below, without coming up again on the way.
            var j = i
            var low = e[i]
            while j + 1 < n, e[j + 1] < low + 2.5, e[j + 1] > max(floor, e[i] - 27) {
                j += 1
                low = min(low, e[j])
            }
            guard e[i] - e[j] > 18, j - i >= 3 else {
                i += 1
                continue
            }
            var s = (0.0, 0.0, 0.0, 0.0, 0.0)
            for k in i...j where e[i] - e[k] >= 4 {
                let q = Double(k - i)
                let v = Double(e[k])
                s = (s.0 + 1, s.1 + q, s.2 + v, s.3 + q * q, s.4 + q * v)
            }
            let d = s.0 * s.3 - s.1 * s.1
            if s.0 >= 3, d > 0 {
                let slope = (s.0 * s.4 - s.1 * s.2) / d
                if slope < -0.05 { times.append(60 / -slope * 0.01) }
            }
            i = j + 1
        }
        guard times.count >= 6 else { return nil }
        return times.sorted()[times.count / 4]
    }
    /// Takes the room's echo out. What a room still says of a moment ago can be worked out from what was there then, and is turned down in every part of the sound on its own.
    public static func dry(_ x: [Float], _ amount: Double, ring: Double? = nil) -> [Float] {
        guard amount > 0.005, x.count > 48000 / 4 else { return x }
        let a = Float(min(1, amount))
        let half = 512
        let hop = 256.0 / engineRate
        let back = 8
        // A dry recording has nothing to take out, however far the slider is up.
        let t = min(1.6, max(0.2, (ring ?? Repair.ring(x) ?? 0.4) * 1.3))
        let fall = Float(exp(-2 * 3 * log(10) / t * hop * Double(back)))
        let floor = pow(10, -(5 + 17 * a) / 20)
        let over = 1 + 0.9 * a
        var past = [[Float]](repeating: [Float](repeating: 0, count: half), count: back)
        var slow = [Float](repeating: 0, count: half)
        var now = slow
        var gain = [Float](repeating: 1, count: half)
        var last = gain
        let ease = Float(1 - exp(-hop / 0.02))
        return Pictures.each(x) { i, re, im in
            for k in 0..<half {
                let q = k == 0 ? re[0] * re[0] : re[k] * re[k] + im[k] * im[k]
                now[k] += (q - now[k]) * (q > now[k] ? 0.75 : 0.45)
                slow[k] += (q - slow[k]) * ease
            }
            let old = past[i % back]
            for k in 0..<half {  // Held notes keep most of themselves: only what falls away as fast as the room does is all room.
                let r = min(1, old[k] * fall * over / max(now[k], 1e-12))
                let q = r * r
                gain[k] = max(floor, (1 - q * q * r).squareRoot())
            }
            past[i % back] = slow
            for k in 0..<half {
                let g = (gain[max(0, k - 1)] + gain[k] * 2 + gain[min(half - 1, k + 1)]) / 4
                last[k] += (g - last[k]) * (g > last[k] ? 0.8 : 0.5)
                re[k] *= last[k]
                if k > 0 { im[k] *= last[k] } else { im[0] *= last[half - 1] }
            }
        }
    }

    // MARK: Breaths, pops and clicks

    /// Where someone breathes: a stretch without pitch, clearly quieter than the singing, that isn't an S and isn't just the room.
    static func breaths(_ x: [Float], _ t: PitchTrack) -> [Range<Int>] {
        let hop = PitchTrack.hop
        let n = min(t.midi.count, x.count / hop)
        guard n > 60 else { return [] }
        var hi = SVF()
        var hp = SVF()
        hi.set(4800, 0.7)
        hp.set(150, 0.7)
        var e = [Float](repeating: -100, count: n)
        var top = e
        for i in 0..<n {
            var s: Float = 0
            var h: Float = 0
            for k in 0..<hop {
                let v = hp.tick(x[i * hop + k]).hp
                let u = hi.tick(v).hp
                s += v * v
                h += u * u
            }
            e[i] = 10 * log10(s / Float(hop) + 1e-10)
            top[i] = 10 * log10(h / Float(hop) + 1e-10)
        }
        let sung = (0..<n).filter { t.midi[$0] > 0 }.map { e[$0] }.sorted()
        guard sung.count > 20 else { return [] }
        let loud = sung[sung.count * 3 / 4]
        let quiet = e.sorted()[n / 12]
        var out: [Range<Int>] = []
        var i = 0
        while i < n {
            // Louder than what the microphone hears when nobody does anything, and at least 11 dB under the singing.
            func fits(_ k: Int) -> Bool { t.midi[k] == 0 && e[k] > max(quiet + 7, loud - 46) && e[k] < loud - 11 && top[k] < e[k] - 1.2 }
            guard fits(i) else {
                i += 1
                continue
            }
            var j = i
            var miss = 0
            var good = 0
            while j < n, miss < 5 {
                if fits(j) {
                    miss = 0
                    good += 1
                } else {
                    miss += 1
                }
                j += 1
            }
            j -= miss
            // The end of a word fades away in less than that, and a breath has some height of its own.
            if j - i >= 21, j - i < 280, good * 10 > (j - i) * 8 {
                let top = e[i..<j].max()!
                let rises = e[i] < top - 3
                if rises || (i > 3 && t.midi[i - 4..<i].allSatisfy { $0 == 0 }) { out.append(i * hop..<j * hop) }
            }
            i = max(j, i + 1)
        }
        return out
    }
    public static func calm(_ x: [Float], _ amount: Double) -> [Float] {
        guard amount > 0.005 else { return x }
        var y = x
        let g = pow(10, Float(-26 * min(1, amount)) / 20)
        let edge = 960  // inside the breath, so the words around it keep their beginning and end
        for b in breaths(x, VoiceAnalysis.track(x)) {
            for i in b.lowerBound..<min(x.count, b.upperBound) {
                let d = Float(min(i - b.lowerBound, b.upperBound - i)) / Float(edge)
                let w = min(1, max(0, d))
                y[i] *= 1 + (g - 1) * w * w * (3 - 2 * w)
            }
        }
        return y
    }
    /// Blasts of air on P and B lie under the voice; clicks of the mouth are over in a few thousandths of a second. Both are turned down only while they last.
    public static func smooth(_ x: [Float], _ amount: Double) -> [Float] {
        guard amount > 0.005, x.count > 9600 else { return x }
        let a = Float(min(1, amount))
        let n = x.count
        var low = [Float](repeating: 0, count: n)
        var y = x
        // The lows, split off without a shift in time: once forwards, once backwards.
        var f = SVF()
        f.set(130, 0.6)
        for i in 0..<n { low[i] = f.tick(x[i]).lp }
        f = SVF()
        f.set(130, 0.6)
        for i in stride(from: n - 1, through: 0, by: -1) { low[i] = f.tick(low[i]).lp }
        func levels(_ v: [Float], _ h: Int) -> [Float] {
            (0..<n / h).map { k in
                var r: Float = 0
                v.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + k * h, 1, &r, vDSP_Length(h)) }
                return 20 * log10(r + 1e-6)
            }
        }
        let h = 480
        let el = levels(low, h)
        let rest = levels(zip(x, low).map { $0 - $1 }, h)
        let m = el.count
        let busy = el.sorted()[m * 85 / 100]
        var g = [Float](repeating: 0, count: m)
        for k in 2..<m - 1 {
            let usual = el[max(0, k - 60)..<min(m, k + 60)].sorted()
            let mid = usual[usual.count * 3 / 4]
            let over = min(el[k] - max(mid, busy - 6) - 5, el[k] - rest[k] + 1)
            if over > 0 {
                let c = -min(22, over * 1.6 + 3) * a
                for q in max(0, k - 1)...min(m - 1, k + 2) { g[q] = min(g[q], c) }
            }
        }
        var now: Float = 1
        for i in 0..<n {
            let w = pow(10, g[min(m - 1, i / h)] / 20)
            now += (w - now) * 0.004
            y[i] -= low[i] * (1 - now)
        }
        // Clicks: the uppermost part jumps up and is gone again.
        var top = [Float](repeating: 0, count: n)
        f = SVF()
        f.set(3500, 0.7)
        for i in 0..<n { top[i] = f.tick(y[i]).hp }
        let c = 48
        let et = levels(top, c)
        // What's taken away has to lie exactly on what's there, so it's split off once more, forwards and backwards. The copy above comes late by a part of a wave, and left half of every click.
        f = SVF()
        f.set(3000, 0.6)
        for i in 0..<n { top[i] = f.tick(y[i]).lp }
        f = SVF()
        f.set(3000, 0.6)
        for i in stride(from: n - 1, through: 0, by: -1) { top[i] = f.tick(top[i]).lp }
        for i in 0..<n { top[i] = y[i] - top[i] }
        let q = et.count
        let most = et.sorted()[q * 97 / 100]
        for k in 14..<max(14, q - 14) where et[k] > most - 34 {
            // A click of the mouth is over after two or three thousandths of a second. A T or a K goes on for five or more, and has to stay.
            guard (k - 6...k + 8).filter({ et[$0] > et[k] - 14 }).count <= 4 else { continue }
            let before = et[k - 12..<k - 4].sorted()[4]
            let after = et[k + 5..<k + 13].sorted()[4]
            let up = et[k] - max(before, after)
            guard up > 13, et[k] >= et[k - 1], et[k] >= et[k + 1] else { continue }
            let down = pow(10, -min(26, up) * a / 20)
            let s = (k - 3) * c
            let t = (k + 5) * c
            for i in s..<min(n, t) {
                let e = min(1, Float(min(i - s, t - i)) / Float(c))
                y[i] -= top[i] * (1 - down) * e
            }
        }
        return y
    }

    /// All of it, in the order in which one thing helps the next.
    static func steps(_ r: VoiceRepair, noise: Double) -> [(name: String, run: ([Float]) -> [Float])] {
        func n(_ v: Double) -> Int { Int((v * 100).rounded()) }
        var o: [(String, ([Float]) -> [Float])] = []
        if n(r.isolate) > 0 { o.append(("i\(n(r.isolate))", { isolate($0, Double(n(r.isolate)) / 100) })) }
        if n(noise) > 0 { o.append(("n\(n(noise))", { Denoiser.clean([$0], Double(n(noise)) / 100)[0] })) }
        if n(r.room) > 0 { o.append(("r\(n(r.room))", { dry($0, Double(n(r.room)) / 100) })) }
        if n(r.pops) > 0 { o.append(("p\(n(r.pops))", { smooth($0, Double(n(r.pops)) / 100) })) }
        if n(r.breaths) > 0 { o.append(("b\(n(r.breaths))", { calm($0, Double(n(r.breaths)) / 100) })) }
        if n(r.sibilance) > 0 { o.append(("s\(n(r.sibilance))", { ess($0, Double(n(r.sibilance)) / 100) })) }
        return o
    }
    /// Turns down the S sounds that stand out, and only while they last. The whole S goes down, not just its top: with that gone it sounds like a "th".
    /// - Parameter amount: how close to the loud notes an S may come. In released songs most peak 3 to 4 dB under them, which is what half of it aims for. An S that's already there stays as it was sung.
    public static func ess(_ x: [Float], _ amount: Double) -> [Float] {
        guard amount > 0.005, x.count > 9600 else { return x }
        let hop = Hurts.hop
        let f = Hurts.frames(x)
        let sorted = f.map(\.all).filter { $0 > -60 }.sorted()
        guard sorted.count > 50 else { return x }
        let loud = sorted[sorted.count * 4 / 5]
        let a = Float(min(1, amount))
        let most = loud - 6 * a
        var g = f.map { q -> Float in
            // An S has more above 5 kHz than in the body of the voice. A bright vowel hasn't, and stays.
            let s = min(1, max(0, (q.top - q.body) / 3))
            return -min(8, max(0, q.top - most)) * min(1, a * 3) * s
        }
        // It's down before the S begins, and back up right after it.
        g = g.indices.map { i in g[max(0, i - 1)...min(g.count - 1, i + 1)].min()! }
        var low = x
        var h = SVF()
        h.set(1500, 0.6)
        for i in low.indices { low[i] = h.tick(low[i]).lp }
        h = SVF()
        h.set(1500, 0.6)
        for i in low.indices.reversed() { low[i] = h.tick(low[i]).lp }
        var y = x
        for i in y.indices {
            let at = Float(i) / Float(hop) - 0.5
            let k = Int(at.rounded(.down))
            let a = g[min(g.count - 1, max(0, k))]
            let b = g[min(g.count - 1, max(0, k + 1))]
            let d = a + (b - a) * (at - Float(k))
            if d < -0.05 { y[i] -= (x[i] - low[i]) * (1 - pow(10, d / 20)) }
        }
        return y
    }
}
