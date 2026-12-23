import Foundation

/// A part that already works: put it on a track and it plays in the song's key, over the song's chords.
public struct PartIdea: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable, CaseIterable { case drums, bass, chords, arp, melody }
    public var kind: Kind, name: String, tags: [String]
    var hits: [(Int, String, String)] = []       // drums: pad, name, pattern
    var pattern = "", tones = "", source: NoteSource = .written, style = Articulation.Style.legato, amount = 0.4, grid = 0.25
    public var feel: String?
    public var id: String { kind.rawValue + name }
    public static func == (a: PartIdea, b: PartIdea) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }

    static func d(_ n: String, _ t: [String], _ h: [(Int, String, String)], _ feel: String? = nil, _ g: Double = 0.25) -> PartIdea { PartIdea(kind: .drums, name: n, tags: t, hits: h, grid: g, feel: feel) }
    static func b(_ n: String, _ t: [String], _ p: String, _ tones: String = "1", _ s: Articulation.Style = .legato, _ a: Double = 0.4, _ g: Double = 0.25) -> PartIdea { PartIdea(kind: .bass, name: n, tags: t, pattern: p, tones: tones, style: s, amount: a, grid: g) }
    static func c(_ n: String, _ t: [String], _ p: String, _ v: Voicing, _ s: Articulation.Style, _ a: Double = 0.4, _ g: Double = 0.25) -> PartIdea { PartIdea(kind: .chords, name: n, tags: t, pattern: p, source: .chords(v), style: s, amount: a, grid: g) }
    static func a(_ n: String, _ t: [String], _ p: String, _ s: ArpStyle, _ o: Int, _ st: Articulation.Style, _ g: Double = 0.25) -> PartIdea { PartIdea(kind: .arp, name: n, tags: t, pattern: p, source: .arp(s, octaves: o), style: st, grid: g) }
    static func m(_ n: String, _ t: [String], _ p: String, _ degrees: String, _ s: Articulation.Style = .legato, _ g: Double = 0.25) -> PartIdea { PartIdea(kind: .melody, name: n, tags: t, pattern: p, tones: degrees, style: s, grid: g) }

    public static let all: [PartIdea] = [
        d("Boom bap", ["hiphop"], [(36, "Kick", "X..x......X..x.."), (38, "Snare", "....X..o....X..."), (42, "Closed hat", "X.x.x.x.X.x.x.xo")], "swing16"),
        d("Lazy lo-fi", ["lofi"], [(36, "Kick", "X......x..x....."), (38, "Snare", "....X.......X..."), (42, "Closed hat", "x.x.x.x.x.x.x.x.")], "drunk"),
        d("Trap", ["trap"], [(36, "Kick", "X.....x...x....."), (39, "Clap", "........X......."), (42, "Closed hat", "x.x.x.x3x.x.x.4."), (46, "Open hat", "..............x.")]),
        d("Trap bounce", ["trap"], [(36, "Kick", "X..x..x...x..x..X.....x...x....."), (39, "Clap", "........X...............X......."), (42, "Closed hat", "x.x.xxx.x.x3x.x.x.x.xxx.x.4.x.3.")]),
        d("Drill", ["drill"], [(36, "Kick", "X..x..x....X....X.....x..x......"), (38, "Snare", "......X.......X.......X......X.."), (42, "Closed hat", "x..x..x.x..x..3.x..x..x.x..x..x.")]),
        d("House", ["house"], [(36, "Kick", "X...X...X...X..."), (39, "Clap", "....X.......X..."), (46, "Open hat", "..x...x...x...x."), (42, "Closed hat", "xoxoxoxoxoxoxoxo")]),
        d("Deep house", ["house"], [(36, "Kick", "X...X...X...X..."), (39, "Clap", "....X.......X..."), (46, "Open hat", "..x...x...x...x."), (70, "Shaker", "oxXxoxXxoxXxoxXx"), (37, "Rim", "...x......x..x..")], "swing16l"),
        d("Techno", ["techno"], [(36, "Kick", "X...X...X...X..."), (46, "Open hat", "..x...x...x...x."), (42, "Closed hat", "xoxxxoxxxoxxxoxx")]),
        d("UK garage", ["garage"], [(36, "Kick", "X.........x..x.."), (38, "Snare", "....X.......X..."), (42, "Closed hat", "..x..xx...x..xx."), (37, "Rim", ".......x........")], "garage"),
        d("Drum & bass", ["dnb"], [(36, "Kick", "X.........X....."), (38, "Snare", "....X..o.o..X..."), (42, "Closed hat", "x.x.x.x.x.x.x.xx")]),
        d("Breakbeat", ["breaks"], [(36, "Kick", "X.X.......XX...."), (38, "Snare", "....X..o.o..X..o"), (42, "Closed hat", "x.x.x.x.x.x.x.x.")], "live"),
        d("Pop", ["pop"], [(36, "Kick", "X.....x.X......."), (38, "Snare", "....X.......X..."), (42, "Closed hat", "X.o.x.o.X.o.x.o.")], "natural"),
        d("Pop ballad", ["pop"], [(36, "Kick", "X.........x....."), (38, "Snare", "........X......."), (42, "Closed hat", "x...x...x...x...")], "natural"),
        d("Rock", ["rock"], [(36, "Kick", "X.......X.x....."), (38, "Snare", "....X.......X..."), (42, "Closed hat", "X.x.X.x.X.x.X.x.")], "live"),
        d("Driving rock", ["rock"], [(36, "Kick", "X.x...x.X.x....."), (38, "Snare", "....X.......X..."), (51, "Ride", "X.x.X.x.X.x.X.x."), (49, "Crash", "X...............................")], "live"),
        d("Punk", ["rock"], [(36, "Kick", "X...X...X...X..."), (38, "Snare", "..X...X...X...X."), (42, "Closed hat", "X.X.X.X.X.X.X.X.")], "pushed"),
        d("Half-time", ["rock", "metal"], [(36, "Kick", "X.....x...x....."), (38, "Snare", "........X......."), (49, "Crash", "X...x...x...x...")], "live"),
        d("Funk", ["funk"], [(36, "Kick", "X.x....x..x..x.."), (38, "Snare", "....X..o.o..X..o"), (42, "Closed hat", "XoxoXoxoXoxoXoxo")], "live"),
        d("Neo-soul", ["soul"], [(36, "Kick", "X......x..x....."), (38, "Snare", "....X..o.o..X..o"), (42, "Closed hat", "X.xoX.x.XoxoX.x.")], "laidback"),
        d("Disco", ["disco"], [(36, "Kick", "X...X...X...X..."), (38, "Snare", "....X.......X..."), (42, "Closed hat", "x...x...x...x..."), (46, "Open hat", "..X...X...X...X.")]),
        d("Motown", ["soul"], [(36, "Kick", "X.....x.X.x....."), (38, "Snare", "x...X...x...X..."), (54, "Tambourine", "x.x.X.x.x.x.X.x.")], "live"),
        d("Reggae one drop", ["reggae"], [(36, "Kick", "........X......."), (37, "Rim", "........X......."), (42, "Closed hat", "x..xx..xx..xx..x")], "shuffle8"),
        d("Reggaeton", ["latin"], [(36, "Kick", "X...X...X...X..."), (38, "Snare", "...x..x....x..x."), (42, "Closed hat", "x.x.x.x.x.x.x.x.")]),
        d("Afrobeats", ["afro"], [(36, "Kick", "X..x...x..x....."), (37, "Rim", "...x..x....x..x."), (70, "Shaker", "oxXxoxXxoxXxoxXx")], "swing16l"),
        d("Amapiano", ["afro"], [(36, "Kick", "X...X...X...X..."), (70, "Shaker", "xxXxxxXxxxXxxxXx"), (37, "Rim", "...x..x...x..x.."), (64, "Perc low", "......x..x....x.")], "swing16l"),
        d("Bossa nova", ["latin", "jazz"], [(36, "Kick", "X..xX..xX..xX..x"), (37, "Rim", "x..x..x...x..x.."), (42, "Closed hat", "xxxxxxxxxxxxxxxx")], "natural"),
        d("Jazz swing", ["jazz"], [(51, "Ride", "X..X.xX..X.x"), (44, "Pedal hat", "...x.....x.."), (36, "Kick", "o..o..o..o..")], "straight12", 1.0 / 3),
        d("Shuffle blues", ["blues"], [(36, "Kick", "X.....X....."), (38, "Snare", "...X.....X.."), (42, "Closed hat", "X.xX.xX.xX.x")], "straight12", 1.0 / 3),
        d("6/8 ballad", ["soul"], [(36, "Kick", "X.......x..."), (38, "Snare", "......X....."), (42, "Closed hat", "X.x.x.X.x.x.")], "natural", 1.0 / 3),
        d("Synthwave", ["80s"], [(36, "Kick", "X...X...X...X..."), (38, "Snare", "....X.......X..."), (42, "Closed hat", "x.x.x.x.x.x.x.x."), (45, "Mid tom", "............................x.xx")]),
        d("Cinematic", ["cinematic"], [(36, "Low drum", "X.....x.X......."), (38, "High drum", "............x.xx")], "natural"),
        d("Just a kick", ["simple"], [(36, "Kick", "X...X...X...X...")]), d("Kick and clap", ["simple"], [(36, "Kick", "X.......X......."), (39, "Clap", "....X.......X...")]),

        b("Long notes", ["any"], "x---------------"), b("On every beat", ["any"], "x...x...x...x..."), b("Steady eighths", ["rock", "pop"], "x.x.x.x.x.x.x.x."), b("With the kick", ["pop", "hiphop"], "x......x..x....."), b("Off-beats", ["house"], "..x...x...x...x.", "1", .short, 0.7),
        b("Octaves", ["disco", "house"], "x.x.x.x.x.x.x.x.", "1 8", .short, 0.7), b("808 slides", ["trap"], "x-----x---x-----", "1", .cut), b("Root and fifth", ["country", "rock"], "x.......x.......", "1 5"), b("Bouncy", ["funk", "soul"], "x..x..x.x.x..x..", "1 1 8 1 5 7", .short, 0.75),
        b("Motown walk", ["soul"], "x..xx.x.x..xx.x.", "1 1 3 5 1 1 5 6", .legato), b("Walking", ["jazz"], "x...x...x...x...", "1 3 5 6"), b("Dub", ["reggae"], "x-----..x-x-....", "1 5 3"), b("Rolling sixteenths", ["techno", "80s"], "xxxxxxxxxxxxxxxx", "1", .short, 0.6), b("Tumbao", ["latin"], "......x.....x...", "5 8"), b("Afro bounce", ["afro"], "x..x..x.x..x..x.", "1 1 5 1 8 5", .cut), b("Reese", ["dnb"], "x---------x-----", "1 1"),

        c("Held", ["any"], "x...............", .close, .legato), c("Held, wide", ["pads"], "x...............", .open, .legato), c("Two a bar", ["pop"], "x.......x.......", .close, .ring), c("Every beat", ["pop"], "x...x...x...x...", .close, .legato), c("Pop push", ["pop"], "x.....x...x.....", .close, .ring), c("Ballad", ["pop", "soul"], "x......x..x.....", .rootless, .ring),
        c("House stabs", ["house"], "x..x..x...x.x...", .close, .short), c("Off-beat stabs", ["house", "reggae"], "..x...x...x...x.", .close, .short), c("Skank", ["reggae"], "....x.......x...", .close, .short, 0.3), c("Charleston", ["jazz"], "x.....x.........", .rootless, .short), c("Funk chops", ["funk"], "X..x.ox..x.xo.x.", .triad, .short, 0.3),
        c("Strummed eighths", ["folk", "rock"], "X.x.xox.X.x.xox.", .open, .ring), c("Power chords", ["rock"], "x..x..x.x.x.x.x.", .power, .legato), c("Afro keys", ["afro"], "x..x.x..x..x.x..", .triad, .short), c("Montuno", ["latin"], "x.xx.x.xx.xx.x.x", .close, .short), c("Trance gate", ["edm"], "x.xxx.x.x.xxx.xx", .open, .short, 0.6),

        a("Up", ["any"], "x.x.x.x.x.x.x.x.", .up, 1, .ring), a("Up and down", ["any"], "x.x.x.x.x.x.x.x.", .upDown, 1, .ring), a("Fast up", ["80s", "edm"], "xxxxxxxxxxxxxxxx", .up, 2, .short), a("Fast wave", ["edm"], "xxxxxxxxxxxxxxxx", .upDown, 2, .short), a("Broken chords", ["ballad"], "x.x.x.x.x.x.x.x.", .thumb, 1, .ring), a("Syncopated", ["trap", "pop"], "x..x..x...x.x...", .upDown, 1, .ring), a("Random sparkle", ["ambient"], "x.xx.x.x.xx.x..x", .random, 2, .ring), a("Triplets", ["trap"], "xxxxxxxxxxxx", .up, 1, .short, 1.0 / 3),

        m("Simple hook", ["pop"], "x..x..x...x.x...", "5 3 5 6 5 3 2 1"), m("Question, answer", ["pop"], "x.x.x..x............x.x.x..x....", "1 2 3 5 5 3 2 1"), m("Climbing", ["epic"], "x-----x-x-------", "1 2 3 5 6 5"), m("Falling", ["sad"], "x---x---x-x-x---", "8 7 5 4 3"), m("Bell line", ["trap"], "x..x..x...x..x..", "8 5 3 5 8 7 5 3", .ring), m("Soul lick", ["soul"], "..x.xx..x..x....", "1 3 4 5 3 1"), m("Two-note hook", ["edm"], "x..x..x.x..x..x.", "5 5 3 5 5 6", .short), m("Long tones", ["ambient"], "x---------------", "5 3 4 2"),
    ]
    public static func of(_ k: Kind) -> [PartIdea] { all.filter { $0.kind == k } }

    /// Lanes and rhythms for this idea. `center` is the sound's comfortable register.
    public func make(chords: [ChordEvent], key: Key, center: Int) -> (lanes: [Lane], rhythms: [Rhythm]) {
        if kind == .drums {
            var ls: [Lane] = [], rs: [Rhythm] = []
            for (p, n, pat) in hits { let r = Rhythm(name: n, pattern: pat, grid: grid)!; rs.append(r); ls.append(Lane(name: n, steps: [NoteStep([p])], rhythm: r.id, articulation: Articulation(.ring), follow: .off)) }
            return (ls, rs)
        }
        let r = Rhythm(name: name, pattern: pattern, grid: grid)!, first = chords.first?.chord ?? key.diatonicChords()[0], art = Articulation(style, amount: amount)
        var l = Lane(name: name, source: source, rhythm: r.id, articulation: art, center: center)
        let nums = tones.split(separator: " ").compactMap { Int($0) }
        switch kind {
        case .bass:
            if nums == [1] { l.source = .root } else {
                let root = center - mod(center - first.root, 12)
                l.steps = nums.map { let p = root + first.tone(number: $0); return NoteStep([first.pitchClasses.contains(mod(p, 12)) ? p : key.nearestInScale(p)], over: first) }; l.restart = .chord
            }
        case .melody:
            let base = center - mod(center - key.tonic, 12), s = key.scale.steps
            // Degrees of the key, folded for five- and six-note scales.
            l.steps = nums.map { d in let i = d - 1; return NoteStep([base + s[i % s.count] + 12 * (i / s.count)], over: first) }
        default: break
        }
        return ([l], [r])
    }
}
