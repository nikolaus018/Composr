import Foundation

/// Everything an instrument can be told. `offset` is the exact sample inside the block where it happens.
struct NoteEvent {
    enum Kind: UInt8 { case on, off, sustain, bend, mod, allOff, kill }
    var kind: Kind
    var pitch: Int32 = 0
    var value: Float = 0
    /// Samples until release; −1 holds until an `off`.
    var length: Int = -1
    var offset: Int32 = 0
    var tied = false, gated = true
}

struct NoteState {
    var active = false, released = false, held = false, sustained = false
    var pitch: Int32 = 0
    var remain = Int.max
    var age: UInt32 = 0
    var gated = true
}

/// Shared voice handling. Blocks are split at every event and note end, so starts and releases land on their sample.
public class Instrument: @unchecked Sendable {
    public let params: ParamBlock
    let voices: Int
    let st: UnsafeMutablePointer<NoteState>
    private let queue: UnsafeMutablePointer<NoteEvent>
    private var queued = 0
    private var clock: UInt32 = 0
    private(set) var pedal = false
    var bend: Float = 0, mod: Float = 0
    /// How fast the song is, for what moves in time with it.
    var bpm: Float = 120
    /// How far each of the twelve notes is from the usual pitch, in semitones.
    private let offset: UnsafeMutablePointer<Float>
    private let heldKeys: UnsafeMutablePointer<Int32>
    private var heldCount = 0
    /// Samples since anything sounded; lets the renderer skip silent tracks.
    private(set) var idle = 0

    init(specs: [ParamSpec], voices: Int) {
        params = ParamBlock(specs)
        self.voices = voices
        st = .allocate(capacity: voices)
        st.initialize(repeating: NoteState(), count: voices)
        queue = .allocate(capacity: 256)
        heldKeys = .allocate(capacity: 128)
        offset = .allocate(capacity: 12)
        offset.initialize(repeating: 0, count: 12)
    }
    func tune(_ s: [Double]) { for i in 0..<12 { offset[i] = i < s.count ? Float(s[i]) : 0 } }
    /// The pitch a key plays at, with the song's tuning.
    @inline(__always) final func tuned(_ p: Int) -> Float { Float(p) + offset[((p % 12) + 12) % 12] }
    deinit {
        st.deallocate()
        queue.deallocate()
        heldKeys.deallocate()
        offset.deallocate()
    }

