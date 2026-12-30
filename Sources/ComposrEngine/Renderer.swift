import ComposrCore
import Foundation
import Synchronization

public struct Command: BitwiseCopyable {
    public enum Kind: UInt8, BitwiseCopyable { case play, stop, seek, metronome, silence, clickGain, clickSound }
    public var kind: Kind, a: Double = 0, b: Double = 0
    public init(_ kind: Kind, _ a: Double = 0, _ b: Double = 0) {
        self.kind = kind
        self.a = a
        self.b = b
    }
}
public struct LiveEvent: BitwiseCopyable {
    var track: UInt64, event: NoteEvent, host: UInt64
}

/// Produces audio. Used identically by the live output and offline renders, so exports match playback.
public final class Renderer: @unchecked Sendable {
    // Main side → audio side.
    private let pending = Atomic<UnsafeRawPointer?>(nil)
    private let retired = Ring<UnsafeRawPointer>(capacity: 64)
    public let commands = Ring<Command>(capacity: 256)
    let liveMain = Ring<LiveEvent>(capacity: 512), liveMIDI = Ring<LiveEvent>(capacity: 1024), liveRepeat = Ring<LiveEvent>(capacity: 512)
    /// Notes for instruments outside of this Mac.
    let outgoing = Ring<OutEvent>(capacity: 2048)
    /// When the buffer that's being made is heard, and how far into it this block is.
    private var outHost: UInt64 = 0, blockAt = 0
    /// Input monitoring: interleaved stereo pairs per hardware channel, supplied by the input callback.
    var input: InputFeed?

    // Audio-thread state.
    private var plan: Plan?
    private(set) var playing = false
    private var pos = 0, startAt = 0
    private var metronome = false, clickGain: Float = 0.35
    /// Which sound the metronome has, and into how many clicks a beat is divided.
    private var clickKind = 0, clickSplit = 1.0, clickSoft: Float = 1, clickFall: Float = 0.9965
    private var clickPhase: Float = 0, clickEnv: Float = 0, clickHz: Float = 1500
    private var lastL: Float = 0, lastR: Float = 0, offL: Float = 0, offR: Float = 0, hard = false, turn = Turn()
    private let monL = allocate(maxBlock * 8), monR = allocate(maxBlock), keyedL = allocate(maxBlock), keyedR = allocate(maxBlock)
    private let sine = Wavetable.sine

    // Audio side → anyone.
    private let seq = Atomic<UInt64>(0), aHost = Atomic<UInt64>(0), aPos = Atomic<Int64>(0), aFlags = Atomic<UInt64>(0)
    /// Seconds from pressing a key to hearing it.
    public let lag = RTFloat()
    public let peakL = RTFloat(), peakR = RTFloat(), load = RTFloat()
    /// The loudest it has been since the window last asked, so its meters can rest when there's nothing to show.
    public let heard = RTFloat()
    public let passes = Atomic<Int>(0), overloads = Atomic<Int>(0)
    /// Rolling mono tap for the spectrum display.
    /// What comes out of the master, without the metronome, for the loudness meter.
    public let master = Ring<SIMD2<Float>>(capacity: 32768)
    /// A finished song that's heard instead of this one while it's switched on.
    private let compared = Atomic<UnsafeRawPointer?>(nil)
    /// Whoever sets it keeps it alive for a moment after it's been replaced.
    func compare(_ c: Comparison?) {
        compared.store(c.map { UnsafeRawPointer(Unmanaged.passUnretained($0).toOpaque()) }, ordering: .releasing)
    }
    /// One track after its effects, for the spectrum behind its EQ. 0 is none.
    public let watched = Ring<Float>(capacity: 16384), watch = Atomic<UInt64>(0)

    public init() {}
    /// The plan that was playing goes too. It once stayed, with all its instruments and effects, after every export, preview and look at the mix: 76 MB each time an assistant listened to a song.
    deinit {
        if let p = pending.exchange(nil, ordering: .acquiringAndReleasing) { Unmanaged<Plan>.fromOpaque(p).release() }
        if let p = plan { Unmanaged.passUnretained(p).release() }
        collect()
        monL.deallocate()
        monR.deallocate()
        keyedL.deallocate()
        keyedR.deallocate()
    }

