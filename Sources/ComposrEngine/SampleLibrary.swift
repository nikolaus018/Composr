import ComposrCore
import Foundation

/// What a sound file says about itself: how many beats it holds, its key, and what plays. Reads only the file's header, so thousands are quick.
public struct SampleTags: Sendable, Hashable {
    public var seconds = 0.0
    /// Set for loops. A single hit has none.
    public var beats: Double?
    public var tonic: Int?, minor: Bool?
    public var genre = "", family = "", instrument = "", moods: [String] = []
    public var isLoop: Bool { beats != nil && seconds > 0.4 }
    public var bpm: Double? { beats.flatMap { seconds > 0.1 ? $0 * 60 / seconds : nil } }
    public var key: Key? { tonic.map { Key($0, minor == true ? .minor : .major) } }
    /// "8 beats, 94 bpm, A minor"
    public var line: String {
        ([
            beats.map { "\(Int($0.rounded())) beats" }, bpm.map { "\(Int($0.rounded())) bpm" },
            tonic.map { Pitch.className($0) + (minor.map { $0 ? " minor" : " major" } ?? "") },
        ] as [String?]).compactMap { $0 }.joined(separator: ", ")
    }

    public static func read(_ u: URL) -> SampleTags {
        var t = SampleTags()
        if let f = try? FileHandle(forReadingFrom: u) {
            defer { try? f.close() }
            Header(f).read(into: &t)
        }
        t.fill(from: u.deletingPathExtension().lastPathComponent)
        return t
    }
    /// Files from elsewhere often carry tempo and key in their names, like "sad_guitar_140bpm_Fmin".
    mutating func fill(from name: String) {
        let words = name.split { " _-()[]".contains($0) }.map(String.init)
        if beats == nil, seconds > 1.2 {
            for (i, w) in words.enumerated() {
                let l = w.lowercased()
                guard let n = Double(l.hasSuffix("bpm") ? String(l.dropLast(3)) : l), (50...220).contains(n),
                    l.hasSuffix("bpm") || words.indices.contains(i + 1) && words[i + 1].lowercased() == "bpm"
                else { continue }
                // Only a length that comes out in whole bars is a loop.
                let b = seconds * n / 60
                let r = (b / 4).rounded() * 4
                if r >= 4, abs(b - r) < 0.12 { beats = r }
                break
            }
        }
        if tonic == nil {
            for w in words {
                let c = Array(w)
                guard let f = c.first, "ABCDEFG".contains(f), let base = Pitch.parseClass(c) else { continue }
                let rest = String(c[base.used...]).lowercased()
                if ["m", "min", "minor"].contains(rest) {
                    tonic = base.pc
                    minor = true
                    break
                }
                if ["maj", "major"].contains(rest) {
                    tonic = base.pc
                    minor = false
                    break
                }
            }
        }
    }

