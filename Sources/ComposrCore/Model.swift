import Foundation

// All musical time in the model is in quarter-note beats. Seconds only appear where they are what is meant
// (pushing a part by milliseconds, offsets into audio files).

// MARK: - Notes

public struct StepNote: Codable, Hashable, Sendable {
    public var pitch: Int
    /// Beats after the hit, kept from performances so rolled chords stay rolled.
    public var offset: Double
    public var velocity: Double
    /// Beats; set only when this note's length was chosen by hand.
    public var length: Double?
    /// Written but silent.
    public var muted: Bool?
    /// The syllable that's sung on it. "walk-" goes on in the next note; without one it holds the syllable before it.
    public var lyric: String?
    public init(_ pitch: Int, offset: Double = 0, velocity: Double = 1, length: Double? = nil) {
        self.pitch = pitch
        self.offset = offset
        self.velocity = velocity
        self.length = length
    }
}

/// One entry in a lane's note list: a note, a chord, or a rest (no notes). Has no timing of its own.
public struct NoteStep: Codable, Hashable, Sendable {
    public var notes: [StepNote]
    /// The chord sounding when this was written; lets the step follow later changes to the progression.
    public var over: Chord?
    public var articulation: Articulation?
    public var accent: Bool
    public init(_ pitches: [Int], over: Chord? = nil, articulation: Articulation? = nil, accent: Bool = false) {
        notes = pitches.map { StepNote($0) }
        self.over = over
        self.articulation = articulation
        self.accent = accent
    }
    public var isRest: Bool { notes.isEmpty }
}

public enum ArpStyle: String, Codable, CaseIterable, Sendable {
    case up, down, upDown, random, thumb
    public var title: String { self == .upDown ? "Up & down" : rawValue.capitalized }
}

/// Where a lane's pitches come from.
public enum NoteSource: Codable, Hashable, Sendable {
    case written
    case chords(Voicing)
    case arp(ArpStyle, octaves: Int)
    case root
}

public enum Follow: String, Codable, CaseIterable, Sendable {
    case off, line, smooth
    public var title: String {
        switch self {
        case .off: "Fixed pitches"
        case .line: "Follow chords"
        case .smooth: "Follow, least motion"
        }
    }
}

public enum NoteRestart: String, Codable, CaseIterable, Sendable {
    case flow, rhythm, bar, chord
    public var title: String {
        switch self {
        case .flow: "Keep flowing"
        case .rhythm: "With each rhythm"
        case .bar: "Every bar"
        case .chord: "Every chord"
        }
    }
}

// MARK: - Articulation

public struct Articulation: Codable, Hashable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case legato, short, ring, cut, played
        public var title: String {
            switch self {
            case .legato: "Legato"
            case .short: "Short"
            case .ring: "Let ring"
            case .cut: "Cut previous"
            case .played: "As played"
            }
        }
        public var help: String {
            switch self {
            case .legato: "Each note connects to the next"
            case .short: "Each note is a fraction of its gap"
            case .ring: "Notes sustain until the chord changes"
            case .cut: "Each note stops the one before, retriggering"
            case .played: "Lengths exactly as performed"
            }
        }
    }
    public var style: Style
    /// Length fraction, used by `short`.
    public var amount: Double
    public init(_ style: Style, amount: Double = 0.4) {
        self.style = style
        self.amount = amount
    }
}

/// An adjustment to a single occurrence, stored on top of the notes and rhythm rather than inside them.
public struct Tweak: Codable, Hashable, Sendable {
    public var shift: Double = 0  // beats
    public var length: Double?  // beats
    public var pitch: Int = 0
    public var velocity: Double?
    public var muted = false
    public var articulation: Articulation?
    public init() {}
    public var isEmpty: Bool { self == Tweak() }
}

// MARK: - Rhythm

public struct Hit: Codable, Hashable, Sendable {
    /// Raw time from the start of the rhythm, exactly as tapped or stepped.
    public var time: Double
    public var length: Double?
    public var velocity: Double
    /// Probability of sounding, decided once per occurrence so playback is repeatable.
    public var chance: Double
    /// Number of even retriggers inside one grid step.
    public var roll: Int
    /// Placed by hand at exactly this spot, so the feel doesn't tighten it. Missing in songs from before this existed.
    public var exact: Bool?
    public init(_ time: Double, velocity: Double = 0.8, length: Double? = nil, chance: Double = 1, roll: Int = 1, exact: Bool? = nil) {
        self.time = time
        self.velocity = velocity
        self.length = length
        self.chance = chance
        self.roll = roll
        self.exact = exact
    }
}

public struct Rhythm: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    public var length: Double
    public var grid: Double
    public var hits: [Hit]
    public init(id: ID = newID(), name: String, length: Double = 4, grid: Double = 0.25, hits: [Hit] = []) {
        self.id = id
        self.name = name
        self.length = length
        self.grid = grid
        self.hits = hits
    }
    public var stepCount: Int { max(1, Int((length / grid).rounded())) }

    /// `x` hit, `X` accent, `o` soft, `2`–`9` roll, `?` half-chance, `-` hold, anything else rest. Spaces and bars are ignored.
    public init?(id: ID = newID(), name: String, pattern: String, grid: Double = 0.25) {
        let cells = pattern.filter { !$0.isWhitespace && $0 != "|" }
        guard !cells.isEmpty else { return nil }
        var hits: [Hit] = []
        for (i, c) in cells.enumerated() {
            let t = Double(i) * grid
            switch c {
            case "x": hits.append(Hit(t))
            case "X": hits.append(Hit(t, velocity: 1))
            case "o": hits.append(Hit(t, velocity: 0.5))
            case "?": hits.append(Hit(t, chance: 0.5))
            case "2"..."9": hits.append(Hit(t, roll: Int(String(c))!))
            case "-":
                if var h = hits.popLast() {
                    h.length = t + grid - h.time
                    hits.append(h)
                }
            default: break
            }
        }
        self.init(id: id, name: name, length: Double(cells.count) * grid, grid: grid, hits: hits)
    }
    public var pattern: String {
        var cells = Array(repeating: Character("."), count: stepCount)
        for h in hits.sorted(by: { $0.time < $1.time }) {
            let i = min(stepCount - 1, max(0, Int((h.time / grid).rounded())))
            cells[i] =
                h.roll > 1
                ? Character(String(min(9, h.roll))) : h.chance < 1 ? "?" : h.velocity >= 0.93 ? "X" : h.velocity <= 0.6 ? "o" : "x"
            if let l = h.length {
                for k in stride(from: i + 1, to: min(stepCount, i + Int((l / grid).rounded())), by: 1) { cells[k] = "-" }
            }
        }
        let perBeat = max(1, Int((1 / grid).rounded()))
        return stride(from: 0, to: cells.count, by: perBeat).map { String(cells[$0..<min(cells.count, $0 + perBeat)]) }.joined(
            separator: " ")
    }
    public func hitIndex(atStep s: Int) -> Int? { hits.firstIndex { Int(($0.time / grid).rounded()) == s } }
    public mutating func toggle(step s: Int, velocity: Double = 0.8) {
        if hitIndex(atStep: s) != nil {
            hits.removeAll { Int(($0.time / grid).rounded()) == s }
        } else {
            hits.append(Hit(Double(s) * grid, velocity: velocity))
            hits.sort { $0.time < $1.time }
        }
    }
}

