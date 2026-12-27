import ComposrCore
import CoreMIDI
import Foundation
import Testing

@testable import ComposrEngine

@Suite struct MIDIOutTests {
    private final class Heard: @unchecked Sendable {
        let lock = NSLock()
        var l: [(MIDIMessage, UInt64)] = []
        func add(_ m: MIDIMessage) { lock.withLock { l.append((m, HostTime.now)) } }
    }
    /// A made-up synthesizer gets the notes of a song when they're due, and Stop ends what's still sounding.
    @Test func aSynthesizerPlaysTheNotes() async throws {
        let name = "Composr Test Synth \(UInt32.random(in: 0...999_999))"
        var client = MIDIClientRef()
        var end = MIDIEndpointRef()
        MIDIClientCreateWithBlock("t" as CFString, &client, nil)
        let h = Heard()
        // Without the right to make one, as on some build machines, there's nothing to test.
        guard
            MIDIDestinationCreateWithProtocol(
                client, name as CFString, ._1_0, &end,
                { list, _ in
                    for p in list.unsafeSequence() {
                        for w in MIDIEventPacket.WordCollection(p) { if let m = MIDIInput.decode(w, p.pointee.timeStamp) { h.add(m) } }
                    }
                }) == noErr
        else { return }
        defer { MIDIClientDispose(client) }
        var s = Song(name: "t", tempo: 120)
        var t = Track(id: "k", name: "k", kind: .instrument, sound: Sound(preset: "Pure Sub"))
        t.midiOut = MIDIOut(device: name, channel: 3)
        s.tracks = [t, Track(id: Song.masterID, name: "M", kind: .master)]
        s.tracked = true
        let r = Rhythm(name: "r", length: 4, grid: 0.25, hits: [Hit(0), Hit(1)])
        s.rhythms = [r]
        var x = Section(name: "a", bars: 1)
        x.track = "k"
        x.parts["k"] = Part(lanes: [Lane(steps: [NoteStep([60])], rhythm: r.id, articulation: Articulation(.legato), follow: .off)])
        s.sections = [x]
        s.arrangement = [SectionUse(section: x.id, at: 0)]
        let out = Renderer()
        let c = Compiler(store: AudioStore())
        let to = MIDIOutput(out.outgoing)
        to.set([trackKey("k"): MIDIOutput.Route(device: name, channel: 2)])
        out.publish(c.compile(s, CompileOptions()))
        out.commands.push(Command(.play, 0))
        var l = [Float](repeating: 0, count: 512)
        var q = l
        let start = HostTime.now
        var loud: Float = 0
        // As the sound card asks for it: each buffer a little before it's heard.
        for k in 0..<75 {
            let due = start &+ HostTime.host(Double(k) * 512 / engineRate + 0.05)
            out.render(&l, &q, 512, now: due &- HostTime.host(0.02), out: due)
            loud = max(loud, l.map(abs).max()!)
            try await Task.sleep(for: .milliseconds(8))
        }
        out.commands.push(Command(.stop))
        out.render(&l, &q, 512, now: HostTime.now, out: HostTime.now &+ HostTime.host(0.01))
        try await Task.sleep(for: .milliseconds(120))
        to.set([:])
        let got = h.lock.withLock { h.l }
        let on = got.filter { $0.0.kind == .on }
        let off = got.filter { $0.0.kind == .off }
        try #require(on.count == 2, "\(got.map { "\($0.0.kind) \($0.0.a)" })")
        #expect(on.allSatisfy { $0.0.a == 60 })
        // Half a second apart, to a fifth of a millisecond.
        let gap = HostTime.seconds(on[1].0.host) - HostTime.seconds(on[0].0.host)
        #expect(abs(gap - 0.5) < 0.0002, "\(gap)")
        #expect(abs(HostTime.seconds(on[0].0.host) - HostTime.seconds(start) - 0.05) < 0.002)
        #expect(off.count >= 2, "nothing is left hanging")
        #expect(loud == 0, "its own sound rests")
    }
}
