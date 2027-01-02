import AVFoundation
import Foundation
import Synchronization

/// Where each recording sits inside a pack, and what it is.
public struct PackIndex: Codable, Sendable {
    public struct Zone: Codable, Sendable {
        /// Exact pitch as a fractional MIDI note, so slightly sharp or flat recordings play in tune.
        public var note: Double
        public var layer: Int, turn: Int, start: Int, length: Int
        public var loopStart: Int?, loopEnd: Int?
        public var pad: Int?
        public init(
            note: Double, layer: Int, turn: Int, start: Int, length: Int, loopStart: Int? = nil, loopEnd: Int? = nil, pad: Int? = nil
        ) {
            self.note = note
            self.layer = layer
            self.turn = turn
            self.start = start
            self.length = length
            self.loopStart = loopStart
            self.loopEnd = loopEnd
            self.pad = pad
        }
    }
    public var name: String, layers: Int, channels: Int, zones: [Zone]
    public init(name: String, layers: Int, channels: Int, zones: [Zone]) {
        self.name = name
        self.layers = layers
        self.channels = channels
        self.zones = zones
    }
}

/// A set of recordings in memory. Loaded once, shared by every track.
final class SamplePack: @unchecked Sendable {
    let index: PackIndex
    let l: UnsafeMutablePointer<Int16>, r: UnsafeMutablePointer<Int16>, count: Int
    /// For keys that were let go early: where a held note goes round, by zone.
    private(set) var rings: [Int: (from: Int, to: Int, wrap: Float)] = [:]
    /// Reads a pack a little at a time, straight into the form it's played from. As one piece in full precision, the grand piano took 300 MB of room for a moment, and macOS went on counting it.
    init?(index: PackIndex, _ url: URL) {
        guard let f = try? AVAudioFile(forReading: url), f.processingFormat.sampleRate == engineRate, f.length > 9600,
            let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65536)
        else { return nil }
        let two = f.processingFormat.channelCount > 1
        let all = Int(f.length)
        func room() -> UnsafeMutablePointer<Int16> {
            let p = UnsafeMutablePointer<Int16>.allocate(capacity: all + 9608)
            p.initialize(repeating: 0, count: all + 9608)
            return p
        }
        let a = room()
        let z = two ? room() : a
        var at = 0
        var off = 0
        while at < all {
            b.frameLength = 0
            guard (try? f.read(into: b, frameCount: 65536)) != nil, b.frameLength > 0, let d = b.floatChannelData else { break }
            let n = Int(b.frameLength)
            // The encoder pads the front; a click at a known place says by how much.
            if at == 0 { off = ((0..<min(9600, n)).max { abs(d[0][$0]) < abs(d[0][$1]) } ?? 4800) - 4800 }
            for (c, p) in (two ? [a, z] : [a]).enumerated() {
                let x = d[c]
                for i in max(0, off - at)..<max(max(0, off - at), n) {
                    let v = x[i]
                    p[at + i - off] = v.isFinite ? Int16(max(-1, min(1, v)) * 32767) : 0
                }
            }
            at += n
        }
        guard at > 9600 else {
            if two { z.deallocate() }
            a.deallocate()
            return nil
        }
        self.index = index
        count = at - off
        l = a
        r = z
        guard ["rhodes", "upright"].contains(index.name) else { return }
        let zs = index.zones
        let lock = NSLock()
        nonisolated(unsafe) let x = l
        let total = count
        nonisolated(unsafe) var found: [Int: (from: Int, to: Int, wrap: Float)] = [:]
        DispatchQueue.concurrentPerform(iterations: zs.count) { i in
            let z = zs[i]
            if z.loopEnd == nil, z.start + z.length <= total, let q = SamplePack.ring(x + z.start, z.length) {
                lock.withLock { found[i] = q }
            }
        }
        rings = found
    }
    deinit {
        if r != l { r.deallocate() }
        l.deallocate()
    }

    static let folder: URL? = {
        let near = [
            Bundle.main.resourceURL?.appendingPathComponent("Packs"),
            // The tests and the command-line tool run in the project folder. Its full path has no business in the app.
            URL(fileURLWithPath: "Resources/Packs"),
        ]
        return near.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("grand.json").path) }
    }()
    static func has(_ id: String) -> Bool {
        folder.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(id + ".json").path) } ?? false
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var loaded: [String: SamplePack] = [:], recent: [String] = []
    /// Instruments hold their own recordings. This only keeps the last few around, so going back to one is instant.
    private static let keep = 4
    static func get(_ id: String) -> SamplePack? {
        lock.lock()
        defer { lock.unlock() }
        recent.removeAll { $0 == id }
        recent.append(id)
        if let p = loaded[id] { return p }
        guard let f = folder, let d = try? Data(contentsOf: f.appendingPathComponent(id + ".json")),
            let i = try? JSONDecoder().decode(PackIndex.self, from: d), let p = SamplePack(index: i, f.appendingPathComponent(id + ".m4a"))
        else { return nil }
        loaded[id] = p
        while recent.count > keep { loaded[recent.removeFirst()] = nil }
        return p
    }
}

