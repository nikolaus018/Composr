import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import Foundation

// Developer tool: renders songs and measures every sound without opening the app.
let args = CommandLine.arguments.dropFirst()
func db(_ x: Float) -> String { String(format: "%6.1f", 20 * log10(max(x, 1e-6))) }

func soloSong(_ p: Preset, _ pitch: Int, beats: Double = 2, velocity: Double = 0.8, dry: Bool = false) -> Song {
    var s = Song(name: "check", tempo: 60, key: Key(0, .major))
    let r = Rhythm(name: "one", length: 4, hits: [Hit(0, velocity: velocity, length: beats)])
    s.rhythms = [r]
    let t = Track(id: "t", name: "t", kind: p.isDrums ? .drums : .instrument, sound: Sound(preset: p.name), effects: dry ? [] : p.effects)
    s.tracks = [t, Track(id: Song.masterID, name: "Master", kind: .master)]
    var sec = Section(name: "a", bars: 1)
    sec.parts["t"] = Part(lanes: [Lane(steps: [NoteStep([pitch])], rhythm: r.id, articulation: Articulation(.played), follow: .off)])
    s.sections = [sec]
    s.arrangement = [SectionUse(section: sec.id)]
    return s
}

switch args.first {
case "sounds":
    // name, peak, loudness, tuning error in cents, level left 3 s after release
    let list = Library.presets.filter { p in args.count < 2 || p.category == args.dropFirst().first! }
    var lines = [String](repeating: "", count: list.count)
    lines.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let p = list[i]
            let t0 = Date()
            let x = Exporter.render(soloSong(p, p.isDrums ? 36 : p.center), store: AudioStore(), tail: 6)
            let ms = Date().timeIntervalSince(t0) * 1000
            let peak = max(x[0].map(abs).max()!, x[1].map(abs).max()!)
            let loud = Exporter.measure(x)
            var cents = "    -"
            if !p.isDrums {
                let y = Exporter.render(soloSong(p, p.center, dry: true), store: AudioStore(), tail: 1)
                let f = VoiceAnalysis.track(y[0]).midi.dropFirst(60).prefix(200).filter { $0 > 0 }.sorted()
                if f.count > 40 {
                    var d = (f[f.count / 2] - Float(p.center)) * 100
                    d -= (d / 1200).rounded() * 1200
                    cents = String(format: "%5.0f", d)
                }
            }
            let late = x[0].count > 288000 ? x[0][288000...].prefix(4800).map(abs).max()! : 0
            o[i] =
                p.category.padding(toLength: 10, withPad: " ", startingAt: 0) + p.name.padding(toLength: 22, withPad: " ", startingAt: 0)
                + db(peak) + String(format: "%7.1f LUFS", loud.integrated) + cents + " ct  tail" + db(late)
                + String(format: "  %4.0f ms", ms)
        }
    }
    lines.forEach { print($0) }
case "starters":
    let dir = URL(fileURLWithPath: args.dropFirst().first ?? "renders")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let list = Starter.all.filter { $0.name != "Empty" }
    var lines = [String](repeating: "", count: list.count)
    lines.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let t0 = Date()
            let s = Library.song(list[i])
            let x = Exporter.render(s, store: AudioStore())
            let el = Date().timeIntervalSince(t0)
            let secs = Double(x[0].count) / engineRate
            let m = Exporter.measure(x)
            try? AudioFiles.write(x, to: dir.appendingPathComponent(s.name + ".wav"), format: .wav24)
            o[i] =
                s.name.padding(toLength: 16, withPad: " ", startingAt: 0)
                + String(format: "%6.1f s  %6.1f LUFS  peak %5.1f dB  %5.1f× real time", secs, m.integrated, m.peak, secs / el)
        }
    }
    lines.forEach { print($0) }
case "mix":
    // How loud each part sits in the chorus of every starter, and the balance of lows, mids and highs.
    let list = Starter.all.filter { $0.name != "Empty" }
    var lines = [String](repeating: "", count: list.count)
    lines.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let s = Library.song(list[i])
            let sc = PlayScope.section(s.sections[1].id, use: nil)
            let st = AudioStore()
            let full = Exporter.render(s, store: st, scope: sc, tail: 0)
            var line = list[i].name + String(format: "  mix %.1f LUFS", Exporter.measure(full).integrated)
            let bands = VoiceAnalysis.bands(full[0])
            line += String(
                format: "  <120 %.0f  <500 %.0f  <2k %.0f  <8k %.0f  >8k %.0f\n", bands[0], bands[1], bands[2], bands[3], bands[4])
            for t in s.tracks where t.sound != nil {
                line +=
                    "    " + t.name.padding(toLength: 18, withPad: " ", startingAt: 0)
                    + String(format: "%6.1f\n", Exporter.measure(Exporter.render(s, store: st, scope: sc, stem: t.id, tail: 0)).integrated)
            }
            o[i] = line
        }
    }
    lines.forEach { print($0, terminator: "") }
case "measure":
    // Renders a song from disk: loudness of the whole, of every section, and of each track inside it. A second path saves the audio.
    let args = Array(args)
    guard args.count > 1 else {
        print("measure <song.composr> [out.wav]")
        break
    }
    let at = URL(fileURLWithPath: args[1])
    let s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    let whole = Exporter.render(s, store: st)
    let m = Exporter.measure(whole)
    let b = VoiceAnalysis.bands(whole[0])
    print(
        String(
            format: "%@: %.0f s, %.1f LUFS, peak %.1f dB   <120 %.0f  <500 %.0f  <2k %.0f  <8k %.0f  >8k %.0f", s.name,
            Double(whole[0].count) / engineRate, m.integrated, m.peak, b[0], b[1], b[2], b[3], b[4]))
    if args.count > 2 { try AudioFiles.write(whole, to: URL(fileURLWithPath: args[2]), format: .wav24) }
    let jobs = s.sections.flatMap { x in
        [(x, Track?.none)] + s.tracks.filter { $0.sound != nil && x.parts[$0.id]?.isEmpty == false }.map { (x, $0) }
    }
    var lines = [String](repeating: "", count: jobs.count)
    lines.withUnsafeMutableBufferPointer { p in
        nonisolated(unsafe) let o = p
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let (x, t) = jobs[i]
            let y = Exporter.measure(Exporter.render(s, store: st, scope: .section(x.id, use: nil), stem: t?.id, tail: 0))
            o[i] =
                (t == nil ? x.name : "    " + t!.name).padding(toLength: 24, withPad: " ", startingAt: 0)
                + String(format: "%6.1f LUFS  peak %.1f", y.integrated, y.peak)
        }
    }
    lines.forEach { print($0) }
case "samples":
    // What the sample library holds: samples [words]
    let roots = SampleIndex.onThisMac.map(\.path)
    let t0 = Date()
    let all = SampleIndex.shared.entries(roots)
    print(
        "\(all.count) in \(Int(Date().timeIntervalSince(t0) * 1000)) ms:",
        SampleIndex.Kind.allCases.map { k in "\(all.filter { $0.kind == k }.count) \(k.rawValue)s" }.joined(separator: ", "))
    for e in SampleIndex.shared.search(args.dropFirst().joined(separator: " "), tempo: 140, key: Key(0, .minor), roots).prefix(14) {
        let f = LoopFit(e.tags, tempo: 140, key: Key(0, .minor))
        print(
            e.kind.rawValue, e.name, "|", e.tags.line, "|", e.tags.genre, e.tags.instrument, e.tags.moods.joined(separator: " "),
            e.kind == .loop ? "→ \(Int(f.beats)) beats, ×\(String(format: "%.2f", f.speed)), \(f.semitones) st" : "")
    }
