import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import ComposrReference
import Observation
import SwiftUI

/// AI assistants working in the open song. They never touch the screen: requests arrive over a private socket, become ordinary undoable edits, and wait while hands are busy.
@MainActor @Observable final class Assistant {
    struct Entry: Identifiable {
        let id = UUID()
        var by: String, what: String, at = Date(), place: Place? = nil, track: ID? = nil, here = false
        /// Whether the change was undone, and whether this only says that something was.
        var undone = false, back = false
        /// Taken back by the assistant itself. It was told the musician had undone it.
        var own = false
        /// What it put into the song that wasn't there before. Each has a switch beside it.
        var added: [Added] = []
    }
    /// Ideas on offer. The song keeps playing while you flip between them.
    struct Offer: Identifiable {
        let id = UUID()
        var title: String, by: String, options: [(name: String, what: [JSON])], choice: Int?, base: Song, levels: [ID: Double]?
    }
    var on = UserDefaults.standard.object(forKey: "assistant") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(on, forKey: "assistant")
            on ? start() : stop()
        }
    }
    /// Another copy of Composr is already the one assistants talk to.
    private(set) var busyElsewhere = false
    private(set) var log: [Entry] = []
    private(set) var offer: Offer?
    /// `about` is the line as it was, to find it again when lines above it come or go.
    struct Words: Identifiable {
        let id = UUID()
        var kind: String, line: Int, items: [String], about = ""
    }
    /// Words or lines on offer beside the lyrics.
    var words: [Words] = []
    /// Who asked for something, and when.
    private(set) var last: (name: String, at: Date)?
    private(set) var working: String?
    /// Parts that just changed, as "track|section", so the song can show where.
    private(set) var glow: Set<String> = []
    var open: Bool {
        get { AppModel.shared?.claudeOpen ?? false }
        set { if let a = AppModel.shared, a.claudeOpen != newValue, a.usesClaude || !newValue { a.claudeOpen = newValue } }
    }
    let chat = Chat()
    @ObservationIgnored private var server: Wire.Server?
    @ObservationIgnored private var outcome: String?
    @ObservationIgnored private var guarded = false
    /// How often in a row a beat was sent back. After twice it goes through, so nobody argues forever.
    @ObservationIgnored private var sentBack = 0
    @ObservationIgnored private var glowing: Task<Void, Never>?
    /// A request that was sent back, so only what was wrong with it has to be written again. `at` is where the correction goes.
    @ObservationIgnored private var waiting: (ops: [JSON], at: Int, more: [Int])?
    /// What was looked at for the beat in this song. Kept with the conversation: a song that was closed for a minute once had its finished beat turned down, because nobody remembered that it had been heard.
    struct Studied: Codable, Equatable {
        /// When a real song and the notes on a style were last looked at, since the last beat that was started.
        var heard: Date?, read: Date?
        /// The song a beat is modelled on.
        var target: Target?
        /// Counted half or twice as fast as it was heard, by the song's name.
        var counts: [String: Double]?
        /// Songs the musician listened to themselves in the window for reference songs, the latest first.
        var own: [String]?
    }
    @ObservationIgnored var studied = Studied()
    private var heardAt: Date? {
        get { studied.heard }
        set { studied.heard = newValue }
    }
    private var readAt: Date? {
        get { studied.read }
        set { studied.read = newValue }
    }
    private(set) var target: Target? {
        get { studied.target }
        set { studied.target = newValue }
    }
    /// The song as it was when the musician last asked for something. What's been written since is Claude's own draft.
    @ObservationIgnored var asked: Song?
    /// The song as an assistant left it. Whatever is different by the next message was done by hand.
    @ObservationIgnored private var left: Song?
    /// What an assistant added to this song, also what's gone again. Kept with the conversation, and only for this song.
    @ObservationIgnored var added: [Added] = []
    /// The musician's words that Claude gave as the reason for something new, since their last message.
    @ObservationIgnored private var given: [String] = []
    /// A beat was begun since the musician's last message, so it's still about the core.
    @ObservationIgnored private var begun = false
    var app: AppModel { AppModel.shared! }

    @ObservationIgnored private var watching = false
    func start() {
        // Another copy may have been in the way and is gone by now.
        if !watching {
            watching = true
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppModel.shared?.assistant.start() }
            }
        }
        guard on, server == nil else { return }
        // Test copies only listen when their test gives them a socket of their own.
        let env = ProcessInfo.processInfo.environment
        if env["COMPOSR_HOME"] != nil, env["COMPOSR_SOCKET"] == nil { return }
        let s = Wire.Server { t, a, c in
            await MainActor.run { AppModel.shared?.assistant }?.handle(t, a, c)
                ?? Reply("Composr is still starting. Try again.", failed: true)
        }
        if s.start() {
            server = s
            busyElsewhere = false
        } else {
            busyElsewhere = true
        }
    }
    func stop() {
        server?.stop()
        server = nil
    }
    /// Another song is open now, so everything here belongs to the past.
    /// Claude itself is opening a song. One you open while it works isn't meant by that.
    @ObservationIgnored private var leading = false
    private func still(_ here: Int) throws {
        guard app.sitting == here else {
            throw AssistError(
                "The musician opened another song meanwhile, so nothing was changed. Look first, and ask if it's meant for this one.")
        }
    }
    func songChanged() {
        log = []
        words = []
        offer = nil
        glow = []
        outcome = nil
        guarded = false
        waiting = nil
        // One Claude opened itself, on the way to what was asked for.
        asked = chat.busy && leading ? app.song : nil
        begun = chat.busy && leading && app.isBlank
        left = nil
        added = []
        sentBack = 0
        if working == nil { studied = Studied() }
        if chat.busy, leading { chat.carry(to: app.store?.url) } else { chat.open(app.store?.url) }
    }

    // MARK: Requests

    func handle(_ tool: String, _ a: JSON, _ who: String) async -> Reply {
        // The programs Claude comes in call themselves many things. For you it's Claude.
        let who =
            who.localizedCaseInsensitiveContains("claude") || who.localizedCaseInsensitiveContains("local agent mode") ? "Claude" : who
        last = (who, Date())
        working = who
        defer {
            working = nil
            if ["listen", "export", "reference", "samples"].contains(tool) { Memory.giveBack() }
        }
        // A field nobody knows was once ignored without a word, and an assistant took the open pattern for the whole song.
        let takes = (Tools.all.first { $0.name == tool }?.input["properties"].object?.keys).map(Set.init)
        let odd = takes.map { t in (a.object?.keys.filter { !t.contains($0) } ?? []).sorted() } ?? []
        let aside =
            odd.isEmpty
            ? ""
            : "\n(\(odd.map { "\"\($0)\"" }.joined(separator: ", ")) was ignored: \(tool) takes \((takes ?? []).sorted().joined(separator: ", ")).)"
        do { return Reply(try await run(tool, a, who) + aside) } catch let e as AssistError {
            return Reply(e.message, failed: true)
        } catch let e as Refused {
            YouTube.shared.refused(e)
            return Reply(
                (e.errorDescription ?? "")
                    + (e.wantsLogin
                        ? " The musician sees a Sign In button beside this chat now. Tell them in one sentence that YouTube wants them to sign in for this song, and stop there: you're asked again as soon as they have. Don't build from guesses meanwhile."
                        : ""),
                failed: true)
        } catch { return Reply(error.localizedDescription, failed: true) }
    }
    private func need() throws {
        guard app.isOpen else {
            let r = app.recents.prefix(8).map { $0.deletingPathExtension().lastPathComponent }
            throw AssistError(
                "No song is open in Composr. "
                    + (r.isEmpty
                        ? "Start one with the songs tool."
                        : "Recent songs: \(r.joined(separator: ", ")). Ask which one to open, or start a new one with the songs tool."))
        }
    }
    var focus: Focus {
        var f = Focus(track: app.trackID, section: app.sectionID, use: app.useID)
        f.onlyHere = app.editsHere
        f.picked = app.solidNotes.filter { app.picked.contains(NoteKey($0)) }
        f.playing = app.playing
        f.beat = max(0, app.engine.beat())
        f.range = app.span.map { $0.a...$0.b }
        f.rangeTracks = app.span?.tracks ?? []
        f.regions = app.regionsPicked
        return f
    }
    /// Changing notes under someone's fingers would lose what they're doing, so this waits for a quiet moment.
    func quiet() async throws {
        var tries = 0
        while app.recording != nil || NSEvent.pressedMouseButtons != 0 && NSApp.isActive || app.measuring {
            tries += 1
            if tries > 400 {
                throw AssistError(
                    "The musician is \(app.recording != nil ? "recording" : "in the middle of something") right now, so nothing was changed. Try again in a moment."
                )
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    /// Reasons to rewrite, or nil when it's good enough to be heard. Small things are only mentioned afterwards: a remark about two busy parts once cost a beat its guitar.
    private func sendBack(_ v: Critic.Verdict, _ ops: [JSON]) -> String? {
        if copying { return nil }
        guard !v.serious.isEmpty, sentBack < 2 else {
            sentBack = 0
            return nil
        }
        sentBack += 1
        return v.serious.map { "- " + $0 }.joined(separator: "\n")
    }
    private static let again =
        "\nThe rest of your request is waiting as you wrote it. Send only the ops that differ, with fix true; they're added at its end. Change just what's named here, and don't take a part away to get past it."
    /// The request, joined with the one that's waiting to be corrected.
    private func whole(_ a: JSON) throws -> [JSON] {
        let new = a["do"].list ?? []
        guard a["fix"].bool == true else { return new }
        guard let w = waiting else {
            guard !new.isEmpty else { throw AssistError("Nothing is waiting to be corrected. Send the whole request, without fix.") }
            // After a short request nothing waits, and what comes corrected is all of it.
            return new
        }
        let all = [w.at] + w.more
        if new.count == all.count {
            var o = w.ops
            for (i, x) in zip(all, new) { if o.indices.contains(i) { o[i] = x } else { o.append(x) } }
            return o
        }
        let gone = Set(all)
        return w.ops.enumerated().filter { $0.offset < w.at }.map(\.element) + new
            + w.ops.enumerated().filter { $0.offset > w.at && !gone.contains($0.offset) }.map(\.element)
    }
    /// The musician listened to a song in its own window. An assistant only knows if it's told, and it reads the song before that counts as having heard it.
    func listened(_ h: Heard) {
        studied.own = Array(([h.name] + (studied.own ?? []).filter { $0 != h.name }).prefix(5))
        guard on, app.recording == nil else { return }
        let roots = app.sampleRoots
        // What comes closest is measured now, so the first question about the song is answered at once.
        Task {
            _ = await Closest.shared.text(h, roots, priority: .utility)
            Memory.giveBack()
        }
    }
    private var own: String? {
        guard let l = studied.own, !l.isEmpty else { return nil }
        return
            "The musician listened to \(l.joined(separator: "; ")) in the Reference Song window. Read a song from there with reference and stored true; nothing is fetched."
    }
    /// Whether it's Claude in this app's own chat that asks. It remembers what it read there until the chat is summed up.
    private func inside(_ who: String) -> Bool { chat.busy && who == "Claude" }
    @ObservationIgnored private var toldInChat: Set<String> = []
    private func firstTime(_ what: String) -> Bool { toldInChat.insert("\(chat.session ?? "") \(chat.summed) \(what)").inserted }
    /// The first three times a beat is listened to since something in it changed.
    private func stillNew(beat s: Song) -> Bool {
        var h = Hasher()
        for t in s.tracks where !s.isVoice(t) {
            h.combine(t)
            for u in s.arrangement { if let p = s.section(u.section)?.parts[t.id], !p.isEmpty { h.combine(p) } }
        }
        h.combine(s.tempo)
        let k = "beat \(h.finalize()) \(target?.name ?? "")"
        return firstTime(k + " 1") || firstTime(k + " 2") || firstTime(k + " 3")
    }
    /// A whole beat in an empty song that isn't built on anything real.
    private func unprepared(_ ops: [JSON]) -> String? {
        guard app.isBlank, ops.contains(where: { $0["op"].text == "notes" }), ops.contains(where: { $0["op"].text == "drums" }) else {
            return nil
        }
        var need: [String] = []
        if heardAt == nil {
            need.append(
                (own.map { $0 + " If that's the one this beat is about, that's all it takes. Otherwise hear" } ?? "Hear")
                    + " one or two real songs with the reference tool: the ones they named, or the ones that show this style best. If you'd rather not fetch one yourself, open show, view reference song, so the musician can listen to it there, and read it with stored true afterwards."
            )
        }
        if readAt == nil { need.append("Read find, kind craft, for the style.") }
        return need.isEmpty
            ? nil
            : need.joined(separator: " ") + " Beats written from memory all come out the same."
    }
    /// Melodic parts and drums the musician already had that would be gone afterwards.
    private func replaced(_ ops: [JSON], _ new: Song, _ who: String) -> [String] {
        // The song as it was at the last message only counts for the Claude who got that message. Others were told about tracks that were long gone.
        let old = (chat.busy && inside(who) ? asked : nil) ?? app.song
        let hit = ops.filter { ["notes", "clear", "delete_track", "drums"].contains($0["op"].text ?? "") && $0["mode"].text != "add" }
        guard !hit.isEmpty else { return [] }
        func notes(_ s: Song, _ t: Track, _ x: SongSection) -> Set<Int> {
            guard let p = x.parts[t.id] else { return [] }
            if t.kind == .drums {
                return Set(
                    p.lanes.enumerated().flatMap { i, l in
                        (s.rhythm(l.rhythm)?.hits ?? []).map { i * 100_000 + Int(($0.time * 12).rounded()) }
                    })
            }
            return Set(
                NoteEdit.solid(p, in: SectionContext(song: s, section: x), rhythms: s.rhythms, feels: s.feels).map {
                    $0.pitch * 100_000 + Int(($0.time * 12).rounded())
                })
        }
        // What lies nowhere in the song can't be missed. Tidying up tracks that look empty was once held up by notes nobody could see.
        let heard = Set(old.placed.map(\.use.section))
        return old.parts.filter { t in
            (t.kind == .instrument || t.kind == .drums)
                && old.sections.contains { x in
                    guard heard.contains(x.id) else { return false }
                    let a = notes(old, t, x)
                    guard a.count > 5 else { return false }
                    guard new.track(t.id) != nil, let y = new.section(x.id) else { return true }
                    return Double(a.intersection(notes(new, t, y)).count) < Double(a.count) * 0.4
                }
        }.map(\.name)
    }
    /// Works out the settings of every Match EQ that's asked for, since that means listening to two voices.
    private func toned(_ ops: [JSON]) async throws -> [JSON] {
        func hears(_ o: JSON) -> Bool { o["op"].text == "recording" && (o["tempo"].text?.lowercased() == "find" || !o["line_up"].isNull) }
        guard ops.contains(where: { ["match_tone", "match_takes", "master", "producer_mix"].contains($0["op"].text) || hears($0) }) else { return ops }
        try need()
        var out = ops
        let st = app.engine.store
        for i in ops.indices where hears(ops[i]) {
            // It's looked for where the changes before this one put it.
            var s = app.song
            if i > 0 { try Changes.apply(Array(out[..<i].filter { $0["op"].text != "balance" }), to: &s, focus, store: st) }
            let t = try s.find(track: ops[i]["track"].text, focus)
            let r = try Changes.stretch(part: ops[i]["part"].text, bars: ops[i]["bar"].text, s)
            var all = s.regions(on: t.id).filter { p in r.map { p.start < $0.to - 0.01 && p.end > $0.from + 0.01 } ?? true }
            // Two in one bar: the one that plays where the bar begins, as everywhere else.
            if all.count > 1, let r, let one = all.first(where: { $0.start <= r.from + 0.01 }) ?? all.first { all = [one] }
            guard all.count == 1, let c = s.clip(in: all[0].use.id) else {
                throw AssistError(
                    "Say which recording of \(t.name), with bar: \(all.map { "\(Int(s.bar($0.start) + 0.001))" }.joined(separator: ", "))."
                )
            }
            let line = ops[i]["line_up"].text?.lowercased()
            guard ops[i]["line_up"].isNull || line == "bar" || line == "beat" else { throw AssistError("\"line_up\" is bar or beat.") }
            chat.step("Listening for the beat…")
            let song = s
            guard
                let f = try await Task.detached(operation: { try TempoFinder.find(c, in: song, store: st) }).value?.near(
                    s.bpm(at: all[0].start))
            else {
                throw AssistError(
                    "No steady beat was heard in \(c.name). If it's out of a song, hear that song with reference and give its tempo as a number; otherwise work it out from its notes."
                )
            }
            var o = ops[i].object ?? [:]
            if ops[i]["tempo"].text?.lowercased() == "find" { o["tempo"] = .number(f.tempo) }
            if let line {
                let p = f.place((c.heard.first?.take ?? c.takes[0]).offset, bars: line == "bar")
                o["line_up"] = .object(["at": .number(p.at), "every": .number(p.every)])
            }
            out[i] = .object(o)
        }
        for i in ops.indices where ops[i]["op"].text == "match_takes" && ops[i]["off"].bool != true {
            var s = app.song
            if i > 0 { try Changes.apply(Array(ops[..<i]), to: &s, focus, store: st) }
            let t = try s.find(track: ops[i]["track"].text, focus)
            let clips = s.clips(of: t.id)
            var like: ID?
            if let q = ops[i]["like"].text {
                guard let k = clips.flatMap(\.takes).first(where: { $0.name.lowercased() == q.lowercased() }) else {
                    throw AssistError("There's no take called \"\(q)\" on \(t.name).")
                }
                like = k.id
            }
            chat.step("Comparing the takes…")
            let r = await Task.detached { [like] in TakeMatch.run(clips, store: st, like: like) }.value
            var o = ops[i].object ?? [:]
            o["settings"] = .object(
                (r ?? [:]).mapValues { v in
                    .object(["gain": .number(v.gain)].merging(v.tone.map { ["tone": .array($0.map { .number($0) })] } ?? [:]) { a, _ in a })
                })
            out[i] = .object(o)
        }
        for i in ops.indices where ops[i]["op"].text == "producer_mix" {
            guard let p = ops[i]["style"].text.flatMap(VocalPreset.find) else { continue }
            var s = app.song
            if i > 0 { try Changes.apply(Array(out[..<i].filter { $0["op"].text != "balance" }), to: &s, focus, store: st) }
            chat.step("Mixing your vocals…")
            let song = s
            guard let r = await Task.detached(operation: { ProducerMix.run(song, style: p, store: st) }).value else { continue }
            var o = ops[i].object ?? [:]
            o["settings"] = .string(ProducerMix.keep(r))
            out[i] = .object(o)
        }
        for i in ops.indices where ops[i]["op"].text == "master" {
            var s = app.song
            // Measured as the mix will be once the other changes are in.
            if i > 0 { try Changes.apply(Array(out[..<i].filter { $0["op"].text != "balance" }), to: &s, focus, store: st) }
            let want = ops[i]["loudness"].number ?? -14
            guard (-24 ... -6).contains(want) else { throw AssistError("\"loudness\" goes from -24 to -6 LUFS.") }
            let amount = (ops[i]["amount"].number ?? 50) / 100
            chat.step("Listening to the whole song…")
            let song = s
            let part = min(1, max(0, amount))
            let made = await Task.detached { () -> Mastering.Result? in Mastering.run(song, store: st, loudness: want, amount: part) }.value
            guard let r = made
            else { continue }
            var o = ops[i].object ?? [:]
            o["settings"] = .object([
                "effects": .array(
                    r.effects.map { .object(["type": .string($0.type), "params": .object($0.params.mapValues { .number($0) })]) }),
                "volume": .number(r.volume), "said": .string(AppModel.mastered(r)),
            ])
            out[i] = .object(o)
        }
        for i in ops.indices where ops[i]["op"].text == "match_tone" {
            let t = try app.song.find(track: ops[i]["track"].text, focus, any: true)
            guard let to = ops[i]["to"].text, !to.isEmpty else {
                throw AssistError("\"to\" is \"balanced\", another voice in the song, or a real song by name and artist.")
            }
            let r = try await app.tone(of: t.id, like: to) { [weak self] in self?.chat.step($0 + "…") }
            var o = ops[i].object ?? [:]
            o["settings"] = .object(r.settings.mapValues { .number($0) })
            o["name"] = .string(r.name)
            out[i] = .object(o)
        }
        return out
    }
    /// Listens for the single notes of a voice beforehand, so nothing on screen waits for it.
    private func findNotes(_ ops: [JSON], _ f: Focus) async {
        guard Changes.needsSinging(ops) else { return }
        let clips = Changes.sungClips(ops, app.song, f)
        let st = app.engine.store
        await Task.detached { for c in clips { for i in c.voices.indices { _ = st.sung(c, voice: i) } } }.value
    }
    private func levels(_ ops: [JSON]) async throws -> [ID: Double]? {
        guard Changes.needsLevels(ops) else { return nil }
        let st = app.engine.store
        var s = app.song
        // The mix is measured as it will be once the other changes are in.
        if let i = ops.firstIndex(where: { $0["op"].text == "balance" }), i > 0 {
            try Changes.apply(Array(ops[..<i]), to: &s, focus, store: st)
        }
        let song = s
        let like = target
        return await Task.detached { Balancer.levels(song, store: st, like: like) }.value
    }

    private func run(_ tool: String, _ given: JSON, _ who: String) async throws -> String {
        // Lists sometimes arrive as text that holds a list.
        var a = given
        if let t = a["do"].text, let l = JSON.parse(Data(t.utf8)), l.list != nil, var o = a.object {
            o["do"] = l
            a = .object(o)
        }
        let store = app.engine.store
        switch tool {
        case "look":
            try need()
            let s = app.song
            let f = focus
            let tq = a["track"].text
            let sq = a["pattern"].text
            if tq == nil, sq == nil, a["part"].text == nil, a["bars"].text == nil {
                var o = Describe.overview(s, f)
                if let t = f.track.flatMap({ s.track($0) }), let p = f.use.flatMap({ s.region($0) }) {
                    o += "\n\nOpen region: " + Describe.regions(s, track: t, from: p.start, to: p.end)
                }
                if let q = offer {
                    o +=
                        "\n\nIdeas waiting for the musician: \(q.title). "
                        + (q.choice.map { "Trying \"\(q.options[$0].name)\" now." } ?? "None tried yet.")
                } else if let x = outcome {
                    o += "\n\n" + x
                }
                let now = References.underway
                if !now.isEmpty {
                    o +=
                        "\n\nBeing listened to right now: \(now.joined(separator: "; ")). Read it with reference and stored true in about a minute."
                }
                if let own { o += "\n\n" + own }
                return o + byHand
            }
            let r = try Changes.stretch(part: a["part"].text ?? sq, bars: a["bars"].text, s)
            let one = tq.flatMap { $0.lowercased() == "all" ? nil : $0 }
            let on = try one.map { [try s.find(track: $0, f, any: true)] } ?? s.parts
            let from = r?.from ?? 0
            let to = r?.to ?? max(s.totalBeats, s.barLength)
            let c = s.chords(from: from, to: to)
            let head =
                c.isEmpty
                ? ""
                : "Chords from bar \(Int(s.bar(from) + 0.001)): \(Describe.brief(Progression.format(c, s.barLines, from: from, length: to - from, flats: s.key.prefersFlats)))\n\n"
            return head
                + on.map { t in
                    t.kind == .bus || t.kind == .master ? Describe.sound(t, s) : Describe.regions(s, track: t, from: from, to: to)
                }.joined(separator: "\n\n")
        case "find":
            if ["craft", "how"].contains(a["kind"].text) {
                readAt = Date()
                if chat.busy { chat.save() }
            }
            // Claude in the app has this in its instructions, and still asked for it in nearly every chat.
            if a["kind"].text == "how", inside(who) {
                return "You have this already: it's in your instructions, from HOW A BEAT GETS MADE HERE on."
            }
            if a["kind"].text == "craft", a["query"].text != nil {
                return Craft.find(a["query"].text, whole: !inside(who) || firstTime("craft"))
            }
            let s = app.isOpen ? app.song : nil
            return try Catalog.find(
                a["kind"].text ?? "", a["query"].text,
                track: a["kind"].text == "controls" ? try s?.find(track: a["track"].text, focus, any: true) : nil, s)
        case "change":
            try need()
            let here = app.sitting
            let ops = try await toned(try whole(a))
            let sure = a["sure"].bool == true
            let blank = app.isBlank
            let why = String((a["why"].text ?? "Changed the song").prefix(90))
            if !sure, let no = unprepared(ops) {
                // Kept, so a whole song doesn't have to be written down a second time once the listening is done.
                waiting = (ops, ops.count, [])
                throw AssistError(
                    "Nothing was changed yet: this beat isn't built on anything real. \(no) Your request is waiting meanwhile. After that, send fix true with the ops you'd write differently now, or an empty do if it came from that song already."
                )
            }
            var s = app.song
            var said: [String] = []
            do {
                let v = try await levels(ops)
                await findNotes(ops, focus)
                try await quiet()
                try need()
                try still(here)
                s = app.song
                said = try Changes.apply(ops, to: &s, focus, volumes: v, store: store)
            } catch let e as AssistError {
                guard let i = e.at, ops.count > 2 else { throw e }
                waiting = (ops, i, e.more)
                let k = e.more.count + 1
                throw AssistError(
                    e.message
                        + (ops.count == k
                            ? " Send \(k == 1 ? "it" : "them") again, corrected, with fix true."
                            : " The other \(ops.count - k) are waiting. Send only \(k == 1 ? "this one" : "these \(k), in this order,") again, corrected, with fix true.")
                )
            }
            guard s != app.song else {
                return "Nothing changed: the song was already like that.\n" + said.map { "- " + $0 }.joined(separator: "\n")
            }
            let lost = blank ? [] : replaced(ops, s, who)
            if !sure, lost.count > 1 {
                waiting = (ops, ops.count, [])
                throw AssistError(
                    "Nothing was changed yet. This would replace several parts at once: \(lost.joined(separator: ", ")). If they turned the beat down or asked for that, send fix true, sure true and an empty do. If they like it, change only the part they meant."
                )
            }
            let v2 = Critic.review(ops, from: app.song, to: s)
            if !sure, let no = sendBack(v2, ops) {
                waiting = (ops, ops.count, [])
                throw AssistError("Nothing was changed yet, because of this:\n" + no + Assistant.again)
            }
            if let no = extra(a, who, s, blank) {
                waiting = (ops, ops.count, [])
                throw AssistError("Nothing was changed yet. " + no)
            }
            waiting = nil
            guardFirst(who)
            if !lost.isEmpty, !app.history.isClean(app.song) { app.saveVersion("Before: \(why)") }
            let old = app.song
            app.review = nil
            app.edit(label: why, by: who) { $0 = s }
            app.picked = app.picked.intersection(app.gridNotes.map(NoteKey.init))
            note(who, why, old, s)
            if blank, !app.isBlank {
                heardAt = nil
                readAt = nil
            }
            let rest = v2.serious + v2.minor
            return "Done, as one step the musician can undo.\n" + said.map { "- " + $0 }.joined(separator: "\n")
                + (rest.isEmpty
                    ? ""
                    : (copying
                        ? "\nThis would be odd in a new song. Where the original does the same it's right, so leave it:\n"
                        : "\nYou may want to look at this, if you agree. Nothing here is a reason to take a part away:\n")
                        + rest.map { "- " + $0 }.joined(separator: "\n"))
                + (lost.isEmpty
                    ? ""
                    : "\nHow it was before is kept under Versions as \"Before: \(why)\". If they miss something from it, bring exactly that back with versions, bring.")
        case "suggest":
            try need()
            if let w = a["pick"].text {
                guard let q = offer else { throw AssistError("There are no ideas on offer.") }
                try await quiet()
                if ["none", "no", "close"].contains(w.lowercased()) {
                    dismiss()
                    return "The ideas are closed, and the song is as it was before them."
                }
                guard
                    let i = q.options.firstIndex(where: { $0.name.lowercased() == w.lowercased() })
                        ?? q.options.firstIndex(where: { $0.name.lowercased().contains(w.lowercased()) })
                else { throw AssistError("On offer are: \(q.options.map(\.name).joined(separator: ", ")).") }
                tryOut(i, hear: false)
                guard offer?.choice == i else { throw AssistError("That idea no longer fits the song. Make the change yourself.") }
                keep()
                return "Kept \"\(q.options[i].name)\". It's in the song now."
            }
            guard let list = a["options"].list, !list.isEmpty, list.count <= 6 else {
                throw AssistError("Give 2 to 4 options, each with a name and a list called \"do\".")
            }
            let here = app.sitting
            var opts: [(name: String, what: [JSON])] = []
            var v: [ID: Double]?
            for (i, x) in list.enumerated() {
                let n = String((x["name"].text ?? "Idea \(i + 1)").prefix(28))
                let ops = try await toned(x["do"].list ?? [])
                if v == nil { v = try await levels(ops) }
                var s = app.song
                do { try Changes.apply(ops, to: &s, focus, volumes: v, store: store) } catch let e as AssistError {
                    throw AssistError("Option \"\(n)\": \(e.message) Nothing was offered.")
                }
                guard s != app.song else { throw AssistError("Option \"\(n)\" wouldn't change anything.") }
                if a["sure"].bool != true, let no = sendBack(Critic.review(ops, from: app.song, to: s), ops) {
                    throw AssistError("Nothing was offered yet, because of this in \"\(n)\":\n\(no)\nChange that and offer them again.")
                }
                opts.append((n, ops))
            }
            try await quiet()
            try still(here)
            if let q = offer { q.choice == nil ? (offer = nil) : keep() }
            offer = Offer(
                title: String((a["title"].text ?? "Ideas").prefix(60)), by: who, options: opts, choice: nil, base: app.song, levels: v)
            outcome = nil
            return
                "The musician now sees \(opts.count == 1 ? "it" : "all \(opts.count)") in Composr and can try \(opts.count == 1 ? "it" : "each one") over their music. Nothing has changed yet. Tell them it's there; look says later what they kept."
        case "listen":
            try need()
            var s = app.song
            if let n = a["microphone"].number { return try await hearMic(max(3, min(20, n))) }
            if a["check"].bool == true {
                let song = s
                return await Task.detached { ReleaseCheck.text(ReleaseCheck.run(song, store: store)) }.value
            }
            let f = focus
            let sq = a["pattern"].text
            let t = try a["track"].text.map { try s.find(track: $0, f) }
            var title = "the whole song"
            if let r = try Changes.stretch(part: a["part"].text ?? sq, bars: a["bars"].text, s) {
                s = s.excerptForBounce(r.from, r.to)
                title = r.title
            }
            let ti = title
            let heard = s
            // How the beat differs from the song it's modelled on is worth knowing while it's being made. Through a whole evening of vocals it was told again with every listening.
            let like = t == nil && inside(who) && !stillNew(beat: app.song) ? nil : target
            // Places are told as they are on the ruler, also when only a stretch was rendered.
            let before = try Changes.stretch(part: a["part"].text ?? sq, bars: a["bars"].text, app.song)?.from ?? 0
            let lines = app.song.meterTrack == nil ? nil : app.song.barLines
            return await Task.detached {
                Notation.$lines.withValue(lines) {
                    Notation.$before.withValue(before) {
                        Ear.listen(heard, store: store, scope: .song, title: t.map { "\($0.name) in \(ti)" } ?? ti, only: t, like: like)
                    }
                }
            }.value
        case "reference":
            let q = (a["song"].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let only = a["stored"].bool == true
            if q.isEmpty { return await Task.detached { References.list() }.value }
            if !only { heardAt = Date() }
            let count: Double? =
                switch a["count"].text {
                case "half": 0.5
                case "double": 2
                default: nil
                }
            let r: (heard: Heard, others: [Found])
            if only {
                guard let h = await Task.detached(operation: { References.stored(q) }).value else {
                    throw AssistError(
                        "\"\(q)\" isn't stored, and nothing was fetched. The musician can listen to it with show, view reference song.\n"
                            + References.list())
                }
                heardAt = Date()
                r = (h, [])
            } else {
                r = try await References.shared.listen(to: q) { w, p in
                    Task { @MainActor in AppModel.shared?.assistant.chat.step(w + "…" + (p > 0 ? " \(Int(p * 100))%" : "")) }
                }
            }
            let bars = try a["bars"].text.map { t -> ClosedRange<Int> in
                let n = t.split { !$0.isNumber }.compactMap { Int($0) }
                guard let x = n.first, x > 0, n.count <= 2, (n.last ?? x) >= x else { throw AssistError("\"bars\" is like \"9-16\".") }
                return x...(n.last ?? x)
            }
            target = await Task.detached { Score(r.heard, count: count).target }.value
            studied.counts = (studied.counts ?? [:]).merging([r.heard.name: count ?? 1]) { $1 }
            if chat.busy { chat.save() }
            YouTube.shared.wanted = false
            let roots = app.sampleRoots
            let close = bars == nil ? await Closest.shared.text(r.heard, count: count, roots) : ""
            return await Task.detached {
                let s = Score(r.heard, count: count)
                return bars.map { s.exactly($0) } ?? s.text + "\n" + close
                    + (r.others.isEmpty
                        ? ""
                        : "\n\nIf this was the wrong song, call again with one of these links: "
                            + r.others.map { "\($0.name) \($0.link)" }.joined(separator: "; "))
            }.value
        case "remember": return try Remembered.remember(a)
        case "play":
            try need()
            return try transport(a)
        case "show":
            if !["start", "songs"].contains(a["view"].text) { try need() }
            return try show(a)
        case "settings": return try settings(a)
        case "samples": return try await samples(a, who)
        case "undo":
            try need()
            try await quiet()
            let n = max(1, min(20, Int(a["steps"].number ?? 1)))
            var back: [String] = []
            if a["redo"].bool == true {
                while back.count < n, app.canRedo {
                    back.append(app.redoName.replacingOccurrences(of: "Redo ", with: ""))
                    app.redo()
                }
                guard !back.isEmpty else { throw AssistError("There's nothing to redo.") }
                return "Did again: \(back.joined(separator: ", "))."
            }
            let any = a["anyones"].bool == true
            undoing = true
            while back.count < n, let s = app.undoStack.last, any || s.by == who {
                back.append(s.label ?? "a change")
                app.undo()
            }
            undoing = false
            guard !back.isEmpty else {
                throw AssistError(
                    app.undoStack.contains { $0.by == who }
                        ? "The musician changed something after your last change, so undoing would take that back too. They can undo it themselves, or you can change it back."
                        : "You haven't changed anything in this song yet.")
            }
            log.append(Entry(by: who, what: "Took back: \(back.joined(separator: ", "))", back: true))
            return "Took back: \(back.joined(separator: ", "))."
        case "songs":
            leading = true
            defer { leading = false }
            return try await songs(a)
        case "versions":
            try need()
            return try await versions(a, who)
        case "lyrics":
            try need()
            let all = (app.song.lyrics ?? "").components(separatedBy: "\n")
            if a["action"].text == "read" {
                guard app.song.lyrics?.isEmpty == false else { return "There are no lyrics yet." }
                let r = Lyrics.rhymes(all)
                let s = app.song
                func place(_ b: Double) -> String {
                    Notation.$lines.withValue(s.meterTrack == nil ? nil : s.barLines) { Notation.position(b, bar: s.barLength) }
                }
                return "\(Notation.short(s.tempo)) bpm, a bar lasts \(Notation.short(s.barLength * 60 / s.tempo, 1)) seconds.\n"
                    + all.enumerated().map { i, l in
                        "\(i + 1). \(Lyrics.cue(l, s.barLines).map { "(sung at \(place($0.beat))) \($0.words)" } ?? l)"
                            + (Lyrics.syllables(l) > 0
                                ? "  (\(Lyrics.syllables(l)) syllables\(r[i].map { ", rhyme \(String(UnicodeScalar(65 + UInt8($0 % 26))))" } ?? ""))"
                                : "")
                    }.joined(separator: "\n")
            }
            guard a["action"].text == "offer", let k = a["kind"].text, ["words", "next", "replace"].contains(k),
                let n = a["line"].number.map({ Int($0) - 1 }), all.indices.contains(n)
            else { throw AssistError("To offer, give kind (words, next or replace), a line from 1 to \(all.count), and items.") }
            let items = (a["items"].list ?? []).compactMap(\.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
                !$0.isEmpty
            }
            guard !items.isEmpty, items.count <= (k == "words" ? 14 : 6) else {
                throw AssistError("Give up to 12 words, or up to 5 lines.")
            }
            guard !items.contains(where: { $0.contains("\n") }) else {
                throw AssistError("One line at a time. This is for ideas, not whole verses.")
            }
            let new = Words(kind: k, line: n, items: items.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }, about: all[n])
            words = Array((words.filter { $0.kind != k || $0.line != n } + [new]).suffix(6))
            app.writing = true
            open = false
            return "They're beside the lyrics now, for the musician to pick from."
                + (words.count > 1 ? " \(words.count) sets are there together, each under its line." : "")
                + " Don't repeat them in your answer."
        case "export": return try await export(a)
        default: throw AssistError("Composr has no tool called \(tool).")
        }
    }
    private func songs(_ a: JSON) async throws -> String {
        let n = a["name"].text?.trimmingCharacters(in: .whitespaces) ?? ""
        switch a["action"].text {
        case "list":
            app.findRecents()
            let l = Array(app.recents.prefix(60))
            let open = app.store?.url.standardizedFileURL
            return await Task.detached {
                l.map { u in
                    let i = SongInfo.read(u)
                    return
                        "- \(i.name)\(u.standardizedFileURL == open ? " (open)" : ""): last changed \(i.modified.formatted(date: .abbreviated, time: .shortened)), \(i.length), \(i.tempo.map { Notation.short($0) } ?? "?") bpm, \(i.key)\(i.recordings > 0 ? ", \(i.recordings) takes" : "")"
                }
            }.value.joined(separator: "\n").ifEmpty("There are no songs yet.")
        case "open":
            app.findRecents()
            let all = app.recents.map { ($0, $0.deletingPathExtension().lastPathComponent) }
            let l = n.lowercased()
            guard !l.isEmpty else { throw AssistError("Say which song.") }
            let hit = all.filter { $0.1.lowercased() == l }.first.map { [$0] } ?? all.filter { $0.1.lowercased().contains(l) }
            guard hit.count == 1 else {
                throw AssistError(
                    hit.isEmpty
                        ? "There's no song called \"\(n)\". Songs: \(all.prefix(20).map(\.1).joined(separator: ", "))."
                        : "Several songs match: \(hit.map(\.1).joined(separator: ", ")).")
            }
            try await quiet()
            app.open(hit[0].0)
            guard app.song.name == hit[0].1 || app.store?.url.standardizedFileURL == hit[0].0.standardizedFileURL else {
                throw AssistError(app.notice ?? "Couldn't open it.")
            }
            return "Opened.\n\n" + Describe.overview(app.song, focus)
        case "templates":
            let l = AppModel.templateList().map { $0.deletingPathExtension().lastPathComponent }
            return l.isEmpty ? "There are no templates yet." : "Templates: \(l.joined(separator: ", ")). Start with new and template."
        case "save_template":
            try need()
            app.notice = nil
            app.saveTemplate(named: n.isEmpty ? app.song.name : n)
            return app.notice ?? "Saved."
        case "bring_tracks":
            try need()
            let u = try which(a["song"].text ?? n)
            guard let o = try? ProjectStore(opening: u).load().0 else { throw AssistError("That song can't be read.") }
            let want = a["tracks"].list?.compactMap(\.text) ?? []
            guard !want.isEmpty else {
                throw AssistError(
                    "Say which tracks. It has: \(o.tracks.filter { $0.kind != .master }.map(\.name).joined(separator: ", ")).")
            }
            let ids = try want.map { try o.find(track: $0, Focus(), any: true).id }
            app.notice = nil
            let names = app.bring(tracks: ids, from: u, content: a["content"].bool == true)
            guard !names.isEmpty else { throw AssistError(app.notice ?? "They couldn't be copied.") }
            return
                "Added \(names.joined(separator: ", ")) from \(u.deletingPathExtension().lastPathComponent)\(a["content"].bool == true ? ", with what's on them" : "")."
        case "movie":
            try need()
            if let p = a["path"].text {
                if p.lowercased() == "none" {
                    app.setMovie(nil)
                    return "The song has no movie any more."
                }
                let u = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
                guard FileManager.default.fileExists(atPath: u.path) else { throw AssistError("There's no file at \(p).") }
                let f: Movies.Facts
                do { f = try await Movies.look(u) } catch { throw AssistError(error.localizedDescription) }
                app.setMovie(u, offset: a["offset"].number)
                app.watching = true
                return
                    "\(u.lastPathComponent) plays along with the song now: \(Movies.timecode(f.seconds, rate: f.rate)) long, \(Notation.short(f.rate)) frames a second."
            }
            guard let m = app.song.movie else { return "The song has no movie. path adds one." }
            if let v = a["offset"].number { app.edit(label: "Move Movie") { $0.movie?.offset = v } }
            return
                "The movie is \((m.path as NSString).lastPathComponent). The song begins \(Notation.short(app.song.movie?.offset ?? 0)) seconds into it."
        case "audio":
            try need()
            let l = app.songSounds()
            guard !l.isEmpty else { return "There are no recordings or samples in this song." }
            return l.map { r in
                "- \(r.name), \(Duration.seconds(r.seconds).formatted(.time(pattern: .minuteSecond))), \(AppModel.size(r.bytes)): \(r.missing ? "THE FILE IS MISSING; " : "")\(r.uses.isEmpty ? "not in the song now" : r.uses)"
            }.joined(separator: "\n")
        case "clean_up":
            try need()
            let l = app.leftovers()
            guard !l.isEmpty else { return "There's nothing to clean up. Every recording is used by the song or one of its versions." }
            app.askCleanUp()
            return
                "Composr is asking the musician to confirm moving \(l.count) unused recordings (\(AppModel.size(l.reduce(0) { $0 + $1.bytes }))) to the Trash."
        case "new":
            try await quiet()
            if let q = a["template"].text, !q.isEmpty {
                guard
                    let u = AppModel.templateList().first(where: {
                        $0.deletingPathExtension().lastPathComponent.lowercased() == q.lowercased()
                    })
                else { throw AssistError("There's no template called \"\(q)\".") }
                guard app.newSong(from: u, named: n.isEmpty ? nil : n) else { throw AssistError(app.notice ?? "It couldn't be started.") }
                return "Started \"\(app.song.name)\" from the template \(q).\n\n" + Describe.overview(app.song, focus)
            }
            app.newSong(named: n.isEmpty ? "New Song" : n)
            return "Started \"\(app.song.name)\" with four empty drum rows.\n\n" + Describe.overview(app.song, focus) + "\n\n" + ready
        case "rename":
            if let q = a["song"].text, !q.isEmpty {
                guard !n.isEmpty else { throw AssistError("What should it be called?") }
                let u = try which(q)
                if u.standardizedFileURL != app.store?.url.standardizedFileURL {
                    app.notice = nil
                    app.rename(file: u, to: n)
                    if let no = app.notice { throw AssistError(no) }
                    return "\(q) is called \(AppModel.fileName(n)) now."
                }
            }
            try need()
            guard !n.isEmpty else { throw AssistError("What should it be called?") }
            app.notice = nil
            app.rename(n)
            guard app.song.name == AppModel.fileName(n) else { throw AssistError(app.notice ?? "It couldn't be renamed.") }
            return "The song is called \(app.song.name)."
        case "duplicate":
            if !n.isEmpty, case let u = try which(n), u.standardizedFileURL != app.store?.url.standardizedFileURL {
                guard let to = app.duplicate(file: u) else { throw AssistError(app.notice ?? "Couldn't copy it.") }
                return "Made a copy, \(to.deletingPathExtension().lastPathComponent). It isn't open."
            }
            try need()
            app.duplicateSong()
            return "Made a copy, \(app.song.name), and opened it."
        case "trash":
            app.findRecents()
            guard
                let u = n.isEmpty
                    ? app.store?.url
                    : app.recents.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == n.lowercased() })
            else { throw AssistError("There's no song called \"\(n)\".") }
            app.trashing = u
            return "Composr is asking the musician to confirm moving \(u.deletingPathExtension().lastPathComponent) to the Trash."
        default:
            throw AssistError(
                "\"action\" is list, open, new, rename, duplicate, trash, templates, save_template, bring_tracks or clean_up.")
        }
    }
    private func which(_ q: String) throws -> URL {
        app.findRecents()
        guard let u = app.recents.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == q.lowercased() }) else {
            throw AssistError(
                "There's no song called \"\(q)\". Songs: \(app.recents.prefix(30).map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ", "))."
            )
        }
        return u
    }
    /// What to do before writing into an empty song.
    private var ready: String {
        heardAt == nil || readAt == nil
            ? "Before the first beat in it: "
                + [
                    heardAt == nil ? "hear the songs they name, or two that show the style, with reference" : nil,
                    readAt == nil ? "read find, kind craft, for the artist or style" : nil,
                ].compactMap { $0 }.joined(separator: ", ") + "." : ""
    }
    private func export(_ a: JSON) async throws -> String {
        try need()
        var s = app.song
        let st = app.engine.store
        let what = a["what"].text ?? "song"
        guard ["song", "pattern", "part", "tracks", "midi", "score", "movie"].contains(what) else {
            throw AssistError("\"what\" is song, part, tracks, midi, score or movie.")
        }
        if what == "movie" {
            let dir = AppModel.home.appendingPathComponent("Exports")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var u = dir.appendingPathComponent(s.name + ".mov")
            var k = 2
            while FileManager.default.fileExists(atPath: u.path) {
                u = dir.appendingPathComponent("\(s.name) \(k).mov")
                k += 1
            }
            if let bad = await app.exportMovie(to: u) { throw AssistError(bad) }
            return "Saved \(u.path)"
        }
        if what == "score" {
            let t = try a["track"].text.map { try s.find(track: $0, focus) }
            let parts = app.score(t?.id)
            guard !parts.isEmpty else { throw AssistError("\(t?.name ?? "The song") has no notes to write down.") }
            let p = ScorePages(title: s.name, parts: parts, size: AppModel.paper, sp: parts.count > 1 ? 4.6 : 6.4)
            let dir = AppModel.home.appendingPathComponent("Exports")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let base = s.name + (t.map { " \($0.name)" } ?? "") + " score"
            var u = dir.appendingPathComponent(base + ".pdf")
            var k = 2
            while FileManager.default.fileExists(atPath: u.path) {
                u = dir.appendingPathComponent("\(base) \(k).pdf")
                k += 1
            }
            try p.pdf().write(to: u, options: .atomic)
            return "Saved \(u.path), \(p.pages.count) page\(p.pages.count == 1 ? "" : "s")"
        }
        var o = ExportOptions()
        let f = a["format"].text ?? "wav"
        guard let x = ["wav": AudioFiles.Format.wav24, "wav16": .wav16, "m4a": .m4a, "flac": .flac, "aiff": .aiff24, "mp3": .mp3][f] else {
            throw AssistError("\"format\" is wav, wav16, m4a, flac, aiff or mp3.")
        }
        if x == .mp3, AudioFiles.lame == nil {
            throw AssistError("MP3 needs the free LAME encoder, which isn't installed. m4a plays everywhere too.")
        }
        o.format = x
        if let r = a["rate"].number {
            guard [44100, 48000, 96000].contains(r), r <= x.most else {
                throw AssistError("\"rate\" is 44100, 48000 or 96000, which mp3 and m4a can't hold.")
            }
            o.rate = r
        }
        o.mono = a["mono"].bool == true
        o.stemEffects = a["effects"].bool != false
        o.tags = SongTags(
            title: a["title"].text ?? s.name, artist: a["artist"].text ?? UserDefaults.standard.string(forKey: "exportArtist") ?? "",
            album: a["album"].text ?? "")
        if let c = a["cover"].text {
            guard app.setCover(c.lowercased() == "none" ? nil : URL(fileURLWithPath: (c as NSString).expandingTildeInPath)) else {
                throw AssistError(app.notice ?? "That picture can't be used.")
            }
        }
        o.tags.cover = app.cover
        if let l = a["loudness"].number {
            guard (-30 ... -6).contains(l) else { throw AssistError("\"loudness\" goes from -30 to -6 LUFS.") }
            o.loudness = l
        }
        var name = s.name
        if let r = try Changes.stretch(part: a["part"].text ?? a["pattern"].text, bars: a["bars"].text, s) {
            s = s.excerptForBounce(r.from, r.to)
            name += " " + r.title.prefix { $0 != "," }
        }
        let dir = AppModel.home.appendingPathComponent("Exports")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = what == "midi" ? ".mid" : what == "tracks" ? " tracks" : "." + x.ext
        name = AppModel.fileName(name)
        var u = dir.appendingPathComponent(name + ext)
        var k = 2
        while FileManager.default.fileExists(atPath: u.path) {
            u = dir.appendingPathComponent("\(name) \(k)\(ext)")
            k += 1
        }
        let to = u
        let opt = o
        let song = s
        return try await Task.detached {
            switch what {
            case "midi":
                try MIDIFile.data(song).write(to: to, options: .atomic)
                return "Saved \(to.path)"
            case "tracks":
                let n = try Exporter.stems(song, store: st, to: to, opt).count
                return "Saved \(n) tracks in \(to.path)"
            default:
                let m = try Exporter.export(song, store: st, to: to, opt)
                return String(format: "Saved %@ (%.1f LUFS, true peak %.1f dB)", to.path, m.integrated, m.truePeak ?? m.peak)
            }
        }.value
    }

    // MARK: What the musician sees

    /// The song as it was before an assistant first touched it is always one click away in Versions.
    private func guardFirst(_ who: String) {
        guard !guarded else { return }
        guarded = true
        if !app.history.isClean(app.song) { app.saveVersion("Before \(who)") }
    }
    /// `back` when an earlier state was brought back, which puts in nothing new.
    private func note(_ who: String, _ what: String, _ a: Song, _ b: Song, back: Bool = false) {
        let hit = changed(a, b)
        let new = back ? [] : Additions.find(from: a, to: b)
        log.append(
            Entry(by: who, what: what, place: hit.first.map { Place($0.section) }, track: hit.first?.track, here: chat.busy, added: new))
        added.removeAll { x in new.contains { $0.id == x.id } }
        added += new
        // It may have been given another sound or name since.
        for i in added.indices where added[i].effect == nil {
            if let t = b.track(added[i].track) ?? a.track(added[i].track) { added[i].name = Additions.name(t) }
        }
        // Taking its own idea out again, because of what the musician said about it, is a verdict too.
        for i in added.indices where added[i].out == nil && added[i].plays(in: b) != true {
            added[i].out = chat.busy ? "you took it out when they said \"\(chat.said.prefix(90))\"" : "you took it out"
        }
        left = b
        if log.count > 60 { log.removeFirst() }
        light(hit)
    }
    func wrote(_ who: String, _ what: String, _ a: Song, _ b: Song, back: Bool = false) { note(who, what, a, b, back: back) }
    private func light(_ hit: [(track: ID, section: ID)]) {
        glow = Set(hit.map { "\($0.track)|\($0.section)" })
        glowing?.cancel()
        glowing = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { glow = [] }
        }
    }
    /// Which parts sound different, in the order they're shown.
    private func changed(_ a: Song, _ b: Song) -> [(track: ID, section: ID)] {
        func show(_ s: Song, _ t: ID, _ x: SongSection) -> String {
            guard let p = x.parts[t] else { return "" }
            return p.lanes.map { l in
                "\(l.source)\(l.steps)\(l.muted)\(l.articulation)\(l.center)" + (s.rhythm(l.rhythm).map { "\($0.hits)\($0.length)" } ?? "")
            }.joined() + "\(s.feel(p.feel).map { "\($0.swing)\($0.push)\($0.human)\($0.tighten)" } ?? "")\(p.muted)\(p.automation)"
        }
        return b.sections.flatMap { x in
            b.parts.compactMap { t in show(b, t.id, x) != (a.section(x.id).map { show(a, t.id, $0) } ?? "") ? (t.id, x.id) : nil }
        }
    }
    /// The song and what's open, short enough to go along with every message.
    var glance: String {
        let s = app.song
        let f = focus
        let hands = byHand
        var o = Describe.overview(s, f)
        if let t = f.track.flatMap({ s.track($0) }), let x = f.section, t.kind != .bus, t.kind != .master {
            o += "\n\nOpen track: " + Describe.part(t, Place(x, use: f.use), s)
        }
        o +=
            "\nOn screen: "
            + (app.screen == .mix ? "mixer" : app.tab == .automation ? "automation" : app.pane == .steps ? "steps" : "piano roll")
            + (app.writing ? ", lyrics" : "")
            + (app.keyFound.map { $0.shift == 0 ? "" : "\nThe key finder told them: \($0.key.name), by moving the song \($0.move) (transpose \($0.shift))" } ?? "")
        if let q = offer {
            o += "\nIdeas waiting: \(q.title), \(q.choice.map { "trying \(q.options[$0].name)" } ?? "none tried yet")"
        } else if let x = outcome {
            o += "\n" + x
        }
        if app.isBlank { o += "\n" + ready }
        // What they did themselves is the last thing to be cut off.
        return String(o.prefix(9000 - min(hands.count, 3000))) + hands.prefix(3000)
    }
    /// What the musician did to the song since an assistant last touched it, and what became of the things it added.
    private var byHand: String {
        let s = app.song
        var o = ""
        let undid = log.filter { $0.undone && !$0.own }.suffix(4).map { "\"\($0.what)\"" }
        if !undid.isEmpty { o += "\nThe musician undid: \(undid.joined(separator: ", "))" }
        if let left {
            for i in added.indices {
                let was = added[i].plays(in: left)
                let now = added[i].plays(in: s)
                if was == true, now != true { added[i].out = now == nil ? "they deleted it" : "they switched it off" }
                if now == true { added[i].out = nil }
            }
            let l = HandEdits.text(from: left, to: s)
            if !l.isEmpty {
                o +=
                    "\nSince your last change, the musician: " + l.prefix(14).joined(separator: "; ")
                    + (l.count > 14 ? "; and \(l.count - 14) more" : "")
            }
        }
        let bad = added.filter { $0.out != nil }.suffix(12)
        if !bad.isEmpty {
            o +=
                "\nThings you added to this song that didn't last. Don't bring them back, or anything close to them, unless they ask: "
                + bad.map { "\($0.name) (\($0.out!))" }.joined(separator: "; ")
        }
        return o
    }
    /// The musician sent a new message.
    func hears() {
        asked = app.song
        begun = false
        given = []
    }
    /// This conversation is about a real song that's wanted as it is.
    var copying: Bool { chat.lines.filter(\.mine).suffix(12).contains { Additions.copies($0.text) } }
    /// The answer is finished. From here on, changes are the musician's.
    func rests() { left = app.song }
    /// Whether a request puts in more than was asked for. Only for the Claude in the panel: what's said to others isn't known here.
    /// `plus` names a loop or sample that would come in.
    func extra(_ a: JSON, _ who: String, _ new: Song, _ blank: Bool, plus: String? = nil) -> String? {
        guard chat.busy, who == "Claude", !copying else { return nil }
        let quotes = (a["asked"].list?.compactMap(\.text) ?? []) + [a["asked"].text].compactMap { $0 }
        for q in quotes where !given.contains(q) { given.append(q) }
        if blank { begun = true }
        if begun { return plus == nil ? Additions.tooMuch(new, quotes: given, said: chat.said) : nil }
        return Additions.unasked(from: asked ?? app.song, to: new, plus: plus, quotes: given, said: chat.said)
    }
    /// Opens the chat with the cursor in the box, or closes it when you're already typing in it.
    func ask() {
        if open, chat.typing, Keys.typing {
            open = false
        } else {
            open = true
            chat.wanted = true
            chat.focus += 1
        }
    }
    /// Points Claude at something and puts the cursor in the box.
    func point(at what: String?) {
        open = true
        chat.about = what
        chat.wanted = true
        chat.focus += 1
    }
    func show(_ e: Entry) {
        app.screen = .song
        if let p = e.place, app.sectionID != p.section { app.open(content: p.section) }
        if let t = e.track, app.song.track(t) != nil { app.trackID = t }
    }

    // MARK: Trying ideas

    /// Puts an idea into the song, or takes it out again with nil. All of it is one undo step.
    func tryOut(_ i: Int?, hear: Bool = true) {
        guard var q = offer, i != q.choice, app.recording == nil else { return }
        var s = q.base
        if let i {
            do { try Changes.apply(q.options[i].what, to: &s, focus, volumes: q.levels, store: app.engine.store) } catch {
                app.notice = "That idea no longer fits the song."
                return
            }
            if q.choice == nil { guardFirst(q.by) }
        }
        q.choice = i
        let old = q.base
        app.edit("offer", label: q.title, by: q.by) { $0 = s }
        offer = q
        if i == nil {
            glow = []
            return
        }
        let hit = changed(old, s)
        light(hit)
        app.screen = .song
        // Show it and play it: an idea nobody hears isn't worth much.
        if let h = hit.first, !hit.contains(where: { $0.section == app.sectionID }) { app.open(content: h.section) }
        if let h = hit.first(where: { $0.section == app.sectionID }),
            !hit.contains(where: { $0.section == app.sectionID && $0.track == app.trackID })
        {
            app.trackID = h.track
        }
        if hear, !app.playing { app.play() }
    }
    /// One of an assistant's changes was undone, or done again. The chat once kept its green tick either way.
    private var undoing = false
    func mark(undone: Bool) {
        if undone {
            if let i = log.lastIndex(where: { !$0.undone && !$0.back }) {
                log[i].undone = true
                log[i].own = undoing
            }
        } else {
            var i = log.count
            while i > 0, log[i - 1].undone || log[i - 1].back { i -= 1 }
            if let k = log.indices.dropFirst(i).first(where: { log[$0].undone }) { log[k].undone = false }
        }
    }
    func keep() {
        guard let q = offer, let i = q.choice else { return }
        let n = q.options[i].name
        offer = nil
        outcome = "Last ideas (\(q.title)): the musician kept \"\(n)\"."
        log.append(Entry(by: q.by, what: "\(q.title): \(n)", place: app.sectionID.map { Place($0) }, track: app.trackID))
        app.endStep()
    }
    func dismiss() {
        guard let q = offer, app.recording == nil else { return }
        if q.choice != nil {
            tryOut(nil)
            app.dropStep(q.title, by: q.by)
        }
        offer = nil
        outcome = "Last ideas (\(q.title)): the musician didn't keep any."
    }
    /// The song was changed some other way. An idea in use counts as kept; otherwise the ideas now start from the new song.
    func edited(undone: Bool = false) {
        guard var q = offer else { return }
        if undone, q.choice != nil {
            offer = nil
            outcome = "Last ideas (\(q.title)): the musician tried them and undid them."
        } else if q.choice != nil {
            let i = q.choice!
            offer = nil
            outcome = "Last ideas (\(q.title)): the musician kept \"\(q.options[i].name)\" and went on from there."
        } else {
            q.base = app.song
            offer = q
        }
    }
}
extension String { fileprivate func ifEmpty(_ o: String) -> String { isEmpty ? o : self } }
