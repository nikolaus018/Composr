import AVFoundation
import ComposrAssist
import ComposrCore
import ComposrEngine
import Foundation

/// A song somewhere on the web.
public struct Found: Codable, Sendable, Identifiable, Hashable {
    public var id: String, title: String, artist: String, seconds: Double?, official: Bool
    public var link: String { id.hasPrefix("https://") ? id : "https://www.youtube.com/watch?v=\(id)" }
    public var name: String { artist.isEmpty ? title : "\(title) by \(artist)" }
    public var site: String {
        link.contains("soundcloud.com") ? "SoundCloud" : link.contains("bandcamp.com") ? "Bandcamp" : official ? "YouTube Music" : "YouTube"
    }
}
/// A site that wants to know who's asking. For YouTube the musician can sign in once. Copy protection is left alone.
public struct Refused: LocalizedError {
    public var site: String, locked = false, expired = false
    /// Signing in would get this song.
    public var wantsLogin: Bool { !locked && site == "YouTube" }
    public var errorDescription: String? {
        locked
            ? "This upload is copy-protected, so it can't be listened to here. Try another upload of the song, or a sound file: the musician can drop one into the chat."
            : site == "YouTube"
                ? (expired
                    ? "Your YouTube sign-in has run out. Sign in again to fetch this song."
                    : "YouTube only hands this song out to someone who is signed in.")
                : "\(site) wants a sign-in before it hands this song out. Try another upload, or a sound file: the musician can drop one into the chat."
    }
}
/// This copy of a song couldn't be had, for a reason of the site's own. Another copy may be fine.
struct Unfetched: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}
/// Finds and fetches songs with yt-dlp and ffmpeg from Homebrew. They run directly, never through a shell, and with no settings of their own.
public enum Finder {
    static let sites = ["youtube.com", "youtu.be", "soundcloud.com", "bandcamp.com"]
    static func tool(_ n: String) throws -> String {
        // Test copies may only read songs that were heard before.
        if ProcessInfo.processInfo.environment["COMPOSR_OFFLINE"] != nil { throw AssistError("No songs are fetched here. Read one that's stored, with stored true.") }
        guard
            let p = ["/opt/homebrew/bin/", "/usr/local/bin/"].map({ $0 + n }).first(where: {
                FileManager.default.isExecutableFile(atPath: $0)
            })
        else { throw AssistError("\(n) isn't on this Mac. It fetches songs. Install it in Terminal with: brew install yt-dlp ffmpeg") }
        return p
    }
    public static var ready: Bool { (try? tool("yt-dlp")) != nil && (try? tool("ffmpeg")) != nil }