// MARK: - Feel

/// A non-destructive timing and dynamics layer applied over the raw rhythm.
public struct Feel: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    /// 0 keeps the timing exactly as played, 1 puts it on the grid.
    public var tighten: Double
    public var grid: Double
    /// Position of the off-beat inside a pair, in percent: 50 is straight, 66.7 is triplet swing.
    public var swing: Double
    public var swingGrid: Double
    /// Milliseconds; positive drags behind the beat, negative pushes ahead.
    public var push: Double
    public var human: Double
    public var humanVelocity: Double
    /// Repeating per-step timing offsets (fraction of a grid step) and velocity multipliers.
    public var groove: [Double]
    public var accents: [Double]
    public init(
        id: ID = newID(), name: String, tighten: Double = 1, grid: Double = 0.25, swing: Double = 50, swingGrid: Double = 0.25,
        push: Double = 0, human: Double = 0, humanVelocity: Double = 0, groove: [Double] = [], accents: [Double] = []
    ) {
        self.id = id
        self.name = name
        self.tighten = tighten
        self.grid = grid
        self.swing = swing
        self.swingGrid = swingGrid
        self.push = push
        self.human = human
        self.humanVelocity = humanVelocity
        self.groove = groove
        self.accents = accents
    }
}

// MARK: - Lanes and parts

/// One independent voice: which notes, when, and how long. A drum pad is a lane with a single pitch.
public struct Lane: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    public var source: NoteSource
    public var steps: [NoteStep]
    public var rhythm: ID
    public var articulation: Articulation
    public var follow: Follow
    public var restart: NoteRestart
    /// Semitone centre for chord-driven sources.
    public var center: Int
    public var velocity: Double
    public var muted: Bool
    public var tweaks: [Int: Tweak]
    public init(
        id: ID = newID(), name: String = "Line", source: NoteSource = .written, steps: [NoteStep] = [], rhythm: ID,
        articulation: Articulation = Articulation(.legato), follow: Follow = .line, restart: NoteRestart = .flow,
        center: Int = 60, velocity: Double = 1, muted: Bool = false, tweaks: [Int: Tweak] = [:]
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.steps = steps
        self.rhythm = rhythm
        self.articulation = articulation
        self.follow = follow
        self.restart = restart
        self.center = center
        self.velocity = velocity
        self.muted = muted
        self.tweaks = tweaks
    }
}

public struct AutomationPoint: Codable, Hashable, Sendable {
    public var beat: Double, value: Double
    /// −1…1 bends the segment that follows; 0 is a straight line.
    public var curve: Double
    public var hold: Bool
    /// From here to the next point nothing is automated, and the control's own setting counts.
    public var off: Bool?
    public init(_ beat: Double, _ value: Double, curve: Double = 0, hold: Bool = false, off: Bool = false) {
        self.beat = beat
        self.value = value
        self.curve = curve
        self.hold = hold
        self.off = off ? true : nil
    }
}

public struct AutomationLane: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    /// "volume", "pan", "send.<bus>", "macro.<n>", "inst.<param>" or "fx.<slot>.<param>"
    public var target: String
    public var points: [AutomationPoint]
    public init(id: ID = newID(), target: String, points: [AutomationPoint] = []) {
        self.id = id
        self.target = target
        self.points = points
    }

    public func value(at beat: Double) -> Double? {
        guard let first = points.first, let last = points.last else { return nil }
        if beat <= first.beat { return first.value }
        if beat >= last.beat { return last.value }
        let i = points.lastIndex { $0.beat <= beat }!
        let a = points[i]
        let b = points[i + 1]
        if a.hold || b.beat <= a.beat { return a.value }
        return a.value + (b.value - a.value) * AutomationLane.shape((beat - a.beat) / (b.beat - a.beat), a.curve)
    }
    public static func shape(_ x: Double, _ curve: Double) -> Double { curve == 0 ? x : pow(x, pow(4, -curve)) }
}

public struct Part: Codable, Hashable, Sendable {
    public var lanes: [Lane]
    public var feel: ID?
    /// Milliseconds added to the feel's own push, for this part only.
    public var push: Double
    public var muted: Bool
    public var automation: [AutomationLane]
    public var clips: [AudioClip]
    /// Pitch bend, modulation and pedal, as they were played or drawn.
    public var controls: [ControlLane]?
    public init(
        lanes: [Lane] = [], feel: ID? = nil, push: Double = 0, muted: Bool = false, automation: [AutomationLane] = [],
        clips: [AudioClip] = []
    ) {
        self.lanes = lanes
        self.feel = feel
        self.push = push
        self.muted = muted
        self.automation = automation
        self.clips = clips
    }
    public var isEmpty: Bool { lanes.isEmpty && automation.isEmpty && clips.isEmpty && controls == nil }
}

// MARK: - Audio

public struct AudioFile: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    public var seconds: Double
    public var channels: Int
    /// What was split out of the same recording shares this, so a voice can still be heard with the drums it was sung to.
    public var split: ID?
    public init(id: ID = newID(), name: String, seconds: Double, channels: Int, split: ID? = nil) {
        self.id = id
        self.split = split
        self.name = name
        self.seconds = seconds
        self.channels = channels
    }
}

public struct Take: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    public var file: ID
    /// Seconds into the file where the clip begins. Loop passes share one file with different offsets.
    public var offset: Double
    /// Decibels that bring this take to the same loudness as the others.
    public var gain: Double?
    /// Decibels in half octaves from 100 Hz up that give this take the colour of the others.
    public var tone: [Double]?
    /// True plays all of it, together with whatever else is heard there. False keeps it silent. Nil plays only the stretches chosen for it.
    public var hear: Bool?
    /// The part of the file with singing in it, in seconds. Listening to the song before coming in isn't part of a take.
    public var sung: Stretch?
    public struct Stretch: Codable, Hashable, Sendable {
        public var from: Double, to: Double
        public init(_ a: Double, _ b: Double) {
            from = a
            to = b
        }
    }
    public init(id: ID = newID(), name: String, file: ID, offset: Double) {
        self.id = id
        self.name = name
        self.file = file
        self.offset = offset
    }
}

