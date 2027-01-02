import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// Bringing sound files into a song: whole folders as drum kits, loops in the song's own tempo and key, single hits as channels.
extension AppModel {
    /// Your folders, and what Logic Pro and GarageBand have already put on this Mac.
    var sampleRoots: [String] {
        (AppModel.hasSamples ? [AppModel.mySamples.path] : []) + browser.folders
            + (browser.hidesMac ? [] : SampleIndex.onThisMac.map(\.path))
    }

    /// A MIDI file becomes a pattern with a channel for each of its parts. Into an empty song it brings its tempo and time signature too.
    func importMIDI(_ u: URL, at: Double? = nil) {
        guard let m = (try? Data(contentsOf: u)).flatMap(MIDIFile.read) else {
            notice = "\(u.lastPathComponent) has no notes that can be read."
            return
        }
        let name = u.deletingPathExtension().lastPathComponent
        let first = isBlank
        // The sound families every MIDI file counts on, in their fixed order.
        let groups = [
            "Keys", "Mallets", "Organs", "Guitars", "Bass", "Strings", "Strings", "Brass", "Winds", "Winds", "Leads", "Pads", "Textures",
            "World", "Mallets", "Textures",
        ]
        edit(label: "Import \(name)") { s in
            if first {
                if let t = m.tempo { s.tempo = min(300, max(20, t)) }
                if let q = m.meter { s.setMeter(q.top, q.bottom) }
            }
            let bar = s.barLength
            let bars = min(1024, max(1, Int((m.length / bar - 0.02).rounded(.up))))
            let len = Double(bars) * bar
            var x = SongSection(name: name, bars: bars, color: s.sections.count)
            var used = Set(s.tracks.map { $0.name.lowercased() })
            for p in m.parts {
                let sound =
                    p.drums
                    ? Library.preset("Studio Kit")
                    : p.program < 8
                        ? Library.preset("Grand Piano")
                        : Library.presets.first { $0.category == groups[p.program / 8] } ?? Library.preset("Grand Piano")
                var title = p.name
                var k = 2
                while used.contains(title.lowercased()) {
                    title = "\(p.name) \(k)"
                    k += 1
                }
                used.insert(title.lowercased())
                var t = Track(
                    name: title, kind: p.drums ? .drums : .instrument, color: s.tracks.count % 10, sound: Sound(preset: sound.name),
                    volume: -8)
                t.effects = freshEffects(sound)
                if !p.drums, s.track("reverb") != nil { t.sends = ["reverb": -20] }
                s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count)
                var part = Part(feel: "straight")
                if p.drums {
                    for (pad, hits) in Dictionary(grouping: p.notes, by: { MIDITarget.pad($0.pitch) }).sorted(by: { a, b in
                        (DrumKit.slots.firstIndex { $0.0 == a.key } ?? 99) < (DrumKit.slots.firstIndex { $0.0 == b.key } ?? 99)
                    }) {
                        let n = DrumKit.slots.first { $0.0 == pad }?.1 ?? "Pad"
                        let r = Rhythm(
                            name: n, length: len, grid: 0.25,
                            hits: hits.filter { $0.start < len - 0.01 }.map { Hit($0.start, velocity: $0.velocity, exact: true) })
                        s.rhythms.append(r)
                        part.lanes.append(
                            Lane(name: n, steps: [NoteStep([pad])], rhythm: r.id, articulation: Articulation(.ring), follow: .off))
                    }
                } else {
                    let l = Lane(name: title, rhythm: "", articulation: Articulation(.legato), follow: .off)
                    let (l2, r) = NoteEdit.write(
                        p.notes.map {
                            GridNote(
                                lane: l.id, time: $0.start, pitch: $0.pitch, velocity: $0.velocity, length: $0.length, exact: true,
                                lyric: $0.lyric)
                        }, to: l, in: SectionContext(chords: [], length: len, bar: bar, tempo: s.tempo, key: s.key), grid: 0.25)
                    for c in p.controls { part.setControl(c) }
                    s.rhythms.append(r)
                    part.lanes = [l2]
                }
                x.parts[t.id] = part
            }
            s.pin()
            s.sections.append(x)
            if first { s.arrangement = [] }
            s.arrangement.append(SectionUse(id: "midi" + x.id, section: x.id, at: at ?? s.totalBeats))
            if first {
                if m.keys.isEmpty, let k = Balancer.key(s) { s.key = k }
                s.frame(from: m)
            }
        }
        if let u = song.arrangement.last { open(region: u.id) }
        screen = .song
        tab = .notes
        pane = isDrums ? .steps : .roll
    }

    /// Does the obvious thing with a file or folder.
    func use(sample u: URL) {
        var d: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &d) else { return }
        if d.boolValue {
            if !use(kit: u) { notice = "\(u.lastPathComponent) doesn’t look like a drum kit: it needs files named like Kick and Snare." }
            return
        }
        if MIDIFile.isMIDI(u) {
            importMIDI(u)
            return
        }
        let t = SampleTags.read(u)
        if t.isLoop { addLoop(u, t) } else { addSample(u) }
    }

    /// Copies a sound file into the song. Returns nil, and says why, if it can't be read.
    func bring(_ u: URL, seconds: Double = 600) -> (file: AudioFile, channels: [[Float]])? {
        guard let folder = store?.audio else { return nil }
        do {
            let r = try AudioFiles.read(u)
            let id = newID()
            let cut = r.channels.map { Array($0.prefix(Int(seconds * engineRate))) }
            try AudioFiles.write(cut, to: folder.appendingPathComponent(id + ".wav"))
            engine.store.insert(id, cut)
            return (
                AudioFile(
                    id: id, name: u.deletingPathExtension().lastPathComponent, seconds: Double(cut[0].count) / engineRate,
                    channels: cut.count), cut
            )
        } catch {
            notice = "Couldn’t use \(u.lastPathComponent): \(error.localizedDescription)"
            return nil
        }
    }

    /// Plays the drums with a folder's sounds. Like picking another kit, it changes the kit that's there and keeps the beat.
    @discardableResult func use(kit u: URL, on id: ID? = nil) -> Bool {
        guard let k = SampleKit(u) else { return false }
        let got = k.pads.sorted { $0.key < $1.key }.compactMap { p, f in bring(f, seconds: 6).map { (p, $0.file) } }
        guard !got.isEmpty else { return false }
        let t =
            id.flatMap { song.track($0) }
            ?? (isDrums && track?.sound?.sampler == nil ? track : song.parts.first { $0.kind == .drums && $0.sound?.sampler == nil })
        asOne("Use \(k.name)") {
            if t == nil { addSound(Library.preset("Trap Kit")) } else if trackID != t!.id { trackID = t!.id }
            editTrack { x in
                let was = x.name
                let own =
                    x.sound.map { $0.preset == was || $0.pads?.isEmpty == false && !["drums", "beat"].contains(was.lowercased()) } ?? true
                // Drums the folder doesn't have stay the ones that were there.
                x.take(x.sound.map { Library.preset($0.preset) }.flatMap { $0.isDrums ? $0 : nil } ?? Library.preset("Trap Kit"))
                // Spread a little across the stereo field, the way a kit stands in a room.
                x.sound?.pads = Dictionary(uniqueKeysWithValues: got.map { ($0.0, $0.1.id) })
                for (p, _) in got {
                    x.sound?.params["p\(p).level"] = SampleKit.level(p)
                    if let side = [
                        42: 0.12, 46: 0.12, 44: 0.12, 70: -0.35, 54: 0.35, 63: -0.3, 64: 0.3, 41: 0.25, 48: -0.25, 49: -0.2, 51: 0.25,
                        37: -0.1, 56: 0.2, 75: 0.3,
                    ][p] {
                        x.sound?.params["p\(p).pan"] = side
                    }
                }
                x.name = own ? k.name : was
            }
            edit { $0.files += got.map(\.1) }
        }
        pane = .steps
        if !playing, let t = trackID {
            Task {
                engine.flush()
                for p in [36, 38, 42] {
                    engine.audition(t, p, 0.9)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }
        return true
    }

    private func hasClips(_ t: ID) -> Bool { song.sections.contains { $0.parts[t]?.clips.isEmpty == false } }
    /// Cuts a recording at its hits and lays the pieces out on the keys from C2 up.
    func chop(_ u: URL) {
        guard let (f, _) = bring(u, seconds: 60) else { return }
        asOne("Chop \(f.name)") {
            edit { $0.files.append(f) }
            sampler(f, chop: true)
        }
    }

    /// The chords of a loop once it's bent to a song, two for each bar. Empty where it plays none.
    nonisolated static func chords(_ x: [[Float]], _ tags: SampleTags, _ fit: LoopFit, bar: Double) -> [Chord?] {
        let n = max(1, Int((fit.beats / bar).rounded()))
        guard tags.family != "Drums", tags.family != "Percussion", tags.tonic != nil, abs(Double(n) * bar - fit.beats) < 0.01 else {
            return []
        }
        return VoiceAnalysis.chords(x, barSeconds: bar * 30 / fit.tempo, bars: n * 2, key: tags.key).map { $0?.transposed(fit.semitones) }
    }
    /// Which bars of a loop play nothing, counted from 1. Its chords are "unclear" there, and a whole song was once built on one that's silent nearly half the time.
    nonisolated static func silent(_ x: [[Float]], _ fit: LoopFit, bar: Double) -> [Int] {
        let n = max(1, Int((fit.beats / bar).rounded()))
        let q = Gaps.quiet(x, each: 60 / fit.tempo, count: Int((Double(n) * bar).rounded()))
        let per = max(1, Int(bar.rounded()))
        // A bar counts as silent when three quarters of its beats are.
        return (0..<n).filter { b in
            let beats = q[min(q.count, b * per)..<min(q.count, (b + 1) * per)]
            return !beats.isEmpty && beats.filter { $0 }.count * 4 >= beats.count * 3
        }.map { $0 + 1 }
    }
    nonisolated static func written(_ c: [Chord?], flats: Bool, silent: [Int] = []) -> String {
        stride(from: 0, to: c.count - 1, by: 2).map { k in
            if silent.contains(k / 2 + 1) { return "silent" }
            let two = [c[k], c[k + 1]].map { $0?.symbol(flats: flats) ?? "unclear" }
            return two[0] == two[1] || two[1] == "unclear" ? two[0] : two.joined(separator: " ")
        }.joined(separator: " | ")
    }
    /// What a loop would play in this song, without putting it there.
    nonisolated static func about(_ e: SampleIndex.Entry, tempo: Double, key: Key, bar: Double) -> String {
        guard let x = try? AudioFiles.read(e.url).channels else { return "- \(e.name): can't be read" }
        let fit = LoopFit(e.tags, tempo: tempo, key: key)
        let c = chords(x, e.tags, fit, bar: bar)
        let gone = e.kind == .loop ? silent(x, fit, bar: bar) : []
        return
            "- \(e.name): \(e.kind == .loop ? "\(Notation.short(fit.beats / bar, 2)) bars; " : "")\(SampleWords.fit(e, tempo: tempo, key: key))"
            + (c.contains { $0 != nil }
                ? "; chords here: \(written(c, flats: key.prefersFlats, silent: gone))" : c.isEmpty ? "" : "; no clear chords")
            + (gone.isEmpty ? "" : "; NOTHING PLAYS in bar\(gone.count == 1 ? "" : "s") \(Gaps.told(gone))\(SampleWords.holes(gone.count, of: Int((fit.beats / bar).rounded())))")
    }
    /// Puts a loop on a track of its own, from the bar the playhead is in. It takes the song's tempo and key; in a song with nothing in it yet, the song takes the loop's.
    /// - Returns: what happened, in words.
    @discardableResult func addLoop(_ u: URL, _ tags: SampleTags, leads: Bool? = nil) -> String? {
        guard let sound = try? AudioFiles.read(u) else {
            notice = "Couldn’t read \(u.lastPathComponent)."
            return nil
        }
        let name = u.deletingPathExtension().lastPathComponent
        let leads = leads ?? isBlank
        let tempo = leads ? (tags.bpm ?? song.tempo).rounded() : song.tempo
        let key = leads ? tags.key ?? song.key : song.key
        let fit = LoopFit(tags, tempo: tempo, key: key)
        let bar = song.barLength
        let at = barAtHead
        // Hearing the loop's chords lets the bass and everything after it fit.
        let heard = AppModel.chords(sound.channels, tags, fit, bar: bar)
        asOne("Add \(name)") {
            if leads {
                edit {
                    $0.tempo = tempo
                    $0.key = key
                }
            }
            drop(u, at: at, on: track?.kind == .audio && section == nil ? trackID : nil)
            if let p = useID.flatMap({ song.region($0) }), song.chords(from: p.start, to: p.end).isEmpty,
                heard.contains(where: { $0 != nil })
            {
                var c: [ChordEvent] = []
                for (k, x) in heard.enumerated() {
                    if let x, c.last?.chord != x { c.append(ChordEvent(beat: Double(k) * bar / 2, chord: x)) }
                }
                edit { $0.setHarmony(c, from: p.start, to: p.end) }
            }
        }
        if leads { notice = "The song is now at \(Notation.short(tempo)) bpm\(tags.key == nil ? "" : " in \(key.name)"), like the loop." }
        let gone = AppModel.silent(sound.channels, fit, bar: bar)
        let bars = AppModel.written(heard, flats: key.prefersFlats, silent: gone)
        return "\(name): \(Notation.short(fit.beats / bar, 2)) bars from bar \(Int(song.bar(at) + 0.001))"
            + (abs(fit.speed - 1) > 0.004
                ? ", played at \(Int((fit.speed * 100).rounded()))% speed to fit \(Notation.short(tempo)) bpm" : ", at its own speed")
            + (fit.semitones == 0
                ? tags.tonic == nil ? "" : ", already in key"
                : ", moved \(fit.semitones > 0 ? "up" : "down") \(abs(fit.semitones)) semitones into \(key.name)")
            + (heard.contains { $0 != nil }
                ? ". Its chords, bar by bar: \(bars). Keep the bass on these roots"
                : heard.isEmpty
                    ? "" : ". Its chords aren’t clear, so keep the bass on \(printed(Pitch.className(key.tonic, flats: key.prefersFlats)))")
            + (gone.isEmpty
                ? ""
                : ". Nothing plays in its bar\(gone.count == 1 ? "" : "s") \(Gaps.told(gone))\(SampleWords.holes(gone.count, of: Int((fit.beats / bar).rounded())))")
    }
}

/// What a file is, in small type beside its name.
@MainActor enum SampleInfo {
    private static var known: [URL: String] = [:]
    static func line(_ u: URL) -> String {
        if let k = known[u] { return k }
        let t = SampleTags.read(u)
        let s =
            t.isLoop
            ? [t.bpm.map { "\(Int($0.rounded()))" }, t.tonic.map { printed(Pitch.className($0)) + (t.minor == true ? "m" : "") }].compactMap
            { $0 }
            .joined(separator: " · ") : ""
        if known.count > 8000 { known = [:] }
        known[u] = s
        return s
    }
}
