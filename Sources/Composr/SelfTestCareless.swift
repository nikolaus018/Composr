import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine

/// Tools called the way a confused assistant would, in the running app. Each has to answer in time, and the app has to go on.
/// COMPOSR_PART is where the dice start. Nothing here records, fetches anything or touches files.
extension SelfTest {
    static func careless(_ a: AppModel) async {
        print("careless requests")
        await wait(0.5)
        var d = Dice(s: 0x9E37_79B9 &* UInt64((ProcessInfo.processInfo.environment["COMPOSR_PART"].flatMap(Int.init) ?? 0) + 1))
        func one<T>(_ l: [T]) -> T { l.randomElement(using: &d)! }
        a.create(Starter.all[1])
        _ = await a.assistant.handle(
            "change",
            [
                "why": "x", "sure": true,
                "do": [
                    ["op": "add_track", "name": "Keys", "sound": "Grand Piano"], ["op": "notes", "track": "Keys", "bar": 1, "notes": "1:1 [C4 Eb4 G4] 2, 3:1 F3 2"],
                    ["op": "parts", "set": [["name": "Verse", "bar": 1, "bars": 4], ["name": "Hook", "bar": 5, "bars": 4]]],
                ],
            ], "Claude")
        let tools = Tools.all.filter { ["look", "find", "show", "play", "listen", "settings", "versions", "undo", "lyrics", "suggest", "change"].contains($0.name) }
        func value(_ key: String, _ schema: JSON, _ deep: Int = 0) -> JSON {
            if let e = schema["enum"].list, !e.isEmpty, one([true, true, true, false]) {
                let safe = e.filter { $0.text.map { !$0.contains("record") && !$0.contains("take") } ?? true }
                if !safe.isEmpty { return one(safe) }
            }
            switch one(Array(0..<(deep > 2 ? 5 : 8))) {
            case 0: return .number(one([0, 1, 2, 3, 5, 9, 40, -1, 0.5, 1e6, 1e19, -1e300, .infinity, .nan]))
            case 1: return .number(Double(one(Array(1...12))))
            case 2, 3:
                return .string(
                    one(a.song.tracks.map(\.name) + ["", "Verse", "Hook", "1", "1-4", "9-2", "99999999999999999999", "all", "2:3", "C minor", "bass", "🎹", "4/0", "x...x...", "Am | F"]))
            case 4: return one([.bool(true), .bool(false), .null])
            case 5: return .array((0..<one([0, 1, 2, 3])).map { _ in value(key, schema["items"], deep + 1) })
            default:
                if let p = schema["properties"].object, !p.isEmpty {
                    var o: [String: JSON] = [:]
                    for (k, s) in p.sorted(by: { $0.key < $1.key }) where one([true, false, false]) { o[k] = value(k, s, deep + 1) }
                    return .object(o)
                }
                return .object(["name": .string("Verse"), "bar": .number(Double(one([1, 2, 500])))])
            }
        }
        /// Never the microphone, and nothing that lies outside of this copy.
        func safe(_ j: JSON) -> Bool {
            switch j {
            case .object(let o): return o.allSatisfy { !["monitor", "input", "output", "midi_out", "path", "file", "record", "microphone", "with"].contains($0.key) && safe($0.value) }
            case .array(let l): return l.allSatisfy(safe)
            case .string(let s): return !s.contains("record") && !s.contains("/Users")
            default: return true
            }
        }
        var worked: [String: Int] = [:]
        var slow: [String] = []
        let begin = Date()
        var n = 0
        while Date().timeIntervalSince(begin) < 40 {
            let t = one(tools)
            var o: [String: JSON] = [:]
            for (k, s) in (t.input["properties"].object ?? [:]).sorted(by: { $0.key < $1.key }) where one([true, false]) { o[k] = value(k, s) }
            if t.name == "change" {
                let op = one(Changes.names)
                var c: [String: JSON] = ["op": .string(op), "track": .string(one(a.song.tracks).name)]
                for k in ["bar", "name", "to_bar", "bars", "volume", "notes", "chords", "part"] where one([true, false, false]) { c[k] = value(k, .null) }
                o = ["why": "careless", "do": .array([.object(c)]), "sure": true]
            }
            guard safe(.object(o)) else { continue }
            n += 1
            // Written down first: after a crash it's the last line.
            let said = "\(t.name) \(JSON.object(o))".replacingOccurrences(of: "ComposrAssist.JSON.", with: "")
            try? said.write(to: AppModel.home.appendingPathComponent("last.txt"), atomically: false, encoding: .utf8)
            let at = Date()
            let r = await a.assistant.handle(t.name, .object(o), "Claude")
            let took = Date().timeIntervalSince(at)
            if took > (["listen", "change"].contains(t.name) ? 15 : 3) { slow.append(String(format: "%.1f s: %@", took, String(said.prefix(300)))) }
            if !r.failed { worked[t.name, default: 0] += 1 }
            if !a.isOpen { a.create(Starter.all[1]) }
            if r.text.isEmpty { check(false, "it says something", said) }
            if !(a.song.tempo.isFinite && a.song.totalBeats.isFinite) { check(false, "the song stays a song", said) }
            if a.song.totalBeats > 4000 || a.song.tracks.count > 40 { while a.stepMark > 1 { a.undo(); if a.song.totalBeats < 200 { break } } }
            if failures > 8 { break }
        }
        a.stop()
        print("\(n) requests, worked: \(worked.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        check(slow.isEmpty, "all answered in time", slow.prefix(4).joined(separator: "\n"))
        check(worked.count > 7, "most tools did something")
        a.leave()
        exit(failures == 0 ? 0 : 1)
    }
}