case "chords":
    // Which chords are heard in loops: chords <words>
    for e in SampleIndex.shared.search(args.dropFirst().joined(separator: " "), kind: .loop, SampleIndex.onThisMac.map(\.path)).prefix(16) {
        if let b = e.tags.bpm, let n = e.tags.beats, let x = try? AudioFiles.read(e.url).channels {
            print(
                e.name, "|", e.tags.line, "|",
                VoiceAnalysis.chords(x, barSeconds: 120 / b, bars: max(1, Int(n / 2)), key: e.tags.key).map { $0?.symbol() ?? "?" }.joined(
                    separator: " "))
        }
    }
case "drums":
    // Every kit's main hits, measured: length to −30 dB, brightness, pitch, and how the energy is spread. Built-in kits against the ones on this Mac.
    func look(_ x: [Float]) -> (ms: Double, hz: Double, root: Double, bands: [Double])? {
        guard let peak = x.map(abs).max(), peak > 0.001, let a = x.firstIndex(where: { abs($0) > peak * 0.05 }) else { return nil }
        let y = Array(x[a...].prefix(96000))
        let hop = 240
        var env: [Float] = []
        for i in stride(from: 0, to: y.count - hop, by: hop) {
            env.append((y[i..<i + hop].reduce(0) { $0 + $1 * $1 } / Float(hop)).squareRoot())
        }
        guard let top = env.max() else { return nil }
        let end = (env.lastIndex { $0 > top * 0.0316 } ?? 0) + 1
        var up = 0.0
        var e = 0.0
        var last: Float = 0
        for v in y {
            let d = Double(v - last)
            up += d * d
            e += Double(v * v)
            last = v
        }
        return (
            Double(end * hop) / 48, (up / max(e, 1e-12)).squareRoot() * engineRate / (2 * .pi), VoiceAnalysis.root(x) ?? 0,
            VoiceAnalysis.bands(y + [Float](repeating: 0, count: max(0, 8192 - y.count)))
        )
    }
    let roots = SampleIndex.onThisMac.map(\.path)
    let kits = SampleIndex.shared.entries(roots).filter { $0.kind == .kit }.compactMap { SampleKit($0.url) }
    for (pad, n) in [(36, "Kick"), (38, "Snare"), (39, "Clap"), (42, "Hat"), (46, "Open hat"), (37, "Rim"), (70, "Shaker"), (49, "Crash")] {
        print("== \(n)")
        let r = kits.compactMap { k in k.pads[pad].flatMap { try? AudioFiles.read($0).channels[0] }.flatMap(look) }
        func q(_ v: [Double]) -> String {
            let s = v.sorted()
            return s.isEmpty ? "-" : String(format: "%.0f/%.0f/%.0f", s[s.count / 5], s[s.count / 2], s[s.count * 4 / 5])
        }
        print(
            "  real (\(r.count)), low/middle/high: ms \(q(r.map(\.ms)))  brightness \(q(r.map(\.hz)))  root \(q(r.map(\.root).filter { $0 > 0 }))  bands",
            (0..<5).map { b in q(r.map { $0.bands[b] - $0.bands.max()! }) }.joined(separator: " "))
        for k in [
            "808 Kit", "Trap Kit", "Phonk Kit", "Boom Bap Kit", "Lo-fi Kit", "Afro Kit", "909 Kit", "Deep House Kit", "DnB Kit",
            "Studio Kit",
        ] {
            let x = Exporter.render(soloSong(Library.preset(k), pad, dry: true), store: AudioStore(), tail: 0)[0]
            if let m = look(x) {
                print(
                    "  " + k.padding(toLength: 16, withPad: " ", startingAt: 0)
                        + String(format: "ms %.0f  brightness %.0f  root %.0f  bands ", m.ms, m.hz, m.root)
                        + m.bands.map { String(format: "%.0f", $0 - m.bands.max()!) }.joined(separator: " "))
            }
        }
    }
    print("== 808s and subs")
    for k in kits.prefix(60) {
        for s in k.subs.prefix(1) {
            if let x = try? AudioFiles.read(s).channels[0], let m = look(x) {
                print(
                    "  " + s.deletingPathExtension().lastPathComponent.padding(toLength: 34, withPad: " ", startingAt: 0)
                        + String(format: "ms %.0f  brightness %.0f  root %.1f  bands ", m.ms, m.hz, m.root)
                        + m.bands.map { String(format: "%.0f", $0 - m.bands.max()!) }.joined(separator: " "))
            }
        }
    }
    for k in ["808 Sub", "808 Distorted", "Pure Sub"] {
        let x = Exporter.render(soloSong(Library.preset(k), 33, beats: 3), store: AudioStore(), tail: 1)[0]
        if let m = look(x) {
            print(
                "  " + k.padding(toLength: 34, withPad: " ", startingAt: 0)
                    + String(format: "ms %.0f  brightness %.0f  root %.1f  bands ", m.ms, m.hz, m.root)
                    + m.bands.map { String(format: "%.0f", $0 - m.bands.max()!) }.joined(separator: " "))
        }
    }
case "character":
    // How every sound behaves: attack, how long a held note lasts, brightness, bite, width, and what's left after letting go.
    let list = Library.presets.filter { !$0.isDrums }
    var lines = [String](repeating: "", count: list.count)
    lines.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let p = list[i]
            let x = Exporter.render(soloSong(p, p.center, beats: 2), store: AudioStore(), tail: 3)
            let n = x[0].count
            let hop = 480
            var env: [Double] = []
            var mid = 0.0
            var side = 0.0
            for k in stride(from: 0, to: n - hop, by: hop) {
                var e = 0.0
                for j in k..<k + hop {
                    let a = Double(x[0][j] + x[1][j]) / 2
                    let d = Double(x[0][j] - x[1][j]) / 2
                    e += a * a + d * d
                    mid += a * a
                    side += d * d
                }
                env.append((e / Double(hop)).squareRoot())
            }
            let top = env.max() ?? 1
            let peak = env.firstIndex { $0 > top * 0.7 } ?? 0
            func db(_ sec: Double) -> Double { 20 * log10(max(1e-6, env[min(env.count - 1, Int(sec * 100))] / top)) }
            func bright(_ a: Double, _ c: Double) -> Double {
                let r = Int(a * 48000)..<min(n, Int(c * 48000))
                var up = 0.0
                var e = 0.0
                var l = 0.0
                for j in r {
                    let v = Double(x[0][j] + x[1][j]) / 2
                    up += (v - l) * (v - l)
                    e += v * v
                    l = v
                }
                return (up / max(1e-12, e)).squareRoot() * 48000 / (2 * .pi)
            }
            let f0 = 440 * pow(2, Double(p.center - 69) / 12)
            o[i] =
                "\(p.category)|\(p.name)|\(p.engineName)|\(Pitch.name(p.center))|"
                + String(
                    format: "%.0f|%.0f|%.0f|%.0f|%.1f|%.1f|%.0f", Double(peak) * 10, db(0.5), db(1.9), db(3), bright(0.0, 0.15) / f0,
                    bright(0.5, 1.5) / f0, side / max(1e-12, mid + side) * 100)
        }
    }
    print(
        "category|name|engine|center|attack ms|dB at 0.5 s|dB at 1.9 s|dB 1 s after letting go|start brightness ×f0|later brightness ×f0|side %"
    )
    lines.forEach { print($0) }
