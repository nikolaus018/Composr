import AVFoundation
import ComposrCore
import CoreAudio
import Foundation
import IOKit
import Synchronization

public struct AudioSettings: Codable, Equatable, Sendable {
    public var output: String?, input: String?  // device UIDs; nil follows the system
    public var buffer = 128
    /// Milliseconds added to the recording alignment, for each pairing of input and output device.
    public var trims: [String: Double] = [:]
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        output = try c.decodeIfPresent(String.self, forKey: .output)
        input = try c.decodeIfPresent(String.self, forKey: .input)
        buffer = try c.decodeIfPresent(Int.self, forKey: .buffer) ?? 128
        trims = try c.decodeIfPresent([String: Double].self, forKey: .trims) ?? [:]
    }
}

/// What a finished recording contains, already split into loop passes.
public struct Recording: Sendable {
    public var channels: [[Float]]
    /// Seconds into the file at which each pass begins, aligned to what was being heard.
    public var passes: [Double]
    public var passLength: Double  // seconds
    /// Timeline beat of the first pass.
    public var startBeat: Double
    public var dropped: Int
    /// The input this really came from.
    public var channel = 0
    /// Seconds that never arrived and are silent now, and how far the rest had slipped before it was put back in time.
    public var lost = 0.0, moved = 0.0
    /// How often the Mac was too busy to play while this was recorded.
    public var stalls = 0
    public init(channels: [[Float]], passes: [Double], passLength: Double, startBeat: Double, dropped: Int) {
        self.channels = channels
        self.passes = passes
        self.passLength = passLength
        self.startBeat = startBeat
        self.dropped = dropped
    }
}

/// Lines a recording up with the timeline and cuts it into passes.
public enum Alignment {
    /// - Parameters:
    ///   - firstSample: when the first recorded sample reached the microphone (seconds).
    ///   - heardStart: when the timeline's starting point was heard.
    public static func passes(
        firstSample: Double, heardStart: Double, duration: Double, passLength: Double, looping: Bool, trim: Double = 0
    ) -> [Double] {
        let lead = heardStart - firstSample + trim
        guard looping, passLength > 0.05 else { return [lead] }
        var out: [Double] = []
        var k = 0
        while true {
            let at = lead + Double(k) * passLength
            let got = min(duration, at + passLength) - max(0, at)
            // A pass counts if at least a third of it was recorded.
            if at >= duration { break }
            if got > passLength / 3 { out.append(at) }
            k += 1
        }
        return out.isEmpty ? [lead] : out
    }
    /// How late `x` is against `reference`, in seconds, by matching waveforms. Positive means late. Nil when nothing matches clearly.
    public static func lag(_ x: [Float], _ reference: [Float], within: Double = 0.12) -> Double? {
        let r = Int(within * engineRate)
        let n = min(x.count, reference.count)
        guard n > 2 * r else { return nil }
        let hits = reference.indices.filter { abs(reference[$0]) > 0.02 }  // only the clicks themselves matter
        guard !hits.isEmpty else { return nil }
        var hp = Biquad()
        hp.set(.high, 1200, 0.7)
        let y = x.map { hp.tick($0) }
        var hr = Biquad()
        hr.set(.high, 1200, 0.7)
        let q = reference.map { hr.tick($0) }
        var c = [Float](repeating: 0, count: 2 * r + 1)
        for d in -r...r {
            var s: Float = 0
            for i in hits {
                let k = i + d
                if k >= 0, k < y.count { s += y[k] * q[i] }
            }
            c[d + r] = abs(s)
        }
        // Peaks of a tone repeat every cycle; the envelope of the match has only one.
        var e = c
        let w = 14
        for i in c.indices {
            var m: Float = 0
            for k in max(0, i - w)...min(c.count - 1, i + w) { m += c[k] }
            e[i] = m
        }
        let best = e.indices.max { e[$0] < e[$1] }!
        let typical = e.sorted()[e.count / 2]
        return e[best] > typical * 4 ? Double(best - r) / engineRate : nil
    }
}

