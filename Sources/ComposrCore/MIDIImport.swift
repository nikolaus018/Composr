import Foundation

extension MIDIFile {
    /// What's in a standard MIDI file: one part for every track and channel that plays something.
    public struct Contents: Sendable {
        public struct Part: Sendable {
            public var name: String, drums: Bool, program: Int, notes: [PlayedNote], controls: [ControlLane] = []
        }
        public var parts: [Part] = [], tempo: Double?, meter: (top: Int, bottom: Int)?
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
                        velocity: on.velocity))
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
                    } else if kind == 0x51, n == 3, out.tempo == nil, int(i, 3) > 0 {
                        out.tempo = (60_000_000 / Double(int(i, 3)) * 100).rounded() / 100
                    } else if kind == 0x58, n >= 2, out.meter == nil, b[i] > 0, b[i + 1] < 6 {
                        out.meter = (Int(b[i]), 1 << Int(b[i + 1]))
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
        return out.parts.isEmpty ? nil : out
    }
}
