import ComposrCore
import Foundation

struct TempoSegment { var beat: Double, sample: Double, bpm: Double }

/// Beats to samples and back, with a tempo per section.
public struct TempoMap: Equatable {
    var segs: [(beat: Double, sample: Double, bpm: Double)]
    public init(_ marks: [(beat: Double, bpm: Double)]) {
        segs = []
        for m in marks {
            if let l = segs.last {
                if l.bpm == m.bpm { continue }
                segs.append((m.beat, l.sample + (m.beat - l.beat) * 60 / l.bpm * engineRate, m.bpm))
            } else {
                segs.append((m.beat, 0, m.bpm))
            }
        }
        if segs.isEmpty { segs = [(0, 0, 120)] }
    }
    public func sample(_ beat: Double) -> Double {
        let s = segs.last { $0.beat <= beat } ?? segs[0]
        return s.sample + (beat - s.beat) * 60 / s.bpm * engineRate
    }
    public func beat(_ sample: Double) -> Double {
        let s = segs.last { $0.sample <= sample } ?? segs[0]
        return s.beat + (sample - s.sample) / engineRate * s.bpm / 60
    }
    public func tempo(_ beat: Double) -> Double { (segs.last { $0.beat <= beat } ?? segs[0]).bpm }
    /// How time runs over a stretch in which the tempo changes, counted from its beginning. Nil where it doesn't change.
    public func flow(from a: Double, _ long: Double) -> Flow? {
        let z = a + long
        let inside = segs.filter { $0.beat > a + 1e-6 && $0.beat < z - 1e-6 }
        guard !inside.isEmpty else { return nil }
        let t = sample(a)
        let all = [a] + inside.map(\.beat) + [z]
        return Flow(beats: all.map { $0 - a }, secs: all.map { (sample($0) - t) / engineRate })
    }
    public static func == (a: TempoMap, b: TempoMap) -> Bool { a.segs.count == b.segs.count && zip(a.segs, b.segs).allSatisfy { $0 == $1 } }
}

/// Where the beats of a stretch fall in time, in seconds from where it begins.
public struct Flow: Hashable, Sendable {
    var beats: [Double], secs: [Double]
    private static func at(_ x: Double, _ a: [Double], _ b: [Double]) -> Double {
        let i = min(max(a.partitionIndex { $0 > x } - 1, 0), a.count - 2)
        let d = a[i + 1] - a[i]
        return b[i] + (d > 0 ? (x - a[i]) / d : 0) * (b[i + 1] - b[i])
    }
    public func seconds(_ beat: Double) -> Double { Flow.at(beat, beats, secs) }
    public func beat(_ s: Double) -> Double { Flow.at(s, secs, beats) }
    /// A recording made while the tempo changed: which second of it belongs where, at one tempo all through.
    public func bends(at bpm: Double) -> [(at: Double, to: Double)] { zip(secs, beats).map { ($0, $1 * 60 / bpm) } }
}

/// Fixed-size storage the audio thread can walk without touching reference counts of its elements.
final class Block<T>: @unchecked Sendable {
    let p: UnsafeMutablePointer<T>, count: Int
    init(_ a: [T]) {
        count = a.count
        p = .allocate(capacity: max(1, count))
        a.withUnsafeBufferPointer { if count > 0 { p.initialize(from: $0.baseAddress!, count: count) } }
    }
    deinit {
        p.deinitialize(count: count)
        p.deallocate()
    }
}