case "reference":
    // Listens to a song and writes down what plays: reference <name, link or file> [first bar-last bar] [half | double]
    let a = Array(args.dropFirst())
    let t0 = Date()
    guard let what = a.first else {
        print("reference <song>")
        break
    }
    let h = try await References.shared.listen(to: what) { w, p in
        FileHandle.standardError.write(Data("\(w) \(Int(p * 100))%  \(String(format: "%.1f", Date().timeIntervalSince(t0))) s\n".utf8))
    }
    let score = Score(h.heard, count: a.contains("half") ? 0.5 : a.contains("double") ? 2 : nil)
    let r = a.dropFirst().compactMap { x -> ClosedRange<Int>? in
        let n = x.split(separator: "-").compactMap { Int($0) }
        return n.count == 2 && n[0] <= n[1] ? n[0]...n[1] : nil
    }.first
    print(r.map { score.exactly($0) } ?? score.text)
    if !h.others.isEmpty { print("\nOther matches: " + h.others.map { "\($0.name) (\($0.id))" }.joined(separator: "; ")) }
case "alike":
    // What on this Mac sounds closest to a song: alike <name, link or file>. Without one: does the measure find a sound again among all others?
    let roots = SampleIndex.onThisMac.map(\.path)
    let t0 = Date()
    if let q = args.dropFirst().first {
        let h = try await References.shared.listen(to: q) { _, _ in }.heard
        print(h.name, h.tune.map { "\($0)" } ?? "no tune")
        let t1 = Date()
        print(await Closest.shared.text(h, roots), String(format: "\n%.1f s", Date().timeIntervalSince(t1)))
        // alike <song> <beat.composr>: what listen says when a beat is held against it.
        if let b = args.dropFirst(2).first {
            let at = URL(fileURLWithPath: b)
            let beat = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
            print(
                Ear.listen(
                    beat, store: AudioStore(folder: at.appendingPathComponent("audio")), scope: .song, title: beat.name,
                    like: Score(h).target))
        }
    } else {
        print(Alike.check(roots), String(format: "%.1f s", Date().timeIntervalSince(t0)))
    }
case "listen":
    // What an assistant is told when it listens to a song: listen <song.composr> [version]. Without one it lists the versions.
    let a = Array(args.dropFirst())
    let at = URL(fileURLWithPath: a[0])
    let (now, past) = try ProjectStore(url: at).load()
    if a.count > 1, a[1] == "versions" {
        for c in past.log { print(c.id, c.message) }
    } else {
        let s = a.count > 1 ? try past.song(at: a[1]) : now
        print(Ear.listen(s, store: AudioStore(folder: at.appendingPathComponent("audio")), scope: .song, title: s.name))
    }
case "read":
    // Everything a song plays, in the words an assistant sees: read <song.composr>
    let s = try JSONDecoder().decode(
        Song.self, from: Data(contentsOf: URL(fileURLWithPath: args.last!).appendingPathComponent("song.json")))
    print(Describe.overview(s, Focus()))
    for x in s.sections { for t in s.parts where x.parts[t.id]?.isEmpty == false { print("\n" + Describe.part(t, Place(x.id), s)) } }
case "balance":
    // Sets starter faders from measurements: each role gets a loudness in the finished mix.
    let list = Starter.all.filter { $0.name != "Empty" }
    func role(_ t: Track) -> Double {
        let c = Library.preset(t.sound!.preset).category
        switch t.name {
        case "Drums": return -17
        case "Texture": return -44
        case "Rumble": return -22
        case "Piano left", "Low strings": return -23
        case "Bass", "808", "Log drum": return -19
        case "Lead", "Melody", "Horn", "Flute", "Sax", "Theme", "Vibes", "Lead guitar": return -21
        case "Acid": return -24
        default:
            return c == "Pads" || c == "Strings" || c == "Voices"
                ? -26 : t.name == "Arp" || t.name == "Guitar" || t.name == "Rhythm guitar 2" ? -26 : -22
        }
    }
    var out: [String] = [String](repeating: "", count: list.count)
    out.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let s = Library.song(list[i])
            let sc = PlayScope.section(s.sections[1].id, use: nil)
            let st = AudioStore()
            for t in s.tracks where t.sound != nil {
                let m = Exporter.measure(Exporter.render(s, store: st, scope: sc, stem: t.id, tail: 0)).integrated
                o[i] += "        \"\(list[i].name)/\(t.name)\": \(String(format: "%.1f", max(-40, min(9, t.volume + role(t) - m)))),\n"
            }
        }
    }
    try
        "// Generated by `composr-cli balance`: starter fader positions from measured loudness.\nenum StarterLevels {\n    static let db: [String: Double] = [\n\(out.joined())    ]\n}\n"
        .write(toFile: "Sources/ComposrCore/StarterLevels.swift", atomically: true, encoding: .utf8)
case "demo-takes":
    // A song with three loose, out-of-tune takes on an audio track, for trying the take and tuning editors.
    let url = URL(fileURLWithPath: args.last!)
    let st = try ProjectStore(opening: url)
    var s = Library.song(Starter.all.first { $0.name == "Piano ballad" }!, named: "Takes demo")
    var takes: [Take] = []
    for k in 0..<3 {
        var v = Song(name: "v", tempo: s.tempo, key: s.key)
        let off = [0.35, -0.3, 0.2][k]
        let r = Rhythm(
            name: "r", length: 16,
            hits: [0.0, 2.05, 3.1, 4.0, 6.1, 8.05, 9.96, 11.1, 12.0, 14.1].enumerated().map {
                Hit(max(0, $1 + Double(($0 * 7 + k * 3) % 5) * 0.03 - 0.06), velocity: 0.8)
            })
        guard case .success(let n) = NoteText.parse("c4 f4 g4 a4 g4 f4 d4 f4 g4 c4", chord: nil) else { break }
        v.rhythms = [r]
        v.tracks = [
            Track(id: "v", name: "v", kind: .instrument, sound: Sound(preset: "Solo Violin", params: ["aFine": off * 100, "ampA": 0.05])),
            Track(id: Song.masterID, name: "M", kind: .master),
        ]
        var sec = Section(name: "a", bars: 4)
        sec.parts["v"] = Part(lanes: [Lane(steps: n, rhythm: r.id, articulation: Articulation(.short, amount: 0.9), follow: .off)])
        v.sections = [sec]
        v.arrangement = [SectionUse(section: sec.id)]
        let x = Exporter.render(v, store: AudioStore(), tail: 0)[0]
        let id = newID()
        try AudioFiles.write([x], to: st.audio.appendingPathComponent(id + ".wav"))
        s.files.append(AudioFile(id: id, name: "take", seconds: Double(x.count) / engineRate, channels: 1))
        takes.append(Take(name: "Take \(k + 1)", file: id, offset: 0))
    }
    let t = Track(name: "Voice", kind: .audio, color: 6, volume: -6, sends: ["reverb": -18] as [ID: Double])
    s.tracks.insert(t, at: 0)
    var clip = AudioClip(name: "Voice", start: 0, length: 16, takes: takes, tempo: s.tempo, stretch: .voice)
    clip.choose(take: takes[0].id, from: 4, to: 9)
    s.sections[0].parts[t.id] = Part(feel: "straight", clips: [clip])
    var h = History()
    try h.commit(s, message: "Started")
    try st.save(s, h)
    print("made", url.lastPathComponent)
