import Foundation
import ComposrCore

/// What an assistant is told about Composr: when to use what, and how to write music here.
public enum Tools {
    public static let instructions = """
    Composr is a music app on this Mac. These tools work in the song the musician has open, live and in the background: nothing takes over their screen, their selection stays put, playback keeps going, and each call to `change` is one step they can undo.

    You're a bandmate, not the boss. Do what was asked and leave the rest of their song alone. Never change notes they played unless they ask.

    How to work:
    1. `look` first. It shows the song and what they have open, so "this", "here" and "these notes" mean that.
    2. Before writing a beat or a part, read `find` with kind "craft" and the style. It says what makes that style good, and what makes it generic.
    3. When taste is involved ("make a beat", "try something", "make it bounce" in an existing song), use `suggest` with 2 or 3 ideas that differ in character, not in detail. In an empty song, or for a clear request ("add a clap on 2 and 4"), use `change`.
    4. Put everything that belongs together in one `change`.
    5. Composr reads what you wrote like a strict producer. If it sends a beat back, rewrite the parts it names. Don't argue, and don't tell the musician about it.
    6. Use `listen` after bigger changes. You can't hear, so trust its numbers over guesses.
    7. Only `play`, open other songs or export when they ask.

    Composing, so it doesn't sound like AI made it:
    - Decide on one idea first and build around it: a melody with a rest in it, an odd rhythm, one surprising chord. Say it to yourself in a sentence before writing notes. Avoid the first progression that comes to mind; it's everybody's first.
    - Write melodies, basslines and riffs note by note with `notes`. `comp` and `pattern` are only for quiet background, never for the part people notice.
    - Repeat the idea, never the bars: change the ending, leave a note out, answer it higher. Rests matter as much as notes.
    - Fewer parts, each with a job. Three that fit beat six that fill.
    - Write drums over 2 or 4 bars, then give bars 4 and 8 their own moment with "bars".

    Writing music:
    - Drum patterns: one character per step, 16 to a bar of 4/4. X accent, x hit, o soft (ghost notes), . rest, 2–9 quick roll, ? plays half the time. Spaces are ignored: "X... x... X..o x...". A pattern shorter than the section repeats, so write 1, 2 or 4 bars.
    - Notes: "bar:beat pitch length", separated by commas. "1:1 C2 1.5, 1:2.5 Eb2 0.5 v60, 2:1 [C4 Eb4 G4] 2". Beats count from 1; length is in beats; v is strength from 1 to 100, normally 80. C4 is middle C.
    - Sections: "Verse" changes every Verse. "Verse@2" changes only the second time it plays. Leave section or track out to use what they have open.
    - Set `chords` too, so the app shows them and later parts can follow.
    - Use a feel (swing, laid back, looseness) rather than nudging notes.
    """

    static func o(_ p: [(String, JSON)], need: [String] = []) -> JSON { .object(["type": "object", "properties": .object(Dictionary(uniqueKeysWithValues: p)), "required": .array(need.map { .string($0) }), "additionalProperties": false]) }
    static func t(_ d: String, _ e: [String]? = nil) -> JSON { var x: [String: JSON] = ["type": "string", "description": .string(d)]; if let e { x["enum"] = .array(e.map { .string($0) }) }; return .object(x) }
    static func n(_ d: String) -> JSON { ["type": "number", "description": .string(d)] }
    static func b(_ d: String) -> JSON { ["type": "boolean", "description": .string(d)] }
    static func list(_ d: String, _ i: JSON) -> JSON { ["type": "array", "description": .string(d), "items": i] }