    // MARK: Main side

    public func publish(_ p: Plan) {
        if let old = pending.exchange(nil, ordering: .acquiringAndReleasing) {
            let o = Unmanaged<Plan>.fromOpaque(old).takeRetainedValue()
            if p.jump == nil { p.jump = o.jump }  // a move that was never heard still has to happen
        }
        if let old = pending.exchange(UnsafeRawPointer(Unmanaged.passRetained(p).toOpaque()), ordering: .acquiringAndReleasing) {
            Unmanaged<Plan>.fromOpaque(old).release()
        }
        collect()
    }
    /// Frees plans the audio thread is done with.
    /// The window's timer and the thread that prepares edits both come here, and the queue only takes one at a time: together they would free the same plan twice.
    public func collect() { cleaning.withLock { while let p = retired.pop() { Unmanaged<Plan>.fromOpaque(p).release() } } }
    private let cleaning = NSLock()

    public struct Clock { public var host: UInt64, sample: Int, playing: Bool }
    public var clock: Clock {
        while true {
            let s = seq.load(ordering: .acquiring)
            let c = Clock(
                host: aHost.load(ordering: .acquiring), sample: Int(aPos.load(ordering: .acquiring)),
                playing: aFlags.load(ordering: .acquiring) & 1 == 1)
            if s & 1 == 0, seq.load(ordering: .acquiring) == s { return c }
        }
    }
    /// A note from the repeating keys. They have a thread of their own, so also a queue of their own.
    func play(repeated e: NoteEvent, track: ID, host: UInt64) { liveRepeat.push(LiveEvent(track: trackKey(track), event: e, host: host)) }
    func play(live e: NoteEvent, track: ID, host: UInt64, midi: Bool = false) {
        (midi ? liveMIDI : liveMain).push(LiveEvent(track: trackKey(track), event: e, host: host))
    }

    // MARK: Audio side

    /// - Parameters:
    ///   - now: host time when this buffer was requested; places live notes inside it.
    ///   - out: host time when its first sample will be heard; 0 when offline.
    public func render(_ outL: Buf, _ outR: Buf, _ frames: Int, now: UInt64 = 0, out: UInt64 = 0) {
        outHost = out
        blockAt = 0
        adopt()
        while let c = commands.pop() {
            // The song a command was meant for was sent before it. It may have arrived since the look above, and "play" without a song was lost.
            adopt()
            run(c)
        }
        if out > now, now > 0 { lag.value = Float(HostTime.seconds(out - now) + Double(frames) / engineRate) }
        seq.add(1, ordering: .acquiringAndReleasing)
        aHost.store(out, ordering: .releasing)
        aPos.store(Int64(pos), ordering: .releasing)
        aFlags.store(playing ? 1 : 0, ordering: .releasing)
        seq.add(1, ordering: .acquiringAndReleasing)

        var at = 0
        while at < frames {
            var m = min(maxBlock, frames - at)
            if playing, let p = plan {
                if p.loopEnd > p.loopStart, pos < p.loopEnd { m = min(m, p.loopEnd - pos) }
                if pos < startAt { m = min(m, startAt - pos) }
            }
            blockAt = at
            live(liveMain, at, m, frames, now)
            live(liveMIDI, at, m, frames, now)
            live(liveRepeat, at, m, frames, now)
            block(outL + at, outR + at, m)
            at += m
        }
    }

