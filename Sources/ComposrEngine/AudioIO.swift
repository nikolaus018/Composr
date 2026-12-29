import AudioToolbox
import CoreAudio
import Foundation
import Synchronization

public struct AudioDevice: Identifiable, Hashable, Sendable {
    public var id: AudioDeviceID, uid: String, name: String, inputs: Int, outputs: Int, rate: Double, isBuiltIn: Bool
}

public enum Devices {
    static func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress
    { AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain) }
    static func get<T>(
        _ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ v: T
    ) -> T? {
        var a = addr(s, scope)
        var v = v
        var n = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(id, &a, 0, nil, &n, $0) } == noErr ? v : nil
    }
    static func string(_ id: AudioObjectID, _ s: AudioObjectPropertySelector) -> String {
        var a = addr(s)
        var n = UInt32(MemoryLayout<CFString?>.size)
        var v: Unmanaged<CFString>?
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(id, &a, 0, nil, &n, $0) } == noErr
            ? (v?.takeRetainedValue() as String? ?? "") : ""
    }
    static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration, scope)
        var n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &n) == noErr, n > 0 else { return 0 }
        let p = UnsafeMutableRawPointer.allocate(byteCount: Int(n), alignment: 16)
        defer { p.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &n, p) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(p.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) {
            $0 + Int($1.mNumberChannels)
        }
    }
    public static func all() -> [AudioDevice] {
        var a = addr(kAudioHardwarePropertyDevices)
        var n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(n) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &ids) == noErr else { return [] }
        return ids.map { d in
            AudioDevice(
                id: d, uid: string(d, kAudioDevicePropertyDeviceUID), name: string(d, kAudioObjectPropertyName),
                inputs: channels(d, kAudioObjectPropertyScopeInput), outputs: channels(d, kAudioObjectPropertyScopeOutput),
                rate: get(d, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(0)) ?? 0,
                isBuiltIn: get(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0))
                    == kAudioDeviceTransportTypeBuiltIn)
        }.filter { $0.inputs + $0.outputs > 0 }
    }
    public static func defaultID(input: Bool) -> AudioDeviceID? {
        get(
            AudioObjectID(kAudioObjectSystemObject),
            input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal,
            AudioDeviceID(0)
        ).flatMap { $0 == 0 ? nil : $0 }
    }
    /// A microphone that isn't wired up as an audio device: an iPhone, a Bluetooth headset, AirPlay.
    public static func wireless(_ d: AudioDeviceID) -> Bool {
        let t = get(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0))
        return [
            kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeContinuityCaptureWired,
            kAudioDeviceTransportTypeContinuityCaptureWireless, kAudioDeviceTransportTypeAirPlay,
        ].contains(t)
    }
    /// Converter and driver delay in frames, beyond what buffer timestamps already include.
    static func latency(_ d: AudioDeviceID, input: Bool) -> Int {
        let sc = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        var t = Int(get(d, kAudioDevicePropertyLatency, sc, UInt32(0)) ?? 0)
        var a = addr(kAudioDevicePropertyStreams, sc)
        var n = UInt32(MemoryLayout<AudioStreamID>.size)
        var s = AudioStreamID(0)
        if AudioObjectGetPropertyData(d, &a, 0, nil, &n, &s) == noErr {
            t += Int(get(s, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal, UInt32(0)) ?? 0)
        }
        return t
    }
}

func check(_ c: OSStatus, _ w: String) throws { if c != noErr { throw AudioIOError.device(w, c) } }

private func hal(_ dev: AudioDeviceID, input: Bool) throws -> AudioUnit {
    var d = AudioComponentDescription(
        componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    guard let c = AudioComponentFindNext(nil, &d) else { throw AudioIOError.device("Finding the audio output", -1) }
    var u: AudioUnit?
    try check(AudioComponentInstanceNew(c, &u), "Opening the audio device")
    let unit = u!
    // A device that can't be opened is tried again and again. Each try must give back what it took.
    var fine = false
    defer { if !fine { AudioComponentInstanceDispose(unit) } }
    var on: UInt32 = input ? 1 : 0
    var off: UInt32 = input ? 0 : 1
    var id = dev
    try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, 4), "Enabling input")
    try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, 4), "Enabling output")
    try check(
        AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size)),
        "Selecting the device")
    fine = true
    return unit
}
private func format(_ rate: Double, _ ch: Int) -> AudioStreamBasicDescription {
    AudioStreamBasicDescription(
        mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved, mBytesPerPacket: 4,
        mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(ch), mBitsPerChannel: 32, mReserved: 0)
}
private func setBuffer(_ d: AudioDeviceID, _ n: Int) {
    var a = Devices.addr(kAudioDevicePropertyBufferFrameSize)
    var v = UInt32(n)
    AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v)
}

