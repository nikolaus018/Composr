import ComposrCore
import ComposrEngine
import Foundation
import Testing

@testable import ComposrAssist
@testable import ComposrReference

/// Listening is checked against music whose notes are known, because Composr played it.
@Suite struct ReferenceTests {
    static let bass = "1:1 B1 1.5, 1:3.5 B1 1, 2:1 G1 1.5, 2:3.5 G1 1, 3:1 D2 1.5, 3:3.5 D2 1, 4:1 A1 1.5, 4:3.5 A1 1"
    static let guitar = "1:1 [B2 F#3 D4] 3.5, 2:1 [G2 D3 B3] 3.5, 3:1 [D3 A3 F#4] 3.5, 4:1 [A2 E3 C#4] 3.5"
    static func song(_ rounds: Int = 1) throws -> Song {
        var s = Song(name: "known", tempo: 130, key: Key(11, .minor))
        s.tracks = [
            Track(id: "d", name: "Drums", kind: .drums, sound: Sound(preset: "Trap Kit")),
            Track(id: "b", name: "808", kind: .instrument, sound: Sound(preset: "808 Sub")),
            Track(id: "g", name: "Keys", kind: .instrument, sound: Sound(preset: "Grand Piano")),
            Track(id: Song.masterID, name: "Master", kind: .master),
        ]
        s.sections = [Section(name: "Loop", bars: 4)]
        s.arrangement = (0..<rounds).map { _ in SectionUse(section: s.sections[0].id) }
        let ops: [JSON] = [
            [
                "op": "drums", "track": "Drums", "pattern": "Loop",
                "lines": ["Kick": "X.........X.....", "Snare": "........X.......", "Closed hat": "x.x.x.x.x.x.x.x."],
            ], ["op": "notes", "track": "808", "pattern": "Loop", "notes": .string(bass)],
            ["op": "notes", "track": "Keys", "pattern": "Loop", "notes": .string(guitar)],
        ]
        _ = try Changes.apply(ops, to: &s, Focus(), store: AudioStore())
        return s
    }
    static func sound(_ s: Song, _ only: ID? = nil) -> [Float] {
        let x = Exporter.render(s, store: AudioStore(), stem: only, tail: 0.5)
        return at44(zip(x[0], x[1]).map { ($0 + $1) / 2 })
    }
    /// From the engine's rate to the one songs are listened to at.
    static func at44(_ x: [Float]) -> [Float] {
        let k = engineRate / listenRate
        return (0..<Int(Double(x.count) / k) - 1).map { i in
            let p = Double(i) * k
            let a = Int(p)
            let f = Float(p - Double(a))
            return x[a] * (1 - f) + x[min(x.count - 1, a + 1)] * f
        }
    }
    static func grid(_ seconds: Double) -> BeatGrid {
        BeatGrid(
            beats: (0..<Int(seconds * 130 / 60)).map { Double($0) * 60 / 130 },
            firsts: (0..<Int(seconds * 130 / 240)).map { Double($0) * 240 / 130 }, hits: [], seconds: seconds)!
    }