    private func adopt() {
        guard let raw = pending.exchange(nil, ordering: .acquiringAndReleasing) else { return }
        let new = Unmanaged<Plan>.fromOpaque(raw).takeUnretainedValue()
        let old = plan
        let was = pos
        let beyond = old.map { $0.loopEnd > $0.loopStart && pos >= $0.loopEnd && $0.loop == new.loop } ?? false
        if let o = old {
            if o.slot != new.slot { hard = true }
            if new.jump == nil, !sameTempo(o, new) {
                pos = Int(new.sample(o.beat(Double(pos))).rounded())
                startAt = Int(new.sample(o.beat(Double(startAt))).rounded())
            }
        }
        plan = new
        if let j = new.jump {
            pos = Int(new.sample(j).rounded())
            if playing { startAt = pos }
            release(old ?? new)
            markJump(new)
        }
        // Playing on after the loop was a choice, and an edit doesn't undo it.
        if new.loopEnd > new.loopStart, pos >= new.loopEnd, playing, !beyond {
            pos = new.loopStart
            markJump(new)
        }
        for t in new.tracks { t.seek(pos) }
        if playing { hands(new) }
        if let o = old {
            if playing, pos >= startAt { glide(from: o, at: was, to: new) }
            // What was bent when its curve was taken away goes back to rest.
            for q in o.tracks where q.controls.count > 0 {
                guard let ins = q.instrument else { continue }
                for t in new.tracks where t.strip === q.strip && t.controls.count == 0 { hands(ins, SIMD3(repeating: 0)) }
            }
            rewire(from: o, to: new)
        }
        if playing, new.jump != nil || old?.slot != new.slot { chase(new) }
        if let o = old { retired.push(UnsafeRawPointer(Unmanaged.passUnretained(o).toOpaque())) }
    }
    /// A recording that's playing was changed: louder, tuned, another take. The new sound begins where the old one would have gone on and moves over within a few milliseconds.
    /// Where nothing changed the difference is nothing, so everything else goes on untouched.
    private func glide(from o: Plan, at was: Int, to n: Plan) {
        for t in n.tracks where !t.strip.jumped {
            for q in o.tracks where q.strip === t.strip && (q.regions.count > 0 || t.regions.count > 0) {
                let a = Renderer.sound(q, was)
                let b = Renderer.sound(t, pos)
                t.strip.offL += a.0 - b.0
                t.strip.offR += a.1 - b.1
                if t.regions.count == 0 {
                    t.strip.clipGain = 0
                    t.strip.trail = 480
                }
            }
        }
    }
    /// Effects that came, went or changed places are faded over. When that changes how long the channels wait for each other, everything is.
    private func rewire(from o: Plan, to n: Plan) {
        var all = o.latency != n.latency
        var most = n.latency
        for t in n.tracks {
            for q in o.tracks where q.strip === t.strip {
                var same = q.effects.count == t.effects.count
                if same { for i in 0..<t.effects.count where q.effects[i] !== t.effects[i] { same = false } }
                if !same { t.strip.swapped = t.lag }
                if q.edges.count == t.edges.count {
                    for i in 0..<t.edges.count {
                        most = max(most, n.latency + (t.edges[i].align?.n ?? 0))
                        if q.edges[i].align !== t.edges[i].align { all = true }
                    }
                }
            }
        }
        if all { turn.begin(wait: most) }
    }
    /// What the recordings of a channel sound like at one sample.
    @inline(__always) private static func sound(_ t: PlanTrack, _ at: Int) -> (Float, Float) {
        var l: Float = 0
        var r: Float = 0
        for k in 0..<t.regions.count {
            let g = t.regions.p[k]
            if g.start > at { break }
            let x = at - g.start
            let src = x + g.source
            guard x < g.length, src >= 0, src < g.count else { continue }
            let e = level(g, x)
            l += g.l[src] * e
            r += g.r[src] * e
        }
        return (l, r)
    }
    @inline(__always) private static func level(_ g: Region, _ x: Int) -> Float {
        var e = g.gain
        if x < g.fadeIn { e *= shape(Float(x) / Float(g.fadeIn), g.inCurve) }
        let left = g.length - x
        if left < g.fadeOut { e *= shape(Float(left) / Float(g.fadeOut), g.outCurve) }
        return e
    }
    /// The same curves as `FadeCurve`, for the audio thread.
    @inline(__always) private static func shape(_ x: Float, _ c: UInt8) -> Float {
        switch c {
        case 1: sinf(x * .pi / 2)
        case 2: x * x
        case 3: 1 - (1 - x) * (1 - x)
        case 4: x * x * (3 - 2 * x)
        default: x
        }
    }
    private func sameTempo(_ a: Plan, _ b: Plan) -> Bool {
        guard a.segs.count == b.segs.count else { return false }
        for i in 0..<a.segs.count where a.segs.p[i].bpm != b.segs.p[i].bpm || a.segs.p[i].beat != b.segs.p[i].beat { return false }
        return true
    }
    private func markJump(_ p: Plan) { for t in p.tracks { t.strip.jumped = true } }
    private func release(_ p: Plan) {
        for t in p.tracks {
            away(t, .stop)
            t.instrument?.send(NoteEvent(kind: .allOff))
            if t.controls.count > 0, let ins = t.instrument { hands(ins, SIMD3(repeating: 0)) }
        }
    }
    @inline(__always) private func hands(_ ins: Instrument, _ v: SIMD3<Float>) {
        ins.send(NoteEvent(kind: .bend, value: v[0]))
        ins.send(NoteEvent(kind: .mod, value: v[1]))
        ins.send(NoteEvent(kind: .sustain, value: v[2]))
    }
    /// Puts wheels and pedal where they'd be by now. Tracks without any keep what's played by hand.
    private func hands(_ p: Plan) { for t in p.tracks where t.controls.count > 0 { if let ins = t.instrument { hands(ins, t.hands) } } }

