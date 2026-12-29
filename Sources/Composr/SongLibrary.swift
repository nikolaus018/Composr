import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// What the list of songs shows about one of them. Read from its folder, never while the window waits.
struct SongInfo: Identifiable, Hashable, Sendable {
    var url: URL, name: String, modified: Date, created: Date, tempo: Double?, key: String, seconds: Double, channels: Int, recordings: Int,
        bytes: Int, first: String?
    var id: URL { url }
    // For sorting: every column needs something to compare.
    var bpm: Double { tempo ?? 0 }
    var length: String { seconds < 1 ? "–" : String(format: "%d:%02d", Int(seconds.rounded()) / 60, Int(seconds.rounded()) % 60) }
    var size: String { AppModel.size(Int(bytes)) }
    static func date(_ u: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: u.appendingPathComponent("song.json").path))?[.modificationDate] as? Date)
            ?? .distantPast
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: [URL: SongInfo] = [:]
    /// A song that hasn't changed since the last look isn't read again.
    static func read(_ u: URL) -> SongInfo {
        let at = date(u)
        if let m = lock.withLock({ memo[u] }), m.modified == at { return m }
        let s = (try? Data(contentsOf: u.appendingPathComponent("song.json"))).flatMap { try? JSONDecoder().decode(Song.self, from: $0) }
        let fm = FileManager.default
        var bytes = 0
        for case let f as URL in fm.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey]) ?? FileManager.DirectoryEnumerator() {
            bytes += (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        let played =
            s.map { s in s.parts.filter { t in s.sections.contains { x in x.parts[t.id].map { !s.silent($0) } == true } }.count } ?? 0
        let i = SongInfo(
            url: u, name: u.deletingPathExtension().lastPathComponent, modified: at,
            created: (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? at, tempo: s?.tempo,
            key: s?.key.name ?? "Can\u{2019}t be read", seconds: s.map { $0.duration } ?? 0, channels: played,
            recordings: s.map { s in
                s.sections.reduce(0) {
                    $0 + $1.parts.values.reduce(0) { $0 + $1.clips.filter { $0.stretch == .voice }.reduce(0) { $0 + $1.takes.count } }
                }
            } ?? 0, bytes: bytes,
            first: s?.lyrics?.split(separator: "\n").map { Lyrics.words(String($0)).trimmingCharacters(in: .whitespaces) }.first {
                !$0.isEmpty && !Lyrics.isHeading($0)
            })
        lock.withLock { memo[u] = i }
        return i
    }
}

extension AppModel {
    /// Every song, to open, sort, rename and clean up.
    func showLibrary() {
        if recording != nil { stop() }
        if playing { stop() }
        saveNow()
        showStart = true
    }
    /// Copies a song that needn't be open. The copy lies beside it.
    @discardableResult func duplicate(file u: URL) -> URL? {
        if u.standardizedFileURL == store?.url.standardizedFileURL { saveNow() }
        let dir = u.deletingLastPathComponent()
        let base = u.deletingPathExtension().lastPathComponent
        var n = base + " copy"
        var k = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(n + ".composr").path) {
            n = "\(base) copy \(k)"
            k += 1
        }
        let to = dir.appendingPathComponent(n + ".composr")
        do {
            try FileManager.default.copyItem(at: u, to: to)
            Chat.split(to)
            findRecents()
            if showStart, let there = recents.first(where: { $0.standardizedFileURL == to.standardizedFileURL }) { songsPicked = [there] }
            return to
        } catch {
            notice = "Couldn’t duplicate the song: \(error.localizedDescription)"
            return nil
        }
    }
    /// Songs go to the Trash, and Undo brings them back from there.
    func trash(_ l: [URL]) {
        var gone: [(from: URL, to: URL)] = []
        for u in l {
            if u.standardizedFileURL == store?.url.standardizedFileURL { close() }
            var to: NSURL?
            do {
                try FileManager.default.trashItem(at: u, resultingItemURL: &to)
                if let to { gone.append((u, to as URL)) }
            } catch { notice = "Couldn’t move \(u.deletingPathExtension().lastPathComponent) to the Trash: \(error.localizedDescription)" }
        }
        if !gone.isEmpty {
            trashed = gone
            notice =
                gone.count == 1
                ? "\u{201C}\(gone[0].from.deletingPathExtension().lastPathComponent)\u{201D} is in the Trash."
                : "\(gone.count) songs are in the Trash."
        }
        findRecents()
    }
    func trash(_ u: URL) { trash([u]) }
    /// The song the File menu is about: the one selected in the list, or the open one.
    var songInQuestion: URL? { showStart || !isOpen ? songsPicked.count == 1 ? songsPicked.first : nil : store?.url }
    func putBack() {
        for (from, to) in trashed {
            do { try FileManager.default.moveItem(at: to, to: from) } catch {
                notice = "Couldn’t put \(from.deletingPathExtension().lastPathComponent) back: \(error.localizedDescription)"
            }
        }
        if !trashed.isEmpty, notice?.hasSuffix("in the Trash.") == true { notice = nil }
        trashed = []
        findRecents()
    }
    /// The open song is closed, and nothing takes its place.
    private func close() {
        if recording != nil { stop() }
        stopQuietly()
        saveNow()
        store?.finish()
        store = nil
        assistant.songChanged()
        showStart = true
    }
}

