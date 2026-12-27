import ComposrCore
import Foundation

/// Plays a held key or pad again and again on the grid, exactly in time with the song.
/// It works on a queue of its own, so a busy window can't make a roll stumble.
public final class NoteRepeat: @unchecked Sendable {
    public struct Hit: Sendable, Equatable {
        public var on: UInt64, off: UInt64
        /// Where in the song it was heard, or -1 while the song stood still.
        public var beat: Double
    }
    /// What the song is doing at a moment: the beat that's heard, whether it plays, beats per second, and the loop.
    public struct Moment: Sendable {
        public var beat: Double, playing: Bool, speed: Double, loop: ClosedRange<Double>?
        public init(beat: Double, playing: Bool, speed: Double, loop: ClosedRange<Double>? = nil) {
            self.beat = beat
            self.playing = playing
            self.speed = speed
            self.loop = loop
        }
    }
    private struct Key {
        var track: ID, pitch: Int, velocity: Double, grid: Double, pressed: UInt64, count = 0
        var hits: [Hit]
        /// The next time it sounds, and the time the one that's sounding ends.
        var next: UInt64, nextBeat: Double, end: UInt64?
    }
    private let lock = NSLock()
    private var keys: [Int: Key] = [:]
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "composr.repeat", qos: .userInteractive)
    private let moment: @Sendable (UInt64) -> Moment
    /// Seconds from when a note is sent to when it's heard. Notes in time with the song leave earlier by that much.
    private let lag: @Sendable () -> Double
    private let play: @Sendable (_ on: Bool, _ track: ID, _ pitch: Int, _ velocity: Double, _ host: UInt64) -> Void
    public init(
        moment: @escaping @Sendable (UInt64) -> Moment, lag: @escaping @Sendable () -> Double,
        play: @escaping @Sendable (Bool, ID, Int, Double, UInt64) -> Void
    ) {
        self.moment = moment
        self.lag = lag
        self.play = play
    }
    /// The grid line after a beat. One that's almost reached counts as the note just played, or pressing a little early would sound twice.
    static func line(after b: Double, _ g: Double) -> Double { ((b / g).rounded() + 1) * g }

    /// A key went down and has sounded once already. From now on it repeats, every `grid` beats.
    public func press(_ raw: Int, track: ID, pitch: Int, velocity: Double, grid: Double, host: UInt64) {
        lock.withLock {
            let m = moment(host)
            var k = Key(
                track: track, pitch: pitch, velocity: velocity, grid: grid, pressed: host,
                hits: [Hit(on: host, off: host, beat: m.playing ? m.beat : -1)], next: 0, nextBeat: 0, end: nil)
            k.end = host + HostTime.host(grid * 0.5 / max(0.1, m.speed))
            plan(&k, HostTime.now)
            keys[raw] = k
            arm()
        }
    }
    /// The key was let go. Gives back everything it played.
    public func release(_ raw: Int, host: UInt64) -> [Hit]? {
        lock.withLock {
            guard var k = keys.removeValue(forKey: raw) else { return nil }
            if k.end != nil { k.hits[k.hits.count - 1].off = max(host, k.hits.last!.on) }
            arm()
            return k.hits
        }
    }
    /// What a held key has played so far, for showing it.
    public func hits(_ raw: Int) -> [Hit]? { lock.withLock { keys[raw]?.hits } }

    private func plan(_ k: inout Key, _ now: UInt64) {
        let m = moment(now)
        let last = k.hits.last!
        guard m.playing, last.beat >= 0 else {
            // Without the song it counts from the press.
            k.count += 1
            k.next = k.pressed + HostTime.host(Double(k.count) * k.grid / max(0.1, m.speed))
            k.nextBeat = -1
            return
        }
        var b = Self.line(after: last.beat, k.grid)
        var ahead = b - m.beat
        if let l = m.loop {
            let long = l.upperBound - l.lowerBound
            if b >= l.upperBound - 1e-6 { b = l.lowerBound + max(0, b - l.upperBound) }
            ahead = b - m.beat
            if ahead < -long / 2 { ahead += long }
        }
        k.nextBeat = b
        let s = ahead / max(0.1, m.speed) - lag()
        // After a jump in the song it goes on from where the song is now.
        if s < -0.05 || s > k.grid * 2 / max(0.1, m.speed) {
            k.nextBeat = Self.line(after: m.beat, k.grid)
            k.next = now + HostTime.host(max(0, (k.nextBeat - m.beat) / max(0.1, m.speed) - lag()))
        } else {
            k.next = now + HostTime.host(max(0, s))
        }
    }
    private func arm() {
        guard let t = keys.values.flatMap({ [$0.next, $0.end ?? .max] }).min() else {
            timer?.cancel()
            timer = nil
            return
        }
        if timer == nil {
            let x = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            x.setEventHandler { [weak self] in self?.fire() }
            x.schedule(deadline: DispatchTime(uptimeNanoseconds: UInt64(HostTime.seconds(t) * 1e9)), leeway: .nanoseconds(0))
            timer = x
            x.resume()
        } else {
            timer!.schedule(deadline: DispatchTime(uptimeNanoseconds: UInt64(HostTime.seconds(t) * 1e9)), leeway: .nanoseconds(0))
        }
    }
    private func fire() {
        lock.withLock {
            let now = HostTime.now
            for r in keys.keys {
                var k = keys[r]!
                if let e = k.end, e <= now {
                    play(false, k.track, k.pitch, 0, e)
                    k.hits[k.hits.count - 1].off = e
                    k.end = nil
                }
                if k.next <= now {
                    if k.end != nil {
                        play(false, k.track, k.pitch, 0, k.next)
                        k.hits[k.hits.count - 1].off = k.next
                    }
                    play(true, k.track, k.pitch, k.velocity, k.next)
                    k.hits.append(Hit(on: k.next, off: k.next, beat: k.nextBeat))
                    k.end = k.next + HostTime.host(k.grid * 0.5 / max(0.1, moment(now).speed))
                    plan(&k, now)
                }
                keys[r] = k
            }
            arm()
        }
    }
}
