import Foundation

/// How these styles are really put together. Written for an assistant to read before it writes: what listeners expect, what carries the style, which sounds here come closest.
/// Rhythms are described by where hits fall, in sixteenths. They're the grammar of a style, to be spoken in one's own words.
public enum Craft {
    public struct Style: Sendable { public var name: String, also: [String], text: String }
    public static let basics = """
        WHAT MAKES A BEAT GOOD
        - Right style first, own idea second. Someone who knows the style has to recognise it in two seconds: tempo, drum placement, bass sound and the main instrument decide that. Get those four right before anything clever.
        - It's a loop, and it lives. The idea comes back exactly; what's around it moves. Every 4 bars something small turns around, every 8 something enters or leaves. Copying 4 bars through a whole song is what makes a beat sound generated.
        - One part is the star. Write it first, short enough to hum: 1 or 2 bars, small steps, mostly notes of the chord, a clear top note. Give it a rhythm you'd sing: a pickup, a held note, a real gap. The second bar answers the first. Everything else is quieter and simpler.
        - Don't fall back on 1, 1.75, 2.5, 3, 3.75, 4.5. That rhythm, equal lengths and one note after another through the chord are what a machine writes when nobody has an idea.
        - Simple harmony, played well. Familiar minor loops such as i–VI–III–VII, i–VI–iv–v or two chords going back and forth carry most hits. Sus2, add9 and 7ths give color. Notes outside the key sound wrong unless the style wants them.
        - Dark isn't scary. Dark: a minor key without sharpened notes, open or suspended chords, muffled sounds, space, low register. Scary: a major V chord in a minor key (F7 in Bb minor), its sharpened note up high, piano hammered in octaves on every beat, music-box and organ. Never the second unless they ask for horror.
        - Bass plays the root of the chord on the first beat. Set the chords, then check that the bass, the lowest note of the chords and the melody's long notes all belong to them.
        - The kick and the 808 are one instrument: they start together. The snare never moves.
        - Fewer parts. Drums, bass, one melodic loop and at most one or two layers.
        CHOOSING SOUNDS
        - The sound matters more than the notes. A real recording beats an imitation: read what `find` says about each one, and pick for the mood asked for. Bells, glockenspiel, celesta and music box up high sound like Christmas.
        - If `samples` finds real drum kits, use one that suits the style instead of a synthesised kit. Styles built on sampled records (boom bap, lo-fi, soul) come out far more real from a recorded loop: search one or two, prefer those that bend little, `hear` them first and drop any with silent bars, then build drums and 808 around it. Take part of it, chop it, or filter it so it becomes yours. Tell the musician which recording it is.
        - Then place it: an EQ low cut at 120–200 Hz on everything except kick and bass, reverb 15–35 on the melodic part, nearly none on drums and bass.
        PLAYING
        - Velocity is what makes it human: strong beats v108–127, notes between v57–89. Chords on guitar and piano aren't struck as one block: start the upper notes 0.02–0.05 beats after the lowest.
        - Lengths too: some short, some that hang over. A tune in which every note lasts 0.5 sounds typed.
        - Hats need X, x and o. Laid-back styles sit 5–20 ms late with a little humanize; trap and house sit on the grid.
        MIXING
        - The star's place depends on the style: on a guitar or piano song it's as loud as the drums (4 dB under to 3 over), in dancehall and Berlin rap 6 to 14 dB under them. `balance` knows that and the song you heard. Otherwise: kick and 808, then snare, then the star, then hats, then the rest. In rap the 808 is about as loud as the kick. Spread layers and percussion left and right; kick, snare and bass stay in the middle.
        - Recorded guitars and most leads are mono. Make the star wide: Chorus with mix 45 and width 100, or play it twice on two tracks panned 50–70 to each side, the second one 0.02–0.03 beats late. Reverb and echo alone stay thin.
        ARRANGING
        - The hook must have something the verse hasn't: a second voice, a wider sound, an answer in the gaps. Its second half needs one thing its first half hadn't, and the last hook one more. The second verse isn't the first one again: leave out or add a part.
        - Intro 4 or 8 bars with the star alone or filtered, then the drums and bass arrive together: that's the drop. Hooks full, verses with one or two parts missing. Take the drums away for the last beat or bar before a new part. Leave the middle free when someone will sing or rap.
        """
    public static let styles: [Style] = [
        Style(
            name: "German dancehall rap",
            also: [
                "raf camora", "raf", "camora", "bonez", "bonez mc", "gzuz", "187", "187 strassenbande", "187 straßenbande", "maxwell",
                "luciano", "deutschrap", "german rap", "palmen aus plastik", "ski aggu", "bibiza", "austrian", "vienna", "wien",
                "afro trap", "afrotrap", "night drive",
            ],
            text: """
                RAF Camora, Bonez MC, 187. Other German rappers often sound nothing like it. Measured from Ohne mein Team, All Night, Risiko, 500 PS and 2CB. 123–150 bpm. Always dark: driving through the city at night. Cool and forward, never sunny, never spooky.
                - Drums: a dry kick on every beat, all the way. Over it the snare or clap on steps 4, 7, 12, 15, the same every bar, or on 1, 4, 7, 11, 13. No plain backbeat on 2 and 4. Hats sparse and off the beat, open hats and percussion fill. The verse starts with the kick alone or a softer clap; the kick drops out for the last beat or two of a phrase. Drums are the loudest thing in the mix and mono; use a real dembow or dancehall kit.
                - Bass: pure sub or a slightly gritty one, on the roots, long notes that slide, often starting on 1 and 3.5, or bouncing between the kicks. It stops where the kick stops.
                - Chords: natural minor, two to four, open: i – VII – VI, i – sus2 – VI – iv, VI – iv – i. Sus2 and add9 rather than plain triads, no major V. Soft dark synth or pad, wide, everything bright filtered off.
                - The tune is small and far back, 8–10 dB under the drums: a muffled pluck, a dark guitar, a flute or a voice-like synth, C4 to C6, with gaps. In the hook a few single high piano or bell notes answer, two to four in four bars, never a whole melody in octaves.
                - Layout: hook or chords first without drums, 8 to 12 bars. Verse 16 with the bass entering halfway or a part missing. Two bars without drums before a hook. Hook 16, second verse, long last hook, drums or chords alone at the end. 2:30 to 3:00.
                - The voice: low, half spoken, on the beat; hooks sung with hard tuning. Leave A2 to F4 free.
                """),
        Style(
            name: "Berlin rap",
            also: [
                "pashanim", "pasha", "stickle", "lounge musik", "airwaves", "ceren", "rb030", "berlin", "deutschrap", "german rap",
                "sample rap",
                "sampled rap",
            ],
            text: """
                Measured from ten Pashanim songs: Boss Green, Boss Orange, Goldrichtig, Lounge City, Augenblick, Gucci Tom Ford, Mittelmeer, Ms. Jackson, Shababs im VIP. Easy, nostalgic, a little dreamy, never menacing. It's the opposite of RAF Camora and 187: no dembow, no night pads, no bells that answer in the hook.
                - One loop is the song, and it sounds taken from a record: a well-known song sampled or played again, a guitar, or a trance-like synth figure. The sound of that loop is most of the style, so find it first and spend the most time on it. A stock synth playing the right chords is what makes it generic.
                - The loop is wide, a third to half of its energy at the sides, over mono drums and bass. Warm, lightly muffled, 10–18 dB under the mix. It plays from the first second to the last, hardly changed.
                - Two kinds of figure. Busy: sixteenths over a held low note and its fifth, while the top note walks slowly by steps. Or bare: one high note after each beat, the same four or five all the way.
                - Harmony: two chords, a bar or two each, nearly always i and VI, coloured: i7 – VIsus2, i5 – VImaj7, i7 – VIadd9.
                - Every song takes its groove from its loop, so pick a lane from the song they mean. 82–90 bpm, plain hip-hop: Boss Green, Goldrichtig, Mittelmeer, Ms. Jackson. 100–111, closer to a club: Boss Orange, Gucci Tom Ford, and Augenblick with a kick on every beat and light swing. 130–135: Lounge City in half-time, Shababs im VIP with the clap on 2 and 4.
                - Drums: few, dry, the loudest thing. Clap or snare on 2 and 4, no tricks. Kick on steps 1 and 11, with 4 or 14 added. Hats in short groups with holes between them, few open hats, no rolls to show off.
                - Bass: pure sub on the roots, two to four long notes a bar that slide.
                - Layout: 1:25 to 2:20. The loop alone for 2 to 4 bars, then everything at once. Verse and hook run over the same beat; what changes is that the drums, or drums and bass, drop out for 2 to 4 bars. No risers, no big hook, no second melody. The loop ends it.
                - The voice: low and calm, nearly spoken. Leave A2 to F3 free.
                """),
        Style(
            name: "Vocals",
            also: ["vocal", "voice", "singing", "recording", "autotune", "adlibs", "ad-libs", "vocal chain", "mixing vocals"],
            text: """
                Order: repairs on the recording first (isolate, noise_reduction, room, pops, breaths, s_sounds), then EQ, Resonance control, De-esser, Vocal leveler, Compressor, then color (Drive, Exciter), then Doubler and space. Correct pitch on the recording itself, not with an effect.
                - "It hurts", painful S or Z, breaths, one shrill word: `listen` names the moments. A few: soften only those with level_at, level soften. Many S sounds: s_sounds 40–60 on the whole voice, once. Only when they complain or `listen` lists them: in released songs an S peaks just 3 to 4 dB under the loud notes. A lisp, \"biting my tongue\", dull or slurred words mean too much of this: s_sounds 0, De-esser Amount 30 or off, take back softened spots, pops 0. More EQ, a harder De-esser or breath reduction over the whole take swallows words.
                - Out of tune: `listen` says what's still off after pitch correction. Amount 60–80, retune 25–60 sounds natural and leaves no big miss. Go by "as it's heard now", not by the take before correction.
                - Never tell them a sound is gone or soft. A meter isn't their ear: say what you turned down, and ask.
                - match_tone can take the body out of a voice. If they say it got thin, nasal or childish, remove the Match EQ first.
                - Work from what `listen` says about the sound, fix what it names, and listen again before you answer. Only what's there: a dry recording needs no room removal, and every repair that isn't needed costs a little life.
                - Nasal, a blocked nose, boxy, \"like out of a can\", harsh: Resonance control, Amount 50–80. It works only while the tone sticks out, so it dulls less than a fixed cut. Add a narrow EQ cut of 2–4 dB only if it's still there.
                - Dull, muffled, an old microphone that stops at 10 kHz: an EQ has nothing to lift there. Exciter, Amount 30–60, and the De-esser after it.
                - Hiss and hum: noise_reduction 40–70. A TV, traffic, people, the beat out of the speakers: isolate 70–100. Echo: room 40–70. Quiet and loud words: Vocal leveler before the Compressor. Breaths 40–60, never all the way, or it sounds cut.
                - Bigger hooks: Doubler 20–40, or real second takes with align_to the lead, amount 70–90, which sounds better. Harmonies: a third above and a fourth or a third below, 6–9 dB quieter, panned 40–70 to both sides; follow chords when a scale note rubs. They land in tune even where the take is flat, so a flat note rubs against them: tune the take, or have it sung again. In hooks, with harmonies_bars, not under everything.
                - "Not integrated", "dropped on top of the beat", "vanilla": that's space and movement, not the chain. Send the voice to the same Reverb and Echo buses the instruments use, 20–30 each. Let the echo answer only in the gaps: automate the Echo send up on the last word of a line and back down before the next one, or give the Delay Duck 50. A little Drive (Tape) 20–30, doubles or a Doubler to the sides in the hook, more reverb at the start of a part. Take 2–3 dB at 2–3 kHz out of the main instrument while they sing. Slower tuning, not harder. Turn the voice down only when `listen` puts it over about -3 dB.
                - Deeper or strange: Vocal transformer, Formant -2 to -4 with Pitch 0 for size, Pitch -3 to -5 for the slowed sound. Robot: Vocoder; the song's chords have to be named, with the chords op.
                - A whole chain at once: vocal_preset, then adjust. Closer to a certain artist's sound: match_tone to their song, amount 50–70.
                - Clean base: low cut 90–110 Hz, -2 to -3 dB at 250–350 Hz, +2 at 3–4 kHz, +2 above 10 kHz. Compressor ratio 3–4, fast enough to hold 4–6 dB. Takes come in equally loud by themselves.
                - Emo rap: pitch correction to the key, amount 70–90, glide 10–30 for the audible edge. Drive (Tape) 20–35, a little chorus or a quiet double, reverb 25–35 and echo 15–25. Dark rather than crisp. Two more takes, quiet, panned 40 left and right in the hook.
                - Pop rap: tighter and brighter, less reverb (10–18), echo only at line ends. Rap, dry: reverb 5–10.
                - Every voice has a track of its own, all through the song: lead, doubles, ad-libs, harmonies. Add one with add_track like the lead, never one per part.
                - Ad-libs: low cut 300 Hz, high cut 5 kHz, more echo, off to a side, 6–9 dB quieter.
                - Level against the whole beat while singing: rap -7 to -3 dB, pop -4 to -2, as in released songs. If words get lost, take 2–3 dB out of the guitar or keys at 2–4 kHz before turning the voice up.
                """),
        Style(
            name: "Emo rap",
            also: [
                "sad guitar trap", "melodic", "emo", "sad", "lil peep", "peep", "juice wrld", "xxxtentacion", "guitar trap", "melodic rap",
            ],
            text: """
                Measured from Star Shopping, Awful Things, Save That Shit, Life is Beautiful, right here (Lil Peep), Lucid Dreams, Robbery (Juice WRLD), Sehnsucht and We Made It (t-low).
                - Tempo: Peep 85–110, counted with the snare on 2 and 4 or half as fast; Juice WRLD 80–84; t-low 116 and 142. Few sit at 140–160.
                - Harmony: it rarely begins on the minor home chord. Most start on a major seventh or added ninth and never quite arrive: Emadd9 – Gmaj7 – F#m – D (Star Shopping), Ebmaj7 – F – Gm7 – Bbsus2 (Life is Beautiful), D – E (Sehnsucht), Gmaj7 – Dadd9 (Robbery), Dmaj7 – F#m (Lucid Dreams). The sadness comes from open chords that don't resolve, not from a minor scale.
                - The riff is the song. One note keeps ringing or coming back while the low note moves under it: F# over G, B, A, D in Star Shopping; C# and B in Awful Things; A#–B–G#–F# over every chord in right here. Write that note first. Two fingers' worth of notes, mid register (E3 to B4), pushed and uneven, never a steady climb through the chord.
                - What turns it into something else: a classical piano running through a minor chord, or a slow tune by steps in natural minor on cello, strings or flute, sounds like a medieval video game. Nylon guitar sounds like Latin trap.
                - Sound: electric guitar for Peep and t-low, warm, 1.2–4 kHz kept, notes that ring on, played twice left and right; Juice WRLD piano or plucked strings. Clean Electric with a little amp, chorus and tape wobble. A recorded loop works when it plays all the way through and has that ringing note; hear it first and leave out any with silent bars.
                - Level: the riff is as loud as the drums, 4 dB under to 3 over. Buried, the song is gone. The 808 is level with the drums or louder.
                - 808: pure sub, roots, two to four notes a bar that slide. Drums are plain (a real trap kit, or Trap Kit): snare or clap in place, kick on 1 and a push before 3, hats with holes in them.
                - Layout: 1 to 2 minutes of parts that come and go. The riff alone first, 4 to 16 bars. Drums and bass drop out for 2 to 8 bars in the middle of verses and hooks, often for the first half of a hook. The riff alone ends it.
                - One more voice in the hook at most: a dirtier guitar with a tune of few long notes, or a high line of four notes that never changes. If it needs a bed, Tape Strings, one held note, far back.
                """),
        Style(
            name: "Pop rap",
            also: [
                "pop-rap", "24kgoldn", "iann dior", "goldn", "pop punk", "pop-punk", "rap rock", "machine gun kelly", "mgk", "guitar pop",
                "melodic pop",
            ],
            text: """
                Either 88–105 bpm with the snare on 2 and 4, or 140–170 felt in half. Bright minor or major, four chords that go round without a break: vi–IV–I–V, i–VI–III–VII.
                - A catchy guitar riff of one or two bars, played short and rhythmic, repeats through the whole song: Clean Electric or a muted electric loop, dry and close.
                - A live-sounding bass (Pick Bass, Finger Bass) that plays eighths or follows the kick, or an 808 under it.
                - Hook: Crunch Guitar in power chords, root and fifth and octave, ringing for whole bars, one left and one right. Verses drop back to riff, bass and drums.
                - Drums tight and punchy, half trap and half rock: strong kick on 1 and off beats, big snare, hats in eighths, crash on the first beat of the hook.
                """),
        Style(
            name: "Trap", also: ["dark trap", "808", "atl", "hard", "metro", "future", "21 savage"],
            text: """
                130–150 bpm, half-time. One minor chord or two; the melody carries the mood, natural minor. Harmonic minor only for a sinister, orchestral kind.
                - Melody: 1 or 2 bars, 4 to 8 notes, repeated. Low bell, dark piano, flute, plucked strings or a pad stab, between C3 and C5. Filter it darker than feels right.
                - Snare or clap on 3. Kick on 1, then a pattern that answers it, often steps 1, 4, 11 or 1, 7, 11, 14, the same every bar or every two.
                - 808 with every kick, long, tuned to the root, jumping up an octave or to the fifth at the end of a phrase.
                - Hats: steady eighths or sixteenths with velocity changes, a triplet or 1/32 roll leading into the snare or the next bar.
                """),
        Style(
            name: "Plugg", also: ["pluggnb", "plug", "summrs", "autumn"],
            text: """
                140–165 bpm, half-time, dreamy. Major 7ths and minor 9ths, two or four chords, held.
                - Soft Bell Pluck, FM Bell below C5, Sine Lead or an EP plays a simple floating tune; a warm pad underneath.
                - 808 Sub bouncy and melodic. Snare or clap on 3, kick sparse, hats sparse with triplet bursts, rim and percussion fills.
                """),
        Style(
            name: "Rage", also: ["playboi carti", "carti", "yeat", "trippie", "opium"],
            text: """
                140–170 bpm, half-time. One bar of bright Super Saw or Saw Lead chords in a bouncing offbeat rhythm, repeated without mercy, minor.
                - 808 Distorted, very loud, simple roots. Clap on 3, kick with the 808, hats plain, open hat off the beat. Three parts are enough.
                """),
        Style(
            name: "Drill", also: ["uk drill", "ny drill", "pop smoke", "central cee", "headie"],
            text: """
                138–145 bpm. Minor, tense, one or two chords.
                - Snare on beat 3 of one bar and on beat 4 of the next, always alternating like that. Hats in 3+3+2: steps 1, 4, 7, 9, 12, 15, with triplet stutters.
                - 808 is the second lead: long gliding notes. Overlap two notes to slide, up or down a fifth or an octave, usually into beat 4.
                - Dark piano, Spiccato Strings, Cellos or a choir in a sparse 2-bar figure. Soft percussion fills the gaps.
                """),
        Style(
            name: "Boom bap", also: ["hip hop", "hip-hop", "90s", "old school", "jazzy", "jazz rap", "j dilla", "nas"],
            text: """
                84–96 bpm, swing 56–62, a touch late. Two bars lifted from a record is the whole harmony: Rhodes, piano, horn or guitar with 7ths and 9ths, filtered dark.
                - Best from a recorded loop, chopped into slices and played in a new order. Otherwise Suitcase EP or Lo-fi Piano, chords short and a little behind.
                - Snare hard on 2 and 4. Kick on 1, a push just before 3 and one after it, like steps 1, 8, 11. Hats in swung eighths, ghost snares barely audible.
                - Upright Bass or Finger Bass follows the kick and walks up into the next chord.
                """),
        Style(
            name: "Lo-fi", also: ["chill", "study", "lofi", "chillhop"],
            text: """
                70–88 bpm, swing 55–60, 10–20 ms late, humanize 8–12. Maj7, m9 and 13 chords in a loop of two or four.
                - Felt Piano, Lo-fi Piano or a soft guitar plays rolled chords; a short pentatonic answer above. Warm, nothing bright.
                - Soft kick, dull snare or rim on 2 and 4, quiet hats, simple round bass on the roots.
                """),
        Style(
            name: "R&B", also: ["rnb", "soul", "neo-soul", "neo soul", "slow jam", "sza", "brent faiyaz", "the weeknd"],
            text: """
                60–75 or 85–100 bpm, laid back. m9, maj9, 11 and 13 chords that move by small steps; a dominant leading home.
                - Suitcase EP or a clean guitar loop with space, pad underneath. Snap or soft snare on 2 and 4 (or on 3 in half-time), syncopated kick, quick quiet hat doubles.
                - 808 Sub or Finger Bass, long and melodic at phrase ends.
                """),
        Style(
            name: "Afrobeats", also: ["afro", "afropop", "afrobeat", "burna", "wizkid", "rema", "tems"],
            text: """
                98–112 bpm, light swing. Warm and flowing, major or minor, three or four chords with 7ths and 9ths.
                - The groove is the 3–3–2 feel: rim or snare on steps 4, 7, 12, 15 or in the clave 1, 4, 7, 11, 13. Kick soft on 1 and off beats. Shaker runs through, accents on the offbeats. Congas answer.
                - Plucked guitar or marimba in a rolling 1-bar figure, soft EP chords, Log Drum or a round bass playing short syncopated notes with rests. Repeats all the way; percussion does the changing.
                """),
        Style(
            name: "Amapiano", also: ["log drum", "south african"],
            text: """
                110–115 bpm. Long sections that build. Jazzy m9 and m11 keys, held and stabbed.
                - Log Drum is the star: a syncopated 2-bar phrase with jumps of a fifth or octave. Constant shaker in sixteenths, soft kick on every beat or missing, rim and percussion off the beat.
                """),
        Style(
            name: "Dancehall", also: ["dancehall pop", "sean paul", "riddim", "reggae pop", "tropical", "vybz", "caribbean", "bashment"],
            text: """
                90–110 bpm. Minor or major, two to four bright pop chords.
                - The beat is kick on 1 and 3 with the snare or clap on steps 4, 7, 12, 15, or kick on 1, 4, 7 and snare on 5 and 13 for the harder, older feel. Straight, not swung. Rims, toms and shakers fill.
                - Pop version: bouncy Tropical Pluck, piano or synth chord stabs that hit between the snares, Analog Bass or a deep sub playing short notes with the kick, bright lead or vocal chop answering in the hook, claps layered with the snare.
                """),
        Style(
            name: "Reggaeton", also: ["dembow", "latin", "perreo", "bad bunny", "latin trap"],
            text: """
                88–100 bpm. Minor, two to four chords.
                - Dembow: kick on every beat, snare on steps 4, 7, 12, 15, all the way through. Change its sound between sections, not its rhythm.
                - Bass short and round on the kicks. A plucked, bell or guitar hook of one or two bars, dark pad behind it.
                """),
        Style(
            name: "House", also: ["deep house", "dance", "piano house", "tech house"],
            text: """
                120–128 bpm. Two or four m7 or m9 chords moved in parallel, stabbed off the beat.
                - Kick on every beat, clap on 2 and 4, open hat between the kicks, shaker or closed hat in sixteenths with light swing. Bass between the kicks, one bar long.
                - Change one thing every 8 bars; filter opening over 8. Duck chords and bass to the kick.
                """),
        Style(
            name: "UK garage", also: ["garage", "2-step", "2 step", "ukg", "pinkpantheress", "speed garage"],
            text: """
                130–136 bpm, swing 58–64. Kick on step 1 and step 11, snare on 5 and 13, skippy hats and rims between.
                - Reese Bass or a round organ bass that jumps, chopped vowels, lush minor 9th chords in short stabs.
                """),
        Style(
            name: "Jersey club", also: ["jersey", "club"],
            text: """
                130–145 bpm. Five kicks a bar on steps 1, 5, 9, 12, 15. Clap on 5 and 13 or with the kicks. Vocal chops, bed-squeak-like percussion, a simple sad chord loop on top.
                """),
        Style(
            name: "Techno", also: ["dark techno", "industrial", "minimal"],
            text: """
                128–145 bpm. One or two notes are enough harmony. Kick on every beat, rumble between kicks, hat off the beat, one stab or sequence that changes only in tone.
                - Automate filter and reverb over 8 or 16 bars instead of adding notes.
                """),
        Style(
            name: "Drum & bass", also: ["dnb", "jungle", "liquid"],
            text: """
                170–176 bpm. Kick on step 1 and step 11, snare on 5 and 13, ghosts between; a real break loop underneath helps a lot.
                - Harmony at half speed: long maj9 or m9 pads or piano. Reese Bass or sub in long notes with a reply every second bar.
                """),
        Style(
            name: "Phonk", also: ["drift", "memphis"],
            text: """
                120–160 bpm. Dark and blown out, one minor chord or a semitone shift.
                - Cowbell riff of one or two bars, jumping an octave: Detuned Lead or the Phonk Kit's cowbell. 808 Distorted follows it. Heavy kick, clap on 2 and 4, busy hats.
                """),
        Style(
            name: "G-funk", also: ["west coast", "snoop", "dre", "ratchet", "mustard"],
            text: """
                88–100 bpm. Minor, one or two chords. Fat Analog Bass line that walks, clap on 2 and 4, swung hats, G-Funk Whistle high and thin over it.
                - The newer West Coast style: 95–105 bpm, three or four notes of dark piano or bell, claps on 2 and 4, offbeat "hey", very empty.
                """),
        Style(
            name: "Pop", also: ["radio", "ballad", "indie", "synthwave", "80s", "singer"],
            text: """
                70–128 bpm. The tune comes first and everything makes room for it. Four chords; a chord a beat early or another note in the bass keeps them fresh.
                - One rhythmic figure ties the instruments together. Verses thin, the hook opens up by register and width more than by more notes.
                """),
    ]
    /// Whole words only, so "dancehall" isn't taken for "dance".
    /// - Parameter whole: with what holds for every style. Asked for three styles in a row, that was sent three times.
    public static func find(_ q: String?, whole: Bool = true) -> String {
        let basics = whole ? self.basics : "(What makes a beat good: as you read it before in this chat.)"
        let w = " " + (q ?? "").lowercased().map { $0.isLetter || $0.isNumber || $0 == "&" || $0 == "-" ? String($0) : " " }.joined() + " "
        if w.allSatisfy({ $0 == " " }) {
            return basics + "\n\nStyles with their own notes: " + styles.map(\.name).joined(separator: ", ") + "."
        }
        func score(_ s: Style) -> Int {
            ([s.name.lowercased()] + s.also).reduce(0) { $0 + (w.contains(" \($1) ") ? 2 + $1.count : 0) } + s.name.lowercased().split(
                separator: " "
            ).filter { $0.count > 2 && w.contains(" \($0) ") }.count * 2
        }
        let hit = styles.map { ($0, score($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(2)
        return basics + "\n\n"
            + (hit.isEmpty
                ? "No notes for \"\(q!)\" as such. Don't take the nearest style for it. Hear two or three of their songs with reference, and look up on the web who produces them and what they sample. Styles with notes: \(styles.map(\.name).joined(separator: ", "))."
                : hit.map { "\($0.0.name.uppercased())\n\($0.0.text)" }.joined(separator: "\n\n"))
    }
}
