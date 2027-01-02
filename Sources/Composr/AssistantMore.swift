import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference

/// What reaches past the song itself: samples on disk, the transport, what's on screen, versions and the app's own settings.
extension Assistant {
    private func track(_ a: JSON) throws -> Track { try app.song.find(track: a["track"].text, focus, any: true) }
    /// By its name, or the way list writes it, with the date behind it. Several versions can share a name; the newest is meant then.
    private func version(_ n: String) throws -> Commit {
        if n.isEmpty {
            throw AssistError(
                "Say which version. Versions, newest first: \(app.history.log.prefix(20).map(listed).joined(separator: "; ")).")
        }
        if let c = app.history.log.first(where: { listed($0).lowercased() == n.lowercased() }) { return c }
        guard
            let c = app.history.log.first(where: { $0.message.lowercased() == n.lowercased() })
                ?? app.history.log.first(where: { $0.message.lowercased().contains(n.lowercased()) })
        else {
            throw AssistError(
                "There's no version called \"\(n)\". Versions, newest first: \(app.history.log.prefix(20).map(listed).joined(separator: "; "))."
            )
        }
        return c
    }
    private func listed(_ c: Commit) -> String { "\(c.message) (\(c.date.formatted(date: .abbreviated, time: .shortened)))" }

    func samples(_ a: JSON, _ who: String) async throws -> String {
        let b = app.browser
        let q = a["query"].text ?? ""
        switch a["action"].text {
        case "folders":
            return b.folders.isEmpty
                ? "The musician hasn't added any sample folders yet. They can do that in the browser, or name a folder for you to add."
                : b.folders.joined(separator: "\n")
        case "add_folder", "remove_folder":
            guard let p = a["path"].text.map({ ($0 as NSString).expandingTildeInPath }) else { throw AssistError("Which folder?") }
            if a["action"].text == "remove_folder" {
                b.folders.removeAll { $0 == p }
                return "Removed from the browser. The files are untouched."
            }
            var d: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p, isDirectory: &d), d.boolValue else {
                throw AssistError("There's no folder at \(p).")
            }
            if !b.folders.contains(p) { b.folders.append(p) }
            return "Added \(p) to the browser."
        case "save":
            guard app.isOpen else { throw AssistError("No song is open.") }
            // A region is meant by its track and a bar inside it.
            let t = try a["track"].text.map { _ in try track(a) } ?? app.track ?? { throw AssistError("Say which track.") }()
            let all = app.song.regions(on: t.id)
            let b = a["bar"].number.map { app.song.beat(bar: $0) }
            guard
                let q = b.map({ b in all.first { $0.start <= b + 0.01 && $0.end > b + 0.01 } }) ?? all.first(where: {
                    $0.use.id == app.useID
                }) ?? (all.count == 1 ? all[0] : nil)
            else {
                throw AssistError(
                    "Say which region of \(t.name), with bar. It has regions at bars \(all.map { "\(Int(app.song.bar($0.start) + 0.001))" }.joined(separator: ", "))."
                )
            }
            app.notice = nil
            guard let u = await app.saveSample(block: q.use.id, named: a["name"].text ?? t.name) else {
                throw AssistError(app.notice ?? "That couldn't be saved.")
            }
            return
                "Saved as the sample \"\(u.deletingPathExtension().lastPathComponent)\". It's under My Samples in the browser, for every song."
        case "find":
            let roots = app.sampleRoots
            guard !roots.isEmpty else { throw AssistError("There are no sample folders yet. Ask the musician where their samples are.") }
            let kind = a["kind"].text.flatMap(SampleIndex.Kind.init)
            let tempo = a["tempo"].number ?? (app.isOpen ? app.song.tempo : nil)
            let key = a["key"].text.flatMap(Key.parse) ?? (app.isOpen ? app.song.key : nil)
            let like = target
            return await Task.detached {
                var hit = SampleIndex.shared.search(q, kind: kind, tempo: tempo, key: key, roots)
                var by: String?
                // After listening to a song, what sounds like it comes first. A loop used to be chosen for being in the right key.
                if let like, let t = like.tune, let near = Alike.sorted(hit, by: t, tempo: tempo ?? like.tempo ?? 120, key: key) {
                    hit = near
                    by = like.name
                }
                // A song that was listened to isn't a sample, but this is where somebody looks for it.
                if hit.isEmpty, let h = References.stored(q) {
                    return
                        "No sample is called \"\(q)\", but \(h.name) was listened to as a reference song. Read it with reference and stored true. Its recording isn't kept; samples with action song brings it in."
                }
                // What's mostly silence is said here already: by length, key and tags it looks like any other loop.
                let first = hit.filter { $0.kind == .loop }.prefix(40).map(\.url)
                let gaps = Dictionary(zip(first, parallel(first, Alike.empty))) { a, _ in a }
                return SampleWords.list(
                    hit, q, kind, tempo: tempo, key: key, all: SampleIndex.shared.entries(roots), like: by, silent: gaps)
            }.value
        case "hear":
            let names = a["paths"].list?.compactMap(\.text) ?? a["path"].text.map { [$0] } ?? []
            guard (1...12).contains(names.count) else { throw AssistError("Say which, in paths: up to 12 names as find gives them.") }
            var urls: [URL] = []
            for n in names { urls.append(try await file(n)) }
            let roots = app.sampleRoots
            let tempo = a["tempo"].number.map { max(20, min(300, $0)) } ?? (app.isOpen ? app.song.tempo : 120)
            let key = a["key"].text.flatMap(Key.parse) ?? (app.isOpen ? app.song.key : Key(0, .minor))
            let bar = app.isOpen ? app.song.barLength : 4
            return await Task.detached { [urls] in
                let all = SampleIndex.shared.entries(roots)
                return "At \(Notation.short(tempo)) bpm in \(key.name). Nothing was put into the song:\n"
                    + urls.map { u in
                        all.first { $0.url == u }.map { AppModel.about($0, tempo: tempo, key: key, bar: bar) }
                            ?? "- \(u.lastPathComponent): not in the sample folders, so there's nothing on file about it"
                    }.joined(separator: "\n")
            }.value
        case "use":
            guard app.isOpen else { throw AssistError("No song is open.") }
            let p = try await file(a["path"].text ?? "")
            let kit = SampleKit(p)
            let midi = MIDIFile.isMIDI(p)
            guard kit != nil || midi || SampleFile.types.contains(p.pathExtension.lowercased()) else {
                throw AssistError("That isn't a sound file, a MIDI file or a folder with a drum kit.")
            }
            try await quiet()
            let was = (app.trackID, app.laneID, app.pane, app.useID)
            let old = app.song
            let n = app.stepMark
            let name = p.deletingPathExtension().lastPathComponent
            let how = midi ? "midi" : a["as"].text ?? (kit != nil ? "kit" : SampleTags.read(p).isLoop ? "loop" : "channel")
            app.notice = nil
            if ["loop", "chops", "channel", "instrument"].contains(how), let no = extra(a, who, app.song, app.isBlank, plus: name) {
                throw AssistError("Nothing was changed yet. " + no)
            }
            var said = ""
            switch how {
            case "kit":
                guard let kit else { throw AssistError("\(name) isn't a folder of drums. Look for one with find and kind kit.") }
                let on = try a["track"].text.map { _ in try track(a) }
                if let on, on.kind != .drums { throw AssistError("\(on.name) isn't a drum track.") }
                app.use(kit: p, on: on?.id)
                said =
                    "\(app.track?.name ?? "Drums") now plays the real \(kit.name) sounds: \(kit.pads.keys.sorted().compactMap { k in DrumKit.slots.first { $0.0 == k }?.1 }.joined(separator: ", ")). The beat stays."
                    + (kit.spare.isEmpty
                        ? ""
                        : " Other hits in it, for as: drum: \(kit.spare.prefix(14).map { $0.deletingPathExtension().lastPathComponent }.joined(separator: "; ")).")
                    + (kit.subs.first.map { " Its own 808, for as: instrument: \($0.deletingPathExtension().lastPathComponent)." } ?? "")
            case "midi":
                app.importMIDI(p)
                said =
                    "\(name) is in the song now, with a track for each part: \(app.section.map { x in app.song.parts.filter { x.parts[$0.id] != nil }.map(\.name).joined(separator: ", ") } ?? "")."
            case "loop":
                let t = SampleTags.read(p)
                guard t.isLoop else {
                    throw AssistError(
                        "\(name) isn't a loop: it doesn't say how many beats it has. Use it as a track, an instrument or a recording.")
                }
                if let b = a["bar"].number { app.seek(app.song.beat(bar: max(1, b))) }
                said =
                    app.addLoop(p, t, leads: a["song_follows"].bool ?? false).map {
                        "\($0). It's on the track \(app.track?.name ?? name)."
                    } ?? ""
            case "chops":
                app.chop(p)
                let n = app.track?.sound?.sampler?.slices.count ?? 0
                said =
                    "\(app.track?.name ?? name) plays \(n) slices on the keys from C2 up, in the order they come in the recording. Write notes for them; eight are there to start with."
            case "channel":
                app.addSample(p)
                said = "\(name) is a new track of steps, called \(app.track?.name ?? name). Write its steps with the hits op."
            case "instrument" where a["paths"].list?.isEmpty == false:
                var all = [p]
                for q in a["paths"].list ?? [] { all.append(try await file(q.text ?? "")) }
                app.instrument(from: all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
                let z = app.track?.sound?.sampler?.zones ?? []
                said =
                    "\(app.track?.name ?? name) is one instrument made of \(z.count) recordings: \(Describe.zones(z, app.song)). Write notes for it."
            case "instrument":
                app.addSample(p)
                if let t = app.trackID { app.playOnKeys(t) }
                let m = app.track?.sound?.sampler
                said =
                    "\(app.track?.name ?? name) plays the sample at any pitch, in tune. Its own note is \(Pitch.name(m?.root ?? 60, flats: app.song.key.prefersFlats)). Write notes for it."
            case "drum":
                let t = try track(a)
                guard t.kind == .drums, t.sound?.sampler == nil else { throw AssistError("\(t.name) isn't a drum kit.") }
                let d = try Notation.drum(a["drum"].text ?? "", in: app.section?.parts[t.id])
                app.trackID = t.id
                app.usePad(p, d.pitch, d.name)
                said = "\(d.name) on \(t.name) now plays \(name)."
            case "recording", "playlist":
                if let b = a["bar"].number { guard (1...2000).contains(b) else { throw AssistError("\"bar\" goes from 1 to 2000.") } }
                let at = a["bar"].number.map { app.song.beat(bar: $0) } ?? app.barAtHead
                let on = try a["track"].text.map { _ in try track(a) }
                if let on, on.kind != .audio {
                    throw AssistError("\(on.name) plays notes. Recordings go on a track for recordings, or leave track out for a new one.")
                }
                app.drop(p, at: at, on: on?.id)
                said = "\(name) is on the track \(app.track?.name ?? name) from bar \(Int(app.song.bar(at) + 0.001))."
            default: throw AssistError("\"as\" is kit, loop, chops, channel, instrument, drum or recording.")
            }
            guard app.song != old else { throw AssistError(app.notice ?? "That file couldn't be used.") }
            app.markSteps(from: n, by: who, label: "Added \(name)")
            wrote(who, "Added \(name)", old, app.song)
            // What the musician was looking at stays where it was.
            app.useID = was.3
            if let t = was.0, app.song.track(t) != nil {
                app.trackID = t
                app.laneID = was.1
            }
            app.pane = was.2
            return said
        case "song":
            guard app.isOpen else { throw AssistError("No song is open.") }
            let what = a["name"].text ?? a["path"].text ?? q
            guard !what.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw AssistError("Which song? Give its name and who made it, in name.")
            }
            if let b = a["bar"].number { guard (1...2000).contains(b) else { throw AssistError("\"bar\" goes from 1 to 2000.") } }
            let parts = try SongParts(a["parts"].list?.compactMap(\.text) ?? a["parts"].text.map { [$0] } ?? [])
            if let no = extra(a, who, app.song, app.isBlank, plus: "the recording of \(what)") {
                throw AssistError("Nothing was changed yet. " + no)
            }
            try await quiet()
            let was = (app.trackID, app.laneID, app.pane, app.useID)
            let old = app.song
            let n = app.stepMark
            let r: AppModel.Brought
            do {
                r = try await app.bring(
                    song: what, parts, at: app.song.beat(bar: a["bar"].number ?? 1), follow: a["song_follows"].bool,
                    counts: studied.counts ?? [:]
                ) { [weak self] w, p in self?.chat.step(w + "…" + (p > 0 ? " \(Int(p * 100))%" : "")) }
            } catch is CancellationError { throw AssistError("The musician stopped it, so nothing was added.") }
            app.markSteps(from: n, by: who, label: "Added \(r.title)")
            wrote(who, "Added \(r.title)", old, app.song)
            app.useID = was.3
            if let t = was.0, app.song.track(t) != nil {
                app.trackID = t
                app.laneID = was.1
            }
            app.pane = was.2
            return r.text
        case "split", "bounce", "to_notes":
            guard app.isOpen else { throw AssistError("No song is open.") }
            let t = try app.song.find(track: a["track"].text, focus)
            let all = app.song.regions(on: t.id)
            let r = try Changes.stretch(part: a["part"].text ?? a["pattern"].text, bars: a["bars"].text ?? a["bar"].text, app.song)
            let hit = all.filter { p in r.map { p.start < $0.to - 0.01 && p.end > $0.from + 0.01 } ?? true }
            guard let first = hit.first, let last = hit.last else { throw AssistError("There's nothing on \(t.name) there.") }
            let old = app.song
            let n = app.stepMark
            if a["action"].text == "bounce" {
                // A muted region once went along, and the new recording was silent there without a word.
                let hit = hit.filter { $0.use.muted != true }
                guard let first = hit.first, let last = hit.last else {
                    throw AssistError("What's on \(t.name) there is muted, so the new recording would be silent. Unmute it first.")
                }
                // Asked for a single bar, whole regions were bounced: 16 bars, and 32 the next time.
                let cut = r.map { a["bars"].text != nil && ($0.from > first.start + 0.01 || $0.to < last.end - 0.01) } ?? false
                let from = cut ? max(first.start, r!.from) : first.start
                let to = cut ? min(last.end, r!.to) : last.end
                let name = "\(t.name) Bounced"
                app.notice = nil
                guard
                    let job = app.bounce(
                        from, to, track: t.id, only: Set(hit.map(\.use.id)), effects: a["effects"].bool != false, name: name,
                        replace: false, mutes: !cut),
                    await job.value
                else { throw AssistError(app.notice ?? "It couldn't be bounced.") }
                app.markSteps(from: n, by: who, label: "Bounced \(t.name)")
                wrote(who, "Bounced \(t.name)", old, app.song, back: true)
                return
                    "\(t.name), bars \(Notation.short(app.song.bar(from), 2)) to \(Notation.short(app.song.bar(to), 2)), is a recording on \(app.track?.name ?? "a new track") now. "
                    + (cut
                        ? "The original goes on playing, so both are heard there until you move, change or mute one."
                        : "The original is still there and muted: unmute its region if both should be heard.")
            }
            guard t.kind == .audio else { throw AssistError("\(t.name) isn't a recording, so there's nothing to take apart.") }
            guard hit.count == 1 else {
                throw AssistError(
                    "Say which recording, with bar: \(hit.map { "\(Int(app.song.bar($0.start) + 0.001))" }.joined(separator: ", ")).")
            }
            if a["action"].text == "to_notes" {
                let kind = try a["as"].text.map { q in
                    guard let k = AudioToNotes.Kind(rawValue: q.lowercased()) else {
                        throw AssistError("For to_notes \"as\" is melody or drums. Leave it out to have it listen for what it is.")
                    }
                    return k
                }
                chat.step("Listening for notes…")
                let said = try await app.notes(from: first.use.id, as: kind)
                app.markSteps(from: n, by: who, label: "Notes from \(t.name)")
                wrote(who, "Notes from \(t.name)", old, app.song, back: true)
                return said + ", at the same place. The recording is muted. Read them with look, and give the track a fitting sound."
            }
            chat.step("Taking it apart…")
            let names: [String]
            do { names = try await app.split(recording: first.use.id) } catch is CancellationError {
                throw AssistError("The musician stopped it, so nothing was split.")
            }
            app.markSteps(from: n, by: who, label: "Split \(t.name)")
            wrote(who, "Split \(t.name)", old, app.song, back: true)
            return
                "\(t.name) is split into \(names.joined(separator: ", ")), each on its own track at the same place. The original is muted."
        default:
            throw AssistError("\"action\" is find, hear, use, song, save, split, bounce, to_notes, folders, add_folder or remove_folder.")
        }
    }

    /// A sample by its path, or by its name as find lists it.
    private func file(_ q: String) async throws -> URL {
        let x = (q as NSString).expandingTildeInPath
        if x.hasPrefix("/"), FileManager.default.fileExists(atPath: x) { return URL(fileURLWithPath: x) }
        if x.hasPrefix("/") { throw AssistError("There's no file at \(x).") }
        let roots = app.sampleRoots
        let n = q.lowercased()
        let all = await Task.detached { SampleIndex.shared.entries(roots) }.value
        let hit = all.filter { $0.name.lowercased() == n }
        let near = hit.isEmpty ? all.filter { $0.name.lowercased().contains(n) } : hit
        guard !q.isEmpty, let f = near.first(where: { $0.kind == .kit }) ?? near.first else {
            throw AssistError("There's no sample called \"\(q)\". Search with find, then use its exact name.")
        }
        guard hit.count > 0 || near.count == 1 else {
            throw AssistError("\"\(q)\" could be: \(near.prefix(10).map(\.name).joined(separator: "; ")).")
        }
        return f.url
    }

    func transport(_ a: JSON) throws -> String {
        for k in ["bar", "to_bar"] where !a[k].isNull {
            guard let n = a[k].number, (1...2000).contains(n) else { throw AssistError("\"\(k)\" is a bar number from 1 to 2000.") }
        }
        let w = a["action"].text ?? ""
        let at = a["bar"].number.map { app.song.beat(bar: $0) }
        if w == "stop" {
            app.stop()
            return "Stopped."
        }
        guard app.recording == nil else { throw AssistError("The musician is recording, so playback was left alone.") }
        if app.showStart { app.showStart = false }
        switch w {
        case "song":
            app.reload(jump: at ?? 0)
            app.play(from: at ?? 0)
            return "Playing the song\(at == nil ? "" : " from bar \(Int(a["bar"].number!))")."
        case "pattern", "part":
            guard let r = try Changes.stretch(part: a["part"].text ?? a["pattern"].text, bars: a["bars"].text, app.song) else {
                throw AssistError("Say which part, or which bars.")
            }
            app.loop(r.from...r.to)
            app.play(from: r.from)
            return "Playing \(r.title) on repeat."
        case "loop":
            guard let at, at >= 0 else { throw AssistError("Say which bars: bar and to_bar.") }
            let to = app.song.beat(bar: (a["to_bar"].number ?? a["bar"].number!) + 1)
            guard to > at else { throw AssistError("\"to_bar\" is the last bar in the loop, so it can't come before \"bar\".") }
            app.loop(at...to)
            app.play(from: at)
            return "Looping bar \(Notation.short(app.song.bar(at))) to \(Notation.short(app.song.bar(to) - 1))."
        case "loop_off":
            app.loop(nil)
            return "The loop is off."
        case "record":
            if a["track"].text != nil { app.trackID = try track(a).id }
            guard let t = app.track, t.kind != .bus, t.kind != .master else { throw AssistError("Say which track to record on.") }
            app.screen = .song
            if let r = try Changes.stretch(part: a["part"].text, bars: a["bars"].text, app.song) {
                app.regionsPicked = []
                app.span = TimeSpan(a: r.from, b: r.to, tracks: [t.id])
            }
            if let l = a["with"].list?.compactMap(\.text) {
                app.armed = Set(try l.map { try app.song.find(track: $0, focus).id })
            }
            app.record()
            return "Recording on \(t.name)\(app.countIn ? " after a count-in" : ""). The musician stops it with Space, or you with stop."
        case "scene":
            let l = app.song.markers ?? []
            guard let q = a["part"].text, let m = l.first(where: { $0.name.lowercased() == q.lowercased() }) else {
                throw AssistError(
                    l.isEmpty ? "The song has no named parts yet." : "Say which part: \(l.map(\.name).joined(separator: ", ")).")
            }
            let t = try a["track"].text.map { _ in try track(a) }
            if let t, !app.song.plays(t.id, in: m) { throw AssistError("\(t.name) has nothing in \(m.name).") }
            app.scenes = true
            app.launch(m.id, on: t?.id)
            return
                "\(t.map { "\($0.name) plays \(m.name)" } ?? "\(m.name) starts on all tracks") \(app.live.show.turns.contains { $0.from > app.engine.beat() } ? "from the \(app.live.wait.rawValue.lowercased())" : "now"). It goes round until something else is started."
        case "rest":
            guard app.live.on else { throw AssistError("No scenes are playing.") }
            let t = try track(a)
            app.launch(nil, on: t.id)
            return "\(t.name) rests from the \(app.live.wait.rawValue.lowercased())."
        case "keep_scenes":
            guard !app.live.show.isEmpty else { throw AssistError("Nothing has been performed yet. Start scenes first.") }
            let n = app.stepMark
            app.keepScenes(replace: a["replace"].bool == true)
            guard app.stepMark > n else { throw AssistError("That was too short to keep.") }
            return app.notice ?? "Kept."
        case "keep_last":
            let n = app.stepMark
            app.keepRecent()
            guard app.stepMark > n else { throw AssistError("They haven't played anything to keep.") }
            return "Kept what they just played."
        default: throw AssistError("\"action\" is part, song, loop, loop_off, scene, rest, keep_scenes, stop, record or keep_last.")
        }
    }

    func show(_ a: JSON) throws -> String {
        if a["track"].text != nil { app.trackID = try track(a).id }
        if let r = try Changes.stretch(part: a["part"].text ?? a["pattern"].text, bars: a["bars"].text, app.song) {
            if a["track"].text != nil, let t = app.trackID,
                let p = app.song.regions(on: t).first(where: { $0.start < r.to - 0.01 && $0.end > r.from + 0.01 })
            {
                app.open(region: p.use.id)
                app.regionsPicked = [p.use.id]
                app.span = nil
            } else {
                app.regionsPicked = []
                app.span = TimeSpan(a: r.from, b: r.to, tracks: Set(app.song.parts.map(\.id)))
            }
        }
        if app.showStart, !["start", "songs"].contains(a["view"].text) { app.showStart = false }
        func song() {
            app.screen = .song
            app.tab = .notes
        }
        switch a["view"].text {
        case nil:
            song()
            if a["track"].text != nil { app.showEditor() }
        case "steps":
            song()
            app.pane = .steps
        case "event list":
            song()
            app.pane = .roll
            app.listing = true
        case "pitch", "waveform":
            guard app.track?.kind == .audio else {
                throw AssistError("Only recordings have a pitch editor. Say which track, and which bars.")
            }
            song()
            app.pane = .roll
            app.tuning = a["view"].text == "pitch"
        case "piano roll":
            song()
            app.pane = .roll
            app.listing = false
            if let q = a["control"].text?.lowercased() {
                let k = ControlLane.Kind.allCases.first { $0.title.lowercased() == q || $0.rawValue == q }
                guard k != nil || q == "velocity" else {
                    throw AssistError("Below the notes there's velocity, pitch bend, modulation or sustain.")
                }
                app.underNotes = k
            }
        case "mixer": app.screen = .mix
        case "tuner": app.tuner()
        case "microphone check": app.tuner(mic: true)
        case "scenes": app.scenes = true
        case "score": app.scoring = true
        case "recordings": app.listingAudio = true
        case "reference song":
            // Straight to the song that was talked about, where Add to Song is one click away.
            app.referenced = studied.target.flatMap { t in References.recent().first { $0.title == t.name } }
            app.referencing = true
            return
                "They see it now. Once they've listened to a song there, read it with reference and stored true; nothing is fetched by that."
        case "song notes": app.jotting = true
        case "lyrics":
            app.writing = true
            app.singing = false
        case "sing":
            app.writing = true
            app.singing = true
        case "sound", "effects", "groove":
            app.side = a["view"].text == "sound" ? .sound : a["view"].text == "effects" ? .effects : .part
            app.inspecting = true
        case "browser": app.browsing = true
        case "versions": app.versions = true
        case "export": app.exporting = true
        case "songs", "start": app.showLibrary()
        case "automation":
            let t = try track(a)
            let g = try Controls.id(a["control"].text ?? "volume", t, app.song)
            app.automate(g, t.id)
        default:
            throw AssistError(
                "\"view\" is steps, piano roll, mixer, lyrics, sing, sound, effects, groove, automation, browser, versions, export, songs, tuner, event list, pitch or waveform."
            )
        }
        if let n = a["notes"].text {
            guard app.track?.kind == .instrument else { throw AssistError("Only instruments have notes to select.") }
            // Written in bars of the song, like everywhere. In a region further on they were looked for from its start, and none was found.
            let s = app.song
            let want = try Notation.$lines.withValue(s.meterTrack == nil ? nil : s.barLines) {
                try Notation.$before.withValue(app.useID.flatMap { s.origin(of: $0) } ?? 0) {
                    try Notation.notes(n, lane: "", bar: app.barHere, length: app.sectionLength)
                }
            }
            app.picked = Set(
                app.gridNotes.filter { g in want.contains { $0.pitch == g.pitch && abs($0.time - g.time) < 0.07 } }.map(NoteKey.init))
            return "Selected \(app.picked.count) notes."
        }
        return "They see it now."
    }

    private static let snaps: [(String, Double)] = [
        ("beat", 1), ("1/8", 0.5), ("1/16", 0.25), ("1/32", 0.125), ("triplets", 1.0 / 3), ("off", 1.0 / 96),
    ]
    func settings(_ a: JSON) throws -> String {
        let all = Devices.all()
        for (k, v) in (a["set"].object ?? [:]).sorted(by: { $0.key < $1.key }) {
            func on() throws -> Bool {
                guard let b = v.bool else { throw AssistError("\(k) is on or off.") }
                return b
            }
            func device(_ input: Bool) throws -> String? {
                let t = v.text ?? ""
                if ["default", "system", "system default"].contains(t.lowercased()) { return nil }
                let l = all.filter { (input ? $0.inputs : $0.outputs) > 0 }
                guard
                    let d = l.first(where: { $0.name.lowercased() == t.lowercased() })
                        ?? l.first(where: { $0.name.lowercased().contains(t.lowercased()) })
                else {
                    throw AssistError(
                        "There's no \(input ? "input" : "output") called \(t). There are: \(l.map(\.name).joined(separator: ", ")), or default."
                    )
                }
                return d.uid
            }
            switch k {
            case "metronome": app.metronome = try on()
            case "mono": app.hearsMono = try on()
            case "playback_speed":
                guard let n = v.number, (50...150).contains(n) else { throw AssistError("\"playback_speed\" goes from 50 to 150 percent.") }
                guard app.recording == nil else { throw AssistError("The musician is recording right now.") }
                app.pace = n / 100
            case "count_in":
                if let n = v.number, [1, 2, 4].contains(n) {
                    app.countIn = true
                    app.countInBars = Int(n)
                } else {
                    app.countIn = try on()
                }
            case "beat_while_recording":
                guard let n = v.number, (-24...0).contains(n) else {
                    throw AssistError("\"beat_while_recording\" goes from -24 to 0 dB. 0 is full level.")
                }
                guard app.recording == nil else { throw AssistError("The musician is recording right now.") }
                app.beatWhileRecording = n
            case "record_automation":
                guard let m = AutomationMode(rawValue: v.text?.lowercased() ?? "") else {
                    throw AssistError("record_automation is off, touch or latch.")
                }
                app.autoWrite = m
            case "click_sound":
                guard let i = ["click", "wood block", "tone"].firstIndex(of: v.text?.lowercased() ?? "") else {
                    throw AssistError("click_sound is click, wood block or tone.")
                }
                app.click.sound = i
            case "click_split":
                guard let n = v.number, (1...4).contains(n) else { throw AssistError("click_split is 1 to 4 clicks for each beat.") }
                app.click.split = Int(n)
            case "click_volume":
                guard let n = v.number, (0...100).contains(n) else { throw AssistError("click_volume goes from 0 to 100.") }
                app.click.volume = max(0.1, n / 100)
            case "note_repeat":
                let q = (v.text ?? "").lowercased().replacingOccurrences(of: "t", with: " triplet").replacingOccurrences(
                    of: "  ", with: " ")
                if ["off", "none", "0"].contains((v.text ?? "off").lowercased()) || v.bool == false {
                    app.noteRepeat = 0
                } else if let r = AppModel.repeats.first(where: { [q, v.text?.lowercased()].contains($0.name.lowercased()) }) {
                    app.noteRepeat = r.beats
                } else {
                    throw AssistError("note_repeat is off, \(AppModel.repeats.map(\.name).joined(separator: ", ")).")
                }
            case "mix_reference":
                let q = v.text ?? (v.bool == true ? "on" : "off")
                switch q.lowercased() {
                case "on", "off":
                    guard app.mixReference.name != nil else {
                        throw AssistError("This song has no reference track yet. Give the path of an audio file on this Mac.")
                    }
                    app.mixReference.hear(q.lowercased() == "on", app)
                case "none": app.mixReference.clear(app)
                default:
                    let u = URL(fileURLWithPath: (q as NSString).expandingTildeInPath)
                    guard FileManager.default.fileExists(atPath: u.path) else { throw AssistError("There's no file at \(q).") }
                    app.mixReference.choose(u, app, play: false)
                }
            case "fold_to_scale": app.onlyKeyNotes = try on()
            case "ghost_notes": app.ghosts = try on()
            case "hide_silent_takes": app.hidesSilentTakes = try on()
            case "shortcuts": try shortcuts(v)
            case "automation_on_tracks": app.showsCurves = try on()
            case "automation_follows_regions": app.curvesFollow = try on()
            case "position_in_minutes": app.showsTime = try on()
            case "keyboard": app.keysOpen = try on()
            case "claude_in_app": app.usesClaude = try on()
            case "browser": if try on() != app.browsing { app.toggleBrowser() }
            case "snap":
                guard let s = Self.snaps.first(where: { $0.0 == v.text?.lowercased() }) else {
                    throw AssistError("snap is \(Self.snaps.map(\.0).joined(separator: ", ")).")
                }
                app.snap = s.1
            case "octave":
                guard let n = v.number, (1...6).contains(n) else { throw AssistError("octave goes from 1 to 6.") }
                app.octave = Int(n) * 12 + 12
            case "output", "input", "buffer_size":
                guard app.recording == nil else { throw AssistError("Not while they're recording.") }
                var s = app.audio
                if k == "output" {
                    s.output = try device(false)
                } else if k == "input" {
                    s.input = try device(true)
                } else {
                    guard let n = v.number.map({ Int($0) }), [32, 64, 128, 256, 512, 1024].contains(n) else {
                        throw AssistError(
                            "buffer_size is 32, 64, 128, 256, 512 or 1024 samples. Smaller feels quicker, larger crackles less.")
                    }
                    s.buffer = n
                }
                app.use(audio: s)
            case "recording_delay":
                guard let n = v.number, (-100...100).contains(n) else { throw AssistError("recording_delay goes from -100 to 100 ms.") }
                app.setTrim(n)
            case "favorite":
                let t = v.text ?? ""
                guard Library.exists(t) else { throw AssistError("There's no sound called \(t).") }
                app.browser.stars.formSymmetricDifference([t])
            default:
                throw AssistError(
                    "There's no setting called \"\(k)\". Settings: metronome, mono, playback_speed, count_in, beat_while_recording, record_automation, click_sound, click_split, click_volume, snap, fold_to_scale, ghost_notes, hide_silent_takes, keyboard, browser, claude_in_app, octave, output, input, buffer_size, recording_delay, favorite, shortcuts, automation_on_tracks."
                )
            }
        }
        func name(_ u: String?) -> String { u.flatMap { u in all.first { $0.uid == u }?.name } ?? "system default" }
        return [
            "metronome: \(app.metronome ? "on" : "off")", "mono: \(app.hearsMono ? "on" : "off")",
            "playback_speed: \(Int((app.pace * 100).rounded()))",
            "count_in: \(app.countIn ? "\(app.countInBars) bar\(app.countInBars == 1 ? "" : "s")" : "off")",
            "beat_while_recording: \(Notation.short(app.beatWhileRecording, 1)) dB",
            "record_automation: \(app.autoWrite.rawValue)", "automation_on_tracks: \(app.showsCurves ? "on" : "off")",
            "automation_follows_regions: \(app.curvesFollow ? "on" : "off")",
            "shortcuts of their own: "
                + (Shortcuts.shared.own.isEmpty
                    ? "none"
                    : Shortcuts.shared.own.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value.isEmpty ? "none" : $0.value)" }.joined(
                        separator: ", ")),
            "click_sound: \(["click", "wood block", "tone"][min(2, app.click.sound)])", "click_split: \(app.click.split)",
            "click_volume: \(Int(app.click.volume * 100))",
            "mix_reference: \(app.mixReference.name.map { "\($0), \(app.mixReference.on ? "on" : "off")" } ?? "none")",
            "note_repeat: \(AppModel.repeats.first { $0.beats == app.noteRepeat }?.name ?? "off")",
            "snap: \(Self.snaps.first { abs($0.1 - app.snap) < 0.001 }?.0 ?? "off")", "fold_to_scale: \(app.onlyKeyNotes ? "on" : "off")",
            "ghost_notes: \(app.ghosts ? "on" : "off")", "hide_silent_takes: \(app.hidesSilentTakes ? "on" : "off")",
            "position_in_minutes: \(app.showsTime ? "on" : "off")",
            "keyboard: \(app.keysOpen ? "on" : "off")",
            "browser: \(app.browsing ? "on" : "off")", "claude_in_app: \(app.usesClaude ? "on" : "off")", "octave: \(app.octave / 12 - 1)",
            "output: \(name(app.audio.output)) (of \(all.filter { $0.outputs > 0 }.map(\.name).joined(separator: ", ")))",
            "input: \(name(app.audio.input)) (of \(all.filter { $0.inputs > 0 }.map(\.name).joined(separator: ", ")))",
            "buffer_size: \(app.audio.buffer) samples", "recording_delay: \(Notation.short(app.trim, 1)) ms",
            "MIDI: \(app.midiDevices.isEmpty ? "nothing connected" : app.midiDevices.joined(separator: ", "))",
            "favorites: \(app.browser.stars.isEmpty ? "none" : app.browser.stars.sorted().joined(separator: ", "))",
        ].joined(separator: "\n")
    }

    /// Hears somebody sing live, to help them find where to stand.
    func hearMic(_ seconds: Double) async throws -> String {
        guard app.recording == nil else { throw AssistError("The musician is recording right now. `listen` to the take afterwards.") }
        let test = app.mic.madeUp != nil
        let open = app.engine.inputReady
        if !test {
            guard AudioEngine.microphoneAllowed else {
                throw AssistError(
                    "Composr has no microphone access yet. Tell them to turn it on in System Settings, Privacy & Security, Microphone, or to press I on the voice's track."
                )
            }
            guard app.engine.openInput() else { throw AssistError("No microphone could be opened. Settings lists the inputs.") }
        }
        // Closed again, unless somebody needs it by now.
        defer {
            if !test, !open, app.recording == nil, !app.tunerOpen, !app.song.tracks.contains(where: \.monitor) { app.engine.closeInput() }
        }
        chat.step("Listening to you…")
        // Stop in the chat also stops the listening.
        let mine = chat.busy
        guard let r = await app.mic.once(app, seconds: seconds, over: { [chat] in mine && !chat.busy }) else {
            return "Nobody was heard singing for twelve seconds. Ask them to sing right after your message, and call this again."
        }
        let m = r.now
        func d(_ v: Double) -> String { Notation.short(v, 0) }
        return [
            "Heard them live. " + m.hint.rawValue, "- Voice \(d(m.voice)) dB, loudest moment \(d(m.peak)) dB.",
            m.low.map {
                "- Low end \(d($0)) dB more than in released voices. A low voice brings 8 or 9 of that at any distance, and an EQ takes it out."
            },
            m.noise.map { "- The noise lies \(d($0)) dB under the voice." },
            m.ring.map { $0 > 0.38 ? "- The room can be heard." : "- The room is dry enough." },
            app.mic.range.map { v in
                let lead = app.song.tracks.first { $0.kind == .audio && !app.song.sungParts(of: $0.id).isEmpty && app.song.lead(of: $0.id)?.id == $0.id }
                let p = lead.flatMap { app.layerPart(of: $0.id) }
                let m = p.map { app.song.sungMelody(of: lead?.id, from: $0.from, to: $0.to, store: app.engine.store).map { (pitch: $0.pitch, length: $0.length ?? 0.25) } } ?? []
                let f = v.fit(m, key: app.song.key)
                let flats = f.key.prefersFlats
                return "- They sang \(v.said(flats: flats)). "
                    + (f.shift == 0
                        ? "The song's key suits that."
                        : "\(f.known ? p?.name ?? "The melody" : "A melody from the root up") lies best with the song moved by \(f.shift) semitones, in \(f.key.name). Only worth telling if they sang their whole range, from the lowest note to the highest.")
            },
            r.before.map { "Against the time before: " + (m.against($0) ?? "as good as the same") + ". Singing louder changes these too." },
        ].compactMap { $0 }.joined(separator: "\n")
    }

    func versions(_ a: JSON, _ who: String) async throws -> String {
        let n = a["name"].text?.trimmingCharacters(in: .whitespaces) ?? ""
        switch a["action"].text {
        case "list":
            return app.history.log.map { "- " + listed($0) }.joined(separator: "\n")
                + "\nAlternatives: \(app.history.branches.keys.sorted().map { ($0 == "main" ? "main song" : $0) + ($0 == app.history.head ? " (open)" : "") }.joined(separator: ", "))"
        case "save":
            if app.history.isClean(app.song) {
                return "Nothing has changed since the last version, \"\(app.history.headCommit?.message ?? "")\"."
            }
            app.saveVersion(n.isEmpty ? nil : n)
            return "Saved version \"\(app.history.headCommit?.message ?? n)\"."
        case "restore":
            try await quiet()
            let c = try version(n)
            if !app.history.isClean(app.song) { app.saveVersion("Before going back to \(c.message)") }
            let s = AppModel.asTracks(try app.history.song(at: c.id))
            let old = app.song
            app.edit(label: "Go Back to \(c.message)", by: who) { $0 = s }
            wrote(who, "Went back to \(c.message)", old, s, back: true)
            return "The song is back at \"\(c.message)\". What it was before is saved as a version too."
        case "compare":
            let c = try version(n)
            let d = SongDiff.changes(from: app.song, to: AppModel.asTracks(try app.history.song(at: c.id)))
            return d.isEmpty
                ? "\"\(c.message)\" is the same as the song now."
                : "In \"\(c.message)\", compared with now:\n"
                    + d.map {
                        "- \($0.what)"
                            + ($0.kind == .added
                                ? ": only there" : $0.kind == .removed ? ": missing there" : $0.detail.isEmpty ? "" : ": \($0.detail)")
                    }.joined(separator: "\n")
        case "bring":
            let c = try version(n)
            let o = AppModel.asTracks(try app.history.song(at: c.id))
            let d = SongDiff.changes(from: app.song, to: o)
            // Said the way compare lists it, "Guitar: only there" means Guitar.
            guard let w = a["what"].text,
                let name = w.components(separatedBy: ": ").first?.trimmingCharacters(in: CharacterSet(charactersIn: "- ")).lowercased(),
                !name.isEmpty,
                let x = d.first(where: { $0.what.lowercased() == w.lowercased() }) ?? d.first(where: { $0.what.lowercased() == name })
                    ?? d.first(where: { $0.what.lowercased().contains(name) })
            else { throw AssistError("\"what\" is one of the differences: \(d.map(\.what).joined(separator: ", ")).") }
            try await quiet()
            let old = app.song
            let m = app.stepMark
            app.compare = (c.id, c.message, o)
            app.bring(x)
            app.compare = nil
            app.markSteps(from: m, by: who, label: "Brought back \(x.what)")
            wrote(who, "Brought back \(x.what)", old, app.song, back: true)
            return "\(x.what) is back the way it was in \"\(c.message)\"."
        case "hear":
            let c = try version(n)
            try await quiet()
            app.startCompare(c)
            if !app.playing { app.play() }
            return "They hear \"\(n)\" now. Use hear_now to go back to the song."
        case "hear_now":
            app.endCompare()
            return "They hear the song as it is."
        case "new_alternative":
            guard !n.isEmpty, app.history.branches[n] == nil else { throw AssistError("Give the alternative a name that isn't taken.") }
            app.branch(n)
            return "This is now the alternative \"\(n)\". The main song stays as it was."
        case "open_alternative":
            let k =
                ["main song", "main"].contains(n.lowercased())
                ? "main" : app.history.branches.keys.first { $0.lowercased() == n.lowercased() } ?? ""
            guard app.history.branches[k] != nil else {
                throw AssistError("Alternatives: \(app.history.branches.keys.sorted().joined(separator: ", ")).")
            }
            try await quiet()
            app.switchTo(branch: k)
            return "Opened \(k == "main" ? "the main song" : "\"\(k)\"")."
        case "rename_alternative", "delete_alternative":
            guard let k = app.history.branches.keys.first(where: { $0.lowercased() == n.lowercased() }), k != "main" else {
                throw AssistError(
                    "Alternatives: \(app.history.branches.keys.filter { $0 != "main" }.sorted().joined(separator: ", ")). The main song can't be renamed here or deleted."
                )
            }
            try await quiet()
            if a["action"].text == "delete_alternative" {
                app.delete(branch: k)
                return "The alternative \"\(k)\" is off the list. Its versions are still there."
            }
            guard let to = a["to"].text?.trimmingCharacters(in: .whitespaces), !to.isEmpty, app.history.branches[to] == nil else {
                throw AssistError("\"to\" is the new name, one that isn't taken.")
            }
            app.rename(branch: k, to: to)
            return "It's called \"\(to)\" now."
        default:
            throw AssistError(
                "\"action\" is list, save, restore, compare, bring, hear, hear_now, new_alternative, open_alternative, rename_alternative or delete_alternative."
            )
        }
    }
}
