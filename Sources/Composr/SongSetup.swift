import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// Templates, tracks from other songs, and what a song's folder holds.
extension AppModel {
    static var templates: URL { home.appendingPathComponent("Templates") }
    @MainActor private static var listed: (at: Date, setups: Int, urls: [URL])?
    /// The menu asks for them with every change to the song. The folder is only looked at when one was saved, or after a few seconds.
    @MainActor static func templateList() -> [URL] {
        let n = shared?.setups ?? 0
        if let l = listed, l.setups == n, -l.at.timeIntervalSinceNow < 5 { return l.urls }
        let u = readTemplates()
        listed = (Date(), n, u)
        return u
    }
    private static func readTemplates() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: templates, includingPropertiesForKeys: nil)) ?? []).filter(Folders.isSong).sorted
        {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }
    /// Keeps the tracks with their sounds, effects and levels, the tempo and the key. The music stays here.
    func saveTemplate(named n: String? = nil) {
        guard isOpen else { return }
        func keep(_ n: String) {
            let name = AppModel.fileName(n)
            guard !name.isEmpty, let from = store?.audio else { return }
            var s = song
            s.name = name
            s.arrangement = []
            s.sections = []
            s.rhythms = []
            s.markers = nil
            s.harmony = nil
            s.tempoTrack = nil
            s.keyTrack = nil
            s.meterTrack = nil
            s.movie = nil
            s.end = nil
            s.lyrics = ""
            s.notes = ""
            for i in s.tracks.indices {
                s.tracks[i].automation = nil
                s.tracks[i].alternatives = nil
                s.tracks[i].alternative = nil
                s.tracks[i].solo = false
                s.tracks[i].soloPads = nil
            }
            let used = s.usedFiles
            s.files.removeAll { !used.contains($0.id) }
            do {
                try FileManager.default.createDirectory(at: AppModel.templates, withIntermediateDirectories: true)
                let u = AppModel.templates.appendingPathComponent(name + ".composr")
                // One with this name is replaced, but can be had back from the Trash.
                if FileManager.default.fileExists(atPath: u.path) { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }
                let st = try ProjectStore(url: u)
                for f in used {
                    try FileManager.default.copyItem(
                        at: from.appendingPathComponent(f + ".wav"), to: st.audio.appendingPathComponent(f + ".wav"))
                }
                var h = History()
                try h.commit(s, message: "Template")
                try st.save(s, h)
                st.finish()
                setups += 1
                notice = "“\(name)” is under File › New from Template."
            } catch { notice = "Couldn’t save the template: \(error.localizedDescription)" }
        }
        if let n { return keep(n) }
        named = song.name
        naming = Naming(
            title: "Save as Template", ask: "A name for these tracks, sounds, effects and levels. The music itself isn’t in it.", keep: keep
        )
    }
    @discardableResult func newSong(from template: URL, named n: String? = nil) -> Bool {
        let base = n.map(AppModel.fileName).flatMap { $0.isEmpty ? nil : $0 } ?? template.deletingPathExtension().lastPathComponent
        var name = base
        var k = 2
        while FileManager.default.fileExists(atPath: AppModel.home.appendingPathComponent(name + ".composr").path) {
            name = "\(base) \(k)"
            k += 1
        }
        let to = AppModel.home.appendingPathComponent(name + ".composr")
        do {
            try FileManager.default.copyItem(at: template, to: to)
            open(to)
            showStart = false
            return store?.url.standardizedFileURL == to.standardizedFileURL
        } catch {
            notice = "Couldn’t start from this template: \(error.localizedDescription)"
            return false
        }
    }

    /// Tracks of another song, with or without what's on them.
    /// - Returns: the names they have here.
    @discardableResult func bring(tracks ids: [ID], from u: URL, content: Bool) -> [String] {
        guard let mine = store?.audio, let st = try? ProjectStore(opening: u), var (o, _) = try? st.load() else {
            notice = "That song can’t be read."
            return []
        }
        o = AppModel.asTracks(o)
        var s = song
        var names: [String] = []
        var last: ID?
        do {
            for t in ids {
                guard let r = s.bring(track: t, from: o, content: content) else { continue }
                for f in r.files {
                    let to = mine.appendingPathComponent(f.id + ".wav")
                    if !FileManager.default.fileExists(atPath: to.path) {
                        try FileManager.default.copyItem(at: st.audio.appendingPathComponent(f.id + ".wav"), to: to)
                    }
                }
                names.append(s.track(r.track)?.name ?? "")
                last = r.track
            }
        } catch {
            notice = "A recording of that song couldn’t be copied: \(error.localizedDescription)"
            return []
        }
        guard let last else { return [] }
        edit(label: ids.count == 1 ? "Add Track from Song" : "Add Tracks from Song") { $0 = s }
        trackID = last
        return names
    }

    /// Sound files in the song's folder that nothing plays any more: not the song, not a version, not a step back.
    func leftovers() -> [(url: URL, bytes: Int)] {
        guard let dir = store?.audio, recording == nil else { return [] }
        var used = song.usedFiles
        for s in undoStack + redoStack { used.formUnion(s.song.usedFiles) }
        for c in history.commits.keys {
            // A version that can't be read may need any of them.
            guard let s = try? history.song(at: c) else { return [] }
            used.formUnion(s.usedFiles)
        }
        if let c = compare { used.formUnion(c.song.usedFiles) }
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return all.filter { $0.pathExtension == "wav" && !used.contains($0.deletingPathExtension().lastPathComponent) }.map {
            ($0, (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }
    nonisolated static func size(_ b: Int) -> String {
        // With a point, like every other number here.
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file).replacingOccurrences(of: ",", with: ".")
    }
    /// Moves them to the Trash.
    func cleanUp() {
        let l = leftovers()
        guard !l.isEmpty else {
            notice = "There’s nothing to clean up. Every recording is used by the song or one of its versions."
            return
        }
        clearClips()
        var n = 0
        for f in l where (try? FileManager.default.trashItem(at: f.url, resultingItemURL: nil)) != nil { n += 1 }
        notice =
            "\(n) unused recording\(n == 1 ? "" : "s"), \(AppModel.size(l.reduce(0) { $0 + $1.bytes })), \(n == 1 ? "is" : "are") in the Trash."
    }
    func askCleanUp() {
        let l = leftovers()
        if l.isEmpty { cleanUp() } else { cleaning = l.reduce(0) { $0 + $1.bytes } }
    }
    /// Back to before several steps at once.
    func undo(steps n: Int) { for _ in 0..<n where canUndo { undo() } }
}

/// Picks tracks out of another song.
struct BringTracksView: View {
    @Environment(AppModel.self) private var app
    @State private var from: URL?
    @State private var other: Song?
    @State private var picked: Set<ID> = []
    @State private var content = false
    @State private var query = ""
    var body: some View {
        let open = app.store?.url.standardizedFileURL
        let songs = app.recents.filter {
            $0.standardizedFileURL != open && (query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query))
        }
        VStack(spacing: 0) {
            Text("Add Tracks from Another Song").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(
                .horizontal, Look.edge
            ).padding(.vertical, 12)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    SearchBox(text: $query, prompt: "Search Songs").padding(.leading, Look.edge).padding(.trailing, 12).padding(
                        .vertical, 10)
                    List(songs, id: \.self, selection: $from) { Text($0.deletingPathExtension().lastPathComponent).lineLimit(1) }
                }.frame(width: 240)
                Divider()
                Group {
                    if let o = other {
                        List(o.tracks.filter { $0.kind != .master }) { t in
                            Toggle(
                                isOn: Binding(
                                    get: { picked.contains(t.id) }, set: { if $0 { picked.insert(t.id) } else { picked.remove(t.id) } })
                            ) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(t.name)
                                    Text(about(t)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    } else {
                        ContentUnavailableView(
                            "Choose a Song", systemImage: "music.note.list", description: Text("Its tracks are listed here."))
                    }
                }.frame(maxWidth: .infinity)
            }
            Divider()
            HStack {
                Toggle("With everything on them", isOn: $content)
                Spacer()
                Button("Cancel") { app.bringing = false }.keyboardShortcut(.cancelAction)
                Button(picked.count > 1 ? "Add \(picked.count) Tracks" : "Add Track") {
                    if let from, let o = other {
                        app.bring(tracks: o.tracks.filter { picked.contains($0.id) }.map(\.id), from: from, content: content)
                    }
                    app.bringing = false
                }.keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
            }.padding(.horizontal, Look.edge).padding(.vertical, 14)
        }.frame(width: 640, height: 480).onAppear { app.findRecents() }.onChange(of: from) {
            picked = []
            other = from.flatMap { try? ProjectStore(opening: $0) }.flatMap { try? $0.load().0 }
        }
    }
    private func about(_ t: Track) -> String {
        let fx = t.effects.compactMap { EffectKind.find($0.type)?.name }
        return
            ([t.kind == .audio ? "Recordings" : t.kind == .bus ? "Bus" : t.sound?.sampler != nil ? "Your audio" : t.sound?.preset ?? ""]
            + fx).joined(
                separator: ", ")
    }
}