/// All your songs in one list, and the ways to start a new one.
struct StartView: View {
    @Environment(AppModel.self) private var app
    @State private var info: [URL: SongInfo] = [:]
    @State private var order = [KeyPathComparator(\SongInfo.modified, order: .reverse)]
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var name = ""
    @SceneStorage("songColumns") private var columns = TableColumnCustomization<SongInfo>()
    @FocusState private var list: Bool
    private var picked: Set<URL> {
        get { app.songsPicked }
        nonmutating set { app.songsPicked = newValue }
    }
    private var songs: [SongInfo] {
        let all = app.recents.compactMap { info[$0] }
        let q = query.trimmingCharacters(in: .whitespaces)
        return
            (q.isEmpty
            ? all
            : all.filter { s in
                [s.name, s.key, s.first ?? "", s.tempo.map { String(format: "%g bpm", $0) } ?? ""].contains {
                    $0.localizedCaseInsensitiveContains(q)
                }
            }).sorted(using: order)
    }
    var body: some View {
        let songs = songs
        let one = app.songInQuestion
        HStack(spacing: 0) {
            VStack(spacing: 26) {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                    Text("Composr").font(.largeTitle.weight(.semibold))
                }
                VStack(spacing: 10) {
                    Button {
                        app.newSong()
                    } label: {
                        Label("New Beat", systemImage: "circle.grid.2x2.fill").frame(width: 190)
                    }.buttonStyle(.borderedProminent).keyboardShortcut(picked.isEmpty ? .defaultAction : nil)
                    Button {
                        app.newSong {
                            app.addPlain(.instrument)
                            app.pane = .roll
                        }
                    } label: {
                        Label("Play an Instrument", systemImage: "pianokeys").frame(width: 190)
                    }
                    Button {
                        app.newSong {
                            app.addVoice()
                            app.pane = .roll
                        }
                    } label: {
                        Label("Record Your Voice", systemImage: "mic.fill").frame(width: 190)
                    }
                }.controlSize(.extraLarge)
            }.frame(width: 270).frame(maxHeight: .infinity)
            Divider()
            VStack(spacing: 0) {
                if !app.recentsRead || !app.recents.isEmpty && info.isEmpty {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if app.recents.isEmpty {
                    ContentUnavailableView(
                        "No Songs Yet", systemImage: "music.note.list",
                        description: Text("Your songs are saved automatically, in the Composr folder in Music.")
                    ).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    table(songs).overlay { if songs.isEmpty { ContentUnavailableView.search(text: query) } }
                    Divider()
                    footer(songs)
                }
            }.background(Look.panel)
        }.background(Look.desk).navigationTitle("Songs").toolbar { tools(one) }.searchable(
            text: $query, placement: .toolbar, prompt: "Search Songs"
        ).searchFocused($searching).onChange(of: app.songSearch) { searching = true }
            .alert("Rename Song", isPresented: Binding(get: { app.songRenaming != nil }, set: { if !$0 { app.songRenaming = nil } })) {
                TextField("Name", text: $name)
                Button("Rename") { rename() }
                Button("Cancel", role: .cancel) {}
            }.onChange(of: app.songRenaming) { if let u = app.songRenaming { name = u.deletingPathExtension().lastPathComponent } }
            .task(id: app.recents) {
                let l = app.recents
                let r = await Task.detached { () -> [URL: SongInfo] in
                    var o = [SongInfo?](repeating: nil, count: l.count)
                    o.withUnsafeMutableBufferPointer { b in
                        nonisolated(unsafe) let b = b
                        DispatchQueue.concurrentPerform(iterations: l.count) { b[$0] = SongInfo.read(l[$0]) }
                    }
                    return Dictionary(o.compactMap { $0 }.map { ($0.url, $0) }) { a, _ in a }
                }.value
                if !Task.isCancelled {
                    info = r
                    picked.formIntersection(l)
                }
            }
            .onAppear { app.findRecents() }.onDisappear {
                Preview.shared.close()
                app.songsPicked = []
            }
    }
    private func table(_ songs: [SongInfo]) -> some View {
        Table(songs, selection: Bindable(app).songsPicked, sortOrder: $order, columnCustomization: $columns) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { s in
                HStack(spacing: 8) {
                    let on = Preview.shared.what == s.url.path
                    Button(on ? "Stop" : "Listen", systemImage: on ? "stop.fill" : "play.fill") {
                        on ? Preview.shared.close() : Preview.shared.play(s.url.path)
                    }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 14).foregroundStyle(
                        on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)
                    ).help(on ? "Stop" : "Hear the fullest part of this song").opacity(on && !Preview.shared.sounding ? 0.4 : 1)
                    Text(s.name).lineLimit(1).fontWeight(open(s) ? .semibold : .regular)
                    if open(s) { Text("Open").font(.caption).foregroundStyle(.secondary) }
                }.help(s.first.map { "\u{201C}\($0)\u{201D}" } ?? s.name)
            }.width(min: 140, ideal: 220).customizationID("name").disabledCustomizationBehavior(.visibility)
            TableColumn("Last Modified", value: \.modified) { s in Text(when(s.modified)).foregroundStyle(.secondary) }.width(
                min: 112, ideal: 130
            ).customizationID("modified")
            TableColumn("Length", value: \.seconds) { s in Text(s.length).monospacedDigit().foregroundStyle(.secondary) }.width(
                min: 46, ideal: 54
            ).customizationID("length")
            TableColumn("Tempo", value: \.bpm) { s in
                Text(s.tempo.map { String(format: "%g", $0) } ?? "–").monospacedDigit().foregroundStyle(.secondary)
            }.width(min: 46, ideal: 54).customizationID("tempo")
            TableColumn("Key", value: \.key) { s in Text(s.key).foregroundStyle(.secondary) }.width(min: 60, ideal: 80).customizationID(
                "key")
            TableColumn("Takes", value: \.recordings) { s in
                Text(s.recordings == 0 ? "–" : "\(s.recordings)").monospacedDigit().foregroundStyle(.secondary)
            }.width(min: 40, ideal: 48).customizationID("takes")
            TableColumn("Tracks", value: \.channels) { s in Text("\(s.channels)").monospacedDigit().foregroundStyle(.secondary) }.width(
                min: 50, ideal: 62
            ).customizationID("channels").defaultVisibility(.hidden)
            TableColumn("Created", value: \.created) { s in Text(when(s.created)).foregroundStyle(.secondary) }.width(min: 90, ideal: 130)
                .customizationID("created").defaultVisibility(.hidden)
            TableColumn("Size", value: \.bytes) { s in Text(s.size).monospacedDigit().foregroundStyle(.secondary) }.width(
                min: 68, ideal: 74
            ).customizationID("size")
            // Rows that fade out are still there for a while, and updating the table meanwhile trips over them.
        }.transaction { $0.disablesAnimations = true }.focused($list).contextMenu(forSelectionType: URL.self) { s in
            if let u = s.first {
                if s.count == 1 {
                    Button("Open") { app.open(u) }
                    Button("Listen") { Preview.shared.play(u.path) }
                    Divider()
                    Button("Rename…") { ask(u) }
                    Button("Duplicate") { copy(u) }
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(s)) }
                Divider()
                Button(s.count == 1 ? "Move to Trash" : "Move \(s.count) Songs to Trash", role: .destructive) { app.trash(Array(s)) }
            }
        } primaryAction: { s in
            if s.count == 1, let u = s.first { app.open(u) }
        }
        .onKeyPress(.return) {
            guard picked.count == 1, let u = picked.first else { return .ignored }
            app.open(u)
            return .handled
        }
        .onKeyPress(.space) {
            guard picked.count == 1, let u = picked.first else { return .ignored }
            if Preview.shared.what == u.path { Preview.shared.close() } else { Preview.shared.play(u.path) }
            return .handled
        }
        .onDeleteCommand { if !picked.isEmpty { app.trash(Array(picked)) } }
    }
    private func footer(_ songs: [SongInfo]) -> some View {
        let sel = songs.filter { picked.contains($0.url) }
        let on = sel.isEmpty ? songs : sel
        let bytes = AppModel.size(on.reduce(0) { $0 + Int($1.bytes) })
        return Text(
            (sel.isEmpty ? "\(songs.count) song\(songs.count == 1 ? "" : "s")" : "\(sel.count) of \(songs.count) selected") + ", \(bytes)"
        ).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 28)
    }
    @ToolbarContentBuilder private func tools(_ one: URL?) -> some ToolbarContent {
        if app.isOpen {
            ToolbarItem(placement: .navigation) {
                Button("Back to \(app.head.name)", systemImage: "chevron.backward") { app.showStart = false }.help(
                    "Back to \(app.head.name)")
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Rename", systemImage: "pencil") { ask(one) }.disabled(one == nil).help("Rename the selected song")
            Button("Duplicate", systemImage: "plus.square.on.square") { if let one { copy(one) } }.disabled(one == nil).help(
                "Make a copy of the selected song")
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting(Array(picked)) }.disabled(
                picked.isEmpty
            ).help("Show in Finder")
            Button("Move to Trash", systemImage: "trash") { app.trash(Array(picked)) }.disabled(picked.isEmpty).help(
                "Move the selected songs to the Trash. Undo brings them back")
        }
    }
    private func open(_ s: SongInfo) -> Bool { app.store?.url.standardizedFileURL == s.url.standardizedFileURL }
    private func ask(_ u: URL?) { app.songRenaming = u }
    private func rename() {
        guard let u = app.songRenaming else { return }
        app.rename(file: u, to: name)
        let to = u.deletingLastPathComponent().appendingPathComponent(AppModel.fileName(name) + ".composr")
        if let there = app.recents.first(where: { $0.standardizedFileURL == to.standardizedFileURL }) { picked = [there] }
    }
    private func copy(_ u: URL) { app.duplicate(file: u) }
    /// Today and yesterday by name with the time, as in Finder.
    private func when(_ d: Date) -> String {
        let c = Calendar.current
        let t = d.formatted(date: .omitted, time: .shortened)
        return c.isDateInToday(d)
            ? "Today, \(t)"
            : c.isDateInYesterday(d)
                ? "Yesterday, \(t)"
                : c.isDate(d, equalTo: Date(), toGranularity: .year)
                    ? "\(d.formatted(.dateTime.day().month(.abbreviated))), \(t)" : d.formatted(date: .abbreviated, time: .omitted)
    }
}