public struct CompSpan: Codable, Hashable, Sendable {
    public var start: Double  // beats from the clip start
    public var take: ID
    public init(start: Double, take: ID) {
        self.start = start
        self.take = take
    }
}

public struct PitchEdit: Codable, Hashable, Sendable {
    /// Besides pinning a note to a pitch: cutting a note in two at a moment, joining the note that begins there to the one before, or giving it a formant of its own.
    public enum Kind: String, Codable, Sendable { case split, join, formant }
    public var time: Double  // seconds into the clip
    /// The pitch, or for a formant its semitones.
    public var pitch: Double
    /// Whose note it is. Another take at the same place has notes of its own, which this one mustn't bend.
    public var take: ID?
    /// Nil is a pinned pitch.
    public var kind: Kind?
    /// Where the note ends. A note that's cut in the middle keeps what was done to it in both halves.
    public var until: Double?
    public init(time: Double, pitch: Double, take: ID? = nil, kind: Kind? = nil, until: Double? = nil) {
        self.time = time
        self.pitch = pitch
        self.take = take
        self.kind = kind
        self.until = until
    }
    mutating func shift(_ d: Double) {
        time += d
        until = until.map { $0 + d }
    }
}

public struct PitchCorrection: Codable, Hashable, Sendable {
    public enum Target: String, Codable, CaseIterable, Sendable { case key, chords, chromatic }
    public var on = false
    public var target = Target.key
    /// 0 leaves the performance alone, 1 lands every note.
    public var strength = 0.8
    /// Milliseconds to reach the note; near 0 gives the hard-tuned effect.
    public var glide = 60.0
    /// How much natural vibrato survives.
    public var vibrato = 1.0
    public var transpose = 0.0
    public var formant = 0.0
    public var edits: [PitchEdit] = []
    public init() {}
    /// Switched on by you, it does something: after notes were only moved by hand the amount is 0.
    public mutating func turn(_ v: Bool) {
        on = v
        if v, strength < 0.005 { strength = 0.8 }
    }
    /// Moving one note leaves the others as they were sung.
    public mutating func byHand() {
        if !on {
            on = true
            strength = 0
        }
    }
}

/// Repairs to a recording, before anything else is done with it. Each from 0, off, to 1.
public struct VoiceRepair: Codable, Hashable, Sendable {
    /// Keeps the voice and takes everything else out: traffic, a TV, the beat from the headphones.
    public var isolate = 0.0
    /// How much of the room's echo goes.
    public var room = 0.0
    /// How far breaths between the words are turned down.
    public var breaths = 0.0
    /// Thumps on P and B, and clicks of the mouth.
    public var pops = 0.0
    /// How far every S, Z and T that's sharper than the singing is turned down, all through the recording.
    public var sibilance = 0.0
    public init(isolate: Double = 0, room: Double = 0, breaths: Double = 0, pops: Double = 0, sibilance: Double = 0) {
        self.isolate = isolate
        self.room = room
        self.breaths = breaths
        self.pops = pops
        self.sibilance = sibilance
    }
    public var isOff: Bool { max(isolate, room, breaths, pops, sibilance) < 0.005 }
    enum CodingKeys: String, CodingKey { case isolate, room, breaths, pops, sibilance }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys) throws -> Double { min(1, max(0, try c.decodeIfPresent(Double.self, forKey: k) ?? 0)) }
        self.init(isolate: try v(.isolate), room: try v(.room), breaths: try v(.breaths), pops: try v(.pops), sibilance: try v(.sibilance))
    }
}
/// Another voice made from the same singing, a fixed number of notes of the scale away.
public struct HarmonyVoice: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    /// Notes of the scale above the voice, or below it: 2 is a third up, −3 a fourth down, 7 an octave up.
    public var steps: Int
    public var level: Double  // dB, against the voice
    public var pan: Double  // −1 to 1
    public var formant: Double
    public init(id: ID = newID(), steps: Int, level: Double = -7, pan: Double = 0, formant: Double = 0) {
        self.id = id
        self.steps = steps
        self.level = level
        self.pan = pan
        self.formant = formant
    }
    public static func name(_ steps: Int) -> String {
        let n = abs(steps)
        let oct = n / 7
        let words = ["", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh"]
        guard n > 0 else { return "Same Note" }
        return (n % 7 == 0 ? oct == 1 ? "Octave" : "\(oct) Octaves" : (oct > 0 ? "Octave and " : "") + words[n % 7])
            + (steps > 0 ? " Above" : " Below")
    }
    /// The ones people use, for menus.
    public static let common = [2, 4, 5, 7, -2, -3, -5, -7]
}
public struct Harmonies: Codable, Hashable, Sendable {
    public var voices: [HarmonyVoice]
    /// Keeps to the notes of the chords instead of the scale.
    public var chords: Bool
    /// Where they sing, in beats from the start of the recording. Everywhere without it.
    public var only: [Stretch]?
    public struct Stretch: Codable, Hashable, Sendable {
        public var from: Double, to: Double
        public init(_ a: Double, _ b: Double) {
            from = a
            to = b
        }
    }
    public init(_ v: [HarmonyVoice] = [], chords: Bool = false) {
        voices = v
        self.chords = chords
    }
    /// The start of the recording moved by so many beats, and the music stayed where it is.
    mutating func shift(_ d: Double) { only = only?.compactMap { $0.to + d > 0.01 ? Stretch(max(0, $0.from + d), $0.to + d) : nil } }
    /// "9–16, 33–40" as bars, both ends included. Nil when it can't be read; an empty text is everywhere.
    /// - Parameters:
    ///   - start: where the recording begins, in beats counted from the first of those bars. On tracks that's its place in the song: counted from its region, "9–16" once fell eight bars late, or behind the end where nobody heard it.
    ///   - beat: where a bar begins, by its number.
    public static func bars(_ t: String, start: Double, beat: (Double) -> Double) -> [Stretch]? {
        var o: [Stretch] = []
        for p in t.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let n = p.split(whereSeparator: { "-–— ".contains($0) }).map { Double($0) }
            guard (1...2).contains(n.count), let a = n[0], let b = n.last!, a >= 1, b >= a else { return nil }
            guard b < 100_000 else { return nil }
            let f = max(0, beat(a) - start)
            let z = beat(b + 1) - start
            if z > f { o.append(Stretch(f, z)) }
        }
        return o.sorted { $0.from < $1.from }
    }
    /// - Parameter number: the bar a beat lies in, counted from 1, with its fraction.
    public func bars(start: Double, number: (Double) -> Double) -> String {
        (only ?? []).map { s in
            let a = Int((number(s.from + start) + 0.001).rounded(.down))
            let b = max(a, Int((number(s.to + start) - 1.001).rounded(.up)))
            return a == b ? "\(a)" : "\(a)–\(b)"
        }.joined(separator: ", ")
    }
    /// The same in a pattern, which counts from its own start.
    public static func bars(_ t: String, start: Double, bar: Double) -> [Stretch]? { bars(t, start: start) { ($0 - 1) * bar } }
    public func bars(start: Double, bar: Double) -> String { bars(start: start) { $0 / bar + 1 } }
}
/// Follows the timing of another voice, word by word.
public struct Alignment: Codable, Hashable, Sendable {
    public var to: ID, amount: Double
    public init(to: ID, amount: Double = 1) {
        self.to = to
        self.amount = amount
    }
}

