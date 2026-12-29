import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// One sound file in the song's folder, and what it's for.
struct SongSound: Identifiable, Hashable {
    var id: ID, name: String, seconds: Double, bytes: Int
    /// Where it plays, in words. Empty when only an earlier version or a step back needs it.
    var uses: String
    var missing = false
}
extension AppModel {
    /// Every recording and sample of this song, those it plays first.
    func songSounds() -> [SongSound] {
        guard let dir = store?.audio else { return [] }
        var at: [ID: [String]] = [:]
        func add(_ f: ID, _ s: String) { if at[f]?.contains(s) != true { at[f, default: []].append(s) } }
        for t in song.parts {
            for p in song.regions(on: t.id) {
                let bar = Int(song.bar(p.start) + 0.001)
                for c in song.section(p.use.section)?.parts[t.id]?.clips ?? [] {
                    for k in c.takes { add(k.file, "\(t.name), bar \(bar)\(c.takes.count > 1 ? " (\(k.name))" : "")") }
                }
            }
            for s in [t.sound].compactMap({ $0 }) + (t.layers ?? []).map(\.sound) {
                for f in s.sampler?.files ?? [] { add(f, "\(t.name), its sound") }
                for (p, f) in s.pads ?? [:] { add(f, "\(t.name), \(DrumKit.slots.first { $0.0 == p }?.1 ?? "a drum")") }
            }
            for a in t.alternatives ?? [] {
                for f in a.sections.flatMap({ $0.parts.values.flatMap(\.clips) }).flatMap({ $0.takes.map(\.file) }) {
                    add(f, "\(t.name), alternative \(a.name)")
                }
            }
        }
        let known = Dictionary(song.files.map { ($0.id, $0) }) { a, _ in a }
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let sizes = Dictionary(
            urls.filter { $0.pathExtension == "wav" }.map {
                ($0.deletingPathExtension().lastPathComponent, (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        ) { a, _ in a }
        return Set(sizes.keys).union(at.keys).map { id in
            let u = at[id] ?? []
            return SongSound(
                id: id, name: known[id]?.name ?? "Recording",
                seconds: known[id]?.seconds ?? Double(max(0, (sizes[id] ?? 0) - 44)) / engineRate / 4, bytes: sizes[id] ?? 0,
                uses: u.count > 3 ? u.prefix(2).joined(separator: "; ") + " and \(u.count - 2) more" : u.joined(separator: "; "),
                missing: sizes[id] == nil)
        }.sorted {
            ($0.uses.isEmpty ? 1 : 0, $0.name.lowercased(), $0.id) < ($1.uses.isEmpty ? 1 : 0, $1.name.lowercased(), $1.id)
        }
    }
    func soundURL(_ id: ID) -> URL? { store?.audio.appendingPathComponent(id + ".wav") }
    /// Puts a recording that's in the song already on the tracks again, from the playhead on.
    func placeAgain(_ r: SongSound) {
        let f = song.files.first { $0.id == r.id } ?? AudioFile(id: r.id, name: r.name, seconds: r.seconds, channels: 1)
        place(f, at: barAtHead, on: track?.kind == .audio ? trackID : nil)
    }
}

/// Everything the song's folder holds: to hear it, find it in Finder, use it again or throw it away.
struct SongAudioView: View {
    @Environment(AppModel.self) private var app
    @State private var rows: [SongSound] = []
    @State private var picked: SongSound.ID?
    @State private var order = [KeyPathComparator(\SongSound.name)]
    @State private var sorted = false
    var body: some View {
        let one = rows.first { $0.id == picked }
        let p = Preview.shared
        VStack(spacing: 0) {
            Text("Recordings and Samples").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Look.edge).padding(
                .vertical, 12)
            Table(rows, selection: $picked, sortOrder: $order) {
                TableColumn("Name", value: \.name) { r in
                    Label(r.name, systemImage: r.missing ? "exclamationmark.triangle" : "waveform").foregroundStyle(
                        r.uses.isEmpty ? .secondary : .primary)
                }.width(min: 140, ideal: 200)
                TableColumn("Used", value: \.uses) { r in
                    Text(r.missing ? "File is missing" : r.uses.isEmpty ? "Not in the song now" : r.uses).foregroundStyle(.secondary).help(
                        r.uses)
                }.width(min: 160, ideal: 260)
                TableColumn("Length", value: \.seconds) { r in
                    Text(Duration.seconds(r.seconds).formatted(.time(pattern: .minuteSecond))).monospacedDigit()
                }.width(60)
                TableColumn("Size", value: \.bytes) { r in Text(AppModel.size(r.bytes)).monospacedDigit() }.width(76)
            }.overlay {
                if rows.isEmpty {
                    ContentUnavailableView(
                        "No Recordings Yet", systemImage: "waveform",
                        description: Text("What you record or add to this song is listed here."))
                }
            }.onChange(of: order) { rows.sort(using: order) }.contextMenu(forSelectionType: SongSound.ID.self) { ids in
                if let r = rows.first(where: { ids.contains($0.id) }), !r.missing {
                    Button("Play") { play(r) }
                    Button("Add to the Song Again") { again(r) }
                    Button("Show in Finder") { show(r) }
                }
            } primaryAction: { ids in
                if let r = rows.first(where: { ids.contains($0.id) }) { play(r) }
            }
            Divider()
            HStack {
                let on = p.playing && one.flatMap { app.soundURL($0.id)?.path } == p.what
                Button(on ? "Stop" : "Play", systemImage: on ? "stop.fill" : "play.fill") {
                    if on { p.stop() } else if let one { play(one) }
                }
                .disabled(one?.missing != false)
                Button("Add to the Song Again") { if let one { again(one) } }.disabled(one?.missing != false).help(
                    "Puts it on the tracks once more, at the playhead")
                Button("Show in Finder") { if let one { show(one) } }.disabled(one?.missing != false)
                Spacer()
                Text("\(rows.count) file\(rows.count == 1 ? "" : "s"), \(AppModel.size(rows.reduce(0) { $0 + $1.bytes }))").foregroundStyle(
                    .secondary)
                Button("Done") { app.listingAudio = false }.keyboardShortcut(.defaultAction)
            }.padding(.horizontal, Look.edge).padding(.vertical, 14)
        }.frame(width: 760, height: 460).onAppear { rows = app.songSounds() }.onDisappear { p.close() }
    }
    private func play(_ r: SongSound) { if let u = app.soundURL(r.id), !r.missing { Preview.shared.play(u.path) } }
    private func show(_ r: SongSound) { if let u = app.soundURL(r.id) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    private func again(_ r: SongSound) {
        app.placeAgain(r)
        app.listingAudio = false
    }
}