    private struct Header {
        let f: FileHandle
        init(_ f: FileHandle) { self.f = f }
        func bytes(_ at: UInt64, _ n: Int) -> [UInt8] {
            guard (try? f.seek(toOffset: at)) != nil, let d = try? f.read(upToCount: n) else { return [] }
            return [UInt8](d)
        }
        static func int(_ b: ArraySlice<UInt8>, little: Bool = false) -> Int {
            (little ? Array(b.reversed()) : Array(b)).reduce(0) { ($0 << 8) | Int($1) }
        }
        func read(into t: inout SampleTags) {
            let h = bytes(0, 12)
            guard h.count == 12 else { return }
            let id = String(decoding: h[0..<4], as: UTF8.self)
            let form = String(decoding: h[8..<12], as: UTF8.self)
            if id == "caff" {
                caf(&t)
            } else if id == "FORM" {
                iff(&t, little: false)
            } else if id == "RIFF", form == "WAVE" {
                iff(&t, little: true)
            }
        }
        func caf(_ t: inout SampleTags) {
            var at: UInt64 = 8
            var rate = 44100.0
            var packet = 0
            var per = 0
            var frames = 0.0
            for _ in 0..<200 {
                let h = bytes(at, 12)
                guard h.count == 12 else { break }
                let id = String(decoding: h[0..<4], as: UTF8.self)
                let n = Int(bitPattern: UInt(truncatingIfNeeded: Header.int(h[4..<12])))
                let body = at + 12
                switch id {
                case "desc":
                    let b = bytes(body, 32)
                    if b.count == 32 {
                        rate = Double(bitPattern: b[0..<8].reduce(0) { ($0 << 8) | UInt64($1) })
                        packet = Header.int(b[16..<20])
                        per = Header.int(b[20..<24])
                    }
                case "pakt":
                    let b = bytes(body, 24)
                    if b.count == 24 { frames = Double(Header.int(b[8..<16])) }
                // A damaged file can claim any size, and whole numbers would overflow.
                case "data": if frames == 0, packet > 0, n > 4 { frames = Double((n - 4) / packet) * Double(max(1, per)) }
                case "uuid":
                    let b = bytes(body, min(max(0, n), 4000))
                    guard b.count > 24, Array(b[0..<4]) == [0x29, 0x81, 0x92, 0x73] else { break }
                    let w = b[20...].split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
                    var d: [String: String] = [:]
                    for i in stride(from: 0, to: w.count - 1, by: 2) { d[w[i]] = w[i + 1] }
                    if let v = d["beat count"].flatMap(Double.init), v > 0 { t.beats = v }
                    if let k = d["key signature"], let p = Pitch.parseClass(Array(k)) { t.tonic = p.pc }
                    switch d["key type"] {
                    case "minor": t.minor = true
                    case "major": t.minor = false
                    case "neither": t.tonic = nil
                    default: break
                    }
                    t.genre = (d["genre"] ?? "").replacingOccurrences(of: "_", with: " ")
                    t.family = d["category"] ?? ""
                    t.instrument = d["subcategory"] ?? ""
                    t.moods = (d["descriptors"] ?? "").split(separator: ",").map(String.init)
                default: break
                }
                if n < 0 { break }
                at = body + UInt64(n)
            }
            if rate > 0, frames > 0, frames / rate < 1e6 { t.seconds = frames / rate }
        }
        /// AIFF and WAV share a shape and differ in byte order.
        func iff(_ t: inout SampleTags, little: Bool) {
            var at: UInt64 = 12
            var rate = 44100.0
            var frame = 0
            for _ in 0..<200 {
                let h = bytes(at, 8)
                guard h.count == 8 else { break }
                let id = String(decoding: h[0..<4], as: UTF8.self)
                let n = Header.int(h[4..<8], little: little)
                let body = at + 8
                switch id {
                case "COMM":
                    let b = bytes(body, 18)
                    if b.count == 18 {
                        let e = Header.int(b[8..<10]) & 0x7fff
                        let m = b[10..<18].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                        rate = Double(m) * pow(2, Double(e - 16383 - 63))
                        if rate > 1000 { t.seconds = Double(Header.int(b[2..<6])) / rate }
                    }
                case "basc":
                    let b = bytes(body, 20)
                    if b.count == 20 {
                        let beats = Header.int(b[4..<8])
                        let k = Header.int(b[8..<10])
                        let s = Header.int(b[10..<12])
                        if beats > 0, Header.int(b[16..<18]) != 2 { t.beats = Double(beats) }
                        if k > 0, s != 3 {
                            t.tonic = mod(k, 12)
                            t.minor = s == 1 ? true : s == 2 ? false : nil
                        }
                    }
                case "cate":
                    let w = bytes(body, min(n, 600)).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }.filter {
                        $0.count > 2 && $0.allSatisfy { $0.isASCII && !$0.isNewline }
                    }
                    if w.count > 1 {
                        t.family = w[0]
                        t.instrument = w[1]
                        t.genre = w.count > 2 ? w[2] : ""
                    }
                case "fmt ":
                    let b = bytes(body, 16)
                    if b.count == 16 {
                        rate = Double(Header.int(b[4..<8], little: true))
                        frame = Header.int(b[12..<14], little: true)
                    }
                case "data": if frame > 0, rate > 1000 { t.seconds = Double(n / frame) / rate }
                case "acid":
                    let b = bytes(body, 24)
                    if b.count == 24 {
                        let flags = b[0]
                        let beats = Header.int(b[12..<16], little: true)
                        if flags & 1 == 0, beats > 0 { t.beats = Double(beats) }
                        if flags & 2 != 0 { t.tonic = mod(Header.int(b[4..<6], little: true), 12) }
                    }
                default: break
                }
                at = body + UInt64(n + (n & 1))
            }
        }
    }
}

