import ComposrCore
import Foundation

/// Which keys are down on a track, and what they're playing. It outlives every plan, so an edit never leaves a note hanging. Only the audio thread touches it.
final class KeyState: @unchecked Sendable {
    static let most = 32
    /// How often each note sounds because of keys that are held.
    let count: UnsafeMutablePointer<UInt8>
    /// The notes each key started, as many as eight of them; −1 is none.
    let started: UnsafeMutablePointer<Int16>
    let pitch: UnsafeMutablePointer<Int16>, velocity: UnsafeMutablePointer<Float>
    var held = 0, step = 0
    /// Samples until the next step while the song stands still.
    var wait = 0
    var seed: UInt64 = 1
    init() {
        count = .allocate(capacity: 128)
        count.initialize(repeating: 0, count: 128)
        started = .allocate(capacity: 128 * 8)
        started.initialize(repeating: -1, count: 128 * 8)
        pitch = .allocate(capacity: Self.most)
        pitch.initialize(repeating: 0, count: Self.most)
        velocity = .allocate(capacity: Self.most)
        velocity.initialize(repeating: 0, count: Self.most)
    }
    deinit {
        count.deallocate()
        started.deallocate()
        pitch.deallocate()
        velocity.deallocate()
    }
    func clear() {
        for i in 0..<128 { count[i] = 0 }
        for i in 0..<128 * 8 { started[i] = -1 }
        held = 0
        step = 0
        wait = 0
    }
}

/// Note effects for keys played live: the same as for written notes, without allocating anything.
final class KeyEffects: @unchecked Sendable {
    private let map: Block<Int16>, arp: NoteEffects.Arp?, low: Float, high: Float, random: Float
    let state: KeyState
    /// Every instrument has one, also without any effects: then keys pass through, and one switched on or off while a key is down leaves no note hanging.
    init(_ fx: NoteEffects?, _ s: KeyState) {
        var m = [Int16](repeating: -1, count: 128 * 8)
        for p in 0..<128 { for (i, q) in (fx?.pitches(p) ?? [p]).prefix(8).enumerated() { m[p * 8 + i] = Int16(q) } }
        map = Block(m)
        arp = fx?.arp
        low = Float(fx?.low ?? 0)
        high = Float(fx?.high ?? 1)
        random = Float(fx?.random ?? 0)
        state = s
    }
    private func hit(_ v: Float) -> Float {
        state.seed = state.seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let r = random > 0 ? (Float(state.seed >> 40) / Float(1 << 24) * 2 - 1) * random * 0.5 : 0
        return min(1, max(0.02, low + (high - low) * v + r))
    }
    func play(_ e: NoteEvent, _ ins: Instrument) {
        let s = state
        switch e.kind {
        case .on:
            let k = Int(min(127, max(0, e.pitch)))
            if e.length >= 0 {
                // Something to listen to for a moment: the chord, but not the arpeggio.
                for i in 0..<8 where map.p[k * 8 + i] >= 0 {
                    var x = e
                    x.pitch = Int32(map.p[k * 8 + i])
                    x.value = hit(e.value)
                    ins.send(x)
                }
                return
            }
            if s.started[k * 8] >= 0 { off(k, e.offset, ins) }
            for i in 0..<8 where map.p[k * 8 + i] >= 0 {
                let q = map.p[k * 8 + i]
                s.started[k * 8 + i] = q
                if arp != nil {
                    if s.count[Int(q)] == 0, s.held < KeyState.most {
                        if s.held == 0 {
                            s.step = 0
                            s.wait = Int(e.offset)
                        }
                        s.pitch[s.held] = q
                        s.velocity[s.held] = e.value
                        s.held += 1
                    }
                } else {
                    var x = e
                    x.pitch = Int32(q)
                    x.value = hit(e.value)
                    ins.send(x)
                }
                if s.count[Int(q)] < 255 { s.count[Int(q)] += 1 }
            }
        case .off: off(Int(min(127, max(0, e.pitch))), e.offset, ins)
        case .allOff, .kill:
            s.clear()
            ins.send(e)
        default: ins.send(e)
        }
    }
    private func off(_ k: Int, _ offset: Int32, _ ins: Instrument) {
        let s = state
        if s.started[k * 8] < 0 { ins.send(NoteEvent(kind: .off, pitch: Int32(k), offset: offset)) }
        for i in 0..<8 {
            let q = Int(s.started[k * 8 + i])
            guard q >= 0 else { continue }
            s.started[k * 8 + i] = -1
            if s.count[q] > 0 { s.count[q] -= 1 }
            // Another key may be holding the same note.
            guard s.count[q] == 0 else { continue }
            if let j = (0..<s.held).first(where: { Int(s.pitch[$0]) == q }) {
                for m in j..<s.held - 1 {
                    s.pitch[m] = s.pitch[m + 1]
                    s.velocity[m] = s.velocity[m + 1]
                }
                s.held -= 1
            }
            // Also when it came from an arpeggio that has just been switched off or on: nothing may hang.
            ins.send(NoteEvent(kind: .off, pitch: Int32(q), offset: offset))
        }
    }
    /// Plays the steps that fall into the next `n` samples.
    func run(_ ins: Instrument, _ p: Plan, at pos: Int, _ n: Int, playing: Bool) {
        guard let a = arp, state.held > 0 else { return }
        if playing {
            var k = (p.beat(Double(pos)) / a.rate - 1e-6).rounded(.up)
            while true {
                let t = Int(p.sample(k * a.rate).rounded())
                if t >= pos + n { break }
                if t >= pos { step(a, ins, t - pos, Int((p.sample((k + a.gate) * a.rate) - p.sample(k * a.rate)).rounded())) }
                k += 1
            }
            state.wait = 0
        } else {
            let long = max(480, Int(a.rate * 60 / p.seg(sample: Double(pos)).bpm * engineRate))
            while state.wait < n {
                step(a, ins, state.wait, Int(Double(long) * a.gate))
                state.wait += long
            }
            state.wait -= n
        }
    }
    private func step(_ a: NoteEffects.Arp, _ ins: Instrument, _ offset: Int, _ length: Int) {
        let s = state
        func play(_ i: Int, _ up: Int) {
            ins.send(
                NoteEvent(
                    kind: .on, pitch: min(127, Int32(s.pitch[i]) + Int32(12 * up)), value: hit(s.velocity[i]), length: max(240, length),
                    offset: Int32(offset)))
        }
        if a.order == 5 {
            for i in 0..<s.held { play(i, s.step % a.octaves) }
        } else {
            let c = NoteEffects.pick(s.held, a.octaves, order: a.order, step: s.step, seed: 7)
            var i = c.note
            if a.order != 3 {
                // The c.note-th from below, without sorting anything.
                for j in 0..<s.held {
                    var under = 0
                    for m in 0..<s.held where s.pitch[m] < s.pitch[j] { under += 1 }
                    if under == c.note { i = j }
                }
            }
            play(i, c.octave)
        }
        s.step &+= 1
    }
}
