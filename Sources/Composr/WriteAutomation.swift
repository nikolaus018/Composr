import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// Writing automation by moving controls while the song plays.
enum AutomationMode: String, CaseIterable {
    /// Controls set the track, as always.
    case off
    /// While a control is held it writes. Let go, and what was there before goes on.
    case touch
    /// From the first movement until the song stops.
    case latch
    var title: String {
        switch self {
        case .off: "Off"
        case .touch: "Touch"
        case .latch: "Latch"
        }
    }
}
/// One control that's being written.
struct Written {
    var track: ID, target: String
    /// Everything as it was before the control was touched.
    var before: Track
    var start: Double, points: [AutomationPoint], last: Date, mouse: Bool
}
extension AutomationLane {
    /// Leaves out points nobody would hear missing, so a curve drawn by hand can still be worked on.
    static func thin(_ p: [AutomationPoint], _ by: Double = 0.006) -> [AutomationPoint] {
        guard p.count > 2, let a = p.first, let b = p.last else { return p }
        var worst = (0, 0.0)
        for i in 1..<p.count - 1 {
            let x = b.beat > a.beat ? (p[i].beat - a.beat) / (b.beat - a.beat) : 0
            let d = abs(p[i].value - (a.value + (b.value - a.value) * x))
            if d > worst.1 { worst = (i, d) }
        }
        guard worst.1 > by else { return [a, b] }
        return thin(Array(p[...worst.0]), by).dropLast() + thin(Array(p[worst.0...]), by)
    }
}
extension Track {
    /// Every control that can change over time and stands differently in `o`, from 0 to 1 as automation has it.
    func moved(to o: Track) -> [(target: String, value: Double)] {
        var d: [(String, Double)] = []
        if volume != o.volume { d.append(("volume", (o.volume + 60) / 72)) }
        if pan != o.pan { d.append(("pan", (o.pan + 1) / 2)) }
        for k in Set(sends.keys).union(o.sends.keys).sorted() where sends[k] != o.sends[k] {
            d.append(("send.\(k)", ((o.sends[k] ?? -60) + 60) / 66))
        }
        if let a = sound, let b = o.sound, a.macros != b.macros {
            for (i, v) in b.macros where a.macros[i] != v { d.append(("macro.\(i)", v)) }
        }
        if let a = sound, let b = o.sound, a.preset == b.preset, a.params != b.params {
            let p = b.sampler != nil ? Preset.userAudio : Library.preset(b.preset)
            for i in p.macros.indices where p.stand(i, b) != nil && p.level(i, a) != p.level(i, b) {
                d.append(("macro.\(i)", p.level(i, b)))
            }
        }
        for e in o.effects {
            guard let was = effects.first(where: { $0.id == e.id }), was.params != e.params, let k = EffectKind.find(e.type) else {
                continue
            }
            for (id, v) in e.params where was.params[id] != v {
                guard let s = k.specs.first(where: { $0.id == id }), s.kind == .linear || s.kind == .log else { continue }
                d.append(("fx.\(e.id).\(id)", Double(s.normalized(Float(v)))))
            }
        }
        return d.map { ($0.0, min(1, max(0, $0.1))) }
    }
    /// Puts one control back to where it stands in `o`.
    mutating func restore(_ target: String, from o: Track) {
        let q = target.split(separator: ".", maxSplits: 2).map(String.init)
        switch q[0] {
        case "volume": volume = o.volume
        case "pan": pan = o.pan
        case "send": sends[q[1]] = o.sends[q[1]]
        case "macro":
            if let i = Int(q[1]) {
                sound?.macros[i] = o.sound?.macros[i]
                if let s = o.sound, let k = (s.sampler != nil ? Preset.userAudio : Library.preset(s.preset)).stand(i, s) {
                    sound?.params[k] = s.params[k]
                }
            }
        case "fx":
            if let i = effects.firstIndex(where: { $0.id == q[1] }) {
                effects[i].params[q[2]] = o.effects.first { $0.id == q[1] }?.params[q[2]]
            }
        default: break
        }
    }
    /// The curve of one control with what was just written in it.
    mutating func write(_ target: String, _ pts: [AutomationPoint], over old: [AutomationPoint], from a: Double, to b: Double) {
        var l = automation ?? []
        let i = l.firstIndex { $0.target == target }
        var x = AutomationLane(id: i.map { l[$0].id } ?? newID(), target: target, points: old.sorted { $0.beat < $1.beat })
        // Where nothing was automated the control's own setting goes on counting.
        if x.points.isEmpty { x.points = [AutomationPoint(0, pts.first?.value ?? 0, hold: true, off: true)] }
        x.overwrite(pts, from: a, to: b)
        if let i { l[i] = x } else { l.append(x) }
        automation = l
    }
}
extension AppModel {
    /// Takes a change to a track over as automation, when that's being written.
    /// - Returns: false when it's an ordinary change.
    func writes(_ id: ID, _ f: (inout Track) -> Void) -> Bool {
        guard autoWrite != .off, playing, compare == nil, let was = song.track(id) else { return false }
        var now = was
        f(&now)
        let d = was.moved(to: now)
        guard !d.isEmpty else { return false }
        // Anything else that changes with it is an ordinary change as well.
        var rest = now
        for x in d { rest.restore(x.target, from: was) }
        guard rest == was else { return false }
        let b = max(0, engine.beat())
        for x in d {
            let k = id + "|" + x.target
            if let w = inHand[k], let l = w.points.last, b < l.beat - 0.25 { finish(k, at: loopRange?.upperBound ?? l.beat) }
            var w =
                inHand[k]
                ?? Written(
                    track: id, target: x.target, before: was, start: b, points: [], last: Date(), mouse: NSEvent.pressedMouseButtons != 0)
            // Held still for a while, it moves from there.
            if let l = w.points.last, b - l.beat > 0.12 { w.points.append(AutomationPoint(b - 0.02, l.value)) }
            if let l = w.points.last, b - l.beat < 1.0 / 48, w.points.count > 1 { w.points.removeLast() }
            w.points.append(AutomationPoint(max(b, w.points.last.map { $0.beat + 0.001 } ?? b), x.value))
            w.last = Date()
            inHand[k] = w
        }
        edit("autowrite\(writeSerial)", label: "Record Automation") { s in
            guard let i = s.trackIndex(id) else { return }
            // The control shows and sounds where the hand is; what comes later waits until it's let go.
            s.tracks[i] = now
            for x in d {
                guard let w = self.inHand[id + "|" + x.target] else { continue }
                let old = w.before.automation?.first { $0.target == x.target }?.points ?? []
                var p = w.points
                p[p.count - 1].hold = true
                s.tracks[i].write(x.target, p, over: old, from: w.start, to: 1e6)
            }
        }
        return true
    }
    /// The other faders of a group go along, each with a curve of its own.
    func writesAlong(_ id: ID) {
        guard let w = inHand[id + "|volume"], let now = song.track(id)?.volume else { return }
        for o in song.linked(to: id) {
            guard let v = (inHand[o + "|volume"]?.before ?? song.track(o))?.volume else { continue }
            _ = writes(o) { $0.volume = Song.along(v, with: now, from: w.before.volume) }
        }
    }
    /// The control was let go, or the song stopped.
    private func finish(_ k: String, at b: Double) {
        guard let w = inHand.removeValue(forKey: k), let last = w.points.last else { return }
        let end = max(last.beat + 0.01, b)
        var p = AutomationLane.thin(w.points)
        if end - last.beat > 0.02 { p.append(AutomationPoint(end, last.value)) }
        edit("autowrite\(writeSerial)", label: "Record Automation") { s in
            guard let i = s.trackIndex(w.track) else { return }
            s.tracks[i].restore(w.target, from: w.before)
            s.tracks[i].write(
                w.target, p, over: w.before.automation?.first { $0.target == w.target }?.points ?? [], from: w.start, to: end + 0.02)
        }
        if inHand.isEmpty { writeSerial += 1 }
    }
    /// Runs with the clock of the app: notices when a control was let go.
    func watchWriting() {
        guard !inHand.isEmpty else { return }
        if playing { writtenTo = max(0, engine.beat()) }
        let up = NSEvent.pressedMouseButtons == 0
        for (k, w) in inHand {
            if !playing {
                finish(k, at: writtenTo)
            } else if autoWrite != .latch, up, Date().timeIntervalSince(w.last) > (w.mouse ? 0.12 : 0.6) {
                finish(k, at: writtenTo)
            } else if let l = w.points.last, writtenTo < l.beat - 0.25 {
                finish(k, at: loopRange?.upperBound ?? l.beat)
            }
        }
    }
    func endWriting() {
        for k in inHand.keys { finish(k, at: writtenTo) }
        writeSerial += 1
    }
}

