import ComposrCore
import Foundation
import Synchronization

public struct ExportOptions: Sendable {
    public var format = AudioFiles.Format.wav24
    public var scope = PlayScope.song
    /// Integrated loudness to aim for, or nil to leave the level alone.
    public var loudness: Double?
    public var ceiling = -1.0
    /// Room for the last echo and reverb. Silence at the end is cut off again.
    public var tail = 12.0
    public var rate = engineRate
    public var mono = false
    public var tags = SongTags()
    /// Stems as they're heard, or only what was played and sung, for somebody else to mix.
    public var stemEffects = true
    public init() {}
}
public struct Loudness: Sendable {
    public var integrated: Double, peak: Double
    /// The highest peak between the samples as well, when it was measured.
    public var truePeak: Double?
}

public enum Exporter {
    /// Renders with the same code as live playback, faster than real time.
    public static func render(
        _ song: Song, store: AudioStore, scope: PlayScope = .song, stem: ID? = nil, tail: Double = 4, progress: ((Double) -> Bool)? = nil
    ) -> [[Float]] {
        // A melody that's only there to sing along to belongs to nobody else's ears. Asked for by itself, it's rendered like any other track.
        let song = stem.map(song.isGuide) == true ? song : song.withoutGuides()
        let plan = Compiler(store: store).compile(song, CompileOptions(scope: scope, wait: true, stem: stem))
        let r = Renderer()
        r.publish(plan)
        r.commands.push(Command(.play, 0))
        let body = plan.length
        let n = body + Int(tail * engineRate)
        let chunk = 512
        var l = [Float](repeating: 0, count: n)
        var rr = l
        var stopped = false
        l.withUnsafeMutableBufferPointer { a in
            rr.withUnsafeMutableBufferPointer { b in
                var at = 0
                while at < n {
                    if !stopped, at >= body {
                        r.commands.push(Command(.stop))
                        stopped = true
                    }
                    let m = min(chunk, (stopped ? n : body) - at)
                    r.render(a.baseAddress! + at, b.baseAddress! + at, m)
                    at += m
                    while r.master.pop() != nil {}
                    if at % (chunk * 64) == 0, let progress, !progress(Double(at) / Double(n)) { return }
                }
            }
        }
        // Drop the silent end of the tail, then fade what little remains.
        var end = n
        while end > body, abs(l[end - 1]) < 1e-5, abs(rr[end - 1]) < 1e-5 { end -= 1 }
        end = min(n, end + 480)
        let fade = end == n && n > body ? min(end, Int(engineRate * 1.5), n - body) : min(480, end)  // still sounding: let it go gently
        for i in 0..<fade {
            let g = Float(i) / Float(fade)
            l[end - 1 - i] *= g
            rr[end - 1 - i] *= g
        }
        return [Array(l[..<end]), Array(rr[..<end])]
    }

    /// ITU-R BS.1770 integrated loudness with gating, and sample peak.
    public static func measure(_ x: [[Float]]) -> Loudness {
        var power = [Double]()
        var peak: Float = 0
        let hop = 4800
        for ch in x {
            // K-weighting at 48 kHz, coefficients from the standard.
            var a = (0.0, 0.0)
            var b = (0.0, 0.0)
            var acc = 0.0
            var k = 0
            var idx = 0
            for v in ch {
                peak = max(peak, abs(v))
                let i = Double(v)
                let y = 1.53512485958697 * i + a.0
                a.0 = -2.69169618940638 * i + 1.69065929318241 * y + a.1
                a.1 = 1.19839281085285 * i - 0.73248077421585 * y
                let z = y + b.0
                b.0 = -2 * y + 1.99004745483398 * z + b.1
                b.1 = y - 0.99007225036621 * z
                acc += z * z
                k += 1
                if k == hop {
                    if idx < power.count { power[idx] += acc / Double(hop) } else { power.append(acc / Double(hop)) }
                    idx += 1
                    acc = 0
                    k = 0
                }
            }
        }
        var blocks: [Double] = []
        if power.count >= 4 {
            for i in 0...(power.count - 4) { blocks.append((power[i] + power[i + 1] + power[i + 2] + power[i + 3]) / 4) }
        }
        func lufs(_ p: Double) -> Double { -0.691 + 10 * log10(max(p, 1e-12)) }
        let g1 = blocks.filter { lufs($0) > -70 }
        guard !g1.isEmpty else { return Loudness(integrated: -120, peak: Double(gainToDb(peak))) }
        let th = lufs(g1.reduce(0, +) / Double(g1.count)) - 10
        let g2 = g1.filter { lufs($0) > th }
        return Loudness(integrated: lufs(g2.reduce(0, +) / Double(max(1, g2.count))), peak: Double(gainToDb(peak)))
    }

