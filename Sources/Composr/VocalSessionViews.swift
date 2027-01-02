import ComposrCore
import ComposrEngine
import SwiftUI

// What a producer does with a singer: pick the best lines, have the hook sung again for the sides, find the key, and mix it all together.

/// The voices on top of a lead, one row each: what's sung already, and a button to sing what isn't.
struct LayersSection: View {
    @Environment(AppModel.self) private var app
    var track: Track
    var body: some View {
        if let lead = app.song.lead(of: track.id), case let parts = app.song.sungParts(of: lead.id), !parts.isEmpty {
            let part = app.layerPart(of: lead.id)
            let next = app.nextLayer(of: lead.id)
            SwiftUI.Section {
                if parts.count > 1 {
                    Picker("Part", selection: Binding(get: { part?.name ?? "" }, set: { app.layersFor = $0 })) {
                        ForEach(parts) { Text($0.name).tag($0.name) }
                    }.help("Parts that use a copy of the same take get the same layers")
                }
                ForEach(VoiceLayer.Kind.allCases) { k in
                    LayerRow(kind: k, lead: lead.id, next: k == next)
                }
                LabeledContent("Mix All Vocals") {
                    Menu("Choose Style") {
                        ForEach(AppModel.mixStyles, id: \.self) { n in Button(n) { app.mixVocals(n) } }
                    }.fixedSize().disabled(app.finishing != nil || app.recording != nil)
                }.help("Sets sound, level, space and echoes of every voice from what you really sang")
            } header: {
                Text("Vocal Layers")
            } footer: {
                Text(next?.advice ?? "All layers are there. Mix them together.").foregroundStyle(.secondary)
            }
        }
    }
}
private struct LayerRow: View {
    @Environment(AppModel.self) private var app
    var kind: VoiceLayer.Kind, lead: ID, next: Bool
    var body: some View {
        let there = app.hasLayer(kind, of: lead)
        let on = app.recording == .audio && app.track?.sings == VoiceLayer(of: lead, kind: kind)
        LabeledContent {
            if on {
                Button("Stop") { app.record() }
            } else {
                Button(there ? "Sing Again" : "Record") { app.recordLayer(kind) }.disabled(app.recording != nil || app.finishing != nil)
            }
        } label: {
            Label {
                Text(kind.title).fontWeight(next ? .semibold : .regular)
            } icon: {
                Image(systemName: there ? "checkmark.circle.fill" : "circle").foregroundStyle(there ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            }
        }.help(kind.advice).accessibilityValue(there ? "Recorded" : "Not recorded")
    }
}

extension AppModel {
    static let mixStyles = ["Emo Rap", "Pop", "Dark Trap", "Clean"]

    // MARK: Best lines

    /// Takes every line from the take that sang it best.
    /// - Parameter after: said before it, when it follows a recording.
    func bestLines(_ u: ID? = nil, after: String? = nil) {
        guard recording == nil, finishing == nil, let u = u ?? useID, let p = song.region(u), let c = song.clip(in: u), c.takes.count > 1 else { return }
        finishing = "Comparing your takes…"
        let here = sitting
        let (s, st) = (song, engine.store)
        Task {
            let b = await Task.detached { BestLines(c, at: p.origin + c.start, song: s, store: st) }.value
            finishing = nil
            guard sitting == here, let now = song.clip(in: u), now.takes.map(\.id) == c.takes.map(\.id) else { return }
            let first = after.map { $0 + " " } ?? ""
            guard let b else {
                notice = first + "There weren’t two takes of the same part to choose from."
                return
            }
            if b.changes(now) { edit(label: "Choose Best Lines") { $0.change(clipIn: u) { b.apply(to: &$0) } } }
            notice = first + b.said + (b.changes(now) ? " Undo brings back what you heard before." : " That’s what you hear already.")
        }
    }

    // MARK: Layers