    /// Hands an event over to an instrument outside, with the time its sound is due. Exports never do.
    @inline(__always) private func away(
        _ t: PlanTrack, _ k: OutEvent.Kind, _ pitch: Int32 = 0, _ v: Float = 0, long: Int = 0, at o: Int = 0
    ) {
        guard t.away, outHost > 0, let p = plan else { return }
        // As late as everything else that has to wait for effects that look ahead.
        let s = Double(blockAt + o + p.latency) / engineRate
        outgoing.push(
            OutEvent(
                track: t.key, kind: k, pitch: UInt8(max(0, min(127, pitch))), value: v, long: max(0, Float(long)) / sr,
                host: outHost &+ HostTime.host(s)))
    }
    private func away(_ t: PlanTrack, _ e: NoteEvent) {
        let o = Int(e.offset)
        switch e.kind {
        case .on: away(t, .on, e.pitch, e.value, long: max(0, e.length), at: o)
        case .off: away(t, .off, e.pitch, at: o)
        case .bend: away(t, .bend, 0, e.value, at: o)
        case .mod: away(t, .mod, 0, e.value, at: o)
        case .sustain: away(t, .sustain, 0, e.value, at: o)
        default: break
        }
    }
    private func run(_ c: Command) {
        switch c.kind {
        case .play:
            guard let p = plan else { return }
            // a: beat to start from (or stay put if negative infinity), b: beats of count-in.
            if c.a.isFinite { pos = Int(p.sample(c.a).rounded()) }
            startAt = pos
            if c.b > 0 { pos -= Int((c.b * 60 / p.seg(sample: Double(pos)).bpm * engineRate).rounded()) }
            playing = true
            passes.store(0, ordering: .releasing)
            for t in p.tracks { t.seek(startAt) }
            hands(p)
            markJump(p)
            chase(p)
        case .stop:
            playing = false
            if let p = plan { release(p) }
        case .seek:
            guard let p = plan else { return }
            pos = Int(p.sample(c.a).rounded())
            startAt = pos
            release(p)
            markJump(p)
            for t in p.tracks { t.seek(pos) }
            if playing {
                hands(p)
                chase(p)
            }
        case .metronome: metronome = c.a > 0
        case .clickGain: clickGain = Float(c.a)
        case .clickSound:
            clickKind = Int(c.a)
            clickSplit = max(1, c.b)
        case .silence: if let p = plan { for t in p.tracks { t.instrument?.send(NoteEvent(kind: .kill)) } }
        }
    }
    /// Starts notes that are already sounding at the current position, so playback from the middle isn't missing its pads.
    private func chase(_ p: Plan) {
        for t in p.tracks where t.kind == .instrument {
            guard let ins = t.instrument else { continue }
            var i = t.cursor - 1
            var looked = 0
            while i >= 0, looked < 1024 {
                let n = t.notes.p[i]
                let left = n.start + n.length - startAt
                if n.start < startAt, left > 4800 {
                    let e = NoteEvent(kind: .on, pitch: n.pitch, value: n.velocity, length: held(left, from: startAt, p), gated: n.gated)
                    ins.send(e)
                    away(t, e)
                }
                i -= 1
                looked += 1
            }
        }
    }

    /// Notes end where a loop in the middle of a song does, or a pad would pile up on itself round after round. Keys held by hand aren't touched.
    @inline(__always) private func held(_ n: Int, from s: Int, _ p: Plan) -> Int {
        p.loopStart > 0 && s < p.loopEnd ? max(1, min(n, p.loopEnd - s)) : n
    }