case "pack":
    // Builds instrument packs from raw recordings: composr-cli pack <folder with manifest.tsv and raw/> [pack…]
    let base = URL(fileURLWithPath: args.dropFirst().first!)
    let only = Set(args.dropFirst(2))
    let out = URL(fileURLWithPath: "Resources/Packs")
    let rows = try String(contentsOf: base.appendingPathComponent("manifest.tsv"), encoding: .utf8).split(separator: "\n").map {
        $0.split(separator: "\t").map(String.init)
    }
    // pack: seconds kept, sustained, layers, mono
    let plan: [(String, Double, Bool, Int, Bool)] = [
        ("grand", 7, false, 4, false), ("upright", 6, false, 2, false), ("rhodes", 5, false, 4, false), ("fingerbass", 5, false, 1, true),
        ("pickbass", 5, false, 1, true), ("nylon", 5, false, 1, true), ("steel", 3, false, 2, true), ("electric", 5, false, 1, true),
        ("ukulele", 3, false, 1, true),
        ("violins", 4, true, 2, false), ("violas", 4, true, 2, false), ("cellos", 4, true, 2, false), ("basses", 4, true, 2, false),
        ("violin", 4, true, 2, false), ("spic_violins", 0.9, false, 2, false), ("spic_violas", 0.9, false, 2, false),
        ("spic_cellos", 0.9, false, 2, false), ("pizz_violins", 1.6, false, 2, false), ("pizz_cellos", 2, false, 2, false),
        ("doublebass", 3, false, 2, true),
        ("horn", 4, true, 3, false), ("trumpet", 3.5, true, 2, false), ("trombone", 4, true, 2, false), ("tuba", 4, true, 2, false),
        ("flute", 4, true, 1, false), ("oboe", 4, true, 2, false), ("clarinet", 4, true, 2, false), ("bassoon", 4, true, 2, false),
        ("piccolo", 4, true, 1, false), ("altosax", 3.5, true, 2, true), ("tenorsax", 3.5, true, 2, true),
        ("harp", 5, false, 1, false), ("glock", 4, false, 1, false), ("marimba", 2.5, false, 1, false), ("xylo", 1.5, false, 1, false),
        ("kit", 3, false, 6, false),
    ]
    for p in plan where only.isEmpty || only.contains(p.0) {
        print(
            try PackBuilder.build(
                manifest: rows.filter { $0[0] == p.0 || p.0 == "kit" && $0[0].hasPrefix("kit_") }, raw: base.appendingPathComponent("raw"),
                pack: p.0, to: out, seconds: p.1, sustain: p.2, layers: p.3, mono: p.4))
        fflush(stdout)
    }
case "part":
    // How hard one track hits through a pattern, every quarter beat: part <song.composr> <track> [pattern]
    let a = Array(args)
    let at = URL(fileURLWithPath: a[1])
    let s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    let t = s.tracks.first { $0.name == a[2] }!
    let x = a.count > 3 ? s.sections.first { $0.name == a[3] }! : s.sections[0]
    let y = Exporter.render(
        s, store: AudioStore(folder: at.appendingPathComponent("audio")), scope: .section(x.id, use: nil), stem: t.id, tail: 0)
    let n = Int(60 / (x.tempo ?? s.tempo) * engineRate / 4)
    print(String(format: "%.1f LUFS", Exporter.measure(y).integrated))
    for b in 0..<x.bars {
        print(
            "bar \(b + 1): "
                + (0..<16).map { k in
                    let i = (b * 16 + k) * n
                    return i + n <= y[0].count ? String(format: "%.0f", 20 * log10(max(1e-6, y[0][i..<i + n].map(abs).max()!))) : "-"
                }.joined(separator: " "))
    }
case "fingerprint":
    // How songs sound, in numbers, to compare two versions of the app: fingerprint <out folder> <song.composr>…
    let list = Array(args.dropFirst())
    let out = URL(fileURLWithPath: list[0])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for p in list.dropFirst() {
        let at = URL(fileURLWithPath: p)
        guard var s = try? JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json"))) else {
            print("can't read \(p)")
            continue
        }
        s.keepItsSound()
        let tracks = ProcessInfo.processInfo.environment["TRACKS"] != nil
        let y = Exporter.render(tracks ? s.toTracks() : s, store: AudioStore(folder: at.appendingPathComponent("audio")), tail: 2)
        // The level of every 50 ms, in both channels.
        var o = "\(y[0].count)\n"
        for i in stride(from: 0, to: y[0].count - 2400, by: 2400) {
            var a: Float = 0
            var b: Float = 0
            for k in i..<i + 2400 {
                a += y[0][k] * y[0][k]
                b += y[1][k] * y[1][k]
            }
            o += String(format: "%.2f %.2f\n", 10 * log10(a / 2400 + 1e-9), 10 * log10(b / 2400 + 1e-9))
        }
        try o.write(
            to: out.appendingPathComponent(at.deletingPathExtension().lastPathComponent + ".txt"), atomically: true, encoding: .utf8)
        let m = Exporter.measure(y)
        print("\(at.lastPathComponent) \(String(format: "%.2f LUFS %.2f dB", m.integrated, m.peak)) \(y[0].count)")
        fflush(stdout)
    }
case "sung":
    // What was sung in a recording: sung <song.composr>
    let at = URL(fileURLWithPath: Array(args)[1])
    let s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    for x in s.sections {
        for (_, p) in x.parts {
            for c in p.clips {
                let q = s.placed.first { $0.use.section == x.id }
                let at = q?.origin ?? 0
                print("== \(x.name)\n" + Singing(c, at: at + c.start, song: s, store: st, within: q.map { $0.start...$0.end }).detail)
            }
        }
    }
case "tempo":
    // tempo <song.composr>: how fast each recording in a song was played, and where it would go to fall on the song's bars.
    let at = URL(fileURLWithPath: Array(args)[1])
    let s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    for p in s.placed {
        guard let c = s.clip(in: p.use.id), let k = c.heard.first?.take ?? c.takes.first else { continue }
        let mates = s.splitTogether(with: k.file).compactMap { id in s.files.first { $0.id == id }?.name }
        print(
            "\(c.name), bars \(Notation.short(s.bar(p.start), 2)) to \(Notation.short(s.bar(p.end), 2)), heard with \(mates.joined(separator: ", "))"
        )
        guard let f = try TempoFinder.find(c, in: s, store: st)?.near(s.bpm(at: p.start)) else {
            print("  no beat")
            continue
        }
        let w = f.place(k.offset, bars: true)
        var t = s
        t.change(clipIn: p.use.id) { $0.madeAt(f.tempo) }
        t.refit(p.use.section, by: f.tempo / c.tempo)
        let d = t.lineUp(p.use.id, at: w.at, every: w.every)
        let q = t.region(p.use.id)!
        func sits(_ s: Song) -> String {
            guard let r = s.region(p.use.id), let c = s.clip(in: p.use.id),
                let x = Singing(c, at: r.origin, song: s, store: st, within: r.start...r.end).timing
            else { return "can't be told" }
            return "\(Int(x.late)) ms off the beat, agreement \(Notation.short(x.tight, 2))"
        }
        var free = t
        free.change(clipIn: p.use.id) { $0.timing = nil }
        print("  as it is: \(sits(s)); lined up: \(sits(free))")
        print(
            "  \(f.tempo) bpm, strays \(Int(f.stray)) ms, bars every \(Notation.short(w.every, 2)) beats, moves \(d.map { Notation.short($0, 2) } ?? "-") beats: bars \(Notation.short(t.bar(q.start), 2)) to \(Notation.short(t.bar(q.end), 2))"
        )
    }
case "hurts":
    // hurts <song.composr> <track>: the moments of a voice that sting, and what's left after softening only them.
    let a = Array(args)
    let at = URL(fileURLWithPath: a[1])
    var s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    guard let t = s.tracks.first(where: { $0.name == a[2] }) else { exit(1) }
    func list(_ found: [Stinging]) {
        print(found.count, "spots")
        for q in found.sorted(by: { $0.from < $1.from }) {
            print(String(format: "  beat %.2f–%.2f  %@  %.0f dB over  %@", q.from, q.to, q.kind.rawValue, q.over, q.line ?? ""))
        }
    }
    let found = Stinging.find(t, in: s, store: st)
    list(found)
    for i in s.sections.indices {
        for k in s.sections[i].parts.keys {
            for n in s.sections[i].parts[k]!.clips.indices { Stinging.soften(found, in: &s.sections[i].parts[k]!.clips[n]) }
        }
    }
    print("softened:")
    list(Stinging.find(t, in: s, store: st))