/// A wheel or pedal that reaches a value: 0 bend, 1 modulation, 2 sustain.
struct TimedControl {
    var at: Int, kind: UInt8, value: Float
    /// Where all three are once this one has arrived, so playback can begin anywhere.
    var all = SIMD3<Float>(repeating: 0)
}
struct TimedNote { var start: Int, length: Int, pitch: Int32, velocity: Float, tied: Bool, gated: Bool }
struct Region {
    var start: Int, length: Int, source: Int, gain: Float, fadeIn: Int, fadeOut: Int
    var l: Buf, r: Buf, count: Int
    var inCurve: UInt8 = 0, outCurve: UInt8 = 0
}
/// From this sample on the song is on this chord, one bit for each of the twelve notes.
struct MeterMark { var beat: Double, bar: Double, unit: Double }
struct ChordMark { var at: Double, notes: UInt16 }
struct AutoPoint { var at: Double, value: Float, curve: Float, hold: Bool }
struct AutoLane {
    var target: Buf  // one slot in a ParamBlock
    var min: Float, max: Float, log: Bool, stepped: Bool
    var points: UnsafeMutablePointer<AutoPoint>, count: Int
    func value(_ s: Double) -> Float {
        var n: Float
        if s <= points[0].at {
            n = points[0].value
        } else if s >= points[count - 1].at {
            n = points[count - 1].value
        } else {
            var lo = 0
            var hi = count - 1
            while hi - lo > 1 {
                let m = (lo + hi) / 2
                if points[m].at <= s { lo = m } else { hi = m }
            }
            let a = points[lo]
            let b = points[hi]
            if a.hold || b.at <= a.at {
                n = a.value
            } else {
                let x = Float((s - a.at) / (b.at - a.at))
                n = a.value + (b.value - a.value) * (a.curve == 0 ? x : pow(x, pow(4, -a.curve)))
            }
        }
        n = clampf(n, 0, 1)
        let v = log ? min * pow(max / min, n) : min + (max - min) * n
        return stepped ? v.rounded() : v
    }
}

/// Mixer state that outlives plan changes: gains, buffers, meters.
public final class Strip: @unchecked Sendable {
    let params: ParamBlock
    let l = allocate(maxBlock), r = allocate(maxBlock), inL = allocate(maxBlock), inR = allocate(maxBlock)
    let clipL = allocate(maxBlock), clipR = allocate(maxBlock)
    /// Signal before the fader, so a muted or turned-down track still triggers ducking.
    let keyL = allocate(maxBlock), keyR = allocate(maxBlock)
    var gl: Float = 0, gr: Float = 0, overL: Float = 0, overR: Float = 0, open: Float = 0, clipGain: Float = 0
    var lastL: Float = 0, lastR: Float = 0, offL: Float = 0, offR: Float = 0, jumped = false
    var quiet = 0, fresh = true
    /// Samples for which a recording that's gone still fades out.
    var trail = 0
    /// Its effects were added, removed or put in another order: how many samples the new ones need before anything comes out. −1 when nothing changed.
    var swapped = -1
    var turn = Turn()
    let sendGain: Buf
    public let peakL = RTFloat(), peakR = RTFloat()
    init(buses: [ID]) {
        params = ParamBlock(
            [ParamSpec("volume", "Volume", -60, 12, 0, .linear, "dB"), ParamSpec("pan", "Pan", -1, 1, 0)]
                + buses.map { ParamSpec("send." + $0, "Send", -60, 6, -60, .linear, "dB") })
        sendGain = allocate(max(1, buses.count))
    }
    deinit { for p in [l, r, inL, inR, clipL, clipR, keyL, keyR, sendGain] { p.deallocate() } }
}

/// Hands over from one sound to another without a click: the old one runs out from its last value while the new one rises.
struct Turn {
    static let over = 480
    private var at = Turn.over, l: Float = 0, r: Float = 0, lastL: Float = 0, lastR: Float = 0
    /// `wait` is how long the new sound stays empty at first, because of effects that look ahead.
    mutating func begin(wait: Int) {
        l = lastL
        r = lastR
        at = -wait
    }
    @inline(__always) mutating func run(_ a: Buf, _ b: Buf, _ n: Int) {
        if at < Turn.over {
            for i in 0..<n {
                let g = at <= 0 ? 0 : at >= Turn.over ? 1 : Float(at) / Float(Turn.over)
                a[i] = a[i] * g + l
                b[i] = b[i] * g + r
                l *= 0.985
                r *= 0.985
                at += 1
            }
        }
        lastL = a[n - 1]
        lastR = b[n - 1]
    }
}
/// A short delay that lines parallel paths up when another path has a look-ahead effect.
final class Align: @unchecked Sendable {
    var a: DelayLine, b: DelayLine, n: Int
    init(_ n: Int) {
        self.n = n
        a = DelayLine(n + 8)
        b = DelayLine(n + 8)
    }
    deinit {
        a.free()
        b.free()
    }
}
struct Edge { var to: Int, gain: Int, align: Align?, pre = false }  // gain −1 is the main output, otherwise a send index