/// Pulls audio from the renderer.
final class OutputUnit: @unchecked Sendable {
    let unit: AudioUnit, renderer: Renderer, device: AudioDeviceID
    private let extra: UInt64  // device latency in host ticks
    let scratchL = allocate(8192), scratchR = allocate(8192)
    /// For automated checks: everything runs and meters, but nothing reaches the speakers.
    private let silent = ProcessInfo.processInfo.environment["COMPOSR_SILENT"] != nil
    init(_ dev: AudioDeviceID, renderer: Renderer, buffer: Int) throws {
        device = dev
        self.renderer = renderer
        let rate = Devices.get(dev, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(48000)) ?? 48000
        extra = HostTime.host(Double(Devices.latency(dev, input: false)) / max(8000, rate))
        setBuffer(dev, buffer)
        unit = try hal(dev, input: false)
        // The unit converts from the engine's 48 kHz when the device runs at another rate.
        var f = format(engineRate, 2)
        try check(
            AudioUnitSetProperty(
                unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, UInt32(MemoryLayout.size(ofValue: f))),
            "Setting the output format")
        var maxF: UInt32 = 8192
        AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxF, 4)
        var cb = AURenderCallbackStruct(
            inputProc: { ref, _, ts, _, n, io in
                let me = Unmanaged<OutputUnit>.fromOpaque(ref).takeUnretainedValue()
                guard let io else { return noErr }
                let b = UnsafeMutableAudioBufferListPointer(io)
                let now = mach_absolute_time()
                let frames = Int(n)
                guard b.count >= 1, frames <= 8192, let l = b[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                let r = b.count > 1 ? b[1].mData!.assumingMemoryBound(to: Float.self) : me.scratchR
                let out = ts.pointee.mFlags.contains(.hostTimeValid) ? ts.pointee.mHostTime + me.extra : now
                me.renderer.render(l, r, frames, now: now, out: out)
                if me.silent {
                    for i in 0..<frames {
                        l[i] = 0
                        r[i] = 0
                    }
                }
                let used = Float(HostTime.seconds(Int64(mach_absolute_time() - now)) / (Double(frames) / engineRate))
                me.renderer.load.value = max(used, me.renderer.load.value * 0.995)
                if used > 1 { me.renderer.overloads.add(1, ordering: .relaxed) }
                return noErr
            }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try check(
            AudioUnitSetProperty(
                unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, UInt32(MemoryLayout.size(ofValue: cb))),
            "Installing the renderer")
        try check(AudioUnitInitialize(unit), "Starting the output")
        try check(AudioOutputUnitStart(unit), "Starting the output")
    }
    private var closed = false
    func stop() {
        guard !closed else { return }
        closed = true
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }
    // Also when starting it failed: a unit left open is restarted by macOS when devices change, and calls into freed memory.
    deinit {
        stop()
        scratchL.deallocate()
        scratchR.deallocate()
    }
}

/// Captures from the input device into rings: one for monitoring, one for the disk writer.
final class InputUnit: @unchecked Sendable {
    let unit: AudioUnit, device: AudioDeviceID, channels: Int, rate: Double, feed: InputFeed
    let tape: Ring<Float>  // frames, channels adjacent
    /// Which frame of the tape was captured when, once for every block. A block that never came shows up as a jump.
    struct Mark: BitwiseCopyable { var frame: Int, host: UInt64 }
    let marks = Ring<Mark>(capacity: 8192)
    private var taped = 0
    let recording = Atomic<Bool>(false), firstHost = Atomic<UInt64>(0), dropped = Atomic<Int>(0)
    let levels: [RTFloat]
    /// The last moments of every input, going round, for the tuner.
    static let kept = 16384
    private let lately: [Buf], latelyAt = Atomic<Int>(0)
    func latest(_ c: Int, _ n: Int) -> [Float] {
        let b = lately[min(max(0, c), channels - 1)]
        let at = latelyAt.load(ordering: .acquiring)
        guard at >= n else { return [] }
        return (0..<n).map { b[(at - n + $0) & (Self.kept - 1)] }
    }
    /// What came in since the last time somebody asked, for as long as it's kept.
    func since(_ at: inout Int, _ c: Int) -> [Float] {
        let now = latelyAt.load(ordering: .acquiring)
        let n = min(max(0, now - at), Self.kept - 2048)
        at = now
        let b = lately[min(max(0, c), channels - 1)]
        return (0..<n).map { b[(now - n + $0) & (Self.kept - 1)] }
    }
    private let extra: UInt64, bufs: [Buf], list: UnsafeMutableAudioBufferListPointer
    init(_ dev: AudioDeviceID, buffer: Int) throws {
        device = dev
        channels = min(8, max(1, Devices.channels(dev, kAudioObjectPropertyScopeInput)))
        rate = Devices.get(dev, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Float64(48000)) ?? 48000
        extra = HostTime.host(Double(Devices.latency(dev, input: true)) / max(8000, rate))
        levels = (0..<channels).map { _ in RTFloat() }
        feed = InputFeed(channels: channels, rate: rate)
        tape = Ring(capacity: Int(rate) * channels * 4)
        bufs = (0..<channels).map { _ in allocate(8192) }
        lately = (0..<channels).map { _ in allocate(Self.kept) }
        list = AudioBufferList.allocate(maximumBuffers: channels)
        // A phone or a headset sends its sound in bursts. Asking for tiny pieces only makes gaps.
        setBuffer(dev, Devices.wireless(dev) ? max(1024, buffer) : buffer)
        unit = try hal(dev, input: true)
        var f = format(rate, channels)
        try check(
            AudioUnitSetProperty(
                unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &f, UInt32(MemoryLayout.size(ofValue: f))),
            "Setting the input format")
        var maxF: UInt32 = 8192
        AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxF, 4)
        var cb = AURenderCallbackStruct(
            inputProc: { ref, flags, ts, bus, n, _ in
                Unmanaged<InputUnit>.fromOpaque(ref).takeUnretainedValue().capture(flags, ts, bus, n)
            }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try check(
            AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb, UInt32(MemoryLayout.size(ofValue: cb))),
            "Installing the recorder")
        try check(AudioUnitInitialize(unit), "Starting the input")
        try check(AudioOutputUnitStart(unit), "Starting the input")
    }
    private func capture(
        _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ ts: UnsafePointer<AudioTimeStamp>, _ bus: UInt32, _ n: UInt32
    ) -> OSStatus {
        guard n <= 8192 else { return noErr }
        for c in 0..<channels { list[c] = AudioBuffer(mNumberChannels: 1, mDataByteSize: n * 4, mData: UnsafeMutableRawPointer(bufs[c])) }
        let e = AudioUnitRender(unit, flags, ts, bus, n, list.unsafeMutablePointer)
        guard e == noErr else { return e }
        let m = Int(n)
        for c in 0..<channels {
            feed.write(c, bufs[c], m)
            var pk: Float = 0
            let at = latelyAt.load(ordering: .relaxed)
            for i in 0..<m {
                pk = max(pk, abs(bufs[c][i]))
                lately[c][(at + i) & (Self.kept - 1)] = bufs[c][i]
            }
            levels[c].peak(pk)
        }
        latelyAt.add(m, ordering: .releasing)
        feed.advance(m)
        if recording.load(ordering: .acquiring) {
            if firstHost.load(ordering: .relaxed) == 0 {
                firstHost.store(ts.pointee.mHostTime &- extra, ordering: .releasing)
                taped = 0
            }
            marks.push(Mark(frame: taped, host: ts.pointee.mHostTime &- extra))
            // Whole frames only: half of one would swap the channels for the rest of the take.
            for i in 0..<m {
                if tape.room >= channels {
                    taped += 1
                    for c in 0..<channels { tape.push(bufs[c][i]) }
                } else {
                    dropped.add(1, ordering: .relaxed)
                }
            }
        }
        return noErr
    }
    private var closed = false
    func stop() {
        guard !closed else { return }
        closed = true
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }
    deinit {
        stop()
        bufs.forEach { $0.deallocate() }
        lately.forEach { $0.deallocate() }
        free(list.unsafeMutablePointer)
    }
}
