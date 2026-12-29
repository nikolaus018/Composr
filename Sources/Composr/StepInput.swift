import ComposrCore
import ComposrEngine
import Foundation

/// Writing notes one after the other with the keys, without having to play in time. Every key pressed is one step of the snap; held together they're a chord.
@MainActor @Observable final class StepInput {
    var on = false
    /// Where the chord that's held lies, in beats of the open region.
    @ObservationIgnored fileprivate var chord: Double?
    /// Counts chords, so each is one step to undo.
    @ObservationIgnored fileprivate var count = 0
    /// The playhead takes a moment to arrive, and somebody quick is faster.
    @ObservationIgnored fileprivate var sent: (beat: Double, at: Double)?
}
extension AppModel {
    /// Keys write instead of only sounding: with the song stopped, in a region of an instrument.
    var stepsIn: Bool { stepInput.on && !playing && recording == nil && screen == .song && tab == .notes && track?.kind == .instrument }
    func toggleStepInput() {
        stepInput.on.toggle()
        guard stepInput.on else { return }
        guard track?.kind == .instrument else {
            stepInput.on = false
            notice = "Choose an instrument track first. Drums are written in steps."
            return
        }
        if playing { stop() }
        if section == nil, let t = trackID { newRegion(on: t, at: barAtHead) }
        pane = .roll
        listing = false
        picked = []
        if midiDevices.isEmpty { keysOpen = true }
    }
    private var stepNow: Double {
        if let s = stepInput.sent, ProcessInfo.processInfo.systemUptime - s.at < 0.4 { return s.beat }
        return engine.beat()
    }
    private func stepTo(_ b: Double) {
        stepInput.sent = (b, ProcessInfo.processInfo.systemUptime)
        seek(b)
    }
    func stepKey(_ pitch: Int, _ velocity: Double) {
        guard let u = useID, let p = song.region(u) else { return }
        let grid = max(1.0 / 32, snap)
        if stepInput.chord == nil {
            // Outside the region, it begins at its front.
            let b = stepNow - p.origin
            var at = b < p.skip - 0.01 || b > p.skip + p.length + 0.01 ? p.skip : (b / grid).rounded() * grid
            if at >= p.skip + p.length - 0.001 {
                let next = song.regions(on: trackID ?? "").first { $0.start >= p.end - 0.01 && $0.use.id != u }?.start ?? .infinity
                let end = min(next, song.barLines.moved(p.end, by: 1))
                guard p.length <= p.natural - p.skip + 0.001, end > p.end + 0.01 else {
                    notice = "The region ends here, and the next one begins."
                    return
                }
                stepInput.count += 1
                edit("step\(stepInput.count)", label: "Step Input") { $0.trim(u, end: end) }
                at = p.skip + p.length
            } else {
                stepInput.count += 1
            }
            stepInput.chord = at
        }
        guard let at = stepInput.chord else { return }
        let id = lane?.id ?? newID()
        let n = GridNote(
            lane: id, time: at, pitch: pitch, velocity: velocity, length: min(grid, max(0.03, sectionLength - at)), exact: true)
        let all = solidNotes.filter { !($0.lane == n.lane && $0.pitch == pitch && abs($0.time - at) < 0.02) }
        setNotes(all + [n], select: [], key: "step\(stepInput.count)")
    }
    /// The last key of a chord went up: on to the next step.
    func stepDone() {
        guard let at = stepInput.chord, held.isEmpty else { return }
        stepInput.chord = nil
        guard let p = useID.flatMap({ song.region($0) }) else { return }
        stepTo(p.origin + at + max(1.0 / 32, snap))
    }
    /// A rest, or a step back.
    func step(rest n: Int) { stepTo(max(0, stepNow + Double(n) * max(1.0 / 32, snap))) }
    /// Takes away what the last step wrote, and goes back there.
    func stepBack() {
        guard let p = useID.flatMap({ song.region($0) }) else { return }
        let to = max(p.start, stepNow - max(1.0 / 32, snap))
        let at = to - p.origin
        let left = solidNotes.filter { abs($0.time - at) > 0.02 }
        if left.count != solidNotes.count {
            stepInput.count += 1
            setNotes(left, select: [], key: "step\(stepInput.count)")
        }
        stepTo(to)
    }
}