final class PlanTrack: @unchecked Sendable {
    let id: ID, key: UInt64, kind: TrackKind
    let instrument: Instrument?
    let strip: Strip
    let effects: ContiguousArray<Effect>
    /// Which slot of the song each of them is, for the meters.
    let slots: [ID]
    /// Per effect: index of the track keying it, or −1.
    let side: Block<Int>
    /// And which of its drums alone, or −1 for all it plays.
    let sidePads: Block<Int32>
    let notes: Block<TimedNote>
    let controls: Block<TimedControl>
    /// What happens to keys played live on their way to the instrument.
    let keys: KeyEffects?
    var turn = 0
    let regions: Block<Region>
    let autos: Block<AutoLane>
    let edges: ContiguousArray<Edge>
    let audible: Bool
    let input: Int, stereoInput: Bool, monitor: Bool
    /// Panning moves both sides over instead of turning one of them down.
    let whole: Bool
    /// Turned down after its fader while somebody records.
    let lower: Float
    /// Its notes also go to an instrument outside, and then its own sound may rest.
    let away: Bool, rests: Bool
    /// How many samples its effects look ahead.
    let lag: Int
    /// Keeps automation points and audio alive as long as the plan is.
    let keep: [AnyObject]
    var cursor = 0
    init(
        id: ID, kind: TrackKind, instrument: Instrument?, strip: Strip, effects: [Effect], slots: [ID] = [], side: [Int],
        sidePads: [Int32] = [],
        notes: [TimedNote], controls: [TimedControl] = [], keys: KeyEffects? = nil,
        regions: [Region], autos: [AutoLane],
        edges: [Edge], audible: Bool, input: Int, stereoInput: Bool, monitor: Bool, whole: Bool = false, lower: Float = 1, away: Bool = false,
        rests: Bool = false, keep: [AnyObject]
    ) {
        self.id = id
        key = trackKey(id)
        self.kind = kind
        self.instrument = instrument
        self.strip = strip
        self.effects = ContiguousArray(effects)
        self.slots = slots
        self.side = Block(side)
        self.sidePads = Block(sidePads.isEmpty ? side.map { _ in -1 } : sidePads)
        self.notes = Block(notes)
        self.keys = keys
        var now = SIMD3<Float>(repeating: 0)
        self.controls = Block(
            controls.map {
                var c = $0
                now[Int(c.kind)] = c.value
                c.all = now
                return c
            })
        self.regions = Block(regions)
        self.autos = Block(autos)
        self.edges = ContiguousArray(edges)
        self.audible = audible
        self.input = input
        self.stereoInput = stereoInput
        self.monitor = monitor
        self.whole = whole
        self.lower = lower
        self.away = away
        self.rests = rests
        self.keep = keep
        lag = effects.reduce(0) { $0 + $1.latency }
    }
    /// Where wheels and pedal are by now.
    var hands: SIMD3<Float> { turn > 0 ? controls.p[turn - 1].all : SIMD3(repeating: 0) }
    func seek(_ s: Int) {
        var lo = 0
        var hi = notes.count
        while lo < hi {
            let m = (lo + hi) / 2
            if notes.p[m].start < s { lo = m + 1 } else { hi = m }
        }
        cursor = lo
        lo = 0
        hi = controls.count
        while lo < hi {
            let m = (lo + hi) / 2
            if controls.p[m].at < s { lo = m + 1 } else { hi = m }
        }
        turn = lo
    }
}
public func trackKey(_ id: ID) -> UInt64 { id.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } }

