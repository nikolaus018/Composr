import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import SwiftUI

/// A remote control for a test copy: clicks, drags, scrolls and types at real places in the real window, one line at a time from a file, and answers with a picture.
/// It's how the program gets used by hand without taking anybody's screen or pointer. Points are counted from the top left of the window.
extension SelfTest {
    static func drive(_ a: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: env["COMPOSR_DRIVE"] ?? AppModel.home.path)
        let ask = dir.appendingPathComponent("ask")
        let answer = dir.appendingPathComponent("answer")
        var n = 0
        var idle = 0
        await wait(0.8)
        guard let m = main else { exit(1) }
        inFront(m)
        try? "ready".write(to: answer, atomically: true, encoding: .utf8)
        while idle < 6000 {
            guard let t = try? String(contentsOf: ask, encoding: .utf8), !t.isEmpty else {
                idle += 1
                await wait(0.05)
                continue
            }
            idle = 0
            try? FileManager.default.removeItem(at: ask)
            var said: [String] = []
            for l in t.split(separator: "\n") { said.append(await act(String(l), a, dir, &n)) }
            try? said.joined(separator: "\n").write(to: answer, atomically: true, encoding: .utf8)
        }
        a.leave()
        exit(0)
    }
    /// Clicks and drags in a window at the back are ignored, as they should be: the first one only brings it forward. This window thinks it's in front, so everything can be tried while somebody works in another app.
    private static var asked = false
    /// Whether NSApp says this window has the keyboard.
    static var typing = false
    /// The one that has it: the window on top when a line starts with +.
    static weak var typedIn: NSWindow?
    static func inFront(_ w: NSWindow) {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        let i = imp_implementationWithBlock(yes)
        for (c, n) in [
            (type(of: w) as AnyClass, "isKeyWindow"), (type(of: w) as AnyClass, "isMainWindow"), (type(of: NSApp!) as AnyClass, "isActive"),
        ] {
            let s = NSSelectorFromString(n)
            if let m = class_getInstanceMethod(c, s) { class_replaceMethod(c, s, i, method_getTypeEncoding(m)) }
        }
        // Only while a key goes in: asked at any other time, AppKit has to find out for itself that this window isn't the one, and make it so.
        if !asked {
            asked = true
            for n in ["keyWindow", "mainWindow"] {
                let s = NSSelectorFromString(n)
                guard let m = class_getInstanceMethod(type(of: NSApp!), s) else { continue }
                typealias F = @convention(c) (AnyObject, Selector) -> NSWindow?
                let was = unsafeBitCast(method_getImplementation(m), to: F.self)
                let it: @convention(block) (AnyObject) -> NSWindow? = { me in
                    MainActor.assumeIsolated { typing ? typedIn ?? main : nil } ?? was(me, s)
                }
                class_replaceMethod(type(of: NSApp!), s, imp_implementationWithBlock(it), method_getTypeEncoding(m))
            }
        }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: w)
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: w)
    }
    /// Lets AppKit finish with what was just done, as the next real key or click would. Undo steps end there, for one.
    static func turn() {
        if let e = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0)
        {
            NSApp.postEvent(e, atStart: false)
        }
    }
    /// A shortcut with every field filled in the way the keyboard does it. Events put together by hand differ in small things that menus look at.
    static func shortcut(_ c: String, _ m: NSEvent.ModifierFlags) async {
        var f: CGEventFlags = []
        if m.contains(.command) { f.insert(.maskCommand) }
        if m.contains(.shift) { f.insert(.maskShift) }
        if m.contains(.option) { f.insert(.maskAlternate) }
        if m.contains(.control) { f.insert(.maskControl) }
        guard
            let k = (0..<51).map(CGKeyCode.init).first(where: { q in
                CGEvent(keyboardEventSource: nil, virtualKey: q, keyDown: true).flatMap { e in
                    e.flags = []
                    return NSEvent(cgEvent: e)
                }?.charactersIgnoringModifiers?.lowercased() == c
            })
        else { return }
        for down in [true, false] {
            if let e = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: down) {
                e.flags = f
                if let x = NSEvent(cgEvent: e) { NSApp.sendEvent(x) }
            }
            await wait(0.05)
        }
    }
    /// The window on top: a popover, a sheet or an extra window if there is one.
    private static var front: NSWindow? {
        NSApp.windows.filter {
            $0.isVisible && $0.frame.width > 40 && !$0.className.contains("StatusBar") && !$0.className.contains("ToolTip")
        }.sorted {
            ($0.className.contains("Popover") ? 3 : $0.sheetParent != nil ? 2 : $0 === main ? 0 : 1)
                > ($1.className.contains("Popover") ? 3 : $1.sheetParent != nil ? 2 : $1 === main ? 0 : 1)
        }.first
    }
    private static func act(_ l: String, _ a: AppModel, _ dir: URL, _ n: inout Int) async -> String {
        let p = l.split(separator: " ").map(String.init)
        let on = p.first?.hasPrefix("+") == true
        let c = on ? String(p[0].dropFirst()) : p.first ?? ""
        guard let w = on ? front : main else { return "no window" }
        func f(_ i: Int) -> CGFloat { p.indices.contains(i) ? CGFloat(Double(p[i]) ?? 0) : 0 }
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: w.frame.height - y) }
        var held: NSEvent.ModifierFlags = []
        for x in p {
            switch x {
            case "+cmd": held.insert(.command)
            case "+shift": held.insert(.shift)
            case "+opt": held.insert(.option)
            default: break
            }
        }
        func ev(_ k: NSEvent.EventType, _ q: NSPoint, _ clicks: Int = 1) -> NSEvent {
            n += 1
            return NSEvent.mouseEvent(
                with: k, location: q, modifierFlags: held, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                context: nil, eventNumber: n, clickCount: clicks, pressure: 1)!
        }
        typedIn = w
        typing = ["key", "menu", "type"].contains(c)
        defer { typing = false }
        switch c {
        case "click", "double":
            let q = at(f(1), f(2))
            for k in 1...(c == "double" ? 2 : 1) {
                // In the background a list ignores the first click, as it should. Here it's told directly.
                if !w.isKeyWindow, var v = w.contentView?.superview?.hitTest(q) {
                    while !(v is NSTableView), let u = v.superview { v = u }
                    if let t = v as? NSTableView {
                        let i = t.row(at: t.convert(q, from: nil))
                        if i >= 0 {
                            t.selectRowIndexes([i], byExtendingSelection: p.contains("add"))
                            if k == 2 { _ = t.doubleAction.map { NSApp.sendAction($0, to: t.target, from: t) } }
                            continue
                        }
                    }
                }
                NSApp.postEvent(ev(.leftMouseUp, q, k), atStart: false)
                NSApp.sendEvent(ev(.leftMouseDown, q, k))
                await wait(0.03)
                NSApp.sendEvent(ev(.leftMouseUp, q, k))
                await wait(0.05)
            }
        // One press from start to end carries one number, as a real one does. Everything but the editors waits for what follows a press while it handles it, so that has to be there already.
        case "drag":
            let q = at(f(1), f(2))
            let z = at(f(3), f(4))
            let first = n + 1
            func d(_ k: NSEvent.EventType, _ q: NSPoint) -> NSEvent {
                n = first - 1
                return ev(k, q)
            }
            let path = (1...10).map { i in
                let k = CGFloat(i) / 10
                return NSPoint(x: q.x + (z.x - q.x) * k, y: q.y + (z.y - q.y) * k)
            }
            var hit = w.contentView?.superview?.hitTest(q)
            while let v = hit, !(v is TimeCanvas), !(v is NoteCanvas) { hit = v.superview }
            if hit == nil {
                for x in path { NSApp.postEvent(d(.leftMouseDragged, x), atStart: false) }
                NSApp.postEvent(d(.leftMouseUp, z), atStart: false)
                NSApp.sendEvent(d(.leftMouseDown, q))
                await wait(0.1)
                break
            }
            NSApp.sendEvent(d(.leftMouseDown, q))
            await wait(0.05)
            for x in path {
                NSApp.sendEvent(d(.leftMouseDragged, x))
                await wait(0.015)
            }
            NSApp.sendEvent(d(.leftMouseUp, z))
        // A two-finger click: lists what the menu offers, or picks from it. `context 300 200` or `context 300 200 > Velocity > Accent`.
        case "context":
            let q = at(f(1), f(2))
            let e = ev(.rightMouseDown, q)
            var v = w.contentView?.superview?.hitTest(q)
            var m: NSMenu?
            while m == nil, let x = v {
                m = x.menu(for: e)
                v = x.superview
            }
            guard var m else { return "no menu there" }
            let want = l.components(separatedBy: " > ").dropFirst()
            if want.isEmpty {
                return m.items.map {
                    $0.isSeparatorItem
                        ? "-"
                        : $0.title + ($0.isEnabled ? "" : " (off)") + ($0.state == .on ? " ✓" : "")
                            + ($0.submenu.map { " [" + $0.items.map(\.title).joined(separator: ", ") + "]" } ?? "")
                }.joined(separator: ", ")
            }
            for (i, t) in want.enumerated() {
                guard let j = m.items.firstIndex(where: { $0.title == t }) else { return "no menu item \(t): \(m.items.map(\.title))" }
                if i == want.count - 1 {
                    guard m.items[j].isEnabled else { return "\(t) is off" }
                    m.performActionForItem(at: j)
                } else if let s = m.items[j].submenu {
                    m = s
                }
            }
        case "pinch":
            var v = w.contentView?.superview?.hitTest(at(f(1), f(2)))
            while v != nil, !(v is TimeCanvas), !(v is NoteCanvas) { v = v?.superview }
            let z = (v?.convert(at(f(1), f(2)), from: nil)) ?? .zero
            if let c = v as? TimeCanvas {
                c.zoom(f(3), at: z)
            } else if let c = v as? NoteCanvas {
                c.zoom(f(3), 1, at: z)
            } else {
                return "nothing to zoom there"
            }
        // Records without a microphone: `sing 32` is thirty-two beats of a made-up voice, through everything a real take goes through. `sing 32 -0.4` sings flat.
        case "sing":
            guard a.track?.kind == .audio else { return "choose a voice first" }
            let from = a.readyVoice()
            let per = 60 / a.song.tempo * engineRate
            let n = Int(Double(f(1)) * per)
            let off = Double(f(2))
            let scale = a.song.key.scale.steps
            let tune = [0, 2, 4, 2, 1, 0, 4, 3]
            var ph = 0.0
            var x = [Float]()
            x.reserveCapacity(n)
            for i in 0..<n {
                let b = Double(i) / per
                let k = Int(b)
                let r = b - Double(k)
                let low = a.song.key.tonic > 6 ? 36 : 48
                let m = Double(low + a.song.key.tonic + scale[tune[k % 8] % scale.count]) + off + 0.12 * sin(b * 9)
                ph += 2 * .pi * 440 * pow(2, (m - 69) / 12) / engineRate
                let e = min(1, r * 25) * min(1, max(0, (0.86 - r) * 25))
                x.append(
                    Float((sin(ph) + 0.55 * sin(2 * ph) + 0.3 * sin(3 * ph) + 0.15 * sin(5 * ph)) * 0.2 * e)
                        + Float.random(in: -0.001...0.001))
            }
            a.keepVoice(Recording(channels: [x], passes: [0], passLength: Double(n) / engineRate, startBeat: from, dropped: 0))
            await wait(1)
        // What Claude does, the way Claude does it: `tool change {"why": "…", "do": […]}`.
        // Talking to the Claude in the panel, and what was said: `ask words`, `talk`.
        case "ask": a.assistant.chat.ask(p.dropFirst().joined(separator: " "))
        case "talk":
            let c = a.assistant.chat
            return (c.busy ? "BUSY \(c.doing)\n" : "DONE\n") + c.lines.suffix(6).map { "- \($0.text.prefix(1200))" }.joined(separator: "\n")
        case "tool":
            guard p.count > 1 else { return "which tool?" }
            let j = JSON.parse(Data(p.dropFirst(2).joined(separator: " ").utf8)) ?? .object([:])
            let r = await a.assistant.handle(p[1], j, "Claude")
            return (r.failed ? "REFUSED: " : "") + r.text
        // What VoiceOver finds: how many controls there are, and which of them have no name.
        // A string that's being tuned: `tune 45.3 45` goes from the first note to the second in two seconds.
        case "tune":
            let t = Date()
            let (from, to) = (Double(f(1)), Double(f(2)))
            a.madeUpPitch = { from + (to - from) * min(1, Date().timeIntervalSince(t) / 2) }
            a.tuner()
        case "draw":
            // draw <file.png> [all]: every other window of the app, or this one too, drawn by itself, for when the display is asleep. Glass and materials are missing in it.
            var n = 0
            // Without any window on screen, all of them are drawn: nothing of theirs is visible then.
            let hidden = ProcessInfo.processInfo.environment["COMPOSR_HIDDEN"] != nil
            for x in NSApp.windows where (x.isVisible || hidden) && (x != w || p.count > 2) {
                guard let v = x.contentView, v.bounds.width > 100 else { continue }
                v.layoutSubtreeIfNeeded()
                guard let b = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: b)
                try? b.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: p[1].replacingOccurrences(of: ".png", with: "\(n).png")))
                n += 1
            }
            return "\(n) drawn"
        case "mic":
            // mic <level>: somebody sings into a made-up microphone.
            let v = Float(f(1))
            a.mic.madeUp = { at in
                (0..<7200).map { i in
                    let t = at + Double(i) / 48000
                    let on = t.truncatingRemainder(dividingBy: 0.6) < 0.4
                    return on ? (1...20).reduce(Float(0)) { $0 + Float(sin(t * 140 * Double($1) * 2 * .pi)) / Float($1) } * v : 0.0001
                }
            }
            a.tuner(mic: true)
        case "names":
            var seen = 0
            var bare: [String] = []
            var depth = 0
            func walk(_ e: Any) {
                depth += 1
                defer { depth -= 1 }
                guard depth < 60, let x = e as? NSAccessibilityProtocol else { return }
                let r = x.accessibilityRole()
                if let r, [.button, .slider, .checkBox, .popUpButton, .menuButton, .textField, .radioButton, .incrementor].contains(r) {
                    seen += 1
                    let n =
                        [x.accessibilityLabel(), x.accessibilityTitle(), x.accessibilityHelp(), x.accessibilityPlaceholderValue()]
                        .compactMap { $0 }.first { !$0.isEmpty }
                        ?? (x.accessibilityTitleUIElement() as? NSAccessibilityProtocol)?.accessibilityLabel()
                    if n == nil {
                        let f = x.accessibilityFrame()
                        let w0 = w.frame
                        bare.append("\(r.rawValue) at \(Int(f.minX - w0.minX)),\(Int(w0.maxY - f.maxY)) \(Int(f.width))x\(Int(f.height))")
                    }
                }
                for c in x.accessibilityChildren() ?? [] { walk(c) }
            }
            walk(w)
            return "\(seen) controls, \(bare.count) without a name" + (bare.isEmpty ? "" : ": " + bare.prefix(30).joined(separator: "; "))
        case "memory": return String(format: "%.0f MB", memory())
        case "scroll":
            if let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-f(3)), wheel2: 0, wheel3: 0) {
                let s = w.convertPoint(toScreen: at(f(1), f(2)))
                e.location = CGPoint(x: s.x, y: (NSScreen.screens.first?.frame.height ?? 0) - s.y)
                if let x = NSEvent(cgEvent: e) { w.contentView?.hitTest(at(f(1), f(2)))?.scrollWheel(with: x) }
            }
        case "key":
            var m: NSEvent.ModifierFlags = []
            for x in p.dropFirst(2) {
                switch x {
                case "cmd": m.insert(.command)
                case "shift": m.insert(.shift)
                case "opt": m.insert(.option)
                default: break
                }
            }
            let named: [String: (UInt16, String)] = [
                "space": (49, " "), "esc": (53, "\u{1b}"), "return": (36, "\r"), "delete": (51, "\u{7f}"), "left": (123, "\u{F702}"),
                "right": (124, "\u{F703}"), "down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "tab": (48, "\t"),
            ]
            let k = named[p[1]] ?? (0, p[1])
            if m.contains(.command) {
                await shortcut(p[1].lowercased(), m)
                break
            }
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                let e = NSEvent.keyEvent(
                    with: t, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: w.windowNumber, context: nil, characters: k.1, charactersIgnoringModifiers: k.1, isARepeat: false,
                    keyCode: k.0)!
                NSApp.sendEvent(e)
                await wait(0.03)
            }
        case "type":
            (w.firstResponder as? NSTextView)?.insertText(
                p.dropFirst().joined(separator: " "), replacementRange: NSRange(location: NSNotFound, length: 0))
            if !(w.firstResponder is NSTextView) { return "nothing to type in" }
        case "focus":
            w.contentView.flatMap { v in
                func f(_ v: NSView) -> NSView? { v is NSTableView ? v : v.subviews.lazy.compactMap(f).first }
                return f(v)
            }.map { _ = w.makeFirstResponder($0) }
        case "look":
            // `look light contrast` is what Increase Contrast in System Settings does to colors.
            let strong = p.contains("contrast")
            NSApp.appearance =
                p.count > 1 && p[1] != "system"
                ? NSAppearance(
                    named: p[1] == "light"
                        ? strong ? .accessibilityHighContrastAqua : .aqua : strong ? .accessibilityHighContrastDarkAqua : .darkAqua) : nil
            await wait(0.5)
        case "front":
            inFront(w)
            await wait(0.6)
        // A window at the back is drawn grey. This one is drawn as if it were in front, so its colors can be judged from a photo.
        case "active":
            let on = p.last != "off"
            let yes: @convention(block) (AnyObject) -> Bool = { _ in on }
            for n in [
                "_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus", "_hasKeyAppearance", "_hasMainAppearance",
                "hasKeyAppearance",
                "hasMainAppearance",
            ] {
                let s = NSSelectorFromString(n)
                if let m = class_getInstanceMethod(type(of: w), s) {
                    class_replaceMethod(type(of: w), s, imp_implementationWithBlock(yes), method_getTypeEncoding(m))
                }
            }
            for n in on ? ["acquireKeyAppearance", "acquireMainAppearance"] : ["resignKeyAppearance", "resignMainAppearance"] {
                let s = NSSelectorFromString(n)
                if w.responds(to: s) { w.perform(s) }
            }
            await wait(0.6)
        case "who":
            return
                "cursor in \(w.firstResponder.map { "\(type(of: $0))" } ?? "nothing"), key window \(NSApp.keyWindow.map { $0 === w ? "this one" : "another" } ?? "none")"
        case "nameless":
            // Every control VoiceOver would stop at without a name to say.
            var o: [String] = []
            func go(_ x: Any, _ depth: Int, _ path: String) {
                guard depth < 60, o.count < 200, let e = x as? NSAccessibilityProtocol else { return }
                let r = e.accessibilityRole()
                let t =
                    [
                        e.accessibilityLabel(), e.accessibilityTitle(),
                        (e.accessibilityTitleUIElement() as? NSAccessibilityProtocol)?.accessibilityLabel(),
                    ]
                    .compactMap { $0 }.first { !$0.isEmpty } ?? ""
                let q = path + (t.isEmpty ? "" : "/" + t.prefix(24))
                let kinds: [NSAccessibility.Role] = [
                    .button, .checkBox, .radioButton, .slider, .popUpButton, .menuButton, .textField, .comboBox, .incrementor, .image,
                ]
                if let r, kinds.contains(r), t.isEmpty, e.accessibilityFrame().width > 0 {
                    let f = e.accessibilityFrame()
                    o.append(
                        "\(r.rawValue) \(Int(f.width))x\(Int(f.height)) at \(Int(f.minX - w.frame.minX)),\(Int(w.frame.maxY - f.maxY)) in \(q) value \(e.accessibilityValue() ?? "-") help \(e.accessibilityHelp() ?? "-")"
                    )
                }
                (e.accessibilityChildren() ?? []).forEach { go($0, depth + 1, q) }
            }
            NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
            await wait(0.3)
            for x in NSApp.windows where x.isVisible { go(x, 0, x.title) }
            return "\(o.count) nameless\n" + o.joined(separator: "\n")
        case "size": w.setContentSize(NSSize(width: f(1), height: f(2)))
        case "wait": await wait(f(1))
        case "open":
            if let id = a.song.sections.first(where: { $0.name == p.dropFirst().joined(separator: " ") })?.id {
                a.open(content: id)
            } else {
                a.open(URL(fileURLWithPath: p.dropFirst().joined(separator: " ")))
            }
        case "menu":
            let want = l.dropFirst(5).components(separatedBy: " > ")
            var m = NSApp.mainMenu
            for (i, t) in want.enumerated() {
                guard let j = m?.items.firstIndex(where: { $0.title == t }) else {
                    return "no menu item \(t): \(m?.items.map(\.title) ?? [])"
                }
                if i == want.count - 1 {
                    m?.update()
                    if m?.items[j].isEnabled != true { return "\(t) is off" }
                    m?.performActionForItem(at: j)
                } else {
                    m = m?.items[j].submenu
                    if let m {
                        m.delegate?.menuNeedsUpdate?(m)
                        m.update()
                    }
                }
            }
        case "keys": return "\(Keys.labels.joined(separator: " ")) | octave \(Keys.octaveKeys)"
        case "say": break
        // Messages that otherwise need a full disk or a long wait: `message text`, `broken text`, `busy 0.4 text`.
        case "reference":
            // The window for reference songs, photographed without ever being opened: `reference`, or `reference heard`.
            let v = NSHostingView(
                rootView: ReferenceView(p.count > 1 ? References.recent().first : nil).environment(a).background(
                    Color(nsColor: .windowBackgroundColor)))
            let x = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
            x.isReleasedWhenClosed = false
            x.contentView = v
            await wait(1)
            guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return "no picture" }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("reference.png"))
            return "photographed \(Int(v.fittingSize.width))x\(Int(v.fittingSize.height))"
        case "message": a.notice = p.dropFirst().joined(separator: " ")
        case "broken": a.saveError = p.count > 1 ? p.dropFirst().joined(separator: " ") : nil
        case "busy":
            a.finishing = p.count > 2 ? p.dropFirst(2).joined(separator: " ") : nil
            a.finished = p.count > 2 ? Double(p[1]) : nil
        case "settings":
            // The settings window, on the tab with this number.
            let n = Int(l.split(separator: " ").last ?? "") ?? 0
            for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                if let i = m.items.firstIndex(where: { $0.title.hasPrefix("Settings") }) {
                    m.performActionForItem(at: i)
                    break
                }
            }
            await wait(0.6)
            guard
                let w = NSApp.windows.first(where: {
                    $0.isVisible && $0.toolbar?.items.count ?? 0 > 1 && $0.identifier?.rawValue.hasPrefix("main") != true
                }),
                let t = w.toolbar, t.items.indices.contains(n)
            else { return "no settings window" }
            if let x = t.items[n].action { NSApp.sendAction(x, to: t.items[n].target, from: t.items[n]) }
            await wait(0.4)
            return "settings: \(t.items.map(\.label))"
        case "menus":
            var o: [String] = []
            for i in NSApp.mainMenu?.items ?? [] {
                guard let m = i.submenu else { continue }
                m.delegate?.menuNeedsUpdate?(m)
                m.update()
                o.append(
                    "\(i.title): "
                        + m.items.filter { !$0.isSeparatorItem && !$0.isHidden && !$0.isAlternate }.map {
                            "\($0.title)\($0.isEnabled ? "" : " (off)") \($0.keyEquivalent.isEmpty ? "" : "<\($0.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "")\($0.keyEquivalentModifierMask.contains(.option) ? "⌥" : "")⌘\($0.keyEquivalent)>")"
                        }.joined(separator: ", "))
            }
            return o.joined(separator: "\n")
        default: return "unknown: \(l)"
        }
        turn()
        await wait(0.3)
        let s = front ?? w
        if c == "say" || p.last == "shot" {}
        if let v = s.contentView?.superview ?? s.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("now.png"))
        }
        return
            "\(l) -> \(s === main ? "main" : s.className.prefix(30)) \(Int(s.frame.width))x\(Int(s.frame.height)) | \(a.section?.name ?? "-") / \(a.track?.name ?? "-") | \(a.screen) \(a.tab) \(a.pane) | \(a.playing ? "playing" : "stopped") \(String(format: "%.2f", a.engine.beat())) | steps \(a.undoStack.count) | open:\(a.browsing ? " browser" : "")\(a.panelOpen ? " track" : "")\(a.lyricsOpen ? " lyrics" : "")\(a.claudeOpen ? " claude" : "") (\(Int(a.browserWidth)) \(Int(a.inspectorWidth)) \(Int(a.columns.lyrics)) \(Int(a.columns.claude))) | \(a.notice ?? "")"
            + (a.showStart
                ? " | songs \(a.recents.count), picked \(a.songsPicked.map { $0.deletingPathExtension().lastPathComponent })" : "")
    }
}