/// A folder of drum hits, read as a kit.
public struct SampleKit: Sendable {
    public var name: String, pads: [Int: URL], spare: [URL]
    /// Long low hits meant to be played as a bass.
    public var subs: [URL]
    /// Which drum a file is, from its name.
    public static func pad(_ file: String) -> Int? {
        let n = " " + file.lowercased().map { "_-.".contains($0) ? " " : String($0) }.joined() + " "
        func has(_ w: String...) -> Bool { w.contains { n.contains($0) } }
        if has("hi hat", "hihat", " hat", "hh ") { return has("reverse") ? nil : has("open") ? 46 : has("pedal") ? 44 : 42 }
        if has(" tom") || has("tom ") { return has("low", "sub", "floor") ? 41 : has("high", "hi ") ? 48 : 45 }
        if has("reverse") { return 57 }
        if has("noise", "loop", "guitar", "piano", "synth", "vox") { return nil }
        if has("kick", " bd ", "bass drum") { return isSub(file) ? nil : 36 }
        if has("snare", " sd ") { return 38 }
        if has("clap") { return 39 }
        if has("rim", "side stick", "sidestick") { return 37 }
        if has("snap") { return 39 }
        if has("ride") { return 51 }
        if has("crash", "cymbal") { return 49 }
        if has("tambourine", "tamborine") { return 54 }
        if has("shaker", "cabasa", "maraca") { return 70 }
        if has("cowbell", "agogo") { return 56 }
        if has("clave", "block", "click", "triangle") { return 75 }
        if has("riser", "sweep") { return 52 }
        if has("impact", "boom") { return 55 }
        if has("conga", "bongo", "djembe", "timbal", "perc", "stomp") { return has("low", " 2 ") ? 64 : 63 }
        return nil
    }
    static func isSub(_ f: String) -> Bool {
        let n = f.lowercased()
        return (n.contains("sub") || n.contains("808") && !n.contains("tr-808")) && !n.contains("tom") && !n.contains("hat")
            && !n.contains("snare") && !n.contains("clap")
    }
    public static let types: Set<String> = ["wav", "aif", "aiff", "mp3", "m4a", "flac", "caf"]
    public init?(_ folder: URL) {
        let all =
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { SampleKit.types.contains($0.pathExtension.lowercased()) }.sorted {
                $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased()
            }
        self.init(name: folder.lastPathComponent, files: all)
    }
    init?(name: String, files: [URL]) {
        self.name = name
        pads = [:]
        spare = []
        subs = []
        guard (3...400).contains(files.count) else { return nil }
        for f in files {
            // Kits often repeat their own name in every file, which mustn't pass for a drum.
            let n = f.deletingPathExtension().lastPathComponent.replacingOccurrences(of: name, with: "", options: .caseInsensitive)
            if SampleKit.isSub(n) {
                subs.append(f)
                continue
            }
            guard let p = SampleKit.pad(n) else { continue }
            if pads[p] == nil {
                pads[p] = f
            } else if p == 38, pads[40] == nil {
                pads[40] = f
            } else if p == 63, pads[64] == nil {
                pads[64] = f
            } else {
                spare.append(f)
            }
        }
        guard pads[36] != nil, pads[38] != nil || pads[39] != nil, pads.count >= 3 else { return nil }
    }
    /// Every file is as loud as it can be, so each drum gets its usual place in a kit, in decibels.
    public static func level(_ pad: Int) -> Double {
        [
            36: 0, 38: -2, 40: -3, 39: -4, 42: -11, 46: -11, 44: -12, 37: -7, 41: -3, 45: -3, 48: -3, 49: -10, 51: -13, 54: -12, 70: -13,
            56: -11, 63: -7, 64: -6, 75: -11, 52: -10, 55: -5, 57: -8,
        ][pad] ?? -8
    }
}

/// Everything in the sample folders, with what each file is, for searching.
public final class SampleIndex: @unchecked Sendable {
    public enum Kind: String, Sendable, CaseIterable { case kit, loop, hit }
    public struct Entry: Sendable {
        public var url: URL, name: String, kind: Kind, tags: SampleTags
        var words: String
    }
    public static let shared = SampleIndex()
    private let lock = NSLock()
    private var known: [String: (at: Date, list: [Entry])] = [:]