case "ess":
    // ess <song.composr> <track>: how loud the S sounds of a voice are against its singing, as recorded and as heard, below and above 4 kHz.
    // Pop and rap vocals keep an S about 6 to 14 dB under the loud notes. If the upper part falls much further than the lower one, it turns into a "th".
    let a = Array(args)
    let at = URL(fileURLWithPath: a[1])
    let s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    print(Hurts.sibilants(s.tracks.first { $0.name == a[2] }!.id, in: s, store: AudioStore(folder: at.appendingPathComponent("audio"))))
case "split":
    // split <file> <out folder>: takes a song apart, to hold a voice against ones that were released.
    let a = Array(args)
    let x = try AudioFiles.read(URL(fileURLWithPath: a[1])).channels
    for p in try Splitting.run(x.count > 1 ? x : [x[0], x[0]], progress: { _ in }) {
        try AudioFiles.write(p.sound, to: URL(fileURLWithPath: a[2]).appendingPathComponent(p.name + ".wav"))
    }
case "vocals":
    // vocals <file of a raw voice>…: every vocal preset and every repair on real takes. What each does to the S sounds and the colour, and how much of the words it swallows.
    for f in args.dropFirst() {
        guard let c = try? AudioFiles.read(URL(fileURLWithPath: f)).channels[0], let up = Exporter.evening([c]) else { continue }
        let x = c.map { $0 * Float(pow(10, up / 20)) }
        print("== \(URL(fileURLWithPath: f).lastPathComponent)")
        func say(_ n: String, _ y: [Float]) {
            print(
                n.padding(toLength: 22, withPad: " ", startingAt: 0), Hurts.lost(x, y), "| S",
                Hurts.sibilance(y)?.components(separatedBy: ": ").last ?? "-", "|",
                VoiceTone.spectrum(y).map {
                    VoiceTone.traits($0).map { "\($0.name) \(String(format: "%+.0f", $0.db))" }.joined(separator: ", ")
                } ?? "")
        }
        say("as sung", x)
        for p in VocalPreset.all {
            let y = Exporter.through(p, x)
            say(p.name, y)
        }
        for (n, r, d) in [
            ("isolate 80", VoiceRepair(isolate: 0.8), 0.0), ("noise 60", VoiceRepair(), 0.6), ("noise 100", VoiceRepair(), 1),
            ("room 50", VoiceRepair(room: 0.5), 0),
            ("breaths 50", VoiceRepair(breaths: 0.5), 0), ("breaths 100", VoiceRepair(breaths: 1), 0),
            ("pops 50", VoiceRepair(pops: 0.5), 0),
            ("pops 100", VoiceRepair(pops: 1), 0), ("sibilance 50", VoiceRepair(sibilance: 0.5), 0),
            ("sibilance 100", VoiceRepair(sibilance: 1), 0),
            ("usual, all together", VoiceRepair(breaths: 0.5, pops: 0.5, sibilance: 0.5), 0.6),
        ] { say(n, Repair.all(x, r, noise: d)) }
    }
case "levels":
    // levels <song.composr>…: how loud drums, bass, tunes and voices are against the beat, as they are and after Balance Levels. Half of released songs: drums -5 to -2, bass -7 to -4, tunes -10 to -7, voice -6 to -4.
    for f in args.dropFirst() {
        let at = URL(fileURLWithPath: f)
        guard var s = try? JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json"))) else { continue }
        if !s.isTracked { s = s.toTracks() }
        let st = AudioStore(folder: at.appendingPathComponent("audio"))
        func say(_ n: String, _ s: Song) {
            var g: [String: Double] = [:]
            for t in s.parts where !t.mute && t.kind != .bus && t.kind != .master && t.guide != true {
                let k =
                    s.isVoice(t)
                    ? "voice" : t.kind == .drums ? "drums" : Library.preset(t.sound?.preset ?? "").category == "Bass" ? "bass" : "tunes"
                let m = Exporter.measure(Exporter.render(s, store: st, stem: t.id, tail: 0)).integrated
                if m > -70 { g[k, default: 0] += pow(10, m / 10) }
            }
            let beat = g.filter { $0.key != "voice" }.values.reduce(0, +)
            print(
                "  \(n):",
                ["drums", "bass", "tunes", "voice"].map { k in
                    "\(k) " + (g[k].map { String(format: "%+.1f", 10 * log10($0 / beat)) } ?? "–")
                }.joined(separator: "  "))
        }
        print(at.deletingPathExtension().lastPathComponent)
        say("now", s)
        for (t, v) in Balancer.levels(s, store: st) { if let i = s.trackIndex(t) { s.tracks[i].volume = v } }
        say("balanced", s)
    }
case "mic":
    // mic <raw takes>…: what the microphone check would say every two seconds, over real singing.
    for f in args.dropFirst() {
        guard let x = try? AudioFiles.read(URL(fileURLWithPath: f)).channels[0] else { continue }
        for k in stride(from: 0, to: max(0, x.count - 288_000), by: 96_000) {
            guard let m = MicCheck(Array(x[k..<k + 288_000])) else { continue }
            print(
                m.hint, String(format: "voice %.0f low %.0f noise %.0f ring %.2f", m.voice, m.low ?? -99, m.noise ?? -99, m.ring ?? 0),
                URL(fileURLWithPath: f).lastPathComponent)
        }
    }
case "colour":
    // colour <song.composr> <track>: how a voice is coloured as sung and as it's heard, in thirds of an octave from 100 Hz, and how evenly it adds up with its copies in mono.
    let args = Array(args)
    let at = URL(fileURLWithPath: args[1])
    var s = try ProjectStore(url: at).load().0
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    guard let t = s.tracks.first(where: { $0.name == args[2] }) else { break }
    func line(_ n: String, _ v: [Double]?) {
        guard let v else { return print(n, "nothing") }
        print(
            n.padding(toLength: 26, withPad: " ", startingAt: 0), v.map { String(format: "%5.1f", $0) }.joined(), "| boom",
            String(format: "%.1f", VoiceTone.boom(v)), VoiceTone.traits(v).map(\.name))
    }
    line("released songs", VoiceTone.balanced)
    line("as sung", VoiceTone.sung(t.id, in: s, store: st))
    for i in s.tracks.indices where s.tracks[i].kind != .master { s.tracks[i].sends = [:] }
    let dry = Exporter.render(s, store: st, stem: t.id, tail: 0)
    line("through its effects", VoiceTone.spectrum(dry[0]))
    var all = dry
    for c in s.tracks where args.dropFirst(3).contains(c.name) {
        s.tracks[s.trackIndex(c.id)!].mute = false
        let y = Exporter.render(s, store: st, stem: c.id, tail: 0)
        line(c.name, VoiceTone.spectrum(zip(y[0], y[1]).map { ($0 + $1) / 2 }))
        for k in 0..<2 { for i in 0..<min(all[k].count, y[k].count) { all[k][i] += y[k][i] } }
    }
    if args.count > 3 {
        line("together, in mono", VoiceTone.spectrum(zip(all[0], all[1]).map { ($0 + $1) / 2 }))
    }
