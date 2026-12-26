import AppKit
import MediaPlayer

/// The Mac's previous, play/pause and next keys, headphone buttons, and the controls in Control Center.
@MainActor enum MediaKeys {
    private static var installed = false, last = "", timer: Timer?
    static func install(_ app: AppModel) {
        if installed || ProcessInfo.processInfo.environment["COMPOSR_SILENT"] != nil { return }
        installed = true
        let c = MPRemoteCommandCenter.shared()
        func on(_ k: MPRemoteCommand, _ f: @escaping @MainActor () -> Void) {
            k.isEnabled = true
            k.addTarget { _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        f()
                        update(app)
                    }
                }
                return .success
            }
        }
        on(c.togglePlayPauseCommand) { if app.isOpen, !app.showStart { app.togglePlay() } }
        on(c.playCommand) { if app.isOpen, !app.showStart, !app.playing { app.play() } }
        on(c.pauseCommand) { if app.playing { app.stop() } }
        on(c.stopCommand) { if app.playing { app.stop() } }
        on(c.previousTrackCommand) { app.skipBack() }
        on(c.nextTrackCommand) { app.skipAhead() }
        for k in [
            c.skipForwardCommand, c.skipBackwardCommand, c.seekForwardCommand, c.seekBackwardCommand, c.changePlaybackPositionCommand,
        ] as [MPRemoteCommand] { k.isEnabled = false }
        // macOS sends the keys to whichever app played last, so Composr asks for them when you switch to it.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { claim(app) }
        }
        let t = Timer(timeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { update(app) } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        claim(app)
    }
    private static func claim(_ app: AppModel) {
        guard app.isOpen else { return }
        last = ""
        if !app.playing { MPNowPlayingInfoCenter.default().playbackState = .playing }
        update(app)
    }
    private static func update(_ app: AppModel) {
        guard app.isOpen else { return }
        let name = app.song.name
        let part = app.section?.name ?? ""
        let now = "\(name)|\(part)|\(app.playing)"
        guard now != last else { return }
        last = now
        let c = MPNowPlayingInfoCenter.default()
        c.nowPlayingInfo = [
            MPMediaItemPropertyTitle: name, MPMediaItemPropertyArtist: part, MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: app.playing ? 1.0 : 0.0,
        ]
        c.playbackState = app.playing ? .playing : .paused
    }
}