/// Everything the audio thread needs to play, fixed at compile time and swapped in whole.
public final class Plan: @unchecked Sendable {
    let tracks: ContiguousArray<PlanTrack>  // sources before the buses they feed; master last
    public let tempo: TempoMap
    let segs: Block<TempoSegment>
    /// The time signatures, from each beat one begins.
    let meters: Block<MeterMark>
    public let length: Int  // samples
    let loopStart: Int, loopEnd: Int
    /// The loop in beats, to tell whether it's still the same one after an edit.
    let loop: ClosedRange<Double>?
    /// How many samples later than its place on the timeline everything is heard, because of effects that look ahead.
    public let latency: Int
    /// How far a track is turned down because somebody records.
    public func lower(_ t: ID) -> Float? { tracks.first { $0.id == t }?.lower }
    /// Which version this is. A different slot means a different set of instruments.
    let slot: Int
    /// The notes of the key, from each moment it changes.
    let scales: Block<ChordMark>
    let chords: Block<ChordMark>
    /// Move here when adopted (beats).
    var jump: Double?
    init(
        tracks: [PlanTrack], tempo: TempoMap, bars: BarLines, lengthBeats: Double, loop: ClosedRange<Double>?, slot: Int,
        jump: Double?, latency: Int = 0, chords: [ChordMark] = [], scales: [ChordMark] = []
    ) {
        self.scales = Block(scales)
        self.chords = Block(chords)
        self.tracks = ContiguousArray(tracks)
        self.tempo = tempo
        meters = Block(bars.runs.map { MeterMark(beat: $0.beat, bar: $0.length, unit: $0.unit) })
        length = Int(tempo.sample(lengthBeats).rounded())
        segs = Block(tempo.segs.map { TempoSegment(beat: $0.beat, sample: $0.sample, bpm: $0.bpm) })
        loopStart = loop.map { Int(tempo.sample($0.lowerBound).rounded()) } ?? 0
        loopEnd = loop.map { Int(tempo.sample($0.upperBound).rounded()) } ?? 0
        self.slot = slot
        self.jump = jump
        self.loop = loop
        self.latency = latency
    }
    @inline(__always) func seg(sample: Double) -> TempoSegment {
        var i = segs.count - 1
        while i > 0, segs.p[i].sample > sample { i -= 1 }
        return segs.p[i]
    }
    /// The time signature at a beat.
    @inline(__always) func meter(_ beat: Double) -> MeterMark {
        var i = meters.count - 1
        while i > 0, meters.p[i].beat > beat + 1e-6 { i -= 1 }
        return meters.p[i]
    }
    @inline(__always) func chord(_ sample: Double) -> UInt16 {
        var i = chords.count - 1
        while i > 0, chords.p[i].at > sample { i -= 1 }
        return i < 0 ? 0 : chords.p[i].notes
    }
    @inline(__always) func scale(_ sample: Double) -> UInt16 {
        var i = scales.count - 1
        while i > 0, scales.p[i].at > sample { i -= 1 }
        return i < 0 ? 0xFFF : scales.p[i].notes
    }
    @inline(__always) func beat(_ sample: Double) -> Double {
        let s = seg(sample: sample)
        return s.beat + (sample - s.sample) / engineRate * s.bpm / 60
    }
    @inline(__always) func sample(_ beat: Double) -> Double {
        var i = segs.count - 1
        while i > 0, segs.p[i].beat > beat { i -= 1 }
        let s = segs.p[i]
        return s.sample + (beat - s.beat) * 60 / s.bpm * engineRate
    }
    public func strip(_ id: ID) -> Strip? { tracks.first { $0.id == id }?.strip }
    /// The effect that's working for a slot right now. None when it's switched off.
    public func effect(_ track: ID, _ slot: ID) -> Effect? {
        guard let t = tracks.first(where: { $0.id == track }), let i = t.slots.firstIndex(of: slot), i < t.effects.count else { return nil }
        return t.effects[i]
    }
    public func effects(_ id: ID) -> [Effect] { tracks.first { $0.id == id }.map { Array($0.effects) } ?? [] }
}