extension SamplePack {
    /// Some recordings end because the player let go, not because the string stopped. Finds a short stretch before that which can go round, and how much quieter each round is, so a held note rings on and fades as it would have.
    static func ring(_ x: UnsafePointer<Int16>, _ n: Int) -> (from: Int, to: Int, wrap: Float)? {
        let hop = 480
        let m = n / hop
        guard m > 40 else { return nil }
        var env = [Float](repeating: 0, count: m)
        for k in 0..<m {
            var e: Float = 0
            for i in k * hop..<(k + 1) * hop {
                let v = Float(x[i])
                e += v * v
            }
            env[k] = max(1e-9, e / Float(hop))
        }
        let db = env.map { 10 * log10($0) }
        let top = db.max()!
        // Letting go shows as a fall of 9 dB within 80 ms that never comes back. Look for the last moment before it.
        guard let cut = (12..<m - 8).first(where: { k in db[k + 8] < db[k] - 9 && db[(k + 8)...].max()! < db[k] - 6 }), db[cut] > top - 34
        else { return nil }
        let to = max(0, cut - 4) * hop
        let W = 1200
        guard to > 14_400 else { return nil }
        var best = Float(-1)
        var at = 0
        for s in stride(from: max(W, to - 14_400), through: to - 4_800, by: 1) {
            var a: Float = 0
            var b: Float = 0
            var c: Float = 0
            for i in stride(from: -W, to: W, by: 12) {
                let p = Float(x[s + i])
                let q = Float(x[to + i])
                a += p * q
                b += p * p
                c += q * q
            }
            let v = a / (b * c + 1).squareRoot()
            if v > best {
                best = v
                at = s
            }
        }
        guard best > 0.9 else { return nil }
        // How fast it was fading by itself, over the half second before.
        let k = max(0, cut - 54)
        let slope = min(-5, max(-40, (db[cut - 4] - db[k]) / Float(max(1, cut - 4 - k)) * 100))
        return (at, to, pow(10, slope * Float(to - at) / Float(engineRate) / 20))
    }
}

