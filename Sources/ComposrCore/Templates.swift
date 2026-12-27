import Foundation

public struct RhythmIdea: Identifiable, Sendable, Hashable {
    public var name: String, category: String, pattern: String, grid: Double
    public var id: String { category + name }
    public func make() -> Rhythm { Rhythm(name: name, pattern: pattern, grid: grid)! }
}

public enum RhythmLibrary {
    static func r(_ c: String, _ n: String, _ p: String, _ g: Double = 0.25) -> RhythmIdea {
        RhythmIdea(name: n, category: c, pattern: p, grid: g)
    }
    static let t = 1.0 / 3
    public static let all: [RhythmIdea] = [
        r("Pulse", "Whole", "x...............", 0.25), r("Pulse", "Halves", "x.......x......."), r("Pulse", "Quarters", "x...x...x...x..."),
        r("Pulse", "Eighths", "X.x.x.x.X.x.x.x."), r("Pulse", "Sixteenths", "XoxoxoxoXoxoxoxo"),
        r("Pulse", "Off-beats", "..x...x...x...x."), r("Pulse", "Triplets", "Xoo xoo xoo xoo", t),
        r("Pulse", "Shuffle", "X.x X.x X.x X.x", t), r("Pulse", "Dotted eighths", "x..x..x..x..x..x..x..x..x..x..x."),
        r("Pulse", "Gallop", "X.xxX.xxX.xxX.xx"), r("Pulse", "Backbeat", "....X.......X..."),
        r("Syncopated", "Tresillo", "x..x..x."), r("Syncopated", "Son clave 3-2", "x..x..x...x.x..."),
        r("Syncopated", "Rumba clave", "x..x...x..x.x..."), r("Syncopated", "Bossa clave", "x..x..x...x..x.."),
        r("Syncopated", "Charleston", "X.....x........."),
        r("Syncopated", "Push four", "x..x..x.x..x..x."), r("Syncopated", "And of four", "x.....x...x...x."),
        r("Syncopated", "Reggaeton", "x..x..x.x..x..x."), r("Syncopated", "Afrobeat keys", "x..x.x..x..x.x.."),
        r("Syncopated", "House stabs", "..x..x....x..x.."),
        r("Syncopated", "Funk 16ths", "X..x.ox..x.xo.x."), r("Syncopated", "Reggae skank", "....x.......x..."),
        r("Syncopated", "Dub skank", "..x...x...x...x."), r("Syncopated", "Neo-soul lag", "x......x..x....."),
        r("Syncopated", "Montuno", "x.xx.x.xx.xx.x.x"), r("Syncopated", "Trance gate", "x.xxx.x.x.xxx.xx"),
        r("Kick", "Four on the floor", "X...X...X...X..."), r("Kick", "Rock", "X.......X.x....."),
        r("Kick", "Boom bap", "X..x......X....."), r("Kick", "Trap", "X.....x...x....."), r("Kick", "Drill", "X..x..x....X...."),
        r("Kick", "Dembow", "X...x...X...x..."), r("Kick", "Half-time", "X.........x....."),
        r("Kick", "DnB", "X.........X....."), r("Kick", "Funk", "X..x..x...x..x.."), r("Kick", "Neo-soul", "X......x..x....."),
        r("Kick", "Samba", "X..xX..xX..xX..x"), r("Kick", "Garage", "X.........x..x.."), r("Kick", "Afrobeats", "X..x...x..x....."),
        r("Snare", "Backbeat", "....X.......X..."), r("Snare", "Half-time", "........X......."), r("Snare", "Ghosted", "....X..o.o..X..o"),
        r("Snare", "Dembow", "...x..x....x..x."), r("Snare", "Drill", "......X.......X."), r("Snare", "DnB break", "....X..o.o..X..."),
        r("Snare", "Train", "ooXoooXoooXoooXo"), r("Snare", "Build", "x...x...x.x.xxxx"),
        r("Hats", "Eighths", "X.o.x.o.X.o.x.o."), r("Hats", "Sixteenths", "XoxoXoxoXoxoXoxo"),
        r("Hats", "Off-beat open", "..x...x...x...x."), r("Hats", "Trap rolls", "x.x.x.x3x.x.x.4."),
        r("Hats", "Drill triplets", "x..x..x.x..x..3."), r("Hats", "Swing ride", "X..X.xX..X.x", t),
        r("Hats", "Shaker", "oxXxoxXxoxXxoxXx"), r("Hats", "Loose", "x.x.x.?.x.x.?.x?"), r("Hats", "Garage", "..x..?x...x..xx."),
        r("Bass", "Root pulse", "x.x.x.x.x.x.x.x."), r("Bass", "Octave disco", "x.x.x.x.x.x.x.x."),
        r("Bass", "Trap 808", "x-----x---x-----"), r("Bass", "Walking", "x...x...x...x..."), r("Bass", "Funk", "X..x..o.x.x..o.."),
        r("Bass", "House off-beat", "..x...x...x...x."), r("Bass", "Motown", "x..xx.x.x..xx.x."), r("Bass", "Dub", "x-----..x-x-...."),
        r("Bass", "Reese long", "x---------x-----"), r("Bass", "Son tumbao", "......x.....x..."),
        r("Melody", "Call", "x.x.x..x........"), r("Melody", "Answer", "........x.x..x.."), r("Melody", "Long–short", "x-----x.x-----x."),
        r("Melody", "Syncopated line", "x..x..x...x.x..."), r("Melody", "Pickup", "............x.x."),
        r("Melody", "Triplet flow", "xxx x.x xxx x..", t), r("Melody", "Ballad", "x-----x-x-------"),
        r("Melody", "Arp up", "xxxxxxxxxxxxxxxx"),
        r("3/4", "Waltz", "X...x...x...", 0.25), r("3/4", "Waltz bass", "X..........."), r("3/4", "Waltz chords", "....x...x..."),
        r("6/8", "Ballad 6/8", "X.o.o.x.o.o."), r("6/8", "Afro 12/8 bell", "x.x.xx.x.x.x", t),
    ]
    public static let categories: [String] = {
        var o: [String] = []
        for x in all where !o.contains(x.category) { o.append(x.category) }
        return o
    }()
    public static func named(_ n: String, _ c: String) -> RhythmIdea? { all.first { $0.name == n && $0.category == c } }
}

