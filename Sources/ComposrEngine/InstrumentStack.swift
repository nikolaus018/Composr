import ComposrCore
import Foundation

/// One of the sounds that play along on a track. It outlives every plan, so an edit while it plays isn't heard as a cut.
final class LayerNode: @unchecked Sendable {
    let instrument: Instrument
    /// Where its level is right now; only the audio thread touches it.
    var gain: Float = -1
    init(_ i: Instrument) { instrument = i }
}
/// Several instruments that answer to the same keys, each on its part of the keyboard. Made anew with every plan; the instruments inside stay.
final class InstrumentStack: Instrument, @unchecked Sendable {
    struct Part { var node: Unmanaged<LayerNode>, low: Int32, high: Int32, soft: Float, hard: Float, up: Int32, gain: Float }
    private let main: Instrument, low: Int32, high: Int32, parts: Block<Part>, keep: [LayerNode], tl = allocate(maxBlock),
        tr = allocate(maxBlock)
    init(_ main: Instrument, low: Int, high: Int, layers: [(node: LayerNode, layer: Layer)]) {
        self.main = main
        self.low = Int32(low)
        self.high = Int32(high)
        keep = layers.map(\.node)
        parts = Block(
            layers.map { n, l in
                Part(
                    node: Unmanaged.passUnretained(n), low: Int32(min(l.low, l.high)), high: Int32(max(l.low, l.high)),
                    soft: Float(l.softest),
                    hard: Float(l.hardest), up: Int32(l.transpose), gain: l.mute || l.volume <= -59.5 ? 0 : dbToGain(Float(l.volume)))
            })
        super.init(specs: [], voices: 1)
    }
    deinit {
        tl.deallocate()
        tr.deallocate()
    }
    override func send(_ e: NoteEvent) {
        let on = e.kind == .on
        if !on || e.pitch >= low && e.pitch <= high { main.send(e) }
        for i in 0..<parts.count {
            let p = parts.p[i]
            // Letting go always arrives, also when the range was changed while a key was down.
            if on, e.pitch < p.low || e.pitch > p.high || e.value < p.soft || e.value > p.hard { continue }
            var x = e
            if on || e.kind == .off { x.pitch = min(127, max(0, e.pitch + p.up)) }
            p.node._withUnsafeGuaranteedRef { $0.instrument.send(x) }
        }
    }
    override func process(_ l: Buf, _ r: Buf, _ n: Int) {
        main.bpm = bpm
        main.process(l, r, n)
        for i in 0..<parts.count {
            let p = parts.p[i]
            for k in 0..<n {
                tl[k] = 0
                tr[k] = 0
            }
            p.node._withUnsafeGuaranteedRef { d in
                d.instrument.bpm = bpm
                d.instrument.process(tl, tr, n)
                if d.gain < 0 { d.gain = p.gain }
                let step = (p.gain - d.gain) / Float(n)
                for k in 0..<n {
                    d.gain += step
                    l[k] += tl[k] * d.gain
                    r[k] += tr[k] * d.gain
                }
                d.gain = p.gain
            }
        }
    }
}
