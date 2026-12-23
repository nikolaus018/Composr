import Foundation

/// How producers actually build these styles. Written for an assistant to read before it writes: habits and choices, not loops to copy.
public enum Craft {
    public struct Style: Sendable { public var name: String, also: [String], text: String }
    public static let basics = """
    ALWAYS
    - Start with one idea worth looping, usually a melody of 3 to 6 notes with a rest in it. If you'd be bored humming it, write another before adding anything.
    - Phrase in question and answer: bars 1–2 ask, 3–4 answer, 5–6 ask again with one thing changed, 7–8 end differently. Repeat ideas, never whole bars by copy.
    - Give each part a job and a register: bass E1–G2, chords around C3–G4, melody above. If two parts are busy at once, thin one out.
    - Three or four good parts beat seven. Space is what makes a beat hit.
    - Off the obvious beats: start phrases on the "and" (x:2.5, x:4.5), hold notes over the bar line, end early.
    - Strength tells the story: v90 on the notes that matter, v50 on the ones between.
    - Notes the chord doesn't contain (9ths, 4ths, 6ths) on strong beats are what sounds expensive. Roots and thirds on every downbeat sound like a ringtone.
    - Low end: one thing at a time. Kick and bass start together or take turns.
    - Choose a sound with character, then shape it: filter it darker, cut its lows at 150–250 Hz, set its release. A raw preset sounds like a raw preset.
    """
    public static let styles: [Style] = [
        Style(name: "Sad guitar trap", also: ["melodic", "emo", "sad", "guitar", "juice", "melodic rap"], text: """
        130–160 bpm, felt at half speed. Two or four chords, minor, with color: Em9, Cmaj7, Am9, Dsus2. Often one chord for two bars.
        - Guitar (Nylon Guitar, Steel Guitar, Lo-fi Guitar) IS the hook. Not strummed, not a constant arpeggio: a bass note that rings under a short tune on the top strings, then a hole of a beat or two. 5 to 9 notes a bar at the very most, fewer in every second bar. Two notes together now and then. Lowest note no deeper than E2, and quiet.
        - Second voice only in bars 3–4 and 7–8: a high answer (Sine Lead, Flute, Vocal Chop) of 2 to 4 notes with a lot of echo.
        - 808 long and simple, following the kick, with one move per two bars (up a fifth or an octave at the end).
        - Drums: clap or snare on beat 3 only. Kick on 1 and one or two surprises after 3. Hats in plain eighths with soft ones between, and one roll every other bar, in a different place each time. An open hat before a kick, once in four bars.
        """),
        Style(name: "Trap", also: ["dark trap", "808", "atl", "hard"], text: """
        135–150 bpm, half-time. Harmony barely moves: one or two chords, or none, with a flat 2nd (Phrygian) or raised 7th for menace.
        - Melody first: a bell, flute or plucked line with 4 to 6 notes over two bars, mostly within a fifth, one odd note. Repeat it and change its tail.
        - 808 (E1–C2) plays its own rhythm with the kick and leaves room before the snare. Slide-like jumps of an octave at the end of bar 4.
        - Snare on 3. Kick pattern lasts two bars and isn't symmetrical, for example X..... .... ..x. .... | X... ..x. .... .x..  with nothing right before the snare.
        - Hats: eighths, sometimes a burst of 1/16, rolls rare. Silence for half a bar somewhere is stronger than another roll.
        """),
        Style(name: "Drill", also: ["uk drill", "ny drill", "pop smoke"], text: """
        138–145 bpm. Minor, tense, few chords. Strings, dark piano or a chopped choir with long held notes and sudden stops.
        - Snare on beat 3 of bar one and on 4 of bar two, never both the same. Hats in 3+3+2: x..x..x. with a triplet at the end of a phrase.
        - 808 is the lead: long notes that jump up or down an octave or a fifth off the beat, resting where the snare hits.
        - Rim or percussion filling the gaps, soft.
        """),
        Style(name: "Boom bap", also: ["hip hop", "90s", "old school", "jazzy"], text: """
        84–96 bpm, swing 56–62. Think of two bars lifted from a record: Rhodes, upright bass, muted horn, filtered dark.
        - Chords with 7ths, 9ths and 13ths that move by step. Play them late and short, not on every downbeat.
        - Kick on 1 and pushes before 3 (X... ...x .xX. ....). Snare hard on 2 and 4 with one or two ghost notes. Hats uneven, some missing.
        - Bass answers the kick and walks into the next chord on the last eighth.
        - A two-bar horn or vibraphone phrase once every four bars. Vinyl Noise very low.
        """),
        Style(name: "Lo-fi", also: ["chill", "study", "lofi"], text: """
        70–86 bpm, swing 55–60, 10–20 ms late, loose 10 ms. Maj7, m9 and 13 chords, often a ii–V that never resolves.
        - Chords on Lo-fi Piano, Felt Piano or Suitcase EP: rolled, with a different voicing each time, sometimes only two notes.
        - Melody sounds improvised: starts after the beat, stops mid-thought, six notes in two bars.
        - Soft kick, snare late and dull, hats barely there. Leave out the kick in one bar of four. Filter everything above 6 kHz.
        """),
        Style(name: "R&B", also: ["rnb", "soul", "neo-soul", "neo soul", "slow jam"], text: """
        60–95 bpm, laid back. Rich chords: m9, maj9, 11, 13, a dominant with a flat 9 leading home. Move inner voices by a semitone.
        - Keys comp with holes, a pickup before the bar line and one long chord. Never the same rhythm twice in a row.
        - Bass melodic, with slides up to the fifth or octave and rests on the snare.
        - Snare or snap on 2 and 4, kick syncopated round it, hats with quick soft doubles. Guitar or sine lead answers every fourth bar.
        """),
        Style(name: "Afrobeats", also: ["afro", "afropop", "burna", "wizkid"], text: """
        98–112 bpm, light swing. Bright but wistful: IV–V–vi–iii shapes, maj7 and add9.
        - Percussion carries it. Kick on 1 and off the beat (X... ..x. .x.. ....), rim in the 3-3-4-2-4 clave (x..x ..x. ..x. x...), shaker alive with accents, congas talking in the gaps.
        - Log Drum or round bass plays a tune, not roots: short, off the beat, silent on beat 1 every other bar.
        - Muted guitar or marimba with a 4-note hook that lands late. Leave the middle open for a voice.
        """),
        Style(name: "Amapiano", also: ["piano", "log drum", "south african"], text: """
        110–115 bpm. Slow build, long sections. Jazzy keys: m9 and m11 held, with small stabs.
        - The log drum is the star: a syncopated phrase of 5 to 8 notes over two bars with jumps of a fifth or octave, and it stays silent for whole bars.
        - No heavy kick on every beat: soft kick, constant shaker in sixteenths with accents, rim and percussion off the beat.
        """),
        Style(name: "House", also: ["deep house", "dance", "piano house"], text: """
        120–126 bpm, light swing on the sixteenths. Two or four m7/m9 chords moved in parallel.
        - Kick on every beat, clap on 2 and 4, open hat off the beat, and one odd percussion that makes it yours.
        - Chord stabs in a rhythm that crosses the bar (x..x ..x. ..x. ....), a filter opening over 8 bars.
        - Bass plays between the kicks with one rest you can feel. Change one thing every 8 bars.
        """),
        Style(name: "Techno", also: ["dark techno", "industrial", "minimal"], text: """
        128–140 bpm. One note or two is enough harmony. Everything is timbre and time.
        - Kick on every beat, rumble between kicks, a hat off the beat. Loops of different lengths (3 steps against 4, a 5-step pattern) so it never quite repeats.
        - One stab or sequence, slowly changing: automate filter and reverb over 8 bars instead of adding notes.
        """),
        Style(name: "Drum & bass", also: ["dnb", "jungle", "liquid"], text: """
        170–176 bpm. Harmony at half speed: lush maj9 and m9 pads or a sad piano, chords lasting two bars.
        - Kick on 1 and the "and" of 3, snare on 2 and 4, ghost snares round it. Edit the break in bars 4 and 8.
        - Bass in long notes with a rhythm of its own, a reply in bar 2. Melody slow and singable against fast drums.
        """),
        Style(name: "Phonk", also: ["drift", "memphis"], text: """
        120–160 bpm. Dark, blown out. One minor chord or a semitone shift.
        - Cowbell melody (FM Bell or Detuned Lead) in a jumpy 2-bar riff of 5 to 8 notes with an octave leap. Distorted 808 follows the riff.
        - Kick heavy and off the beat, clap on 2 and 4, hats rolling in sixteenths with accents.
        """),
        Style(name: "Reggaeton", also: ["dembow", "latin", "perreo"], text: """
        88–100 bpm. Minor, two to four chords, a plucked or bell hook.
        - Dembow: kick on every beat, snare at ...x ..x. ...x ..x. but swap its sound or drop a hit every fourth bar.
        - Bass short and round, following the kick with a skip. Hook in the gaps of the dembow, not on top of it.
        """),
        Style(name: "Pop", also: ["radio", "ballad", "indie", "synthwave", "80s"], text: """
        70–128 bpm. The tune comes first and everything else makes room for it.
        - Chords can be simple if the bass isn't: use inversions, pedal notes, a chord that arrives a beat early.
        - One rhythmic figure ties the instruments together. Verses thinner than you think. The chorus opens up by register and width, not by more notes.
        """),
    ]
    public static func find(_ q: String?) -> String {
        let w = (q ?? "").lowercased().trimmingCharacters(in: .whitespaces); if w.isEmpty { return basics + "\n\nStyles with their own notes: " + styles.map(\.name).joined(separator: ", ") + "." }
        let words = Set(w.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "&" }).map(String.init))
        func score(_ s: Style) -> Int { let n = s.name.lowercased(); return (w.contains(n) || n.contains(w) ? 10 : 0) + s.also.filter { w.contains($0) }.count * 4 + words.filter { n.split(separator: " ").map(String.init).contains($0) }.count * 3 }
        let hit = styles.map { ($0, score($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(2)
        return basics + "\n\n" + (hit.isEmpty ? "No notes for \"\(q!)\" as such. Closest styles to borrow from: \(styles.map(\.name).joined(separator: ", "))." : hit.map { "\($0.0.name.uppercased())\n\($0.0.text)" }.joined(separator: "\n\n"))
    }
}
