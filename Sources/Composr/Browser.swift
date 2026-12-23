import SwiftUI
import UniformTypeIdentifiers
import ComposrCore
import ComposrEngine

/// Sounds and your own samples. Click to hear, double-click or drag to use.
@MainActor @Observable final class Browser {
    enum Kind: String, CaseIterable { case sounds = "Sounds", samples = "Samples" }
    var kind = Kind.sounds
    var query = ""
    var open: Set<String> = []
    var folders: [String] = UserDefaults.standard.stringArray(forKey: "sampleFolders") ?? [] { didSet { UserDefaults.standard.set(folders, forKey: "sampleFolders") } }
    var stars: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "stars") ?? []) { didSet { UserDefaults.standard.set(stars.sorted(), forKey: "stars") } }
    func addFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true; p.message = "Choose folders with your samples"; if p.runModal() == .OK { for u in p.urls where !folders.contains(u.path) { folders.append(u.path) } } }
}
struct SampleFile: Identifiable, Hashable {
    var url: URL, folder: Bool; var id: URL { url }; var name: String { folder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent }
    static let types: Set<String> = ["wav", "aif", "aiff", "mp3", "m4a", "flac", "caf"]
    /// Folders that were read before, so moving around in a big library stays quick. Read again when something was added or removed.
    @MainActor private static var memo: [URL: (date: Date, files: [SampleFile])] = [:]
    @MainActor static func list(_ u: URL) -> [SampleFile] {
        let d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date ?? .distantPast; if let m = memo[u], m.date == d { return m.files }
        let f = inside(u); if memo.count > 500 { memo = [:] }; memo[u] = (d, f); return f
    }
    /// Read when a folder is opened, never before.
    @MainActor var children: [SampleFile]? { folder ? SampleFile.list(url) : nil }
    static func inside(_ u: URL) -> [SampleFile] { ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []).compactMap { x in let d = (try? x.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true; return d || types.contains(x.pathExtension.lowercased()) ? SampleFile(url: x, folder: d) : nil }.sorted { ($0.folder ? 0 : 1, $0.name.lowercased()) < ($1.folder ? 0 : 1, $1.name.lowercased()) } }
    static func search(_ q: String, _ roots: [String]) -> [SampleFile] {
        let words = q.lowercased().split(separator: " "); var o: [SampleFile] = []
        for r in roots { guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: r), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }; for case let u as URL in e where types.contains(u.pathExtension.lowercased()) { let n = u.path.lowercased(); if words.allSatisfy({ n.contains($0) }) { o.append(SampleFile(url: u, folder: false)); if o.count >= 300 { return o } }; if Task.isCancelled { return o } } }
        return o
    }
}
struct BrowserView: View {
    @Environment(AppModel.self) private var app
    @State private var pick: String?
    @State private var found: [SampleFile] = []
    var body: some View {
        @Bindable var b = app.browser
        VStack(spacing: 0) {
            Picker("Browse", selection: $b.kind) { ForEach(Browser.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 12).padding(.bottom, 8)
            List(selection: $pick) { if b.kind == .sounds { sounds(b) } else { samples(b) } }.listStyle(.sidebar).searchable(text: $b.query, placement: .sidebar, prompt: b.kind == .sounds ? "Search Sounds" : "Search Samples")
                .contextMenu(forSelectionType: String.self) { s in if let x = s.first { if Library.exists(x) { if app.isPlayable, Library.preset(x).isDrums == app.isDrums { Button("Use for \(app.track?.name ?? "")") { app.swap(app.trackID ?? "", Library.preset(x)) } }; Button("Add as New Channel") { app.addSound(Library.preset(x)) }; Button(b.stars.contains(x) ? "Remove from Favorites" : "Add to Favorites") { b.stars.formSymmetricDifference([x]) } } else { Button("Add as Channel") { use(x) }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: x)]) } } } } primaryAction: { s in if let x = s.first { use(x) } }
                .onChange(of: pick) { if let x = pick { Library.exists(x) ? Preview.shared.play(Library.preset(x)) : Preview.shared.play(URL(fileURLWithPath: x)) } }
            if b.kind == .samples { Divider(); Button("Add Folder…", systemImage: "folder.badge.plus") { b.addFolder() }.buttonStyle(.borderless).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
        }.task(id: "\(b.kind)\(b.query)\(b.folders)") { guard b.kind == .samples, !b.query.isEmpty else { found = []; return }; try? await Task.sleep(for: .milliseconds(200)); if Task.isCancelled { return }; let q = b.query, r = b.folders; found = await Task.detached { SampleFile.search(q, r) }.value }
    }
    @ViewBuilder private func sounds(_ b: Browser) -> some View {
        if !b.query.isEmpty { let l = Library.search(b.query); if l.isEmpty { Text("No sounds found").foregroundStyle(.secondary) }; ForEach(l) { sound($0) } } else {
            if !b.stars.isEmpty { SwiftUI.Section("Favorites") { ForEach(Library.presets.filter { b.stars.contains($0.name) }) { sound($0) } } }
            SwiftUI.Section("All Sounds") { ForEach(["Drums"] + Library.categories.filter { $0 != "Drums" }, id: \.self) { c in DisclosureGroup(isExpanded: Binding(get: { b.open.contains(c) }, set: { if $0 { b.open.insert(c) } else { b.open.remove(c) } })) { ForEach(Library.presets.filter { $0.category == c }) { sound($0) } } label: { Label(c == "Drums" ? "Drum Kits" : c, systemImage: SoundList.icon(c)) } } }
        }
    }
    private func sound(_ p: Preset) -> some View { Text(p.name).lineLimit(1).tag(p.name).onDrag { NSItemProvider(object: "composr-sound:\(p.name)" as NSString) } }
    @ViewBuilder private func samples(_ b: Browser) -> some View {
        if b.folders.isEmpty { Text("Add the folders where you keep your samples. Click one to hear it, double-click to use it.").foregroundStyle(.secondary).font(.callout).lineLimit(nil).fixedSize(horizontal: false, vertical: true) } else if !b.query.isEmpty { if found.isEmpty { Text("Nothing found").foregroundStyle(.secondary) }; ForEach(found) { file($0) } } else {
            ForEach(b.folders, id: \.self) { f in SwiftUI.Section { OutlineGroup(SampleFile.list(URL(fileURLWithPath: f)), children: \.children) { file($0) } } header: { Text((f as NSString).lastPathComponent).contextMenu { Button("Remove This Folder") { b.folders.removeAll { $0 == f } } } } }
        }
    }
    private func file(_ f: SampleFile) -> some View { Label(f.name, systemImage: f.folder ? "folder" : "waveform").lineLimit(1).tag(f.url.path).onDrag { NSItemProvider(object: f.url as NSURL) } }
    private func use(_ x: String) { if Library.exists(x) { app.use(sound: Library.preset(x)) } else { var d: ObjCBool = false; if FileManager.default.fileExists(atPath: x, isDirectory: &d), !d.boolValue { app.addSample(URL(fileURLWithPath: x)) } } }
}