    /// `me`: as the signed-in musician where the site asks for that, if they signed in.
    /// Without the sign-in first: YouTube refuses songs to an account that it gives to everybody else, and an account that's hardly used stays out of trouble.
    private static func run(_ given: [String], in dir: URL, limit: Double, me: Bool = false) throws -> Data {
        try attempts(signedIn: me && Login.cookies != nil) { try once(given, in: dir, limit: limit, own: $0 ? Login.cookies : nil) }
    }
    /// Once without the sign-in, and once with it if there is one. What went wrong the second time is only worth telling when it's about the sign-in.
    static func attempts<T>(signedIn: Bool, _ f: (Bool) throws -> T) throws -> T {
        do { return try f(false) } catch let e where signedIn && (e is Unfetched || (e as? Refused)?.locked == false) {
            do { return try f(true) } catch let again as Refused { throw again } catch { throw e is Refused ? error : e }
        }
    }
    private static func once(_ given: [String], in dir: URL, limit: Double, own: String?) throws -> Data {
        var args = given
        let jar = dir.appendingPathComponent("jar")
        if let own {
            guard FileManager.default.createFile(atPath: jar.path, contents: Data(own.utf8), attributes: [.posixPermissions: 0o600]) else {
                throw AssistError("The song couldn't be fetched: there's no room to work in.")
            }
            args = ["--cookies", jar.path] + args
        }
        // YouTube renews a sign-in as it's used. The old one would stop working.
        defer {
            if own != nil {
                if let t = try? String(contentsOf: jar, encoding: .utf8), let n = Login.tidy(t), n != own { Login.keep(n) }
                try? FileManager.default.removeItem(at: jar)
            }
        }
        let p = Process()
        let out = dir.appendingPathComponent("said")
        let err = dir.appendingPathComponent("complained")
        let fm = FileManager.default
        p.executableURL = URL(fileURLWithPath: try tool("yt-dlp"))
        p.arguments = ["--ignore-config", "--no-plugin-dirs", "--socket-timeout", "20", "--retries", "2"] + args
        p.currentDirectoryURL = dir
        p.environment = [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8", "TMPDIR": dir.path,
        ]
        // Files can't fill up the way a pipe does while nobody reads it.
        fm.createFile(atPath: out.path, contents: nil)
        fm.createFile(atPath: err.path, contents: nil)
        let o = try FileHandle(forWritingTo: out)
        let e = try FileHandle(forWritingTo: err)
        defer {
            try? o.close()
            try? e.close()
        }
        p.standardOutput = o
        p.standardError = e
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        try p.run()
        if done.wait(timeout: .now() + limit) == .timedOut {
            p.terminate()
            throw AssistError("Fetching the song took too long. Check the internet connection and try again.")
        }
        guard p.terminationStatus == 0 else {
            let t = (try? String(contentsOf: err, encoding: .utf8)) ?? ""
            let l = t.split(separator: "\n").last { $0.contains("ERROR") }
            if t.contains("DRM protected") { throw Refused(site: "", locked: true) }
            if t.contains("not a bot") || t.contains("Sign in to") || t.contains("login required") {
                throw Refused(site: t.contains("[soundcloud") ? "SoundCloud" : "YouTube", expired: own != nil)
            }
            throw Unfetched(
                message: "The song couldn't be fetched. " + (l.map { String($0.prefix(220)) } ?? "Try again, or name another version.")
                    + " If this keeps happening, yt-dlp may be out of date: brew upgrade yt-dlp")
        }
        return try Data(contentsOf: out)
    }
    /// The cookies of a browser, straight from yt-dlp, which knows where each one keeps them. Nothing is fetched.
    static func jar(of browser: String) throws -> String? {
        try away { d in
            let f = d.appendingPathComponent("theirs")
            defer { try? FileManager.default.removeItem(at: f) }
            FileManager.default.createFile(atPath: f.path, contents: nil, attributes: [.posixPermissions: 0o600])
            do {
                _ = try run(
                    [
                        "--cookies-from-browser", browser, "--cookies", f.path, "--flat-playlist", "--playlist-items", "0",
                        "--dump-single-json", "--", "https://www.youtube.com/feed/history",
                    ], in: d, limit: 120)
            } catch { if (try? Data(contentsOf: f))?.isEmpty != false { throw error } }
            return try? String(contentsOf: f, encoding: .utf8)
        }
    }
    private static func away<T>(_ f: (URL) throws -> T) throws -> T {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("Composr-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        return try f(d)
    }

    /// Best match first: album versions from YouTube Music, and uploads from YouTube and SoundCloud. One site being down doesn't matter.
    public static func search(_ q: String) async throws -> [Found] {
        async let a = try? songs(q)
        let b = Task.detached { Result { try videos(q) } }
        let c = Task.detached { Result { try clouds(q) } }
        let s = await a ?? []
        let v = await b.value
        let w = await c.value
        let have = Set(s.map(\.id))
        if s.isEmpty, case .failure(let e) = v, case .failure = w { throw e }
        let all = [
            Array(s.prefix(8)), Array(((try? v.get()) ?? []).filter { !have.contains($0.id) }.prefix(6)),
            Array(((try? w.get()) ?? []).prefix(5)),
        ].flatMap { l in l.enumerated().map { ($1, fit($1, q) - Double($0) * 0.03) } }
        return all.sorted { $0.1 > $1.1 }.map(\.0)
    }
    private static func clouds(_ q: String) throws -> [Found] {
        let d = try away { try run(["--flat-playlist", "--dump-single-json", "--", "scsearch6:\(q)"], in: $0, limit: 45) }
        return (JSON.parse(d)?["entries"].list ?? []).compactMap { e in
            guard let u = e["url"].text, u.hasPrefix("https://"), let t = e["title"].text else { return nil }
            return Found(id: u, title: t, artist: e["uploader"].text ?? "", seconds: e["duration"].number, official: false)
        }
    }
    /// How well a result is what was asked for. Covers, live and slowed versions only count when they were named.
    /// The words that tell a song from others. "German rap" or "official audio" says nothing about which one is meant.
    static func plain(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: nil) }
    static func words(_ s: String) -> Set<String> {
        let all = Set(
            plain(s).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        ).subtracting(["by", "the", "a", "from", "song", "ft", "feat"])
        let told = all.subtracting([
            "german", "deutsch", "deutschrap", "rap", "hip", "hop", "hiphop", "official", "audio", "video", "lyrics", "lyric", "music",
            "original", "prod",
        ])
        return told.isEmpty ? all : told
    }
    /// One that was heard before is taken again only when it's the song that was asked for. "Boss Orange" once came back as "Boss Green", without a word about it.
    static func known(_ l: [Found], _ q: String, _ kept: (String) -> Bool) -> Found? {
        func share(_ f: Found) -> Double {
            let want = words(q)
            let got = words(f.title + " " + f.artist)
            return Double(want.intersection(got).count) / Double(max(1, want.count))
        }
        let top = l.map(share).max() ?? 0
        return l.first { kept($0.id) && share($0) > top - 0.01 }
    }
    static func fit(_ f: Found, _ q: String) -> Double {
        let want = words(q)
        let got = words(f.title + " " + f.artist)
        let glued = (f.title + f.artist).lowercased().filter(\.isLetter)
        guard !want.isEmpty else { return 0 }
        var s =
            Double(want.filter { got.contains($0) || $0.count > 3 && glued.contains($0) }.count) / Double(want.count)
            + (f.official ? 0.15 : 0)
        for w in [
            "live", "remix", "cover", "slowed", "sped", "reverb", "nightcore", "karaoke", "8d", "tutorial", "reaction", "mashup", "type",
            "hour", "loop", "acoustic", "instrumental", "edit", "clubedit", "flip", "intro", "rebuild", "bootleg", "techno", "hardstyle",
            "extended", "megamix", "medley", "parody", "parodie", "karaokeversion", "schranz",
        ] where got.contains(w) && !want.contains(w) { s -= 0.35 }
        // Two titles with a slash between them are two songs run together.
        if f.title.contains(" / "), !q.contains("/") { s -= 0.35 }
        if let t = f.seconds, t < 45 || t > 600 { s -= 0.5 }
        return s
    }
    private static func videos(_ q: String) throws -> [Found] {
        let d = try away { try run(["--flat-playlist", "--dump-single-json", "--", "ytsearch8:\(q)"], in: $0, limit: 45) }
        return (JSON.parse(d)?["entries"].list ?? []).compactMap { e in
            guard let i = e["id"].text, let t = e["title"].text else { return nil }
            return Found(
                id: i, title: t, artist: e["uploader"].text ?? e["channel"].text ?? "", seconds: e["duration"].number, official: false)
        }
    }
    /// YouTube Music's own search for songs: yt-dlp's version of it leaves out who made them.
    private static func songs(_ q: String) async throws -> [Found] {
        var r = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false")!, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        r.httpBody =
            JSON.object([
                "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20250101.01.00", "hl": "en"]], "query": .string(q),
                "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D",
            ]).data
        let (d, a) = try await URLSession.shared.data(for: r)
        guard (a as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return parse(d)
    }
    /// One row per song: its name, then "Artist • Album • 3:20".
    static func parse(_ d: Data) -> [Found] {
        guard let j = try? JSONSerialization.jsonObject(with: d) else { return [] }
        var rows: [[String: Any]] = []
        func walk(_ n: Any) {
            if let o = n as? [String: Any] {
                if let r = o["musicResponsiveListItemRenderer"] as? [String: Any] { rows.append(r) } else { o.values.forEach(walk) }
            } else if let l = n as? [Any] {
                l.forEach(walk)
            }
        }
        walk(j)
        return rows.compactMap { r in
            guard let id = (r["playlistItemData"] as? [String: Any])?["videoId"] as? String, let c = r["flexColumns"] as? [[String: Any]],
                c.count > 1
            else { return nil }
            let t = c.map {
                (($0["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any])?["runs"]
                    as? [[String: Any]] ?? []
            }.map { $0.compactMap { $0["text"] as? String }.joined() }
            let p = t[1].components(separatedBy: " • ")
            let n = (p.last ?? "").split(separator: ":").map { Int($0) }
            let sec = n.count > 1 && !n.contains(nil) ? Double(n.reduce(0) { $0 * 60 + $1! }) : nil
            return t[0].isEmpty
                ? nil : Found(id: id, title: t[0], artist: p.count > 1 || sec == nil ? p[0] : "", seconds: sec, official: true)
        }
    }
    /// What a link points to, or nil when it isn't one. Only sites made for music, so nothing can send Composr elsewhere.
    static func link(_ t: String) throws -> Found? {
        guard t.lowercased().hasPrefix("http"), let u = URL(string: t), let h = u.host?.lowercased() else { return nil }
        guard u.scheme == "https", sites.contains(where: { h == $0 || h.hasSuffix("." + $0) }) else {
            throw AssistError(
                "Links from YouTube, SoundCloud and Bandcamp work. For anything else, give the song's name or a file on this Mac.")
        }
        let j = try away {
            try run(
                ["--no-playlist", "--playlist-items", "1", "--skip-download", "--dump-single-json", "--", t], in: $0, limit: 45,
                me: h.hasSuffix("youtube.com") || h == "youtu.be")
        }
        let x = JSON.parse(j) ?? .null
        let e = x["entries"].list?.first ?? x
        guard let n = e["title"].text else { throw AssistError("There's no song behind that link.") }
        let id = h.hasSuffix("youtube.com") || h == "youtu.be" ? e["id"].text ?? t : t
        return Found(
            id: id, title: e["track"].text ?? n, artist: e["artist"].text ?? e["uploader"].text ?? "", seconds: e["duration"].number,
            official: false)
    }
    /// Fetches the sound into memory. Nothing stays on disk.
    static func fetch(_ f: Found, rate: Double = listenRate) throws -> (Stereo, cut: Bool) {
        let ff = try tool("ffmpeg")
        return try away { dir in
            _ = try run(
                [
                    "--no-playlist", "--no-progress", "--max-filesize", "80M", "-f",
                    "251/bestaudio[acodec=opus][format_id!*=drc]/140/bestaudio", "-x", "--ffmpeg-location", ff, "-o", "song.%(ext)s", "--",
                    f.link,
                ], in: dir, limit: 180, me: f.link.hasPrefix("https://www.youtube.com/"))
            guard
                let u = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first(where: {
                    // What an attempt that failed left behind isn't the song.
                    $0.lastPathComponent.hasPrefix("song.") && !["part", "ytdl", "temp"].contains($0.pathExtension)
                })
            else { throw AssistError("The song couldn't be fetched. Try another version.") }
            return try read(u, rate: rate)
        }
    }
    /// The first seven minutes at the rate the models know. Longer than that is a mix, and a lot of memory.
    static func read(_ u: URL, rate: Double = listenRate) throws -> (Stereo, cut: Bool) {
        guard let f = try? AVAudioFile(forReading: u), f.length > 0 else {
            throw AssistError("\(u.lastPathComponent) can't be read as audio.")
        }
        let from = f.processingFormat
        let most = AVAudioFramePosition(420 * from.sampleRate)
        let n = AVAudioFrameCount(min(f.length, most))
        guard let a = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: n) else { throw AssistError("\(u.lastPathComponent) is too large.") }
        try f.read(into: a, frameCount: n)
        var b = a
        if from.sampleRate != rate {
            guard let to = AVAudioFormat(standardFormatWithSampleRate: rate, channels: from.channelCount),
                let c = AVAudioConverter(from: from, to: to),
                let o = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(n) * rate / from.sampleRate) + 4096)
            else { throw AssistError("\(u.lastPathComponent) can't be read as audio.") }
            nonisolated(unsafe) var fed = false
            nonisolated(unsafe) let src = a
            var e: NSError?
            c.convert(to: o, error: &e) { _, s in
                if fed {
                    s.pointee = .endOfStream
                    return nil
                }
                fed = true
                s.pointee = .haveData
                return src
            }
            if let e { throw e }
            b = o
        }
        let m = Int(b.frameLength)
        let d = b.floatChannelData!
        func ch(_ i: Int) -> [Float] { UnsafeBufferPointer(start: d[i], count: m).map { $0.isFinite ? $0 : 0 } }
        let l = ch(0)
        return (Stereo(left: l, right: from.channelCount > 1 ? ch(1) : l), f.length > most)
    }
}