extension AppModel {
    /// Where automation has a control at the playhead, from 0 to 1. Nil when its own setting counts, or a hand is on it.
    func follows(_ track: ID, _ target: String) -> Double? {
        guard playing, inHand[track + "|" + target] == nil,
            let l = song.track(track)?.automation?.first(where: { $0.target == target }), !l.points.isEmpty
        else { return nil }
        let b = engine.beat()
        let p = l.points.sorted { $0.beat < $1.beat }
        if (p.last { $0.beat <= b } ?? p[0]).off == true { return nil }
        return AutomationLane(target: target, points: p).value(at: b)
    }
    func isAutomated(_ track: ID, _ target: String) -> Bool { automation(track).contains { $0.target == target && !$0.points.isEmpty } }
}
/// Shows a control where automation has it while the song plays, the way motor faders move.
struct Following<C: View>: View {
    @Environment(AppModel.self) private var app
    var track: ID, target: String
    /// Said by whoever knows already. Asking the song means being drawn again with every change to it.
    var automated: Bool? = nil
    @ViewBuilder var content: (Double?) -> C
    var body: some View {
        if app.playing, automated ?? app.isAutomated(track, target) {
            TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in content(app.follows(track, target)) }
        } else {
            content(nil)
        }
    }
}
extension AppModel {
    func preFader(_ t: ID, _ bus: ID, _ on: Bool) {
        editTrack(t, label: on ? "Send Before the Fader" : "Send After the Fader") {
            var p = $0.preSends ?? []
            if on { p.insert(bus) } else { p.remove(bus) }
            $0.preSends = p.isEmpty ? nil : p
        }
    }
}