    private func live(_ ring: Ring<LiveEvent>, _ at: Int, _ m: Int, _ frames: Int, _ now: UInt64) {
        while let e = ring.peek() {
            // Presses that arrived during the last buffer keep their spacing inside this one: constant latency, no jitter.
            var o = 0
            if e.host > 0, now > 0 {
                o = Int(HostTime.seconds(Int64(bitPattern: e.host &- now)) * engineRate) + frames
                if o >= frames { o = frames - 1 }
            }
            if o >= at + m { return }
            _ = ring.pop()
            guard let p = plan else { continue }
            var ev = e.event
            ev.offset = Int32(max(0, o - at))
            for t in p.tracks where t.key == e.track {
                guard let ins = t.instrument else { continue }
                if let k = t.keys { k.play(ev, ins) } else { ins.send(ev) }
                away(t, ev)
            }
        }
    }

    private func block(_ outL: Buf, _ outR: Buf, _ n: Int) {
        guard let p = plan else {
            for i in 0..<n {
                outL[i] = 0
                outR[i] = 0
            }
            return
        }
        let s = p.seg(sample: Double(pos))
        let now = p.beat(Double(pos))
        var cx = FXContext(
            tempo: Float(s.bpm), beat: now, playing: playing, bar: Float(p.meter(now).bar), chord: p.chord(Double(pos)),
            scale: p.scale(Double(pos))
        )
        input?.read(n)
        let last = p.tracks.count - 1
        let sounding = playing && pos >= startAt
        let watching = watch.load(ordering: .relaxed)

        for (ti, t) in p.tracks.enumerated() {
            let st = t.strip
            let l = st.l
            let r = st.r
            if playing {
                for i in 0..<t.autos.count {
                    let a = t.autos.p[i]
                    a.target.pointee = a.value(Double(pos))
                }
            }
            st.params.smooth()
            // Buses start from what was sent to them.
            for i in 0..<n {
                l[i] = st.inL[i]
                r[i] = st.inR[i]
                st.inL[i] = 0
                st.inR[i] = 0
            }
            if sounding, let ins = t.instrument {
                while t.turn < t.controls.count, t.controls.p[t.turn].at < pos + n {
                    let c = t.controls.p[t.turn]
                    t.turn += 1
                    let w = NoteEvent(
                        kind: c.kind == 0 ? .bend : c.kind == 1 ? .mod : .sustain, value: c.value, offset: Int32(max(0, c.at - pos)))
                    ins.send(w)
                    away(t, w)
                }
                while t.cursor < t.notes.count, t.notes.p[t.cursor].start < pos + n {
                    let e = t.notes.p[t.cursor]
                    t.cursor += 1
                    let w = NoteEvent(
                        kind: .on, pitch: e.pitch, value: e.velocity, length: held(e.length, from: e.start, p),
                        offset: Int32(max(0, e.start - pos)), tied: e.tied, gated: e.gated)
                    ins.send(w)
                    away(t, w)
                }
            }
            if let k = t.keys, let ins = t.instrument { k.run(ins, p, at: pos, n, playing: sounding) }
            if let ins = t.instrument {
                ins.bpm = cx.tempo
                ins.process(l, r, n)
                if t.rests {
                    for i in 0..<n {
                        l[i] = 0
                        r[i] = 0
                    }
                }
            }
            if t.regions.count > 0 || st.clipGain > 0 || st.trail > 0 { clips(t, n, sounding) }
            if t.monitor, let f = input { f.add(t.input, t.stereoInput, l, r, n) }

            // Tracks with nothing sounding for ten seconds (longer than any echo) cost nothing.
            var peak: Float = 0
            for i in 0..<n { peak = max(peak, max(abs(l[i]), abs(r[i]))) }
            if peak < 1e-6, st.quiet > 480_000 {
                st.quiet += n
                for i in 0..<n {
                    st.keyL[i] = 0
                    st.keyR[i] = 0
                }
                if ti == last { finish(l, r, outL, outR, n, p) }
                continue
            }

            for (ei, fx) in t.effects.enumerated() {
                fx.params.smooth()
                let k = t.side.p[ei]
                if k >= 0, t.sidePads.p[ei] >= 0 {
                    fx.thumps(p.tracks[k], t.sidePads.p[ei], at: pos, n, playing: sounding, keyedL, keyedR)
                    cx.sideL = keyedL
                    cx.sideR = keyedR
                } else if k >= 0 {
                    cx.sideL = p.tracks[k].strip.keyL
                    cx.sideR = p.tracks[k].strip.keyR
                } else {
                    cx.sideL = nil
                    cx.sideR = nil
                }
                fx.run(l, r, n, cx, st.clipL, st.clipR)
            }
            if st.swapped >= 0 {
                st.turn.begin(wait: st.swapped)
                st.swapped = -1
            }
            st.turn.run(l, r, n)
            for i in 0..<n {
                st.keyL[i] = l[i]
                st.keyR[i] = r[i]
            }
            if t.key == watching { for i in 0..<n { watched.push((l[i] + r[i]) * 0.5) } }
            // Fader, pan and mute, ramped across the block.
            let g = dbToGain(st.params[0]) * t.lower
            let pan = st.params[1]
            st.open += ((t.audible ? 1 : 0) - st.open) * (st.fresh ? 1 : 0.12)
            if st.open < 0.0001 { st.open = 0 }
            let tl = g * min(1, 1 - pan) * st.open
            let tr = g * min(1, 1 + pan) * st.open
            // Panned as a whole, one side isn't turned down but moves over to the other.
            let toL = t.whole ? g * max(0, -pan) * st.open : 0
            let toR = t.whole ? g * max(0, pan) * st.open : 0
            if st.fresh {
                st.gl = tl
                st.gr = tr
                st.overL = toL
                st.overR = toR
                st.fresh = false
            }
            let dl = (tl - st.gl) / Float(n)
            let dr = (tr - st.gr) / Float(n)
            var pl: Float = 0
            var pr: Float = 0
            if toL + toR + st.overL + st.overR > 0 {
                let a = (toL - st.overL) / Float(n)
                let b = (toR - st.overR) / Float(n)
                var gl = st.gl
                var gr = st.gr
                for i in 0..<n {
                    gl += dl
                    gr += dr
                    st.overL += a
                    st.overR += b
                    // Divided by what the fader does to it in a moment.
                    let x = l[i]
                    let y = r[i]
                    l[i] = gl > 1e-6 ? x + y * st.overL / gl : x
                    r[i] = gr > 1e-6 ? y + x * st.overR / gr : y
                }
                st.overL = toL
                st.overR = toR
            }
            for i in 0..<n {
                st.gl += dl
                st.gr += dr
                l[i] *= st.gl
                r[i] *= st.gr
                pl = max(pl, abs(l[i]))
                pr = max(pr, abs(r[i]))
            }
            if !pl.isFinite || !pr.isFinite {
                for i in 0..<n {
                    l[i] = 0
                    r[i] = 0
                }
                pl = 0
                pr = 0
            }  // a runaway filter must not reach the speakers
            st.quiet = max(pl, pr) < 1e-6 ? st.quiet + n : 0
            st.peakL.peak(pl)
            st.peakR.peak(pr)

            if ti == last {
                finish(l, r, outL, outR, n, p)
                continue
            }
            for e in t.edges {
                let d = p.tracks[e.to].strip
                var g0: Float = 1
                var g1: Float = 1
                if e.gain >= 0 {
                    // Before the fader, but a muted track sends nothing.
                    g1 = dbToGain(st.params[2 + e.gain]) * (e.pre ? st.open * t.lower : 1)
                    g0 = st.sendGain[e.gain]
                    st.sendGain[e.gain] = g1
                    if g0 == 0, g1 == 0 { continue }
                }
                let k = (g1 - g0) / Float(n)
                let sl = e.pre ? st.keyL : l
                let sr = e.pre ? st.keyR : r
                if let a = e.align {
                    for i in 0..<n {
                        let g = g0 + k * Float(i)
                        a.a.write(sl[i])
                        a.b.write(sr[i])
                        d.inL[i] += a.a.at(a.n + 1) * g
                        d.inR[i] += a.b.at(a.n + 1) * g
                    }
                } else {
                    for i in 0..<n {
                        let g = g0 + k * Float(i)
                        d.inL[i] += sl[i] * g
                        d.inR[i] += sr[i] * g
                    }
                }
            }
        }
        if playing {
            pos += n
            if p.loopEnd > p.loopStart, pos == p.loopEnd {
                pos = p.loopStart
                startAt = min(startAt, pos)
                passes.add(1, ordering: .relaxed)
                for t in p.tracks { t.seek(pos) }
                hands(p)
                markJump(p)
                // A loop in the middle of a song: what was already sounding at its start comes in again.
                if p.loopStart > 0 {
                    startAt = pos
                    chase(p)
                }
            }
        }
    }

