import Foundation
import ComposrCore
import ComposrEngine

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
    s.sections = [sec]; s.arrangement = [SectionUse(section: sec.id)]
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
            let p = list[i], t0 = Date()
            let x = Exporter.render(soloSong(p, p.isDrums ? 36 : p.center), store: AudioStore(), tail: 6), ms = Date().timeIntervalSince(t0) * 1000
            let peak = max(x[0].map(abs).max()!, x[1].map(abs).max()!), loud = Exporter.measure(x)
            var cents = "    -"
            if !p.isDrums {
                let y = Exporter.render(soloSong(p, p.center, dry: true), store: AudioStore(), tail: 1)
                let f = VoiceAnalysis.track(y[0]).midi.dropFirst(60).prefix(200).filter { $0 > 0 }.sorted()
                if f.count > 40 { var d = (f[f.count / 2] - Float(p.center)) * 100; d -= (d / 1200).rounded() * 1200; cents = String(format: "%5.0f", d) }
            }
            let late = x[0].count > 288000 ? x[0][288000...].prefix(4800).map(abs).max()! : 0
            o[i] = p.category.padding(toLength: 10, withPad: " ", startingAt: 0) + p.name.padding(toLength: 22, withPad: " ", startingAt: 0) + db(peak) + String(format: "%7.1f LUFS", loud.integrated) + cents + " ct  tail" + db(late) + String(format: "  %4.0f ms", ms)
        }
    }
    lines.forEach { print($0) }
case "starters":
    let dir = URL(fileURLWithPath: args.dropFirst().first ?? "renders"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let list = Starter.all.filter { $0.name != "Empty" }
    var lines = [String](repeating: "", count: list.count)
    lines.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let t0 = Date(), s = Library.song(list[i]), x = Exporter.render(s, store: AudioStore()), el = Date().timeIntervalSince(t0), secs = Double(x[0].count) / engineRate, m = Exporter.measure(x)
            try? AudioFiles.write(x, to: dir.appendingPathComponent(s.name + ".wav"), format: .wav24)
            o[i] = s.name.padding(toLength: 16, withPad: " ", startingAt: 0) + String(format: "%6.1f s  %6.1f LUFS  peak %5.1f dB  %5.1f× real time", secs, m.integrated, m.peak, secs / el)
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
            let s = Library.song(list[i]), sc = PlayScope.section(s.sections[1].id, use: nil), st = AudioStore(), full = Exporter.render(s, store: st, scope: sc, tail: 0)
            var line = list[i].name + String(format: "  mix %.1f LUFS", Exporter.measure(full).integrated)
            let bands = VoiceAnalysis.bands(full[0]); line += String(format: "  <120 %.0f  <500 %.0f  <2k %.0f  <8k %.0f  >8k %.0f\n", bands[0], bands[1], bands[2], bands[3], bands[4])
            for t in s.tracks where t.sound != nil { line += "    " + t.name.padding(toLength: 18, withPad: " ", startingAt: 0) + String(format: "%6.1f\n", Exporter.measure(Exporter.render(s, store: st, scope: sc, stem: t.id, tail: 0)).integrated) }
            o[i] = line
        }
    }
    lines.forEach { print($0, terminator: "") }