    /// Every op with its fields, in one place, so the model sees exactly what `Changes` accepts.
    static let guide = """
    Changes, in order. All happen or none do. Each is an object with "op" and:
    MUSIC
    - drums {track, section, lines: {"Kick": "X..x..X.", "Closed hat": "x.x.x.x."}, steps?: "1/16" (default), "1/32", "1/8T", "1/16T", feel?, replace?: true to drop drums not listed, bars?: [4, 8] to write one-bar patterns into just those bars}. Only listed drums change; "" removes one.
    - notes {track, section, notes: "1:1 C2 1, 1:3 Eb2 0.5 v60", mode?: replace (default) | add | remove, from?: "3:1", to?: "5:1" to touch only that stretch}
    - comp {track, section, plays: chords | arp | root, rhythm: "x..x..x.", steps?, voicing?: close | open | shell | rootless | triad | power | wide, arp?: up | down | upDown | random | thumb, octaves?, length?: connected | short | ring | mono, center?: "C4"} follows the chords by itself. For quiet beds only
    - pattern {track, section, pattern: name from find} a stock part, only when asked for
    - chords {section, chords: "Am7 | F C/E | G"} repeats to fill the section
    - feel {track (or "all"), section, feel?: name, swing?: 50–75, push?: ms, − is early, tightness?: 0–100, looseness?: 0–25}
    - strength {track, section, amount: percent, drum?} · move_notes {track, section, semitones?, beats?} · clear {track, section}
    - copy_part {track, from, to: [sections], to_track?} · mute_part {track, section, muted}
    SONG
    - song {tempo?, key?: "F minor", meter?: "4/4", transpose?: semitones}
    - add_section {name, bars?, copy?: section to start from, chords?, after?} · edit_section {section, name?, bars?, tempo?, transpose?} · delete_section {section}
    - arrange {order: ["Intro", "Verse", "Chorus", "Verse", "Chorus"]} · build_song {section, shape?: song | short | dance} makes a full arrangement out of one loop
    TRACKS AND MIX
    - add_track {name, sound: exact name from find, volume?: dB, pan?: −100–100, reverb?: 0–100, echo?: 0–100} · edit_track {track, name?, sound?, volume?, pan?, mute?, solo?, reverb?, echo?, position?} · duplicate_track {track, name?} · delete_track {track}
    - sound {track, set: {"Brightness": 60}} controls from find
    - effect {track (or "Master"), effect: "Compressor", set?: {"Threshold": "-20 dB"}, duck_to?: track, on?, remove?}
    - automate {track, section, target: "volume" | "pan" | "Reverb send" | a main sound control | "Filter Cutoff", points: "1:1 -20, 4:1 0, end 0"} · balance {} sets every fader from measured loudness
    """
    static let ops: JSON = ["type": "array", "minItems": 1, "items": .object(["type": "object", "properties": .object(["op": t("What to do", Changes.all.keys.sorted())]), "required": ["op"], "additionalProperties": true])]

    public struct Tool: Sendable { public var name: String, title: String, about: String, input: JSON, reads: Bool }
    public static let all: [Tool] = [
        Tool(name: "look", title: "Look at the Song", about: "See the song and what the musician has open. Alone: the overview plus the open part, note for note. With track and/or section: exactly what those parts play.", input: o([("track", t("Only this track. \"all\" for every track in the section")), ("section", t("Only this section, like \"Verse\" or \"Verse@2\""))]), reads: true),
        Tool(name: "find", title: "Find Sounds and Patterns", about: "How to make a style well (kind craft: read it before writing music), and what Composr has: 187 sounds, ready-made patterns, rhythms, feels, chord progressions, effects, and the controls of a track's sound and effects with their ranges and current values.", input: o([("kind", t("What to search", Catalog.kinds)), ("query", t("Words to match, like \"dark bass\" or \"trap\". Leave out to see everything")), ("track", t("For controls: whose"))], need: ["kind"]), reads: true),
        Tool(name: "change", title: "Change the Song", about: guide, input: o([("why", t("What this does, in a few plain words the musician sees and can undo, like \"Added ghost snares\"")), ("do", ops), ("sure", b("Only after a beat was sent back, and only if the musician asked for exactly this, plain as it is"))], need: ["why", "do"]), reads: false),
        Tool(name: "suggest", title: "Suggest Ideas", about: "Offer the musician 2 to 4 options to audition in the app, over their music. Nothing changes until they keep one. Each option's \"do\" works like change's and starts from the song as it is now. They pick in their own time, so finish your turn; `look` later says what they chose.", input: o([("title", t("What the ideas are for, like \"Hi-hats for the verse\"")), ("options", ["type": "array", "minItems": 1, "maxItems": 6, "items": o([("name", t("Two or three words, like \"Busy triplets\"")), ("do", ops)], need: ["name", "do"])]), ("sure", b("Only if the musician asked for exactly this, plain as it is"))], need: ["title", "options"]), reads: false),
        Tool(name: "listen", title: "Listen", about: "Renders silently in the background and reports loudness, peaks, tonal balance, stereo width, each track's level, and what clashes. Takes a few seconds.", input: o([("section", t("Default: the open section. \"song\" for everything")), ("track", t("Only this track"))]), reads: true),
        Tool(name: "play", title: "Play or Stop", about: "Plays through the musician's speakers. Only when they ask to hear something.", input: o([("action", t("play a section on repeat, play the whole song, or stop", ["section", "song", "stop"])), ("section", t("Which one. This also opens it in the app"))], need: ["action"]), reads: false),
        Tool(name: "undo", title: "Undo My Change", about: "Takes back your own most recent changes. It stops at anything the musician did after them.", input: o([("steps", n("How many of your changes, normally 1"))]), reads: false),
        Tool(name: "songs", title: "Songs", about: "List songs, open one, or start a new one. Opening or starting switches what the musician sees, so only when they ask.", input: o([("action", t("What to do", ["list", "styles", "open", "new"])), ("name", t("The song to open, or the new song's name")), ("style", t("For new: a style from the styles list, or leave out for an empty song"))], need: ["action"]), reads: false),
        Tool(name: "versions", title: "Versions", about: "Save a named point to come back to, list them, or go back to one. Going back saves the current state first. One is saved by itself before your first change.", input: o([("action", t("What to do", ["list", "save", "restore"])), ("name", t("The version's name"))], need: ["action"]), reads: false),
        Tool(name: "export", title: "Export", about: "Writes an audio or MIDI file into Music/Composr/Exports and says where. Never replaces an existing file. Only when asked.", input: o([("what", t("Default: song", ["song", "section", "tracks", "midi"])), ("section", t("Which section, for what: section")), ("format", t("Default: wav", ["wav", "m4a", "flac", "aiff"])), ("loudness", n("Target LUFS, like -14 for streaming. Leave out to keep the mix as it is"))]), reads: false),
    ]
    public static var listing: JSON { .array(all.map { ["name": .string($0.name), "title": .string($0.title), "description": .string($0.about), "inputSchema": $0.input, "annotations": .object(["title": .string($0.title), "readOnlyHint": .bool($0.reads), "destructiveHint": false, "openWorldHint": false])] }) }