    private func clips(_ t: PlanTrack, _ n: Int, _ sounding: Bool) {
        let st = t.strip
        let cl = st.clipL
        let cr = st.clipR
        for i in 0..<n {
            cl[i] = 0
            cr[i] = 0
        }
        if sounding {
            for k in 0..<t.regions.count {
                let g = t.regions.p[k]
                if g.start >= pos + n { break }
                let a = max(0, g.start - pos)
                let b = min(n, g.start + g.length - pos)
                guard a < b else { continue }
                for i in a..<b {
                    let x = pos + i - g.start
                    let src = x + g.source
                    if src < 0 || src >= g.count { continue }
                    let e = Renderer.level(g, x)
                    cl[i] += g.l[src] * e
                    cr[i] += g.r[src] * e
                }
            }
        }
        if st.jumped {
            // Cover a cut in the audio with a 3 ms slide from the old value.
            st.offL = st.lastL - cl[0]
            st.offR = st.lastR - cr[0]
            st.jumped = false
        }
        let want: Float = sounding && t.regions.count > 0 ? 1 : 0
        if want == 0, st.clipGain > 0 {
            st.offL += st.lastL
            st.offR += st.lastR
        }
        st.clipGain = want
        for i in 0..<n {
            cl[i] += st.offL
            cr[i] += st.offR
            st.offL *= 0.98
            st.offR *= 0.98
            st.l[i] += cl[i]
            st.r[i] += cr[i]
        }
        st.lastL = cl[n - 1]
        st.lastR = cr[n - 1]
        st.trail = max(0, st.trail - n)
    }

