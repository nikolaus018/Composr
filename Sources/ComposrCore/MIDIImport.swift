import Foundation

extension MIDIFile {
    /// What's in a standard MIDI file: one part for every track and channel that plays something.
    public struct Contents: Sendable {
        public struct Part: Sendable {
            public var name: String, drums: Bool, program: Int, notes: [PlayedNote], controls: [ControlLane] = []
        }
        public var parts: [Part] = [], tempo: Double?, meter: (top: Int, bottom: Int)?
        /// What changes on the way, in beats, the ones at the beginning included.
        public var tempos: [TempoChange] = [], meters: [(beat: Double, top: Int, bottom: Int)] = []
        public var names: [(beat: Double, name: String)] = [], keys: [KeyChange] = []
        /// Beats until the last note ends.
        public var length: Double { parts.flatMap(\.notes).map { $0.start + $0.length }.max() ?? 0 }
    }
    public static func isMIDI(_ u: URL) -> Bool { ["mid", "midi", "smf"].contains(u.pathExtension.lowercased()) }

    /// Reads a file of any format with timing in ticks per beat. Nil when it's damaged or isn't one.
    public static func read(_ d: Data) -> Contents? {
        let b = [UInt8](d)
        func int(_ at: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 << 8 | Int(b[at + $1]) } }
        guard b.count > 14, Array(b[0..<4]) == Array("MThd".utf8) else { return nil }
        let ppq = int(12, 2)
        guard ppq > 0, ppq < 0x8000 else { return nil }
        var out = Contents()
        var at = 8 + int(4, 4)
        var index = 0
        while at + 8 <= b.count {
            let size = int(at + 4, 4)
            let end = min(b.count, at + 8 + size)
            let track = Array(b[at..<at + 4]) == Array("MTrk".utf8)
            var i = at + 8
            at = at + 8 + size
            guard track else { continue }
            index += 1
            var tick = 0
            var status: UInt8 = 0
            var name = ""
            var program = [Int](repeating: 0, count: 16)
            var open: [Int: [(tick: Int, velocity: Double)]] = [:]
            var sung: [Int: String] = [:]
            var notes: [Int: [PlayedNote]] = [:]
            var turns: [Int: [ControlLane.Kind: [AutomationPoint]]] = [:]
            func turn(_ ch: Int, _ k: ControlLane.Kind, _ v: Double) {
                turns[ch, default: [:]][k, default: []].append(AutomationPoint(Double(tick) / Double(ppq), v, hold: true))
            }
            func length() -> Int? {
                var v = 0
                for _ in 0..<4 {
                    guard i < end else { return nil }
                    let x = b[i]
                    i += 1
                    v = v << 7 | Int(x & 127)
                    if x < 128 { return v }
                }
                return v
            }
            func finish(_ ch: Int, _ pitch: Int, _ now: Int) {
                let k = ch << 8 | pitch
                guard var l = open[k], !l.isEmpty else { return }
                let on = l.removeFirst()
                open[k] = l
                notes[ch, default: []].append(
                    PlayedNote(
                        pitch: pitch, start: Double(on.tick) / Double(ppq), length: max(0.02, Double(now - on.tick) / Double(ppq)),
                        velocity: on.velocity, lyric: sung[on.tick]))
            }
            while i < end {
                guard let wait = length(), i < end else { break }
                tick += wait
                if b[i] >= 128 {
                    status = b[i]
                    i += 1
                }
                switch status {
                case 0xFF:
                    guard i < end else { break }
                    let kind = b[i]
                    i += 1
                    guard let n = length(), i + n <= end else {
                        i = end
                        break
                    }
                    if kind == 0x03, name.isEmpty {
                        name = String(decoding: b[i..<i + n], as: UTF8.self).trimmingCharacters(
                            in: .whitespacesAndNewlines.union(.controlCharacters))
                    } else if kind == 0x05, n > 0 {
                        let t = String(decoding: b[i..<i + n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
                        if !t.isEmpty { sung[tick] = String(t.prefix(40)) }
                    } else if kind == 0x51, n == 3, int(i, 3) > 0 {
                        let t = min(300, max(20, (60_000_000 / Double(int(i, 3)) * 100).rounded() / 100))
                        if out.tempo == nil { out.tempo = t }
                        out.tempos.append(TempoChange(beat: Double(tick) / Double(ppq), bpm: t))
                    } else if kind == 0x58, n >= 2, b[i] > 0, b[i] <= 32, b[i + 1] < 6 {
                        if out.meter == nil { out.meter = (Int(b[i]), 1 << Int(b[i + 1])) }
                        out.meters.append((Double(tick) / Double(ppq), Int(b[i]), 1 << Int(b[i + 1])))
                    } else if kind == 0x06, n > 0 {
                        let t = String(decoding: b[i..<i + n], as: UTF8.self).trimmingCharacters(
                            in: .whitespacesAndNewlines.union(.controlCharacters))
                        if !t.isEmpty { out.names.append((Double(tick) / Double(ppq), String(t.prefix(60)))) }
                    } else if kind == 0x59, n == 2, abs(Int(Int8(bitPattern: b[i]))) <= 7, b[i + 1] < 2 {
                        let minor = b[i + 1] == 1
                        let tonic = ((Int(Int8(bitPattern: b[i])) * 7 + (minor ? 9 : 0)) % 12 + 12) % 12
                        out.keys.append(KeyChange(beat: Double(tick) / Double(ppq), key: Key(tonic, minor ? .minor : .major)))
                    }
                    i += n
                    if kind == 0x2F { i = end }
                case 0xF0, 0xF7:
                    guard let n = length() else {
                        i = end
                        break
                    }
                    i += n
                case 0x80...0xEF:
                    let ch = Int(status & 15)
                    let two = !(0xC0...0xDF).contains(status)
                    guard i + (two ? 2 : 1) <= end else {
                        i = end
                        break
                    }
                    let a = Int(b[i] & 127)
                    let v = two ? Int(b[i + 1] & 127) : 0
                    i += two ? 2 : 1
                    switch status & 0xF0 {
                    case 0x90 where v > 0: open[ch << 8 | a, default: []].append((tick, Double(v) / 127))
                    case 0x80, 0x90: finish(ch, a, tick)
                    case 0xC0: program[ch] = a
                    case 0xE0: turn(ch, .bend, Double(a | v << 7) / 16384)
                    case 0xB0 where a == 1: turn(ch, .mod, Double(v) / 127)
                    case 0xB0 where a == 64: turn(ch, .sustain, v >= 64 ? 1 : 0)
                    default: break
                    }
                default: i = end
                }
            }
            for (k, l) in open { for _ in l { finish(k >> 8, k & 255, tick) } }  // never let go
            for (ch, n) in notes.sorted(by: { $0.key < $1.key }) {
                let title = name.isEmpty ? "MIDI \(index)" : name
                out.parts.append(
                    Contents.Part(
                        name: notes.count > 1 ? "\(title) \(ch + 1)" : title, drums: ch == 9, program: program[ch],
                        notes: n.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) },
                        controls: ControlLane.Kind.allCases.compactMap { k in turns[ch]?[k].map { ControlLane(k, $0) } }))
            }
        }
        out.tempos = evened(out.tempos.sorted { $0.beat < $1.beat })
        out.meters.sort { $0.beat < $1.beat }
        out.names.sort { $0.beat < $1.beat }
        out.keys.sort { $0.beat < $1.beat }
        return out.parts.isEmpty ? nil : out
    }
    /// A tempo that changes evenly comes as many small steps. They're put together again.
    static func evened(_ t: [TempoChange]) -> [TempoChange] {
        var out: [TempoChange] = []
        var i = 0
        while i < t.count {
            var j = i
            while j + 1 < t.count, t[j + 1].beat - t[j].beat <= 1.01, t[j + 1].bpm != t[j].bpm,
                j == i || (t[j + 1].bpm > t[j].bpm) == (t[i + 1].bpm > t[i].bpm)
            { j += 1 }
            var c = t[i]
            if j - i >= 4 {
                c.glide = true
                out.append(c)
                i = j
                // The last step is where it arrives, and it may go on from there.
                if i == t.count - 1 {
                    out.append(t[i])
                    break
                }
                continue
            }
            if c.bpm != out.last?.bpm || out.last?.glide == true { out.append(c) }
            i += 1
        }
        return out
    }
}

