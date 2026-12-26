import Foundation
import Synchronization

public typealias Buf = UnsafeMutablePointer<Float>
public let engineRate = 48000.0
let sr = Float(engineRate)
let maxBlock = 64

func allocate(_ n: Int) -> Buf {
    let p = Buf.allocate(capacity: n)
    p.initialize(repeating: 0, count: n)
    return p
}

/// Single-producer, single-consumer ring. Wait-free on both sides; `push` reports a full ring instead of waiting.
public final class Ring<T: BitwiseCopyable>: @unchecked Sendable {
    private let buf: UnsafeMutablePointer<T>
    private let mask: Int
    private let head = Atomic<Int>(0), tail = Atomic<Int>(0)
    public init(capacity: Int) {
        var n = 1
        while n < capacity { n <<= 1 }
        buf = .allocate(capacity: n)
        mask = n - 1
    }
    deinit { buf.deallocate() }
    @discardableResult public func push(_ v: T) -> Bool {
        let h = head.load(ordering: .relaxed)
        if h - tail.load(ordering: .acquiring) > mask { return false }
        (buf + (h & mask)).initialize(to: v)
        head.store(h + 1, ordering: .releasing)
        return true
    }
    public func pop() -> T? {
        let t = tail.load(ordering: .relaxed)
        if t == head.load(ordering: .acquiring) { return nil }
        let v = buf[t & mask]
        tail.store(t + 1, ordering: .releasing)
        return v
    }
    public func peek() -> T? {
        let t = tail.load(ordering: .relaxed)
        return t == head.load(ordering: .acquiring) ? nil : buf[t & mask]
    }
    /// How many more fit right now.
    public var room: Int { mask + 1 - count }
    public var count: Int { head.load(ordering: .acquiring) - tail.load(ordering: .acquiring) }
    public func clear() { while pop() != nil {} }
}

/// Small fast noise source.
struct Noise {
    var s: UInt32
    init(_ seed: UInt32 = 0x9E37_79B9) { s = seed | 1 }
    @inline(__always) mutating func next() -> Float {  // −1…1
        s ^= s << 13
        s ^= s >> 17
        s ^= s << 5
        return Float(Int32(bitPattern: s)) * (1 / 2_147_483_648)
    }
    @inline(__always) mutating func unit() -> Float { (next() + 1) * 0.5 }
}

@inline(__always) func dbToGain(_ db: Float) -> Float { db <= -60 ? 0 : exp(db * 0.115129255) }
@inline(__always) func gainToDb(_ g: Float) -> Float { 20 * log10(max(g, 1e-7)) }
@inline(__always) func clampf(_ x: Float, _ a: Float, _ b: Float) -> Float { min(max(x, a), b) }
@inline(__always) func semis(_ s: Float) -> Float { exp2(s / 12) }
/// Rational tanh, close enough for saturation and monotonic to ±3.
@inline(__always) func softclip(_ x: Float) -> Float {
    let c = clampf(x, -3, 3)
    let q = c * c
    return c * (27 + q) / (27 + 9 * q)
}
/// One-pole coefficient reaching ~63% in `t` seconds.
@inline(__always) func pole(_ t: Float) -> Float { t <= 0 ? 1 : 1 - exp(-1 / (t * sr)) }

/// Topology-preserving state-variable filter: stable under fast modulation.
struct SVF {
    var a: Float = 0, b: Float = 0
    var g: Float = 0.1, k: Float = 1, a1: Float = 0, a2: Float = 0, a3: Float = 0
    @inline(__always) mutating func set(_ hz: Float, _ q: Float) {
        g = tan(.pi * clampf(hz, 16, sr * 0.46) / sr)
        k = 1 / max(q, 0.3)
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }
    @inline(__always) mutating func copyCoefs(_ o: SVF) {
        g = o.g
        k = o.k
        a1 = o.a1
        a2 = o.a2
        a3 = o.a3
    }
    @inline(__always) mutating func tick(_ x: Float) -> (lp: Float, bp: Float, hp: Float) {
        let v3 = x - b
        let v1 = a1 * a + a2 * v3
        let v2 = b + a2 * a + a3 * v3
        a = 2 * v1 - a
        b = 2 * v2 - b
        return (v2, v1, x - k * v1 - v2)
    }
    mutating func reset() {
        a = 0
        b = 0
    }
}

struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0
    @inline(__always) mutating func tick(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
    enum Kind { case peak, lowShelf, highShelf, low, high, band }
    mutating func set(_ kind: Kind, _ hz: Float, _ q: Float, _ db: Float = 0) {
        let w = 2 * Float.pi * clampf(hz, 10, sr * 0.47) / sr
        let c = cos(w)
        let s = sin(w)
        let al = s / (2 * q)
        let A = pow(10, db / 40)
        var n0: Float
        var n1: Float
        var n2: Float
        var d0: Float
        var d1: Float
        var d2: Float
        switch kind {
        case .peak:
            n0 = 1 + al * A
            n1 = -2 * c
            n2 = 1 - al * A
            d0 = 1 + al / A
            d1 = n1
            d2 = 1 - al / A
        case .low:
            n1 = 1 - c
            n0 = n1 / 2
            n2 = n0
            d0 = 1 + al
            d1 = -2 * c
            d2 = 1 - al
        case .high:
            n1 = -(1 + c)
            n0 = -n1 / 2
            n2 = n0
            d0 = 1 + al
            d1 = -2 * c
            d2 = 1 - al
        case .band:
            n0 = al
            n1 = 0
            n2 = -al
            d0 = 1 + al
            d1 = -2 * c
            d2 = 1 - al
        case .lowShelf, .highShelf:
            let r = 2 * sqrt(A) * al
            let m: Float = kind == .lowShelf ? 1 : -1
            n0 = A * ((A + 1) - m * (A - 1) * c + r)
            n1 = m * 2 * A * ((A - 1) - m * (A + 1) * c)
            n2 = A * ((A + 1) - m * (A - 1) * c - r)
            d0 = (A + 1) + m * (A - 1) * c + r
            d1 = -m * 2 * ((A - 1) + m * (A + 1) * c)
            d2 = (A + 1) + m * (A - 1) * c - r
        }
        b0 = n0 / d0
        b1 = n1 / d0
        b2 = n2 / d0
        a1 = d1 / d0
        a2 = d2 / d0
    }
    /// Magnitude response in dB, for drawing curves.
    func response(_ hz: Float) -> Float {
        let w = 2 * Float.pi * hz / sr
        let c1 = cos(w)
        let s1 = sin(w)
        let c2 = cos(2 * w)
        let s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2
        let ni = b1 * s1 + b2 * s2
        let dr = 1 + a1 * c1 + a2 * c2
        let di = a1 * s1 + a2 * s2
        return 10 * log10(max(1e-9, (nr * nr + ni * ni) / (dr * dr + di * di)))
    }
}

/// Power-of-two circular delay with cubic reads.
struct DelayLine {
    let buf: Buf, mask: Int
    var w = 0
    init(_ samples: Int) {
        var n = 64
        while n < samples + 8 { n <<= 1 }
        buf = allocate(n)
        mask = n - 1
    }
    func free() { buf.deallocate() }
    @inline(__always) mutating func write(_ x: Float) {
        buf[w & mask] = x
        w &+= 1
    }
    /// `d` = 1 returns the newest sample.
    @inline(__always) func at(_ d: Int) -> Float { buf[(w &- d) & mask] }
    @inline(__always) func read(_ d: Float) -> Float {
        let i = Int(d)
        let f = d - Float(i)
        let y0 = at(i - 1)
        let y1 = at(i)
        let y2 = at(i + 1)
        let y3 = at(i + 2)
        let c1 = 0.5 * (y2 - y0)
        let c2 = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3
        let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
        return ((c3 * f + c2) * f + c1) * f + y1
    }
    @inline(__always) func linear(_ d: Float) -> Float {
        let i = Int(d)
        let f = d - Float(i)
        return at(i) + (at(i + 1) - at(i)) * f
    }
    mutating func clear() { buf.update(repeating: 0, count: mask + 1) }
}

/// Attack–decay–sustain–release with exponential segments.
struct Env {
    enum Stage: UInt8 { case off, attack, decay, release }
    var stage = Stage.off
    var level: Float = 0
    var aC: Float = 1, dC: Float = 1, sus: Float = 1, rC: Float = 1
    @inline(__always) mutating func set(_ a: Float, _ d: Float, _ s: Float, _ r: Float) {
        // The attack aims past 1, so it arrives in `a` seconds; decay and release reach −60 dB in their time.
        aC = a < 0.0006 ? 1 : 1 - exp(-1.6 / (a * sr))
        dC = 1 - exp(-6.9 / (max(d, 0.002) * sr))
        sus = s
        rC = 1 - exp(-6.9 / (max(r, 0.003) * sr))
    }
    @inline(__always) mutating func tick() -> Float {
        switch stage {
        case .attack:
            level += (1.253 - level) * aC
            if level >= 1 {
                level = 1
                stage = .decay
            }
        case .decay: level += (sus - level) * dC
        case .release:
            level -= level * rC
            if level < 0.00005 {
                level = 0
                stage = .off
            }
        case .off: break
        }
        return level
    }
    mutating func start() { stage = .attack }
    mutating func release() { if stage != .off { stage = .release } }
}

/// Audio-thread-safe float for meters and other values the UI polls.
public final class RTFloat: @unchecked Sendable {
    private let bits = Atomic<UInt32>(0)
    public init(_ v: Float = 0) { value = v }
    public var value: Float {
        get { Float(bitPattern: bits.load(ordering: .relaxed)) }
        set { bits.store(newValue.bitPattern, ordering: .relaxed) }
    }
    @inline(__always) func peak(_ v: Float) { if v > value { value = v } }
    /// Reads and clears, for peak meters.
    public func take() -> Float { Float(bitPattern: bits.exchange(0, ordering: .relaxed)) }
}
