import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// The window itself: nothing may ever be pushed out of sight, whatever is opened, closed or resized, and however quickly.
extension SelfTest {
    static func start(_ t: String, _ a: AppModel) async {
        // When AppKit gives up, it doesn't say why. Here it does.
        objc_setExceptionPreprocessor { e in
            if let x = e as? NSException, x.name != .init("NSAccessibilityException") {
                FileHandle.standardError.write(Data("THROWN \(x.name.rawValue): \(x.reason ?? "")\n".utf8))
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        guard let a = AppModel.shared else { return }
                        let t =
                            "window \(NSApp.windows.first?.frame.size ?? .zero) room \(a.room) browser \(a.browsing) panel \(a.panelOpen) lyrics \(a.lyricsOpen) claude \(a.claudeOpen) \(a.screen) keys \(a.keysOpen) notice \(a.notice ?? "-") scenes \(a.scenes) offer \(a.assistant.offer != nil) start \(a.showStart) naming \(a.naming != nil)\n"
                        FileHandle.standardError.write(Data(t.utf8))
                    }
                }
            }
            return e
        }
        // What an earlier run of the test copy left behind isn't where a test starts.
        a.underNotes = nil
        switch t {
        case "mic": await microphone(a)
        case "clock": await clock(a)
        case "byhand": await byHand(a)
        case "drive": await drive(a)
        case "shots": await shots(a)
        case "hands": await hands(a)
        case "tracks": await tracks(a)
        case "doors": await doors(a)
        case "assist": await assist(a)
        case "window": await window(a)
        case "chat": await chat(a)
        case "voice": await voice(a)
        case "guide": await guide(a)
        case "beat": await beat(a)
        case "serve": await serve(a)
        case "speed": await speed(a)
        case "panels": await panels(a)
        case "organ": await organ(a)
        case "newchat": await newChat(a)
        case "monkey": await monkey(a)
        case "big": await big(a)
        case "mixer": await mixer(a)
        case "grow": await grow(a)
        case "careless": await careless(a)
        case "quick": await pickTimes(a)
        default: await run(a)
        }
        // Whatever gave up early still has to end, or the check would wait for it for good.
        if t != "drive", t != "serve" { exit(failures == 0 ? 0 : 1) }
    }
    static var main: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }
    /// What sticks out of the window, or nil when everything is in its place.
    /// `still` also looks left and right, once nothing is sliding any more: a panel on its way in is outside for a moment.
    static func broken(_ w: NSWindow, _ size: NSSize, still: Bool = false) -> String? {
        guard let c = w.contentView else { return "no content" }
        let b = c.bounds
        var bad: String?
        if abs(w.frame.width - size.width) > 1 || abs(w.frame.height - size.height) > 1 {
            return "the window became \(Int(w.frame.width))×\(Int(w.frame.height)) instead of \(Int(size.width))×\(Int(size.height))"
        }
        if w.contentMinSize.height > 660 || w.contentMinSize.width > 1000 { return "the window can't get smaller than \(w.contentMinSize)" }
        func look(_ v: NSView, _ inside: Bool) {
            if bad != nil || v.isHidden { return }
            let r = v.convert(v.bounds, to: c)
            let what = String(describing: type(of: v))
            if !inside, v is NSSplitView || v is NSScrollView || v is TimeCanvas || v is NSTextField, r.width > 0,
                r.minY < b.minY - 1 || r.maxY > b.maxY + 1
            {
                bad = "\(what.prefix(40)) runs from \(Int(r.minY)) to \(Int(r.maxY)) in a window \(Int(b.height)) high"
            }
            if still, !inside, !v.visibleRect.isEmpty, v is NSSplitView || v is NSScrollView || v is TimeCanvas || v is NSTextField,
                r.width > 0, r.height > 0, r.minX < b.minX - 1 || r.maxX > b.maxX + 1
            {
                bad = "\(what.prefix(40)) runs from \(Int(r.minX)) to \(Int(r.maxX)) in a window \(Int(b.width)) wide"
            }
            for x in v.subviews { look(x, inside || v is NSScrollView) }
        }
        look(c, false)
        return bad
    }
    /// Changes something without sliding it into place. Slides stand still while the display is asleep, and then nothing would ever be at rest.
    static func atOnce(_ f: () -> Void) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0
                c.allowsImplicitAnimation = false
                f()
            }
        }
    }
    static func newChat(_ a: AppModel) async {
        print("new chat")
        await wait(0.5)
        a.newSong(named: "New Chat")
        let c = a.assistant.chat
        a.assistant.open = true
        for _ in 0..<60 where c.signedIn == nil { await wait(0.1) }
        for mix in [false, true] {
            for q in ["hi", "a much longer question that wraps over a few lines so the conversation is taller than one line"] {
                a.screen = mix ? .mix : .song
                c.ask(q)
                while c.busy { await wait(0.02) }
                await wait(0.3)
                let size = main!.frame.size
                check(broken(main!, size) == nil, "talking, \(mix ? "mixer" : "song")", broken(main!, size) ?? "")
                c.startOver()
                await wait(0.5)
                check(broken(main!, size) == nil, "after a new chat, \(mix ? "mixer" : "song")", broken(main!, size) ?? "")
            }
        }
        a.leave()
        print(failures == 0 ? "all in place" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
    static func memory() -> Double {
        var i = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        return withUnsafeMutablePointer(to: &i) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        } == KERN_SUCCESS ? Double(i.phys_footprint) / 1e6 : 0
    }
    /// A song bigger than anyone's: 40 channels, 40 patterns, 240 blocks. It has to open, play and be edited without a hitch.
    static func big(_ a: AppModel) async {
        print("a very big song")
        await wait(0.5)
        a.newSong(named: "Big")
        a.edit { $0.tempo = 128 }
        let sounds = Library.presets.filter { !$0.isDrums }
        let tune = "1:1 C3 1, 1:2.5 Eb3 0.5, 1:4 G3 1, 2:1 Ab3 2, 2:3 G3 0.5, 2:4 F3 1, 3:1 Eb3 1.5, 3:3 D3 1, 4:1 C3 2, 4:3.5 [Eb4 G4] 0.5"
        var ops: [JSON] = [
            ["op": "add_pattern", "name": "A", "bars": 4],
            [
                "op": "drums", "track": "Drums", "pattern": "A",
                "lines": ["Kick": "X...x...X..x....", "Snare": "....X.......X...", "Hat": "x.x3x.x.x.x4x.xx"],
            ],
        ]
        for i in 0..<39 {
            ops.append([
                "op": "add_track", "name": .string("Ch \(i)"), "sound": .string(sounds[(i * 7) % sounds.count].name), "volume": -20,
            ])
            ops.append(["op": "notes", "track": .string("Ch \(i)"), "pattern": "A", "notes": .string(tune)])
        }
        func laid(_ n: Int) -> JSON {
            ["op": "playlist", "blocks": .array((0..<n).map { ["pattern": "A", "bar": .number(Double($0 * 4 + 1))] })]
        }
        let r = await a.assistant.handle("change", ["why": "Big", "sure": true, "do": .array(ops + [laid(40)])], "Claude")
        check(!r.failed, "forty channels", String(r.text.prefix(200)))
        // Every region has notes of its own: sixteen hundred of them.
        a.edit { s in for u in s.arrangement.map(\.id) { s.unlink(u) } }
        await wait(1)
        func timed(_ f: () -> Void) -> Double {
            let t = CACurrentMediaTime()
            f()
            for _ in 0..<3 {
                RunLoop.main.run(mode: .default, before: Date())
                CATransaction.flush()
            }
            main?.displayIfNeeded()
            return (CACurrentMediaTime() - t) * 1000
        }
        a.engine.flush()
        a.saveNow()
        let u = a.store!.url
        a.newSong(named: "Other")
        let open = timed { a.open(u) }
        check(
            a.song.arrangement.count == 1600 && open < 1500, "it opens",
            String(format: "%.0f ms, %d regions", open, a.song.arrangement.count))
        await wait(1)
        a.panelOpen = false
        a.claudeOpen = false
        a.reload(jump: 0)
        a.engine.flush()
        a.play(from: 0)
        await wait(2)
        _ = a.engine.renderer.overloads.exchange(0, ordering: .relaxed)
        var most: Float = 0
        for _ in 0..<60 {
            await wait(0.2)
            most = max(most, a.engine.renderer.load.value)
        }
        print(
            String(
                format: "playing forty channels at once: processor load %.0f%%, dropouts %d", most * 100,
                a.engine.renderer.overloads.load(ordering: .relaxed)))
        fflush(stdout)
        var ms: [Double] = []
        for k in 0..<30 {
            ms.append(timed { a.edit { $0.tracks[1 + k].volume = Double(-20 - k % 5) } })
            await wait(0.04)
        }
        a.screen = .mix
        await wait(0.6)
        var mix: [Double] = []
        for k in 0..<30 {
            mix.append(timed { a.editTrack(a.song.parts[1].id, "vol") { $0.volume = Double(-20 - k % 5) } })
            await wait(0.03)
        }
        mix.sort()
        check(
            mix[27] < 40, "faders in the mixer follow at once",
            String(format: "%.0f ms typical, %.0f in the slowest tenth", mix[15], mix[27]))
        a.screen = .song
        await wait(0.4)
        a.pane = .roll
        a.trackID = a.song.parts[3].id
        await wait(0.4)
        print("notes now")
        fflush(stdout)
        await wait(0.5)
        for k in 0..<(ProcessInfo.processInfo.environment["COMPOSR_PROFILE"] == nil ? 30 : 100) {
            ms.append(timed { a.addNote(at: Double(k % 30) * 0.5, 60 + k % 12) })
            await wait(0.04)
        }
        print("each edit: " + ms.map { String(Int($0)) }.joined(separator: " "))
        // The same in a song the size people really make.
        a.stop()
        a.newSong(named: "Normal")
        _ = await a.assistant.handle("change", ["why": "x", "sure": true, "do": .array(Array(ops.prefix(16)) + [laid(4)])], "Claude")
        await wait(0.6)
        a.play(from: 0)
        await wait(0.4)
        var small: [Double] = []
        for k in 0..<30 {
            small.append(timed { a.edit { $0.tracks[1 + k % 6].volume = Double(-20 - k % 5) } })
            await wait(0.03)
        }
        a.pane = .roll
        a.trackID = a.song.parts[3].id
        await wait(0.4)
        for k in 0..<30 {
            small.append(timed { a.addNote(at: Double(k) * 0.5, 60 + k % 12) })
            await wait(0.03)
        }
        let sq = small.sorted()
        check(
            sq[54] < 34, "in a normal song every change is there at once",
            String(format: "%.0f ms typical, %.0f in the slowest tenth", sq[30], sq[54]))
        print(small.map { String(Int($0)) }.joined(separator: " "))
        a.open(u)
        a.play(from: 0)
        await wait(0.5)
        a.edit { $0.tempo = 129 }
        let q = ms.sorted()
        check(
            q[Int(Double(q.count) * 0.9)] < 60, "changing it while it plays feels instant",
            String(format: "%.0f ms typical, %.0f at worst", q[q.count / 2], q.last!))
        let u0 = timed { a.undo() }
        check(u0 < 120, "so does undo", String(format: "%.0f ms", u0))
        let m0 = memory()
        for _ in 0..<40 {
            if let u = a.useID, let p = a.song.region(u) {
                a.edit { $0.trim(u, end: p.end - 4) }
                a.edit { $0.trim(u, end: p.end) }
            }
            await wait(0.03)
        }
        a.stop()
        await wait(1)
        let m1 = memory()
        check(m1 - m0 < 150, "memory stays level", String(format: "%.0f MB, then %.0f", m0, m1))
        let v = ProcessInfo.processInfo.systemUptime
        a.saveNow()
        check(
            ProcessInfo.processInfo.systemUptime - v < 0.6, "it saves quickly",
            String(format: "%.0f ms", (ProcessInfo.processInfo.systemUptime - v) * 1000))
        a.leave()
        print(failures == 0 ? "all good" : "\(failures) failed")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
    /// The mixer has to feel the same with five tracks and with sixty.
    static func mixer(_ a: AppModel) async {
        print("the mixer as a song grows")
        await wait(0.5)
        func timed(_ f: () -> Void) -> Double {
            let t = CACurrentMediaTime()
            f()
            for _ in 0..<3 {
                RunLoop.main.run(mode: .default, before: Date())
                CATransaction.flush()
            }
            main?.displayIfNeeded()
            return (CACurrentMediaTime() - t) * 1000
        }
        func middle(_ l: [Double]) -> Double { l.sorted()[l.count / 2] }
        func busy() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        let sounds = Library.presets.filter { !$0.isDrums }
        a.newSong(named: "Mixer")
        a.panelOpen = false
        a.lyricsOpen = false
        a.claudeOpen = false
        func moves(_ key: String, _ f: @escaping (Int) -> Void) async -> Double {
            var l: [Double] = []
            for k in 0..<24 {
                l.append(timed { f(k) })
                await wait(0.02)
            }
            return middle(l)
        }
        var few: [Double] = []
        for n in [6, 24, 60] {
            a.edit { s in
                for i in s.parts.count..<n {
                    var t = Track(name: "Ch \(i)", kind: .instrument, color: i % 10, volume: -20)
                    t.sound = Sound(preset: sounds[(i * 7) % sounds.count].name)
                    t.effects = [EffectSlot("eq"), EffectSlot("comp")]
                    t.sends = ["reverb": -20]
                    s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count)
                }
            }
            a.screen = .song
            await wait(1)
            let parts = a.song.parts.map(\.id)
            let song = await moves("song") { k in a.editTrack(parts[1], "vol") { $0.volume = Double(-20 - k % 9) } }
            let open = timed { a.screen = .mix }
            await wait(1)
            let drag = await moves("vol") { k in a.editTrack(parts[1], "vol") { $0.volume = Double(-20 - k % 9) } }
            let choose = await moves("pick") { k in a.trackID = parts[k % 4] }
            let mute = await moves("mute") { _ in a.editTrack(parts[2]) { $0.mute.toggle() } }
            // With everything open beside it, the way people mix.
            a.room = 1800
            a.panelOpen = true
            a.lyricsOpen = true
            a.claudeOpen = true
            await wait(0.8)
            let nothing = await moves("nothing") { _ in }
            let beside = await moves("vol") { k in a.editTrack(parts[1], "vol") { $0.volume = Double(-20 - k % 9) } }
            let other = await moves("pick") { k in a.trackID = parts[k % 4] }
            if ProcessInfo.processInfo.environment["COMPOSR_PROFILE"] != nil, n == 24 {
                print("profile now")
                fflush(stdout)
                for k in 0..<300 {
                    if k % 2 == 0 { a.editTrack(parts[1], "vol") { $0.volume = Double(-20 - k % 9) } } else { a.trackID = parts[k / 2 % 4] }
                    await wait(0.004)
                }
            }
            a.panelOpen = false
            a.lyricsOpen = false
            a.claudeOpen = false
            await wait(0.5)
            print(String(format: "   with panels open: nothing %.1f ms, fader %.1f ms, choosing %.1f ms", nothing, beside, other))
            a.play(from: 0)
            await wait(0.6)
            let c = busy()
            await wait(3)
            let load = (busy() - c) / 3 * 100
            a.stop()
            await wait(0.3)
            print(
                String(
                    format:
                        "%d tracks: volume among the tracks %.1f ms, mixer opens %.0f ms, fader %.1f ms, choosing %.1f ms, mute %.1f ms, playing %.0f%% of a core",
                    n, song, open, drag,
                    choose, mute, load))
            fflush(stdout)
            if n == 6 {
                few = [drag, choose, mute, open, song]
            } else if n == 60 {
                check(
                    song < max(20, few[4] * 1.6), "volume moves as easily among sixty tracks",
                    String(format: "%.1f ms, %.1f with six", song, few[4]))
                check(
                    drag < max(12, few[0] * 2), "a fader moves as easily with sixty tracks",
                    String(format: "%.1f ms, %.1f with six", drag, few[0]))
                check(mute < max(12, few[2] * 2), "so does mute", String(format: "%.1f ms, %.1f with six", mute, few[2]))
                check(choose < max(16, few[1] * 2), "and choosing a track", String(format: "%.1f ms, %.1f with six", choose, few[1]))
                check(open < 400, "and it opens at once", String(format: "%.0f ms, %.0f with six", open, few[3]))
            }
        }
        a.leave()
        print(failures == 0 ? "all good" : "\(failures) failed")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
    /// What people do all day long, in a sketch, in a whole song and in a song with a thousand regions.
    static func grow(_ a: AppModel) async {
        print("everyday things as a song grows")
        await wait(0.5)
        func timed(_ f: () -> Void) -> Double {
            let t = CACurrentMediaTime()
            f()
            for _ in 0..<3 {
                RunLoop.main.run(mode: .default, before: Date())
                CATransaction.flush()
            }
            main?.displayIfNeeded()
            return (CACurrentMediaTime() - t) * 1000
        }
        func often(_ n: Int = 12, _ f: @escaping (Int) -> Void) async -> Double {
            var l: [Double] = []
            for k in 0..<n {
                l.append(timed { f(k) })
                await wait(0.015)
            }
            return l.sorted()[l.count / 2]
        }
        let sounds = Library.presets.filter { !$0.isDrums }
        a.newSong(named: "Grow")
        a.panelOpen = true
        a.lyricsOpen = false
        a.claudeOpen = false
        var few: [String: Double] = [:]
        for (tracks, each) in [(4, 2), (12, 12), (30, 40)] {
            a.edit { s in
                for i in s.parts.count..<tracks {
                    var t = Track(name: "Ch \(i)", kind: .instrument, color: i % 10, volume: -20)
                    t.sound = Sound(preset: sounds[(i * 7) % sounds.count].name)
                    s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count)
                }
                s.arrangement = []
                s.sections = []
                for t in s.parts {
                    for k in 0..<each {
                        let n = (0..<24).map { i in
                            NoteStep([48 + (i * 5 + k) % 24])
                        }
                        let r = Rhythm(name: "r", length: 16, grid: 0.25, hits: (0..<24).map { Hit(Double($0) * 0.5) })
                        s.rhythms.append(r)
                        var x = SongSection(name: "\(t.name) \(k)", bars: 4)
                        x.track = t.id
                        x.parts[t.id] = Part(lanes: [Lane(name: "Notes", steps: n, rhythm: r.id)])
                        s.sections.append(x)
                        s.arrangement.append(SectionUse(section: x.id, at: Double(k * 16)))
                    }
                }
            }
            a.screen = .song
            a.pane = .roll
            await wait(1.2)
            let regions = a.song.arrangement.map(\.id)
            var now: [(String, Double)] = []
            now.append(
                (
                    "select a region",
                    await often { k in
                        a.open(region: regions[k % 6])
                        a.regionsPicked = [regions[k % 6]]
                    }
                ))
            now.append(
                (
                    "move a region",
                    await often { k in
                        a.edit("grow\(k)") { s in
                            if let i = s.arrangement.firstIndex(where: { $0.id == regions[1] }) {
                                s.arrangement[i].at = Double(20 + k % 2 * 4)
                            }
                        }
                    }
                ))
            now.append(("undo", await often { _ in a.undo() }))
            now.append(("write a note", await often { k in a.addNote(at: Double(k) * 0.25 + 0.125, 70 + k % 5) }))
            if let c = a.tracksCanvas {
                now.append(("zoom", await often { k in c.zoomStep(k % 2 == 0 ? 1.3 : 1 / 1.3) }))
                now.append(("scroll", await often { k in c.scrollTo(x: CGFloat(k % 5) * 60) }))
            }
            now.append(
                (
                    "copy and paste",
                    await often(6) { k in
                        a.regionsPicked = Set(a.song.arrangement.prefix(2).map(\.id))
                        a.copySelection()
                        a.paste(at: Double(each * 16 + k * 32), on: nil)
                    }
                ))
            check(a.song.arrangement.count == regions.count + 12, "pasting adds regions", "\(a.song.arrangement.count - regions.count)")
            now.append(("rename", await often(6) { k in a.editTrack(a.song.parts[0].id) { $0.name = "Name \(k)" } }))
            now.append(("tempo", await often(6) { k in a.edit("t") { $0.tempo = Double(90 + k) } }))
            print(
                "\(tracks) tracks, \(regions.count) regions: " + now.map { String(format: "%@ %.0f", $0.0, $0.1) }.joined(separator: ", ")
                    + " ms")
            fflush(stdout)
            for (n, v) in now {
                if tracks == 4 {
                    few[n] = v
                } else {
                    let most = tracks == 12 ? max(34, few[n]! * 1.7) : max(60, few[n]! * 2.5)
                    if v > most {
                        check(false, "\(n) stays quick with \(tracks) tracks", String(format: "%.0f ms, %.0f in a sketch", v, few[n]!))
                    }
                }
            }
        }
        check(true, "timed")
        a.leave()
        print(failures == 0 ? "all good" : "\(failures) failed")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
    /// Clicks that people make all the time have to feel like nothing at all.
    static func pickTimes(_ a: AppModel) async {
        await wait(0.5)
        a.newSong(named: "Pick")
        a.addTrack(.instrument, preset: "Grand Piano")
        a.pane = .roll
        await wait(0.8)
        func timed(_ f: () -> Void) -> Double {
            let t = CACurrentMediaTime()
            f()
            for _ in 0..<3 {
                RunLoop.main.run(mode: .default, before: Date())
                CATransaction.flush()
            }
            main?.displayIfNeeded()
            return (CACurrentMediaTime() - t) * 1000
        }
        a.addNote(at: 0, 60)
        await wait(0.4)
        for open in [false, true] {
            a.panelOpen = open
            await wait(0.7)
            var pick: [Double] = []
            var go: [Double] = []
            for _ in 0..<8 {
                pick.append(timed { a.picked = [] })
                await wait(0.08)
                pick.append(timed { a.pickAll() })
                await wait(0.08)
            }
            for _ in 0..<4 {
                go.append(timed { a.pane = .steps })
                await wait(0.12)
                go.append(timed { a.pane = .roll })
                await wait(0.12)
                go.append(timed { a.screen = .mix })
                await wait(0.12)
                go.append(timed { a.screen = .song })
                await wait(0.12)
            }
            let p = pick.sorted()
            let g = go.sorted()
            check(p[12] < 50, "selecting is instant, panel \(open ? "open" : "closed")", String(format: "%.0f ms", p[8]))
            check(g[12] < 180, "so is moving between screens", String(format: "%.0f ms", g[8]))
        }
        // The mixer costs nothing while nothing sounds, and little while it does. Its meters once kept a quarter of a core busy at rest.
        func cpu() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        func busy(_ s: Double) async -> Double {
            let a = cpu()
            await wait(s)
            return (cpu() - a) / s * 100
        }
        for i in 0..<8 {
            a.addTrack(.instrument, preset: ["Grand Piano", "Warm Pad", "808 Sub"][i % 3])
            a.addNote(at: Double(i % 4), 48 + i)
        }
        a.panelOpen = false
        a.screen = .mix
        a.stop()
        a.engine.silence()
        await wait(4.5)
        let rest = await busy(4)
        check(rest < 6, "the mixer rests when nothing sounds", String(format: "%.1f%% of a core", rest))
        a.play(from: 0)
        await wait(1)
        let on = await busy(4)
        a.stop()
        check(on < 28, "and takes little while it plays", String(format: "%.1f%% of a core", on))
        check(
            abs(MeterView.height(1) - CGFloat(Fader.pos(0))) < 0.001 && MeterView.height(0) == 0
                && abs(MeterView.height(0.5012) - CGFloat(Fader.pos(-6))) < 0.002, "a level reaches as high as the numbers beside it say")
        a.leave()
        print(failures == 0 ? "quick" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
    static func organ(_ a: AppModel) async {
        await wait(0.5)
        a.newSong()
        for n in ["Jazz Organ", "Grand Piano", "Warm Pad"] where Library.exists(n) {
            a.addTrack(.instrument, preset: n)
            a.engine.flush()
            await wait(0.3)
            let t = a.trackID!
            a.down(60, 0.8)
            var o: [String] = []
            for _ in 0..<12 {
                await wait(0.05)
                o.append(String(format: "%.3f", a.engine.currentPlan()?.strip(t)?.peakL.take() ?? -1))
            }
            print(n, o.joined(separator: " "), "clock", a.engine.renderer.clock.host, a.engine.renderer.load.value)
            a.up(60)
            await wait(0.3)
        }
        exit(0)
    }
    static func panels(_ a: AppModel) async {
        print("panels")
        await wait(0.4)
        a.newSong(named: "Panels")
        guard let w = main else {
            check(false, "there's a window")
            exit(1)
        }
        _ = await a.assistant.handle(
            "change",
            [
                "why": "Test", "sure": true,
                "do": [
                    ["op": "add_track", "name": "Keys", "sound": "Grand Piano"],
                    ["op": "notes", "track": "Keys", "bar": 1, "bars": 1, "notes": "1:1 C4 1, 1:3 G4 1"],
                    ["op": "add_track", "name": "Voice", "kind": "audio"],
                ],
            ], "Claude")
        let chat = a.assistant.chat
        let all = (NSScreen.main?.visibleFrame.size).map { NSSize(width: $0.width, height: $0.height) } ?? NSSize(width: 1400, height: 850)
        a.assistant.open = true
        for _ in 0..<60 where chat.signedIn == nil { await wait(0.1) }
        var tried = 0
        var worst: [String] = []
        // Nine copies share the work: one window size each, with and without a conversation, and the sidebar.
        let part = ProcessInfo.processInfo.environment["COMPOSR_PART"].flatMap(Int.init)
        for talk in [false, true] where part == nil || part! < 6 && (part! >= 3) == talk {
            if talk {
                chat.ask("hello there, this is a somewhat longer question so it takes several lines in the panel")
                while chat.busy { await wait(0.02) }
            } else {
                chat.startOver()
            }
            for (k, size) in [NSSize(width: 960, height: 652), NSSize(width: 1180, height: 720), all].enumerated()
            where part == nil || part! % 3 == k {
                w.setFrame(NSRect(origin: NSPoint(x: 0, y: (NSScreen.main?.visibleFrame.minY ?? 0)), size: size), display: true)
                await wait(0.3)
                let real = w.frame.size
                func open(_ n: String?) {
                    guard let n else {
                        a.panelOpen = false
                        a.lyricsOpen = false
                        a.claudeOpen = false
                        return
                    }
                    if n.contains("Claude") { a.claudeOpen = true }
                    if n.contains("lyrics") { a.lyricsOpen = true }
                    if n.contains("settings") { a.panelOpen = true }
                }
                for screen in ["steps", "roll", "voice", "curves", "mixer"] {
                    a.screen = .song
                    a.tab = .notes
                    switch screen {
                    case "steps": a.pane = .steps
                    case "roll":
                        a.pane = .roll
                        a.trackID = a.song.parts.first { $0.name == "Keys" }!.id
                    case "voice":
                        a.trackID = a.song.parts.first { $0.name == "Voice" }!.id
                        a.pane = .roll
                    case "curves": a.tab = .automation
                    default: a.screen = .mix
                    }
                    for n in ["Claude", "lyrics", "settings", "Claude, lyrics and settings"] {
                        // Slowly, then closed and opened again before it has finished moving.
                        for pause in [0.4, 0.06] {
                            open(n)
                            await wait(pause)
                            open(nil)
                            await wait(pause)
                            if pause < 0.4 {
                                open(n)
                                await wait(0.05)
                                open(nil)
                                await wait(0.35)
                            }
                            tried += 1
                            if let x = broken(w, real) {
                                worst.append(
                                    "\(n) closed over \(screen) at \(Int(size.width))×\(Int(size.height)), \(talk ? "talking" : "empty"): \(x)"
                                )
                            }
                            open(n)
                            await wait(0.35)
                            tried += 1
                            if let x = broken(w, real) {
                                worst.append(
                                    "\(n) open over \(screen) at \(Int(size.width))×\(Int(size.height)), \(talk ? "talking" : "empty"): \(x)"
                                )
                            }
                            if worst.count > 5 { break }
                        }
                        open(nil)
                        await wait(0.05)
                        if worst.count > 5 { break }
                    }
                    if worst.count > 5 { break }
                }
                if worst.count > 5 { break }
            }
            if worst.count > 5 { break }
        }
        // The sidebar: opened and closed at every size, with and without the panel. The window never changes by itself.
        for (k, size) in [NSSize(width: 960, height: 652), NSSize(width: 1090, height: 700), all].enumerated()
        where worst.isEmpty && (part == nil || part! - 6 == k) {
            w.setFrame(NSRect(origin: NSPoint(x: 0, y: (NSScreen.main?.visibleFrame.minY ?? 0)), size: size), display: true)
            atOnce {
                a.panelOpen = false
                a.lyricsOpen = false
                a.claudeOpen = false
                a.browsing = false
            }
            await wait(1)
            w.setFrame(NSRect(origin: NSPoint(x: 0, y: (NSScreen.main?.visibleFrame.minY ?? 0)), size: size), display: true)
            await wait(0.3)
            let real = w.frame.size
            for step in 0..<14 {
                let go = {
                    switch step % 7 {
                    case 0, 2: a.browsing = true
                    case 1: a.browsing = false
                    case 3: a.panelOpen = true
                    case 4: a.claudeOpen = true
                    case 5: a.claudeOpen = false
                    default: a.panelOpen = false
                    }
                }
                step < 7 ? atOnce(go) : go()
                await wait(step < 7 ? 1.1 : 0.1)
                tried += 1
                if let x = broken(w, real, still: step < 7) { worst.append("sidebar step \(step) at \(Int(size.width)): \(x)") }
            }
            await wait(0.5)
            if let x = broken(w, real) { worst.append("sidebar at rest at \(Int(size.width)): \(x)") }
        }
        check(worst.isEmpty, "everything stays in the window, \(tried) times", worst.prefix(6).joined(separator: "\n      "))
        a.leave()
        print(failures == 0 ? "all in place" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