public struct AudioClip: Codable, Hashable, Identifiable, Sendable {
    /// How it follows the tempo. `tape` plays it faster or slower as a whole, so its pitch goes along.
    public enum Stretch: String, Codable, CaseIterable, Sendable { case voice, instrument, tape, off }
    public var id: ID
    public var name: String
    public var start: Double
    public var length: Double
    public var takes: [Take]
    public var comp: [CompSpan]
    public var gain: Double  // dB
    public var fadeIn: Double  // seconds
    public var fadeOut: Double
    /// Tempo the audio was made at; the clip is stretched when the song's tempo differs.
    public var tempo: Double
    public var stretch: Stretch
    /// Lets the part's feel move the audio's onsets.
    public var useFeel: Bool
    public var tuning: PitchCorrection
    /// How much of the steady noise behind the voice is taken out, from 0 to 1.
    public var denoise: Double?
    public var repair: VoiceRepair?
    public var harmonies: Harmonies?
    public var align: Alignment?
    /// Moments moved in time by hand, and stretches with a level of their own.
    public var timing: [TimeEdit]?
    public var levels: [LevelEdit]?
    /// How its fades run. Straight without one.
    public var fadeInCurve: FadeCurve?, fadeOutCurve: FadeCurve?
    /// Played from its end to its start.
    public var backwards: Bool?
    public init(id: ID = newID(), name: String, start: Double, length: Double, takes: [Take], tempo: Double, stretch: Stretch = .instrument)
    {
        self.id = id
        self.name = name
        self.start = start
        self.length = length
        self.takes = takes
        comp = takes.last.map { [CompSpan(start: 0, take: $0.id)] } ?? []
        gain = 0
        fadeIn = 0.005
        fadeOut = 0.01
        self.tempo = tempo
        self.stretch = stretch
        useFeel = false
        tuning = PitchCorrection()
    }

    /// Uses `take` between two beats, leaving the rest of the comp as it was.
    public mutating func choose(take: ID, from lo: Double, to hi: Double) {
        let lo = max(0, lo)
        let hi = min(length, hi)
        guard hi > lo, let k = takes.firstIndex(where: { $0.id == take }) else { return }
        if takes[k].hear == false { takes[k].hear = nil }  // whoever picks a take wants to hear it
        let resume = comp.last { $0.start <= hi + 1e-9 }?.take
        comp.removeAll { $0.start >= lo - 1e-9 && $0.start <= hi + 1e-9 }
        comp.append(CompSpan(start: lo, take: take))
        if hi < length - 1e-9, let resume { comp.append(CompSpan(start: hi, take: resume)) }
        comp.sort { $0.start < $1.start }
        var merged: [CompSpan] = []
        for s in comp where merged.last?.take != s.take { merged.append(s) }
        comp = merged
    }
    public var compRegions: [(start: Double, end: Double, take: Take)] {
        comp.enumerated().compactMap { i, s in
            guard let t = takes.first(where: { $0.id == s.take }) else { return nil }
            return (s.start, i + 1 < comp.count ? comp[i + 1].start : length, t)
        }
    }
    public typealias Region = (start: Double, end: Double, take: Take)
    /// The beats of the clip in which a take has something to play.
    public func reach(of t: Take) -> ClosedRange<Double> {
        let spb = 60 / tempo
        let a = min(length, max(0, ((t.sung?.from ?? 0) - t.offset) / spb))
        let b = t.sung.map { ($0.to - t.offset) / spb } ?? length
        return a...max(a, min(length, b))
    }
    /// What really sounds, voice by voice. Inside one voice nothing overlaps, so each can be tuned and timed on its own. The first holds the chosen stretches.
    public var voices: [[Region]] {
        let plain = compRegions.filter { $0.take.hear == nil }
        guard takes.contains(where: { $0.hear == true }) else { return plain.isEmpty ? [] : [plain] }
        var out: [[Region]] = plain.isEmpty ? [] : [plain]
        for t in takes where t.hear == true {
            let r = reach(of: t)
            let mine = compRegions.filter { $0.take.id == t.id }
            let one: Region = (min(r.lowerBound, mine.map(\.start).min() ?? length), max(r.upperBound, mine.map(\.end).max() ?? 0), t)
            guard one.end - one.start > 0.01 else { continue }
            if let k = out.firstIndex(where: { v in !v.contains { $0.start < one.end - 1e-6 && $0.end > one.start + 1e-6 } }) {
                out[k].append(one)
                out[k].sort { $0.start < $1.start }
            } else {
                out.append([one])
            }
        }
        return out
    }
    public var heard: [Region] { voices.flatMap { $0 } }
    /// How much of a take you hear.
    public enum Heard: Sendable { case all, part, none }
    public func heard(_ id: ID) -> Heard {
        guard let t = takes.first(where: { $0.id == id }), t.hear != false else { return .none }
        if t.hear == true { return .all }
        let r = reach(of: t)
        let mine = compRegions.filter { $0.take.id == id }
        let got = mine.reduce(0) { $0 + max(0, min($1.end, r.upperBound) - max($1.start, r.lowerBound)) }
        return got < 0.01 ? .none : got > (r.upperBound - r.lowerBound) * 0.97 ? .all : .part
    }
    /// Plays all of a take, silences it, or goes back to the stretches chosen for it.
    public mutating func hear(_ id: ID, _ on: Bool?) { if let i = takes.firstIndex(where: { $0.id == id }) { takes[i].hear = on } }
    /// Moves one take in time, later with a positive number of seconds. What's chosen from it stays chosen.
    public mutating func nudge(_ id: ID, by seconds: Double) {
        if let i = takes.firstIndex(where: { $0.id == id }) {
            // What was set by hand without naming a take belongs to the one that's heard there, and goes along with it.
            // A softened S once stayed behind when its take was moved.
            claimEdits()
            takes[i].offset -= seconds
            for k in tuning.edits.indices where tuning.edits[k].take == id { tuning.edits[k].shift(seconds) }
            timing = timing?.map { $0.take == id ? TimeEdit(at: $0.at + seconds, to: $0.to + seconds, take: id) : $0 }
            levels = levels?.map {
                $0.take == id ? $0.at($0.from + seconds, $0.to + seconds, take: id) : $0
            }
        }
    }
    /// The notes pinned by hand that belong to what a voice sings.
    public func pins(in v: [Region]) -> [PitchEdit] { marks(in: v).filter { $0.kind == nil } }
    /// Everything done by hand to single notes of a voice.
    public func marks(in v: [Region]) -> [PitchEdit] {
        let spb = 60 / tempo
        return tuning.edits.compactMap { e in
            if e.take == nil && e.time > -0.06 { return e }
            for r in v where e.take == nil || r.take.id == e.take {
                let from = r.start * spb
                if e.time >= from - 0.06, e.time <= r.end * spb + 0.06 { return e }
                // The note began before this stretch and goes on in it.
                if e.kind == nil || e.kind == .formant, e.time < from, e.until ?? 0 > from + 0.05 {
                    var e = e
                    e.time = from
                    return e
                }
            }
            return nil
        }
    }
    /// Takes away what was done by hand to the note that begins at a moment, also when it began before a cut.
    public mutating func forget(_ kind: PitchEdit.Kind?, at t: Double, take: ID?) {
        let spb = 60 / tempo
        let cut = t < 0.06 || compRegions.contains { abs($0.start * spb - t) < 0.06 }
        tuning.edits.removeAll {
            $0.kind == kind && ($0.take == nil || $0.take == take)
                && (abs($0.time - t) < 0.05 || cut && $0.time < t && $0.until ?? 0 > t + 0.05)
        }
    }
    /// Notes pinned in songs from before belonged to nobody. They were made for the take that's heard there.
    /// Before another take comes in: what was done by hand so far was done to the takes that are here. Without a name on it, it would bend and turn up the new one too.
    mutating func claimEdits() {
        claimPins()
        let spb = 60 / tempo
        let r = compRegions
        func whose(_ s: Double) -> ID? { (r.last { $0.start <= s / spb + 0.02 } ?? r.first)?.take.id }
        timing = timing?.map { $0.take == nil ? TimeEdit(at: $0.at, to: $0.to, take: whose($0.at)) : $0 }
        // One that goes on over a join is there once for each of the takes that meet.
        levels = levels?.flatMap { e -> [LevelEdit] in
            guard e.take == nil else { return [e] }
            var ids: [ID] = []
            for q in r where q.start * spb < e.to - 0.001 && q.end * spb > e.from + 0.001 && !ids.contains(q.take.id) {
                ids.append(q.take.id)
            }
            return ids.isEmpty ? [e.at(e.from, e.to, take: whose(e.from))] : ids.map { e.at(e.from, e.to, take: $0) }
        }
    }
    mutating func claimPins() {
        let spb = 60 / tempo
        let r = compRegions
        for i in tuning.edits.indices where tuning.edits[i].take == nil {
            let b = tuning.edits[i].time / spb
            tuning.edits[i].take = (r.last { $0.start <= b + 0.02 } ?? r.first)?.take.id
        }
    }
}

