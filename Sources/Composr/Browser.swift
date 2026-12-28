import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

/// Sounds and your own samples. Click to hear, double-click or drag to use.
@MainActor @Observable final class Browser {
    enum Kind: String, CaseIterable {
        case sounds = "Sounds"
        case samples = "Samples"
    }
    var kind = Kind.sounds
    var query = ""
    var open: Set<String> = []
    /// Where the keyboard should go next. The list takes it and forgets it.
    enum Cursor { case search, list }
    var cursor: Cursor?
    /// Counts samples saved from songs, so the list shows them.
    var saved = 0
    var folders: [String] = UserDefaults.standard.stringArray(forKey: "sampleFolders") ?? [] {
        didSet { UserDefaults.standard.set(folders, forKey: "sampleFolders") }
    }
    /// Leaves out the sounds that came with Logic Pro and GarageBand.
    var hidesMac = UserDefaults.standard.bool(forKey: "hidesMacSounds") {
        didSet { UserDefaults.standard.set(hidesMac, forKey: "hidesMacSounds") }
    }
    var stars: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "stars") ?? []) {
        didSet { UserDefaults.standard.set(stars.sorted(), forKey: "stars") }
    }
    func addFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = true
        p.message = "Choose folders with your samples"
        if p.runModal() == .OK { for u in p.urls where !folders.contains(u.path) { folders.append(u.path) } }
    }
}
struct SampleFile: Identifiable, Hashable {
    var url: URL, folder: Bool
    var id: URL { url }
    var name: String { folder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent }
    static let types: Set<String> = ["wav", "aif", "aiff", "mp3", "m4a", "flac", "caf"]
    /// Folders that were read before, so moving around in a big library stays quick. Read again when something was added or removed.
    @MainActor private static var memo: [URL: (date: Date, files: [SampleFile])] = [:]
    @MainActor static func list(_ u: URL) -> [SampleFile] {
        let d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date ?? .distantPast
        if let m = memo[u], m.date == d { return m.files }
        let f = inside(u)
        if memo.count > 500 { memo = [:] }
        memo[u] = (d, f)
        return f
    }
    /// Read when a folder is opened, never before.
    @MainActor var children: [SampleFile]? { folder ? SampleFile.list(url) : nil }
    static func inside(_ u: URL) -> [SampleFile] {
        ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles))
            ?? []).compactMap { x in
                let d = (try? x.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                return d || types.contains(x.pathExtension.lowercased()) ? SampleFile(url: x, folder: d) : nil
            }.sorted { ($0.folder ? 0 : 1, $0.name.lowercased()) < ($1.folder ? 0 : 1, $1.name.lowercased()) }
    }
    static func search(_ q: String, _ roots: [String]) -> [SampleFile] {
        SampleIndex.shared.search(q, roots).prefix(300).sorted {
            ($0.kind == .kit ? 0 : 1, $0.name.lowercased()) < ($1.kind == .kit ? 0 : 1, $1.name.lowercased())
        }.map { SampleFile(url: $0.url, folder: $0.kind == .kit) }
    }
}
struct BrowserView: View {
    @Environment(AppModel.self) private var app
    @State private var pick: String?
    @State private var found: [SampleFile] = []
    @FocusState private var focus: Browser.Cursor?
    var body: some View {
        @Bindable var b = app.browser
        VStack(spacing: 0) {
            Picker("Browse", selection: $b.kind) { ForEach(Browser.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(
                .segmented
            ).labelsHidden().padding(.horizontal, 12).padding(.bottom, 8).onAppear { app.browserUp = Date() }
            List(selection: $pick) { if b.kind == .sounds { sounds(b) } else { samples(b) } }.listStyle(.sidebar).searchable(
                text: $b.query, placement: .sidebar, prompt: b.kind == .sounds ? "Search Sounds" : "Search Samples"
            ).searchFocused($focus, equals: .search).focused($focus, equals: .list).onChange(of: app.browsing) {
                // It slides away with the list still in it, and SwiftUI would go on giving the keys to that.
                if !app.browsing { focus = nil }
            }.onSubmit(of: .search) { b.cursor = .list }
                .onChange(of: b.cursor, initial: true) {
                    guard let c = b.cursor else { return }
                    b.cursor = nil
                    if c == .list {
                        guard let x = first(b) else {
                            beep()
                            return
                        }
                        if pick == nil || !b.query.isEmpty { pick = x }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focus = c }
                }
                .contextMenu(forSelectionType: String.self) { s in
                    if let x = s.first {
                        if x.hasPrefix(AppModel.mine) {
                            let n = String(x.dropFirst(AppModel.mine.count))
                            Button("Use for \(app.track?.name ?? "")") { app.useMine(n, on: app.trackID) }.disabled(!app.isPlayable)
                            Button("Add as New Track") { app.useMine(n) }
                            Divider()
                            Button("Remove from My Sounds", role: .destructive) { app.forgetSound(n) }
                        } else if Library.exists(x) {
                            if app.isPlayable, Library.preset(x).isDrums == app.isDrums {
                                Button("Use for \(app.track?.name ?? "")") { app.swap(app.trackID ?? "", Library.preset(x)) }
                            }
                            Button("Add as New Track") { app.addSound(Library.preset(x)) }
                            Button(b.stars.contains(x) ? "Remove from Favorites" : "Add to Favorites") {
                                b.stars.formSymmetricDifference([x])
                            }
                        } else if x.hasPrefix("/") {
                            let u = URL(fileURLWithPath: x)
                            if SampleKit(u) != nil {
                                Button("Use as Drum Kit") { app.use(sample: u) }
                            } else if !u.hasDirectoryPath {
                                if SampleTags.read(u).isLoop {
                                    Button("Add Loop to Song") { app.use(sample: u) }
                                }
                                Button("Add as Track") { app.addSample(u) }
                                Button("Use as Instrument") {
                                    app.asOne("Add \(u.deletingPathExtension().lastPathComponent)") {
                                        app.addSample(u)
                                        if let t = app.trackID { app.playOnKeys(t) }
                                    }
                                }
                                Button("Slice to Instrument") { app.chop(u) }
                            }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: x)]) }
                        }
                    }
                } primaryAction: { s in
                    if let x = s.first { use(x) }
                }
                .onChange(of: pick) { if let x = pick { Preview.shared.play(x) } else { Preview.shared.close() } }.onChange(of: b.kind) {
                    pick = nil
                    Preview.shared.close()
                }.background(ClickAgain { if pick != nil { Preview.shared.toggle() } })
            PreviewBar()
            if b.kind == .samples {
                Divider()
                HStack {
                    Button("Add Folder…", systemImage: "folder.badge.plus") { b.addFolder() }
                    Spacer()
                    if b.hidesMac, !SampleIndex.onThisMac.isEmpty { Button("Show Logic Sounds") { b.hidesMac = false } }
                }.buttonStyle(.borderless).padding(10)
            }
        }.task(id: "\(b.kind)\(b.query)\(b.folders)\(b.hidesMac)") {
            guard b.kind == .samples, !b.query.isEmpty else {
                found = []
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
            let q = b.query
            let r = app.sampleRoots
            found = await Task.detached { SampleFile.search(q, r) }.value
        }.onDisappear { Preview.shared.close() }
    }
    @ViewBuilder private func sounds(_ b: Browser) -> some View {
        if !b.query.isEmpty {
            let l = SoundNotes.named(b.query)
            let mine = Shelf.now.soundNames.filter { $0.localizedCaseInsensitiveContains(b.query) }
            if l.isEmpty, mine.isEmpty { ContentUnavailableView.search(text: b.query).listRowSeparator(.hidden) }
            ForEach(mine, id: \.self) { own($0) }
            ForEach(l) { sound($0) }
        } else {
            if !b.stars.isEmpty {
                SwiftUI.Section("Favorites") { ForEach(Library.presets.filter { b.stars.contains($0.name) }) { sound($0) } }
            }
            let _ = b.saved
            let mine = Shelf.now.soundNames
            if !mine.isEmpty { SwiftUI.Section("My Sounds") { ForEach(mine, id: \.self) { own($0) } } }
            SwiftUI.Section("All Sounds") {
                ForEach(["Drums"] + Library.categories.filter { $0 != "Drums" }, id: \.self) { c in
                    DisclosureGroup(
                        isExpanded: Binding(get: { b.open.contains(c) }, set: { if $0 { b.open.insert(c) } else { b.open.remove(c) } })
                    ) {
                        ForEach(Library.presets.filter { $0.category == c }) { sound($0) }
                    } label: {
                        // The whole row opens it, not only the small arrow.
                        Label(c == "Drums" ? "Drum Kits" : c, systemImage: SoundList.icon(c)).frame(
                            maxWidth: .infinity, alignment: .leading
                        )
                        .contentShape(Rectangle()).onTapGesture { if b.open.contains(c) { b.open.remove(c) } else { b.open.insert(c) } }
                    }
                }
            }
        }
    }
    /// What the keyboard comes to first.
    private func first(_ b: Browser) -> String? {
        if b.kind == .samples { return b.query.isEmpty ? pick : found.first?.url.path }
        if !b.query.isEmpty {
            let mine = Shelf.now.soundNames.first { $0.localizedCaseInsensitiveContains(b.query) }
            return mine.map { AppModel.mine + $0 } ?? SoundNotes.named(b.query).first?.name
        }
        let now = app.track?.sound?.sampler == nil ? app.track?.sound?.preset : nil
        return now.flatMap { n in b.open.contains(Library.preset(n).category) ? n : nil }
            ?? Library.presets.first { b.stars.contains($0.name) || b.open.contains($0.category) }?.name
    }
    private func own(_ n: String) -> some View {
        Label(n, systemImage: "star").lineLimit(1).tag(AppModel.mine + n).onDrag {
            NSItemProvider(object: "composr-\(AppModel.mine)\(n)" as NSString)
        }
    }
    private func sound(_ p: Preset) -> some View {
        HStack {
            Text(p.name).lineLimit(1)
            if app.isPlayable, app.track?.sound?.sampler == nil, app.track?.sound?.preset == p.name {
                Spacer(minLength: 4)
                Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityLabel("On this track")
            }
        }.tag(p.name).onDrag { NSItemProvider(object: "composr-sound:\(p.name)" as NSString) }
    }
    @ViewBuilder private func samples(_ b: Browser) -> some View {
        let mac = b.hidesMac ? [] : SampleIndex.onThisMac
        let _ = b.saved
        let mine = AppModel.hasSamples ? SampleFile.list(AppModel.mySamples) : []
        if b.folders.isEmpty, mac.isEmpty, mine.isEmpty {
            Text("Add the folders where you keep your samples. Click one to hear it, double-click to use it.").foregroundStyle(.secondary)
                .font(.callout).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        } else if !b.query.isEmpty {
            if found.isEmpty { ContentUnavailableView.search(text: b.query).listRowSeparator(.hidden) }
            ForEach(found) { file($0) }
        } else {
            if !mine.isEmpty { SwiftUI.Section("My Samples") { OutlineGroup(mine, children: \.children) { file($0) } } }
            ForEach(b.folders, id: \.self) { f in
                SwiftUI.Section {
                    OutlineGroup(SampleFile.list(URL(fileURLWithPath: f)), children: \.children) { file($0) }
                } header: {
                    Text((f as NSString).lastPathComponent).contextMenu { Button("Remove This Folder") { b.folders.removeAll { $0 == f } } }
                }
            }
            if !mac.isEmpty {
                SwiftUI.Section {
                    ForEach(mac, id: \.path) { m in
                        DisclosureGroup {
                            OutlineGroup(SampleFile.list(URL(fileURLWithPath: m.path)), children: \.children) { file($0) }
                        } label: {
                            Label(
                                m.name,
                                systemImage: m.name == "Drum Kits" ? SoundList.icon("Drums") : m.name == "Loops" ? "repeat" : "waveform")
                        }
                    }
                } header: {
                    Text("From Logic and GarageBand").contextMenu { Button("Hide These Sounds") { b.hidesMac = true } }
                }
            }
        }
    }
    private func file(_ f: SampleFile) -> some View {
        HStack(spacing: 6) {
            Label(f.name, systemImage: f.folder ? "folder" : "waveform").lineLimit(1)
            if !f.folder {
                let i = SampleInfo.line(f.url)
                if !i.isEmpty {
                    Spacer(minLength: 4)
                    Text(i).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
            }
        }.tag(f.url.path).onDrag { NSItemProvider(object: f.url as NSURL) }
    }
    private func use(_ x: String) {
        Preview.shared.stop()
        if x.hasPrefix(AppModel.mine) {
            app.useMine(String(x.dropFirst(AppModel.mine.count)))
        } else if Library.exists(x) {
            app.use(sound: Library.preset(x))
        } else {
            app.use(sample: URL(fileURLWithPath: x))
        }
    }
}
/// What's being heard from the list above, with a way to stop it.
private struct PreviewBar: View {
    var body: some View {
        let p = Preview.shared
        if p.what != nil {
            Divider()
            HStack(spacing: 8) {
                Button(p.playing ? "Stop" : "Play", systemImage: p.playing ? "stop.fill" : "play.fill") { p.toggle() }.labelStyle(.iconOnly)
                    .buttonStyle(.borderless).frame(width: 16).help(p.playing ? "Stop (Space)" : "Play again")
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).font(.callout).lineLimit(1).truncationMode(.middle)
                    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                        let t = p.time
                        ProgressView(value: min(1, t.all > 0 ? t.now / t.all : 0)).controlSize(.mini)
                    }
                }
            }.padding(.horizontal, 12).padding(.vertical, 8).accessibilityElement(children: .contain).accessibilityLabel("Preview")
        }
    }
}
/// A click on the row that's already selected, which a list itself says nothing about.
private struct ClickAgain: NSViewRepresentable {
    var act: () -> Void
    final class Spot: NSView {
        var act: () -> Void = {}
        private var watch: Any?
        override func viewDidMoveToWindow() {
            if let w = watch {
                NSEvent.removeMonitor(w)
                watch = nil
            }
            guard window != nil else { return }
            watch = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
                MainActor.assumeIsolated { self?.look(e) }
                return e
            }
        }
        private func look(_ e: NSEvent) {
            guard e.clickCount == 1, e.window === window, e.modifierFlags.intersection([.command, .shift, .control]).isEmpty,
                bounds.contains(convert(e.locationInWindow, from: nil)), let c = window?.contentView
            else { return }
            var v = c.hitTest(c.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
            while let x = v, !(x is NSTableView) {
                if x is NSButton { return }
                v = x.superview
            }
            guard let t = v as? NSTableView, t.selectedRow >= 0, t.row(at: t.convert(e.locationInWindow, from: nil)) == t.selectedRow else {
                return
            }
            if Preview.shared.playing {
                act()
            } else {
                // Not while it's being dragged, and not when a second click is about to use it.
                DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval) { [weak self] in
                    if NSEvent.pressedMouseButtons == 0, !Preview.shared.playing,
                        NSApp.currentEvent.map({ $0.clickCountIfClick < 2 }) ?? true
                    {
                        self?.act()
                    }
                }
            }
        }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Spot {
        let v = Spot()
        v.act = act
        return v
    }
    func updateNSView(_ v: Spot, context: Context) { v.act = act }
}
extension NSEvent { fileprivate var clickCountIfClick: Int { [.leftMouseDown, .leftMouseUp].contains(type) ? clickCount : 0 } }