/// The whole audio side: devices, compiling, playback, recording.
public final class AudioEngine: @unchecked Sendable {
    public let renderer = Renderer(), store = AudioStore(), midi = MIDIInput()
    private let compiler: Compiler
    private let queue = DispatchQueue(label: "composr.compile", qos: .userInteractive)
    private let lock = NSLock()
    private var waiting: (Song, CompileOptions)?, scheduled = false, latest: (Song, CompileOptions)?
    public private(set) var plan: Plan?
    private var out: OutputUnit?, inp: InputUnit?
    public private(set) var settings = AudioSettings()
    public var onError: (@Sendable (String) -> Void)?, onDevicesChanged: (@Sendable () -> Void)?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    /// Devices whose sample rate is being watched. Bluetooth headsets change it when their microphone opens.
    private var watched: [AudioDeviceID: AudioObjectPropertyListenerBlock] = [:], rates: [AudioDeviceID: Double] = [:]
    private func watch() {
        let now = Set([out?.device, inp?.device].compactMap { $0 })
        var a = Devices.addr(kAudioDevicePropertyNominalSampleRate)
        for (d, b) in watched where !now.contains(d) {
            AudioObjectRemovePropertyListenerBlock(d, &a, DispatchQueue.main, b)
            watched[d] = nil
            rates[d] = nil
        }
        for d in now {
            rates[d] = Devices.get(d, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))
            if watched[d] == nil {
                let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rateChanged(d) }
                watched[d] = b
                AudioObjectAddPropertyListenerBlock(d, &a, DispatchQueue.main, b)
            }
        }
    }
    private func rateChanged(_ d: AudioDeviceID) {
        let r = Devices.get(d, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0))
        guard r != rates[d], !isRecording else { return }
        rates[d] = r
        if d == out?.device { openOutput() }
        if d == inp?.device {
            closeInput()
            _ = openInput()
        }
    }

    public init() {
        compiler = Compiler(store: store)
        store.onReady = { [weak self] in self?.recompile() }
    }

    // MARK: Devices

    public func start(_ s: AudioSettings) {
        settings = s
        openOutput()
        if deviceListener == nil {
            let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.devicesChanged() }
            deviceListener = b
            for sel in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice]
            {
                var a = Devices.addr(sel)
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, DispatchQueue.main, b)
            }
            midi.start()
        }
    }
    public func apply(_ s: AudioSettings) {
        let hadInput = inp != nil
        settings = s
        openOutput()
        if hadInput {
            closeInput()
            _ = openInput()
        }
    }
    /// Names the devices in use together; recording delay belongs to the pair.
    public var devicePair: String {
        func uid(_ s: String?, _ input: Bool) -> String {
            resolve(s, input: input).map { Devices.string($0, kAudioDevicePropertyDeviceUID) } ?? ""
        }
        return uid(settings.input, true) + " > " + uid(settings.output, false)
    }
    public func retrim(_ t: [String: Double]) { settings.trims = t }
    private func resolve(_ uid: String?, input: Bool) -> AudioDeviceID? {
        uid.flatMap { u in Devices.all().first { $0.uid == u && (input ? $0.inputs : $0.outputs) > 0 }?.id }
            ?? Devices.defaultID(input: input)
    }
    private func openOutput(quietly: Bool = false) {
        out?.stop()
        out = nil
        guard let d = resolve(settings.output, input: false) else {
            if !quietly { onError?("No audio output is available.") }
            return
        }
        do {
            out = try OutputUnit(d, renderer: renderer, buffer: settings.buffer)
            watch()
        } catch { if !quietly { onError?(error.localizedDescription) } }
    }
    private func devicesChanged() {
        // Follow the system, or fall back when the chosen interface is unplugged.
        if let d = resolve(settings.output, input: false), d != out?.device { openOutput() }
        if let i = inp, resolve(settings.input, input: true) != i.device {
            closeInput()
            if i === taping {
                onError?("The microphone was disconnected. Everything up to then is kept when you stop.")
            } else {
                _ = openInput()
            }
        }
        onDevicesChanged?()
    }
    /// A closed MacBook cuts its built-in microphone off in hardware.
    public var lidMutesInput: Bool {
        guard let d = resolve(settings.input, input: true),
            Devices.get(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0))
                == kAudioDeviceTransportTypeBuiltIn
        else { return false }
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(s) }
        return s != 0
            && IORegistryEntryCreateCFProperty(s, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
                == true
    }
    // MARK: Keeping the sound alive

    private var seen: (host: UInt64, at: Double, tries: Int) = (0, 0, 0)
    /// Called now and then. When the output has gone quiet by itself, after sleep or a cable mishap, it's opened again.
    public func revive() {
        guard deviceListener != nil, !isRecording else { return }
        let h = renderer.clock.host
        let now = ProcessInfo.processInfo.systemUptime
        if h != seen.host || seen.at == 0 {
            seen = (h, now, 0)
            return
        }
        // A device that stays dead is tried less and less often.
        guard now - seen.at > 1.5 * Double(1 << min(seen.tries, 5)) else { return }
        seen = (h, now, seen.tries + 1)
        openOutput(quietly: true)
    }
    /// For tests: the output stops the way a stalled device does.
    public func stall(gone: Bool = false) {
        if gone {
            out?.stop()
            out = nil
        } else if let u = out {
            AudioOutputUnitStop(u.unit)
        }
    }
    public var inputReady: Bool { inp != nil }
    /// The note that's coming in right now, as a MIDI number with cents after the point.
    public func inputPitch(_ c: Int) -> Double? { inp.flatMap { PitchMeter.read($0.latest(c, 8192), rate: $0.rate) } }
    /// What came in on one input since `at`, which moves on, and how fast it was sampled.
    public func inputSince(_ at: inout Int, _ c: Int) -> (sound: [Float], rate: Double) {
        guard let i = inp else { return ([], engineRate) }
        return (i.since(&at, c), i.rate)
    }
    /// How loud one input is right now. Other inputs of the same interface may carry something else, even the song itself.
    public func inputLevel(_ c: Int) -> Float {
        guard let l = inp?.levels, !l.isEmpty else { return 0 }
        return l[min(max(0, c), l.count - 1)].take()
    }
    /// Which of the first two inputs somebody really sang into: the chosen one, unless it's silent and the other isn't. Further ones are often a loopback of the song.
    public static func pick(_ c: Int, _ x: [[Float]]) -> Int {
        guard c < 2, x.count > 1 else { return c }
        func top(_ v: [Float]) -> Float { v.reduce(0) { max($0, abs($1)) } }
        let a = top(x[c])
        let b = top(x[1 - c])
        return a < 0.003 && b > 0.02 ? 1 - c : c
    }
    public var inputChannels: Int {
        inp?.channels ?? resolve(settings.input, input: true).map { Devices.channels($0, kAudioObjectPropertyScopeInput) } ?? 0
    }
    /// Opens the microphone or interface. Call after permission is granted.
    @discardableResult public func openInput() -> Bool {
        if inp != nil { return true }
        guard let d = resolve(settings.input, input: true) else {
            onError?("No audio input is available.")
            return false
        }
        do {
            let i = try InputUnit(d, buffer: settings.buffer)
            inp = i
            renderer.input = i.feed
            watch()
            return true
        } catch {
            onError?(error.localizedDescription)
            return false
        }
    }
    public func closeInput() {
        let old = inp
        renderer.input = nil
        inp = nil
        old?.stop()
        if let old { retiredInputs.append(old) }
    }
    /// The renderer may still hold the feed for one more block, so closed inputs are kept a while.
    private var retiredInputs: [InputUnit] = [] { didSet { if retiredInputs.count > 4 { retiredInputs.removeFirst() } } }
    /// Whether it was allowed already. Asking this way never shows a dialog.
    public static var microphoneAllowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    public static func requestMicrophone(_ done: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: done)
    }

    // MARK: Song

    /// Queues a song for playback. Rapid edits collapse into the newest one.
    public func load(_ song: Song, _ o: CompileOptions) {
        lock.lock()
        defer { lock.unlock() }
        var o = o
        if o.jump == nil, let w = waiting?.1, w.scope == o.scope { o.jump = w.jump }
        waiting = (song, o)
        var keep = o
        keep.jump = nil
        latest = (song, keep)
        if scheduled { return }
        scheduled = true
        queue.async { [weak self] in self?.drain() }
    }
    private func drain() {
        while true {
            lock.lock()
            guard let (s, o) = waiting else {
                scheduled = false
                lock.unlock()
                return
            }
            waiting = nil
            lock.unlock()
            let p = compiler.compile(s, o)
            renderer.publish(p)
            sending.set(
                Dictionary(
                    s.tracks.compactMap { t in
                        t.midiOut.map {
                            (trackKey(t.id), MIDIOutput.Route(device: $0.device, channel: UInt8(max(1, min(16, $0.channel)) - 1)))
                        }
                    }
                ) { a, _ in a })
            lock.lock()
            plan = p
            lock.unlock()
        }
    }
    private func recompile() {
        lock.lock()
        let l = latest
        lock.unlock()
        if let l { load(l.0, l.1) }
    }
    /// Waits for queued edits to be published.
    public func flush() { queue.sync {} }

    // MARK: Transport

    public func play(from beat: Double? = nil, countIn: Double = 0) {
        flush()
        renderer.commands.push(Command(.play, beat ?? .infinity, countIn))
    }
    public func stop() { renderer.commands.push(Command(.stop)) }
    /// Cuts off everything that still rings, also sounds that would play to their end.
    public func silence() { renderer.commands.push(Command(.silence)) }
    /// An edit on its way may carry a jump of its own. It goes first, so the newest wish wins.
    public func seek(_ b: Double) {
        if lock.withLock({ scheduled }) { flush() }
        renderer.commands.push(Command(.seek, b))
    }
    /// The metronome's sound (0 click, 1 wood block, 2 tone), clicks for each beat, and how loud it is from 0 to 1.
    public func click(sound: Int, split: Int, volume: Double) {
        renderer.commands.push(Command(.clickSound, Double(sound), Double(split)))
        renderer.commands.push(Command(.clickGain, volume * volume))
    }
    public func metronome(_ on: Bool) { renderer.commands.push(Command(.metronome, on ? 1 : 0)) }
    public func currentPlan() -> Plan? { lock.withLock { plan } }

    /// The beat being heard at a moment in host time, folded into the loop.
    public func beat(at host: UInt64 = HostTime.now) -> Double {
        let c = renderer.clock
        guard let p = currentPlan() else { return 0 }
        var s = Double(c.sample)
        if c.playing, c.host > 0 { s += (HostTime.seconds(host) - HostTime.seconds(c.host)) * engineRate }
        let a = Double(p.loopStart)
        let b = Double(p.loopEnd)
        if c.playing, b > a, Double(c.sample) < b {
            if s >= b {
                s = a + (s - a).truncatingRemainder(dividingBy: b - a)
            }
            // Just after wrapping, a slightly older moment belongs to the end of the previous pass.
            else if s < a, renderer.passes.load(ordering: .acquiring) > 0 {
                s += b - a
            }
        }
        return p.beat(s)
    }

    // MARK: Playing live

    public func noteOn(_ t: ID, _ pitch: Int, _ v: Double, host: UInt64 = 0, midi: Bool = false) {
        renderer.play(live: NoteEvent(kind: .on, pitch: Int32(pitch), value: Float(v)), track: t, host: host, midi: midi)
    }
    public func noteOff(_ t: ID, _ pitch: Int, host: UInt64 = 0, midi: Bool = false) {
        renderer.play(live: NoteEvent(kind: .off, pitch: Int32(pitch)), track: t, host: host, midi: midi)
    }
    private var comparison: Comparison?
    /// The finished song the mix can be switched to. The one before stays alive until the audio thread has surely let go of it.
    public func compare(_ c: Comparison?) {
        let old = comparison
        comparison = c
        renderer.compare(c)
        if let old { DispatchQueue.global().asyncAfter(deadline: .now() + 2) { withExtendedLifetime(old) {} } }
    }
    private lazy var sending = MIDIOutput(renderer.outgoing)
    /// Held keys that repeat in time with the song.
    public private(set) lazy var repeating: NoteRepeat = NoteRepeat(
        moment: { [weak self] h in
            guard let self, let p = currentPlan() else { return NoteRepeat.Moment(beat: 0, playing: false, speed: 2) }
            let b = beat(at: h)
            let loop = p.loopEnd > p.loopStart ? p.beat(Double(p.loopStart))...p.beat(Double(p.loopEnd)) : nil
            return NoteRepeat.Moment(beat: b, playing: renderer.clock.playing, speed: p.seg(sample: p.sample(b)).bpm / 60, loop: loop)
        }, lag: { [renderer] in Double(renderer.lag.value) },
        play: { [renderer] on, t, pitch, v, h in
            renderer.play(repeated: NoteEvent(kind: on ? .on : .off, pitch: Int32(pitch), value: Float(v)), track: t, host: h)
        })
    public func pedal(_ t: ID, _ v: Double, midi: Bool = false) {
        renderer.play(live: NoteEvent(kind: .sustain, value: Float(v)), track: t, host: 0, midi: midi)
    }
    public func bend(_ t: ID, _ v: Double, midi: Bool = false) {
        renderer.play(live: NoteEvent(kind: .bend, value: Float(v)), track: t, host: 0, midi: midi)
    }
    public func mod(_ t: ID, _ v: Double, midi: Bool = false) {
        renderer.play(live: NoteEvent(kind: .mod, value: Float(v)), track: t, host: 0, midi: midi)
    }
    /// A note with a set length, for previews.
    public func audition(_ t: ID, _ pitch: Int, _ v: Double = 0.75, seconds: Double = 0.5) {
        renderer.play(
            live: NoteEvent(kind: .on, pitch: Int32(pitch), value: Float(v), length: Int(seconds * engineRate)), track: t, host: 0)
    }

    // MARK: Recording

    private var writer: Thread?, tape: [[Float]] = [], recStart: (beat: Double, loop: Double, looping: Bool)?
    private var heardAt: [Mending.Stamp] = [], tapedAt: [Mending.Stamp] = [], stalls = 0
    private let tapeLock = NSLock(), writing = Atomic<Bool>(false), startHost = Atomic<UInt64>(0)
    public var isRecording: Bool { recStart != nil }
    /// The input being recorded. It stays here if it's unplugged, so the take survives.
    private var taping: InputUnit?
    /// A Bluetooth headset changes its sample rate when its microphone opens. The first take has to wait for that, or it would be unreadable.
    private func settle() {
        guard let i = inp, let t = Devices.get(i.device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)),
            t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
        else { return }
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.05)
            if let r = Devices.get(i.device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0)),
                r != i.rate
            {
                closeInput()
                openInput()
                return
            }
        }
    }

    /// Starts capture, then playback. `loop` is the pass length in beats, or 0 for a single pass.
    /// `spool` is a file the channels in `channels` are also written to as they come in, so a take survives a crash.
    public func record(from beat: Double, countIn: Double, loop: Double, spool: URL? = nil, channels: ClosedRange<Int> = 0...0) -> Bool {
        let new = inp == nil
        guard openInput() else { return false }
        if new { settle() }
        guard let i = inp else { return false }
        taping = i
        flush()
        tape = Array(repeating: [], count: i.channels)
        i.tape.clear()
        while i.marks.pop() != nil {}
        heardAt = []
        tapedAt = []
        stalls = renderer.overloads.load(ordering: .relaxed)
        i.firstHost.store(0, ordering: .relaxed)
        i.dropped.store(0, ordering: .relaxed)
        startHost.store(0, ordering: .relaxed)
        recStart = (beat, loop, loop > 0)
        keepsafe = nil
        wanted = channels
        unkept.store(false, ordering: .relaxed)
        if let u = spool, channels.lowerBound < i.channels {
            let c = channels.lowerBound...min(channels.upperBound, i.channels - 1)
            try? FileManager.default.removeItem(at: u)
            keepsafe =
                (try? AVAudioFile(
                    forWriting: u,
                    settings: [
                        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: i.rate, AVNumberOfChannelsKey: c.count,
                        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                    ], commonFormat: .pcmFormatFloat32, interleaved: false)).map { ($0, c) }
            if keepsafe == nil { unkept.store(true, ordering: .relaxed) }
        }
        writing.store(true, ordering: .releasing)
        i.recording.store(true, ordering: .releasing)
        let t = Thread { [weak self] in
            while let self, self.writing.load(ordering: .acquiring) || i.tape.count > 0 {
                self.pull(i)
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        t.qualityOfService = .userInitiated
        writer = t
        t.start()
        renderer.commands.push(Command(.play, beat, countIn))
        return true
    }
    private func pull(_ i: InputUnit) {
        while let m = i.marks.pop() { tapedAt.append(Mending.Stamp(frame: Double(m.frame), at: HostTime.seconds(m.host))) }
        stampSong()
        let frames = i.tape.count / i.channels
        guard frames > 0 else { return }
        var new = Array(repeating: [Float](), count: i.channels)
        for c in new.indices where c < 2 || wanted.contains(c) { new[c].reserveCapacity(frames) }
        // An interface with many inputs would fill the memory with channels nobody asked for.
        for _ in 0..<frames {
            for c in 0..<i.channels {
                let v = i.tape.pop() ?? 0
                if c < 2 || wanted.contains(c) { new[c].append(v) }
            }
        }
        tapeLock.withLock { for c in new.indices where c < tape.count { tape[c] += new[c] } }
        if let (f, ch) = keepsafe, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(frames)) {
            b.frameLength = AVAudioFrameCount(frames)
            for (k, c) in ch.enumerated() {
                new[c].withUnsafeBufferPointer { b.floatChannelData![k].update(from: $0.baseAddress!, count: frames) }
            }
            do { try f.write(from: b) } catch {
                keepsafe = nil
                unkept.store(true, ordering: .relaxed)
            }
        }
        // The clock is read while rolling: it maps the timeline start to when it was heard.
        if startHost.load(ordering: .relaxed) == 0, let r = recStart, let p = currentPlan() {
            let c = renderer.clock
            if c.playing, c.host > 0, renderer.passes.load(ordering: .acquiring) == 0 {
                let dt = (Double(c.sample) - p.sample(r.beat)) / engineRate
                startHost.store(HostTime.host(HostTime.seconds(c.host) - dt), ordering: .relaxed)
            }
        }
    }
    /// Notes which moment of the song is being heard right now. Rounds of a loop are counted on.
    private func stampSong() {
        let c = renderer.clock
        guard c.playing, c.host > 0, startHost.load(ordering: .relaxed) != 0, let r = recStart, let p = currentPlan() else { return }
        var s = Double(c.sample) - p.sample(r.beat)
        let at = HostTime.seconds(c.host)
        if let l = heardAt.last {
            guard at > l.at else { return }
            let round = Double(p.loopEnd - p.loopStart)
            if round > 0 { s += ((l.frame + (at - l.at) * engineRate - s) / round).rounded() * round }
            guard s >= l.frame else { return }
        }
        heardAt.append(Mending.Stamp(frame: s, at: at))
    }
    /// The file a take is written to while it's recorded, and the input channels in it. Only the writer's thread uses it.
    private var keepsafe: (file: AVAudioFile, channels: ClosedRange<Int>)?
    /// The inputs this recording is about.
    private var wanted = 0...1
    /// The take is only in memory: the file couldn't be written, most likely because the disk is full.
    public var takeUnkept: Bool { unkept.load(ordering: .relaxed) }
    private let unkept = Atomic(false)
    /// Seconds into the take at which the song began to be heard. Known shortly after it starts rolling.
    public var recordingLead: Double? {
        guard let i = taping, recStart != nil, let p = currentPlan() else { return nil }
        let a = i.firstHost.load(ordering: .acquiring)
        let h = startHost.load(ordering: .relaxed)
        guard a > 0, h > 0 else { return nil }
        return HostTime.seconds(h) - HostTime.seconds(a) + Double(p.latency) / engineRate + (settings.trims[devicePair] ?? 0) / 1000
    }
    /// Recent input for drawing while recording: peaks per ~10 ms.
    public func tapePeaks(channel: Int, from: Int) -> [Float] {
        tapeLock.withLock {
            guard channel < tape.count else { return [] }
            let n = tape[channel].count / 480
            return from < n
                ? (from..<n).map { k in
                    var m: Float = 0
                    for j in k * 480..<(k + 1) * 480 { m = max(m, abs(tape[channel][j])) }
                    return m
                } : []
        }
    }
    public func finishRecording(channel: Int, stereo: Bool) -> Recording? { finishRecordings([(channel, stereo)])[0] }
    /// Everything that was recorded together, one for each track: which input it had, and whether it took the next one as well.
    public func finishRecordings(_ want: [(channel: Int, stereo: Bool)]) -> [Recording?] {
        let none = [Recording?](repeating: nil, count: want.count)
        guard let i = taping, let r = recStart else {
            recStart = nil
            taping = nil
            return none
        }
        defer {
            taping = nil
            if inp == nil { openInput() }
            for d in Array(rates.keys) { rateChanged(d) }
        }
        i.recording.store(false, ordering: .releasing)
        writing.store(false, ordering: .releasing)
        renderer.commands.push(Command(.stop))
        while i.tape.count >= i.channels { Thread.sleep(forTimeInterval: 0.01) }
        while writer?.isFinished == false { Thread.sleep(forTimeInterval: 0.005) }
        writer = nil
        keepsafe = nil
        recStart = nil
        let first = i.firstHost.load(ordering: .acquiring)
        let heard = startHost.load(ordering: .relaxed)
        var ch = tapeLock.withLock { () -> [[Float]] in
            let t = tape
            tape = []
            return t
        }
        guard first > 0, heard > 0, ch.first?.isEmpty == false, let p = currentPlan() else { return none }
        // Only what somebody wanted is worked on. A single microphone may be on the other input than the one that was chosen.
        let from = want.map { w -> [Int] in
            guard w.channel < ch.count, !ch[w.channel].isEmpty else { return [] }
            if w.stereo, w.channel + 1 < ch.count, !ch[w.channel + 1].isEmpty { return [w.channel, w.channel + 1] }
            return [want.count == 1 ? AudioEngine.pick(w.channel, ch) : w.channel]
        }
        let used = Array(Set(from.flatMap { $0 })).sorted()
        guard !used.isEmpty else { return none }
        ch = used.map { ch[$0] }
        if i.rate != engineRate { ch = ch.map { AudioFiles.resample($0, from: i.rate) } }
        // Both devices run on clocks of their own. Where one of them stumbled or drifted, the take is put back in time with the song.
        let lead = HostTime.seconds(heard) - HostTime.seconds(first)
        let fixed = Mending.mend(
            ch, input: tapedAt.map { Mending.Stamp(frame: $0.frame * engineRate / i.rate, at: $0.at) }, song: heardAt, lead: lead)
        ch = fixed.channels
        tapedAt = []
        heardAt = []
        let passSec = r.looping ? (p.sample(r.beat + r.loop) - p.sample(r.beat)) / engineRate : 0
        let ps = Alignment.passes(
            firstSample: HostTime.seconds(first), heardStart: HostTime.seconds(heard) + Double(p.latency) / engineRate,
            duration: Double(ch[0].count) / engineRate, passLength: passSec, looping: r.looping,
            trim: (settings.trims[devicePair] ?? 0) / 1000)
        let lost = i.dropped.load(ordering: .relaxed)
        let stumbled = renderer.overloads.load(ordering: .relaxed) - stalls
        return from.map { f -> Recording? in
            guard !f.isEmpty else { return nil }
            var rec = Recording(
                channels: f.map { c in ch[used.firstIndex(of: c)!] }, passes: ps,
                passLength: r.looping ? passSec : max(0, Double(ch[0].count) / engineRate - ps[0]), startBeat: r.beat, dropped: lost)
            rec.channel = f[0]
            rec.lost = fixed.lost
            rec.moved = fixed.moved
            rec.stalls = stumbled
            return rec
        }
    }
}

extension AudioFiles {
    static func resample(_ x: [Float], from rate: Double) -> [Float] {
        guard let a = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
            let b = AVAudioFormat(standardFormatWithSampleRate: engineRate, channels: 1), let c = AVAudioConverter(from: a, to: b),
            let i = AVAudioPCMBuffer(pcmFormat: a, frameCapacity: AVAudioFrameCount(x.count)),
            let o = AVAudioPCMBuffer(pcmFormat: b, frameCapacity: AVAudioFrameCount(Double(x.count) * engineRate / rate) + 4096)
        else { return x }
        i.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { i.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        nonisolated(unsafe) var fed = false
        nonisolated(unsafe) let src = i
        c.convert(to: o, error: nil) { _, s in
            if fed {
                s.pointee = .endOfStream
                return nil
            }
            fed = true
            s.pointee = .haveData
            return src
        }
        return Array(UnsafeBufferPointer(start: o.floatChannelData![0], count: Int(o.frameLength)))
    }
}