/// What was set up on a recording and belongs to the voice rather than to one take: its level, repairs, pitch correction, harmonies, and how it follows the tempo.
public struct TakeStyle: Codable, Hashable, Sendable {
    public var gain: Double, tuning: PitchCorrection, stretch: AudioClip.Stretch, useFeel: Bool, denoise: Double?, repair: VoiceRepair?,
        harmonies: Harmonies?, align: Alignment?
    public init(_ c: AudioClip) {
        repair = c.repair
        harmonies = c.harmonies?.only == nil ? c.harmonies : nil
        align = c.align
        gain = c.gain
        tuning = c.tuning
        tuning.edits = []
        if tuning.strength < 0.005 { tuning.on = false }
        stretch = c.stretch
        useFeel = c.useFeel
        denoise = c.denoise
    }
}
extension AudioClip {
    /// The same recording, sounding like the ones before it on its channel.
    public func styled(_ s: TakeStyle?) -> AudioClip {
        guard let s else { return self }
        var c = self
        c.gain = s.gain
        c.tuning = s.tuning
        c.stretch = s.stretch
        c.useFeel = s.useFeel
        c.denoise = s.denoise
        c.repair = s.repair
        c.harmonies = s.harmonies
        c.align = s.align
        return c
    }
}

// MARK: - Sections and arrangement

public struct ChordEvent: Codable, Hashable, Sendable {
    public var beat: Double, chord: Chord
    public init(beat: Double, chord: Chord) {
        self.beat = beat
        self.chord = chord
    }
}

public struct Section: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    public var bars: Int
    public var tempo: Double?
    public var chords: [ChordEvent]
    public var parts: [ID: Part]
    public var color: Int
    /// In a song made of tracks: whose region this is, and how long it is when that's no whole number of bars.
    public var track: ID?
    public var beats: Double?
    public init(
        id: ID = newID(), name: String, bars: Int = 4, tempo: Double? = nil, chords: [ChordEvent] = [], parts: [ID: Part] = [:],
        color: Int = 0
    ) {
        self.id = id
        self.name = name
        self.bars = bars
        self.tempo = tempo
        self.chords = chords
        self.parts = parts
        self.color = color
    }
}

/// One appearance of a section in the song, holding only what differs from the section itself.
public struct SectionUse: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var section: ID
    public var variation: Variation
    /// Where it sits in the playlist, in beats. Without one it follows the block before it, as songs did before the playlist was free.
    public var at: Double?
    public var row: Int?
    /// Beats it lasts. Longer than the pattern repeats it, shorter cuts it off.
    public var span: Double?
    /// Beats of the pattern left out at the front: a block pulled in from the left, or the second half of a split one.
    public var skip: Double?
    public var muted: Bool?
    public init(
        id: ID = newID(), section: ID, variation: Variation = Variation(), at: Double? = nil, row: Int? = nil, span: Double? = nil,
        skip: Double? = nil
    ) {
        self.id = id
        self.section = section
        self.variation = variation
        self.at = at
        self.row = row
        self.span = span
        self.skip = skip
    }
}

// MARK: - Tracks

