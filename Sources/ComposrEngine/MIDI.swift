import CoreMIDI
import Foundation

public struct MIDIMessage: Sendable {
    public enum Kind: Sendable { case on, off, control, bend, start, stop }
    public var kind: Kind, a: Int, b: Double, host: UInt64
    public init(kind: Kind, a: Int, b: Double, host: UInt64) {
        self.kind = kind
        self.a = a
        self.b = b
        self.host = host
    }
}

/// Listens to every connected controller, including ones plugged in later.
public final class MIDIInput: @unchecked Sendable {
    private var client = MIDIClientRef(), port = MIDIPortRef(), connected = Set<MIDIEndpointRef>()
    /// Runs on the MIDI thread.
    public var onMessage: (@Sendable (MIDIMessage) -> Void)?
    public var onDevices: (@Sendable ([String]) -> Void)?
    private let lock = NSLock()
    public init() {}
    public func start() {
        MIDIClientCreateWithBlock("Composr" as CFString, &client) { [weak self] n in
            if n.pointee.messageID == .msgSetupChanged || n.pointee.messageID == .msgObjectAdded || n.pointee.messageID == .msgObjectRemoved
            {
                self?.scan()
            }
        }
        MIDIInputPortCreateWithProtocol(client, "Input" as CFString, ._1_0, &port) { [weak self] list, _ in
            guard let self, let f = self.onMessage else { return }
            for p in list.unsafeSequence() {
                let t = p.pointee.timeStamp == 0 ? mach_absolute_time() : p.pointee.timeStamp
                for w in MIDIEventPacket.WordCollection(p) { if let m = MIDIInput.decode(w, t) { f(m) } }
            }
        }
        scan()
    }
    /// MIDI 1.0 channel-voice and transport words of the universal packet format.
    static func decode(_ w: UInt32, _ t: UInt64) -> MIDIMessage? {
        let type = w >> 28
        let st = Int(w >> 16) & 0xFF
        let d1 = Int(w >> 8) & 0x7F
        let d2 = Int(w) & 0x7F
        if type == 1 {
            return st == 0xFA || st == 0xFB
                ? MIDIMessage(kind: .start, a: 0, b: 0, host: t) : st == 0xFC ? MIDIMessage(kind: .stop, a: 0, b: 0, host: t) : nil
        }
        guard type == 2 else { return nil }
        switch st & 0xF0 {
        case 0x90 where d2 > 0: return MIDIMessage(kind: .on, a: d1, b: Double(d2) / 127, host: t)
        case 0x80, 0x90: return MIDIMessage(kind: .off, a: d1, b: 0, host: t)
        case 0xB0: return MIDIMessage(kind: .control, a: d1, b: Double(d2) / 127, host: t)
        case 0xE0: return MIDIMessage(kind: .bend, a: 0, b: Double(d1 | d2 << 7) / 8192 - 1, host: t)
        default: return nil
        }
    }
    private func scan() {
        lock.lock()
        defer { lock.unlock() }
        var now = Set<MIDIEndpointRef>()
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let s = MIDIGetSource(i)
            now.insert(s)
            var n: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(s, kMIDIPropertyDisplayName, &n)
            names.append((n?.takeRetainedValue() as String?) ?? "MIDI device")
            if !connected.contains(s) { MIDIPortConnectSource(port, s, nil) }
        }
        connected = now
        onDevices?(names)
    }
}