public enum FeelLibrary {
    public static let all: [Feel] = [
        Feel(id: "straight", name: "Straight"), Feel(id: "played", name: "As played", tighten: 0),
        Feel(id: "natural", name: "Natural", tighten: 0.7, human: 5, humanVelocity: 0.08),
        Feel(id: "swing16l", name: "Light 16th swing", swing: 55),
        Feel(id: "swing16", name: "MPC swing", swing: 60, human: 2, humanVelocity: 0.05),
        Feel(id: "swing16h", name: "Heavy 16th swing", swing: 66),
        Feel(id: "swing8", name: "Jazz swing", grid: 0.5, swing: 66.7, swingGrid: 0.5, human: 5, humanVelocity: 0.1),
        Feel(id: "shuffle8", name: "Light shuffle", swing: 58, swingGrid: 0.5),
        Feel(id: "laidback", name: "Laid back", push: 16, human: 4, humanVelocity: 0.06),
        Feel(
            id: "drunk", name: "Off-kilter", swing: 57, push: 10, human: 14, humanVelocity: 0.12,
            groove: [0, 0.08, -0.04, 0.12, 0.05, 0.02, -0.06, 0.1]),
        Feel(id: "pushed", name: "Pushed", push: -10, human: 3),
        Feel(
            id: "live", name: "Live band", tighten: 0.8, swing: 51.5, push: 2, human: 8, humanVelocity: 0.12,
            accents: [1.05, 0.88, 0.96, 0.86]),
        Feel(id: "garage", name: "Garage shuffle", swing: 62, accents: [1, 0.8, 0.95, 0.85]),
        Feel(id: "triplet", name: "Triplet grid", grid: 1.0 / 3),
    ]
}

// MARK: - Starting points

public struct Starter: Identifiable, Sendable {
    public struct Voice: Sendable {
        var name: String, preset: String, drums: [(Int, String, String)] = [], source: NoteSource = .written, notes = "", rhythm = "",
            grid = 0.25
        var art = Articulation(.legato), center = 60, chorusOnly = false, volume = 0.0, pan = 0.0, space = -60.0, echo = -60.0,
            feel: String?, follow = Follow.line, duck = false
    }
    public var name: String, tempo: Double, key: String, chords: String, chorus: String?, feel: String, bars: Int, top = 4
    var voices: [Voice]
    public var id: String { name }