/// Plays recorded instruments.
final class SampleInstrument: Instrument, @unchecked Sendable {
    static let specs: [ParamSpec] = [
        ParamSpec("bright", "Brightness", 0, 1, 1, .linear, "%", group: "Tone"),
        ParamSpec("body", "Warmth", -1, 1, 0, .linear, "%", group: "Tone"),
        ParamSpec("attack", "Attack", 0.0005, 2, 0.0005, .log, "s", group: "Playing"),
        ParamSpec("release", "Release", 0.02, 5, 0.25, .log, "s", group: "Playing"),
        ParamSpec("length", "Length", 0.05, 1, 1, .linear, "%", group: "Playing"),
        ParamSpec("velocity", "Dynamics", 0, 1, 0.75, .linear, "%", group: "Playing"),
        ParamSpec("vib", "Vibrato", 0, 1, 0, .linear, "%", group: "Playing"),
        ParamSpec("vibRate", "Vibrato rate", 3, 8, 5.4, .linear, "Hz", group: "Playing"),
        .flag("mono", "One note at a time", group: "Playing"), ParamSpec("level", "Level", -24, 18, 0, .linear, "dB", group: "Playing"),
        ParamSpec("vary", "Variation", 0, 1, 1, .linear, "%", group: "Playing"),
    ]
    struct Z {
        var note: Float, layer: Int32, turn: Int32, start: Int, length: Int, ls: Int, le: Int, l: UnsafeMutablePointer<Int16>,
            r: UnsafeMutablePointer<Int16>, wrap: Float = 1
    }
    struct Voice {
        var z = 0, pos = 0.0, note: Float = 60, vel: Float = 1, env: Float = 0, left: Float = 1, rel: Float = 1, releasing = false,
            lpL = SVF(), lpR = SVF(), lowL: Float = 0, lowR: Float = 0, lfo: Float = 0, age = 0
        // The note being left, fading under the new one, so slurred lines join.
        var old = -1, oldPos = 0.0, oldNote: Float = 60, fade: Float = 0
        /// The recordings weren't there yet when this note began. It joins in as soon as they are.
        var waiting = false
        /// No two strikes of a string are the same: a little in pitch and in strength.
        var drift: Float = 0, push: Float = 1
    }
    /// Strings that are plucked. Their repeats lie bare, so they get the most variety.
    static let plucked: Set<String> = ["electric", "nylon", "steel", "ukulele", "harp", "fingerbass", "pickbass"]
    private let varied: Bool
    /// The last two recordings each key was played with, and how often it was struck.
    private let last: UnsafeMutablePointer<(Int32, Int32, Int32)>
    private let packs = Mutex<[SamplePack]>([])
    private let table = Atomic<UnsafeRawPointer?>(nil)
    private var layers: Int32 = 1
    private let zones: UnsafeMutablePointer<Z>, vs: UnsafeMutablePointer<Voice>, ready = Atomic<Int>(0), sine = Wavetable.sine
    private var turn: Int32 = 0
    static let capacity = 1200
    init(_ ids: [String], wait: Bool) {
        zones = .allocate(capacity: Self.capacity)
        vs = .allocate(capacity: 48)
        vs.initialize(repeating: Voice(), count: 48)
        last = .allocate(capacity: 128)
        last.initialize(repeating: (-1, -1, 0), count: 128)
        varied = ids.allSatisfy(Self.plucked.contains)
        super.init(specs: Self.specs, voices: 48)
        let load = { [self] in
            var n = 0
            var most = 1
            for id in ids {
                guard let p = SamplePack.get(id) else { continue }
                packs.withLock { $0.append(p) }
                most = max(most, p.index.layers)
                for (i, z) in p.index.zones.enumerated() where n < Self.capacity && z.start + z.length <= p.count {
                    let q = p.rings[i]
                    (zones + n).initialize(
                        to: Z(
                            note: Float(z.note), layer: Int32(z.layer * 4 / max(1, p.index.layers)), turn: Int32(z.turn), start: z.start,
                            length: z.length, ls: q?.from ?? z.loopStart ?? 0, le: q?.to ?? z.loopEnd ?? 0, l: p.l, r: p.r,
                            wrap: q?.wrap ?? 1))
                    n += 1
                }
            }
            layers = Int32(most)
            ready.store(n, ordering: .releasing)
        }
        if wait { load() } else { DispatchQueue.global(qos: .userInitiated).async(execute: load) }
    }
    deinit {
        zones.deallocate()
        vs.deallocate()
        last.deallocate()
    }
    override var isMono: Bool { params[8] > 0.5 }

