import AppKit
import SwiftUI
import Observation
import ComposrCore
import ComposrEngine
import ComposrAssist
import ComposrReference

/// AI assistants working in the open song. They never touch the screen: requests arrive over a private socket, become ordinary undoable edits, and wait while hands are busy.
@MainActor @Observable final class Assistant {
    struct Entry: Identifiable { let id = UUID(); var by: String, what: String, at = Date(), place: Place? = nil, track: ID? = nil, here = false }
    /// Ideas on offer. The song keeps playing while you flip between them.
    struct Offer: Identifiable { let id = UUID(); var title: String, by: String, options: [(name: String, what: [JSON])], choice: Int?, base: Song, levels: [ID: Double]? }
    var on = UserDefaults.standard.object(forKey: "assistant") as? Bool ?? true { didSet { UserDefaults.standard.set(on, forKey: "assistant"); on ? start() : stop() } }
    /// Another copy of Composr is already the one assistants talk to.
    private(set) var busyElsewhere = false
    private(set) var log: [Entry] = []
    private(set) var offer: Offer?
    /// `about` is the line as it was, to find it again when lines above it come or go.
    struct Words: Identifiable { let id = UUID(); var kind: String, line: Int, items: [String], about = "" }
    /// Words or lines on offer beside the lyrics.
    var words: [Words] = []
    /// Who asked for something, and when.
    private(set) var last: (name: String, at: Date)?
    private(set) var working: String?
    /// Parts that just changed, as "track|section", so the song can show where.
    private(set) var glow: Set<String> = []
    var open: Bool { get { AppModel.shared.map { $0.panelOpen && $0.panel == .claude } ?? false } set { AppModel.shared?.panel(.claude, newValue) } }
    let chat = Chat()
    @ObservationIgnored private var server: Wire.Server?
    @ObservationIgnored private var outcome: String?
    @ObservationIgnored private var guarded = false
    /// How often in a row a beat was sent back. After twice it goes through, so nobody argues forever.
    @ObservationIgnored private var sentBack = 0
    @ObservationIgnored private var glowing: Task<Void, Never>?
    private var app: AppModel { AppModel.shared! }