/// A movie file somewhere on this Mac, and how many seconds into it the song begins.
public struct SongMovie: Codable, Hashable, Sendable {
    public var path: String, offset: Double
    public init(path: String, offset: Double = 0) {
        self.path = path
        self.offset = offset
    }
}
/// An instrument outside of the Mac that plays a track's notes.
public struct MIDIOut: Codable, Hashable, Sendable {
    /// Its name in Audio MIDI Setup, and the channel from 1 to 16.
    public var device: String, channel: Int
    /// The track's own sound plays along. Otherwise it's silent, since the instrument is what you hear.
    public var along: Bool?
    public init(device: String, channel: Int = 1, along: Bool? = nil) {
        self.device = device
        self.channel = channel
        self.along = along
    }
}
public enum TrackKind: String, Codable, CaseIterable, Sendable { case instrument, drums, audio, bus, master }

public struct Sound: Codable, Hashable, Sendable {
    public var preset: String
    /// Only the parameters changed from the preset.
    public var params: [String: Double]
    public var macros: [Int: Double]
    /// Set when the track plays the user's own audio.
    public var sampler: SamplerSource?
    /// The user's own recordings in place of some of a kit's drums, by pad.
    public var pads: [Int: ID]?
    public init(
        preset: String, params: [String: Double] = [:], macros: [Int: Double] = [:], sampler: SamplerSource? = nil, pads: [Int: ID]? = nil
    ) {
        self.preset = preset
        self.params = params
        self.macros = macros
        self.sampler = sampler
        self.pads = pads
    }
}

/// Another sound that plays along on a track, on some or all of the keys.
public struct Layer: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var sound: Sound
    public var volume: Double
    /// The keys it answers to, both included, and how far its notes are moved.
    public var low: Int, high: Int, transpose: Int
    /// How hard a key has to be played, from 0 to 1.
    public var softest: Double, hardest: Double
    public var mute: Bool
    public init(
        id: ID = newID(), _ sound: Sound, volume: Double = -6, low: Int = 0, high: Int = 127, transpose: Int = 0, softest: Double = 0,
        hardest: Double = 1, mute: Bool = false
    ) {
        self.id = id
        self.sound = sound
        self.volume = volume
        self.low = low
        self.high = high
        self.transpose = transpose
        self.softest = softest
        self.hardest = hardest
        self.mute = mute
    }
}
/// A track's sound with everything that belongs to it, kept for every song.
public struct SavedSound: Codable, Hashable, Sendable {
    public var sound: Sound, effects: [EffectSlot], noteEffects: [NoteEffect]?, layers: [Layer]?, low: Int?, high: Int?
    public init(_ t: Track) {
        sound = t.sound ?? Sound(preset: "")
        effects = t.effects
        for i in effects.indices { effects[i].sidechain = nil }
        noteEffects = t.noteEffects
        layers = t.layers
        low = t.low
        high = t.high
    }
    public func apply(to t: inout Track) {
        t.sound = sound
        t.effects = effects.map { EffectSlot($0.type, $0.params, bypass: $0.bypass) }
        t.noteEffects = noteEffects
        t.layers = layers?.map {
            var l = $0
            l.id = newID()
            return l
        }
        t.low = low
        t.high = high
    }
    /// Sounds made of recordings that lie in one song can't move to another.
    public static func can(_ t: Track) -> Bool {
        guard let s = t.sound, t.kind == .instrument || t.kind == .drums else { return false }
        func own(_ s: Sound) -> Bool { s.sampler != nil || s.pads?.isEmpty == false }
        return !own(s) && t.layers?.contains { own($0.sound) } != true
    }
}

/// One recording of a sampler with several: the keys and velocities that play it.
public struct SampleZone: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var file: ID, root: Int
    /// Keys from the lowest to the highest, and velocities from 1 to 127.
    public var low: Int, high: Int, soft: Int, loud: Int
    /// Decibels and cents.
    public var gain: Double?, tune: Double?
    public init(id: ID = newID(), file: ID, root: Int, low: Int = 0, high: Int = 127, soft: Int = 1, loud: Int = 127) {
        self.id = id
        self.file = file
        self.root = root
        self.low = low
        self.high = high
        self.soft = soft
        self.loud = loud
    }
}
public struct SamplerSource: Codable, Hashable, Sendable {
    public var file: ID
    public var root: Int
    /// Slice boundaries in seconds. Empty plays the whole file pitched across the keyboard.
    public var slices: [Double]
    /// Several recordings over the keys and velocities. They play instead of the one above.
    public var zones: [SampleZone]?
    public var files: [ID] { [file] + (zones ?? []).map(\.file) }
    public init(file: ID, root: Int = 60, slices: [Double] = []) {
        self.file = file
        self.root = root
        self.slices = slices
    }
}

public struct EffectSlot: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var type: String
    public var params: [String: Double]
    public var bypass: Bool
    public var sidechain: ID?
    /// Only this drum of the track it listens to, like the kick.
    public var sidechainPad: Int?
    public init(
        id: ID = newID(), _ type: String, _ params: [String: Double] = [:], bypass: Bool = false, sidechain: ID? = nil,
        sidechainPad: Int? = nil
    ) {
        self.id = id
        self.type = type
        self.params = params
        self.bypass = bypass
        self.sidechain = sidechain
        self.sidechainPad = sidechainPad
    }
    /// One that's just been added. Controls that came later than the effect start out the better way here, and stay as they were in songs from before.
    public static func fresh(_ type: String) -> EffectSlot { EffectSlot(type, type == "limiter" ? ["tp": 1, "ceiling": -1] : [:]) }
}

public struct Track: Codable, Hashable, Identifiable, Sendable {
    public var id: ID
    public var name: String
    public var kind: TrackKind
    public var color: Int
    public var sound: Sound?
    public var effects: [EffectSlot]
    /// More sounds on the same track, and the keys its own sound answers to; nil is all of them.
    public var layers: [Layer]?
    public var low: Int?
    public var high: Int?
    /// What changes the notes before the instrument plays them.
    public var noteEffects: [NoteEffect]?
    public var volume: Double  // dB
    public var pan: Double  // −1…1
    /// Panning moves both sides of a stereo sound over, instead of turning the far one down.
    public var panWhole: Bool?
    public var mute: Bool
    public var solo: Bool
    /// Soloed drums of a kit, by pad. Nil when the whole channel is soloed.
    public var soloPads: Set<Int>?
    public var sends: [ID: Double]  // bus → dB
    /// Sends that leave before the fader, so it doesn't change them.
    public var preSends: Set<ID>?
    /// Not shown among the tracks. It plays all the same.
    public var hidden: Bool?
    /// Its regions stay as they are until it's unlocked. The mix can still be changed.
    public var locked: Bool?
    /// What somebody wrote down about it: settings of a microphone, ideas, things to do.
    public var notes: String?
    /// Tracks with the same group move their faders, mutes and solos together.
    public var group: String?
    public var output: ID?  // nil is the master
    /// A melody to sing along to. It's heard here and nowhere else: exports and everything that measures the mix leave it out.
    public var guide: Bool?
    /// A double, a harmony or ad-libs, and whose.
    public var sings: VoiceLayer?
    public var midiOut: MIDIOut?
    public var input: Int  // first hardware channel, 0-based
    public var stereoInput: Bool
    public var monitor: Bool
    /// How the next recording on this channel starts out, while there's none on it to follow.
    public var takes: TakeStyle?
    /// In a song made of tracks: what changes over the song, in its beats.
    public var automation: [AutomationLane]?
    /// Several versions of what's on it, and which one is playing.
    public var alternatives: [TrackAlternative]?
    public var alternative: ID?
    public init(
        id: ID = newID(), name: String, kind: TrackKind, color: Int = 0, sound: Sound? = nil, effects: [EffectSlot] = [],
        volume: Double = 0, pan: Double = 0, sends: [ID: Double] = [:]
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.color = color
        self.sound = sound
        self.effects = effects
        self.volume = volume
        self.pan = pan
        mute = false
        solo = false
        self.sends = sends
        output = nil
        input = 0
        stereoInput = false
        monitor = false
    }
}