extension Song {
    /// Takes over what a MIDI file says about the whole song: tempo and time signature changes, keys, and the names of its parts.
    public mutating func frame(from m: MIDIFile.Contents) {
        if m.tempos.count > 1 {
            tempoTrack = m.tempos
            if tempoTrack![0].beat > 0.01 { tempoTrack!.insert(TempoChange(beat: 0, bpm: tempo), at: 0) }
            tempo = tempoTrack![0].bpm
        }
        for x in m.meters where x.beat > 0.01 { setMeter(x.top, x.bottom, from: x.beat) }
        if let k = m.keys.first { key = k.key }
        if m.keys.count > 1 { for k in m.keys.dropFirst() where k.key != key(at: k.beat) { setKey(k.key, from: k.beat) } }
        guard !m.names.isEmpty else { return }
        let end = max(m.length, (m.names.last?.beat ?? 0) + barLength)
        var l: [Marker] = []
        for (i, n) in m.names.enumerated() {
            let to = i + 1 < m.names.count ? m.names[i + 1].beat : barLines.up(end - 0.02)
            // Several at the same place: the last one counts.
            if to - n.beat > 0.2 { l.append(Marker(name: n.name, at: n.beat, length: to - n.beat, color: i % 10)) }
        }
        markers = l.isEmpty ? nil : l
    }
}