case "lines":
    // lines <song.composr>: which take sings which line best, in every recording that has several, and what's heard now.
    let at = URL(fileURLWithPath: Array(args)[1])
    let s = try ProjectStore(url: at).load().0
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    for t in s.tracks where t.kind == .audio {
        for p in s.regions(on: t.id) {
            guard let c = s.clip(in: p.use.id), c.takes.count > 1 else { continue }
            print("==", t.name, String(format: "bars %.2f to %.2f,", s.bar(p.start), s.bar(p.end)), c.takes.map { "\($0.name)\($0.hear.map { $0 ? " (layered)" : " (silent)" } ?? "")" }.joined(separator: ", "))
            guard let b = BestLines(c, at: p.origin + c.start, song: s, store: st) else {
                print("   nothing to choose")
                continue
            }
            for r in c.compRegions { print(String(format: "   now  %6.2f-%6.2f ", r.start, r.end), r.take.name) }
            for l in b.lines { print(String(format: "   best %6.2f-%6.2f  %@  close to the note %.0f%%, was %.0f%%", l.start, l.end, l.name, l.pitch * 100, l.was * 100)) }
            print("  ", b.said)
        }
    }
case "range":
    // range <song.composr> ["comfortable A2-F3"]: how high every voice sings, and the move that makes all of the song singable.
    let at = URL(fileURLWithPath: Array(args)[1])
    let s = try ProjectStore(url: at).load().0
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    for t in s.tracks where t.kind == .audio && s.isVoice(t) {
        guard let r = VoiceRange.sung(on: t.id, in: s, store: st) else { continue }
        var held: [Int: (n: Int, beats: Double, most: Double)] = [:]
        for n in s.leadMelody(of: t.id, from: 0, to: s.totalBeats, store: st) {
            let l = n.length ?? 0
            let o = held[n.pitch] ?? (0, 0, 0)
            held[n.pitch] = (o.n + 1, o.beats + l, max(o.most, l))
        }
        print("  ", held.keys.sorted().map { String(format: "%@ %dx %.1f (%.1f)", Pitch.name($0), held[$0]!.n, held[$0]!.beats, held[$0]!.most) }.joined(separator: " | "))
        let you = args.count > 2 ? VoiceRange.noted(in: Array(args)[2]) : nil
        let c = you ?? r.comfort
        let f = VoiceRange.fit(s.leadMelody(of: t.id, from: 0, to: s.totalBeats, store: st).map { ($0.pitch, $0.length ?? 0.25) }, key: s.key, comfort: c)
        print(t.name, "sings", r.said(flats: true), "| comfortable", Pitch.name(c.lowerBound), "to", Pitch.name(c.upperBound), you == nil ? "estimated" : "noted", "| best", f.move, f.key.name, Pitch.name(f.low), "to", Pitch.name(f.high), "over", f.over, "under", f.under)
    }
case "mixvocals":
    // mixvocals <song.composr> <style>: mixes the voices and writes the song back. Only for copies.
    let args = Array(args)
    let at = URL(fileURLWithPath: args[1])
    let s = try ProjectStore(url: at).load().0
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    let t0 = Date()
    guard let r = ProducerMix.run(s, style: VocalPreset.find(args[2])!, store: st) else { print("no voice"); break }
    print(r.said.joined(separator: "\n"))
    print("missing:", r.missing)
    print(String(format: "%.0f s", Date().timeIntervalSince(t0)))
    try JSONEncoder().encode(r.song).write(to: at.appendingPathComponent("song.json"))
case "fit":
    // fit <song.composr> <track>: how far a voice lies from released ones through each vocal preset, with the EQ as it stands in the preset and fitted to the voice. Decibels off per third of an octave, from 126 Hz to 10 kHz.
    let args = Array(args)
    let at = URL(fileURLWithPath: args[1])
    var s = try ProjectStore(url: at).load().0
    guard let k = s.tracks.firstIndex(where: { $0.name == args[2] }) else { break }
    s.tracks[k].effects = []
    s.tracks[k].volume = 0
    for i in s.tracks.indices where s.tracks[i].kind != .master { s.tracks[i].sends = [:] }
    for i in s.tracks.indices where s.tracks[i].kind == .master { s.tracks[i].effects = [] }
    let y = Exporter.render(s, store: AudioStore(folder: at.appendingPathComponent("audio")), stem: s.tracks[k].id, tail: 0)
    let raw = zip(y[0], y[1]).map { ($0 + $1) / 2 }.filter { abs($0) > 1e-7 }
    let x = Array(raw.prefix(48000 * 40))
    func off(_ v: [Double]?) -> String {
        guard let v else { return "-" }
        return String(format: "%.1f", (1...20).reduce(0) { $0 + abs(max(-15, v[$1]) - VoiceTone.balanced[$1]) } / 20)
    }
    let tone = VoiceTone.spectrum(x)
    print(args[1], args[2], "as sung", off(tone))
    for p in VocalPreset.all where ["Clean", "Emo Rap", "Dark Trap", "Pop", "Wide Hook"].contains(p.name) {
        func through(_ t: [Double]?) -> [Double]? {
            let z = Exporter.run(p.fitted(t).map { EffectSlot($0.0, $0.1) }, on: [x, x])
            return VoiceTone.spectrum(zip(z[0], z[1]).map { ($0 + $1) / 2 })
        }
        let (a, b) = (through(nil), through(tone))
        print("  ", p.name.padding(toLength: 10, withPad: " ", startingAt: 0), "before", off(a), "fitted", off(b), b.map { $0.map { String(format: "%5.1f", $0) }.joined() } ?? "")
    }
case "twice":
    // twice <sound>: one short song with this sound, rendered again and again in one process, alone and several at once. Every render has to be the same to the last bit.
    let p = Library.preset(Array(args)[1])
    let s = soloSong(p, p.center, beats: 3)
    func render() -> [Float] { Exporter.render(s, store: AudioStore(), tail: 0)[0] }
    let first = render()
    func off(_ y: [Float]) -> Float { zip(first, y).map { abs($0 - $1) }.max() ?? 0 }
    print("alone", (0..<6).map { _ in off(render()) })
    nonisolated(unsafe) var all = [Float](repeating: 0, count: 12)
    DispatchQueue.concurrentPerform(iterations: 12) { all[$0] = off(render()) }
    print("at once", all)
    // Other instruments push its recordings out of memory, so they're loaded anew.
    let others = ["Steel Guitar", "Cellos", "Upright Piano", "Spiccato Strings", "Nylon Guitar", "Trumpet", "Flute", "Harp"].map { Library.preset($0) }
    DispatchQueue.concurrentPerform(iterations: 24) { i in
        if i % 2 == 0 { all[i / 2] = off(render()) } else { _ = Exporter.render(soloSong(others[(i / 2) % 8], 57), store: AudioStore(), tail: 0) }
    }
    print("among others", all)