    public let monoCheck = Atomic(false)
    private var monoNow: Float = 0
    private func finish(_ l: Buf, _ r: Buf, _ outL: Buf, _ outR: Buf, _ n: Int, _ p: Plan) {
        turn.run(l, r, n)
        if hard {
            offL = lastL - l[0]
            offR = lastR - r[0]
            hard = false
        }
        for i in 0..<n {
            outL[i] = l[i] + offL
            outR[i] = r[i] + offR
            offL *= 0.985
            offR *= 0.985
        }
        lastL = outL[n - 1]
        lastR = outR[n - 1]
        if playing { for i in 0..<n { master.push(SIMD2(outL[i], outR[i])) } }
        if let c = compared.load(ordering: .acquiring) {
            Unmanaged<Comparison>.fromOpaque(c).takeUnretainedValue().mix(outL, outR, n, playing: playing)
        }
        // Only for listening: how it holds up on a phone or in a club.
        let to: Float = monoCheck.load(ordering: .relaxed) ? 1 : 0
        if to > 0 || monoNow > 0 {
            let by = (to - monoNow) / Float(n)
            for i in 0..<n {
                monoNow += by
                let m = (outL[i] + outR[i]) * 0.5
                outL[i] += (m - outL[i]) * monoNow
                outR[i] += (m - outR[i]) * monoNow
            }
            monoNow = to
        }
        if playing, metronome || pos < startAt { click(outL, outR, n, p) } else { clickEnv = 0 }
        var a: Float = 0
        var b: Float = 0
        for i in 0..<n {
            a = max(a, abs(outL[i]))
            b = max(b, abs(outR[i]))
        }
        peakL.peak(a)
        peakR.peak(b)
        heard.peak(max(a, b))
    }
    private func click(_ l: Buf, _ r: Buf, _ n: Int, _ p: Plan) {
        for i in 0..<n {
            let s = Double(pos + i)
            let b = p.beat(s)
            var m = p.meter(b)
            var part = m.unit / clickSplit
            var next = m.beat + ((b - m.beat) / part).rounded(.up) * part
            // At another time signature the count begins again.
            if case let o = p.meter(next), o.beat > m.beat {
                m = o
                next = o.beat
                part = o.unit / clickSplit
            }
            // A click starts on the first sample at or after each beat.
            if clickEnv < 0.5, Int(p.sample(next).rounded()) == pos + i {
                let inBar = (next - m.beat).truncatingRemainder(dividingBy: m.bar)
                clickEnv = 1
                clickPhase = 0
                let first = abs(inBar) < 0.001 || abs(abs(inBar) - m.bar) < 0.001
                let whole = abs(((next - m.beat) / m.unit).rounded() - (next - m.beat) / m.unit) < 0.001
                // A click, a wood block, or a low, round tone that hides least in a loud beat.
                clickHz = clickKind == 1 ? (first ? 1250 : 880) : clickKind == 2 ? (first ? 880 : 440) : first ? 2100 : 1400
                clickFall = clickKind == 1 ? 0.9935 : clickKind == 2 ? 0.9985 : 0.9965
                clickSoft = whole ? 1 : 0.45
            }
            if clickEnv > 0.0005 {
                var y = sinCycles(clickPhase, sine) * clickEnv
                if clickKind == 1 {
                    y = y * 0.7 + sinCycles((clickPhase * 2.41).truncatingRemainder(dividingBy: 1), sine) * clickEnv * clickEnv * 0.5
                }
                y *= clickGain * clickSoft
                l[i] += y
                r[i] += y
                clickPhase += clickHz / sr
                clickEnv *= clickFall
            }
        }
    }
}

