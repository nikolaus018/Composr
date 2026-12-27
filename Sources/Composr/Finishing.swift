import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import SwiftUI

/// The last steps of a song: takes that match, the master, and a look at everything before it goes out.
extension AppModel {
    static func mastered(_ r: Mastering.Result) -> String {
        String(
            format: "%.1f LUFS before, %.1f now, true peak %.1f dB", r.before.integrated, r.after.integrated,
            r.after.truePeak ?? r.after.peak)
    }
    func master(to loudness: Double) {
        guard isOpen, finishing == nil, let id = song.master?.id else { return }
        finishing = "Mastering…"
        let here = sitting
        let s = song
        let st = engine.store
        Task {
            let r = await Task.detached { Mastering.run(s, store: st, loudness: loudness) }.value
            finishing = nil
            Memory.giveBack()
            guard sitting == here else { return }
            guard let r, song.master?.id == id else {
                notice = "Nothing plays yet, so there’s nothing to master."
                return
            }
            editTrack(id, label: "Master") {
                $0.effects = r.effects
                $0.volume = r.volume
            }
            notice = "Mastered: \(AppModel.mastered(r)). Undo brings back what was on the master."
        }
    }
    /// Every take on a voice as loud as the others and alike in colour.
    func matchTakes(_ t: ID? = nil) {
        guard finishing == nil, let t = t ?? trackID, let k = song.track(t), k.kind == .audio else { return }
        finishing = "Comparing takes…"
        let here = sitting
        let clips = song.clips(of: t)
        let st = engine.store
        Task {
            let r = await Task.detached { TakeMatch.run(clips, store: st) }.value
            finishing = nil
            guard sitting == here else { return }
            guard let r, song.track(t) != nil else {
                notice = "\(k.name) needs at least two takes of a second or more to compare."
                return
            }
            edit(label: "Match Takes") { $0.set(takes: r, on: t) }
            notice = "\(r.count) takes on \(k.name) sound alike now."
        }
    }
}
extension AppModel {
    /// How fast a recording was played, heard in the stretch of it that's used.
    nonisolated static func tempo(of c: AudioClip, _ st: AudioStore) throws -> TempoFinder.Found? {
        guard let t = c.heard.first?.take ?? c.takes.first, let x = st.channels(t.file) else { return nil }
        let a = max(0, Int(t.offset * engineRate))
        let b = min(x[0].count, a + Int(c.length * 60 / c.tempo * engineRate))
        guard b > a else { return nil }
        let y = x.count > 1 ? zip(x[0][a..<b], x[1][a..<b]).map { ($0 + $1) / 2 } : Array(x[0][a..<b])
        return try TempoFinder.find(y)
    }
    /// - Parameter follow: the song takes the recording's tempo from there on, and the recording stays as it was played.
    func findTempo(_ id: ID, follow: Bool) {
        guard finishing == nil, let c = part?.clips.first(where: { $0.id == id }), let sec = sectionID else { return }
        finishing = "Listening for the beat…"
        let here = sitting
        let st = engine.store
        Task {
            let f = await Task.detached { try? AppModel.tempo(of: c, st) }.value
            finishing = nil
            guard sitting == here else { return }
            guard let f else {
                notice = "No steady beat was heard in \(c.name). Type its tempo in if you know it."
                return
            }
            guard sectionID == sec, part?.clips.contains(where: { $0.id == id }) == true else { return }
            let at = useID.flatMap { song.region($0) }?.start ?? 0
            asOne(follow ? "Song Follows Recording" : "Find Tempo") {
                editPart(label: "Find Tempo") { p, _ in if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i].madeAt(f.tempo) }
                }
                if follow {
                    edit(label: "Change Tempo") { $0.setTempo(f.tempo, from: at) }
                }
            }
            notice =
                "\(c.name) was played at \(Notation.short(f.tempo, 2)) bpm"
                + (f.stray > 25 ? ", but not evenly: it strays by about \(Int(f.stray)) ms." : ".")
        }
    }
}
/// Three ways to finish a song, on the master.
struct MasterMenu: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.finishing != nil {
            ProgressView().controlSize(.small).frame(height: 22).help(app.finishing ?? "")
        } else {
            Menu("Mastering") {
                Button("For Streaming, −14 LUFS") { app.master(to: -14) }
                Button("Loud, −11 LUFS") { app.master(to: -11) }
                Button("Very Loud, −8 LUFS") { app.master(to: -8) }
                Divider()
                Button("Check Before Release…") { app.checking = true }
            }.controlSize(.small).help(
                "Listens to the whole song and sets tone, glue and loudness on the master. It replaces the effects there")
        }
    }
}
struct CheckView: View {
    @Environment(AppModel.self) private var app
    @State private var items: [ReleaseCheck.Item]?
    var body: some View {
        VStack(spacing: 0) {
            Text("Check Before Release").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(
                .vertical, 12)
            Divider()
            if let items {
                List(items) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(
                            systemName: i.mark == .good
                                ? "checkmark.circle.fill" : i.mark == .look ? "exclamationmark.circle.fill" : "xmark.octagon.fill"
                        ).foregroundStyle(i.mark == .good ? .green : i.mark == .look ? .orange : .red).accessibilityLabel(
                            i.mark == .good ? "Fine" : i.mark == .look ? "Worth a look" : "Problem")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i.title)
                            Text(i.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.vertical, 3)
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Listening to the whole song…").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                if let items {
                    let n = items.filter { $0.mark != .good }.count
                    Text(n == 0 ? "Ready for release" : "\(n) thing\(n == 1 ? "" : "s") to look at").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { app.checking = false }.keyboardShortcut(.defaultAction)
            }.padding(14)
        }.frame(width: 480, height: 430).onExitCommand { app.checking = false }.task {
            let s = app.song
            let st = app.engine.store
            items = await Task.detached { ReleaseCheck.run(s, store: st) }.value
            Memory.giveBack()
        }
    }
}
