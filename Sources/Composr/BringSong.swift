import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import Foundation

extension AppModel {
    struct Brought {
        var title: String, text: String
    }
    /// Fetches a finished song and puts it into this one: every instrument on a track of its own, bar 1 at `at`, in one step.
    /// - Parameter follow: whether the song takes on its tempo and key. Without an answer, only an empty one does.
    func bring(
        song what: String, _ parts: SongParts, at start: Double, follow: Bool?, counts: [String: Double] = [:],
        say: @escaping @MainActor (String, Double) -> Void
    ) async throws -> Brought {
        guard isOpen, let folder = store?.audio else { throw AssistError("No song is open.") }
        guard finishing == nil else { throw AssistError("Something else is being worked out right now.") }
        guard recording == nil else { throw AssistError("Stop recording first.") }
        finishing = "Fetching the Song…"
        defer {
            finishing = nil
            finished = nil
            stopFinishing = nil
        }
        let here = sitting
        let work = Task.detached { () throws -> (ComposrReference.Score, Double, String, [(name: String, sound: [[Float]])]) in
            let r = try await References.shared.recording(of: what) { w, p in Task { @MainActor in say(w, p) } }
            try Task.checkCancellation()
            let s = Score(r.heard, count: counts[r.heard.name].flatMap { $0 == 1 ? nil : $0 })
            if parts.whole { return (s, s.firstBar + s.lag(in: r.sound), r.heard.title, [("", r.sound)]) }
            let got = try Splitting.run(r.sound) { v in
                Task { @MainActor in
                    say("Taking it apart", v)
                    if let a = AppModel.shared, a.stopFinishing != nil { a.finished = max(a.finished ?? 0, v) }
                }
            }
            return (s, s.firstBar + s.lag(in: got.first { $0.name == "Drums" }?.sound ?? r.sound), r.heard.title, try parts.pick(got))
        }
        stopFinishing = { [weak self] in
            work.cancel()
            self?.stopFinishing = nil
            self?.finished = nil
            self?.finishing = "Stopping…"
        }
        let (score, bar, title, got) = try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
        guard !work.isCancelled else { throw CancellationError() }
        try Task.checkCancellation()
        Memory.giveBack()
        guard sitting == here, recording == nil else { throw AssistError("The song changed in the meantime, so nothing was added.") }

        let follow = follow ?? isBlank
        let bpm = follow ? min(300, max(20, score.exactTempo)) : song.bpm(at: start)
        let fit = SongFit(tempo: score.exactTempo, firstBar: bar, song: bpm)
        var files: [(id: ID, name: String, sound: [[Float]])] = []
        for (n, x) in got {
            let id = newID()
            try AudioFiles.write(x, to: folder.appendingPathComponent(id + ".wav"))
            engine.store.insert(id, x)
            files.append((id, n, x))
        }
        var names: [String] = []
        let together = files.count > 1 ? newID() : nil
        edit(label: "Add \(title)") { s in
            if follow {
                s.setTempo(bpm, from: 0)
                s.key = score.key
            }
            var at = s.tracks.firstIndex { $0.kind == .bus || $0.kind == .master } ?? s.tracks.count
            for (id, n, x) in files {
                var t = Track(
                    name: self.freeName(n.isEmpty ? String(title.prefix(32)) : n), kind: .audio, color: s.tracks.count % 10, volume: -4)
                t.sends = [:]
                names.append(t.name)
                s.tracks.insert(t, at: at)
                at += 1
                let long = Double(x[0].count) / engineRate
                let full = n.isEmpty ? title : "\(title) \(n)"
                s.files.append(AudioFile(id: id, name: full, seconds: long, channels: x.count, split: together))
                let c = AudioClip(
                    name: full, start: 0, length: max(0.25, (long - fit.skip) * fit.tempo / 60),
                    takes: [Take(name: full, file: id, offset: fit.skip)], tempo: fit.tempo,
                    stretch: fit.stretch ?? (n == "Voice" ? .voice : .instrument))
                _ = s.newRecording(c, on: t.id, at: start + fit.wait, name: full)
            }
        }
        let tempo = Notation.short(score.exactTempo, 2)
        var text =
            "\(title) is in the song: \(names.joined(separator: ", ")), from bar \(Int(song.bar(start) + 0.001)), each from its bar 1 on."
        // Counted twice as fast, its fifth bar is the song's ninth.
        text +=
            abs(fit.tempo / score.exactTempo - 1) < 0.01
            ? " Bar numbers from reference fit\(start > 0.01 ? " from there" : "")."
            : " Here it's counted at \(Notation.short(fit.tempo, 2)) bpm, so its bar numbers from reference don't fit."
        text +=
            follow
            ? " The song follows it: \(tempo) bpm, \(score.key.name)."
            : fit.stretch == nil
                ? " It was made at \(tempo) bpm and is stretched to the song's \(Notation.short(bpm, 2))." : " It's at its own tempo."
        if !follow, score.key != song.key(at: start) {
            text += " It's in \(score.key.name), the song in \(song.key(at: start).name); it wasn't transposed."
        }
        if !score.steady { text += " Its tempo drifts as if played live, so later bars may lie beside the song's." }
        text += " Nothing that was there is muted."
        return Brought(title: title, text: text)
    }
}
