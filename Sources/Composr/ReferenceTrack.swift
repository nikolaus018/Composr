import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

/// A finished song to hold your mix against. Its file stays where it is and never becomes part of your song.
@MainActor @Observable final class MixReference {
    private(set) var name: String?
    private(set) var loading = false
    private(set) var on = false
    /// Somebody else's song was turned down by this much, or up when negative, so both are equally loud.
    @ObservationIgnored private(set) var sound: Comparison?
    @ObservationIgnored private var mine: (edits: Int, lufs: Double)?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Which file goes with which song, by the song's folder.
    private static var paths: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "mixReferences") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "mixReferences") }
    }
    private func key(_ a: AppModel) -> String? { a.store?.url.path }
    /// A song that got another name keeps its reference.
    static func moved(_ a: URL, to b: URL) { if let p = paths.removeValue(forKey: a.path) { paths[b.path] = p } }
    /// Another song was opened: the reference it had comes back, switched off.
    func opened(_ a: AppModel) {
        clear(a, forget: false)
        guard let k = key(a), let p = Self.paths[k], FileManager.default.fileExists(atPath: p) else { return }
        name = Self.title(URL(fileURLWithPath: p))
    }
    private static func title(_ u: URL) -> String { u.deletingPathExtension().lastPathComponent }
    func clear(_ a: AppModel, forget: Bool = true) {
        work?.cancel()
        work = nil
        a.engine.compare(nil)
        sound = nil
        mine = nil
        name = nil
        on = false
        loading = false
        if forget, let k = key(a) { Self.paths[k] = nil }
    }
    func choose(_ u: URL, _ a: AppModel, play: Bool = true) {
        clear(a)
        name = Self.title(u)
        if let k = key(a) { Self.paths[k] = u.path }
        load(u, a, play: play)
    }
    private func load(_ u: URL, _ a: AppModel, play: Bool) {
        loading = true
        work = Task { [weak self, weak a] in
            let c = await Task.detached { () -> Comparison? in (try? AudioFiles.read(u)).flatMap { Comparison($0.channels) } }.value
            guard let self, let a, !Task.isCancelled else { return }
            loading = false
            guard let c else {
                clear(a)
                a.notice = "Composr can\u{2019}t play \(u.lastPathComponent)."
                return
            }
            sound = c
            a.engine.compare(c)
            if play { hear(true, a) }
        }
    }
    func toggle(_ a: AppModel) { hear(!on, a) }
    func hear(_ yes: Bool, _ a: AppModel) {
        guard let c = sound else {
            // Read from its file the first time it's wanted.
            if yes, !loading, let k = key(a), let p = Self.paths[k] { load(URL(fileURLWithPath: p), a, play: true) }
            return
        }
        on = yes
        c.hear(yes, mine: mine?.lufs ?? a.loudness.integrated)
        guard yes else { return }
        if mine?.edits != a.edits { measure(a) }
        if !a.playing { a.play() }
    }
    /// How loud all of the song is, worked out in the background: what happened to play last could have been the quiet intro.
    private func measure(_ a: AppModel) {
        let s = a.song
        let st = a.engine.store
        let e = a.edits
        work = Task { [weak self] in
            let v = await Task.detached(priority: .utility) { Exporter.measure(Exporter.render(s, store: st, tail: 0)).integrated }.value
            guard let self, !Task.isCancelled, let c = sound else { return }
            mine = (e, v)
            c.hear(on, mine: v)
        }
    }
    static func panel(_ a: AppModel) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.message = "Choose a finished song to hold your mix against. It stays where it is."
        if p.runModal() == .OK, let u = p.url { a.mixReference.choose(u, a) }
    }
}

/// Switches between the mix and a finished song.
struct ReferenceSwitch: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let r = app.mixReference
        if let n = r.name {
            HStack(spacing: 2) {
                Toggle(isOn: Binding(get: { r.on }, set: { r.hear($0, app) })) { Text("Reference") }.toggleStyle(.button).help(
                    "Hear \(n) instead of your mix, equally loud. Your song goes on silently, so you don\u{2019}t lose your place.")
                if r.loading { ProgressView().controlSize(.mini) }
                Menu("Reference Track", systemImage: "chevron.down") {
                    Section(n) {
                        Button("From Its Loudest Part") { r.sound.map { $0.go(to: $0.best) } }.disabled(r.sound == nil)
                        Button("From the Beginning") { r.sound?.go(to: 0) }.disabled(r.sound == nil)
                    }
                    Divider()
                    Button("Choose Another\u{2026}") { MixReference.panel(app) }
                    Button("Remove") { r.clear(app) }
                }.menuStyle(.borderlessButton).labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
            }
        } else {
            Button("Reference\u{2026}") { MixReference.panel(app) }.help("Choose a finished song to hold your mix against, equally loud")
        }
    }
}
