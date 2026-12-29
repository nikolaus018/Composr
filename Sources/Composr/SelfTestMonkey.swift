import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine

/// Someone who clicks everything, in no order at all. Whatever they do, the window stays whole, the song stays valid, undo leads all the way back, and nothing is lost by saving.
extension SelfTest {
    struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s ^= s << 13
            s ^= s >> 7
            s ^= s << 17
            return s
        }
    }
    /// What's wrong with a song, if anything.
    static func problems(_ s: Song) -> [String] {
        var o: [String] = []
        func say(_ t: String) { if o.count < 6 { o.append(t) } }
        let rs = Set(s.rhythms.map(\.id))
        let fs = Set(s.feels.map(\.id))
        let ts = Set(s.tracks.map(\.id))
        let ps = Set(s.sections.map(\.id))
        let files = Set(s.files.map(\.id))
        if rs.count != s.rhythms.count { say("two rhythms share an id") }
        if ts.count != s.tracks.count { say("two channels share an id") }
        if ps.count != s.sections.count { say("two patterns share an id") }
        if Set(s.arrangement.map(\.id)).count != s.arrangement.count { say("two blocks share an id") }
        if !s.isTracked, s.sections.isEmpty { say("no patterns") }
        if s.tracks.filter({ $0.kind == .master }).count != 1 { say("not one master") }
        if s.tracks.last?.kind != .master { say("the master isn't last") }
        if !(20...300).contains(s.tempo) { say("tempo \(s.tempo)") }
        func part(_ p: Part, _ w: String) {
            for l in p.lanes {
                if !rs.contains(l.rhythm) { say("\(w): a line without its rhythm") }
                if l.steps.contains(where: {
                    $0.notes.contains { !(-24...151).contains($0.pitch) || !$0.velocity.isFinite || !$0.offset.isFinite }
                }) {
                    say("\(w): a note that can't be")
                }
            }
            if let f = p.feel, !fs.contains(f) { say("\(w): a missing feel \(f)") }
            if Set(p.lanes.map(\.id)).count != p.lanes.count { say("\(w): two lines share an id") }
            for c in p.clips {
                if c.takes.isEmpty || !c.length.isFinite || c.length <= 0 || !c.start.isFinite { say("\(w): a broken recording") }
                for t in c.takes where !files.contains(t.file) { say("\(w): a take without its file") }
            }
            for a in p.automation where a.points.contains(where: { !$0.beat.isFinite || !(-0.001...1.001).contains($0.value) }) {
                say("\(w): a curve outside its range")
            }
        }
        for x in s.sections {
            if x.bars < 1 || x.bars > 1024 { say("\(x.name): \(x.bars) bars") }
            for (t, p) in x.parts {
                if !ts.contains(t) { say("\(x.name): notes for a channel that's gone") }
                part(p, x.name)
            }
            if x.chords.contains(where: { $0.beat < 0 || $0.beat >= s.length(of: x) }) { say("\(x.name): a chord outside") }
        }
        for u in s.arrangement {
            if !ps.contains(u.section) { say("a block without its pattern") }
            if let a = u.at, a < 0 || !a.isFinite { say("a block before the start") }
            if let n = u.span, n <= 0 || !n.isFinite { say("a block with no length") }
            if (u.row ?? 0) < 0 { say("a block above the top") }
            for t in u.variation.parts.keys where !ts.contains(t) { say("a block with notes for a channel that's gone") }
        }
        for r in s.rhythms {
            if r.length <= 0 || !r.length.isFinite || r.grid <= 0
                || r.hits.contains(where: { !$0.time.isFinite || $0.time < 0 || !(0...1).contains($0.velocity) || $0.roll < 1 })
            {
                say("rhythm \(r.name) is broken")
            }
        }
        for t in s.tracks {
            if !(-60...12).contains(t.volume) || !(-1...1).contains(t.pan) { say("\(t.name): level \(t.volume), pan \(t.pan)") }
            for k in t.sends.keys where !ts.contains(k) { say("\(t.name) sends to nowhere") }
            if let x = t.output, !ts.contains(x) { say("\(t.name) goes to nowhere") }
            for e in t.effects { if let c = e.sidechain, !ts.contains(c) { say("\(t.name) listens to nobody") } }
            if let f = t.sound?.sampler?.file, !files.contains(f) { say("\(t.name): its sample is gone") }
        }
        return o
    }
    static func monkey(_ a: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        let seed = UInt64(env["COMPOSR_PART"] ?? "") ?? 1
        let secs = Double(env["COMPOSR_SECONDS"] ?? "") ?? 55
        var d = Dice(s: (seed &+ 1) &* 0x9E37_79B9_7F4A_7C15)
        print("careless user \(seed)")
        await wait(0.5)
        a.newSong(named: "Careless \(seed)")
        a.keepFresh()
        let w = main!
        let size = w.frame.size
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        var steps = 0
        var last = ""
        let log = AppModel.home.appendingPathComponent("steps.txt")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let trace = try? FileHandle(forWritingTo: log)
        var worst = (0.0, "")
        var bad: [String] = []
        var trail: [String] = []
        let wav = AppModel.home.appendingPathComponent("m.wav")
        try? AudioFiles.write([(0..<30000).map { sin(Float($0) * 0.05) * exp(-Float($0) / 6000) }], to: wav)
        func pick<T>(_ x: [T]) -> T? { x.randomElement(using: &d) }
        func num(_ r: ClosedRange<Double>) -> Double { Double.random(in: r, using: &d) }
        func canvases() -> [NSView] {
            var o: [NSView] = []
            func go(_ v: NSView) {
                if v.isHidden { return }
                if v is TimeCanvas || v is NoteCanvas || v is VelocityLane || v is KeyNames { o.append(v) }
                v.subviews.forEach(go)
            }
            w.contentView.map(go)
            return o
        }
        var n = 0
        func ev(_ v: NSView, _ t: NSEvent.EventType, _ p: CGPoint, _ c: Int, _ m: NSEvent.ModifierFlags) -> NSEvent {
            n += 1
            return NSEvent.mouseEvent(
                with: t, location: v.convert(p, to: nil), modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: n, clickCount: c, pressure: 1)!
        }
        func gesture() async -> String {
            guard let v = pick(canvases()) else { return "nothing to touch" }
            let r = v.visibleRect
            guard r.width > 4, r.height > 4 else { return "too small" }
            let p = CGPoint(x: num(r.minX...r.maxX), y: num(r.minY...r.maxY))
            let q = CGPoint(x: num(r.minX - 40...r.maxX + 40), y: num(r.minY - 40...r.maxY + 40))
            let m: NSEvent.ModifierFlags = pick([[], [], [], [.shift], [.option], [.command], [.option, .command]])!
            let name = String(describing: type(of: v))
            let kind = Int.random(in: 0..<10, using: &d)
            trace?.write(Data("\(name) \(kind) \(Int(p.x)),\(Int(p.y))?\n".utf8))
            v.mouseMoved(with: ev(v, .mouseMoved, p, 0, []))
            switch kind {
            case 0...2:
                v.mouseDown(with: ev(v, .leftMouseDown, p, 1, m))
                v.mouseUp(with: ev(v, .leftMouseUp, p, 1, m))
                return "click \(name)"
            case 3, 4:
                for c in 1...2 {
                    v.mouseDown(with: ev(v, .leftMouseDown, p, c, m))
                    v.mouseUp(with: ev(v, .leftMouseUp, p, c, m))
                }
                return "double-click \(name)"
            case 5...7:
                v.mouseDown(with: ev(v, .leftMouseDown, p, 1, m))
                for i in 1...6 {
                    v.mouseDragged(
                        with: ev(
                            v, .leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * CGFloat(i) / 6, y: p.y + (q.y - p.y) * CGFloat(i) / 6), 1,
                            m))
                    if i == 3 { await wait(0.01) }
                }
                v.mouseUp(with: ev(v, .leftMouseUp, q, 1, m))
                return "drag \(name)"
            default:
                guard let menu = v.menu(for: ev(v, .rightMouseDown, p, 1, [])) else { return "no menu on \(name)" }
                func flat(_ x: NSMenu) -> [NSMenuItem] {
                    x.items.flatMap { i in i.submenu.map(flat) ?? (i.isSeparatorItem || !i.isEnabled ? [] : [i]) }
                }
                guard let i = pick(flat(menu).filter { !$0.title.contains("…") || $0.title.hasPrefix("Ask Claude") }), let s = i.action
                else { return "an empty menu" }
                _ = (i.target as? NSObject)?.perform(s, with: i)
                return "\(name) menu: \(i.title)"
            }
        }
        /// Presses a real button of the window, found the way VoiceOver finds it.
        func button() -> String {
            if Int.random(in: 0...3, using: &d) == 0, let v = pick(canvases().compactMap { $0 as? TimeCanvas }), let q = pick(v.spots) {
                q.press()
                return "VoiceOver: \(q.label)"
            }
            var o: [(NSAccessibilityProtocol, String)] = []
            func go(_ x: Any, _ depth: Int) {
                guard depth < 40, o.count < 400, let e = x as? NSAccessibilityProtocol else { return }
                let r = e.accessibilityRole()
                let t = e.accessibilityLabel() ?? e.accessibilityTitle() ?? ""
                if r == .button || r == .checkBox || r == .radioButton, e.isAccessibilityEnabled(), !t.isEmpty { o.append((e, t)) }
                (e.accessibilityChildren() ?? []).forEach { go($0, depth + 1) }
            }
            go(w, 0)
            let no = [
                "open", "import", "folder", "sign", "connect", "install", "quit", "close", "minimize", "zoom", "full screen", "export",
                "finder", "trash", "…", "record", "show sounds", "songs", "new beat", "instrument",
            ]
            guard let (e, t) = pick(o.filter { x in !no.contains { x.1.lowercased().contains($0) } }) else { return "no buttons" }
            _ = e.accessibilityPerformPress()
            return "press \(t)"
        }
        func act() -> String {
            let s = a.song
            let ids = s.tracks.map(\.id)
            let regions = s.arrangement.map(\.id)
            let L = s.barLength
            func bar() -> Double { Double(Int.random(in: 0...24, using: &d)) * L }
            func choose() {
                let x = bar()
                a.regionsPicked = []
                a.span = TimeSpan(
                    a: x, b: x + L * Double(Int.random(in: 1...8, using: &d)),
                    tracks: Set(ids.filter { _ in Int.random(in: 0...2, using: &d) > 0 }))
            }
            switch Int.random(in: 0..<66, using: &d) {
            case 54, 55:
                // Several of one kind chosen together, and something set for all of them.
                guard let t = pick(ids) else { return "" }
                let mine = s.regions(on: t).map(\.use.id)
                guard let u = pick(mine) else { return "" }
                a.open(region: u)
                a.regionsPicked = Set(mine)
                let v = num(0...1)
                if s.track(t)?.kind == .audio {
                    a.editClips("monkey") {
                        $0.gain = v * 6
                        $0.tuning.turn(v > 0.5)
                    }
                    return "set several recordings"
                }
                a.changeFeel("swing") { $0.swing = 50 + v * 20 }
                if v > 0.6 { a.setLength(.legato) }
                return "groove of several regions"
            case 56:
                a.toggleStepInput()
                return "step input"
            case 57, 58, 59:
                if let t = pick(s.parts.filter { $0.kind == .instrument }.map(\.id)) { a.trackID = t }
                if !a.stepInput.on { a.toggleStepInput() }
                for _ in 0..<4 {
                    let p = Int.random(in: 48...72, using: &d)
                    let both = Bool.random(using: &d)
                    a.down(p, 0.8)
                    if both { a.down(p + 4, 0.6) }
                    a.up(p)
                    if both { a.up(p + 4) }
                    if Int.random(in: 0...3, using: &d) == 0 { a.step(rest: pick([-2, 1, 3])!) }
                    if Int.random(in: 0...5, using: &d) == 0 { a.stepBack() }
                }
                return "notes step by step"
            case 60:
                if let t = pick(s.tracks.map(\.id)) { a.soloAlone(t, pad: pick([nil, nil, 36])!) }
                return "solo alone"
            case 61:
                if let t = pick(ids), let c = s.regions(on: t).compactMap({ s.clip(in: $0.use.id) }).first { a.spreadVoice(c.id, on: t) }
                return "one voice for all"
            case 62:
                if let x = pick(s.tracks), let c = s.saved(channel: x.id), let t = pick(s.tracks.filter { $0.kind == x.kind }) {
                    var c = c
                    if s.tracks.count < 14, Int.random(in: 0...3, using: &d) == 0 {
                        let n = "Bus \(Int.random(in: 1...3, using: &d))"
                        c.sends.append(SavedChannel.Send(bus: newID(), name: n, level: -12, early: true))
                    }
                    a.edit { $0.use(c, on: t.id) }
                }
                return "a kept channel"
            case 63:
                a.regionsPicked = Set(regions.filter { _ in Int.random(in: 0...2, using: &d) == 0 })
                a.unloopPicked()
                return "rounds into regions"
            case 64:
                if let u = pick(regions) { a.edit { $0.change(clipIn: u) { $0.dropSilentTakes() } } }
                return "drop silent takes"
            case 65:
                a.curvesFollow.toggle()
                a.showsTime.toggle()
                return "settings"
            case 0:
                if let t = pick(a.song.parts.map(\.id)) { a.newRegion(on: t, at: bar()) }
                return "new region"
            case 1:
                if let u = pick(regions) {
                    a.regionsPicked = [u]
                    a.span = nil
                    a.open(region: u)
                }
                return "open a region"
            case 2:
                if let u = pick(regions) {
                    a.regionsPicked = [u]
                    a.span = nil
                    a.deleteSelection()
                }
                return "delete a region"
            case 40:
                choose()
                a.repeatSelection(Int.random(in: 1...3, using: &d), linked: Bool.random(using: &d))
                return "repeat bars"
            case 41:
                choose()
                a.removeTime()
                return "take time out"
            case 42:
                a.insertBars(Int.random(in: 1...4, using: &d), at: bar())
                return "put bars in"
            case 43:
                a.regionsPicked = Set(regions.filter { _ in Int.random(in: 0...3, using: &d) == 0 })
                a.joinRegions()
                return "join"
            case 44:
                a.addPart(at: bar())
                return "name a part"
            case 45:
                if let m = pick(s.markers ?? []) { a.repeatPart(m.id) }
                return "repeat a part"
            case 46:
                let x = bar()
                let v = num(60...180)
                a.edit { $0.setTempo(v, from: x) }
                return "tempo change"
            case 47:
                let x = bar()
                let k = Key(Int.random(in: 0...11, using: &d), .minor)
                a.edit { $0.setKey(k, from: x) }
                return "key change"
            case 48:
                if let t = pick(ids) { a.hide(t) }
                a.showsHidden = Bool.random(using: &d)
                return "hide a track"
            case 49:
                a.listing.toggle()
                return "event list"
            case 50:
                a.autoWrite = pick([.off, .touch, .latch])!
                if let t = pick(ids) {
                    let v = num(-30...6)
                    a.editTrack(t, "volume") { $0.volume = v }
                }
                return "write automation"
            case 51:
                if let u = pick(regions) { a.edit { $0.unlink(u) } }
                return "unlink"
            case 52:
                choose()
                a.deleteSelection()
                return "delete bars"
            case 53:
                a.showLane(pick([nil, .bend, .mod, .sustain])!)
                return "lane"
            case 3:
                if s.tracks.count < 14, let p = pick(Library.presets) { a.addSound(p) }
                return "add a sound"
            case 4:
                if let t = pick(ids), s.tracks.count > 5 { a.deleteTrack(t) }
                return "delete a channel"
            case 5:
                if let t = pick(ids), s.tracks.count < 14 { a.duplicateTrack(t) }
                return "duplicate a channel"
            case 6:
                if let t = pick(ids) { a.moveTrack(t, by: Int.random(in: -3...3, using: &d)) }
                return "move a channel"
            case 7:
                if let t = pick(ids) { a.trackID = t }
                return "pick a channel"
            case 8:
                a.setBars(Int.random(in: 1...9, using: &d))
                return "change length"
            case 9:
                a.setGrid(pick([0.5, 0.25, 0.125, 1.0 / 3])!)
                return "change steps"
            case 10:
                a.setSwing(num(50...70))
                return "swing"
            case 11:
                a.doubleSection()
                if (a.section?.bars ?? 0) > 16 { a.setBars(4) }
                return "double"
            case 12:
                a.pickAll()
                return "select all"
            case 13:
                a.copyPicked()
                a.pasteNotes()
                return "copy and paste"
            case 14:
                a.nudgePicked(pick([-0.25, 0.25, 1, 1.0 / 96])!) { $0 + 1 }
                return "nudge"
            case 15:
                a.deletePicked()
                return "delete notes"
            case 16:
                a.stretchPicked(pick([0.5, 2])!)
                return "stretch"
            case 17:
                a.splitRegions(at: bar())
                return "split regions"
            case 18:
                a.togglePlay()
                return "play"
            case 19:
                a.screen = pick(Screen.allCases)!
                return "screen"
            case 20:
                a.pane = pick(AppModel.Pane.allCases)!
                return "pane"
            case 21:
                a.tab = pick(PartTab.allCases)!
                return "tab"
            case 22:
                a.lyricsOpen = Bool.random(using: &d)
                a.panelOpen = Bool.random(using: &d)
                a.claudeOpen = Bool.random(using: &d)
                return "panel"
            case 23:
                a.toggleBrowser()
                return "browser"
            case 24:
                a.keysOpen.toggle()
                return "keyboard"
            case 25:
                let m = pick([(3, 4), (4, 4), (5, 4), (7, 8), (6, 8)])!
                a.edit { $0.setMeter(m.0, m.1) }
                return "meter"
            case 26:
                a.transposeSong(Int.random(in: -3...3, using: &d))
                return "transpose"
            case 27:
                a.edit { $0.key = Key(Int.random(in: 0...11, using: &d), Scale.allCases.randomElement(using: &d)!) }
                return "key"
            case 28:
                if let u = pick(regions) { a.regionsPicked = [u] }
                a.repeatSelection(1, linked: true)
                return "linked copy"
            case 29:
                a.setChords(
                    Progression.parse(pick(["Am | F | C | G", "Dm7 G7 | C", "Eb | Bb/D"])!, barLength: s.barLength)!.filter {
                        $0.beat < a.sectionLength - 0.01
                    })
                return "chords"
            case 30:
                if s.files.count < 6 { a.addSample(wav) }
                return "sample"
            case 33:
                a.splitAtPlayhead()
                return "split"
            case 34:
                a.quantize()
                return "quantize"
            case 35:
                a.toggleCycle()
                return "loop"
            case 36:
                a.glide(to: bar())
                return "glide to a tempo"
            case 37:
                if let t = pick(ids) { a.solo(t, pad: pick([36, 38, nil])!) }
                return "solo"
            case 38:
                a.seek(num(0...60))
                return "move the playhead"
            case 31:
                if s.files.count < 6 {
                    a.drop(wav, at: bar(), on: pick(ids + [nil])!)
                }
                return "sound onto a track"
            case 32:
                a.clearPattern()
                return "clear"
            default:
                let k = Action.all(a).filter {
                    !$0.title.contains("…")
                        && ![
                            "New Song", "Move Song to Trash", "Record", "Show in Finder", "Duplicate Song", "Capture Last Performance",
                            "Detect Key", "Balance Levels",
                        ].contains($0.title) && $0.on
                }
                if let x = pick(k) {
                    x.run()
                    return "command \(x.title)"
                }
                return ""
            }
        }
        let end = Date().addingTimeInterval(secs)
        let was = a.song
        var start = was
        var lost = a.stepMark - a.undoStack.count
        func differ(_ x: Song, _ y: Song) -> String {
            SongDiff.changes(from: x, to: y).prefix(4).map { "\($0.what) \($0.detail)" }.joined(separator: "; ")
                + (x.rhythms != y.rhythms ? " rhythms" : "") + (x.feels != y.feels ? " feels" : "") + (x.files != y.files ? " files" : "")
                + (x.tracks != y.tracks ? " tracks" : "") + (x.arrangement != y.arrangement ? " blocks" : "")
        }
        while Date() < end, bad.count < 5 {
            let t0 = CACurrentMediaTime()
            let what: String
            switch Int.random(in: 0..<20, using: &d) {
            case 0..<9: what = await gesture()
            case 9, 10:
                trace?.write(Data("button?\n".utf8))
                what = button()
            case 11:
                a.undo()
                what = "undo"
            case 12:
                a.redo()
                what = "redo"
            default:
                trace?.write(Data("act?\n".utf8))
                what = act()
            }
            let ms = (CACurrentMediaTime() - t0) * 1000
            if ms > worst.0 { worst = (ms, what) }
            steps += 1
            last = what
            // Written down step by step, so a crash leaves behind what led to it.
            trace?.write(Data("\(steps) \(Int(w.contentView?.bounds.width ?? 0)) \(what)\n".utf8))
            trail.append(what)
            if trail.count > 8 { trail.removeFirst() }
            if env["COMPOSR_TRAIL"] != nil {
                print(steps, what)
                fflush(stdout)
            }
            a.exporting = false
            a.jotting = false
            a.replacing = nil
            a.referencing = false
            a.versions = false
            a.showStart = false
            a.renaming = false
            a.trashing = nil
            a.learn = nil
            for p in problems(a.song) { bad.append("\(p), after: \(trail.joined(separator: " › "))") }
            if bad.isEmpty == false { break }
            if !a.song.parts.isEmpty, a.song.track(a.trackID ?? "") == nil { bad.append("no channel is selected, after \(what)") }
            // Between regions nothing is open. What is open has to be there, and on the track that's chosen.
            if let u = a.useID, a.song.region(u) == nil { bad.append("a region is open that's gone, after \(what)") }
            if let x = a.sectionID, a.song.section(x) == nil { bad.append("notes are open that are gone, after \(what)") }
            if steps % 6 == 0 {
                await wait(0.03)
                if let x = broken(w, size) {
                    await wait(0.5)
                    if broken(w, size) != nil { bad.append("\(x), after: \(trail.joined(separator: " › "))") }
                }
            } else {
                await Task.yield()
            }
            if steps % 150 == 0 {
                a.stop()
                a.stop()
                let now = a.song
                a.saveNow()
                if let (b, _) = try? ProjectStore(url: a.store!.url).load() {
                    if b != now { bad.append("saving and opening changed the song") }
                } else {
                    bad.append("the saved song can't be opened")
                }
                let many = a.undoStack.count
                var k = 0
                while a.canUndo, k < 1100 {
                    a.undo()
                    k += 1
                }
                _ = many
                if a.stepMark - a.undoStack.count == lost, a.song != start {
                    bad.append("undoing \(k) steps didn't lead back to the start: \(differ(start, a.song))")
                }
                for _ in 0..<k { a.redo() }
                if a.song != now { bad.append("redoing \(k) steps didn't lead back: \(differ(now, a.song))") }
                if !a.engine.renderer.peakL.value.isFinite { bad.append("the sound broke") }
                _ = a.engine.renderer.peakL.take()
                if a.song.sections.count > 24 || a.song.arrangement.count > 80 {
                    a.newSong(named: "Careless \(seed) again")
                    a.keepFresh()
                    start = a.song
                    lost = a.stepMark - a.undoStack.count
                }
            }
        }
        await wait(0.6)
        check(bad.isEmpty, "\(steps) careless steps do no harm", bad.prefix(4).joined(separator: "\n      "))
        print(
            String(
                format: "slowest step %.0f ms (%@), dropouts %d, last: %@", worst.0, worst.1,
                a.engine.renderer.overloads.load(ordering: .relaxed), last))
        a.leave()
        print(failures == 0 ? "unharmed" : "\(failures) failed")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }
}
