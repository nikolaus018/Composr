import AppKit
import SwiftUI
import Observation
import ComposrCore
import ComposrEngine
import ComposrAssist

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
    struct Words { var kind: String, line: Int, items: [String] }
    /// Words or lines on offer beside the lyrics.
    var words: Words?
    /// Who asked for something, and when.
    private(set) var last: (name: String, at: Date)?
    private(set) var working: String?
    /// Parts that just changed, as "track|section", so the song can show where.
    private(set) var glow: Set<String> = []
    var open = false { didSet { if open, !oldValue { chat.checkSignIn(); AppModel.shared?.writing = false } } }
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
    func songChanged() { log = []; words = nil; offer = nil; glow = []; outcome = nil; guarded = false; chat.reset() }

    // MARK: Requests

    func handle(_ tool: String, _ a: JSON, _ who: String) async -> Reply {
        last = (who, Date()); working = who; defer { working = nil }
        do { return Reply(try await run(tool, a, who)) } catch let e as AssistError { return Reply(e.message, failed: true) } catch { return Reply(error.localizedDescription, failed: true) }
    }
    private func need() throws { guard app.isOpen else { let r = app.recents.prefix(8).map { $0.deletingPathExtension().lastPathComponent }; throw AssistError("No song is open in Composr. " + (r.isEmpty ? "Start one with the songs tool." : "Recent songs: \(r.joined(separator: ", ")). Ask which one to open, or start a new one with the songs tool.")) } }
    var focus: Focus { var f = Focus(track: app.trackID, section: app.sectionID, use: app.useID); f.onlyHere = app.editsHere; f.picked = app.solidNotes.filter { app.picked.contains(NoteKey($0)) }; f.playing = app.playing; f.looping = app.loopSection; f.beat = app.engine.beat(); return f }
    /// Changing notes under someone's fingers would lose what they're doing, so this waits for a quiet moment.
    private func quiet() async throws {
        var tries = 0
        while app.recording != nil || app.build != nil || NSEvent.pressedMouseButtons != 0 && NSApp.isActive || app.measuring {
            tries += 1; if tries > 400 { throw AssistError("The musician is \(app.recording != nil ? "recording" : "in the middle of something") right now, so nothing was changed. Try again in a moment.") }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    /// Reasons to rewrite, or nil when it's good enough to be heard.
    private func sendBack(_ v: Critic.Verdict, _ ops: [JSON]) -> String? {
        let wrote = ops.filter { ["drums", "notes"].contains($0["op"].text ?? "") }.count; guard v.serious.count >= (wrote >= 3 ? 1 : 2), sentBack < 2 else { sentBack = 0; return nil }
        sentBack += 1; return (v.serious + v.minor).map { "- " + $0 }.joined(separator: "\n") + "\nRewrite the parts named here and send everything again."
    }
    private func levels(_ ops: [JSON]) async throws -> [ID: Double]? {
        guard Changes.needsLevels(ops) else { return nil }; let st = app.engine.store; var s = app.song
        // The mix is measured as it will be once the other changes are in.
        if let i = ops.firstIndex(where: { $0["op"].text == "balance" }), i > 0 { try Changes.apply(Array(ops[..<i]), to: &s, focus) }
        let song = s; return await Task.detached { Balancer.levels(song, store: st) }.value
    }

    private func run(_ tool: String, _ a: JSON, _ who: String) async throws -> String {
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
            var s = app.song; let said = try Changes.apply(ops, to: &s, focus, volumes: v); guard s != app.song else { return "Nothing changed: the song was already like that.\n" + said.map { "- " + $0 }.joined(separator: "\n") }
            let v2 = Critic.review(ops, from: app.song, to: s); if a["sure"].bool != true, let no = sendBack(v2, ops) { throw AssistError("Nothing was changed yet, because it would sound generic:\n" + no) }
            guardFirst(who); let old = app.song; app.review = nil; app.edit(label: why, by: who) { $0 = s }; app.picked = app.picked.intersection(app.gridNotes.map(NoteKey.init)); note(who, why, old, s)
            let rest = v2.serious + v2.minor; return "Done, as one step the musician can undo.\n" + said.map { "- " + $0 }.joined(separator: "\n") + (rest.isEmpty ? "" : "\nWorth improving now, before you answer:\n" + rest.map { "- " + $0 }.joined(separator: "\n"))
        case "suggest":
            try need(); guard let list = a["options"].list, !list.isEmpty, list.count <= 6 else { throw AssistError("Give 2 to 4 options, each with a name and a list called \"do\".") }
            var opts: [(name: String, what: [JSON])] = [], v: [ID: Double]?
            for (i, x) in list.enumerated() {
                let n = String((x["name"].text ?? "Idea \(i + 1)").prefix(28)), ops = x["do"].list ?? []; if v == nil { v = try await levels(ops) }
                var s = app.song; do { try Changes.apply(ops, to: &s, focus, volumes: v) } catch let e as AssistError { throw AssistError("Option \"\(n)\": \(e.message) Nothing was offered.") }; guard s != app.song else { throw AssistError("Option \"\(n)\" wouldn't change anything.") }
                if a["sure"].bool != true, let no = sendBack(Critic.review(ops, from: app.song, to: s), ops) { throw AssistError("Nothing was offered yet, because \"\(n)\" would sound generic:\n\(no)") }; opts.append((n, ops))
            }
            try await quiet(); if let q = offer { q.choice == nil ? (offer = nil) : keep() }
            offer = Offer(title: String((a["title"].text ?? "Ideas").prefix(60)), by: who, options: opts, choice: nil, base: app.song, levels: v); outcome = nil
            return "The musician now sees \(opts.count == 1 ? "it" : "all \(opts.count)") in Composr and can try \(opts.count == 1 ? "it" : "each one") over their music. Nothing has changed yet. Tell them it's there; look says later what they kept."
        case "listen":
            try need(); let s = app.song, f = focus, sq = a["pattern"].text, t = try a["track"].text.map { try s.find(track: $0, f) }; var scope = PlayScope.song, title = "the whole song"
            if sq?.lowercased() != "song" { let p = try s.find(section: sq, f); scope = .section(p.section, use: p.use); title = s.title(p) }; let sc = scope, ti = title
            return await Task.detached { Ear.listen(s, store: store, scope: sc, title: t.map { "\($0.name) in \(ti)" } ?? ti, only: t) }.value
        case "play":
            try need(); let w = a["action"].text ?? ""; guard ["pattern", "song", "stop"].contains(w) else { throw AssistError("\"action\" is pattern, song or stop.") }; guard app.recording == nil, app.build == nil else { throw AssistError("The musician is recording, so playback was left alone.") }
            if w == "stop" { app.stop(); return "Stopped." }; if app.showStart { app.showStart = false }
            if w == "song" { if app.loopSection { app.loopSection = false }; app.reload(jump: 0); app.play(from: 0); return "Playing the whole song." }
            if a["pattern"].text != nil { let p = try app.song.find(section: a["pattern"].text, focus); if let u = p.use { app.select(use: u) } else { app.open(pattern: p.section) } }; app.loopSection = true; app.reload(jump: 0); app.play(from: 0); return "Playing \(app.section?.name ?? "the pattern") on repeat."
        case "undo":
            try need(); try await quiet(); let n = max(1, min(20, Int(a["steps"].number ?? 1))); var back: [String] = []
            while back.count < n, let s = app.undoStack.last, s.by == who { back.append(s.label ?? "a change"); app.undo() }
            guard !back.isEmpty else { throw AssistError(app.undoStack.contains { $0.by == who } ? "The musician changed something after your last change, so undoing would take that back too. They can undo it themselves, or you can change it back." : "You haven't changed anything in this song yet.") }
            log.append(Entry(by: who, what: "Took back: \(back.joined(separator: ", "))")); return "Took back: \(back.joined(separator: ", "))."
        case "songs": return try await songs(a)
        case "versions":
            try need(); let n = a["name"].text?.trimmingCharacters(in: .whitespaces) ?? ""
            switch a["action"].text {
            case "list": return app.history.log.map { "- \($0.message) (\($0.date.formatted(date: .abbreviated, time: .shortened)))" }.joined(separator: "\n").ifEmpty("No versions yet.")
            case "save": if app.history.isClean(app.song) { return "Nothing has changed since the last version, \"\(app.history.headCommit?.message ?? "")\"." }; app.saveVersion(n.isEmpty ? nil : n); return "Saved version \"\(app.history.headCommit?.message ?? n)\"."
            case "restore": try await quiet(); guard !n.isEmpty, let c = app.history.log.first(where: { $0.message.lowercased() == n.lowercased() }) ?? app.history.log.first(where: { $0.message.lowercased().contains(n.lowercased()) }) else { throw AssistError("There's no version called \"\(n)\".") }
                if !app.history.isClean(app.song) { app.saveVersion("Before going back to \(c.message)") }; let s = try app.history.song(at: c.id), old = app.song; app.edit(label: "Go Back to \(c.message)", by: who) { $0 = s }; note(who, "Went back to \(c.message)", old, s); return "The song is back at \"\(c.message)\". What it was before is saved as a version too."
            default: throw AssistError("\"action\" is list, save or restore.")
            }
        case "lyrics": try need(); let all = (app.song.lyrics ?? "").components(separatedBy: "\n")
            if a["action"].text == "read" { guard app.song.lyrics?.isEmpty == false else { return "There are no lyrics yet." }; let r = Lyrics.rhymes(all), s = app.song; return "\(Notation.short(s.tempo)) bpm, a bar lasts \(Notation.short(s.barLength * 60 / s.tempo, 1)) seconds.\n" + all.enumerated().map { i, l in "\(i + 1). \(l)" + (Lyrics.syllables(l) > 0 ? "  (\(Lyrics.syllables(l)) syllables\(r[i].map { ", rhyme \(String(UnicodeScalar(65 + UInt8($0 % 26))))" } ?? ""))" : "") }.joined(separator: "\n") }
            guard a["action"].text == "offer", let k = a["kind"].text, ["words", "next", "replace"].contains(k), let n = a["line"].number.map({ Int($0) - 1 }), all.indices.contains(n) else { throw AssistError("To offer, give kind (words, next or replace), a line from 1 to \(all.count), and items.") }
            let items = (a["items"].list ?? []).compactMap(\.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }; guard !items.isEmpty, items.count <= (k == "words" ? 14 : 6) else { throw AssistError("Give up to 12 words, or up to 5 lines.") }; guard !items.contains(where: { $0.contains("\n") }) else { throw AssistError("One line at a time. This is for ideas, not whole verses.") }
            words = Words(kind: k, line: n, items: items.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }); app.writing = true; open = false; return "They're beside the lyrics now, for the musician to pick from. Don't repeat them in your answer."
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
        default: throw AssistError("\"action\" is list, open or new.")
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
    private func light(_ hit: [(track: ID, section: ID)]) { glow = Set(hit.map { "\($0.track)|\($0.section)" }); glowing?.cancel(); glowing = Task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { glow = [] } } }
    /// Which parts sound different, in the order they're shown.
    private func changed(_ a: Song, _ b: Song) -> [(track: ID, section: ID)] {
        func show(_ s: Song, _ t: ID, _ x: SongSection) -> String { guard let p = x.parts[t] else { return "" }; return p.lanes.map { l in "\(l.source)\(l.steps)\(l.muted)\(l.articulation)\(l.center)" + (s.rhythm(l.rhythm).map { "\($0.hits)\($0.length)" } ?? "") }.joined() + "\(s.feel(p.feel).map { "\($0.swing)\($0.push)\($0.human)\($0.tighten)" } ?? "")\(p.muted)\(p.automation)" }
        return b.sections.flatMap { x in b.parts.compactMap { t in show(b, t.id, x) != (a.section(x.id).map { show(a, t.id, $0) } ?? "") ? (t.id, x.id) : nil } }
    }
    func show(_ e: Entry) { app.screen = .song; if let p = e.place, app.sectionID != p.section { app.open(pattern: p.section) }; if let t = e.track, app.song.track(t) != nil { app.trackID = t } }

    // MARK: Trying ideas

    /// Puts an idea into the song, or takes it out again with nil. All of it is one undo step.
    func tryOut(_ i: Int?) {
        guard var q = offer, i != q.choice, app.recording == nil, app.build == nil else { return }; var s = q.base
        if let i { do { try Changes.apply(q.options[i].what, to: &s, focus, volumes: q.levels) } catch { app.notice = "That idea no longer fits the song."; return }; if q.choice == nil { guardFirst(q.by) } }
        q.choice = i; let old = q.base; app.edit("offer", label: q.title, by: q.by) { $0 = s }; offer = q; if i == nil { glow = []; return }
        let hit = changed(old, s); light(hit); app.screen = .song
        // Show it and play it: an idea nobody hears isn't worth much.
        if let h = hit.first, !hit.contains(where: { $0.section == app.sectionID }) { app.open(pattern: h.section) }; if let h = hit.first(where: { $0.section == app.sectionID }), !hit.contains(where: { $0.section == app.sectionID && $0.track == app.trackID }) { app.trackID = h.track }
        if !app.playing { app.play(from: app.loopSection ? 0 : nil) }
    }
    func keep() { guard let q = offer, let i = q.choice else { return }; let n = q.options[i].name; offer = nil; outcome = "Last ideas (\(q.title)): the musician kept \"\(n)\"."; log.append(Entry(by: q.by, what: "\(q.title): \(n)", place: app.sectionID.map { Place($0) }, track: app.trackID)); app.endStep() }
    func dismiss() { guard let q = offer, app.recording == nil, app.build == nil else { return }; if q.choice != nil { tryOut(nil); app.dropStep(q.title, by: q.by) }; offer = nil; outcome = "Last ideas (\(q.title)): the musician didn't keep any." }
    /// The song was changed some other way. An idea in use counts as kept; otherwise the ideas now start from the new song.
    func edited(undone: Bool = false) { guard var q = offer else { return }; if undone, q.choice != nil { offer = nil; outcome = "Last ideas (\(q.title)): the musician tried them and undid them." } else if q.choice != nil { let i = q.choice!; offer = nil; outcome = "Last ideas (\(q.title)): the musician kept \"\(q.options[i].name)\" and went on from there." } else { q.base = app.song; offer = q } }
}
extension String { func ifEmpty(_ o: String) -> String { isEmpty ? o : self } }