    static func d(_ kit: String, _ l: [(Int, String, String)], _ feel: String? = nil, _ grid: Double = 0.25) -> Voice {
        Voice(name: "Drums", preset: kit, drums: l, grid: grid, volume: -3, space: -24, feel: feel)
    }
    static func v(
        _ n: String, _ p: String, _ s: NoteSource, _ r: String, _ a: Articulation.Style = .legato, _ c: Int = 60, vol: Double = -6,
        space: Double = -16, echo: Double = -60, grid: Double = 0.25, chorusOnly: Bool = false, pan: Double = 0, amount: Double = 0.4,
        duck: Bool = false, feel: String? = nil
    ) -> Voice {
        Voice(
            name: n, preset: p, source: s, rhythm: r, grid: grid, art: Articulation(a, amount: amount), center: c, chorusOnly: chorusOnly,
            volume: vol, pan: pan, space: space, echo: echo, feel: feel, duck: duck)
    }
    static func m(
        _ n: String, _ p: String, _ notes: String, _ r: String, _ a: Articulation.Style = .legato, vol: Double = -7, space: Double = -14,
        echo: Double = -18, grid: Double = 0.25, chorusOnly: Bool = true, pan: Double = 0
    ) -> Voice {
        Voice(
            name: n, preset: p, notes: notes, rhythm: r, grid: grid, art: Articulation(a), chorusOnly: chorusOnly, volume: vol, pan: pan,
            space: space, echo: echo)
    }