/// How much of a sound goes to a shared effect, as people think of it: 10 is a touch, 30 is clearly there, 100 is drenched.
/// Kept in decibels, where half the slider used to be too quiet to hear.
public enum Send {
    public static func db(_ percent: Double) -> Double { percent < 1.5 ? -60 : min(6, 6 + 33 * log10(min(100, percent) / 100)) }
    public static func percent(_ db: Double) -> Double { db <= -59.5 ? 0 : min(100, 100 * pow(10, (db - 6) / 33)) }
    public static func text(_ db: Double) -> String {
        let p = percent(db)
        return p < 1 ? "Off" : "\(Int(p.rounded()))%"
    }
}

// MARK: - Song

public struct Song: Codable, Hashable, Sendable {
    public var name: String
    public var tempo: Double
    public var meterTop: Int
    public var meterBottom: Int
    public var key: Key
    public var tracks: [Track]
    public var sections: [Section]
    public var arrangement: [SectionUse]
    public var rhythms: [Rhythm]
    public var feels: [Feel]
    public var files: [AudioFile]
    public var notes: String
    /// The words, one line per line.
    public var lyrics: String?
    /// Made of tracks with regions. Songs from before are made of patterns that hold several tracks.
    public var tracked: Bool?
    /// Intro, verse, hook: the parts of the song, in order.
    public var markers: [Marker]?
    /// The chords of the whole song.
    public var harmony: [ChordEvent]?
    /// Groups of tracks shown as a single row.
    public var folded: [String]?
    /// Where the tempo changes. Without any, `tempo` counts everywhere.
    public var tempoTrack: [TempoChange]?
    /// Where the key changes. Before the first change it's the song's own.
    public var keyTrack: [KeyChange]?
    /// Another concert pitch than 440 Hz, or notes that aren't evenly spaced.
    public var tuning: SongTuning?
    /// The movie it's written for.
    public var movie: SongMovie?
    /// Where the time signature changes. Before the first change it's the song's own.
    public var meterTrack: [MeterChange]?
    /// Where the song ends, if that's later than its last region.
    public var end: Double?
    /// Which of Composr's own changes in sound this song was made with. Songs from before 5.31 have none and keep sounding as they did.
    public var made: Int?

    public init(name: String, tempo: Double = 100, key: Key = Key(0, .minor)) {
        self.name = name
        self.tempo = tempo
        self.key = key
        meterTop = 4
        meterBottom = 4
        tracks = []
        sections = []
        arrangement = []
        rhythms = []
        feels = []
        files = []
        notes = ""
        made = 1
    }
    /// Plucked strings that vary from strike to strike since 5.31.
    public static let strung: Set<String> = [
        "Nylon Guitar", "Clean Electric", "Crunch Guitar", "Lead Guitar", "Lo-fi Guitar", "Harp", "Ukulele", "Steel Guitar", "Finger Bass",
        "Pick Bass", "Muted Bass",
    ]
    /// A song somebody finished doesn't change by itself. What's new in the sound is switched off on the tracks it has, where anybody can turn it up.
    public mutating func keepItsSound() {
        guard made == nil else { return }
        made = 1
        func still(_ s: inout Sound) { if Song.strung.contains(s.preset), s.params["vary"] == nil { s.params["vary"] = 0 } }
        for i in tracks.indices {
            if tracks[i].sound != nil { still(&tracks[i].sound!) }
            for k in (tracks[i].layers ?? []).indices { still(&tracks[i].layers![k].sound) }
        }
    }