    // For subclasses.
    var isMono: Bool { false }
    /// Drums ring on past the end of an ungated note; everything else releases.
    var isOneShot: Bool { false }
    func start(_ v: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {}
    func release(_ v: Int) {}
    /// Adds `n` samples; returns false once the voice is silent.
    func render(_ v: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool { false }
    func prepare(_ n: Int) {}
    func finish(_ l: Buf, _ r: Buf, _ n: Int) {}

    func send(_ e: NoteEvent) {
        guard queued < 256 else { return }
        // Insertion keeps the queue in time order; notes at the same sample keep arrival order.
        var i = queued
        while i > 0, queue[i - 1].offset > e.offset {
            queue[i] = queue[i - 1]
            i -= 1
        }
        queue[i] = e
        queued += 1
    }

    func process(_ l: Buf, _ r: Buf, _ n: Int) {
        params.smooth()
        prepare(n)
        var at = 0
        var q = 0
        while at < n {
            while q < queued, Int(queue[q].offset) <= at {
                handle(queue[q])
                q += 1
            }
            let end = q < queued ? min(n, Int(queue[q].offset)) : n
            span(l + at, r + at, end - at)
            at = end
        }
        while q < queued {
            handle(queue[q])
            q += 1
        }
        queued = 0
        finish(l, r, n)
    }

    private func span(_ l: Buf, _ r: Buf, _ n: Int) {
        var any = false
        for v in 0..<voices where st[v].active {
            any = true
            var done = 0
            while done < n {
                if st[v].remain == 0 {
                    if pedal, !isOneShot {
                        st[v].sustained = true
                        st[v].remain = Int.max
                    } else {
                        letGo(v)
                    }
                }
                let m = st[v].released ? n - done : min(n - done, st[v].remain)
                if !st[v].released, st[v].remain != Int.max { st[v].remain -= m }
                if !render(v, l + done, r + done, m) {
                    st[v].active = false
                    break
                }
                done += m
            }
        }
        idle = any ? 0 : idle &+ n
    }
    private func letGo(_ v: Int) {
        if !st[v].released {
            st[v].released = true
            st[v].remain = Int.max
            if st[v].gated || !isOneShot { release(v) }
        }
    }

    private func handle(_ e: NoteEvent) {
        switch e.kind {
        case .on:
            clock &+= 1
            if e.length < 0 { pushKey(e.pitch) }
            let v: Int
            let reuse: Bool
            if isMono {
                v = 0
                reuse = st[0].active
                // Overlapping live keys and tied notes slide; anything else restarts the sound.
                let slide =
                    reuse
                    && (e.tied || (!st[0].released && st[0].held && e.length < 0)
                        || (st[0].remain > 0 && st[0].remain != Int.max && !st[0].released))
                begin(v, e)
                start(v, pitch: Int(e.pitch), velocity: e.value, tied: slide, reuse: reuse)
                return
            }
            for i in 0..<voices where st[i].active && st[i].pitch == e.pitch && !(st[i].released && (st[i].gated || !isOneShot)) {
                st[i].gated = true
                st[i].released = true
                st[i].remain = Int.max
                release(i)
            }
            v = freeVoice()
            reuse = false
            begin(v, e)
            start(v, pitch: Int(e.pitch), velocity: e.value, tied: false, reuse: reuse)
        case .off:
            popKey(e.pitch)
            for i in 0..<voices where st[i].active && st[i].held && st[i].pitch == e.pitch {
                if isMono, heldCount > 0 {
                    let back = heldKeys[heldCount - 1]
                    st[0].pitch = back
                    start(0, pitch: Int(back), velocity: 0, tied: true, reuse: true)
                } else if pedal {
                    st[i].sustained = true
                } else {
                    st[i].held = false
                    letGo(i)
                }
            }
        case .sustain:
            pedal = e.value > 0.5
            if !pedal {
                for i in 0..<voices where st[i].active && st[i].sustained {
                    st[i].sustained = false
                    st[i].held = false
                    letGo(i)
                }
            }
        case .bend: bend = e.value
        case .mod: mod = e.value
        case .allOff:
            heldCount = 0
            pedal = false
            for i in 0..<voices where st[i].active {
                st[i].gated = true
                st[i].held = false
                if !st[i].released { letGo(i) } else { release(i) }
            }
        case .kill:
            heldCount = 0
            for i in 0..<voices { st[i].active = false }
        }
    }
    private func begin(_ v: Int, _ e: NoteEvent) {
        st[v] = NoteState(
            active: true, released: false, held: e.length < 0, sustained: false, pitch: e.pitch,
            remain: e.length < 0 ? Int.max : max(1, e.length), age: clock, gated: e.gated)
    }
    private func freeVoice() -> Int {
        var best = 0
        var bestScore = Int64.max
        for i in 0..<voices {
            if !st[i].active { return i }
            let score = Int64(st[i].age) + (st[i].released ? 0 : 1 << 32)
            if score < bestScore {
                bestScore = score
                best = i
            }
        }
        return best
    }
    private func pushKey(_ p: Int32) {
        popKey(p)
        if heldCount < 128 {
            heldKeys[heldCount] = p
            heldCount += 1
        }
    }
    private func popKey(_ p: Int32) {
        var j = 0
        for i in 0..<heldCount where heldKeys[i] != p {
            heldKeys[j] = heldKeys[i]
            j += 1
        }
        heldCount = j
    }
}