/// Mach host time in seconds.
public enum HostTime {
    static let scale: Double = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom) / 1e9
    }()
    public static var now: UInt64 { mach_absolute_time() }
    @inline(__always) static func seconds(_ d: Int64) -> Double { Double(d) * scale }
    public static func seconds(_ h: UInt64) -> Double { Double(h) * scale }
    public static func host(_ s: Double) -> UInt64 { UInt64(max(0, s) / scale) }
}

/// Lock-free path from the input device to the render callback, for hearing yourself through the track's effects.
final class InputFeed: @unchecked Sendable {
    let channels: Int, rate: Double
    private let buf: Buf, cap = 16384
    private let w = Atomic<Int>(0)
    private var rpos = 0.0, primed = false
    private let out: Buf
    private var got = 0
    init(channels: Int, rate: Double) {
        self.channels = channels
        self.rate = rate
        buf = allocate(channels * cap)
        out = allocate(channels * maxBlock)
    }
    deinit {
        buf.deallocate()
        out.deallocate()
    }
    func write(_ ch: Int, _ p: UnsafePointer<Float>, _ n: Int) {
        let at = w.load(ordering: .relaxed)
        let b = buf + ch * cap
        for i in 0..<n { b[(at + i) & (cap - 1)] = p[i] }
    }
    func advance(_ n: Int) { w.add(n, ordering: .releasing) }
    func read(_ n: Int) {
        let head = Double(w.load(ordering: .acquiring))
        let step = rate / engineRate
        let need = Double(n) * step + 2
        // Re-sync when too far behind (latency would grow) or starved.
        if !primed || head - rpos > 2048 || head - rpos < need {
            if head < 600 {
                got = 0
                return
            }
            rpos = head - max(need, 384)
            primed = true
        }
        for c in 0..<channels {
            let b = buf + c * cap
            for i in 0..<n {
                let x = rpos + Double(i) * step
                let j = Int(x)
                let f = Float(x - Double(j))
                out[c * maxBlock + i] = b[j & (cap - 1)] * (1 - f) + b[(j + 1) & (cap - 1)] * f
            }
        }
        rpos += Double(n) * step
        got = n
    }
    func add(_ ch: Int, _ stereo: Bool, _ l: Buf, _ r: Buf, _ n: Int) {
        guard got >= n, ch < channels else { return }
        let a = out + ch * maxBlock
        let b = stereo && ch + 1 < channels ? out + (ch + 1) * maxBlock : a
        for i in 0..<n {
            l[i] += a[i]
            r[i] += b[i]
        }
    }
}
