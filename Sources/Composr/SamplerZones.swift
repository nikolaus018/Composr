import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
    /// Copies sound files into the song. Those that can't be read are left out, and it's said.
    func takeIn(_ urls: [URL]) -> [(file: AudioFile, x: [[Float]])] {
        guard let folder = store?.audio else { return [] }
        var out: [(AudioFile, [[Float]])] = []
        var bad: [String] = []
        for u in urls {
            do {
                let r = try AudioFiles.read(u)
                let id = newID()
                let cut = r.channels.map { Array($0.prefix(Int(120 * engineRate))) }
                try AudioFiles.write(cut, to: folder.appendingPathComponent(id + ".wav"))
                engine.store.insert(id, cut)
                let name = u.deletingPathExtension().lastPathComponent
                out.append((AudioFile(id: id, name: name, seconds: Double(cut[0].count) / engineRate, channels: cut.count), cut))
            } catch { bad.append(u.lastPathComponent) }
        }
        if !bad.isEmpty {
            notice = "Couldn\u{2019}t read \(bad.prefix(3).joined(separator: ", "))\(bad.count > 3 ? " and \(bad.count - 3) more" : "")."
        }
        return out
    }
    /// One instrument from several recordings of it, laid out over the keys by the notes they play.
    func instrument(from urls: [URL]) {
        let got = takeIn(urls)
        guard let first = got.first else { return }
        let z = SampleZones.map(got.map { SampleZones.Input(file: $0.file.id, name: $0.file.name, x: $0.x[0]) })
        var m = SamplerSource(file: first.file.id, root: z.first { $0.file == first.file.id }?.root ?? 60)
        if got.count > 1 { m.zones = z }
        let t = Track(
            name: Self.common(got.map(\.file.name)) ?? "Sampler", kind: .instrument, color: song.tracks.count % 10,
            sound: Sound(preset: "Your audio", sampler: m), volume: -6)
        edit(label: "Add \(t.name)") { s in
            s.files += got.map(\.file)
            s.tracks.insert(t, at: s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count)
        }
        trackID = t.id
        keysOpen = true
        octave = homeOctave
    }
    /// What the names of several files have in common, like "Rhodes" for "Rhodes C2" and "Rhodes G3".
    static func common(_ n: [String]) -> String? {
        guard n.count > 1, var p = n.first else { return n.first }
        for x in n.dropFirst() { p = p.commonPrefix(with: x, options: .caseInsensitive) }
        p = p.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return p.count > 2 ? String(p.prefix(40)) : nil
    }
    /// More recordings for a sampler that's there already. All of them are laid out again together.
    func addZones(_ urls: [URL], to t: ID) {
        let got = takeIn(urls)
        guard !got.isEmpty, song.track(t)?.sound?.sampler != nil else { return }
        edit(label: "Add Recordings") { s in
            s.files += got.map(\.file)
            let i = s.trackIndex(t)!
            let m = s.tracks[i].sound!.sampler!
            let old = m.zones ?? [SampleZone(file: m.file, root: m.root)]
            let new = SampleZones.map(got.map { SampleZones.Input(file: $0.file.id, name: $0.file.name, x: $0.x[0]) })
            s.tracks[i].sound!.sampler!.zones = old + new
            s.tracks[i].sound!.sampler!.slices = []
        }
        mapZones(t)
    }
    /// Lays the recordings of a sampler out again. The notes they were given stay.
    func mapZones(_ t: ID) {
        guard let l = song.track(t)?.sound?.sampler?.zones else { return }
        let z = SampleZones.arrange(l.map { ($0, SampleZones.loudness(engine.store.channels($0.file)?[0] ?? [])) })
        edit(label: "Map Recordings") { s in if let i = s.trackIndex(t) { s.tracks[i].sound?.sampler?.zones = z } }
    }
    func zonePanel(_ t: ID) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = true
        p.message = "Choose recordings of the same instrument, at other notes or played harder"
        if p.runModal() == .OK { addZones(p.urls, to: t) }
    }
}