    /// Sounds other apps have already put on this Mac, like Logic Pro and GarageBand. Read where they are, never copied anywhere but into songs that use them.
    public static let onThisMac: [(name: String, path: String)] = {
        let h = NSHomeDirectory()
        let lib = h + "/Music/Logic Pro Library.bundle"
        return [
            ("Drum Kits", lib + "/Samples/Drums & Percussion/Electronic Drums"), ("Loops", lib + "/Apple Loops"),
            ("Loops", "/Library/Audio/Apple Loops/Apple"), ("Drum Samples", "/Library/Application Support/Logic/Ultrabeat Samples"),
        ].reduce(into: []) { o, x in
            var d: ObjCBool = false
            if FileManager.default.fileExists(atPath: x.1, isDirectory: &d), d.boolValue, !o.contains(where: { $0.0 == x.0 }) {
                o.append(x)
            }
        }
    }()

    /// Takes a moment the first time a folder is read. Call it off the main thread.
    public func entries(_ roots: [String]) -> [Entry] {
        var seen = Set<String>()
        return roots.flatMap(list).filter { $0.kind == .kit || seen.insert($0.url.lastPathComponent).inserted }
    }
    private func list(_ root: String) -> [Entry] {
        if let k = lock.withLock({ known[root] }), Date().timeIntervalSince(k.at) < 300 { return k.list }
        var files: [URL] = []
        if let e = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        {
            for case let u as URL in e where SampleKit.types.contains(u.pathExtension.lowercased()) {
                files.append(u)
                if files.count >= 60_000 { break }
            }
        }
        let base = root.count
        let n = files.count
        var out = [Entry?](repeating: nil, count: n)
        out.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let o = b
            let f = files
            DispatchQueue.concurrentPerform(iterations: (n + 63) / 64) { c in
                for i in c * 64..<min(n, c * 64 + 64) {
                    let u = f[i]
                    let t = SampleTags.read(u)
                    o[i] = Entry(
                        url: u, name: u.deletingPathExtension().lastPathComponent, kind: t.isLoop ? .loop : .hit, tags: t,
                        words: (String(u.path.dropFirst(base))
                            + " \(t.genre) \(t.family) \(t.instrument) \(t.moods.joined(separator: " ")) \(t.minor.map { $0 ? "minor" : "major" } ?? "")")
                            .lowercased())
                }
            }
        }
        var l = out.compactMap { $0 }
        for (d, fs) in Dictionary(grouping: files, by: { $0.deletingLastPathComponent() }) {
            if let k = SampleKit(
                name: d.lastPathComponent, files: fs.sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() })
            {
                l.append(Entry(url: d, name: k.name, kind: .kit, tags: SampleTags(), words: String(d.path.dropFirst(base)).lowercased()))
            }
        }
        l.sort { $0.name.lowercased() < $1.name.lowercased() }
        lock.withLock { known[root] = (Date(), l) }
        return l
    }
    /// How people name a mood, and what files are tagged with.
    static let moods: [String: [String]] = [
        "sad": ["dark", "relaxed", "minor"], "emo": ["dark", "relaxed", "minor"], "melancholic": ["dark", "relaxed", "minor"],
        "moody": ["dark", "minor"], "eerie": ["dark", "dissonant"], "evil": ["dark", "dissonant"], "happy": ["cheerful", "major"],
        "bright": ["cheerful", "clean"], "chill": ["relaxed"], "calm": ["relaxed"], "soft": ["relaxed", "clean"],
        "hard": ["intense", "distorted"], "aggressive": ["intense", "distorted"], "rock": ["rock", "distorted"], "drums": ["drum", "beat"],
        "strings": ["string", "violin", "cello"], "808": ["808", "synthetic bass"], "rap": ["hip hop"], "rnb": ["rnb", "r&b", "soul"],
    ]
    /// Every word has to match, by itself or by what it means. If nothing has them all, whatever has the most comes back instead of nothing. With a tempo and key, loops that need the least bending come first.
    public func search(_ q: String, kind: Kind? = nil, tempo: Double? = nil, key: Key? = nil, _ roots: [String]) -> [Entry] {
        let words = q.lowercased().split(whereSeparator: { " ,".contains($0) }).map(String.init).filter {
            !["loop", "loops", "sample", "samples", "kit", "type", "a", "the"].contains($0)
        }
        func score(_ e: Entry) -> Int {
            words.reduce(0) { n, w in
                n
                    + (e.words.contains(w) || e.name.lowercased().contains(w)
                        || SampleIndex.moods[w]?.contains { e.words.contains($0) } == true ? 1 : 0)
            }
        }
        let all = entries(roots).filter { kind == nil || $0.kind == kind }.map { ($0, score($0)) }
        let most = all.map(\.1).max() ?? 0
        guard words.isEmpty || most > 0 else { return [] }
        let hit = all.filter { $0.1 == most }.map(\.0)
        guard tempo != nil || key != nil else { return hit }
        func cost(_ e: Entry) -> Double {
            guard e.kind == .loop else { return 0 }
            let f = LoopFit(e.tags, tempo: tempo ?? e.tags.bpm ?? 120, key: key)
            return abs(log2(f.speed)) * 12 + Double(abs(f.semitones)) * 0.7 + (f.clashes ? 6 : 0)
        }
        return hit.map { ($0, cost($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }
}

/// How a loop joins a song: its length there, how much faster it plays, and how far it moves in pitch.
public struct LoopFit: Sendable {
    public var beats: Double, tempo: Double, semitones: Int, speed: Double
    /// A major loop in a minor song, or the other way round, that no transposing puts right.
    public var clashes = false
    public init(_ t: SampleTags, tempo song: Double, key: Key?) {
        let own = t.bpm ?? song
        let b = t.beats ?? t.seconds * song / 60
        // A loop at 70 belongs in a song at 140: it lasts twice as many beats instead of racing.
        let f = [0.5, 1, 2].min { abs(log2(song / (own * $0))) < abs(log2(song / (own * $1))) }!
        tempo = own * f
        beats = b * f
        speed = song / tempo
        semitones = 0
        if let key, let root = t.tonic, t.family != "Drums", t.family != "Percussion" {
            // The same notes, whether they're called A minor or C major.
            let home = { (r: Int, m: Bool) in mod(m ? r + 3 : r, 12) }
            let from = home(root, t.minor ?? key.scale.isMinorish)
            let to = home(key.tonic, key.scale.isMinorish)
            var d = mod(to - from, 12)
            if d > 6 { d -= 12 }
            semitones = d
        }
    }
}

extension VoiceAnalysis {
    /// The chord in every bar of a recording, or nil for bars where none stands out. Major, minor and power chords: that's what a bass needs to know.
    public static func chords(_ chans: [[Float]], barSeconds: Double, bars: Int, key: Key? = nil) -> [Chord?] {
        guard let first = chans.first, barSeconds > 0.3, bars > 0 else { return [] }
        let dec = 8
        let fs = engineRate / Double(dec)
        var lp = Biquad()
        var lp2 = Biquad()
        lp.set(.low, 2200, 0.6)
        lp2.set(.low, 2200, 0.8)
        var y: [Float] = []
        y.reserveCapacity(first.count / dec + 1)
        let other = chans.last!
        for i in first.indices {
            let q = lp2.tick(lp.tick((first[i] + other[i]) * 0.5))
            if i % dec == 0 { y.append(q) }
        }
        let W = 2048
        let win = (0..<W).map { Float(0.5 - 0.5 * cos(2 * .pi * (Double($0) + 0.5) / Double(W))) }
        let notes = Array(31...88)
        let src = y
        var out = [[Double]](repeating: [], count: bars)
        out.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let o = b
            DispatchQueue.concurrentPerform(iterations: bars) { k in
                let lo = Int(Double(k) * barSeconds * fs)
                let hi = min(src.count, Int(Double(k + 1) * barSeconds * fs))
                var e = [Double](repeating: 0, count: 89)
                var at = lo
                while at + W <= hi || at == lo && at + W <= src.count {
                    for n in notes {
                        let c = 2 * cos(2 * .pi * 440 * pow(2, Double(n - 69) / 12) / fs)
                        var s1 = 0.0
                        var s2 = 0.0
                        for i in 0..<W {
                            let s = Double(src[at + i] * win[i]) + c * s1 - s2
                            s2 = s1
                            s1 = s
                        }
                        e[n] += max(0, s1 * s1 + s2 * s2 - c * s1 * s2).squareRoot()
                    }
                    at += W
                }
                // What a string rings along with, an octave and a twelfth up, isn't a note that was played.
                var clean = e
                for n in notes {
                    for (up, share) in [(12, 0.5), (19, 0.35), (24, 0.3), (28, 0.25)] where n + up <= 88 {
                        clean[n + up] = max(0, clean[n + up] - e[n] * share)
                    }
                }
                o[k] = clean
            }
        }
        return out.map { e in
            guard let top = e.max(), top > 1e-3 else { return nil }
            var w = [Double](repeating: 0, count: 12)
            for n in notes { w[n % 12] += e[n] > top * 0.08 ? e[n] : 0 }
            let sum = w.reduce(0, +)
            guard sum > 0, let low = notes.first(where: { e[$0] > top * 0.3 }) else { return nil }
            var all: [(Chord, Double)] = []
            for r in 0..<12 {
                for q in ["", "m", "5"] {
                    let c = Chord(root: r, suffix: q)
                    let p = c.pitchClasses
                    all.append(
                        (
                            c,
                            p.reduce(0) { $0 + min(w[$1], sum * 0.45) } / sum + (low % 12 == r ? 0.12 : 0)
                                - (p.count == 2 ? 0.06 : w[p[1]] < sum * 0.04 ? 0.15 : 0)
                                + (key.map { k in p.allSatisfy(k.contains) } == true ? 0.05 : 0)
                        ))
                }
            }
            all.sort { $0.1 > $1.1 }  // Whether it's G minor or a bare G and D doesn't matter to the bass. Which root it is does.
            let next = all.first { $0.0.root != all[0].0.root }?.1 ?? 0
            return all[0].1 > 0.55 && all[0].1 - next > 0.03 ? all[0].0 : nil
        }
    }
    /// The note a single hit sounds at, down to the lowest 808s, or nil when it has none.
    public static func root(_ x: [Float]) -> Double? {
        guard let peak = x.map(abs).max(), peak > 0.001 else { return nil }
        let first = x.firstIndex { abs($0) > peak * 0.05 } ?? 0
        // The start of a kick or 808 slides down. The note is what it settles on.
        let dec = 8
        let fs = engineRate / Double(dec)
        var lp = Biquad()
        var lp2 = Biquad()
        lp.set(.low, 1400, 0.6)
        lp2.set(.low, 1400, 0.8)
        var y: [Float] = []
        for i in first..<min(x.count, first + Int(1.1 * engineRate)) {
            let q = lp2.tick(lp.tick(x[i]))
            if (i - first) % dec == 0 { y.append(q) }
        }
        let W = Int(fs * 0.12)
        let tmax = Int(fs / 24)
        let tmin = Int(fs / 1200)
        var votes: [Double] = []
        var at = Int(fs * 0.09)
        while at + W + tmax + 2 < y.count {
            var e: Float = 0
            for i in at..<at + W { e += y[i] * y[i] }
            if (e / Float(W)).squareRoot() < peak * 0.012 { break }
            var d = [Float](repeating: 1, count: tmax + 2)
            var run: Float = 0
            for t in 1...tmax {
                var s: Float = 0
                for i in at..<at + W {
                    let v = y[i] - y[i + t]
                    s += v * v
                }
                run += s
                d[t] = run > 0 ? s * Float(t) / run : 1
            }
            var t = tmin
            var best = -1
            while t < tmax {
                if d[t] < 0.15 {
                    while t + 1 < tmax, d[t + 1] < d[t] { t += 1 }
                    best = t
                    break
                }
                t += 1
            }
            if best > 1 {
                let a = d[best - 1]
                let b = d[best]
                let c = d[best + 1]
                let den = a - 2 * b + c
                let tau = Double(best) + (abs(den) > 1e-9 ? Double(0.5 * (a - c) / den) : 0)
                votes.append(69 + 12 * log2(fs / tau / 440))
            }
            at += Int(fs * 0.03)
        }
        guard votes.count >= 2 else { return nil }
        let m = votes.sorted()[votes.count / 2]
        return votes.filter { abs($0 - m) < 0.6 }.count * 2 >= votes.count ? m : nil
    }
}