    /// The nearest recording in pitch, then in strength, and never the one this key had last.
    ///
    /// One counter for all keys used to take the turns. In a picked pattern where the ringing note is every second strike, it got the same recording each time.
    private func pick(_ note: Float, _ vel: Float) -> Int {
        let n = ready.load(ordering: .acquiring)
        guard n > 0 else { return -1 }
        var near: Float = 1e9
        for i in 0..<n { near = min(near, abs(zones[i].note - note)) }
        let want = Int32(min(3, vel * 4))
        guard varied, params[10] > 0.005 else { return plain(note, near, want, n) }
        // First how hard it's struck, then which recording of that. Otherwise repeats would go back and forth between a soft and a loud one.
        var layer: Int32 = 0
        var far: Int32 = 99
        for i in 0..<n where abs(zones[i].note - note) <= near + 0.6 {
            let q = abs(zones[i].layer - want)
            if q < far || (q == far && zones[i].layer < layer) {
                far = q
                layer = zones[i].layer
            }
        }
        let key = min(127, max(0, Int(note.rounded())))
        let was = last[key]
        // A guitar with two recordings of a note borrows a third from the string beside it.
        let wide: Float = layers == 1 ? 3 : 0.6
        var best = -1
        var score: Float = 1e9
        for i in 0..<n {
            let d = abs(zones[i].note - note)
            if d > near + wide || zones[i].layer != layer { continue }
            let s = d + (i == Int(was.0) ? 3.2 : i == Int(was.1) ? 3 : 0) + Float(zones[i].turn) * 0.01
            if s < score {
                score = s
                best = i
            }
        }
        last[key] = (Int32(best), was.0, was.2 &+ 1)
        return best
    }
    /// The way it was until 5.29, note for note: songs made before keep sounding as they did.
    private func plain(_ note: Float, _ near: Float, _ want: Int32, _ n: Int) -> Int {
        turn &+= 1
        var best = -1
        var score: Float = 1e9
        for i in 0..<n {
            let d = abs(zones[i].note - note)
            if d > near + 0.6 { continue }
            let s = d + Float(abs(zones[i].layer - want)) * 4 + (zones[i].turn % 2 == turn % 2 ? 0 : 0.7)
            if s < score {
                score = s
                best = i
            }
        }
        return best
    }
    /// The same song sounds the same every time it's played or exported, so chance is counted out, not rolled.
    private func alive(_ i: Int, _ pitch: Int) {
        let much = params[10]
        guard varied, much > 0.005 else { return }
        let k = last[min(127, max(0, pitch))].2
        var h = UInt32(truncatingIfNeeded: Int(k) &* 7919 &+ pitch &* 104_729)
        h = (h ^ (h >> 13)) &* 0x5bd1_e995
        h ^= h >> 15
        vs[i].drift = (Float(h & 0xff) / 255 - 0.5) * 0.07 * much
        vs[i].push = 1 + (Float((h >> 8) & 0xff) / 255 - 0.5) * 0.14 * much
    }
    override func start(_ i: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {
        let v = velocity > 0 ? velocity : vs[i].vel
        let z = pick(Float(pitch), v)
        guard z >= 0 else {
            vs[i] = Voice()
            vs[i].z = -1
            vs[i].note = tuned(pitch)
            vs[i].vel = v
            vs[i].waiting = true
            return
        }
        if tied, reuse, vs[i].z >= 0, vs[i].env > 0.05 {
            // Slurred: skip the new note's attack and cross over quickly.
            vs[i].old = vs[i].z
            vs[i].oldPos = vs[i].pos
            vs[i].oldNote = vs[i].note
            vs[i].fade = 1
            vs[i].z = z
            vs[i].pos = Double(min(zones[z].length / 4, 4800))
            vs[i].left = 1
            vs[i].note = tuned(pitch)
            vs[i].releasing = false
            vs[i].rel = 1
            return
        }
        vs[i] = Voice()
        vs[i].z = z
        vs[i].note = tuned(pitch)
        vs[i].vel = v
        alive(i, pitch)
    }
    override func release(_ i: Int) {
        vs[i].releasing = true
        vs[i].rel = exp(-6.9 / (params[3] * sr))
    }
    @inline(__always) private func read(_ z: Z, _ pos: Double) -> (Float, Float) {
        let j = Int(pos)
        let f = Float(pos - Double(j))
        let a = z.l + z.start + j
        let b = z.r + z.start + j
        @inline(__always) func c(_ p: UnsafeMutablePointer<Int16>) -> Float {
            let y0 = Float(p[j == 0 ? 0 : -1])
            let y1 = Float(p[0])
            let y2 = Float(p[1])
            let y3 = Float(p[2])
            let c1 = 0.5 * (y2 - y0)
            let c2 = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3
            let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
            return (((c3 * f + c2) * f + c1) * f + y1) * (1 / 32768)
        }
        let x = c(a)
        return (x, z.r == z.l ? x : c(b))
    }
    override func render(_ i: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        var v = vs[i]
        if v.z < 0 {
            // Loading takes a third of a second or less. A key still held then sounds from its start, a written note from where it would be by now, so it stays in time.
            guard v.waiting, !v.releasing, v.age < 480_000 else { return false }
            let z = pick(v.note, v.vel)
            guard z >= 0 else {
                vs[i].age += n
                return true
            }
            let late = st[i].held ? 0 : Double(v.age) * exp2(Double(v.note - zones[z].note) / 12)
            guard late < Double(zones[z].length - 4) else { return false }
            v.z = z
            v.pos = late
            v.age = 0
            v.waiting = false
        }
        let z = zones[v.z]
        let atk = pole(params[2] * 0.4)
        let dyn = params[5]
        let g = dbToGain(params[9]) * (1 - dyn + dyn * v.vel * (0.35 + 0.65 * v.vel)) * 0.9 * v.push
        let bright = params[0]
        let warm = params[1]
        v.lfo += Float(n) / sr * params[7]
        v.lfo -= v.lfo.rounded(.down)
        let wob = sinCycles(v.lfo, sine) * (params[6] * 0.35 + mod * 0.4) * min(1, Float(v.age) / 24000)
        let rate = exp2(Double(v.note - z.note + bend * 2 + wob + v.drift) / 12)
        // Plucked softly, a string is duller, not just quieter. Where it was recorded at one strength only, the filter has to do that.
        let soft = varied && layers == 1 ? max(0, 0.85 - v.vel) * dyn * params[10] : 0
        let open = 700 * exp2(bright * 5) * (0.6 + 0.4 * v.vel)
        let cut = soft > 0.01 ? min(open, 11000 * exp2(-soft * 5.5)) : open
        let filt = bright < 0.985 || soft > 0.01
        if filt {
            v.lpL.set(cut, 0.6)
            v.lpR.copyCoefs(v.lpL)
        }
        let end = Double(z.length - 3)
        let loops = z.le > z.ls && z.le > 0
        let len = params[4]
        let fall = len > 0.99 ? Float(1) : exp(-6.9 / (len * len * 4 * sr))
        let hi: Float = 1 - max(0, warm) * 0.6
        let lo: Float = 1 + warm * 0.7
        var alive = true
        for k in 0..<n {
            if loops {
                while v.pos >= Double(z.le) {
                    v.pos -= Double(z.le - z.ls)
                    v.left *= z.wrap
                }
            } else if v.pos >= end {
                alive = false
                break
            }
            if !v.releasing { v.env += (1 - v.env) * atk }
            var (x, y) = read(z, v.pos)
            v.pos += rate
            if v.fade > 0.001, v.old >= 0 {
                let o = zones[v.old]
                if o.le > 0 { while v.oldPos >= Double(o.le) { v.oldPos -= Double(o.le - o.ls) } }
                if v.oldPos < Double(o.length - 3) {
                    let q = read(o, v.oldPos)
                    v.oldPos += exp2(Double(v.oldNote - o.note) / 12)
                    x = x * (1 - v.fade) + q.0 * v.fade
                    y = y * (1 - v.fade) + q.1 * v.fade
                } else {
                    x *= 1 - v.fade
                    y *= 1 - v.fade
                }
                v.fade -= 1 / 1700
            }
            if filt {
                x = v.lpL.tick(x).lp
                y = v.lpR.tick(y).lp
            }
            if warm != 0 {
                v.lowL += (x - v.lowL) * 0.03
                v.lowR += (y - v.lowR) * 0.03
                x = v.lowL * lo + (x - v.lowL) * hi
                y = v.lowR * lo + (y - v.lowR) * hi
            }
            if v.releasing { v.env *= v.rel }
            v.left *= fall
            let e = g * v.env * v.left
            l[k] += x * e
            r[k] += y * e
        }
        v.age += n
        vs[i] = v
        return alive && !(v.releasing && v.env < 0.0002) && !(v.left < 0.0002 && v.age > 4800)
    }
}

/// Turns raw recordings into packs: trimmed, tuned, evened out and looped. A developer tool, run once.
public enum PackBuilder {
    struct Item { var note: Double, layer: Int, turn: Int, pad: Int?, x: [[Float]], ls: Int?, le: Int?, loud: Double }
    public static func build(
        manifest rows: [[String]], raw: URL, pack id: String, to out: URL, seconds: Double, sustain: Bool, layers want: Int, mono: Bool
    ) throws -> String {
        // Group microphones of the same hit, then mix them.
        var groups: [String: [[String]]] = [:]
        var order: [String] = []
        for r in rows {
            let k = r[0] + r[1] + "|" + r[2] + "|" + r[3] + (r[4] == "-" ? r[5] : "")
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(r)
        }
        let jobs = order.map { groups[$0]! }
        var res = [Item?](repeating: nil, count: jobs.count)
        res.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let o = b
            DispatchQueue.concurrentPerform(iterations: jobs.count) { i in o[i] = try? make(jobs[i], raw, seconds, sustain, mono) }
        }
        var items = res.compactMap { $0 }
        guard !items.isEmpty else { return "\(id): nothing readable" }
        // Names disagree about which octave is which; the recordings don't.
        let off = items.filter { $0.pad == nil && $0.loud > -60 }.map { it -> Double in
            let p = pitch(it.x[0])
            return p > 0 ? ((p - it.note) / 12).rounded() * 12 : .nan
        }.filter { !$0.isNaN }.sorted()
        let shift = off.isEmpty ? 0 : off[off.count / 2]
        for i in items.indices where items[i].pad == nil {
            items[i].note += shift
            let p = pitch(items[i].x[0])
            if p > 0 {
                let d = p - items[i].note - ((p - items[i].note) / 12).rounded() * 12
                if abs(d) < 0.7 { items[i].note += d } else if rows[0][1] == "?" { items[i].note = p }
            }
        }
        if rows.contains(where: { $0[2] == "L" }) {  // takes at unknown strengths: rank them by loudness
            for (_, g) in Dictionary(grouping: items.indices, by: { Int(items[$0].note.rounded()) }) {
                for (k, i) in g.sorted(by: { items[$0].loud < items[$1].loud }).enumerated() {
                    items[i].layer = min(want, k * want / max(1, g.count) + 1)
                    items[i].turn = k
                }
            }
            var seen = Set<String>()
            items = items.filter { seen.insert("\(Int($0.note.rounded()))|\($0.layer)").inserted }
        }
        let ls = Array(Set(items.map(\.layer))).sorted()
        for i in items.indices { items[i].layer = ls.firstIndex(of: items[i].layer)! }
        // Bring every note close to its neighbours' loudness. Differences that remain are the instrument's own.
        for (_, g) in Dictionary(grouping: items.indices, by: { "\(items[$0].layer)|\(items[$0].pad ?? 0)" }) {
            for i in g {
                let near = g.map { (abs(items[$0].note - items[i].note), items[$0].loud) }.sorted { $0.0 < $1.0 }.prefix(7).map(\.1)
                    .sorted()
                let fix = Float(pow(10, (near[near.count / 2] - items[i].loud) * 0.7 / 20))
                for c in items[i].x.indices { for k in items[i].x[c].indices { items[i].x[c][k] *= fix } }
            }
        }
        // Layers share one level, so strength is set by the player, not by which recording was picked.
        for (_, g) in Dictionary(grouping: items.indices, by: { "\(items[$0].layer)|\(items[$0].pad ?? 0)" }) {
            let pk = g.map { i in items[i].x.map { $0.reduce(0) { max($0, abs($1)) } }.max()! }.sorted()
            let q = 0.72 / max(0.001, pk[pk.count * 3 / 4])
            for i in g {
                for c in items[i].x.indices {
                    for k in items[i].x[c].indices { items[i].x[c][k] = max(-0.99, min(0.99, items[i].x[c][k] * q)) }
                }
            }
        }
        items.sort { ($0.pad ?? 0, $0.note, $0.layer, $0.turn) < ($1.pad ?? 0, $1.note, $1.layer, $1.turn) }
        let ch = mono ? 1 : items.map(\.x.count).max()!
        var all = [[Float]](repeating: [Float](repeating: 0, count: 9600), count: ch)
        var zs: [PackIndex.Zone] = []
        for c in 0..<ch { all[c][4800] = 0.999 }
        for it in items {
            let s = all[0].count
            for c in 0..<ch { all[c] += it.x[min(c, it.x.count - 1)] + [Float](repeating: 0, count: 480) }
            zs.append(
                .init(
                    note: it.note, layer: it.layer, turn: it.turn, start: s, length: it.x[0].count, loopStart: it.ls, loopEnd: it.le,
                    pad: it.pad))
        }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try AudioFiles.write(all, to: out.appendingPathComponent(id + ".m4a"), format: .m4a)
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        try e.encode(PackIndex(name: id, layers: ls.count, channels: ch, zones: zs)).write(to: out.appendingPathComponent(id + ".json"))
        let size = (try? FileManager.default.attributesOfItem(atPath: out.appendingPathComponent(id + ".m4a").path)[.size] as? Int) ?? 0
        let ns = items.map(\.note)
        return String(
            format: "%-14@ %3d recordings, %d layers, notes %.1f–%.1f, octave %+.0f, %5.1f s, %.1f MB, %d looped", id as NSString,
            items.count, ls.count, ns.min()!, ns.max()!, shift, Double(all[0].count) / engineRate, Double(size) / 1e6,
            items.filter { $0.ls != nil }.count)
    }
    static func pitch(_ x: [Float]) -> Double {
        let m = VoiceAnalysis.track(Array(x.dropFirst(2400).prefix(72000))).midi.filter { $0 > 0 }.sorted()
        return m.count > 25 && m[m.count * 3 / 4] - m[m.count / 4] < 0.8 ? Double(m[m.count / 2]) : 0
    }
    static func midi(_ s: String) -> Double {
        if let n = Int(s) { return Double(n) }
        let c = Array(s)
        guard let b = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11][c[0].lowercased()], let o = Int(String(c.last!)) else {
            return 60
        }
        return Double((o + 1) * 12 + b + (s.contains("#") ? 1 : c.count > 2 && c[1] == "b" ? -1 : 0))
    }
    static func make(_ rows: [[String]], _ raw: URL, _ seconds: Double, _ sustain: Bool, _ mono: Bool) throws -> Item {
        var mix: [[Float]] = []
        for r in rows {
            let a = try AudioFiles.read(raw.appendingPathComponent(r[5])).channels
            let g: Float = ["room": 0.55, "oh": 0.9, "mid": 0.7, "kickmic": 1, "snaremic": 1][r[4]] ?? 1
            let st = a.count > 1 ? a : [a[0], a[0]]
            if mix.isEmpty {
                mix = st.map { $0.map { $0 * g } }
            } else {
                for c in 0..<2 {
                    let n = min(mix[c].count, st[c].count)
                    for i in 0..<n { mix[c][i] += st[c][i] * g }
                }
            }
        }
        if mono { mix = [zip(mix[0], mix.last!).map { ($0 + $1) * 0.5 }] }
        let peak = mix.map { $0.reduce(0) { max($0, abs($1)) } }.max()!
        let th = peak * 0.012
        // Begin just before the sound does.
        var a = mix[0].count
        for c in mix { if let i = c.firstIndex(where: { abs($0) > th }), i < a { a = i } }
        a = max(0, a - (sustain ? 240 : 48))
        var n = min(mix[0].count - a, Int(seconds * engineRate))
        mix = mix.map { Array($0[a..<a + n]) }
        while n > 9600, mix.allSatisfy({ c in c[(n - 2400)..<n].allSatisfy { abs($0) < peak * 0.0012 } }) { n -= 2400 }
        mix = mix.map { Array($0.prefix(n)) }
        var ls: Int?
        var le: Int?
        if sustain, n > 48000 {
            (ls, le) = loop(&mix)
            if let e = le {
                n = e + 64
                mix = mix.map { Array($0.prefix(n)) }
            }
        }
        let f0 = 24
        for c in mix.indices { for i in 0..<min(f0, n) { mix[c][i] *= Float(i) / Float(f0) } }
        if ls == nil {
            let f = min(n, max(2400, n / 5))
            for c in mix.indices { for i in 0..<f { mix[c][n - 1 - i] *= pow(Float(i) / Float(f), 1.3) } }
        }
        let w = Array(mix[0].prefix(sustain ? 72000 : 24000))
        let rms = sqrt(w.reduce(0) { $0 + $1 * $1 } / Float(max(1, w.count)))
        let r = rows[0]
        let pads = [
            "kit_kick_snon": 36, "kit_snare_center": 38, "kit_snare_rimshot": 40, "kit_snare_crossstick": 37, "kit_hh_closed": 42,
            "kit_hh_open": 46, "kit_hh_pedal": 44, "kit_ltom_center": 41, "kit_htom_center": 48, "kit_crash_crash": 49, "kit_ride_ride": 51,
            "kit_ride_bell": 53,
        ]
        return Item(
            note: r[1] == "?" ? max(0, pitch(mix[0])) : r[1] == "-" ? 60 : midi(r[1]), layer: Int(r[2]) ?? 1, turn: Int(r[3]) ?? 1,
            pad: pads[r[0]], x: mix, ls: ls, le: le, loud: Double(20 * log10(max(rms, 1e-6))))
    }
    /// Finds two moments that sound alike and blends the end into the beginning, so a held note can last.
    static func loop(_ x: inout [[Float]]) -> (Int?, Int?) {
        let n = x[0].count
        let win = 2048
        let xf = 9600
        var e = Int(Double(n) * 0.82)
        let tail = x[0][max(0, e - 9600)..<e].map(abs).max() ?? 0
        let mid = x[0][n / 3..<n / 2].map(abs).max() ?? 0
        if tail < mid * 0.35 { e = Int(Double(n) * 0.6) }
        let from = max(xf + win, n * 3 / 10)
        let to = e - 24000
        guard to > from else { return (nil, nil) }
        var best = -1
        var score: Float = -1
        let ref = Array(x[0][(e - win)..<e])
        let er = ref.reduce(0) { $0 + $1 * $1 }
        for s in stride(from: from, to: to, by: 7) {
            var c: Float = 0
            var q: Float = 0
            for k in stride(from: 0, to: win, by: 4) {
                let v = x[0][s - win + k]
                c += v * ref[k]
                q += v * v
            }
            let m = c * 4 / max(1e-9, sqrt(q * 4 * er))
            if m > score {
                score = m
                best = s
            }
        }
        guard best > xf, score > 0.35 else { return (nil, nil) }
        for c in x.indices {
            let src = x[c]
            for i in 0..<xf {
                let t = Float(i) / Float(xf)
                let a = cos(t * .pi / 2)
                let b = sin(t * .pi / 2)
                let corr = score > 0.85 ? (1 - t, t) : (a, b)
                x[c][e - xf + i] = src[e - xf + i] * corr.0 + src[best - xf + i] * corr.1
            }
        }
        return (best, e)
    }
}