case "measure":
    // Renders a song from disk: loudness of the whole, of every section, and of each track inside it. A second path saves the audio.
    let args = Array(args); guard args.count > 1 else { print("measure <song.composr> [out.wav]"); break }
    let at = URL(fileURLWithPath: args[1]), s = try JSONDecoder().decode(Song.self, from: Data(contentsOf: at.appendingPathComponent("song.json"))), st = AudioStore(folder: at.appendingPathComponent("audio"))
    let whole = Exporter.render(s, store: st), m = Exporter.measure(whole), b = VoiceAnalysis.bands(whole[0])
    print(String(format: "%@: %.0f s, %.1f LUFS, peak %.1f dB   <120 %.0f  <500 %.0f  <2k %.0f  <8k %.0f  >8k %.0f", s.name, Double(whole[0].count) / engineRate, m.integrated, m.peak, b[0], b[1], b[2], b[3], b[4]))
    if args.count > 2 { try AudioFiles.write(whole, to: URL(fileURLWithPath: args[2]), format: .wav24) }
    let jobs = s.sections.flatMap { x in [(x, Track?.none)] + s.tracks.filter { $0.sound != nil && x.parts[$0.id]?.isEmpty == false }.map { (x, $0) } }
    var lines = [String](repeating: "", count: jobs.count)
    lines.withUnsafeMutableBufferPointer { p in nonisolated(unsafe) let o = p; DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
        let (x, t) = jobs[i], y = Exporter.measure(Exporter.render(s, store: st, scope: .section(x.id, use: nil), stem: t?.id, tail: 0)); o[i] = (t == nil ? x.name : "    " + t!.name).padding(toLength: 24, withPad: " ", startingAt: 0) + String(format: "%6.1f LUFS  peak %.1f", y.integrated, y.peak) } }
    lines.forEach { print($0) }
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
        default: return c == "Pads" || c == "Strings" || c == "Voices" ? -26 : t.name == "Arp" || t.name == "Guitar" || t.name == "Rhythm guitar 2" ? -26 : -22
        }
    }
    var out: [String] = [String](repeating: "", count: list.count)
    out.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let s = Library.song(list[i]), sc = PlayScope.section(s.sections[1].id, use: nil), st = AudioStore()
            for t in s.tracks where t.sound != nil {
                let m = Exporter.measure(Exporter.render(s, store: st, scope: sc, stem: t.id, tail: 0)).integrated
                o[i] += "        \"\(list[i].name)/\(t.name)\": \(String(format: "%.1f", max(-40, min(9, t.volume + role(t) - m)))),\n"
            }
        }
    }
    try "// Generated by `composr-cli balance`: starter fader positions from measured loudness.\nenum StarterLevels {\n    static let db: [String: Double] = [\n\(out.joined())    ]\n}\n".write(toFile: "Sources/ComposrCore/StarterLevels.swift", atomically: true, encoding: .utf8)
case "demo-takes":
    // A song with three loose, out-of-tune takes on an audio track, for trying the take and tuning editors.
    let url = URL(fileURLWithPath: args.last!), st = try ProjectStore(url: url)
    var s = Library.song(Starter.all.first { $0.name == "Piano ballad" }!, named: "Takes demo")
    var takes: [Take] = []
    for k in 0..<3 {
        var v = Song(name: "v", tempo: s.tempo, key: s.key); let off = [0.35, -0.3, 0.2][k]
        let r = Rhythm(name: "r", length: 16, hits: [0.0, 2.05, 3.1, 4.0, 6.1, 8.05, 9.96, 11.1, 12.0, 14.1].enumerated().map { Hit(max(0, $1 + Double(($0 * 7 + k * 3) % 5) * 0.03 - 0.06), velocity: 0.8) })
        guard case .success(let n) = NoteText.parse("c4 f4 g4 a4 g4 f4 d4 f4 g4 c4", chord: nil) else { break }
        v.rhythms = [r]; v.tracks = [Track(id: "v", name: "v", kind: .instrument, sound: Sound(preset: "Solo Violin", params: ["aFine": off * 100, "ampA": 0.05])), Track(id: Song.masterID, name: "M", kind: .master)]
        var sec = Section(name: "a", bars: 4); sec.parts["v"] = Part(lanes: [Lane(steps: n, rhythm: r.id, articulation: Articulation(.short, amount: 0.9), follow: .off)]); v.sections = [sec]; v.arrangement = [SectionUse(section: sec.id)]
        let x = Exporter.render(v, store: AudioStore(), tail: 0)[0], id = newID()
        try AudioFiles.write([x], to: st.audio.appendingPathComponent(id + ".wav")); s.files.append(AudioFile(id: id, name: "take", seconds: Double(x.count) / engineRate, channels: 1)); takes.append(Take(name: "Take \(k + 1)", file: id, offset: 0))
    }
    let t = Track(name: "Voice", kind: .audio, color: 6, volume: -6, sends: ["reverb": -18] as [ID: Double]); s.tracks.insert(t, at: 0)
    var clip = AudioClip(name: "Voice", start: 0, length: 16, takes: takes, tempo: s.tempo, stretch: .voice); clip.choose(take: takes[0].id, from: 4, to: 9)
    s.sections[0].parts[t.id] = Part(feel: "straight", clips: [clip])
    var h = History(); try h.commit(s, message: "Started"); try st.save(s, h); print("made", url.lastPathComponent)