    /// The part that's layered: the one that was chosen, otherwise a hook, otherwise the first that's sung.
    func layerPart(of lead: ID) -> Song.Stretch? {
        let p = song.sungParts(of: lead)
        return p.first { $0.name == layersFor } ?? p.first { n in ["hook", "chorus", "refrain"].contains { n.name.lowercased().contains($0) } } ?? p.first
    }
    func hasLayer(_ k: VoiceLayer.Kind, of lead: ID) -> Bool {
        guard let t = song.layer(k, of: lead), let p = layerPart(of: lead) else { return false }
        return song.regions(on: t.id).contains { $0.use.muted != true && $0.start < p.to - 1 && $0.end > p.from + 1 }
    }
    func nextLayer(of lead: ID) -> VoiceLayer.Kind? { VoiceLayer.Kind.allCases.first { !hasLayer($0, of: lead) } }
    /// Sets up a voice on top of the lead and records it, over just the bars the lead sings there.
    func recordLayer(_ k: VoiceLayer.Kind) {
        guard recording == nil, finishing == nil, let lead = trackID.flatMap(song.lead(of:)), let part = layerPart(of: lead.id),
            let r = song.sungReach(of: lead.id, in: part)
        else { return }
        let here = sitting
        let (s, st) = (song, engine.store)
        if k.steps != 0 { finishing = "Writing the harmony…" }
        Task {
            let made = await Task.detached { () -> (song: Song, track: ID, notes: Int)? in
                var s = s
                guard let t = s.addLayer(k, of: lead.id) else { return nil }
                let n = s.guideHarmony(k, of: lead.id, from: part.from, to: part.to, store: st)
                // A harmony's melody would pull a double away from the lead.
                if k.steps == 0 { for i in s.tracks.indices where s.tracks[i].guide == true && s.tracks[i].name.hasSuffix("Harmony Guide") { s.tracks[i].mute = true } }
                return (s, t, n)
            }.value
            if k.steps != 0 { finishing = nil }
            guard sitting == here, recording == nil, song == s, let made else { return }
            if k.steps != 0, made.notes == 0 {
                notice = "The lead has no clear notes there to build a harmony on."
                return
            }
            if made.song != song { edit(label: "Add \(k.title)") { $0 = made.song } }
            trackID = made.track
            loop(nil)
            span = TimeSpan(a: r.lowerBound, b: r.upperBound, tracks: [made.track])
            notice = k.advice
            record()
        }
    }
    /// A layer was sung: the same parts get it too, and what comes next is said.
    func layered(_ use: ID, _ k: VoiceLayer, from step: Int) {
        var n = 0
        edit(label: "Record") { n = $0.followCopies(of: use) }
        joinSteps(from: step)
        span = nil
        for g in song.guides where g.name.hasSuffix("Harmony Guide") && !g.mute { editTrack(g.id) { $0.mute = true } }
        joinSteps(from: step)
        let next = nextLayer(of: k.of)
        notice =
            "\(k.kind.title) is in" + (n > 0 ? ", and in \(n) more place\(n == 1 ? "" : "s") that use\(n == 1 ? "s" : "") the same take." : ".")
            + (next.map { " Next could be \($0.title)." } ?? " All layers are there. Mix them together.")
    }

    // MARK: Mix

    func mixVocals(_ style: String) {
        guard recording == nil, finishing == nil, let p = VocalPreset.find(style) else { return }
        finishing = "Mixing your vocals…"
        let here = sitting
        let (s, st) = (song, engine.store)
        Task {
            let r = await Task.detached { ProducerMix.run(s, style: p, store: st) }.value
            finishing = nil
            guard sitting == here, recording == nil else { return }
            guard let r else {
                notice = "There’s no voice in this song yet."
                return
            }
            if !history.isClean(song) { saveVersion("Before Mixing Vocals") }
            edit(label: "Mix Vocals") { ProducerMix.bring(r.song, into: &$0) }
            notice = "Your vocals are mixed as \(p.name). " + (r.missing.first ?? "Undo brings back the mix before.")
        }
    }

    // MARK: Key