    /// Moves to a target loudness, limiting transparently when the peaks would exceed the ceiling.
    static func master(_ x: [[Float]], to target: Double, ceiling: Double) -> [[Float]] {
        var y = x
        var gain = target - measure(x).integrated
        for _ in 0..<3 {
            y = x
            let k = EffectKind.find("limiter")!
            let lim = k.make(k)
            let n = x[0].count
            let g = Float(pow(10, min(0, gain) / 20))
            lim.params.apply(["gain": Float(max(0, gain)), "ceiling": Float(ceiling), "release": 0.15, "tp": 1])
            var padL = x[0].map { $0 * g } + [Float](repeating: 0, count: Limiter.look)
            var padR = x[1].map { $0 * g } + [Float](repeating: 0, count: Limiter.look)
            let total = n + Limiter.look
            padL.withUnsafeMutableBufferPointer { a in
                padR.withUnsafeMutableBufferPointer { b in
                    var at = 0
                    while at < total {
                        let m = min(64, total - at)
                        lim.params.smooth()
                        lim.process(a.baseAddress! + at, b.baseAddress! + at, m, FXContext())
                        at += m
                    }
                }
            }
            y = [padL, padR].map { Array($0[(Limiter.look - 1)...].prefix(n)) }
            let miss = target - measure(y).integrated
            if abs(miss) < 0.2 { break }
            gain = min(24, gain + miss)
        }
        return y
    }

    @discardableResult
    public static func export(_ song: Song, store: AudioStore, to url: URL, _ o: ExportOptions, progress: ((Double) -> Bool)? = nil) throws
        -> Loudness
    {
        var x = render(song, store: store, scope: o.scope, tail: o.tail, progress: progress)
        if let t = o.loudness { x = master(x, to: t, ceiling: o.ceiling) }
        try AudioFiles.finish(x, to: url, o)
        var m = measure(x)
        m.truePeak = Double(gainToDb(x.map(LoudnessMeter.truePeak).max() ?? 0))
        return m
    }
    /// One file per track, all the same length and start, plus nothing from the master chain.
    public static func stems(_ song: Song, store: AudioStore, to folder: URL, _ o: ExportOptions, progress: ((Double) -> Bool)? = nil)
        throws -> [URL]
    {
        var song = song.withoutGuides()
        if !o.stemEffects {
            for i in song.tracks.indices {
                song.tracks[i].effects = []
                song.tracks[i].sends = [:]
                if song.tracks[i].kind != .bus { song.tracks[i].output = nil }
            }
        }
        let list = song.tracks.filter { $0.kind != .bus && $0.kind != .master && !$0.mute }
        guard !list.isEmpty else { return [] }
        // A few at a time: every one of them holds the whole song in memory. All get the same length, however long each rings.
        let n = Compiler(store: store).compile(song, CompileOptions(scope: o.scope, wait: true)).length + Int(min(o.tail, 6) * engineRate)
        let whole = song
        let next = Mutex(0)
        let share = Mutex([Double](repeating: 0, count: list.count))
        let failed = Mutex<Error?>(nil)
        let stopped = Atomic(false)
        nonisolated(unsafe) let report = progress
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = list.enumerated().map { i, t in
            folder.appendingPathComponent(
                String(format: "%02d ", i + 1) + t.name.replacingOccurrences(of: "/", with: "-") + "." + o.format.ext)
        }
        DispatchQueue.concurrentPerform(iterations: min(4, list.count)) { _ in
            while !stopped.load(ordering: .relaxed),
                let i = next.withLock({ k -> Int? in
                    guard k < list.count else { return nil }
                    k += 1
                    return k - 1
                })
            {
                let x = render(whole, store: store, scope: o.scope, stem: list[i].id, tail: min(o.tail, 6)) { v in
                    let all = share.withLock {
                        $0[i] = v
                        return $0.reduce(0, +) / Double(list.count)
                    }
                    if report?(all * 0.99) == false { stopped.store(true, ordering: .relaxed) }
                    return !stopped.load(ordering: .relaxed)
                }
                guard !stopped.load(ordering: .relaxed) else { return }
                share.withLock { $0[i] = 1 }
                do {
                    var p = o
                    p.tags.title = o.tags.title.isEmpty ? "" : "\(o.tags.title), \(list[i].name)"
                    try AudioFiles.finish(
                        x.map { Array($0.prefix(n)) + [Float](repeating: 0, count: max(0, n - $0.count)) }, to: files[i], p)
                } catch {
                    failed.withLock { $0 = error }
                    stopped.store(true, ordering: .relaxed)
                }
            }
        }
        if let e = failed.withLock({ $0 }) { throw e }
        return stopped.load(ordering: .relaxed) ? [] : files
    }
}

/// Rendering a song takes hundreds of megabytes for a moment. macOS goes on counting them as Composr's until they're handed back.
public enum Memory {
    public static func giveBack() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) { malloc_zone_pressure_relief(nil, 0) }
    }
}
extension Exporter {
    /// Builds the wavetables and the kit every new song starts with ahead of first use, so nothing stalls later. Recorded instruments load in a third of a second or less, so they wait until a song needs them: the grand piano alone is 150 MB.
    public static func warmUp() {
        _ = Wavetable.all
        if let k = Presets.kits.first(where: { $0.name == "808 Kit" }) { _ = KitCache.shared.get(k) }
    }
}