case "pack":
    // Builds instrument packs from raw recordings: composr-cli pack <folder with manifest.tsv and raw/> [pack…]
    let base = URL(fileURLWithPath: args.dropFirst().first!), only = Set(args.dropFirst(2)), out = URL(fileURLWithPath: "Resources/Packs")
    let rows = try String(contentsOf: base.appendingPathComponent("manifest.tsv"), encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
    // pack: seconds kept, sustained, layers, mono
    let plan: [(String, Double, Bool, Int, Bool)] = [("grand", 7, false, 4, false), ("upright", 6, false, 2, false), ("rhodes", 5, false, 4, false), ("fingerbass", 5, false, 1, true), ("pickbass", 5, false, 1, true), ("nylon", 5, false, 1, true), ("steel", 3, false, 2, true), ("electric", 5, false, 1, true), ("ukulele", 3, false, 1, true),
        ("violins", 4, true, 2, false), ("violas", 4, true, 2, false), ("cellos", 4, true, 2, false), ("basses", 4, true, 2, false), ("violin", 4, true, 2, false), ("spic_violins", 0.9, false, 2, false), ("spic_violas", 0.9, false, 2, false), ("spic_cellos", 0.9, false, 2, false), ("pizz_violins", 1.6, false, 2, false), ("pizz_cellos", 2, false, 2, false), ("doublebass", 3, false, 2, true),
        ("horn", 4, true, 3, false), ("trumpet", 3.5, true, 2, false), ("trombone", 4, true, 2, false), ("tuba", 4, true, 2, false), ("flute", 4, true, 1, false), ("oboe", 4, true, 2, false), ("clarinet", 4, true, 2, false), ("bassoon", 4, true, 2, false), ("piccolo", 4, true, 1, false), ("altosax", 3.5, true, 2, true), ("tenorsax", 3.5, true, 2, true),
        ("harp", 5, false, 1, false), ("glock", 4, false, 1, false), ("marimba", 2.5, false, 1, false), ("xylo", 1.5, false, 1, false), ("kit", 3, false, 6, false)]
    for p in plan where only.isEmpty || only.contains(p.0) { print(try PackBuilder.build(manifest: rows.filter { $0[0] == p.0 || p.0 == "kit" && $0[0].hasPrefix("kit_") }, raw: base.appendingPathComponent("raw"), pack: p.0, to: out, seconds: p.1, sustain: p.2, layers: p.3, mono: p.4)); fflush(stdout) }
case "dump":
    // The last moments of a sound, to see why it isn't silent.
    let p = Library.preset(args.last!), x = Exporter.render(soloSong(p, p.center), store: AudioStore(), tail: 14)[0]
    for k in stride(from: 0, to: x.count, by: 48000) { let q = x[k..<min(x.count, k + 2400)]; print(k / 48000, q.max()!, q.min()!) }
case "calibrate":
    // Rewrites the loudness trims from measurements. Run until the changes settle.
    let list = Library.presets
    var t = [Double](repeating: 0, count: list.count)
    t.withUnsafeMutableBufferPointer { b in
        nonisolated(unsafe) let o = b
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let p = list[i], x = Exporter.render(soloSong(p, p.isDrums ? 36 : p.center), store: AudioStore(), tail: 1), peak = Exporter.measure(x).peak
            var loud = -120.0   // loudest 400 ms
            for k in stride(from: 0, to: x[0].count - 19200, by: 4800) { loud = max(loud, Exporter.measure(x.map { Array($0[k..<k + 19200]) }).integrated) }
            let want = p.isDrums ? -3 - peak : p.category == "Textures" ? min(-22 - loud, -8 - peak) : min((p.category == "Bass" ? -14 : -17) - loud, -5 - peak)
            o[i] = max(-22, min(14, Library.trim(p.name) + want))
        }
    }
    let body = zip(list, t).map { "        \"\($0.name)\": \(String(format: "%.1f", $1))," }.joined(separator: "\n")
    try "// Generated by `composr-cli calibrate`: decibels that bring each sound to a common loudness.\nenum Trims {\n    static let db: [String: Double] = [\n\(body)\n    ]\n}\n".write(toFile: "Sources/ComposrEngine/Trims.swift", atomically: true, encoding: .utf8)
    print("largest change", zip(list, t).map { abs($1 - Library.trim($0.name)) }.max()!)
default:
    print("usage: composr-cli sounds [category] | starters [folder]\n\(Library.presets.count) sounds, \(EffectKind.all.count) effects, \(RhythmLibrary.all.count) rhythms, \(Starter.all.count) starting points")
}