/// Songs that were listened to. Only what was heard is kept, never the recording.
public actor References {
    public static let shared = References()
    private var busy: [String: Task<Heard, Error>] = [:]
    public nonisolated static var folder: URL {
        let e = ProcessInfo.processInfo.environment["COMPOSR_HOME"].map { URL(fileURLWithPath: $0) } ?? Folders.support
        return e.appendingPathComponent("References")
    }
    nonisolated static func file(_ id: String) -> URL {
        folder.appendingPathComponent(
            String(
                id.unicodeScalars.map {
                    CharacterSet.alphanumerics.contains($0) && $0.isASCII || "-_".unicodeScalars.contains($0) ? Character($0) : "_"
                }.suffix(120)) + ".json")
    }
    nonisolated static func kept(_ id: String) -> Heard? {
        (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(Heard.self, from: $0) }.flatMap {
            $0.version == Heard.current ? $0 : nil
        }
    }

    /// Songs heard before, the latest first.
    public nonisolated static func recent(_ most: Int = 20) -> [Heard] {
        let f =
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "json" }.map {
                ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
        return f.sorted { $0.1 > $1.1 }.prefix(most).compactMap {
            (try? Data(contentsOf: $0.0)).flatMap { try? JSONDecoder().decode(Heard.self, from: $0) }
        }.filter { $0.version == Heard.current }
    }

    /// `what` is a song's name, a link, or a file on this Mac. Also says what else it could have meant.
    public func listen(to what: String, voice: Bool = false, say: @escaping @Sendable (String, Double) -> Void) async throws -> (
        heard: Heard, others: [Found]
    ) {
        do { return try await finding(what, voice, say) } catch let e as Unfetched { throw AssistError(e.message) }
    }
    private func finding(_ what: String, _ voice: Bool, _ say: @escaping @Sendable (String, Double) -> Void) async throws -> (
        heard: Heard, others: [Found]
    ) {
        let t = what.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\""))
        guard !t.isEmpty else { throw AssistError("Which song? Give its name and who made it, a link, or a file.") }
        let path = (t as NSString).expandingTildeInPath
        if path.hasPrefix("/") {
            let u = URL(fileURLWithPath: path)
            guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { throw AssistError("There's no file at \(path).") }
            let id = "file-\(u.lastPathComponent)-\(a[.size] ?? 0)-\(Int((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0))"
            return (
                try await hear(id, u.deletingPathExtension().lastPathComponent, voice) {
                    let (x, cut) = try Finder.read(u)
                    return try Hearing.hear(
                        x, title: u.deletingPathExtension().lastPathComponent, artist: "", link: nil, cut: cut, say: say)
                }, []
            )
        }
        say("Looking for the song", 0)
        if let f = try await Task.detached(operation: { try Finder.link(t) }).value { return (try await hearing(f, voice, say), []) }
        // Asked for by name again, a song that was heard before answers at once.
        let l = Self.recent(.max).filter { !voice || $0.voice != nil || !$0.sung }
        if let k = Finder.pick(l.map { ($0.title, $0.artist) }, t).map({ l[$0] }) {
            // Heard before its sound was measured: once more, if it can still be had.
            if !k.measured, let l = k.link {
                let f = Found(
                    id: l.components(separatedBy: "youtube.com/watch?v=").dropFirst().first ?? l, title: k.title, artist: k.artist,
                    seconds: k.seconds, official: false)
                return ((try? await hearing(f, voice, say)) ?? k, [])
            }
            return (k, [])
        }
        let all = try await Finder.search(t)
        guard let f = all.first, Finder.fit(f, t) > 0.3 else {
            throw AssistError("No song like \"\(t)\" was found. Check the name, or give a link.")
        }
        // Heard before, or the best match. If that one can't be had, the next that is just as surely this song. A site that wants a sign-in isn't asked again.
        let good = all.filter { Finder.fit($0, t) > max(0.3, Finder.fit(f, t) - 0.35) }
        var why: Refused?
        var failed: Unfetched?
        var closed = Set<String>()
        var left = 5
        for x in Finder.known(good, t, { Self.kept($0) != nil }).map({ [$0] }) ?? good
        where left > 0 && !closed.contains(x.site.replacingOccurrences(of: " Music", with: "")) {
            left -= 1
            do { return (try await hearing(x, voice, say), Array(all.filter { $0.id != x.id }.prefix(4))) } catch let e as Refused {
                if !e.locked { closed.insert(e.site) }
                if why == nil || !e.locked { why = e }
            } catch let e as Unfetched {
                // Twice at the same site is the site's fault. The song may lie somewhere else too.
                let site = x.site.replacingOccurrences(of: " Music", with: "")
                if failed != nil { closed.insert(site) }
                failed = failed ?? e
            }
        }
        if let why { throw why }
        if let failed { throw failed }
        throw AssistError("The song couldn't be fetched.")
    }
    /// The colour of the voice in a song. One that was heard before this was measured is fetched once more.
    public func voice(of what: String, say: @escaping @Sendable (String, Double) -> Void) async throws -> (name: String, tone: [Double]) {
        let h = try await listen(to: what, voice: true, say: say).heard
        guard let t = h.voice else { throw AssistError("There's no voice in \(h.name) to match.") }
        return (h.name, t)
    }
    /// The sound of a song, to put it into one of yours. It's listened to first, so its tempo and bars are known, and fetched once more, because the sound isn't kept.
    /// - Returns: two channels at the engine's rate, at most seven minutes.
    public func recording(of what: String, say: @escaping @Sendable (String, Double) -> Void) async throws -> (
        heard: Heard, sound: [[Float]]
    ) {
        let h = try await listen(to: what, say: say).heard
        try Task.checkCancellation()
        say("Fetching \(h.title)", 0)
        let path = (what.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\"")) as NSString).expandingTildeInPath
        let link = h.link
        // Fetching waits for another program, so it doesn't hold up everything else here.
        let x = try await Task.detached { () throws -> Stereo in
            if let link {
                let f = Found(id: link, title: h.title, artist: h.artist, seconds: h.seconds, official: false)
                do { return try Finder.fetch(f, rate: engineRate).0 } catch let e as Unfetched { throw AssistError(e.message) }
            }
            guard path.hasPrefix("/") else {
                throw AssistError("\(h.title) was a file on this Mac. Give its full path to bring it in.")
            }
            return try Finder.read(URL(fileURLWithPath: path), rate: engineRate).0
        }.value
        return (h, [x.left, x.right])
    }
    public func listen(to f: Found, say: @escaping @Sendable (String, Double) -> Void) async throws -> Heard {
        do { return try await hearing(f, false, say) } catch let e as Unfetched { throw AssistError(e.message) }
    }
    private func hearing(_ f: Found, _ voice: Bool, _ say: @escaping @Sendable (String, Double) -> Void) async throws -> Heard {
        try await hear(f.id, f.name, voice) {
            say("Fetching \(f.title)", 0)
            let (x, cut) = try Finder.fetch(f)
            return try Hearing.hear(x, title: f.title, artist: f.artist, link: f.link, cut: cut, say: say)
        }
    }
    /// One song at a time takes the graphics chip, and the same song is never listened to twice.
    private var last: Task<Heard, Error>?
    private func hear(_ id: String, _ name: String, _ voice: Bool, _ f: @escaping @Sendable () throws -> Heard) async throws -> Heard {
        let old = Self.kept(id).flatMap { !voice || $0.voice != nil || !$0.sung ? $0 : nil }
        if let old, old.measured { return old }
        if let b = busy[id] { return try await b.value }
        guard Models.ready else {
            if let old { return old }
            throw Models.missing
        }
        let before = last
        let t = Task.detached(priority: .userInitiated) {
            _ = try? await before?.value
            let h = try f()
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(h).write(to: Self.file(id), options: .atomic)
            return h
        }
        busy[id] = t
        last = t
        Self.began(id, name)
        defer {
            busy[id] = nil
            Self.ended(id)
        }
        do { return try await t.value } catch {
            // What was heard back then is better than nothing.
            if let old { return old }
            throw error
        }
    }
}