    @Test func hearsDrums() throws {
        let h = Hearing.hits(Self.sound(try Self.song(2), "d")).0
        let step = 60 / 130.0 / 4
        func at(_ d: Heard.Drum) -> [Int] { h.filter { $0.drum == d }.map { Int(($0.t / step).rounded()) } }
        #expect(at(.kick) == (0..<8).flatMap { [$0 * 16, $0 * 16 + 10] })
        #expect(at(.snare) == (0..<8).map { $0 * 16 + 8 })
        #expect(Set(at(.hat)).isSuperset(of: Set((0..<8).flatMap { b in [2, 4, 6, 12, 14].map { b * 16 + $0 } })))
    }
    @Test func hearsBass() throws {
        let t = Hearing.line(Self.sound(try Self.song(), "b"), low: 27, high: 420, cents: 0).tones
        let want = try Notation.notes(Self.bass, lane: "", bar: 4, length: 16)
        #expect(t.map(\.pitch) == want.map(\.pitch))
        for (a, b) in zip(t, want) { #expect(abs(a.t * 130 / 60 - b.time) < 0.12) }
    }
    @Test func hearsChords() throws {
        let t = Hearing.chords(Self.sound(try Self.song(), "g"), cents: 0)
        let want = try Notation.notes(Self.guitar, lane: "", bar: 4, length: 16)
        for w in want {
            #expect(t.contains { $0.pitch == w.pitch && abs($0.t * 130 / 60 - w.time) < 0.2 }, "\(Pitch.name(w.pitch)) at \(w.time)")
        }
    }
    static func every(_ step: Double, _ n: Int) -> [Double] { (0..<n).map { Double($0) * step } }
    static func beat(_ step: Double, _ n: Int, bar: Double, hits: [Double]) throws -> BeatGrid {
        let end = step * Double(n)
        return try #require(BeatGrid(beats: every(step, n), firsts: every(bar, Int(end / bar)), hits: hits, seconds: end))
    }
    /// A tracker that counts three beats to a bar of four is overruled by the drums, and one that's right is left alone.
    @Test func drumsSettleTheBeat() throws {
        let bar = 240 / 130.0
        var hits: [Double] = []
        for t in Self.every(bar, 40) { for part in [0, 0.5, 0.625] { hits.append(t + part * bar) } }
        let odd = try Self.beat(bar / 3, 120, bar: bar, hits: hits)
        #expect(odd.meter == 4)
        #expect(odd.steady)
        #expect(abs(odd.tempo - 65) < 0.05 || abs(odd.tempo - 130) < 0.1, "\(odd.tempo)")
        let good = try Self.beat(bar / 4, 160, bar: bar, hits: hits)
        #expect(good.meter == 4)
        #expect(abs(good.tempo - 130) < 0.05)
        let waltz = try Self.beat(0.5, 120, bar: 1.5, hits: Self.every(0.5, 120))
        #expect(waltz.meter == 3)
        #expect(abs(waltz.tempo - 120) < 0.05)
        // A quarter-note kick fits many grids. The tracker's is kept.
        let house = try Self.beat(0.5, 160, bar: 2, hits: Self.every(0.5, 160))
        #expect(house.meter == 4)
        #expect(abs(house.tempo - 120) < 0.05)
    }
    @Test func picksTheRightUpload() {
        func f(_ t: String, _ a: String, _ s: Double, _ o: Bool = false) -> Double {
            Finder.fit(Found(id: "x", title: t, artist: a, seconds: s, official: o), "shook ones part ii mobb deep")
        }
        let real = f("Shook Ones, Part II", "Mobb Deep", 325, true)
        #expect(
            real > f("Shook Ones Part II (Live)", "Mobb Deep", 325) && real > f("Shook Ones Part II slowed reverb", "someone", 380)
                && real > f("Shook Ones, Part II", "Mobb Deep", 30))
        #expect(f("Another Song", "Nobody", 200) < 0.3)
    }
    /// "Boss Orange" came back as "Boss Green", because that one had been heard before.
    @Test func aSongHeardBeforeIsntTakenForAnother() {
        func f(_ i: String, _ t: String) -> Found { Found(id: i, title: t, artist: "Pashanim", seconds: 100, official: true) }
        let l = [f("o", "Boss Orange (Bonus)"), f("g", "Boss Green"), f("o2", "Boss Orange Audio")]
        #expect(Finder.known(l, "Boss Orange Pashanim") { $0 == "g" } == nil)
        #expect(Finder.known(l, "Boss Orange Pashanim") { $0 == "o2" }?.id == "o2")
        #expect(Finder.known(l, "Boss Green Pashanim") { $0 == "g" }?.id == "g")
    }
    /// Asked for in the words people use, a stored song answers without the internet. One of the same name by somebody else doesn't.
    @Test func findsAStoredSongByItsName() {
        let l = [
            ("Preis stimmt", "Bonez MC & RAF Camora"), ("Palmen aus Plastik", "Bonez MC & RAF Camora"), ("Palmen", "Lyno Nine8"),
            ("Bonez MC & Raf Camora - 500 PS (Official Audio)", "ZNK Entertainment"), ("Awful Things (feat. Lil Tracy)", "Lil Peep"),
            ("Boss Green", "Pashanim"), ("mysong2", ""), ("Grüne Augen lügen nicht", "JEREMIAS"),
        ]
        func at(_ q: String) -> Int? { Finder.pick(l, q) }
        for q in [
            "Preis stimmt raf", "preis stimmt", "Preis Stimmt bonezmc", "\"Preis Stimmt\" from raf camora and bonezmc",
            "Preis stimmt by Bonez MC & RAF Camora", "stimmt raf",
        ] { #expect(at(q) == 0, "\(q)") }
        #expect(at("Palmen") == 2 && at("Palmen aus Plastik") == 1 && at("Palmen Lyno Nine8") == 2)
        #expect(at("500 PS Bonez MC") == 3 && at("awful things lil peep") == 4 && at("mysong2") == 6)
        #expect(at("grune augen lugen nicht jeremias") == 7)
        for q in ["Boss Orange Pashanim", "Preis stimmt Helene Fischer", "Palmen Rin", "Pashanim", "", "?"] {
            #expect(at(q) == nil, "\(q)")
        }
    }
    /// Models translated for older versions go, the ones of this version stay.
    @Test func oldModelsDontPileUp() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("caches-\(UUID())")
        defer { try? FileManager.default.removeItem(at: d) }
        let old = d.appendingPathComponent("com.apple.e5rt.e5bundlecache/26C62/old")
        func fill() throws { try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true) }
        let other = d.appendingPathComponent("else.txt")
        try fill()
        try Data().write(to: other)
        #expect(Models.clear(d, for: "5.27 1") && !FileManager.default.fileExists(atPath: old.path))
        try fill()
        #expect(!Models.clear(d, for: "5.27 1") && FileManager.default.fileExists(atPath: old.path))
        #expect(Models.clear(d, for: "5.28 1") && !FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
        // The first time ever there's nothing to clear, and no folder yet.
        #expect(Models.clear(d.appendingPathComponent("new"), for: "5.27 1"))
    }
    @Test func readsTheIdInALink() {
        for l in [
            "https://www.youtube.com/watch?v=u4uv9puUaBg", "https://youtu.be/u4uv9puUaBg?t=3",
            "https://music.youtube.com/watch?v=u4uv9puUaBg&list=x", "https://youtube.com/watch?app=desktop&v=u4uv9puUaBg",
        ] { #expect(Finder.tube(l) == "u4uv9puUaBg", "\(l)") }
        for l in ["https://notyoutube.com/watch?v=u4uv9puUaBg", "https://soundcloud.com/a/b", "https://www.youtube.com/", "x"] {
            #expect(Finder.tube(l) == nil, "\(l)")
        }
    }
    /// A sound playing the loop has to be found again among all of Composr's sounds.
    @Test func findsASoundAgain() throws {
        let notes = try Notation.notes("1:1 [E4 G4 B4] 1, 1:2.5 D5 0.5, 1:3 B4 1, 1:4 G4 0.75", lane: "", bar: 4, length: 4)
        for n in ["Grand Piano", "Nylon Guitar", "Super Saw"] {
            var s = Song(name: "x", tempo: 90, key: Key(4, .minor))
            s.tracks = [
                Track(id: "t", name: "t", kind: .instrument, sound: Sound(preset: n), effects: Library.preset(n).effects),
                Track(id: Song.masterID, name: "Master", kind: .master),
            ]
            s.sections = [Section(name: "Loop", bars: 1)]
            s.arrangement = [SectionUse(section: s.sections[0].id), SectionUse(section: s.sections[0].id)]
            _ = try Changes.apply(
                [["op": "notes", "track": "t", "notes": "1:1 [E4 G4 B4] 1, 1:2.5 D5 0.5, 1:3 B4 1, 1:4 G4 0.75"]], to: &s,
                Focus(section: s.sections[0].id))
            let t = try #require(Timbre(Exporter.render(s, store: AudioStore(), tail: 0.5)))
            let near = Alike.sounds(t, notes: notes, bars: 1, meter: 4, tempo: 90)
            #expect(near.prefix(5).contains { $0.name == n }, "\(n): \(near.map(\.name))")
        }
    }
    @Test func twoSongsInOneArentTheSong() {
        func f(_ t: String) -> Double {
            Finder.fit(Found(id: "x", title: t, artist: "someone", seconds: 200, official: false), "shape of you ed sheeran")
        }
        #expect(f("Ed Sheeran - Shape of You") > f("Ed Sheeran & Sia - Shape of You / The Greatest / Cheap Thrills") + 0.2)
        #expect(f("Ed Sheeran - Shape of You") > f("Ed Sheeran - Shape of You (Rebuild)") + 0.2)
    }
    private static func heard(_ late: Double, _ voice: [Heard.Tone] = []) -> Heard {
        let q = 60 / 130.0
        let b = (0..<128).map { Double($0) * q }
        let hits = b.map { Heard.Hit(t: $0 + late * q, drum: .kick, v: 1) }
        func part(_ l: Double, _ t: [Heard.Tone]) -> Heard.Part {
            Heard.Part(loud: l, bands: [l, l - 5, l - 10, l - 15, l - 20], width: 0.1, bright: 800, hold: -8, on: [], tones: t)
        }
        return Heard(
            title: "x", artist: "", link: nil, seconds: 128 * q, loud: -8, peak: -1, bands: [-10, -14, -18, -24, -30], width: 0.1,
            grid: BeatGrid(beats: b, firsts: stride(from: 0, to: 128, by: 4).map { b[$0] }, hits: [], seconds: 128 * q)!, cents: 0,
            hits: hits, clap: false,
            parts: ["drums": part(-12, []), "bass": part(-14, []), "other": part(-20, []), "vocals": part(-13, voice)], turns: [], glides: 0
        )
    }
    /// "Ohne mein Team" was written down with every kick on the second sixteenth.
    @Test func aSteadyKickIsTheBeat() {
        for late in [0, 0.25, -0.25] {
            let s = Score(Self.heard(late))
            #expect(s.cells.filter { $0.step % 4 == 0 }.count > 120, "\(late)")
        }
    }
    @Test func hearsWhereLinesBegin() {
        let q = 60 / 130.0
        let s = Score(
            Self.heard(
                0,
                [(8.0, 1.0), (9.25, 1.0), (13.5, 2.0), (20, 1)].map { Heard.Tone(t: $0.0 * q, end: ($0.0 + $0.1) * q, pitch: 60, v: 0.8) }))
        #expect(s.phrases == [8, 13.5, 20], "\(s.phrases)")
    }
    @Test func measuresWithoutTheVoice() {
        let t = Score(Self.heard(0)).target
        #expect(t.drums! > t.bass! && t.bass! > t.tunes! && t.drums! < 0 && abs(t.bands[0] + 9.4) < 1, "\(t)")
    }
    /// Only YouTube's cookies are kept, and only when they are a sign-in.
    @Test func keepsOnlyYouTubesSignIn() {
        func c(_ d: String, _ n: String) -> HTTPCookie {
            HTTPCookie(properties: [.domain: d, .path: "/", .name: n, .value: "v", .secure: "TRUE"])!
        }
        #expect(Login.write([c(".youtube.com", "PREF"), c(".google.com", "SAPISID")]) == nil)
        let t = Login.write([
            c(".youtube.com", "SAPISID"), c("www.youtube.com", "PREF"), c(".google.com", "SID"), c(".notyoutube.com", "SAPISID"),
        ])!
        #expect(t.hasPrefix("# Netscape") && t.contains("PREF") && !t.contains("google.com") && !t.contains("notyoutube"))
        #expect(Login.keep(t) && Login.signedIn && Login.cookies == t)
        Login.keep(nil)
        #expect(!Login.signedIn)
    }
    @Test func genericWordsDontPickTheSong() {
        func f(_ t: String, _ a: String) -> Double {
            Finder.fit(Found(id: "x", title: t, artist: a, seconds: 160, official: false), "All Night RAF Camora German rap")
        }
        #expect(
            f("RAF Camora feat. Luciano – All Night", "Dominique") > f("Up All Night – John Kang | Hip-Hop & Rap Music", "John Kang") + 0.3)
        #expect(Finder.words("Official Audio") == ["official", "audio"])
    }
    @Test func onlyFollowsMusicLinks() {
        for u in ["http://youtube.com/watch?v=1", "https://example.com/a.mp3", "https://127.0.0.1/x", "https://youtube.com.evil.net/x"] {
            #expect(throws: AssistError.self) { try Finder.link(u) }
        }
        #expect((try? Finder.link("a song")) == .some(nil))
    }
    /// The whole way, with the models, when they're on this Mac.
    @Test(.enabled(if: Models.ready)) func hearsAWholeSong() throws {
        let x = Exporter.render(try Self.song(4), store: AudioStore(), tail: 0.5)
        let h = try Hearing.hear(Stereo(left: Self.at44(x[0]), right: Self.at44(x[1])), title: "known", artist: "", link: nil, cut: false) {
            _, _ in
        }
        let s = Score(h)
        #expect(s.tempo == 130 && s.key == Key(11, .minor), "\(s.summary)")
        #expect(s.chords == "Bm | G | D | A", "\(s.chords)")
        let t = s.text
        #expect(
            t.contains("Kick: X... .... ..X. ....") || t.contains("Kick: X... .... ..x. ....") || t.contains("Kick: x... .... ..X. ....")
                || t.contains("Kick: x... .... ..x. ...."), "\(t)")
        // Kept as numbers, read back the same.
        #expect(Score(try JSONDecoder().decode(Heard.self, from: JSONEncoder().encode(h))).text == t)
        #expect(Score(h, count: 0.5).tempo == 65)
        #expect(s.exactly(1...4).contains("B1"))
        #expect(s.exactly(900...901).contains("only"))
    }
    /// YouTube gives songs to everybody and refuses them to some accounts, and others the other way round.
    @Test func theSignInIsOnlyUsedWhereItsNeeded() throws {
        var asked: [Bool] = []
        func attempt(_ signedIn: Bool, _ first: Error?, _ second: Error? = nil) throws -> String {
            asked = []
            return try Finder.attempts(signedIn: signedIn) { own in
                asked.append(own)
                if let e = own ? second : first { throw e }
                return "song"
            }
        }
        let no = Unfetched(message: "403")
        #expect(try attempt(true, nil) == "song" && asked == [false], "the account stays out of it")
        #expect(try attempt(true, Refused(site: "YouTube")) == "song" && asked == [false, true])
        #expect(try attempt(true, no) == "song" && asked == [false, true])
        #expect(throws: Refused.self) { _ = try attempt(false, Refused(site: "YouTube")) }
        #expect(asked == [false])
        #expect(throws: Refused.self) { _ = try attempt(true, Refused(site: "", locked: true)) }
        #expect(asked == [false], "copy protection isn't tried again")
        #expect(throws: Refused.self) { _ = try attempt(true, Refused(site: "YouTube"), Refused(site: "YouTube", expired: true)) }
        #expect(throws: Unfetched.self) { _ = try attempt(true, no, no) }
    }
}