    public static let all: [Starter] = [
        Starter(name: "Empty", tempo: 100, key: "C minor", chords: "", chorus: nil, feel: "straight", bars: 4, voices: []),
        Starter(
            name: "Boom bap", tempo: 88, key: "D minor", chords: "Dm9 | Gm9 | Bbmaj7 | A7#5", chorus: nil, feel: "swing16", bars: 4,
            voices: [
                d("Boom Bap Kit", [(36, "Kick", "X..x......X..x.."), (38, "Snare", "....X..o....X..."), (42, "Hats", "X.x.x.x.X.x.x.xo")]),
                v("Bass", "Upright Bass", .root, "x-----x...x-x...", .legato, 38, vol: -3, space: -60),
                v("Keys", "Suitcase EP", .chords(.rootless), "x......x..x.....", .ring, 60),
                m("Horn", "Muted Trumpet", "a4 c5 d5 a4 g4 f4 . d4", "x.x.x..x..x....."),
            ]),
        Starter(
            name: "Trap", tempo: 142, key: "F# minor", chords: "F#m | F#m | D | C#7", chorus: nil, feel: "straight", bars: 4,
            voices: [
                d(
                    "Trap Kit",
                    [
                        (36, "Kick", "X.....x...x....."), (38, "Snare", "........X......."), (39, "Clap", "........X......."),
                        (42, "Hats", "x.x.x.x3x.x.x.4."), (46, "Open hat", "..............x."),
                    ]), v("808", "808 Sub", .root, "x-----x---x-----", .cut, 30, vol: -2, space: -60),
                v("Bells", "Frozen Bells", .arp(.upDown, octaves: 1), "x..x..x...x.x...", .ring, 66, vol: -9, echo: -16),
                m("Lead", "Pan Flute", "c#5 a4 f#4 . c#5 d5 c#5 a4", "x..x..x...x.x..."),
                v("Choir", "Dark Monks", .chords(.triad), "x...............", .legato, 54, vol: -14, chorusOnly: true),
            ]),
        Starter(
            name: "Lo-fi", tempo: 78, key: "C major", chords: "Fmaj9 | Em7 | Dm9 | Cmaj9", chorus: nil, feel: "drunk", bars: 4,
            voices: [
                d("Lo-fi Kit", [(36, "Kick", "X......x..x....."), (38, "Snare", "....X.......X..."), (42, "Hats", "x.x.x.x.x.x.x.x.")]),
                v("Bass", "Muted Bass", .root, "x......x..x.....", .legato, 40, vol: -4, space: -60),
                v("Piano", "Lo-fi Piano", .chords(.rootless), "x......x........", .ring, 62, vol: -5),
                m("Vibes", "Vibraphone", "g4 a4 c5 e5 d5 . a4 g4", "x..x..x...x.x...", .ring),
                m("Texture", "Vinyl Noise", "c4", "x...............", vol: -20, space: -60, echo: -60, chorusOnly: false),
            ]),
        Starter(
            name: "House", tempo: 124, key: "A minor", chords: "Am7 | Em7 | Fmaj7 | Dm7", chorus: nil, feel: "straight", bars: 4,
            voices: [
                d(
                    "909 Kit",
                    [
                        (36, "Kick", "X...X...X...X..."), (39, "Clap", "....X.......X..."), (46, "Open hat", "..x...x...x...x."),
                        (42, "Hats", "xoxoxoxoxoxoxoxo"),
                    ]), v("Bass", "Pluck Bass", .root, "..x..xx...x..xx.", .short, 33, vol: -3, space: -60, amount: 0.7, duck: true),
                v("Piano", "House Piano Stack", .chords(.close), "x..x..x...x.x...", .short, 60, vol: -5, echo: -24),
                v("Pad", "Warm Analog Pad", .chords(.open), "x...............", .legato, 55, vol: -13, chorusOnly: true, duck: true),
                m("Lead", "Vocal Chop", "e5 a5 g5 e5 . d5 e5", "x..x..x...x.x...", .short),
            ]),
        Starter(
            name: "Techno", tempo: 134, key: "F minor", chords: "Fm", chorus: nil, feel: "straight", bars: 4,
            voices: [
                d(
                    "Techno Kit",
                    [
                        (36, "Kick", "X...X...X...X..."), (46, "Open hat", "..x...x...x...x."), (42, "Hats", "xoxxxoxxxoxxxoxx"),
                        (39, "Clap", "............X..."),
                    ]), v("Rumble", "Techno Rumble", .root, ".xxx.xxx.xxx.xxx", .legato, 29, vol: -7, space: -60, duck: true),
                v("Stab", "Techno Stab", .chords(.close), "...x......x.....", .ring, 60, vol: -9, echo: -12),
                m("Acid", "Acid Bass", "f2 f2 f3 ab2 f2 c3 f2 eb3", "xxxxxxxxxxxxxxxx", .short, vol: -11, chorusOnly: true),
            ]),
        Starter(
            name: "Drum & bass", tempo: 174, key: "E minor", chords: "Em9 | Cmaj7 | Am9 | Bm7", chorus: nil, feel: "straight", bars: 4,
            voices: [
                d(
                    "DnB Kit",
                    [
                        (36, "Kick", "X.........X....."), (38, "Snare", "....X..o.o..X..."), (42, "Hats", "x.x.x.x.x.x.x.xx"),
                        (51, "Ride", "x...x...x...x..."),
                    ]), v("Bass", "Reese Bass", .root, "x---------x-----", .legato, 28, vol: -5, space: -60),
                v("Pad", "Frozen Air", .chords(.open), "x...............", .legato, 60, vol: -11),
                m("Keys", "Glass Pluck", "b5 g5 e5 d5 . g5 f#5 d5", "x..x..x...x.x...", .ring),
            ]),
        Starter(
            name: "Pop", tempo: 112, key: "G major", chords: "G | D | Em | C", chorus: "C | G | D | Em", feel: "natural", bars: 4,
            voices: [
                d("Studio Kit", [(36, "Kick", "X.....x.X......."), (38, "Snare", "....X.......X..."), (42, "Hats", "X.o.x.o.X.o.x.o.")]),
                v("Bass", "Finger Bass", .root, "x.x.x.x.x.x.x.x.", .legato, 38, vol: -4, space: -60),
                v("Piano", "Bright Grand", .chords(.close), "x.....x...x.....", .ring, 60, vol: -5),
                v("Guitar", "Steel Guitar", .arp(.upDown, octaves: 1), "x.x.x.x.x.x.x.x.", .ring, 60, vol: -10, pan: 0.35),
                v("Strings", "String Ensemble", .chords(.open), "x...............", .legato, 62, vol: -13, chorusOnly: true),
                m("Melody", "Future Lead", "d5 b4 d5 e5 d5 b4 a4 g4", "x..x..x...x.x..."),
            ]),
        Starter(
            name: "Rock", tempo: 128, key: "E minor", chords: "E5 | G5 | D5 | A5", chorus: "C5 | G5 | D5 | E5", feel: "live", bars: 4,
            voices: [
                d("Rock Kit", [(36, "Kick", "X.......X.x....."), (38, "Snare", "....X.......X..."), (42, "Hats", "X.x.X.x.X.x.X.x.")]),
                v("Bass", "Pick Bass", .root, "x.x.x.x.x.x.x.x.", .legato, 33, vol: -4, space: -60),
                v("Rhythm guitar", "Crunch Guitar", .chords(.power), "x..x..x.x.x.x.x.", .legato, 48, vol: -8, pan: -0.5),
                v(
                    "Rhythm guitar 2", "Metal Rhythm", .chords(.power), "x..x..x.x.x.x.x.", .legato, 48, vol: -10, chorusOnly: true,
                    pan: 0.5), m("Lead guitar", "Lead Guitar", "e5 g5 a5 b5 a5 g5 e5 d5", "x..x..x...x.x..."),
            ]),
        Starter(
            name: "Neo-soul", tempo: 84, key: "Eb major", chords: "Abmaj9 | Gm7 | Fm9 | Bb13", chorus: nil, feel: "laidback", bars: 4,
            voices: [
                d("Funk Kit", [(36, "Kick", "X......x..x....."), (38, "Snare", "....X..o.o..X..o"), (42, "Hats", "X.xoX.x.XoxoX.x.")]),
                v("Bass", "Muted Bass", .root, "x..x...x..x..x..", .legato, 39, vol: -3, space: -60),
                v("EP", "Suitcase EP", .chords(.rootless), "x......x..x.....", .ring, 60, vol: -5),
                m("Guitar", "Clean Electric", "bb4 c5 eb5 g5 f5 eb5 . c5", "x..x..x...x.x...", .legato),
            ]),
        Starter(
            name: "Afrobeats", tempo: 104, key: "C# minor", chords: "C#m7 | A | E | B", chorus: nil, feel: "swing16l", bars: 4,
            voices: [
                d(
                    "Afro Kit",
                    [
                        (36, "Kick", "X..x...x..x....."), (38, "Rim", "...x..x....x..x."), (70, "Shaker", "oxXxoxXxoxXxoxXx"),
                        (45, "Conga", "x..x.x..x..x.x.."),
                    ]), v("Log drum", "Log Drum", .root, "x..x..x.x..x..x.", .cut, 37, vol: -3, space: -60),
                v("Keys", "Muted Guitar", .chords(.triad), "x..x.x..x..x.x..", .short, 61, vol: -7),
                m("Flute", "Flute", "g#4 b4 c#5 e5 c#5 b4 . g#4", "x..x..x...x.x..."),
            ]),
        Starter(
            name: "Reggaeton", tempo: 94, key: "B minor", chords: "Bm | G | D | A", chorus: nil, feel: "straight", bars: 4,
            voices: [
                d(
                    "Latin Percussion",
                    [(36, "Kick", "X...X...X...X..."), (38, "Snare", "...x..x....x..x."), (70, "Shaker", "oxXxoxXxoxXxoxXx")]),
                v("Bass", "Pure Sub", .root, "x..x..x.x..x..x.", .short, 35, vol: -2, space: -60, amount: 0.8),
                v("Pluck", "Tropical Pluck", .arp(.up, octaves: 2), "x..x..x.x..x..x.", .ring, 59, vol: -7, echo: -18),
                m("Lead", "Nylon Guitar", "f#4 b4 d5 c#5 b4 a4 . f#4", "x..x..x...x.x...", .ring),
            ]),
        Starter(
            name: "Synthwave", tempo: 100, key: "A minor", chords: "Am | F | C | G", chorus: nil, feel: "straight", bars: 4,
            voices: [
                d(
                    "Synthwave Kit",
                    [(36, "Kick", "X...X...X...X..."), (38, "Snare", "....X.......X..."), (42, "Hats", "x.x.x.x.x.x.x.x.")]),
                v("Bass", "Analog Bass", .root, "xxxxxxxxxxxxxxxx", .short, 33, vol: -5, space: -60, amount: 0.7),
                v("Pad", "Juno Chorus Pad", .chords(.open), "x...............", .legato, 57, vol: -10),
                v("Arp", "Analog Pluck", .arp(.up, octaves: 2), "x.x.x.x.x.x.x.x.", .ring, 60, vol: -11, echo: -14, pan: 0.2),
                m("Lead", "Saw Lead", "e5 a5 g5 e5 c5 d5 e5 g5", "x-----x-x-----x-"),
            ]),
        Starter(
            name: "Jazz trio", tempo: 132, key: "Bb major", chords: "Cm7 | F7 | Bbmaj7 | G7", chorus: nil, feel: "swing8", bars: 4,
            voices: [
                d(
                    "Jazz Kit", [(51, "Ride", "X..X.xX..X.x"), (44, "Pedal hat", "...x.....x.."), (36, "Kick", "o..o..o..o..")],
                    "straight12", 1.0 / 3),
                m(
                    "Bass", "Upright Bass", "1 3 5 3 1 5 3 2", "x...x...x...x...", .legato, vol: -3, space: -30, echo: -60,
                    chorusOnly: false), v("Piano", "Grand Piano", .chords(.rootless), "x.....x.........", .ring, 60, vol: -5),
                m("Sax", "Tenor Sax", "g4 bb4 d5 c5 bb4 a4 f4 . g4", "x.x.x.x...x.x.x."),
            ]),
        Starter(
            name: "Cinematic", tempo: 90, key: "D minor", chords: "Dm | Bb | F | C", chorus: nil, feel: "natural", bars: 4,
            voices: [
                d(
                    "Cinematic Drums",
                    [
                        (36, "Taiko", "X.....x.X......."), (38, "High taiko", "............x.xx"),
                        (55, "Impact", "X..............................................................."),
                    ]), v("Low strings", "Cellos", .root, "x.x.x.x.x.x.x.x.", .short, 38, vol: -5),
                v("Ostinato", "Spiccato Strings", .arp(.upDown, octaves: 1), "XxxXxxXxXxxXxxXx", .short, 62, vol: -6),
                v("Horns", "French Horns", .chords(.triad), "x...............", .legato, 53, vol: -7, chorusOnly: true),
                m("Theme", "Violins", "a5 d6 c6 a5 f5 g5 a5 .", "x-------x-------"),
                v("Choir", "Choir Ahh", .chords(.open), "x...............", .legato, 60, vol: -12, chorusOnly: true),
            ]),
        Starter(
            name: "Piano ballad", tempo: 70, key: "F major", chords: "F | C/E | Dm | Bb", chorus: "Bb | F/A | Gm | C", feel: "natural",
            bars: 4,
            voices: [
                v("Piano left", "Grand Piano", .root, "x.......x.......", .ring, 43, vol: -4, space: -14),
                v("Piano right", "Grand Piano", .arp(.upDown, octaves: 1), "x.x.x.x.x.x.x.x.", .ring, 62, vol: -6, space: -14),
                v("Strings", "Soft Strings", .chords(.open), "x...............", .legato, 60, vol: -12, chorusOnly: true),
                m("Melody", "Solo Cello", "c4 f4 g4 a4 g4 f4 d4 .", "x-----x-x-------"),
            ]),
        Starter(
            name: "Waltz", tempo: 150, key: "G major", chords: "G | Em | Am | D7", chorus: nil, feel: "natural", bars: 4, top: 3,
            voices: [
                v("Bass", "Upright Bass", .root, "x...........", .legato, 38, vol: -3, space: -30),
                v("Accordion", "Accordion", .chords(.close), "....x...x...", .short, 62, vol: -8),
                m("Melody", "Solo Violin", "d5 b4 g4 a4 b4 d5", "x.......x...", chorusOnly: false),
            ]),
    ]