/// The recordings of a sampler: a map of keys and velocities, and the chosen one's settings below.
struct ZoneRows: View {
    @Environment(AppModel.self) private var app
    var source: SamplerSource, track: ID
    @State private var chosen: ID?
    var body: some View {
        if let l = source.zones, !l.isEmpty {
            ZoneMap(zones: l, chosen: chosen) { chosen = $0 }.frame(height: 90)
            let z = l.first { $0.id == chosen } ?? l[0]
            Picker("Recording", selection: Binding(get: { z.id }, set: { chosen = $0 })) {
                ForEach(l) { q in Text("\(name(q)), \(Pitch.name(q.root))").tag(q.id) }
            }
            step("Root Note", z.root, 12...108, "root", z.id, { Pitch.name($0) }) { $0.root = $1 }
            step("Lowest Key", z.low, 0...z.high, "low", z.id, { Pitch.name($0) }) { $0.low = $1 }
            step("Highest Key", z.high, z.low...127, "high", z.id, { Pitch.name($0) }) { $0.high = $1 }
            step("Softest Velocity", z.soft, 1...z.loud, "soft", z.id, { "\($0)" }) { $0.soft = $1 }
            step("Hardest Velocity", z.loud, z.soft...127, "loud", z.id, { "\($0)" }) { $0.loud = $1 }
            Slide(name: "Recording\u{2019}s Gain", value: z.gain ?? 0, range: -24...12, reset: 0, text: dB(z.gain ?? 0)) { v in
                change("gain", z.id) { $0.gain = abs(v) < 0.05 ? nil : v }
            }
            Button("Remove This Recording") {
                app.editTrack(track, label: "Remove Recording") { $0.sound?.sampler?.zones?.removeAll { $0.id == z.id } }
            }.disabled(l.count == 1)
            Button("Map Automatically") { app.mapZones(track) }.help(
                "Spreads the recordings over the keys by their notes, louder ones for harder playing")
        }
        if source.slices.isEmpty {
            Button("Add Recordings\u{2026}") { app.zonePanel(track) }.help(
                "More recordings of this instrument, at other notes or played harder. The nearest one plays for each key.")
        }
    }
    private func name(_ z: SampleZone) -> String { app.song.files.first { $0.id == z.file }?.name ?? "Recording" }
    private func step(
        _ title: String, _ v: Int, _ r: ClosedRange<Int>, _ key: String, _ id: ID, _ say: (Int) -> String,
        _ f: @escaping (inout SampleZone, Int) -> Void
    ) -> some View {
        Stepper("\(title): \(say(v))", value: Binding(get: { v }, set: { n in change(key, id) { f(&$0, n) } }), in: r)
    }
    private func change(_ key: String, _ id: ID, _ f: @escaping (inout SampleZone) -> Void) {
        app.editTrack(track, "zone" + key + id, label: "Change Recording") { t in
            if let i = t.sound?.sampler?.zones?.firstIndex(where: { $0.id == id }) { f(&t.sound!.sampler!.zones![i]) }
        }
    }
}
/// Keys from left to right, soft to hard from bottom to top.
struct ZoneMap: View {
    var zones: [SampleZone], chosen: ID?, pick: (ID) -> Void
    /// From the lowest to the highest root note, with an octave to spare.
    private var keys: (from: Double, to: Double) {
        let r = zones.map(\.root)
        return (Double(max(0, (r.min() ?? 60) - 12)), Double(min(128, (r.max() ?? 60) + 13)))
    }
    private func box(_ z: SampleZone, _ s: CGSize) -> CGRect {
        let k = keys
        func x(_ n: Double) -> CGFloat { CGFloat((min(k.to, max(k.from, n)) - k.from) / (k.to - k.from)) * s.width }
        func y(_ v: Double) -> CGFloat { s.height * (1 - CGFloat(v / 127)) }
        let a = x(Double(z.low))
        return CGRect(
            x: a, y: y(Double(z.loud)), width: max(2, x(Double(z.high) + 1) - a), height: max(3, y(Double(z.soft) - 1) - y(Double(z.loud)))
        )
        .insetBy(dx: 0.75, dy: 0.75)
    }
    var body: some View {
        GeometryReader { g in
            Canvas { c, s in
                let k = keys
                for o in stride(from: (Int(k.from) + 11) / 12 * 12, through: Int(k.to), by: 12) {
                    let x = CGFloat((Double(o) - k.from) / (k.to - k.from)) * s.width
                    c.fill(Path(CGRect(x: x, y: 0, width: 1, height: s.height)), with: .color(Look.line))
                    c.draw(
                        Text(Pitch.name(o)).font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: x + 3, y: s.height - 7),
                        anchor: .leading)
                }
                for z in zones {
                    let on = z.id == (chosen ?? zones.first?.id)
                    let p = Path(roundedRect: box(z, s), cornerRadius: 3)
                    c.fill(p, with: .color(.accentColor.opacity(on ? 0.5 : 0.2)))
                    c.stroke(p, with: .color(.accentColor.opacity(on ? 1 : 0.5)), lineWidth: 1)
                }
            }.contentShape(Rectangle()).onTapGesture { p in
                let hit = zones.filter { box($0, g.size).contains(p) }
                // Recordings that take turns lie on top of each other: another click is the next one.
                let i = hit.firstIndex { $0.id == chosen }.map { ($0 + 1) % hit.count } ?? 0
                if hit.indices.contains(i) { pick(hit[i].id) }
            }
        }.background(Look.well, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Look.line))
            .help("Which recording plays: keys from left to right, soft to hard from bottom to top").accessibilityLabel(
                "\(zones.count) recordings over the keys")
    }
}