case "voicefx":
    // voicefx <file of a raw voice>: what the effects made for voices do to it when they should do nothing, little, or a lot.
    if let c = try? AudioFiles.read(URL(fileURLWithPath: args.dropFirst().first!)).channels[0], let up = Exporter.evening([c]) {
        let x = c.map { $0 * Float(pow(10, up / 20)) }
        print("as sung".padding(toLength: 34, withPad: " ", startingAt: 0), Tuner.texture(x))
        for (n, t, set) in [
            ("tune, amount 0", "tune", ["amount": 0.0]), ("tune, as it comes", "tune", [:]), ("shifter at rest", "shifter", [:]),
            ("shifter pitch +3", "shifter", ["pitch": 3]),
            ("shifter formant -3", "shifter", ["formant": -3]), ("pitch 0", "pitch", ["semi": 0, "mix": 1]),
            ("resonance 50", "resonance", ["amount": 0.5]), ("resonance 100", "resonance", ["amount": 1]),
            ("leveler", "leveler", [:]), ("exciter", "exciter", [:]), ("doubler, amount 0", "doubler", ["mix": 0]),
            ("match, nothing set", "match", [:]), ("gate, as it comes", "gate", [:]),
            ("compressor 5:1", "comp", ["threshold": -30, "ratio": 5]), ("drive tape 22", "drive", ["type": 1, "drive": 0.22]),
        ] as [(String, String, [String: Double])] {
            let y = Exporter.run([EffectSlot(t, set)], on: [x, x])[0]
            print(
                n.padding(toLength: 34, withPad: " ", startingAt: 0), Tuner.texture(y), "|", Hurts.lost(x, y), "| S",
                Hurts.sibilance(y)?.components(separatedBy: ": ").last ?? "-")
        }
    }
case "master":
    // master <song.composr>…: what mastering does to real songs. Half of released songs, in five bands under the strongest: 0, -8 to -1, -13 to -2, -16 to -7, -20 to -14; loudness -10 to -8 LUFS.
    for f in args.dropFirst() {
        let at = URL(fileURLWithPath: f)
        guard var s = try? JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json"))) else { continue }
        if !s.isTracked { s = s.toTracks() }
        let st = AudioStore(folder: at.appendingPathComponent("audio"))
        print(at.deletingPathExtension().lastPathComponent)
        func say(_ n: String, _ s: Song) {
            let y = Exporter.render(s, store: st, tail: 1)
            let m = zip(y[0], y[1]).map { ($0 + $1) / 2 }
            let b = VoiceAnalysis.bands(m)
            let l = Exporter.measure(y)
            // How much the loud moments stand above the rest: squashed music has little of it.
            let e = stride(from: 0, to: m.count - 144_000, by: 144_000).map { k -> Double in
                let w = m[k..<k + 144_000]
                return 20 * log10(Double(w.map(abs).max()! + 1e-9)) - 10 * log10(Double(w.reduce(0) { $0 + $1 * $1 } / 144_000) + 1e-12)
            }.sorted()
            print(
                "  \(n):", String(format: "%.1f LUFS, peak %.1f, punch %.1f dB |", l.integrated, l.peak, e.isEmpty ? 0 : e[e.count / 2]),
                b.map { String(format: "%.1f", $0 - b.max()!) }.joined(separator: " "))
        }
        say("now", s)
        for want in [-14.0, -9] {
            guard let r = Mastering.run(s, store: st, loudness: want), let i = s.tracks.firstIndex(where: { $0.kind == .master }) else {
                continue
            }
            var q = s
            q.tracks[i].effects = r.effects
            q.tracks[i].volume = r.volume
            say("master \(Int(want))", q)
        }
    }
case "against":
    // against <voice file> <file>…: how loud a voice is against everything else, as a whole and while it's singing, the way listen measures it.
    let x = try args.dropFirst().map { try AudioFiles.read(URL(fileURLWithPath: $0)).channels }.map { $0.count > 1 ? $0 : [$0[0], $0[0]] }
    let n = x.map { $0[0].count }.min()!
    let beat = (0..<2).map { c in (0..<n).map { i in x.dropFirst().reduce(Float(0)) { $0 + $1[c][i] } } }
    let voice = x[0].map { Array($0.prefix(n)) }
    let w = 9600
    let e = stride(from: 0, to: n - w, by: w).map { k in (k, voice[0][k..<k + w].reduce(Float(0)) { $0 + $1 * $1 }) }
    let top = e.map(\.1).max()!
    let on = e.filter { $0.1 > top * 0.01 }.map(\.0)
    func joined(_ y: [[Float]]) -> Double { Exporter.measure(y.map { c in on.flatMap { c[$0..<$0 + w] } }).integrated }
    print(
        String(
            format: "as a whole %+.1f dB, while singing %+.1f dB", Exporter.measure(voice).integrated - Exporter.measure(beat).integrated,
            joined(voice) - joined(beat)))
case "sibilance":
    // sibilance <file>…: how loud the S sounds in recordings of a voice alone are, against its loud notes.
    for f in args.dropFirst() {
        guard let x = try? AudioFiles.read(URL(fileURLWithPath: f)).channels else { continue }
        let m = x.count > 1 ? zip(x[0], x[1]).map { ($0 + $1) / 2 } : x[0]
        print(
            URL(fileURLWithPath: f).lastPathComponent, Hurts.sibilance(m) ?? "too little", "|", Hurts.moments(m), "|",
            VoiceTone.spectrum(m).map { VoiceTone.describe(VoiceTone.traits($0)) } ?? "")
    }
case "place":
    // How much louder or quieter a voice would have to be to sit in its beat: place <song.composr>
    let at = URL(fileURLWithPath: Array(args)[1])
    let s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    let st = AudioStore(folder: at.appendingPathComponent("audio"))
    for q in s.placed where q.use.muted != true {
        for t in s.parts where s.isVoice(t) {
            for c in s.section(q.use.section)?.parts[t.id]?.clips ?? [] {
                let t0 = Date()
                print(
                    "\(s.section(q.use.section)!.name) \(t.name), gain \(c.gain):",
                    Exporter.placing(
                        voice: t.id, from: max(q.start, q.origin + c.start), to: min(q.end, q.origin + c.start + c.length), in: s, store: st
                    ).map { "\($0) dB" } ?? "nothing to compare", String(format: "%.1f s", -t0.timeIntervalSinceNow))
            }
        }
    }
case "envelope":
    // Loudness every 100 ms: envelope <sound> [note] [beats at 60 bpm] [strength]
    let a = Array(args)
    let p = Library.preset(a[1])
    guard Library.exists(a[1]) else {
        print("no such sound")
        break
    }
    let x = Exporter.render(
        soloSong(
            p, a.count > 2 ? Int(a[2])! : p.center, beats: a.count > 3 ? Double(a[3])! : 3, velocity: a.count > 4 ? Double(a[4])! : 0.8,
            dry: true), store: AudioStore(), tail: 1)[0]
    print(
        stride(from: 0, to: min(x.count - 4800, 240_000), by: 4800).map { k in
            String(format: "%.0f", 10 * log10(max(1e-12, x[k..<k + 4800].reduce(0) { $0 + $1 * $1 } / 4800)))
        }.joined(separator: " "))
case "render":
    // render <song.composr> <version id, or now> <out.wav>: the beat of a song without its voice, as it is or as an earlier version had it.
    let a = Array(args.dropFirst())
    guard a.count == 3 else {
        print("render <song.composr> <version|now> <out.wav>")
        break
    }
    let at = URL(fileURLWithPath: a[0])
    let (now, past) = try ProjectStore(url: at).load()
    var s = a[1] == "now" ? now : try past.song(at: a[1])
    for i in s.tracks.indices where s.isVoice(s.tracks[i]) { s.tracks[i].mute = true }
    try AudioFiles.write(
        Exporter.render(s, store: AudioStore(folder: at.appendingPathComponent("audio"))), to: URL(fileURLWithPath: a[2]), format: .wav24)
case "dump":
    // The last moments of a sound, to see why it isn't silent.
    let p = Library.preset(args.last!)
    let x = Exporter.render(soloSong(p, p.center), store: AudioStore(), tail: 14)[0]
    for k in stride(from: 0, to: x.count, by: 48000) {
        let q = x[k..<min(x.count, k + 2400)]
        print(k / 48000, q.max()!, q.min()!)
    }