    public static let prompts: [(name: String, title: String, text: String)] = [
        ("finish_beat", "Finish My Beat", "Look at my song in Composr and work out what it still needs. Suggest a few different directions I can listen to, then help me turn the one I keep into a full arrangement."),
        ("drums_for_this", "Drums for What I Played", "Look at what I played in Composr and suggest three different drum beats that fit its rhythm and mood."),
        ("fix_mix", "Fix My Mix", "Listen to my song in Composr, tell me in plain words what's wrong with the mix, and fix it without changing any notes."),
        ("variation", "Vary This Part", "Suggest three variations of the part I have open in Composr: one subtle, one busier, one surprising."),
    ]
}

/// What came of a tool call.
public struct Reply: Sendable, Equatable { public var text: String, failed: Bool; public init(_ t: String, failed: Bool = false) { text = t; self.failed = failed } }

/// The Model Context Protocol, one JSON message at a time. Knows nothing about where the tools run.
public final class MCP: @unchecked Sendable {
    let call: @Sendable (String, JSON, String) async -> Reply
    private let lock = NSLock(); private var name = "An assistant"
    public init(call: @escaping @Sendable (String, JSON, String) async -> Reply) { self.call = call }
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// - Returns: the answer, or nil for messages that don't get one.
    public func handle(_ line: Data) async -> Data? {
        guard let m = JSON.parse(line), m.object != nil else { return MCP.error(.null, -32700, "That isn't valid JSON.") }
        let id = m["id"], method = m["method"].text ?? "", p = m["params"]; if m.object?["id"] == nil { return nil }
        func ok(_ r: JSON) -> Data { JSON.object(["jsonrpc": "2.0", "id": id, "result": r]).data }
        switch method {
        case "initialize":
            if let n = p["clientInfo"]["title"].text ?? p["clientInfo"]["name"].text { lock.withLock { name = MCP.nice(n) } }
            let v = p["protocolVersion"].text ?? ""
            return ok(["protocolVersion": .string(MCP.versions.contains(v) ? v : MCP.versions[0]), "capabilities": ["tools": .object([:]), "prompts": .object([:])], "serverInfo": ["name": "composr", "title": "Composr", "version": "1.1"], "instructions": .string(Tools.instructions)])
        case "ping": return ok(.object([:]))
        case "tools/list": return ok(["tools": Tools.listing])
        case "prompts/list": return ok(["prompts": .array(Tools.prompts.map { ["name": .string($0.name), "title": .string($0.title), "description": .string($0.text)] })])
        case "prompts/get": guard let q = Tools.prompts.first(where: { $0.name == p["name"].text }) else { return MCP.error(id, -32602, "There's no prompt by that name.") }; return ok(["description": .string(q.title), "messages": [["role": "user", "content": ["type": "text", "text": .string(q.text)]]]])
        case "tools/call":
            guard let t = p["name"].text, Tools.all.contains(where: { $0.name == t }) else { return MCP.error(id, -32602, "There's no tool called \(p["name"].text ?? "that").") }
            let r = await call(t, p["arguments"].isNull ? .object([:]) : p["arguments"], lock.withLock { name })
            return ok(["content": [["type": "text", "text": .string(r.text)]], "isError": .bool(r.failed)])
        default: return MCP.error(id, -32601, "Composr doesn't support \(method).")
        }
    }
    static func error(_ id: JSON, _ code: Int, _ m: String) -> Data { JSON.object(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(m)]]).data }
    /// "claude-code" → "Claude Code"; only shown, never trusted.
    static func nice(_ n: String) -> String { let s = String(n.prefix(40)); return s.contains(" ") ? s : s.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
}
