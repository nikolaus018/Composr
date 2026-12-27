import ComposrCore
import CoreMIDI
import Foundation

/// A note, wheel or pedal on its way to an instrument outside of this Mac. `long` is in seconds, 0 while a key is still held.
struct OutEvent: BitwiseCopyable {
    enum Kind: UInt8, BitwiseCopyable { case on, off, bend, mod, sustain, stop }
    var track: UInt64, kind: Kind, pitch: UInt8, value: Float, long: Float, host: UInt64
}

/// Sends what tracks play to synthesizers and drum machines, each message with the moment it should sound.
public final class MIDIOutput: @unchecked Sendable {
    struct Route: Equatable { var device: String, channel: UInt8 }
    private let ring: Ring<OutEvent>
    private let queue = DispatchQueue(label: "composr.midi.out", qos: .userInteractive)
    private var client = MIDIClientRef(), port = MIDIPortRef(), timer: DispatchSourceTimer?
    private var routes: [UInt64: Route] = [:], ends: [String: MIDIEndpointRef] = [:]
    /// Notes that are sounding, and when they end.
    private var open: [(track: UInt64, pitch: UInt8, end: UInt64)] = []
    init(_ r: Ring<OutEvent>) { ring = r }

    /// What notes can be sent to, by the names shown in Audio MIDI Setup.
    public static var devices: [String] { all().map(\.name) }
    private static func all() -> [(name: String, end: MIDIEndpointRef)] {
        (0..<MIDIGetNumberOfDestinations()).map { i in
            let e = MIDIGetDestination(i)
            var n: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &n)
            return ((n?.takeRetainedValue() as String?) ?? "MIDI device", e)
        }
    }
    /// Which tracks go where. Nothing runs while there are none.
    func set(_ r: [UInt64: Route]) {
        queue.async { [self] in
            guard r != routes || !r.isEmpty && ends.isEmpty else { return }
            // Whatever a track still holds on its old device is let go first.
            for (t, o) in routes where r[t] != o { silence(t) }
            routes = r
            if r.isEmpty {
                timer?.cancel()
                timer = nil
                return
            }
            if client == 0 {
                MIDIClientCreateWithBlock("Composr Out" as CFString, &client) { [weak self] n in
                    guard n.pointee.messageID == .msgSetupChanged else { return }
                    self?.queue.async { self?.look() }
                }
                MIDIOutputPortCreate(client, "Output" as CFString, &port)
            }
            look()
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(3), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.run() }
            timer = t
            t.resume()
        }
    }
    private func look() { ends = Dictionary(Self.all().map { ($0.name, $0.end) }) { a, _ in a } }
    private func send(_ t: UInt64, _ a: UInt8, _ b: UInt8, _ c: UInt8, _ at: UInt64) {
        guard let r = routes[t], let e = ends[r.device] else { return }
        let word = UInt32(0x20) << 24 | UInt32(a | r.channel) << 16 | UInt32(b & 127) << 8 | UInt32(c & 127)
        var list = MIDIEventList()
        let p = MIDIEventListInit(&list, ._1_0)
        _ = withUnsafePointer(to: word) { MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, p, at, 1, $0) }
        MIDISendEventList(port, e, &list)
    }
    private func silence(_ t: UInt64) {
        for o in open where o.track == t { send(t, 0x80, o.pitch, 0, 0) }
        open.removeAll { $0.track == t }
        send(t, 0xB0, 123, 0, 0)
        send(t, 0xB0, 64, 0, 0)
    }
    private func run() {
        while let e = ring.pop() {
            switch e.kind {
            case .on:
                // The same key again ends the note before, or it would stop the new one later.
                if let i = open.firstIndex(where: { $0.track == e.track && $0.pitch == e.pitch }) {
                    send(e.track, 0x80, e.pitch, 0, e.host)
                    open.remove(at: i)
                }
                send(e.track, 0x90, e.pitch, UInt8(max(1, min(127, e.value * 127))), e.host)
                open.append((e.track, e.pitch, e.long > 0 ? e.host &+ HostTime.host(Double(e.long)) : .max))
            case .off:
                send(e.track, 0x80, e.pitch, 0, e.host)
                open.removeAll { $0.track == e.track && $0.pitch == e.pitch }
            case .bend:
                let v = UInt16(max(0, min(16383, (e.value + 1) * 8192)))
                send(e.track, 0xE0, UInt8(v & 127), UInt8(v >> 7), e.host)
            case .mod: send(e.track, 0xB0, 1, UInt8(max(0, min(127, e.value * 127))), e.host)
            case .sustain: send(e.track, 0xB0, 64, UInt8(max(0, min(127, e.value * 127))), e.host)
            case .stop: for t in routes.keys { silence(t) }
            }
        }
        // Ends are held back until just before they're due, so Stop can still come first.
        let soon = HostTime.now &+ HostTime.host(0.02)
        for o in open where o.end <= soon { send(o.track, 0x80, o.pitch, 0, o.end) }
        open.removeAll { $0.end <= soon }
    }
}