case "denoise":
    // denoise <file> <amount 0–1> <out.wav>: takes noise out of a recording and says how far it lies under the voice, before and after.
    let a = Array(args.dropFirst())
    let x = try AudioFiles.read(URL(fileURLWithPath: a[0])).channels
    let t0 = Date()
    let y = Denoiser.clean(x, Double(a[1])!)
    let el = Date().timeIntervalSince(t0)
    func bandsText(_ v: [Float]) -> String { VoiceAnalysis.bands(v).map { String(format: "%.0f", $0) }.joined(separator: " ") }
    print(
        String(
            format: "%.0f s of audio in %.2f s, room %.0f dB → %.0f dB", Double(x[0].count) / engineRate, el, Denoiser.room(x[0]) ?? 0,
            Denoiser.room(y[0]) ?? 0), "bands", bandsText(x[0]), "→", bandsText(y[0]))
    if a.count > 2 { try AudioFiles.write(y, to: URL(fileURLWithPath: a[2])) }
case "mend":
    // mend <song.composr> <folder>: tries every repair on the takes of a song and writes down what it did, and the sound of it.
    let a = Array(args)
    let at = URL(fileURLWithPath: a[1])
    let s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json")))
    let to = URL(fileURLWithPath: a[2])
    let used = Set(s.sections.flatMap { $0.parts.values.flatMap { $0.clips.flatMap { $0.takes.map(\.file) } } })
    try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
    for f in s.files.filter({ used.contains($0.id) && $0.seconds > 8 }).sorted(by: { $0.seconds > $1.seconds }).prefix(2) {
        let x = try AudioFiles.read(at.appendingPathComponent("audio/\(f.id).wav")).channels[0]
        func loud(_ v: [Float]) -> String {
            let l = stride(from: 0, to: v.count - 4800, by: 4800).map { k in
                10 * log10(v[k..<k + 4800].reduce(0.0) { $0 + Double($1 * $1) } / 4800 + 1e-12)
            }.sorted()
            return String(format: "loud %.0f quiet %.0f", l[l.count * 9 / 10], l[l.count / 10])
        }
        print(
            "== \(f.id) \(String(format: "%.1f s", f.seconds)), \(loud(x)), room rings \(Repair.ring(x).map { String(format: "%.2f s", $0) } ?? "–"), \(VoiceTone.spectrum(x).map { VoiceTone.describe(VoiceTone.traits($0)) } ?? "too short")"
        )
        print("   colour", VoiceTone.spectrum(x)?.map { String(format: "%.0f", $0) }.joined(separator: " ") ?? "")
        for (n, run) in [
            ("isolate", { Repair.isolate($0, 1) }), ("room", { Repair.dry($0, 0.6) }), ("breaths", { Repair.calm($0, 0.7) }),
            ("pops", { Repair.smooth($0, 0.7) }),
        ] as [(String, ([Float]) -> [Float])] {
            let t = Date()
            let y = run(x)
            let el = -t.timeIntervalSinceNow
            let d = zip(x, y).map { $0 - $1 }
            print(
                "  ", n, String(format: "%.2f s", el), loud(y), "changed",
                String(
                    format: "%.0f%% of the time, by up to %.0f dB",
                    Double(stride(from: 0, to: d.count - 480, by: 480).filter { k in d[k..<k + 480].contains { abs($0) > 0.0004 } }.count)
                        / Double(max(1, d.count / 480)) * 100, 20 * log10(Double(d.map(abs).max() ?? 0) + 1e-6)), "colour",
                VoiceTone.spectrum(y)?.map { String(format: "%.0f", $0) }.joined(separator: " ") ?? "")
            try AudioFiles.write([y], to: to.appendingPathComponent("\(f.id)-\(n).wav"))
        }
    }
case "tune":
    // tune <file> <amount 0–100> <retune ms> <tonic of a minor key, 2 is D> [out.wav] [from s] [to s]: corrects a voice and says what it did to its sound.
    // How alike neighbouring periods are, in three bands: a natural voice keeps its own numbers. Lower is rougher, higher in the top band is a buzz. UP and SIZE transpose it and change its size, in semitones.
    let a = Array(args.dropFirst())
    var x = try AudioFiles.read(URL(fileURLWithPath: a[0])).channels
    if a.count > 6 { x = x.map { Array($0[Int(Double(a[5])! * engineRate)..<min($0.count, Int(Double(a[6])! * engineRate))]) } }
    var set = PitchCorrection()
    set.on = true
    set.strength = Double(a[1])! / 100
    set.glide = Double(a[2])!
    set.transpose = Double(ProcessInfo.processInfo.environment["UP"] ?? "") ?? 0
    set.formant = Double(ProcessInfo.processInfo.environment["SIZE"] ?? "") ?? 0
    let t0 = Date()
    let y = Tuner.corrected(x, tuning: set, key: Key(Int(a[3])!, .minor))
    print(String(format: "%.1f s of audio in %.2f s", Double(x[0].count) / engineRate, -t0.timeIntervalSinceNow))
    print("before", Tuner.texture(x[0]), Tuner.landing(x[0], key: Key(Int(a[3])!, .minor)))
    print("after ", Tuner.texture(y[0]), Tuner.landing(y[0], key: Key(Int(a[3])!, .minor)))
    print(
        "colour", VoiceTone.spectrum(x[0])?.map { String(format: "%.0f", $0) }.joined(separator: " ") ?? "", "→",
        VoiceTone.spectrum(y[0])?.map { String(format: "%.0f", $0) }.joined(separator: " ") ?? "")
    if set.strength == 0, set.transpose == 0, set.formant == 0 {
        var e = 0.0
        var d = 0.0
        for i in 0..<min(x[0].count, y[0].count) {
            e += Double(x[0][i] * x[0][i])
            d += pow(Double(x[0][i] - y[0][i]), 2)
        }
        print(String(format: "nothing to correct: what changed lies %.1f dB under the voice", 10 * log10(e / max(d, 1e-12))))
    }
    if a.count > 4 { try AudioFiles.write(y, to: URL(fileURLWithPath: a[4])) }
case "calibrate":
    // Rewrites the loudness trims from measurements. Run until the changes settle.
    let list = Library.presets
    var t = [Double](repeating: 0, count: list.count)
    t.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let p = list[i]
            let x = Exporter.render(soloSong(p, p.isDrums ? 36 : p.center), store: AudioStore(), tail: 1)
            let peak = Exporter.measure(x).peak
            var loud = -120.0  // loudest 400 ms
            for k in stride(from: 0, to: x[0].count - 19200, by: 4800) {
                loud = max(loud, Exporter.measure(x.map { Array($0[k..<k + 19200]) }).integrated)
            }
            let want =
                p.isDrums
                ? -3 - peak
                : p.category == "Textures" ? min(-22 - loud, -8 - peak) : min((p.category == "Bass" ? -14 : -17) - loud, -5 - peak)
            o[i] = max(-22, min(14, Library.trim(p.name) + want))
        }
    }
    let body = zip(list, t).map { "        \"\($0.name)\": \(String(format: "%.1f", $1))," }.joined(separator: "\n")
    try
        "// Generated by `composr-cli calibrate`: decibels that bring each sound to a common loudness.\nenum Trims {\n    static let db: [String: Double] = [\n\(body)\n    ]\n}\n"
        .write(toFile: "Sources/ComposrEngine/Trims.swift", atomically: true, encoding: .utf8)
    print("largest change", zip(list, t).map { abs($1 - Library.trim($0.name)) }.max()!)
default:
    print(
        "usage: composr-cli sounds [category] | starters [folder]\n\(Library.presets.count) sounds, \(EffectKind.all.count) effects, \(RhythmLibrary.all.count) rhythms, \(Starter.all.count) starting points"
    )
}
