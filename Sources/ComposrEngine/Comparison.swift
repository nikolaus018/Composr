import Foundation
import Synchronization

/// Somebody else's finished song, to switch to while your own plays, at the same loudness.
/// Your song goes on silently, so switching back never loses your place.
public final class Comparison: @unchecked Sendable {
    private let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
    public let count: Int
    /// How loud all of it is, in LUFS, and where its loudest part begins, in seconds.
    public let loudness: Double, peak: Double, best: Double
    private let on = Atomic<Bool>(false), jump = Atomic<Int>(-1), place = Atomic<Int>(0)
    private let gain = RTFloat(1)
    // Audio side.
    private var at = 0, fade: Float = 0, level: Float = 1

    /// - Parameter x: left and right, at the engine's rate.
    public init?(_ x: [[Float]]) {
        guard let a = x.first, a.count > Int(engineRate) else { return nil }
        let b = x.count > 1 ? x[1] : a
        count = min(a.count, b.count)
        l = .allocate(capacity: count)
        r = .allocate(capacity: count)
        for i in 0..<count {
            l[i] = a[i]
            r[i] = b[i]
        }
        let m = Exporter.measure([a, b])
        loudness = m.integrated
        peak = m.peak
        // Half a minute that's louder than the rest is nearly always the hook.
        let hop = Int(engineRate)
        let power = stride(from: 0, to: count - hop, by: hop).map { s -> Double in
            var e = 0.0
            for i in stride(from: s, to: s + hop, by: 4) { e += Double(a[i] * a[i] + b[i] * b[i]) }
            return e
        }
        let long = min(30, power.count)
        var sum = power.prefix(long).reduce(0, +)
        var most = sum
        var from = 0
        for i in long..<max(long, power.count) {
            sum += power[i] - power[i - long]
            if sum > most * 1.001 {
                most = sum
                from = i - long + 1
            }
        }
        best = Double(from)
        at = from * hop
        place.store(at, ordering: .relaxed)
    }
    deinit {
        l.deallocate()
        r.deallocate()
    }
    public var isOn: Bool { on.load(ordering: .relaxed) }
    public var seconds: Double { Double(place.load(ordering: .relaxed)) / engineRate }
    /// Switches to it or back. `mine` is how loud your own song is in LUFS; the louder of the two is turned down for it, never the quieter one up into distortion.
    public func hear(_ yes: Bool, mine: Double) {
        var g = mine > -60 ? mine - loudness : 0
        g = min(g, max(0, -0.5 - peak))
        gain.value = Float(pow(10, max(-40, g) / 20))
        on.store(yes, ordering: .releasing)
    }
    public func go(to s: Double) {
        let i = min(count - 1, max(0, Int(s * engineRate)))
        place.store(i, ordering: .relaxed)
        jump.store(i, ordering: .releasing)
    }
    func mix(_ outL: Buf, _ outR: Buf, _ n: Int, playing: Bool) {
        let to: Float = playing && on.load(ordering: .acquiring) ? 1 : 0
        let j = jump.exchange(-1, ordering: .acquiringAndReleasing)
        if j >= 0 { at = j }
        if to == 0, fade == 0 { return }
        let g = gain.value
        if fade == 0 { level = g }
        for i in 0..<n {
            fade += min(1.0 / 480, max(-1.0 / 480, to - fade))
            level += (g - level) * 0.002
            if at >= count { at = 0 }
            outL[i] += (l[at] * level - outL[i]) * fade
            outR[i] += (r[at] * level - outR[i]) * fade
            at += 1
        }
        place.store(at, ordering: .relaxed)
    }
}