    @ObservationIgnored private var watching = false
    func start() {
        // Another copy may have been in the way and is gone by now.
        if !watching { watching = true; NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { AppModel.shared?.assistant.start() } } }
        guard on, server == nil else { return }
        // Test copies only listen when their test gives them a socket of their own.
        let env = ProcessInfo.processInfo.environment; if env["COMPOSR_HOME"] != nil, env["COMPOSR_SOCKET"] == nil { return }
        let s = Wire.Server { t, a, c in await MainActor.run { AppModel.shared?.assistant }?.handle(t, a, c) ?? Reply("Composr is still starting. Try again.", failed: true) }
        if s.start() { server = s; busyElsewhere = false } else { busyElsewhere = true }
    }
    func stop() { server?.stop(); server = nil }
    /// Another song is open now, so everything here belongs to the past.
    func songChanged() { log = []; words = []; offer = nil; glow = []; outcome = nil; guarded = false; if chat.busy, working != nil { chat.carry(to: app.store?.url) } else { chat.open(app.store?.url) } }

    // MARK: Requests

    func handle(_ tool: String, _ a: JSON, _ who: String) async -> Reply {
        last = (who, Date()); working = who; defer { working = nil }
        do { return Reply(try await run(tool, a, who)) } catch let e as AssistError { return Reply(e.message, failed: true) } catch { return Reply(error.localizedDescription, failed: true) }
    }
    private func need() throws { guard app.isOpen else { let r = app.recents.prefix(8).map { $0.deletingPathExtension().lastPathComponent }; throw AssistError("No song is open in Composr. " + (r.isEmpty ? "Start one with the songs tool." : "Recent songs: \(r.joined(separator: ", ")). Ask which one to open, or start a new one with the songs tool.")) } }
    var focus: Focus { var f = Focus(track: app.trackID, section: app.sectionID, use: app.useID); f.onlyHere = app.editsHere; f.picked = app.solidNotes.filter { app.picked.contains(NoteKey($0)) }; f.playing = app.playing; f.looping = app.loopSection; f.beat = app.engine.beat(); return f }
    /// Changing notes under someone's fingers would lose what they're doing, so this waits for a quiet moment.
    func quiet() async throws {
        var tries = 0
        while app.recording != nil || NSEvent.pressedMouseButtons != 0 && NSApp.isActive || app.measuring {
            tries += 1; if tries > 400 { throw AssistError("The musician is \(app.recording != nil ? "recording" : "in the middle of something") right now, so nothing was changed. Try again in a moment.") }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    /// Reasons to rewrite, or nil when it's good enough to be heard.
    private func sendBack(_ v: Critic.Verdict, _ ops: [JSON]) -> String? {
        guard !v.serious.isEmpty, sentBack < 2 else { sentBack = 0; return nil }
        sentBack += 1; return (v.serious + v.minor).map { "- " + $0 }.joined(separator: "\n") + "\nRewrite the parts named here and send everything again."
    }
    private func levels(_ ops: [JSON]) async throws -> [ID: Double]? {
        guard Changes.needsLevels(ops) else { return nil }; let st = app.engine.store; var s = app.song
        // The mix is measured as it will be once the other changes are in.
        if let i = ops.firstIndex(where: { $0["op"].text == "balance" }), i > 0 { try Changes.apply(Array(ops[..<i]), to: &s, focus, store: st) }
        let song = s; return await Task.detached { Balancer.levels(song, store: st) }.value
    }

    private func run(_ tool: String, _ given: JSON, _ who: String) async throws -> String {
        // Lists sometimes arrive as text that holds a list.
        var a = given; if let t = a["do"].text, let l = JSON.parse(Data(t.utf8)), l.list != nil, var o = a.object { o["do"] = l; a = .object(o) }
        let store = app.engine.store
        switch tool {
        case "look":
            try need(); let s = app.song, f = focus, tq = a["track"].text, sq = a["pattern"].text; if tq == nil, sq == nil {
                var o = Describe.overview(s, f); if let t = f.track.flatMap({ s.track($0) }), let x = f.section { o += "\n\nOpen part: " + Describe.part(t, Place(x, use: f.use), s) }
                if let q = offer { o += "\n\nIdeas waiting for the musician: \(q.title). " + (q.choice.map { "Trying \"\(q.options[$0].name)\" now." } ?? "None tried yet.") } else if let x = outcome { o += "\n\n" + x }; return o
            }
            let at = try s.find(section: sq, f); if tq?.lowercased() == "all" || tq == nil { return s.parts.filter { s.part($0.id, at)?.isEmpty == false }.map { Describe.part($0, at, s) }.joined(separator: "\n\n").ifEmpty("\(s.title(at)) is empty.") }
            return Describe.part(try s.find(track: tq, f, any: true), at, s)
        case "find": let s = app.isOpen ? app.song : nil; return try Catalog.find(a["kind"].text ?? "", a["query"].text, track: a["kind"].text == "controls" ? try s?.find(track: a["track"].text, focus, any: true) : nil, s)
        case "change":
            try need(); let ops = a["do"].list ?? [], why = String((a["why"].text ?? "Changed the song").prefix(90)); let v = try await levels(ops); try await quiet(); try need()
            var s = app.song; let said = try Changes.apply(ops, to: &s, focus, volumes: v, store: store); guard s != app.song else { return "Nothing changed: the song was already like that.\n" + said.map { "- " + $0 }.joined(separator: "\n") }
            let v2 = Critic.review(ops, from: app.song, to: s); if a["sure"].bool != true, let no = sendBack(v2, ops) { throw AssistError("Nothing was changed yet, because of this:\n" + no) }
            guardFirst(who); let old = app.song; app.review = nil; app.edit(label: why, by: who) { $0 = s }; app.picked = app.picked.intersection(app.gridNotes.map(NoteKey.init)); note(who, why, old, s)
            let rest = v2.serious + v2.minor; return "Done, as one step the musician can undo.\n" + said.map { "- " + $0 }.joined(separator: "\n") + (rest.isEmpty ? "" : "\nWorth improving now, before you answer:\n" + rest.map { "- " + $0 }.joined(separator: "\n"))
        case "suggest":
            try need(); if let w = a["pick"].text {
                guard let q = offer else { throw AssistError("There are no ideas on offer.") }; try await quiet(); if ["none", "no", "close"].contains(w.lowercased()) { dismiss(); return "The ideas are closed, and the song is as it was before them." }
                guard let i = q.options.firstIndex(where: { $0.name.lowercased() == w.lowercased() }) ?? q.options.firstIndex(where: { $0.name.lowercased().contains(w.lowercased()) }) else { throw AssistError("On offer are: \(q.options.map(\.name).joined(separator: ", ")).") }
                tryOut(i, hear: false); guard offer?.choice == i else { throw AssistError("That idea no longer fits the song. Make the change yourself.") }; keep(); return "Kept \"\(q.options[i].name)\". It's in the song now."
            }
            guard let list = a["options"].list, !list.isEmpty, list.count <= 6 else { throw AssistError("Give 2 to 4 options, each with a name and a list called \"do\".") }
            var opts: [(name: String, what: [JSON])] = [], v: [ID: Double]?
            for (i, x) in list.enumerated() {
                let n = String((x["name"].text ?? "Idea \(i + 1)").prefix(28)), ops = x["do"].list ?? []; if v == nil { v = try await levels(ops) }
                var s = app.song; do { try Changes.apply(ops, to: &s, focus, volumes: v, store: store) } catch let e as AssistError { throw AssistError("Option \"\(n)\": \(e.message) Nothing was offered.") }; guard s != app.song else { throw AssistError("Option \"\(n)\" wouldn't change anything.") }
                if a["sure"].bool != true, let no = sendBack(Critic.review(ops, from: app.song, to: s), ops) { throw AssistError("Nothing was offered yet, because of this in \"\(n)\":\n\(no)") }; opts.append((n, ops))
            }
            try await quiet(); if let q = offer { q.choice == nil ? (offer = nil) : keep() }
            offer = Offer(title: String((a["title"].text ?? "Ideas").prefix(60)), by: who, options: opts, choice: nil, base: app.song, levels: v); outcome = nil
            return "The musician now sees \(opts.count == 1 ? "it" : "all \(opts.count)") in Composr and can try \(opts.count == 1 ? "it" : "each one") over their music. Nothing has changed yet. Tell them it's there; look says later what they kept."
        case "listen":
            try need(); let s = app.song, f = focus, sq = a["pattern"].text, t = try a["track"].text.map { try s.find(track: $0, f) }; var scope = PlayScope.song, title = "the whole song"
            if sq?.lowercased() != "song" { let p = try s.find(section: sq, f); scope = .section(p.section, use: p.use); title = s.title(p) }; let sc = scope, ti = title
            return await Task.detached { Ear.listen(s, store: store, scope: sc, title: t.map { "\($0.name) in \(ti)" } ?? ti, only: t) }.value
        case "reference":
            let q = a["song"].text ?? "", count: Double? = switch a["count"].text { case "half": 0.5; case "double": 2; default: nil }; let r = try await References.shared.listen(to: q) { w, p in Task { @MainActor in AppModel.shared?.assistant.chat.step(w + "…" + (p > 0 ? " \(Int(p * 100))%" : "")) } }
            let bars = try a["bars"].text.map { t -> ClosedRange<Int> in let n = t.split { !$0.isNumber }.compactMap { Int($0) }; guard let x = n.first, x > 0, n.count <= 2, (n.last ?? x) >= x else { throw AssistError("\"bars\" is like \"9-16\".") }; return x...(n.last ?? x) }
            return await Task.detached { let s = Score(r.heard, count: count); return bars.map { s.exactly($0) } ?? s.text + (r.others.isEmpty ? "" : "\n\nIf this was the wrong song, call again with one of these links: " + r.others.map { "\($0.name) \($0.link)" }.joined(separator: "; ")) }.value
        case "play": try need(); return try transport(a)
        case "show": if a["view"].text != "start" { try need() }; return try show(a)
        case "settings": return try settings(a)
        case "samples": return try await samples(a, who)
        case "undo":
            try need(); try await quiet(); let n = max(1, min(20, Int(a["steps"].number ?? 1))); var back: [String] = []
            if a["redo"].bool == true { while back.count < n, app.canRedo { back.append(app.redoName.replacingOccurrences(of: "Redo ", with: "")); app.redo() }; guard !back.isEmpty else { throw AssistError("There's nothing to redo.") }; return "Did again: \(back.joined(separator: ", "))." }
            let any = a["anyones"].bool == true; while back.count < n, let s = app.undoStack.last, any || s.by == who { back.append(s.label ?? "a change"); app.undo() }
            guard !back.isEmpty else { throw AssistError(app.undoStack.contains { $0.by == who } ? "The musician changed something after your last change, so undoing would take that back too. They can undo it themselves, or you can change it back." : "You haven't changed anything in this song yet.") }
            log.append(Entry(by: who, what: "Took back: \(back.joined(separator: ", "))")); return "Took back: \(back.joined(separator: ", "))."
        case "songs": return try await songs(a)
        case "versions": try need(); return try await versions(a, who)
        case "lyrics": try need(); let all = (app.song.lyrics ?? "").components(separatedBy: "\n")
            if a["action"].text == "read" { guard app.song.lyrics?.isEmpty == false else { return "There are no lyrics yet." }; let r = Lyrics.rhymes(all), s = app.song; return "\(Notation.short(s.tempo)) bpm, a bar lasts \(Notation.short(s.barLength * 60 / s.tempo, 1)) seconds.\n" + all.enumerated().map { i, l in "\(i + 1). \(Lyrics.cue(l, bar: s.barLength).map { "(sung at \(Notation.position($0.beat, bar: s.barLength))) \($0.words)" } ?? l)" + (Lyrics.syllables(l) > 0 ? "  (\(Lyrics.syllables(l)) syllables\(r[i].map { ", rhyme \(String(UnicodeScalar(65 + UInt8($0 % 26))))" } ?? ""))" : "") }.joined(separator: "\n") }
            guard a["action"].text == "offer", let k = a["kind"].text, ["words", "next", "replace"].contains(k), let n = a["line"].number.map({ Int($0) - 1 }), all.indices.contains(n) else { throw AssistError("To offer, give kind (words, next or replace), a line from 1 to \(all.count), and items.") }
            let items = (a["items"].list ?? []).compactMap(\.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }; guard !items.isEmpty, items.count <= (k == "words" ? 14 : 6) else { throw AssistError("Give up to 12 words, or up to 5 lines.") }; guard !items.contains(where: { $0.contains("\n") }) else { throw AssistError("One line at a time. This is for ideas, not whole verses.") }
            let new = Words(kind: k, line: n, items: items.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }, about: all[n]); words = Array((words.filter { $0.kind != k || $0.line != n } + [new]).suffix(6)); app.writing = true; open = false; return "They're beside the lyrics now, for the musician to pick from." + (words.count > 1 ? " \(words.count) sets are there together, each under its line." : "") + " Don't repeat them in your answer."
        case "export": return try await export(a)
        default: throw AssistError("Composr has no tool called \(tool).")
        }
    }
    private func songs(_ a: JSON) async throws -> String {
        let n = a["name"].text?.trimmingCharacters(in: .whitespaces) ?? ""
        switch a["action"].text {
        case "list": app.findRecents(); return app.recents.prefix(60).map { "- " + $0.deletingPathExtension().lastPathComponent + ($0.standardizedFileURL == app.store?.url.standardizedFileURL ? " (open)" : "") }.joined(separator: "\n").ifEmpty("There are no songs yet.")
        case "open":
            app.findRecents(); let all = app.recents.map { ($0, $0.deletingPathExtension().lastPathComponent) }, l = n.lowercased(); guard !l.isEmpty else { throw AssistError("Say which song.") }
            let hit = all.filter { $0.1.lowercased() == l }.first.map { [$0] } ?? all.filter { $0.1.lowercased().contains(l) }; guard hit.count == 1 else { throw AssistError(hit.isEmpty ? "There's no song called \"\(n)\". Songs: \(all.prefix(20).map(\.1).joined(separator: ", "))." : "Several songs match: \(hit.map(\.1).joined(separator: ", ")).") }
            try await quiet(); app.open(hit[0].0); guard app.song.name == hit[0].1 || app.store?.url.standardizedFileURL == hit[0].0.standardizedFileURL else { throw AssistError(app.notice ?? "Couldn't open it.") }; return "Opened.\n\n" + Describe.overview(app.song, focus)
        case "new":
            try await quiet(); app.newSong(named: n.isEmpty ? "New Song" : n); return "Started \"\(app.song.name)\" with four empty drum rows.\n\n" + Describe.overview(app.song, focus)
        case "rename": try need(); guard !n.isEmpty else { throw AssistError("What should it be called?") }; app.notice = nil; app.rename(n); guard app.song.name == AppModel.fileName(n) else { throw AssistError(app.notice ?? "It couldn't be renamed.") }; return "The song is called \(app.song.name)."
        case "duplicate": try need(); app.duplicateSong(); return "Made a copy, \(app.song.name), and opened it."
        case "trash": app.findRecents(); guard let u = n.isEmpty ? app.store?.url : app.recents.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == n.lowercased() }) else { throw AssistError("There's no song called \"\(n)\".") }; app.trashing = u; return "Composr is asking the musician to confirm moving \(u.deletingPathExtension().lastPathComponent) to the Trash."
        default: throw AssistError("\"action\" is list, open, new, rename, duplicate or trash.")
        }
    }
    private func export(_ a: JSON) async throws -> String {
        try need(); let s = app.song, st = app.engine.store, what = a["what"].text ?? "song"; guard ["song", "pattern", "tracks", "midi"].contains(what) else { throw AssistError("\"what\" is song, pattern, tracks or midi.") }
        var o = ExportOptions(); let f = a["format"].text ?? "wav"; guard let x = ["wav": AudioFiles.Format.wav24, "m4a": .m4a, "flac": .flac, "aiff": .aiff24][f] else { throw AssistError("\"format\" is wav, m4a, flac or aiff.") }; o.format = x
        if let l = a["loudness"].number { guard (-30 ... -6).contains(l) else { throw AssistError("\"loudness\" goes from -30 to -6 LUFS.") }; o.loudness = l }; var name = s.name
        if what == "pattern" { let p = try s.find(section: a["pattern"].text, focus); o.scope = .section(p.section, use: p.use); name += " " + (s.seen(p)?.name ?? "") }
        let dir = AppModel.home.appendingPathComponent("Exports"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); let ext = what == "midi" ? ".mid" : what == "tracks" ? " tracks" : "." + x.ext; name = AppModel.fileName(name)
        var u = dir.appendingPathComponent(name + ext), k = 2; while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name) \(k)\(ext)"); k += 1 }; let to = u, opt = o
        return try await Task.detached { switch what { case "midi": try MIDIFile.data(s).write(to: to, options: .atomic); return "Saved \(to.path)"; case "tracks": let n = try Exporter.stems(s, store: st, to: to, opt).count; return "Saved \(n) tracks in \(to.path)"; default: let m = try Exporter.export(s, store: st, to: to, opt); return String(format: "Saved %@ (%.1f LUFS, peak %.1f dB)", to.path, m.integrated, m.peak) } }.value
    }

    // MARK: What the musician sees

    /// The song as it was before an assistant first touched it is always one click away in Versions.
    private func guardFirst(_ who: String) { guard !guarded else { return }; guarded = true; if !app.history.isClean(app.song) { app.saveVersion("Before \(who)") } }
    private func note(_ who: String, _ what: String, _ a: Song, _ b: Song) {
        let hit = changed(a, b); log.append(Entry(by: who, what: what, place: hit.first.map { Place($0.section) }, track: hit.first?.track, here: chat.busy)); if log.count > 60 { log.removeFirst() }; light(hit)
    }
    func wrote(_ who: String, _ what: String, _ a: Song, _ b: Song) { note(who, what, a, b) }
    private func light(_ hit: [(track: ID, section: ID)]) { glow = Set(hit.map { "\($0.track)|\($0.section)" }); glowing?.cancel(); glowing = Task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { glow = [] } } }
    /// Which parts sound different, in the order they're shown.
    private func changed(_ a: Song, _ b: Song) -> [(track: ID, section: ID)] {
        func show(_ s: Song, _ t: ID, _ x: SongSection) -> String { guard let p = x.parts[t] else { return "" }; return p.lanes.map { l in "\(l.source)\(l.steps)\(l.muted)\(l.articulation)\(l.center)" + (s.rhythm(l.rhythm).map { "\($0.hits)\($0.length)" } ?? "") }.joined() + "\(s.feel(p.feel).map { "\($0.swing)\($0.push)\($0.human)\($0.tighten)" } ?? "")\(p.muted)\(p.automation)" }
        return b.sections.flatMap { x in b.parts.compactMap { t in show(b, t.id, x) != (a.section(x.id).map { show(a, t.id, $0) } ?? "") ? (t.id, x.id) : nil } }
    }
    /// The song and what's open, short enough to go along with every message.
    var glance: String {
        let s = app.song, f = focus; var o = Describe.overview(s, f); if let t = f.track.flatMap({ s.track($0) }), let x = f.section, t.kind != .bus, t.kind != .master { o += "\n\nOpen channel: " + Describe.part(t, Place(x, use: f.use), s) }
        o += "\nOn screen: " + (app.screen == .mix ? "mixer" : app.tab == .automation ? "automation" : app.pane == .steps ? "steps" : "piano roll") + (app.writing ? ", lyrics" : ""); if let q = offer { o += "\nIdeas waiting: \(q.title), \(q.choice.map { "trying \(q.options[$0].name)" } ?? "none tried yet")" } else if let x = outcome { o += "\n" + x }; return String(o.prefix(9000))
    }
    /// Points Claude at something and puts the cursor in the box.
    /// Opens the chat with the cursor in the box, or closes it when you're already typing in it.
    func ask() { if open, Keys.typing { open = false } else { open = true; chat.focus += 1 } }
    func point(at what: String?) { open = true; chat.about = what; chat.focus += 1 }
    func show(_ e: Entry) { app.screen = .song; if let p = e.place, app.sectionID != p.section { app.open(pattern: p.section) }; if let t = e.track, app.song.track(t) != nil { app.trackID = t } }

    // MARK: Trying ideas

    /// Puts an idea into the song, or takes it out again with nil. All of it is one undo step.
    func tryOut(_ i: Int?, hear: Bool = true) {
        guard var q = offer, i != q.choice, app.recording == nil else { return }; var s = q.base
        if let i { do { try Changes.apply(q.options[i].what, to: &s, focus, volumes: q.levels, store: app.engine.store) } catch { app.notice = "That idea no longer fits the song."; return }; if q.choice == nil { guardFirst(q.by) } }
        q.choice = i; let old = q.base; app.edit("offer", label: q.title, by: q.by) { $0 = s }; offer = q; if i == nil { glow = []; return }
        let hit = changed(old, s); light(hit); app.screen = .song
        // Show it and play it: an idea nobody hears isn't worth much.
        if let h = hit.first, !hit.contains(where: { $0.section == app.sectionID }) { app.open(pattern: h.section) }; if let h = hit.first(where: { $0.section == app.sectionID }), !hit.contains(where: { $0.section == app.sectionID && $0.track == app.trackID }) { app.trackID = h.track }
        if hear, !app.playing { app.play(from: app.loopSection ? 0 : nil) }
    }
    func keep() { guard let q = offer, let i = q.choice else { return }; let n = q.options[i].name; offer = nil; outcome = "Last ideas (\(q.title)): the musician kept \"\(n)\"."; log.append(Entry(by: q.by, what: "\(q.title): \(n)", place: app.sectionID.map { Place($0) }, track: app.trackID)); app.endStep() }
    func dismiss() { guard let q = offer, app.recording == nil else { return }; if q.choice != nil { tryOut(nil); app.dropStep(q.title, by: q.by) }; offer = nil; outcome = "Last ideas (\(q.title)): the musician didn't keep any." }
    /// The song was changed some other way. An idea in use counts as kept; otherwise the ideas now start from the new song.
    func edited(undone: Bool = false) { guard var q = offer else { return }; if undone, q.choice != nil { offer = nil; outcome = "Last ideas (\(q.title)): the musician tried them and undid them." } else if q.choice != nil { let i = q.choice!; offer = nil; outcome = "Last ideas (\(q.title)): the musician kept \"\(q.options[i].name)\" and went on from there." } else { q.base = app.song; offer = q } }
}
private extension String { func ifEmpty(_ o: String) -> String { isEmpty ? o : self } }
