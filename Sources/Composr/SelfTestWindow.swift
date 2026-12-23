import AppKit
import ComposrCore
import ComposrEngine

/// The window itself: nothing may ever be pushed out of sight, whatever is opened, closed or resized, and however quickly.
extension SelfTest {
    static func start(_ t: String, _ a: AppModel) async {
        switch t {
        case "mic": await microphone(a); case "shots": await shots(a); case "hands": await hands(a); case "assist": await assist(a); case "window": await window(a); case "chat": await chat(a); case "beat": await beat(a)
        case "serve": await serve(a); case "speed": await speed(a); case "panels": await panels(a); case "organ": await organ(a); case "newchat": await newChat(a); case "monkey": await monkey(a); default: await run(a)
        }
    }
    static var main: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }
    /// What sticks out of the window, or nil when everything is in its place.
    static func broken(_ w: NSWindow, _ size: NSSize) -> String? {
        guard let c = w.contentView else { return "no content" }; let b = c.bounds; var bad: String?
        if abs(w.frame.width - size.width) > 1 || abs(w.frame.height - size.height) > 1 { return "the window became \(Int(w.frame.width))×\(Int(w.frame.height)) instead of \(Int(size.width))×\(Int(size.height))" }
        if w.contentMinSize.height > 660 || w.contentMinSize.width > 1000 { return "the window can't get smaller than \(w.contentMinSize)" }
        func look(_ v: NSView, _ inside: Bool) {
            if bad != nil || v.isHidden { return }; let r = v.convert(v.bounds, to: c), what = String(describing: type(of: v))
            if !inside, v is NSSplitView || v is NSScrollView || v is TimeCanvas || v is NSTextField, r.width > 0, r.minY < b.minY - 1 || r.maxY > b.maxY + 1 { bad = "\(what.prefix(40)) runs from \(Int(r.minY)) to \(Int(r.maxY)) in a window \(Int(b.height)) high" }
            for x in v.subviews { look(x, inside || v is NSScrollView) }
        }
        look(c, false); return bad
    }
    static func newChat(_ a: AppModel) async {
        print("new chat"); await wait(0.5); a.newSong(named: "New Chat"); let c = a.assistant.chat; a.assistant.open = true; for _ in 0..<60 where c.signedIn == nil { await wait(0.1) }
        for mix in [false, true] { for q in ["hi", "a much longer question that wraps over a few lines so the conversation is taller than one line"] {
            a.screen = mix ? .mix : .song; c.ask(q); while c.busy { await wait(0.02) }; await wait(0.3); let size = main!.frame.size; check(broken(main!, size) == nil, "talking, \(mix ? "mixer" : "song")", broken(main!, size) ?? ""); c.startOver(); await wait(0.5); check(broken(main!, size) == nil, "after a new chat, \(mix ? "mixer" : "song")", broken(main!, size) ?? "") } }
        a.leave(); print(failures == 0 ? "all in place" : "\(failures) failed"); exit(failures == 0 ? 0 : 1)
    }
    static func organ(_ a: AppModel) async {
        await wait(0.5); a.newSong(); for n in ["Jazz Organ", "Grand Piano", "Warm Pad"] where Library.exists(n) {
            a.addTrack(.instrument, preset: n); a.engine.flush(); await wait(0.3); let t = a.trackID!; a.down(60, 0.8); var o: [String] = []; for _ in 0..<12 { await wait(0.05); o.append(String(format: "%.3f", a.engine.currentPlan()?.strip(t)?.peakL.take() ?? -1)) }; print(n, o.joined(separator: " "), "clock", a.engine.renderer.clock.host, a.engine.renderer.load.value); a.up(60); await wait(0.3)
        }; exit(0)
    }
    static func panels(_ a: AppModel) async {
        print("panels"); await wait(0.4); a.newSong(named: "Panels"); guard let w = main else { check(false, "there's a window"); exit(1) }
        _ = await a.assistant.handle("change", ["why": "Test", "sure": true, "do": [["op": "add_track", "name": "Keys", "sound": "Grand Piano"], ["op": "notes", "track": "Keys", "notes": "1:1 C4 1, 1:3 G4 1"], ["op": "add_track", "name": "Voice", "kind": "audio"]]], "Claude")
        let chat = a.assistant.chat, all = (NSScreen.main?.visibleFrame.size).map { NSSize(width: $0.width, height: $0.height) } ?? NSSize(width: 1400, height: 850); a.assistant.open = true; for _ in 0..<60 where chat.signedIn == nil { await wait(0.1) }
        var tried = 0, worst: [String] = []
        // Three copies share the work, one window size each.
        let part = ProcessInfo.processInfo.environment["COMPOSR_PART"].flatMap(Int.init)
        for talk in [false, true] {
            if talk { chat.ask("hello there, this is a somewhat longer question so it takes several lines in the panel"); while chat.busy { await wait(0.02) } } else { chat.startOver() }
            for (k, size) in [NSSize(width: 960, height: 652), NSSize(width: 1180, height: 720), all].enumerated() where part == nil || part == k {
                w.setFrame(NSRect(origin: NSPoint(x: 0, y: (NSScreen.main?.visibleFrame.minY ?? 0)), size: size), display: true); await wait(0.3); let real = w.frame.size
                func open(_ n: String?) { if let n { a.panel(n == "Claude" ? .claude : n == "lyrics" ? .lyrics : .channel, true) } else { a.panelOpen = false } }
                for screen in ["steps", "roll", "voice", "curves", "mixer"] {
                    a.screen = .song; a.tab = .notes
                    switch screen { case "steps": a.pane = .steps; case "roll": a.pane = .roll; a.trackID = a.song.parts.first { $0.name == "Keys" }!.id; case "voice": a.trackID = a.song.parts.first { $0.name == "Voice" }!.id; a.pane = .roll; case "curves": a.tab = .automation; default: a.screen = .mix }
                    for n in ["Claude", "lyrics", "settings"] {
                        // Slowly, then closed and opened again before it has finished moving.
                        for pause in [0.4, 0.06] {
                            open(n); await wait(pause); open(nil); await wait(pause); if pause < 0.4 { open(n); await wait(0.05); open(nil); await wait(0.35) }
                            tried += 1; if let x = broken(w, real) { worst.append("\(n) closed over \(screen) at \(Int(size.width))×\(Int(size.height)), \(talk ? "talking" : "empty"): \(x)") }
                            open(n); await wait(0.35); tried += 1; if let x = broken(w, real) { worst.append("\(n) open over \(screen) at \(Int(size.width))×\(Int(size.height)), \(talk ? "talking" : "empty"): \(x)") }; if worst.count > 5 { break }
                        }
                        open(nil); await wait(0.05); if worst.count > 5 { break }
                    }
                    if worst.count > 5 { break }
                }
                if worst.count > 5 { break }
            }
            if worst.count > 5 { break }
        }
        check(worst.isEmpty, "everything stays in the window, \(tried) times", worst.prefix(6).joined(separator: "\n      ")); a.leave(); print(failures == 0 ? "all in place" : "\(failures) failed"); exit(failures == 0 ? 0 : 1)
    }
}