    public func song(named n: String? = nil) -> Song {
        var s = Song(name: n ?? (name == "Empty" ? "Untitled" : name), tempo: tempo, key: Key.parse(key) ?? Key(0, .minor))
        s.meterTop = top
        s.feels = FeelLibrary.all + [Feel(id: "straight12", name: "Straight triplets", grid: 1.0 / 3)]
        let reverb = Track(
            id: "reverb", name: "Reverb", kind: .bus, color: 8, effects: [EffectSlot("reverb", ["type": 1, "decay": 2.2, "mix": 1])],
            volume: 0)
        let echo = Track(
            id: "echo", name: "Echo", kind: .bus, color: 9, effects: [EffectSlot("delay", ["time": 7, "feedback": 0.42, "mix": 1])],
            volume: 0)
        let master = Track(
            id: Song.masterID, name: "Master", kind: .master, color: 10,
            effects: [
                EffectSlot("eq"), EffectSlot("comp", ["threshold": -14, "ratio": 1.8, "attack": 0.03, "release": 0.2, "makeup": 1]),
                EffectSlot("limiter", ["gain": 2, "ceiling": -1, "tp": 1]),
            ])
        var verse = Section(name: "Verse", bars: bars, color: 0)
        var hook = Section(name: "Chorus", bars: bars, color: 1)
        verse.chords = Progression.parse(chords, barLength: s.barLength) ?? []
        hook.chords = chorus.flatMap { Progression.parse($0, barLength: s.barLength) } ?? verse.chords
        func rhythm(_ n: String, _ p: String, _ g: Double) -> ID {
            let r = Rhythm(name: n, pattern: p, grid: g)!
            if let same = s.rhythms.first(where: { $0.pattern == r.pattern && $0.length == r.length && $0.grid == r.grid }) {
                return same.id
            }
            s.rhythms.append(r)
            return r.id
        }
        let drumID = newID()
        for (i, v) in voices.enumerated() {
            let id = v.drums.isEmpty ? newID() : drumID
            var t = Track(
                id: id, name: v.name, kind: v.drums.isEmpty ? .instrument : .drums, color: i, sound: Sound(preset: v.preset),
                volume: StarterLevels.db[name + "/" + v.name] ?? v.volume, pan: v.pan, sends: [:])
            if v.space > -59 { t.sends["reverb"] = v.space }
            if v.echo > -59 { t.sends["echo"] = v.echo }
            if v.duck {
                t.effects = [
                    EffectSlot("comp", ["threshold": -22, "ratio": 5, "attack": 0.002, "release": 0.14, "scLP": 130], sidechain: drumID)
                ]
            }
            s.tracks.append(t)
            var part = Part(feel: v.feel ?? feel)
            if !v.drums.isEmpty {
                part.lanes = v.drums.map {
                    Lane(
                        name: $0.1, steps: [NoteStep([$0.0])], rhythm: rhythm("\(name) \($0.1.lowercased())", $0.2, v.grid),
                        articulation: Articulation(.ring), follow: .off)
                }
            } else {
                var steps: [NoteStep] = []
                if !v.notes.isEmpty,
                    case .success(let x) = NoteText.parse(v.notes, chord: verse.chords.first?.chord, start: v.name == "Bass" ? 38 : 67)
                {
                    steps = x
                }
                part.lanes = [
                    Lane(
                        name: v.name, source: v.source, steps: steps, rhythm: rhythm("\(name) \(v.name.lowercased())", v.rhythm, v.grid),
                        articulation: v.art, follow: v.follow, center: v.center)
                ]
            }
            if !v.chorusOnly { verse.parts[id] = part }
            hook.parts[id] = part
        }
        s.tracks += [reverb, echo, master]
        s.sections = voices.isEmpty ? [Section(name: "Section A", bars: bars)] : [verse, hook]
        if voices.isEmpty {
            s.arrangement = [SectionUse(section: s.sections[0].id)]
        } else {
            var intro = Variation()
            intro.name = "Intro"
            if let b = verse.parts[drumID] {
                var m = b
                m.muted = true
                intro.setPart(drumID, base: b, edited: m)
            }
            s.arrangement = [
                SectionUse(section: verse.id, variation: intro), SectionUse(section: verse.id), SectionUse(section: hook.id),
                SectionUse(section: verse.id), SectionUse(section: hook.id), SectionUse(section: hook.id),
            ]
        }
        return s
    }
}
