import AppKit

/// Test copies run on a Mac somebody is working on. They stay behind every other window, never take the keyboard, and neither beep nor touch the trackpad.
@MainActor enum Quiet {
    static let on = ProcessInfo.processInfo.environment["COMPOSR_SELFTEST"] != nil
    private static let hidden = ProcessInfo.processInfo.environment["COMPOSR_HIDDEN"] != nil
    /// Below all ordinary windows, whatever a window asks for.
    private static let floor = Int(CGWindowLevelForKey(.desktopIconWindow)) - 1
    private final class Still: NSObject, NSHapticFeedbackPerformer {
        func perform(_ p: NSHapticFeedbackManager.FeedbackPattern, performanceTime: NSHapticFeedbackManager.PerformanceTime) {}
    }
    private static let still = Still()

    /// Before the first window is there.
    static func begin() {
        guard on else { return }
        // The trackpad, also for what the system's own sliders do.
        let none: @convention(block) (AnyObject) -> AnyObject = { _ in MainActor.assumeIsolated { still } }
        swap(object_getClass(NSHapticFeedbackManager.self)!, "defaultPerformer", none)
        // The beep for a key nobody wants.
        let quiet: @convention(block) (AnyObject, Selector?) -> Void = { _, _ in }
        swap(NSResponder.self, "noResponderFor:", quiet)
        // Never to the front.
        let stay: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
        swap(NSApplication.self, "activateIgnoringOtherApps:", stay)
        let stay2: @convention(block) (AnyObject) -> Void = { _ in }
        swap(NSApplication.self, "activate", stay2)
        // Every window, also sheets, popovers and menus of the app, at the bottom.
        let sel = NSSelectorFromString("setLevel:")
        if let m = class_getInstanceMethod(NSWindow.self, sel) {
            typealias F = @convention(c) (AnyObject, Selector, Int) -> Void
            let was = unsafeBitCast(method_getImplementation(m), to: F.self)
            let low: @convention(block) (AnyObject, Int) -> Void = { w, _ in was(w, sel, MainActor.assumeIsolated { floor }) }
            method_setImplementation(m, imp_implementationWithBlock(low))
        }
        for n in ["orderWindow:relativeTo:"] {
            let s = NSSelectorFromString(n)
            guard let m = class_getInstanceMethod(NSWindow.self, s) else { continue }
            typealias F = @convention(c) (AnyObject, Selector, Int, Int) -> Void
            let was = unsafeBitCast(method_getImplementation(m), to: F.self)
            let it: @convention(block) (AnyObject, Int, Int) -> Void = { w, how, other in
                // Without a window at all, for talking to Claude while somebody works on this Mac.
                if hidden, how != NSWindow.OrderingMode.out.rawValue { return }
                MainActor.assumeIsolated { (w as? NSWindow).map(sink) }
                was(w, s, how, other)
            }
            method_setImplementation(m, imp_implementationWithBlock(it))
        }
        // A menu that a click opens waits for somebody to choose. Nobody is there, so half of the time its first command is taken, and otherwise it's closed.
        var turn = false
        let choose: @convention(block) (NSMenu, NSMenuItem?, NSPoint, NSView?) -> Bool = { m, _, _, _ in
            MainActor.assumeIsolated {
                turn.toggle()
                m.update()
                if turn, let i = m.items.firstIndex(where: { $0.isEnabled && $0.action != nil && $0.submenu == nil }) { m.performActionForItem(at: i) }
            }
            return turn
        }
        swap(NSMenu.self, "popUpMenuPositioningItem:atLocation:inView:", choose)
        // Covered by other windows, it would stop drawing and never finish an animation.
        let seen: @convention(block) (AnyObject) -> UInt = { _ in NSWindow.OcclusionState.visible.rawValue }
        swap(NSWindow.self, "occlusionState", seen)
    }
    private static func sink(_ w: NSWindow) {
        if w.level.rawValue != floor { w.level = NSWindow.Level(floor) }
        if !w.ignoresMouseEvents { w.ignoresMouseEvents = true }
        w.collectionBehavior.formUnion([.ignoresCycle, .stationary])
    }
    private static func swap(_ c: AnyClass, _ n: String, _ block: Any) {
        guard let m = class_getInstanceMethod(c, NSSelectorFromString(n)) else { return }
        method_setImplementation(m, imp_implementationWithBlock(block))
    }
}
/// The system's sound for "that doesn't work here".
@MainActor func beep() { if !Quiet.on { NSSound.beep() } }