/// Asking Claude from inside Composr. It uses the Claude Code already on this Mac, with nothing but Composr's own tools.
@MainActor @Observable final class Chat {
    struct Line: Identifiable { let id = UUID(); var mine: Bool, text: String, at = Date() }
    private(set) var lines: [Line] = []
    private(set) var busy = false
    private(set) var doing = ""
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var session: String?
    static var claude: URL? { ([FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", FileManager.default.homeDirectoryForCurrentUser.path + "/.claude/local"].map { $0 + "/claude" }).first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) } }
    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/composr-mcp") }
    /// Whether the Claude on this Mac is signed in. Nil until it's known.
    private(set) var signedIn: Bool?
    private static var clean: [String: String] { ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC") } }
    func checkSignIn() {
        guard let exe = Chat.claude else { return }; let env = Chat.clean
        Task { signedIn = await Task.detached { let p = Process(), o = Pipe(); p.executableURL = exe; p.arguments = ["auth", "status"]; p.environment = env; p.standardOutput = o; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice; do { try p.run() } catch { return false }; let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return JSON.parse(d)?["loggedIn"].bool ?? (p.terminationStatus == 0) }.value }
    }
    /// Signing in is between you and Claude, so it happens in a Terminal window of its own.
    func signIn() {
        guard let exe = Chat.claude else { return }; let f = FileManager.default.temporaryDirectory.appendingPathComponent("Sign In to Claude.command")
        do { try "#!/bin/zsh\nclear; '\(exe.path)' auth login && echo && echo 'Done. You can close this window and go back to Composr.'\n".write(to: f, atomically: true, encoding: .utf8); try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.path); NSWorkspace.shared.open(f) } catch { lines.append(Line(mine: false, text: "Couldn't open Terminal. Run claude auth login there yourself.")) }
        Task { for _ in 0..<100 where signedIn != true { try? await Task.sleep(for: .seconds(3)); checkSignIn() } }
    }
    func reset() { cancel(); lines = []; session = nil }
    func cancel() { process?.terminate(); process = nil; busy = false; doing = "" }

    /// `shown` is what appears in the conversation when a button asked instead of the keyboard.
    func ask(_ q: String, shown: String? = nil) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines); guard !q.isEmpty, !busy, let exe = Chat.claude else { return }
        lines.append(Line(mine: true, text: shown ?? q)); busy = true; doing = "Thinking…"
        var env = Chat.clean; env["PATH"] = exe.deletingLastPathComponent().path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        var server: [String: JSON] = ["command": .string(Chat.helper.path)]; if let s = env["COMPOSR_SOCKET"] { server["env"] = ["COMPOSR_SOCKET": .string(s)] }
        let p = Process(), out = Pipe(), err = Pipe(); p.executableURL = exe; p.environment = env; p.currentDirectoryURL = FileManager.default.temporaryDirectory; p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = err
        p.arguments = ["-p", q, "--output-format", "stream-json", "--verbose", "--strict-mcp-config", "--mcp-config", String(decoding: JSON.object(["mcpServers": ["composr": .object(server)]]).data, as: UTF8.self), "--tools", "", "--allowedTools", "mcp__composr",
                       "--append-system-prompt", "You are talking to a musician inside Composr, in a narrow panel beside their song. Put your effort into the music and keep the talking to one or two short plain sentences: what they'll hear and what stands out. No markdown, lists, code, op names, chord spellings, apologies or explanations of your process. Always look at the song first."] + (session.map { ["--resume", $0] } ?? [])
        let box = LineBox { l in Task { @MainActor in AppModel.shared?.assistant.chat.got(l, p) } }
        out.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil } else { box.add(d) } }
        p.terminationHandler = { p in let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile().suffix(300), as: UTF8.self); Task { @MainActor in try? await Task.sleep(for: .milliseconds(200)); AppModel.shared?.assistant.chat.ended(p, e) } }
        do { try p.run(); process = p } catch { busy = false; lines.append(Line(mine: false, text: "Couldn't start Claude: \(error.localizedDescription)")) }
    }
    private func got(_ l: Data, _ p: Process) {
        guard p === process, let j = JSON.parse(l) else { return }; if let s = j["session_id"].text { session = s }
        if j["type"].text == "assistant" { for c in j["message"]["content"].list ?? [] where c["type"].text == "tool_use" { let n = c["name"].text?.replacingOccurrences(of: "mcp__composr__", with: "") ?? ""; doing = ["look": "Looking at your song…", "find": "Looking through sounds…", "listen": "Listening…", "change": "Making changes…", "suggest": "Preparing ideas…"][n] ?? "Working…" } }
        if j["type"].text == "result" { let t = j["result"].text ?? ""; lines.append(Line(mine: false, text: t.isEmpty ? "Something went wrong. Try asking again." : t)) }
    }
    private func ended(_ p: Process, _ e: String) { guard p === process else { return }; process = nil; busy = false; doing = ""; if lines.last?.mine == true { lines.append(Line(mine: false, text: "Claude couldn't answer. " + (e.isEmpty ? "Open Claude Code once and check that you're signed in." : e.trimmingCharacters(in: .whitespacesAndNewlines)))) } }
}
/// Cuts a stream into lines. Fed from one background queue.
final class LineBox: @unchecked Sendable {
    private var rest = Data(); private let f: @Sendable (Data) -> Void; init(_ f: @escaping @Sendable (Data) -> Void) { self.f = f }
    func add(_ d: Data) { rest.append(d); while let i = rest.firstIndex(of: 10) { f(Data(rest[rest.startIndex..<i])); rest = Data(rest[rest.index(after: i)...]) } }
}
