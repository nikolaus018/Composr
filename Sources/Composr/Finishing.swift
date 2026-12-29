import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import SwiftUI

/// The last steps of a song: takes that match, the master, and a look at everything before it goes out.
extension AppModel {
    static func mastered(_ r: Mastering.Result) -> String {
        signed(
            String(
                format: "%.1f LUFS before, %.1f now, true peak %.1f dB", r.before.integrated, r.after.integrated,
                r.after.truePeak ?? r.after.peak))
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
    /// Sets a recording to its own tempo and moves it, by half a bar at most, so its bars fall on the song's.
    func lineUp(_ u: ID? = nil) {
        guard finishing == nil, let u = u ?? chosenRegions.first, let p = song.region(u), let c = song.clip(in: u) else { return }
        finishing = "Listening for the beat…"
        let here = sitting
        let st = engine.store
        let s = song
        Task {
            let f = await Task.detached { try? TempoFinder.find(c, in: s, store: st) }.value?.near(s.bpm(at: p.start))
            finishing = nil
            guard sitting == here, let now = song.clip(in: u) else { return }
            guard let f else {
                notice = "No steady beat was heard in \(c.name). Type its tempo in if you know it."
                return
            }
            let at = f.place((c.heard.first?.take ?? c.takes[0]).offset, bars: true)
            let k = f.tempo / now.tempo
            edit(label: "Line Up with Song") { s in
                guard let sec = s.region(u)?.use.section else { return }
                s.change(clipIn: u) {
                    $0.madeAt(f.tempo)
                    if $0.stretch == .off { $0.stretch = .voice }
                }
                s.refit(sec, by: k)
                s.lineUp(u, at: at.at, every: at.every)
            }
            notice =
                "\(c.name) was played at \(Notation.short(f.tempo, 2)) bpm. It follows the song now, and its \(at.every > 1 ? "bars" : "beats") fall on the song’s."
        }
    }
    /// - Parameter follow: the song takes the recording's tempo from there on, and the recording stays as it was played.
    func findTempo(_ id: ID, follow: Bool) {
        guard finishing == nil, let c = part?.clips.first(where: { $0.id == id }), let sec = sectionID else { return }
        finishing = "Listening for the beat…"
        let here = sitting
        let st = engine.store
        let s = song
        Task {
            let near = s.bpm(at: useID.flatMap { s.region($0) }?.start ?? 0)
            let g = await Task.detached { try? TempoFinder.find(c, in: s, store: st) }.value
            let f = follow ? g : g?.near(near)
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
                edit(label: "Find Tempo") { $0.refit(sec, by: f.tempo / c.tempo) }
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
                "Set tone, glue and loudness for the whole song. Replaces the effects on the master")
        }
    }
}
struct CheckView: View {
    @Environment(AppModel.self) private var app
    @State private var items: [ReleaseCheck.Item]?
    var body: some View {
        VStack(spacing: 0) {
            Text("Check Before Release").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Look.edge).padding(
                .vertical, 12)
            Divider()
            if let items {
                List(items) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(
                            systemName: i.mark == .good
                                ? "checkmark.circle.fill" : i.mark == .look ? "exclamationmark.circle.fill" : "xmark.octagon.fill"
                        ).foregroundStyle(i.mark == .good ? .green : i.mark == .look ? .orange : .red).accessibilityLabel(
                            i.mark == .good ? "Fine" : i.mark == .look ? "Worth a look" : "Problem"
                        ).frame(width: 16)  // the octagon is wider than the circles
                        VStack(alignment: .leading, spacing: 2) {
                            Text(curled(i.title))
                            Text(curled(i.detail)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.vertical, 3).padding(.horizontal, 4)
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
            }.padding(.horizontal, Look.edge).padding(.vertical, 14)
        }.frame(width: 480, height: 430).onExitCommand { app.checking = false }.task {
            let s = app.song
            let st = app.engine.store
            items = await Task.detached { ReleaseCheck.run(s, store: st) }.value
            Memory.giveBack()
        }
    }
}
