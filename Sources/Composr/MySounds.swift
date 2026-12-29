import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// Sounds with their effects that somebody made and wants in every song.
extension AppModel {
    static let mine = "my-sound:"
    /// Asks for a name, unless there is one, and keeps the sound of a track with everything on it.
    func saveSound(_ t: ID, named n: String? = nil) {
        guard let k = song.track(t) else { return }
        guard SavedSound.can(k) else {
            notice = "This sound is made of recordings in this song, so only this song can play it. Save them as samples instead."
            return
        }
        func keep(_ n: String) {
            guard let now = song.track(t) else { return }
            Shelf.change { $0.sounds = ($0.sounds ?? [:]).merging([n: SavedSound(now)]) { $1 } }
            browser.saved += 1
            notice = "\u{201C}\(n)\u{201D} is under My Sounds in the browser, for every song."
        }
        if let n { return keep(n) }
        named = k.name
        naming = Naming(title: "Save Sound", ask: "A name for this sound and its effects", keep: keep)
    }
    func forgetSound(_ n: String) {
        Shelf.change { $0.sounds?[n] = nil }
        browser.saved += 1
    }
    /// Puts one of your sounds on a track of the same kind, or on a new one.
    func useMine(_ n: String, on t: ID? = nil) {
        guard let s = Shelf.now.sounds?[n] else { return }
        let p = Library.preset(s.sound.preset)
        if let t, let k = song.track(t), k.kind == .drums && p.isDrums || k.kind == .instrument && !p.isDrums {
            editTrack(t, label: "Change Sound") { s.apply(to: &$0) }
            return
        }
        asOne("Add \(n)") {
            addTrack(sound: p)
            guard let t = trackID else { return }
            let free = freeName(n)
            editTrack(t, label: "Add \(n)") {
                s.apply(to: &$0)
                $0.name = free
            }
        }
    }
}
/// Keeping a sound, and taking one of your own.
struct MySoundsMenu: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let _ = app.browser.saved
        let drums = track.kind == .drums
        let names = Shelf.now.soundNames.filter { Library.preset(Shelf.now.sounds?[$0]?.sound.preset ?? "").isDrums == drums }
        LabeledContent("My Sounds") {
            Menu("Choose") {
                ForEach(names, id: \.self) { n in Button(n) { app.useMine(n, on: track.id) } }
                if !names.isEmpty { Divider() }
                Button("Save This Sound\u{2026}") { app.saveSound(track.id) }.disabled(!SavedSound.can(track))
            }.fixedSize()
        }.help("Keep this sound with its effects for every song, or use one you kept")
    }
}
/// More sounds on the same keys, or on some of them.
struct LayerSettings: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        let layers = track.layers ?? []
        SwiftUI.Section {
            LabeledContent("Add Layer") {
                Menu("Choose") {
                    ForEach(Library.categories.filter { $0 != "Drums" }, id: \.self) { c in
                        Menu(c) {
                            ForEach(Library.presets.filter { $0.category == c }) { p in Button(p.name) { app.addLayer(p, to: track.id) } }
                        }
                    }
                }.fixedSize()
            }
            if !layers.isEmpty {
                LabeledContent("Split Keyboard") {
                    Menu("Choose") {
                        ForEach([36, 48, 60, 72], id: \.self) { k in
                            Button("At \(noteName(k))") { app.split(track.id, at: k) }
                        }
                        Divider()
                        Button("All on All Keys") { app.split(track.id, at: nil) }
                    }.fixedSize().help("This track’s own sound plays above that key, the first layer below it")
                }
            }
            if !layers.isEmpty || track.low != nil || track.high != nil {
                KeyRange(name: "Keys for \(track.sound?.preset ?? track.name)", low: track.low ?? 0, high: track.high ?? 127) { a, b in
                    app.editTrack(track.id, "keys") {
                        $0.low = a == 0 ? nil : a
                        $0.high = b == 127 ? nil : b
                    }
                }
            }
        } header: {
            Text("Layers")
        }
        ForEach(layers) { l in
            SwiftUI.Section {
                if !l.mute {
                    Slide(
                        name: "Volume", value: Fader.pos(l.volume), range: 0...1, reset: Fader.pos(-6),
                        text: l.volume <= -59.5 ? "−∞" : dB(l.volume)
                    ) {
                        v in change(l.id, "volume") { $0.volume = Fader.db(v) }
                    }
                    Stepper(
                        "Transpose: \(l.transpose > 0 ? "+" : "")\(l.transpose)",
                        value: Binding(get: { l.transpose }, set: { v in change(l.id, "up") { $0.transpose = v } }), in: -36...36)
                    KeyRange(name: "Keys", low: l.low, high: l.high) { a, b in
                        change(l.id, "keys") {
                            $0.low = a
                            $0.high = b
                        }
                    }
                    Slide(
                        name: "Only When Played Harder Than", value: l.softest, range: 0...0.95, reset: 0,
                        text: l.softest < 0.01 ? "Off" : "\(Int((l.softest * 127).rounded()))"
                    ) { v in change(l.id, "soft") { $0.softest = v } }
                }
            } header: {
                HStack {
                    Text(l.sound.preset).font(.callout.weight(.semibold)).foregroundStyle(
                        Color(nsColor: l.mute ? .tertiaryLabelColor : .labelColor))
                    Spacer()
                    Menu("Options", systemImage: "ellipsis.circle") {
                        Menu("Change Sound") {
                            ForEach(Library.categories.filter { $0 != "Drums" }, id: \.self) { c in
                                Menu(c) {
                                    ForEach(Library.presets.filter { $0.category == c }) { p in
                                        Button(p.name) { change(l.id) { $0.sound = Sound(preset: p.name) } }
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("Remove", role: .destructive) {
                            app.editTrack(track.id, label: "Remove Layer") {
                                $0.layers?.removeAll { $0.id == l.id }
                                if $0.layers?.isEmpty == true {
                                    $0.layers = nil
                                    $0.low = nil
                                    $0.high = nil
                                }
                            }
                        }
                    }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    Toggle(l.sound.preset, isOn: Binding(get: { !l.mute }, set: { v in change(l.id) { $0.mute = !v } })).toggleStyle(
                        .switch
                    )
                    .controlSize(.mini).labelsHidden()
                }
            }
        }
    }
    private func change(_ id: ID, _ key: String? = nil, _ f: @escaping (inout Layer) -> Void) {
        app.editTrack(track.id, key.map { "layer" + id + $0 }, label: "Change Layer") { t in
            if let i = t.layers?.firstIndex(where: { $0.id == id }) { f(&t.layers![i]) }
        }
    }
}
/// The lowest and the highest key, by name.
private struct KeyRange: View {
    var name: String, low: Int, high: Int, set: (Int, Int) -> Void
    var body: some View {
        LabeledContent(name) {
            HStack(spacing: 4) {
                Picker("From", selection: Binding(get: { low }, set: { set($0, max($0, high)) })) { notes(0) }
                Text("to")
                Picker("To", selection: Binding(get: { high }, set: { set(min(low, $0), $0) })) { notes(127) }
            }.labelsHidden().fixedSize()
        }
    }
    @ViewBuilder private func notes(_ end: Int) -> some View {
        if end == 0 { Text("Lowest").tag(0) }
        ForEach(Array(stride(from: 12, through: 108, by: 1)), id: \.self) { Text(noteName($0)).tag($0) }
        if end == 127 { Text("Highest").tag(127) }
    }
}
extension AppModel {
    func addLayer(_ p: Preset, to t: ID) {
        guard song.track(t)?.kind == .instrument, !p.isDrums else { return }
        editTrack(t, label: "Add Layer") { $0.layers = ($0.layers ?? []) + [Layer(Sound(preset: p.name))] }
        if !playing { engine.audition(t, p.center, seconds: 0.8) }
    }
    /// The track's own sound from this key on, its first layer below it.
    func split(_ t: ID, at k: Int?) {
        editTrack(t, label: k == nil ? "Remove Split" : "Split Keyboard") {
            $0.low = k
            $0.high = nil
            for i in ($0.layers ?? []).indices {
                $0.layers![i].low = 0
                $0.layers![i].high = i == 0 ? k.map { $0 - 1 } ?? 127 : 127
            }
        }
    }
}