    public static let masterID: ID = "master"
    public var barLength: Double { Double(meterTop) * 4 / Double(meterBottom) }
    /// How long one beat of the time signature is, in quarter notes: what the metronome clicks and the bar numbers count. An eighth in 6/8.
    public var beatUnit: Double { 4 / Double(meterBottom) }
    /// Beats that are felt together, in quarter notes: threes in 6/8, 9/8 and 12/8, single beats in 4/4.
    public var pulse: Double { meterBottom == 8 && meterTop % 3 == 0 ? 1.5 : meterBottom >= 8 ? 1 : beatUnit }
    public func length(of s: Section) -> Double { s.beats ?? Double(s.bars) * barLength }
    public func track(_ id: ID) -> Track? { tracks.first { $0.id == id } }
    public func trackIndex(_ id: ID) -> Int? { tracks.firstIndex { $0.id == id } }
    public func section(_ id: ID) -> Section? { sections.first { $0.id == id } }
    public func sectionIndex(_ id: ID) -> Int? { sections.firstIndex { $0.id == id } }
    public func rhythm(_ id: ID) -> Rhythm? { rhythms.first { $0.id == id } }
    public func feel(_ id: ID?) -> Feel? { id.flatMap { i in feels.first { $0.id == i } } }
    public var master: Track? { tracks.first { $0.kind == .master } }
    public var buses: [Track] { tracks.filter { $0.kind == .bus } }
    /// Whether one channel can go into a bus. Two buses into each other would go round forever, so whichever came first stays.
    public func canSend(_ from: ID, to bus: ID) -> Bool {
        guard from != bus, track(bus)?.kind == .bus else { return false }
        guard track(from)?.kind == .bus else { return true }
        var seen: Set<ID> = []
        var next = [bus]
        while let x = next.popLast() {
            if x == from { return false }
            guard seen.insert(x).inserted, let t = track(x) else { continue }
            next += t.sends.keys
            if let o = t.output { next.append(o) }
        }
        return true
    }
    /// A block with its place worked out.
    public struct Placed: Sendable {
        public var use: SectionUse, start: Double, length: Double, natural: Double, skip = 0.0
        public var end: Double { start + length }
        /// Where the pattern itself would begin. Before the block's start when its front is cut off.
        public var origin: Double { start - skip }
    }
    public var placed: [Placed] {
        var next = 0.0
        // Looked up once for all: a long song has a thousand regions.
        let long = Dictionary(sections.map { ($0.id, length(of: $0)) }) { a, _ in a }
        return arrangement.compactMap { u in
            guard let n = long[u.section] else { return nil }
            let k = n > 0 ? (u.skip ?? 0).truncatingRemainder(dividingBy: n) : 0
            let p = Placed(use: u, start: u.at ?? next, length: u.span ?? n - k, natural: n, skip: k)
            next = p.end
            return p
        }
    }
    /// Asked for many times a second, so it's worked out without copying every region.
    public var totalBeats: Double {
        guard !arrangement.contains(where: { $0.at == nil }) else { return max(placed.map(\.end).max() ?? 0, end ?? 0) }
        var long: [ID: Double] = [:]
        for s in sections { long[s.id] = length(of: s) }
        var most = end ?? 0
        for i in arrangement.indices {
            guard let n = long[arrangement[i].section] else { continue }
            let k = n > 0 ? (arrangement[i].skip ?? 0).truncatingRemainder(dividingBy: n) : 0
            most = max(most, arrangement[i].at! + (arrangement[i].span ?? n - k))
        }
        return most
    }
    /// Where a region is that plays this content at a beat.
    public func playing(_ s: ID, at b: Double) -> Placed? {
        guard let x = section(s) else { return nil }
        let n = length(of: x)
        for i in arrangement.indices where arrangement[i].section == s {
            guard let at = arrangement[i].at else { return placed.first { $0.use.section == s && b >= $0.start && b < $0.end } }
            let k = n > 0 ? (arrangement[i].skip ?? 0).truncatingRemainder(dividingBy: n) : 0
            let long = arrangement[i].span ?? n - k
            if b >= at, b < at + long { return Placed(use: arrangement[i], start: at, length: long, natural: n, skip: k) }
        }
        return nil
    }
    public func startBeat(of use: ID) -> Double? { placed.first { $0.use.id == use }?.start }
    /// Where the pattern in a block would begin if its front weren't cut off: beat 0 of the pattern, as a place in the song.
    public func origin(of use: ID) -> Double? { placed.first { $0.use.id == use }?.origin }
    /// Writes every block's place down, so moving one leaves the others where they are.
    public mutating func pin() {
        let p = placed
        for i in arrangement.indices where arrangement[i].at == nil {
            if let q = p.first(where: { $0.use.id == arrangement[i].id }) {
                arrangement[i].at = q.start
                arrangement[i].row = arrangement[i].row ?? 0
            }
        }
    }
    /// Pulls a block's front edge to a beat. The music stays where it is; the pattern goes round further to the left.
    /// - Parameter least: how much stays of it. By hand that's enough to take hold of again. A cut is where it was made, however little is left behind it.
    public mutating func pullFront(of id: ID, to beat: Double, least: Double = 0.25) {
        pin()
        guard let p = placed.first(where: { $0.use.id == id }), let i = arrangement.firstIndex(where: { $0.id == id }), p.natural > 0 else {
            return
        }
        let b = min(max(0, beat), p.end - least)
        let k = b - p.origin
        let s = k - (k / p.natural + 1e-9).rounded(.down) * p.natural
        let l = p.end - b
        arrangement[i].at = b
        arrangement[i].skip = s < 1e-6 ? nil : s
        arrangement[i].span = abs(l - (p.natural - max(0, s))) < 1e-6 ? nil : l
    }
    /// Cuts a block in two at a beat. Together they sound like the one before. Returns the second half, or nil when the beat isn't inside.
    @discardableResult public mutating func split(block id: ID, at beat: Double) -> ID? {
        pin()
        guard let p = placed.first(where: { $0.use.id == id }), let i = arrangement.firstIndex(where: { $0.id == id }),
            beat > p.start + 0.01, beat < p.end - 0.01
        else { return nil }
        var b = arrangement[i]
        b.id = newID()
        b.span = p.length
        arrangement.insert(b, at: i + 1)
        pullFront(of: b.id, to: beat, least: 0.005)
        let l = beat - p.start
        arrangement[i].span = abs(l - (p.natural - p.skip)) < 1e-6 ? nil : l
        return b.id
    }
    /// The section as it sounds in a particular use, with that use's differences applied.
    public func effective(_ use: SectionUse) -> Section? { section(use.section).map { use.variation.apply(to: $0) } }

    /// Forgets rhythms and one-off feels nothing uses any more, so a song doesn't fill up with leftovers.
    public mutating func prune() {
        var r = Set<ID>()
        var f = Set<ID>()
        for s in sections {
            for p in s.parts.values {
                for l in p.lanes { r.insert(l.rhythm) }
                if let x = p.feel { f.insert(x) }
            }
        }
        for u in arrangement {
            for p in u.variation.parts.values {
                for l in p.lanes.values { if let x = l.rhythm { r.insert(x) } }
                for l in p.added { r.insert(l.rhythm) }
                if let x = p.feel { f.insert(x) }
            }
        }
        if rhythms.contains(where: { !r.contains($0.id) }) { rhythms.removeAll { !r.contains($0.id) } }
        nameClips()
        // Nothing may be left behind for a channel that's gone.
        dropLostRegions()
        let there = Set(tracks.map(\.id))
        for i in sections.indices { for k in sections[i].parts.keys where !there.contains(k) { sections[i].parts[k] = nil } }
        for i in arrangement.indices {
            for k in arrangement[i].variation.parts.keys where !there.contains(k) { arrangement[i].variation.parts[k] = nil }
        }
        let own = Set(FeelLibrary.all.map(\.id) + ["straight12"])
        if feels.contains(where: { !own.contains($0.id) && !f.contains($0.id) }) {
            feels.removeAll { !own.contains($0.id) && !f.contains($0.id) }
        }
    }

    /// Every recording something in the song plays.
    public var audioInUse: Set<ID> { usedFiles }
    /// How many lanes, across sections and their variations, play this rhythm.
    public func usage(ofRhythm id: ID) -> Int {
        sections.reduce(0) { $0 + $1.parts.values.reduce(0) { $0 + $1.lanes.filter { $0.rhythm == id }.count } }
            + arrangement.reduce(0) {
                $0
                    + $1.variation.parts.values.reduce(0) {
                        $0 + $1.lanes.values.filter { $0.rhythm == id }.count + $1.added.filter { $0.rhythm == id }.count
                    }
            }
    }
}