    /// What's comfortable: as noted, otherwise estimated from the range.
    func comfort(_ r: VoiceRange) -> ClosedRange<Int> { VoiceRange.noted(in: Remembered.you) ?? r.comfort }
    /// Everything the leads sing, for finding a key. One part isn't enough: a verse was once higher than the hook the key was chosen for.
    nonisolated static func wholeMelody(_ s: Song, _ st: AudioStore) -> [(pitch: Int, length: Double)] {
        let end = s.totalBeats
        let m = ProducerMix.leads(s).flatMap { s.leadMelody(of: $0.id, from: 0, to: end, store: st) }
        let g = s.guides.filter { !$0.name.hasSuffix("Harmony Guide") }.flatMap { s.melody(on: $0.id) }
        return (m.count > 3 ? m : g).map { ($0.pitch, $0.length ?? 0.25) }
    }
    /// Moves the song to where all of it can be sung, and keeps the range for later songs.
    func use(_ f: VoiceRange.Fit, _ r: VoiceRange) {
        let sung = song.tracks.contains { t in t.kind == .audio && song.isVoice(t) && !song.regions(on: t.id).isEmpty }
        Remembered.keep(r)
        if f.shift != 0 { transposeSong(f.shift) }
        keyFound = nil
        notice =
            f.shift == 0
            ? "The song is in a good key for you already."
            : "The song went \(f.move) and is in \(f.key.name) now." + (sung ? " What you recorded stays as you sang it, so sing it again." : "")
    }
}
extension Remembered {
    /// Kept as a line among the other notes, where it can be read and changed.
    static func keep(_ r: VoiceRange) {
        let mark = "Voice range, measured:"
        let rest = you.split(separator: "\n").map(String.init).filter { !$0.hasPrefix(mark) }
        you = (rest + ["\(mark) \(r.said(flats: false))"]).joined(separator: "\n")
    }
}

/// Collects what's sung from low to high, piece by piece, and works out the range.
@MainActor @Observable final class RangeWatch {
    private(set) var range: VoiceRange?
    private(set) var seconds = 0.0
    @ObservationIgnored private var tracks: [PitchTrack] = []
    @ObservationIgnored private var sound: [Float] = []
    @ObservationIgnored private var at = 0
    @ObservationIgnored private var opened = 0
    @ObservationIgnored private var busy = false
    /// Tests give the sound, without a microphone.
    @ObservationIgnored var madeUp: ((Double) -> [Float])?
    @ObservationIgnored private var madeAt = 0.0
    func start(_ app: AppModel) {
        opened += 1
        tracks = []
        sound = []
        range = nil
        seconds = 0
        madeAt = 0
        busy = false
        if madeUp == nil { _ = app.engine.inputSince(&at, app.track?.kind == .audio ? app.track!.input : 0) }
    }
    func tick(_ app: AppModel) {
        var rate = engineRate
        if let madeUp {
            sound += madeUp(madeAt)
            madeAt += 0.15
        } else {
            let x = app.engine.inputSince(&at, app.track?.kind == .audio ? app.track!.input : 0)
            rate = x.rate
            sound += x.sound
        }
        // Two seconds at a time, so a long scale never has to be listened to again from the start.
        guard !busy, sound.count >= Int(rate * 2) else { return }
        busy = true
        let (x, o) = (sound, opened)
        sound = []
        Task {
            let t = await Task.detached(priority: .userInitiated) { VoiceAnalysis.track(RangeWatch.at48(x, rate)) }.value
            guard o == opened else { return }
            busy = false
            if !VoiceAnalysis.notes(t).isEmpty {
                tracks.append(t)
                seconds += 2
            }
            range = VoiceRange(tracks: tracks)
        }
    }
    nonisolated static func at48(_ x: [Float], _ rate: Double) -> [Float] {
        guard abs(rate - engineRate) > 1, x.count > 2 else { return x }
        let k = rate / engineRate
        return (0..<Int(Double(x.count - 1) / k)).map { i in
            let p = Double(i) * k
            let n = Int(p)
            return x[n] + (x[n + 1] - x[n]) * Float(p - Double(n))
        }
    }
}
/// Sing from low to high, and see which key suits the song.
struct KeyFinderView: View {
    @Environment(AppModel.self) private var app
    @State private var melody: [(pitch: Int, length: Double)] = []
    private let clock = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()
    var body: some View {
        let r = app.voiceRange.range
        let flats = app.song.key.prefersFlats
        let comfort = r.map { app.comfort($0) }
        let f = comfort.map { VoiceRange.fit(melody, key: app.song.key, comfort: $0) }
        VStack(spacing: 12) {
            Text(r == nil ? "Sing “ah” from your lowest note to your highest" : "Go on until you’ve reached both ends").font(.headline)
                .foregroundStyle(r == nil ? .secondary : .primary).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 34)
            InputBar(bare: true)
            Grid(alignment: .leading, verticalSpacing: 6) {
                row("Range", r.map { "\(Pitch.name($0.low, flats: flats)) – \(Pitch.name($0.high, flats: flats))" })
                row("Comfortable", comfort.map { "\(Pitch.name($0.lowerBound, flats: flats)) – \(Pitch.name($0.upperBound, flats: flats))" })
                row("Best Key", f.map { $0.shift == 0 ? "\($0.key.name), as now" : "\($0.key.name), \(abs($0.shift)) \($0.shift > 0 ? "up" : "down")" })
            }
            if let r, let f {
                Text(say(f, flats)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Start Over") { app.voiceRange.start(app) }
                    Button(f.shift == 0 ? "Keep This Key" : "Move Song \(f.shift > 0 ? "Up" : "Down") \(abs(f.shift))") {
                        app.use(f, r)
                        app.tunerOpen = false
                    }.keyboardShortcut(.defaultAction)
                }
            }
        }.onAppear { app.voiceRange.start(app) }.onReceive(clock) { _ in app.voiceRange.tick(app) }.task {
            let (s, st) = (app.song, app.engine.store)
            melody = await Task.detached { AppModel.wholeMelody(s, st) }.value
        }.onChange(of: f) { app.keyFound = f }
    }
    private func say(_ f: VoiceRange.Fit, _ flats: Bool) -> String {
        let n = f.key.prefersFlats
        guard f.known else {
            return "Nothing is sung in this song yet, so this goes by the key alone. Sing it once, then look again."
        }
        let span = "\(f.shift == 0 ? "Your melody goes" : "Moved \(f.move), your melody goes") from \(Pitch.name(f.low, flats: n)) to \(Pitch.name(f.high, flats: n)) in the whole song."
        return f.over > 1
            ? span + " That’s still high for you: no key fits all of it, so sing the highest notes lower."
            : f.under > 2 ? span + " The lowest notes stay low for you, because higher the top would be too much." : span
    }
    private func row(_ n: String, _ v: String?) -> some View {
        GridRow {
            Text(n)
            Text(v ?? "–").foregroundStyle(.secondary).monospacedDigit().gridColumnAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
