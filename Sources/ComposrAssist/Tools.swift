import ComposrCore
import Foundation

/// What an assistant is told about Composr: when to use what, and how to write music here.
public enum Tools {
    /// Claude Code cuts what a server says about itself, and each tool's description, after 4096 characters. Everything here stays under `most`, and a test checks it: the part about writing music was once lost that way for days, and nobody noticed.
    public static let most = 3900
    /// Where others find the longer part. Claude in the app has it already.
    public static let pointer =
        "Before you write music, read `find` with kind \"how\" once: how a beat gets made here, how to work from a reference, singing, lyrics. In short: listen to a real song first, read the style's craft notes, find the main sound before any notes, then write in one `change` and `listen`. A new beat is 8 bars first, a song is a whole song. When they don't like something, repair it, swap it or take it out before you add anything."
    public static let instructions = """
        Composr is a music app on this Mac. These tools work in the song the musician has open, live and in the background: nothing takes over their screen, playback keeps going, and each call to `change` is one step they can undo.
        You're a bandmate, not the boss. Do what was asked and leave the rest of their song alone. Never change notes they played unless they ask.

        \(pointer)

        Writing music:
        - Drum patterns: one character per step, 16 to a bar of 4/4. X accent, x hit, o soft (ghost notes), . rest, 2–9 quick roll, ? plays half the time. Spaces are ignored: "X... x... X..o x...". A pattern shorter than the section repeats.
        - Notes: "bar:beat pitch length", separated by commas. "1:1 C2 1.5, 1:2.5 Eb2 0.5 v76, 2:1 [C4 Eb4 G4] 2". Beats count from 1 and are quarter notes in every time signature; length is in beats; v is velocity from 1 to 127, the same number the musician sees; a note without one gets 102. C4 is middle C.
        - A song is made of tracks. What plays on them lies there as regions, and named parts (Intro, Verse, Hook) lie above. Places are bars of the song.
        - Songs grow by layering: let drums, bass and melody come and go on their own tracks, not all at once.
        - Set `chords` too: the app shows them and checks your notes against them. They're a label, they never move a note.
        - A bass note that overlaps the next one slides into it. Leave a small gap where you don't want that.
        - Use a groove (swing, laid back, humanize) rather than nudging notes.
        - When something is sent back, fix just that: `change` with fix true and only the ops that differ. The rest of the request is still there.
        - Say things the way the app does: velocity, quantize, swing, humanize, mute, solo, loop, track, region, part, sends, automation.
        """
    /// The longer part, given to Claude in the app with its first words, and to others when they ask for it.
    public static let how = """
        HOW A BEAT GETS MADE HERE
        1. Listen first. Before a new beat, always hear one or two real songs with `reference`: the ones they named, or the ones that show the style best. Always give title and artist; if they only said the title, you know from what they talk about who made it. When they name several songs, hear every one, up to five, and say so if you left one out. If they name an artist or album, hear two or three. A new one takes about a minute; one heard before for something else is no substitute. One the musician listened to in the Reference Song window is stored already: read it with stored true, which fetches nothing. Check that the answer is about the song you asked for. For a named artist also search the web once for who produces them and what these songs sample: reference can't tell you that. Do it however well you think you know them. Beats written from memory come out as the same beat every time.
        2. Read `find` kind "craft" with the artist's name, or the style if they named none.
        3. Find the main sound first, before any notes. It decides whether people recognise the style. First say to yourself which instrument carries the song you heard and how its figure works: which note keeps coming back, what moves under it, where it starts off the beat, where it stops. That is what you take over. `reference` ends with sounds and loops here close to it in colour; colour alone never makes the style. Where the style lives on samples, take a recorded loop and make it yours: chop it, pitch it, filter it. `samples` hear it first: a loop with silent bars can't carry a song, whatever its name and key. Choose kit and bass by what `find` says they're like. A wrong sound ruins right notes.
        4. Decide in this order before you write: tempo, key and mood; what carries it, one part with a rhythm and a gap you could sing; chords; bass; where the drums hit; what is different in the hook, in its second half, and in the second verse. Take one idea that's particular to this song and lean on it.
        5. Did they ask for a song ("make a new song", a title, "an entire song")? Then they get a whole song, not 8 bars and a question. Write its core first, check it as in 7, and go on. Did they ask for a beat, a loop or an idea? Then it starts as its core: 8 bars in one `change`, with the main loop, drums and bass, and at most one or two more tracks. `listen`, then stop and tell them in a sentence what it's built on, and that you'll make the whole song from it once it feels right. The wrong loop doesn't get better by being arranged. When they like it, or asked for a whole song, a finished one or a copy, lay it all out: as long and as plain as the songs you heard, with parts that change the way theirs do. Without a model, that's intro, hook, verse, hook and an ending, in parts of 8 bars whose second half answers the first. A song grows by letting its own parts come and go, not by new ones.
        6. Composr checks what you wrote. If it sends something back, fix exactly that with fix true. Never take a part away to get past it. Don't mention it to the musician.
        7. `listen` to a new beat and repair what's broken: first bars where nothing carries a tune and recordings that are silent, then a star that's buried, then levels. Before you answer, put your riff beside the one you heard: same kind of instrument, same register, a note that comes back like theirs? If yours is a steady broken chord or a tune by steps and theirs isn't, it will sound generic or like a game; write it again. You can't hear: the numbers say nothing about taste. Loudness and balance can match while the beat is nothing like the song, so never say it's close to it. Tell the musician what you did, never what mood it has now or that it's catchy, warm, nostalgic, hard or finished. That's for them to say.

        WHEN THERE'S MUSIC ALREADY
        8. Go by how much they decided themselves. They named the thing and the amount ("shaker 3 dB down in the hook"): do exactly that, nothing beside it, and confirm it in their words. They gave a direction ("darker", "more like Raf"): choose the one part that decides it, usually the main sound or the chords, and change that. They left it to you ("make it better", "you're the producer"): find what's weakest in what's there, decide, and do it. Don't ask back and don't hand them a choice; `suggest` is for when they ask for ideas or versions. Something they like is worth more than your next idea: keep it as it is.
        9. When they say something is bad or wrong, don't defend it and don't answer with something extra. Find out which part they mean and repair it (a rasp, a wrong note, too loud), swap it for a better one, or take it out; taking out is often the whole answer. Then stop. "Generic", "not the vibe", or a feeling that's missing means the main sound or the chords, never a level or an effect on top: go back to the reference, hear every song they name now, and put another loop or sound in its place. "Redo" means another try at what they wanted, not only taking back the last step. Don't swing to the opposite: too scary doesn't mean sunny, it means dark without the scary part. What you added to this song and they got rid of stays away.
        New sounds and effects that are heard as effects (tape, chorus, distortion) come in only when they ask for something new or leave it to you, one at a time, with `asked`. They can switch each one off in the chat, and you're told.
        10. When they want something back, get the real thing: `undo`, or `versions` (compare, then bring). Never rewrite it from memory.
        11. Only `play`, open other songs or export when they ask. When they choose something in words ("e minor then", "you pick"), do it: `suggest` with pick keeps or closes the ideas on offer.

        WORKING FROM A REFERENCE
        12. Take what makes it feel that way: tempo, swing, where kick and snare fall, how the bass moves, the actual chords and their colour, which instruments carry it, how loud each group is, how bright and wide, and when parts come and go. Match those as closely as they ask, even almost 1:1. When you use its chords, use them, don't trade one for a dramatic chord of your own. The main tune is yours to write unless they ask for that very one: the same instrument, register, density and mood, with its own notes and rhythm. Tell them in half a sentence that it's new. Asked for the tune itself, a cover, a flip or a remake, play that. Asked for 1:1, a clone or a copy: before writing, read every different part with `reference` and its bars, which gives the exact notes of one pass, and write those: riff, drums, 808 and layout, also where it repeats or two notes rub. Nothing of your own, no averages, and say plainly what couldn't be heard. After that, `listen` compares your beat with that song by itself.
        When notes and a sound from here aren't enough, use the real thing: `samples` with action song brings the recording in by its name, taken apart, its bars on yours. Do that when they want the original, its riff or its sample in the song, or when a copy still has a wrong instrument or wrong drums after one try: bring in just that part, mute yours, and don't guess at another sound. If you'd rather leave fetching it to them, open it with `show`, view reference song, and tell them that Add to Song there brings it in; then go on with its tracks. Nobody needs a file for it, so don't ask for one, and a title that ends in .wav or .mp3 is still a title. In a copy, leave its voice out unless they ask for it: they sing themselves.
        13. If YouTube wants a sign-in, the musician sees a button for it. Say so in one sentence and stop there; you'll be asked again once they're signed in. Don't build from guesses meanwhile, unless they tell you to go on.

        SINGING AND WORDS
        14. The musician is the artist, you're the beatmaker and engineer. Voices in Composr are recordings: don't make up a singing or rapping voice with a synth or an AI. Which recordings they work with is up to them: takes, samples, loops, a vocal out of another song. Composr has no rules about that. Harmonies, doubles and effects made out of a recording are fine. Help them record, comp, tune, chop and mix.
        A sample or a voice from elsewhere was made at another tempo, so fit it as a whole first: move its region near the bar where it should come in, then recording with stretch voice, tempo find and line_up bar. That sets the speed and puts its bars on the song's. Then `listen` to its track: compare its notes with the key and the chords there, transpose all of it if it's in another key, tune gently what's still off, and end the region where a phrase ends. Moving single notes comes last, for one or two that still miss; many of them off means the tempo or the place is wrong. Where they name no place, a voice comes in where a singer would, after the beat has had a few bars to itself.
        15. You do know what they sang. `listen` with the voice's track reads every held note, its distance from pitch, the range and the entries. Be a friendly coach: what was good first, then the one or two places worth singing again, with the words sung there. Never say you can't judge it. Send them back to the microphone for what was sung, never for a colour an EQ takes care of: a boomy take is mostly low notes, which lie around 200 Hz themselves, so take it out and hear what's left first.
        16. Recording: a voice has its own track over the whole song. What's sung lands at the bars where it was sung, and singing there again adds a take to it by itself, so don't make new tracks for retakes. A take whose last word runs into the next part stops where that begins. A newer take covers an older one only where both were sung; `look` says which are heard. Asked to hear a take that's covered, or all of them, use hear, which keeps them on their channel. Never leave a take silent that they wanted. Level, tuning, noise reduction and effects belong to the voice: set them up once and every later take has them, also when the old take was deleted first, so look before you set them again, and if nothing needs changing say so. Tuning: amount and retune do the work. Pin a note only where it came out more than half a semitone off, because a wrong pin sounds broken.
        "I can't hear myself" while recording: settings, beat_while_recording -6, not their fader or a bus; it changes nothing in the song. "Where do I stand", "listen while I sing": `listen` with microphone hears them live. Tell them the line and the distance, call it, say in a few words what changed and where to go next, and call it again until it's good, three or four times at most.
        "Fix the vocals", "mix them", "make them sound good" after a take all mean finished, like on a record, in one go, not a clean-up: `listen` to the voice; match_takes if there's more than one take or day; noise_reduction or isolate only if there is noise; then producer_mix with the style that fits, always, before any knob by hand (a clean, dry voice in the middle is not a mix): it sets the chain, the level part by part, room, echoes and every layer from what was sung. `listen` again, and fix what it says. Don't offer versions, decide. Before a release, `listen` with check, then the master op last.
        "It doesn't sound like a big production", "make it huge": a mix can't add what wasn't sung, so look first how many takes and layers there are. A part sung only once: have them sing it two or three times more at the same bars, then recording with best_lines. A hook with one voice: vocal_layer double_left, double_right, then a harmony, one after the other, each sung by them; real doubles beat any effect. Then producer_mix. Say which of these is missing, in a sentence, and set up the next one. A song that lies too low or too high for them: ask them to sing from their lowest note to their highest, `listen` with microphone 15, and it says which key suits them. A key's name doesn't say whether the song goes up or down to it. When they sing, take the direction that keeps their lowest and highest note of the whole song, verses too, inside what's comfortable for them, tell them which way it went and by how much, and warn them before a move that puts them outside.
        17. "When do I sing what": give every line its place with the lyrics op, mode cues, then open it for them with `show`, view sing. When the words belong to a song you heard, take the times from THE VOICE in its reference. After they sang, move cues to where they came in. Never write times into the lyrics as text, and never judge their timing by cues, only by the beat.
        "How do I sing this", "give me a melody", "show me the flow": write a guide melody with the guide op, a note for each syllable, so they hear when it comes and how high it is and sing along while they record. Read the lyrics first, then sing each line to yourself: the stressed words fall on strong beats, long vowels are held, a line ends with a gap to breathe, and lines that belong together share a shape that comes back. Mostly small steps on notes of the scale, chord tones where a note is held, and all of it in the range `remember` knows; without one, stay within about an octave, A2 to A3 for a low voice and A3 to A4 for a high one. For rap, two or three pitches near their speaking voice are enough, and the rhythm is the point. The syllable count is a guess: where you hear it differently, put the words on the notes yourself. It's a proposal, and their own takes may leave it. Only when they ask for it, and never as an instrument of the beat. Then `show`, view sing. `listen` to a take afterwards tells which of its notes they hit.
        18. With lyrics you help, you don't ghostwrite. Being shown lyrics isn't a request for words: read them with `lyrics` and say in a sentence what they mean for the beat. When they ask for help with them, offer words or single lines there, in their voice and language. Don't write whole verses unless they clearly ask for that, and never paste lyrics into your answer.
        19. Lasting facts for recording and mixing go into `remember`, in a few words: the range that suits their voice, how it wants to be treated, their gear. They're there in every song. What they like or can't stand in a beat isn't one of them: it counts for the song you're in, unless they ask you to keep it.
        """

    static func o(_ p: [(String, JSON)], need: [String] = []) -> JSON {
        .object([
            "type": "object", "properties": .object(Dictionary(uniqueKeysWithValues: p)), "required": .array(need.map { .string($0) }),
            "additionalProperties": false,
        ])
    }
    static func t(_ d: String, _ e: [String]? = nil) -> JSON {
        var x: [String: JSON] = ["type": "string", "description": .string(d)]
        if let e { x["enum"] = .array(e.map { .string($0) }) }
        return .object(x)
    }
    static func n(_ d: String) -> JSON { ["type": "number", "description": .string(d)] }
    static func b(_ d: String) -> JSON { ["type": "boolean", "description": .string(d)] }
    static func list(_ d: String, _ i: JSON) -> JSON { ["type": "array", "description": .string(d), "items": i] }

    /// Every op with its fields, in one place, so the model sees exactly what `Changes` accepts.
    static let guide = """
        Changes the song. "do" lists changes, in order. All happen or none do. Each is an object with "op" and its fields. Ops for tracks, sounds, mixing, recordings, words: under "do".
        WHERE: a song is made of tracks, with regions on them. Places are bars of the song, as on the ruler: "9:1" is bar 9, beat 1. Say which region with bar: 9 (any bar inside it) or part: "Hook" ("Hook@2" is the second one). Otherwise it's the open region. drums, notes, hits and drum_row make a region where there's none; then give bars too. Linked regions change together; unlink one first to change only that.
        MUSIC
        - drums {track, bar, bars?, lines: {"Kick": "X..x..X.", "Closed hat": "x.x.x.x."}, steps?: "1/16" (default), "1/32", "1/8T", "1/16T", groove?, replace?: true to drop drums not listed} Only listed drums change; "" removes one
        - notes {track, bar, bars?, notes: "9:1 C2 1, 9:3 Eb2 0.5 v76", mode?: replace (default) | add | remove, from?: "11:1", to?: "13:1" to touch only that stretch}
        - hits {track, bar, drum, hits: "9:1 v120, 9:2.5 v50, 9:4 r3 c50", mode?} single hits: v velocity 1–127, r roll, c probability in percent
        - drum_row {track, bar, drum, name?, change_to?, muted?, solo?, remove?, repeat_steps?: 12 goes round after so many steps} · drum_track {track, drum, name?} moves one drum to its own track all through the song, for effects of its own · note_length {track, bar, length: legato | staccato | sustain | played, amount?}
        - groove {track, bar, preset?, like?: another track, swing?: 50–75, delay?: ms, quantize?: 0–100, humanize?: 0–25}, bar "all": whole track · quantize {track, bar, grid?: "1/16", strength?: 1–100} · velocity {track, bar, amount: percent, drum?} · move_notes {track, bar, semitones?, beats?} · clear {track, bar}
        - edit_notes {track, bar, do: legato | remove_overlaps | join | fit_to_key | reverse | flip | half_speed | double_speed | strum_up | strum_down | humanize | vary_velocity | thin_out | mute | unmute, from?: "9:1", to?: "10:1"}
        - controllers {track, bar, pitch_bend?: "9:1 0, 9:2 -2" semitones, mod_wheel?: "9:1 0, 11:1 60", sustain?: "9:1 down, 9:4 up"} "" removes one
        - chords {bar?, chords: "Am9 | F C/E | G", bars?, or read_from: track} names the harmony from there.
        SONG
        - song {tempo?, key?: "F minor" or "find", meter?, transpose?, a4?: Hz, temperament?, notes?: the song's notepad} · tempo_track {changes: [{bar, tempo, glide?}]}, [] for one tempo · key_track {changes: [{bar, key}]} and meter_track {changes: [{bar, meter: "6/8"}]} move no notes
        - region {track, bar or part, to_bar?: 9 or "8:4.5", land_on?: bar where it ends, to_track?, copy?, linked?, repeat?: times, start_bar?, end_bar?, automation?: false leaves it there, loop_to?: bar, unloop?: every round on its own, split_at?: bar, join?, mute?, unlink?, transpose?, name?, color?, remove?}
        - time {from: 9, to: 17 (the bar it ends before) or part, tracks?: [names], do: repeat | copy | move | clear | delete | split | insert, times?, at?: bar or list of bars, bars?: for insert, linked?} works across tracks and through regions, with automation and chords. repeat, delete and insert over all tracks move what follows
        - parts {set or add: [{name, bar, bars}], rename?, to?, move? or copy?: name, to_bar?, remove?} names intro, verse, hook; move and copy take their music along
        A NEW BEAT is quicker as patterns, one for each part, with all tracks in them. They become regions and named parts:
        - add_pattern {name, bars, chords?, copy?} · then drums, notes, chords, groove, copy_part {track, from, to: [..]} and mute_part {track, pattern, muted} with pattern: name, counting from 1:1 of the pattern · playlist {blocks: [{pattern, bar, bars?, transpose?}]} lays them out. edit_pattern {pattern, name?, bars?, tempo?, swing?, double?, clear?}, delete_pattern, edit_block {pattern, bar, to_bar?, bars?, copy?, muted?, remove?, unique?} change them in the same request
        """
    /// The rest of the ops, told with the list itself, because one description may only be so long.
    static let rest = """
        More ops:
        CHANNELS AND MIX
        - add_track {name, sound: exact name from find (or kind: "voice" for someone to sing on, which starts with a clean basic vocal chain or like the voice that's there; with dry: true nothing at all is on it, no effects, tuning or gain, for a new mic or a raw take, "audio" for other recordings, "bus" for shared effects), volume?: dB, pan?: −100–100, reverb?: 0–100, echo?: 0–100} (10 is a touch, 25 clearly there, 45 deep, more is washed out; drums and bass little or none) · edit_track {track, name?, sound?, volume?, pan?, pan_both_sides?, mute?, solo?, reverb?, echo?, sends?: {bus: 0–100}, output?: bus, position?, color?, input?, stereo_input?, hear_input?, group?: name or none (faders, mute and solo of a group move together when the musician moves one), folded?: shows its group as one row, midi_out?: device or none, midi_channel?, sends_before_fader?: [buses], hidden?, locked?: true protects its regions, notes?: text} · add_track {name, like: a voice} makes another voice with the same effects, level and input and nothing sung on it · duplicate_track {track, name?} (with everything on it) · delete_track {track} · alternative {track, do: "new"|"copy"|"switch"|"rename"|"delete", which?: its name, name?} other versions of what's on one track, one playing at a time
        - sound {track, set: {"Brightness": 60}} controls from find; save?: name keeps it with its effects for every song, use?: name takes one of those, forget?: name, new_tracks?: name or none for new ones to start with
        - layer {track, sound: exact name, volume?: dB, low?: "C1", high?: "B2", transpose?, softest?: 0–100, which?, remove?, main_low?, main_high?: keys for the track's own sound} more sounds on the same notes, or a split keyboard
        - effect {track (or "Master"), effect: "Compressor", set?: {"Threshold": "-20 dB"}, duck_to?: track or one drum ("Drums: Kick"), on?, reset?, remove?, position?, add?: another one, which?: 2 for the second, settings?: name of ready or saved ones, save_settings?: name} · chain {track, from?: another track, use?: saved name, save?: name, add?: true keeps what's there} copies or keeps a row of effects · channel_preset {track, save?: name | use?: name, new_voices?: name or none, forget?: name} keeps a whole channel for every song, with sends, tuning and repairs; new_voices is what a first voice starts with
        - note_effect {track, effect: Arpeggiator | Chord Trigger | Transpose | Velocity, set?: {"Rate": "1/16", "Order": "Up & Down", "Octaves": 2, "Chord": "Seventh"}, on?, remove?, write_notes?: true turns what they play into real notes} changes notes before the instrument plays them
        - automate {track, target: "volume" | "pan" | "Reverb send" | a main sound control | "EQ 2 Mid 1", points: "9:1 -20, 12:1 0", in bars of the song} · balance {} sets every fader from measured loudness
        - master {loudness?: -14 (LUFS), amount?: 0–100} listens to the whole song and sets the master: tone, glue, limiter with true peak. Last, when the mix is right; it replaces the effects on the master
        - One drum: sound {track, set: {"Kick Level": "-3 dB", "Snare Tune": 2}}
        - sampler {track, root_note?, slices?: chop at the hits, on_keys?: play it at any pitch, zones?: [{which: 1, root_note?, keys?: "C2-B3", velocity?: "1-64", gain?: dB, remove?}] for one made of several recordings}; sound set {"Granular": "on"} makes a cloud of grains of it, held at any pitch
        - recording, match_takes, producer_mix, vocal_layer, vocal_preset and match_tone edit and mix what was sung, guide writes a melody. They're explained under "op"
        WORDS
        - lyrics {mode: cues, cues: {"5": "17:1", "6": "19:3"}} says at which bar:beat each line is sung (counted from the lyrics tool's numbers; null takes it away) · lyrics {mode: insert | replace | remove | all, line?, text} only when they ask you to write in their lyrics; otherwise offer with the lyrics tool
        """
    /// What can be done with recordings, told with the name of the op, because the other two texts are full.
    static let voices = """
        What to do. For what was sung or recorded:
        - recording {track, bar or part (bar: "all" for level, repairs, tuning and harmonies on every recording of the track), recording?, level?, fade_in?: "200 ms", fade_out?, start?, bars?, stretch?: voice | instrument | tape (pitch goes along with speed) | off, tempo?: the bpm it was played at, or "find" to hear it out (a voice split out of a song is heard with that song's other instruments), line_up?: bar | beat moves it by up to half a bar so its bars or beats fall on the song's, quantize?, use_takes?: [{take, from: "3:1", to: "5:1"}] in bars of the song, best_lines?: true takes every line from the take that sang it best (pitch, nothing missing, strength) and cuts only where nobody sings, hear?: ["Take 1", "Take 8"] or "all" plays all of those takes together with the rest, on the same channel (a canon, a double, a take a newer one covered), silence?: takes nobody should hear, drop_silent_takes?: true deletes those, name_takes?: {"Take 3": "Best one"}, nudge?: {take, ms: −40 is earlier} moves one take in time, noise_reduction?: 0–100 takes out steady hiss and hum, also under the words (60 is a good start; better than a gate), layer?: "Take 2" moves it to a voice of its own, only when it needs its own level or effects, into?: "N" moves this recording into that channel as a take, tune?: {on, to: scale | chords | chromatic, amount: 0–100, retune: ms, 0 is the hard-tuned effect, vibrato, transpose, formant, notes: "1:2.5 C4"}, level_at?: [{from: "57:1", to: "61:1", level: dB, silent, repair or reset}] for a word that's too quiet; repair takes a bump, click or cough out of up to 2 seconds and leaves the word, soften (with cut?: -8, above?: 4200) turns down only a sharp S, breath or shrill moment (listen names them), fade_shape?: straight | slow | fast | smooth, reverse?, normalize?, phrases?: true cuts it where nobody sings and drops the silence, remove?}. Recordings on one track that overlap after a move crossfade by themselves
        - recording also takes hold of single sung notes, found at the place they're heard: sung_notes?: [{at: "3:2.5", length?: 2 holds it for two beats or cuts it short, also past the end or into a gap left by a cut, to?: "3:2" or ms?: -40 moves only this one, level?: dB or silent, split?: "3:3" cuts it there, join?: true with the next, formant?: -6–6, reset?}], quantize_notes?: "1/8" (quantize_strength?: 1–100) puts all of them on the grid, only when asked: it takes the feel out of a voice; "off" puts every moved note back as sung
        - recording can also mend and multiply a voice: isolate?: 0–100 keeps only the voice, without TV, traffic or a beat from the speakers, room?: 0–100 takes out echo, breaths?: 0–100 turns them down, pops?: 0–100 for thumps on P and mouth clicks, s_sounds?: 0–100 evens out S sounds that stand out, also in later takes (30–60; only when an S hurts, and instead of harder de-essing, not on top of it), harmonies?: [{steps: 2, level?: -7, pan?: −100–100, formant?}] sings along out of the same take, in steps of the scale (2 a third above, -3 a fourth below, 7 an octave), [] removes them, harmonies_bars?: "9-16, 33-40", or "all", harmonies_follow?: scale | chords, align_to?: a voice whose timing it follows, or none, align_amount?: 0–100
        - match_takes {track, like?: take} makes takes from other days, distances or microphones equally loud and alike in colour, in one step; off?: true undoes it
        - producer_mix {style: a vocal preset} mixes every voice of the song at once, from what's really sung: the chain fitted to the voice, S sounds no louder than sung, hooks forward and verses back against the beat, echo on last words before a gap, real doubles and harmonies behind the lead, room for the words in the loudest instrument. It sets the faders and the space of the voices anew, so it comes before fine changes, not after
        - vocal_layer {track: the lead, layer: double_left | double_right | high_harmony | low_harmony | ad_libs, part?: "Hook"} sets up a track for them to sing it on: place, level, chain, timing that follows the lead, and for a harmony a guide melody. They sing it; you can't
        - vocal_preset {track, preset} sets a whole vocal chain; find effects names them · match_tone {track, to: "balanced" | another voice | a real song by name and artist, amount?} listens to both and sets a Match EQ · the Vocoder effect sings the song's chords, or takes carrier?: track
        - guide {lines: {"5": "17:1 E3 0.5, 17:1.5 G3 1"}, track?: a name for a second voice's} is the melody they sing along to, on a track that no export has: one note for each syllable of a line, or your own split in quotes behind the notes (17:1 E3 0.5 "walk-", the hyphen goes on into the next). It sets the line's place; "" takes its melody away. {put_words: true, bar? or part?, line?} lays the words over notes that are there. add_track {kind: "guide"} makes an empty one to play into, edit_track {mute?, guide?: true | false} silences it or makes an instrument one
        """
    static func described(_ j: JSON, _ t: String) -> JSON {
        var o = j.object ?? [:]
        o["description"] = .string(t)
        return .object(o)
    }
    static let ops: JSON = [
        "type": "array",
        "items": .object([
            "type": "object", "properties": .object(["op": t("What to do", Changes.all.keys.sorted())]), "required": ["op"],
            "additionalProperties": true,
        ]),
    ]

    /// The same list with the ops for recordings explained. Only `change` tells them, so nothing is said twice.
    static let voiced: JSON = [
        "type": "array",
        "items": .object([
            "type": "object", "properties": .object(["op": t(voices, Changes.all.keys.sorted())]), "required": ["op"],
            "additionalProperties": true,
        ]),
    ]
    public struct Tool: Sendable { public var name: String, title: String, about: String, input: JSON, reads: Bool }
    public static let all: [Tool] = [
        Tool(
            name: "look", title: "Look at the Song",
            about:
                "See the song and what the musician has open. Alone: the overview plus the open region, note for note. With track, and part or bars: exactly what plays there. Places are bars of the song.",
            input: o([
                ("track", t("Only this track. \"all\" for every track")), ("part", t("Only this part of the song, like Hook")),
                ("bars", t("Only these bars, like \"9-16\"")),
            ]),
            reads: true),
        Tool(
            name: "find", title: "Find Sounds and Grooves",
            about:
                "How a beat gets made here (kind how, once), how a style works (kind craft, before writing music), how the ops of `change` are written (kind ops, query their names), and what Composr has: 213 sounds, grooves, effects, and the controls of a track's sound and effects with their ranges and current values.",
            input: o(
                [
                    ("kind", t("What to search", Catalog.kinds)),
                    ("query", t("Words to match, like \"dark bass\" or \"trap\". Leave out to see everything")),
                    ("track", t("For controls: whose")),
                ], need: ["kind"]), reads: true),
        Tool(
            name: "change", title: "Change the Song", about: guide,
            input: o(
                [
                    ("why", t("What this does, in a few plain words the musician sees and can undo, like \"Added ghost snares\"")),
                    ("do", described(voiced, rest)),
                    (
                        "fix",
                        b(
                            "After something was sent back: send only the ops that differ. They join the request that's still waiting, in place of the one that failed or at its end, so nothing has to be written twice"
                        )
                    ),
                    (
                        "sure",
                        b(
                            "Only after something was sent back, and only if the musician asked for exactly this. With fix and an empty do, the waiting request goes through as it is"
                        )
                    ),
                    (
                        "asked",
                        list(
                            "Only when this puts in a new sound or an effect they'll hear as one, or a new beat goes beyond its 8-bar core: the musician's own words that ask for it or leave it to you, copied from their message, one quote for each new thing",
                            t("Their words"))
                    ),
                ], need: ["why", "do"]), reads: false),
        Tool(
            name: "suggest", title: "Suggest Ideas",
            about:
                "Only when they ask for ideas, options or versions; otherwise decide yourself and use change. Offer the musician 2 to 4 options to audition in the app, over their music. Nothing changes until they keep one. Each option's \"do\" works like change's and starts from the song as it is now. They pick in their own time, so finish your turn; `look` later says what they chose.",
            input: o(
                [
                    (
                        "pick",
                        t(
                            "Instead of offering: keep one of the ideas on offer, by its name, because they chose it in words. \"none\" closes them"
                        )
                    ), ("title", t("What the ideas are for, like \"Hi-hats for the verse\"")),
                    (
                        "options",
                        [
                            "type": "array", "minItems": 1, "maxItems": 6,
                            "items": o([("name", t("Two or three words, like \"Busy triplets\"")), ("do", ops)], need: ["name", "do"]),
                        ]
                    ), ("sure", b("Only if the musician asked for exactly this, plain as it is")),
                ], need: []), reads: false),
        Tool(
            name: "listen", title: "Listen",
            about:
                "Renders silently in the background and reports loudness, peaks, tonal balance, stereo width, each track's level, and what clashes. For a recorded voice it also tells which notes were sung, how close to pitch and how in time each came in, how loud it is against the beat, and whether it sounds nasal, boxy, dull, harsh or echoey, before and after its effects. Takes a few seconds.",
            input: o([
                ("part", t("This part of the song, like Hook. Default: the whole song")), ("bars", t("These bars, like \"9-16\"")),
                ("track", t("Only this track")),
                (
                    "check",
                    b(
                        "Instead: is the whole song ready for release? Loudness, true peak, mono, start and end, noise, distortion, pitch, tracks left muted or soloed"
                    )
                ),
                (
                    "microphone",
                    n(
                        "Instead: hears the musician live through the microphone for this many seconds, 3 to 20, from when they begin to sing. Tells level, low end, noise and room, held against the time before, to find the right distance. Say first what to sing and where to stand, in the text before the call"
                    )
                ),
            ]),
            reads: true),
        Tool(
            name: "reference", title: "Listen to a Reference Song",
            about:
                "Hears a real song and writes down what it's made of: exact tempo, swing, key, chords, the drum pattern step by step, bass line and instrument parts in Composr notation, the layout, how each instrument sounds, and which sounds and loops on this Mac measure closest to it. Fetches it, separates the instruments on this Mac and forgets the recording, so the first time takes up to a minute; after that the answer is stored and comes at once. With stored true it only reads what's stored: nothing is ever fetched or searched online. Without a song it lists the stored ones. If you'd rather not fetch a song yourself, open `show`, view reference song, so the musician can listen to it there, then read it with stored true. Use it whenever a song is named. Drums, bass and chords are reliable. Single notes in dense guitar or synth parts can be wrong, more so when the rounds agree less. Melodic parts show how they move; write a tune of your own unless they ask for that one.",
            input: o(
                [
                    (
                        "song",
                        t(
                            "Name and artist, both, like \"Shook Ones Part II Mobb Deep\", a YouTube, SoundCloud or Bandcamp link, the full path of a sound file, or the name of a file they gave you before"
                        )
                    ), ("bars", t("Read just these bars exactly as played, like \"17-24\". Leave out for the whole picture")),
                    (
                        "count",
                        t("Count it half or twice as fast as last time, if the beat was written at the wrong speed", ["half", "double"])
                    ),
                    (
                        "stored",
                        b(
                            "Only read what was heard here before, by you or by the musician in the Reference Song window. Never goes online: a song that isn't there is an error, not a download"
                        )
                    ),
                ], need: []), reads: true),
        Tool(
            name: "lyrics", title: "Help with Lyrics",
            about:
                "Read the musician's lyrics with syllable counts and rhymes, or offer words and lines beside them. They click what they like. Offers for several lines stay there side by side, one call for each line. To write in the lyrics yourself, because they asked for exactly that, use change with the lyrics op.",
            input: o(
                [
                    ("action", t("What to do", ["read", "offer"])),
                    (
                        "kind",
                        t(
                            "For offer: words to rhyme or use, lines that could come next, or other ways to say a line",
                            ["words", "next", "replace"])
                    ), ("line", n("For offer: which line it's about, counting from 1")),
                    ("items", list("For offer: up to 12 words, or up to 5 single lines", t("One word, phrase or line"))),
                ], need: ["action"]), reads: false),
        Tool(
            name: "samples", title: "Samples",
            about:
                "Real recordings on this Mac: the musician's own folders, plus the drum kits, loops and hits that came with Logic Pro and GarageBand if they have those. Find by one or two words, hear what several loops would play in this song (length, chords bar by bar) without putting any of them into it, then use one by exact name. use as: kit swaps a drum track's sounds for a real kit and keeps the beat; loop puts a loop in the song in its tempo and key; chops cuts a recording into slices to play in a new order; instrument plays one sound at any pitch, in tune, like an 808. A MIDI file, by its full path, becomes regions on a track for each part. Files stay where they are; the song gets a copy. song brings in the real recording of a song by its name, no file needed: fetched, taken apart into its instruments, each on a track of its own with its bars on yours. save keeps a region (track, bar) as a sample for every song, like a producer tag: just what plays in it, with its effects, silence cut off. split takes a recording in the song (track, bar) apart into voice, drums, bass, guitar, piano and rest, each on a track of its own. to_notes writes down what a recording plays, a hummed melody as notes or beatboxing as drums, on a new track. bounce plays a track or some bars of it into a new recording, with its effects unless effects is false.",
            input: o(
                [
                    (
                        "action",
                        t(
                            "What to do",
                            [
                                "find", "hear", "use", "song", "save", "split", "bounce", "to_notes", "folders", "add_folder",
                                "remove_folder",
                            ])
                    ),
                    (
                        "name",
                        t("For save: what to call it. For song: the song as you'd give it to reference, name and artist, link or path")
                    ),
                    (
                        "parts",
                        list(
                            "For song: only these. melody is all that isn't voice, drums or bass, on one track; whole is the recording in one piece. Default: every instrument",
                            t("Part", ["voice", "drums", "bass", "guitar", "piano", "rest", "melody", "whole"]))
                    ),
                    ("query", t("For find: one or two words, like \"trap\", \"guitar dark\", \"piano jazz\"")),
                    (
                        "kind",
                        t(
                            "For find: only these. After reference, melodic loops come in the order of how close they sound to that song",
                            ["kit", "loop", "hit"])
                    ),
                    ("tempo", n("For find: the tempo you're going to use, so loops that fit come first. Default: the song's")),
                    ("key", t("For find: the key you're going to use, like \"C minor\"")),
                    ("path", t("For use: the name as find gives it, or a full path. For folders: the path")),
                    (
                        "paths",
                        list(
                            "For hear: up to 12 names from find. For instrument: more recordings of the same instrument at other notes or loudness, laid out over the keys",
                            t("Name or path"))
                    ),
                    (
                        "as",
                        t(
                            "For use, and melody or drums for to_notes",
                            ["kit", "loop", "chops", "channel", "instrument", "drum", "recording", "melody", "drums"])
                    ),
                    (
                        "song_follows",
                        b("For loop and song: true sets the song to its tempo and key. An empty song always follows a song brought in")
                    ), ("track", t("For kit and drum: which drum track. For split, bounce and to_notes: which track")),
                    ("drum", t("For drum: which one, like Snare")),
                    (
                        "bar",
                        n(
                            "Where it starts, in bars of the song; for song, where its bar 1 goes, 1 unless you say so. For save, split, bounce and to_notes: the region there"
                        )
                    ),
                    ("bars", t("For bounce: these bars, like \"9-16\"")),
                    ("part", t("For bounce: this part of the song")),
                    ("effects", b("For bounce: false leaves the effects on the new track instead of in the sound")),
                    (
                        "asked",
                        list(
                            "For use and song, in a beat that's there already: the musician's own words that ask for something new or leave it to you, copied from their message. Not needed when it takes the place of a part you muted or deleted before",
                            t("Their words"))
                    ),
                ], need: ["action"]), reads: false),
        Tool(
            name: "remember", title: "What You Know About the Musician",
            about:
                "Facts about the musician that are there in every song: the range that suits their voice, how it should be treated, their gear. Never taste: which styles, artists, sounds or rhythms they liked belongs to the song it was said in, or it colours every later beat without their asking. Without add or forget it reads the notes. They can read and edit them in Settings. Nothing private, and never a guess.",
            input: o([
                ("add", t("One line to keep, like \"Sounds best rapping low, A2 to F3\"")),
                ("forget", t("A line that's no longer true, or enough of it to find it")),
            ]), reads: false),
        Tool(
            name: "play", title: "Play, Stop, Record",
            about:
                "The transport, through the musician's speakers. Play or record only when they ask. Recording waits for their playing or singing.",
            input: o(
                [
                    (
                        "action",
                        t(
                            "part repeats a part of the song or some bars, song plays all of it, loop repeats some bars (bar to to_bar), loop_off lets it play on, record starts recording (with part or bars only those are sung again), keep_last writes down what they just played, scene starts a named part live on the next bar (with track only that track, over whatever plays), rest lets a track pause, keep_scenes turns the performance into tracks",
                            ["part", "song", "loop", "loop_off", "scene", "rest", "keep_scenes", "stop", "record", "keep_last"])
                    ), ("part", t("This part of the song, like Hook")), ("bars", t("These bars, like \"9-16\"")), ("bar", n("Start here")),
                    ("to_bar", n("For loop: the last bar in it")), ("track", t("For record: on which track")),
                    ("replace", b("For keep_scenes: in place of the song instead of after it")),
                    ("with", list("For record: other audio tracks that record at the same time, each from its own input", t("A track"))),
                ], need: ["action"]), reads: false),
        Tool(
            name: "show", title: "Show Something",
            about:
                "Opens a place in the app for the musician: a part of the song, a track's notes, the mixer and so on, or selects notes. Only when it helps them or they ask; your other tools never need it.",
            input: o([
                (
                    "view",
                    t(
                        "Where to go",
                        [
                            "steps", "piano roll", "mixer", "lyrics", "sing", "sound", "effects", "groove", "automation", "browser",
                            "versions", "export", "songs", "recordings", "song notes", "tuner", "microphone check", "scenes", "score",
                            "event list", "pitch",
                            "waveform", "reference song",
                        ])
                ), ("part", t("This part of the song, like Hook")), ("bars", t("These bars, like \"9-16\"")),
                ("track", t("Select this track")),
                (
                    "control",
                    t("For automation: which control. For piano roll: velocity, pitch bend, modulation or sustain below the notes")
                ), ("notes", t("Select these notes, written like in the notes op")),
            ]), reads: false),
        Tool(
            name: "settings", title: "App Settings",
            about:
                "Reads the app's settings, and changes the ones in set: metronome, mono (hears the mix in mono, changes nothing), playback_speed (50–150 percent, only for listening and practicing; the song keeps its tempo), count_in (on, off, or 1, 2 or 4 bars), beat_while_recording (0 to -24 dB: everything but the voice is that much quieter while they record, so they hear themselves; the mix and exports stay as they are), record_automation (off, touch, latch: moving a control writes automation), click_sound, click_split, click_volume, mix_reference (a file's path, on, off or none: a finished song heard instead of the mix, equally loud), note_repeat (off, 1/8, 1/16 Triplet: held keys repeat), snap, fold_to_scale, ghost_notes, hide_silent_takes, keyboard, browser, claude_in_app (off takes Claude's button, panel and menu entries out of Composr), octave, output, input, buffer_size, recording_delay, favorite, shortcuts ({\"Balance Levels\": \"cmd shift b\"}, or none, or default), automation_on_tracks, automation_follows_regions, position_in_minutes. Change them only when asked.",
            input: o([("set", ["type": "object", "description": "Settings to change, like {\"metronome\": true}. Leave out to read them"])]
            ), reads: false),
        Tool(
            name: "undo", title: "Undo",
            about:
                "Takes back your own most recent changes. It stops at anything the musician did after them, unless they ask you to go further.",
            input: o([
                ("steps", n("How many, normally 1")), ("anyones", b("Also undo the musician's own changes. Only when they ask")),
                ("redo", b("Do undone changes again instead")),
            ]), reads: false),
        Tool(
            name: "songs", title: "Songs",
            about:
                "List songs with when they were last changed, length, tempo and key; open one, start a new one, rename or copy any of them, or ask to move one to the Trash (the musician confirms). Templates keep tracks, sounds, effects and levels without the music; bring_tracks takes tracks over from another song. Opening and starting change what they see, so only when they ask. A song still called Untitled that has a beat in it by now may get a fitting short name from you.",
            input: o(
                [
                    (
                        "action",
                        t(
                            "What to do",
                            [
                                "list", "open", "new", "rename", "duplicate", "trash", "templates", "save_template", "bring_tracks",
                                "clean_up", "audio", "movie",
                            ])
                    ),
                    ("name", t("The song, or its new name")),
                    ("song", t("For rename: which song, if not the open one. For bring_tracks: the song they come from")),
                    ("template", t("For new: start with the tracks of this template")),
                    ("tracks", list("For bring_tracks: which tracks", t("A track"))),
                    ("path", t("For movie: a movie file that plays along with the song, or none")),
                    ("offset", n("For movie: seconds into it where the song begins")),
                    ("content", b("For bring_tracks: also everything on them, at the same bars")),
                ], need: ["action"]), reads: false),
        Tool(
            name: "versions", title: "Versions",
            about:
                "Points to come back to, and separate alternatives of the song. Going back saves the current state first. A version is saved by itself before your first change.",
            input: o(
                [
                    (
                        "action",
                        t(
                            "compare lists what differs from now, bring takes one of those differences back, hear lets the musician listen to a version",
                            [
                                "list", "save", "restore", "compare", "bring", "hear", "hear_now", "new_alternative", "open_alternative",
                                "rename_alternative", "delete_alternative",
                            ])
                    ), ("name", t("The version or alternative")), ("to", t("For rename_alternative: the new name")),
                    ("what", t("For bring: the difference, as compare names it")),
                ], need: ["action"]), reads: false),
        Tool(
            name: "export", title: "Export",
            about:
                "Writes an audio or MIDI file into Music/Composr/Exports and says where. Never replaces an existing file. Only when asked.",
            input: o([
                (
                    "what",
                    t(
                        "Default: song. score is sheet music as a PDF, movie the song's movie with the song as its sound",
                        ["song", "part", "tracks", "midi", "score", "movie"])
                ),
                ("track", t("For score: only this track")), ("part", t("This part of the song, like Hook")),
                ("bars", t("These bars, like \"9-16\"")),
                ("format", t("Default: wav", ["wav", "wav16", "m4a", "flac", "aiff", "mp3"])),
                ("rate", n("44100, 48000 (default) or 96000")), ("mono", b("One channel")),
                ("effects", b("For tracks: false leaves out all effects, for somebody else to mix")),
                ("title", t("Written into the file. Default: the song's name")), ("artist", t("Written into the file")),
                ("album", t("Written into the file")),
                ("cover", t("Path of a picture for the song's cover, or none. It stays with the song and goes into m4a, flac and mp3")),
                ("loudness", n("Target LUFS, like -14 for streaming. Leave out to keep the mix as it is")),
            ]), reads: false),
    ]
    public static var listing: JSON {
        .array(
            all.map {
                [
                    "name": .string($0.name), "title": .string($0.title), "description": .string($0.about), "inputSchema": $0.input,
                    "annotations": .object([
                        "title": .string($0.title), "readOnlyHint": .bool($0.reads), "destructiveHint": false, "openWorldHint": false,
                    ]),
                ]
            })
    }

    /// Everything a person can do with their hands that isn't a menu command, and how the AI does the same. Kept complete on purpose.
    public static let parity: [(person: String, ai: String)] = [
        ("Switch off something Claude added", "change edit_track"), ("Switch off an effect Claude added", "change effect"),
        ("Click, paint, move and remove steps", "change drums"), ("A step's exact velocity, roll and probability", "change hits"),
        ("Rename, swap, mute, solo or remove a drum row", "change drum_row"), ("Volume, tune and length of one drum", "change sound"),
        ("Swing, bars, steps, color of a pattern", "change edit_pattern"), ("Rename and delete patterns", "change delete_pattern"),
        ("Write, move, copy, resize and delete notes", "change notes"),
        ("Step input: write notes one by one with the keys", "change notes"), ("Move selected notes by pitch or time", "change move_notes"),
        ("Velocity lane", "change notes"), ("Quantize notes", "change quantize"), ("How long notes last", "change note_length"),
        ("Select notes", "show piano roll"), ("Chords of a pattern", "change chords"),
        ("Groove, swing, delay, quantize, humanize, a groove from another track", "change groove"),
        ("Copy a part or a row to another pattern", "change copy_part"),
        ("Move, copy, trim, loop, split, join, mute, transpose, rename and link regions", "change region"),
        ("Select time across tracks: copy, repeat, move, clear, delete, insert", "change time"),
        ("Name, move and copy parts of the song", "change parts"), ("Tempo changes", "change tempo_track"),
        ("Place patterns", "change playlist"),
        ("Move, repeat, trim, split, copy, mute, transpose, separate or remove a block", "change edit_block"),
        ("Volume, pan, mute, solo, sends, output, order, color, name", "change edit_track"), ("Knobs of a sound", "change sound"),
        ("Effects: add, set, order, bypass, duck, remove", "change effect"), ("Drag an effect to another track", "change chain"),
        ("Drag a tempo, key or time signature change", "change tempo_track"),
        ("Automation", "change automate"),
        ("Takes, trims, fades, level and tuning of a recording", "change recording"),
        ("Move, hold and shorten a sung note", "change recording"), ("Louder, quieter or silent for a stretch", "change recording"),
        ("Reverse, normalize, split into phrases, fade shapes", "change recording"),
        ("Hear two takes at once", "change recording"),
        ("Sample settings, slices and playing on keys", "change sampler"), ("Browse and drag samples", "samples find"),
        ("Drop a file on a drum or a track", "samples use"), ("Use a folder as a drum kit", "samples kit"),
        ("Add a loop that fits the song", "samples loop"), ("Chop a recording into slices", "samples chops"),
        ("Import a MIDI file", "samples use"), ("Save a block or a recording as a sample", "samples save"),
        ("Listen to a reference song", "reference"), ("What Claude knows about you", "remember add"), ("Browse sounds", "find sounds"),
        ("Favorites", "settings favorite"),
        ("Write lyrics", "change lyrics"), ("Rhymes and line ideas", "lyrics offer"), ("Say when each line is sung", "change lyrics"),
        ("See how you sang", "listen"), ("Write or play a melody to sing along to", "change guide"),
        ("Put the lyrics on notes", "change guide"), ("Words on single notes", "change notes"),
        ("Hear or silence the guide melody", "change edit_track"), ("Keep or close ideas", "suggest pick"),
        ("Tempo, key, time signature, transpose", "change song"), ("Notes about the song", "change song"),
        ("Turn repeats into regions of their own", "change region"),
        ("Solo one track alone, turn off all solos and mutes", "change edit_track"),
        ("Play from a bar", "play song"), ("Loop a stretch of the song", "play loop"), ("Record", "play record"),
        ("Sing only the selected bars again", "play record"), ("Record several tracks at once", "play with"),
        ("Choose your own shortcuts", "settings shortcuts"), ("Turn a recording into notes or drums", "samples to_notes"),
        ("Find the tempo of a recording", "change recording"), ("Line a sample up with the song", "change recording"),
        ("Change the key inside a song", "change key_track"), ("Change the time signature inside a song", "change meter_track"),
        ("Split a recording into its instruments", "samples split"),
        ("Bring a reference song in as its instruments", "samples song"),
        ("Bounce in place", "samples bounce"),
        ("Make takes sound alike", "change match_takes"), ("Master the song", "change master"), ("Check before release", "listen check"),
        ("Layer several sounds, split the keyboard", "change layer"), ("Keep a sound for every song", "change sound"),
        ("Group tracks", "change edit_track"), ("Fold a group into one row", "change edit_track"), ("Lock tracks", "change edit_track"),
        ("Write to a movie and export it", "export movie"),
        ("Concert pitch and temperament", "change song"),
        ("Read, print and save sheet music", "export score"),
        ("Play scenes and single cells live", "play scene"), ("Keep a performance", "play keep_scenes"),
        ("Cover art", "export cover"),
        ("List of the song's recordings and samples", "songs audio"),
        ("MIDI out to a synthesizer", "change edit_track"),
        ("Granular sampler", "change sound"),
        ("Several recordings over keys and velocities", "change sampler"),
        ("Pan both sides of a stereo sound", "change edit_track"),
        ("Hear a track without one effect, equally loud", "listen"),
        ("Reference track in the mixer", "settings mix_reference"),
        ("One drum on its own track", "change drum_track"),
        ("Held keys repeat in time", "settings note_repeat"),
        ("Track alternatives", "change alternative"),
        ("Select several tracks", "change edit_track"),
        ("Automation on the tracks", "settings automation_on_tracks"), ("Hide silent takes", "settings hide_silent_takes"),
        ("Playback speed", "settings playback_speed"), ("Hear the mix in mono", "settings mono"), ("Rename a take", "change recording"),
        ("Delete all silent takes", "change recording"), ("Say for one line when it's sung", "change lyrics"),
        ("Settings for several recordings or regions at once", "change recording"),
        ("Record automation by moving controls", "settings record_automation"),
        ("Take Claude out of the interface", "settings claude_in_app"),
        ("Arpeggiator, chord trigger and other note effects", "change note_effect"),
        ("Legato, strum, reverse, half and double speed, mute notes", "change edit_notes"),
        ("Pitch bend, modulation and sustain in a region", "change controllers"),
        ("Audio devices and timing", "settings output"), ("Sound, division and volume of the metronome, count-in", "settings click_sound"),
        ("Compare versions and bring parts back", "versions bring"),
        ("Alternatives", "versions new_alternative"), ("Rename or delete an alternative", "versions rename_alternative"),
        ("Rename, copy and trash songs", "songs rename"), ("Sort and search all songs", "songs list"),
        ("Hear all takes at once, or silence one", "change recording"), ("Move a take in time", "change recording"),
        ("Take noise out of a recording", "change recording"), ("Isolate a voice, remove the room, breaths and pops", "change recording"),
        ("Harmonies from a take", "change recording"), ("Align a double to the lead", "change recording"),
        ("Vocal presets", "change vocal_preset"), ("Choose the best lines of several takes", "change recording"),
        ("Record doubles, harmonies and ad-libs as vocal layers", "change vocal_layer"), ("Mix all vocals at once", "change producer_mix"),
        ("Find the key that suits your voice", "listen microphone"), ("Copy effects to another channel, save chains", "change chain"),
        ("Channel presets, and what new voices start with", "change channel_preset"),
        ("Saved settings of an effect", "change effect"), ("Match the tone of another voice or song", "change match_tone"),
        ("Carrier of a vocoder", "change effect"), ("Loudness of the mix", "listen"), ("Open any screen", "show mixer"),
        ("Tuner", "show tuner"),
        ("Microphone Check, the right distance to the microphone (or listen, microphone)", "show microphone check"),
        ("Beat While Recording, hearing yourself over the beat", "settings beat_while_recording"),
    ]
    /// Whether "tool" or "tool something" really exists.
    public static func exists(_ ai: String) -> Bool {
        let w = ai.split(separator: " ", maxSplits: 1).map(String.init)
        guard let f = w.first, let t = all.first(where: { $0.name == f }) else { return false }
        guard w.count > 1 else { return true }
        if f == "change" { return Changes.all[w[1]] != nil }
        if f == "settings" { return t.about.contains(w[1]) }
        let text = String(decoding: t.input.data, as: UTF8.self)
        return text.contains("\"\(w[1])\"")
    }
    public static let prompts: [(name: String, title: String, text: String)] = [
        (
            "whats_missing", "What's Missing?",
            "Look at my song in Composr and work out the one thing it needs most. Suggest two or three different ways to add it that I can listen to."
        ),
        (
            "drums_for_this", "Drums for What I Played",
            "Look at what I played in Composr and suggest three different drum grooves that answer its rhythm and mood."
        ),
        (
            "mix_vocals", "Mix My Vocals",
            "Listen to my vocals in Composr and mix them for this style: pick the vocal preset that fits, tune them gently, set their level against the beat, listen again and fix what's still off. Change nothing about the beat."
        ),
        (
            "fix_mix", "Fix My Mix",
            "Listen to my song in Composr, tell me in plain words what's wrong with the mix, and fix it without changing any notes."
        ),
        (
            "variation", "Vary This Region",
            "Suggest three variations of the part I have open in Composr: one subtle, one with more space, one surprising."
        ),
    ]
}

/// What came of a tool call.
public struct Reply: Sendable, Equatable {
    public var text: String, failed: Bool
    public init(_ t: String, failed: Bool = false) {
        text = t
        self.failed = failed
    }
}

/// The Model Context Protocol, one JSON message at a time. Knows nothing about where the tools run.
public final class MCP: @unchecked Sendable {
    let call: @Sendable (String, JSON, String) async -> Reply
    private let lock = NSLock()
    private var name = "An assistant"
    /// Claude in the app gets the instructions with its first words, so the helper doesn't repeat them.
    private let inside: Bool
    public init(inside: Bool = false, call: @escaping @Sendable (String, JSON, String) async -> Reply) {
        self.inside = inside
        self.call = call
    }
    /// The app's own version. A test holds it against Info.plist.
    public static let version = "6.1"
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// - Returns: the answer, or nil for messages that don't get one.
    public func handle(_ line: Data) async -> Data? {
        guard let m = JSON.parse(line), m.object != nil else { return MCP.error(.null, -32700, "That isn't valid JSON.") }
        let id = m["id"]
        let method = m["method"].text ?? ""
        let p = m["params"]
        if m.object?["id"] == nil { return nil }
        func ok(_ r: JSON) -> Data { JSON.object(["jsonrpc": "2.0", "id": id, "result": r]).data }
        switch method {
        case "initialize":
            if let n = p["clientInfo"]["title"].text ?? p["clientInfo"]["name"].text { lock.withLock { name = MCP.nice(n) } }
            let v = p["protocolVersion"].text ?? ""
            return ok([
                "protocolVersion": .string(MCP.versions.contains(v) ? v : MCP.versions[0]),
                "capabilities": ["tools": .object([:]), "prompts": .object([:])],
                "serverInfo": ["name": "composr", "title": "Composr", "version": .string(MCP.version)],
                "instructions": .string(inside ? "" : Tools.instructions),
            ])
        case "ping": return ok(.object([:]))
        case "tools/list": return ok(["tools": Tools.listing])
        case "prompts/list":
            return ok([
                "prompts": .array(
                    Tools.prompts.map { ["name": .string($0.name), "title": .string($0.title), "description": .string($0.text)] })
            ])
        case "prompts/get":
            guard let q = Tools.prompts.first(where: { $0.name == p["name"].text }) else {
                return MCP.error(id, -32602, "There's no prompt by that name.")
            }
            return ok([
                "description": .string(q.title), "messages": [["role": "user", "content": ["type": "text", "text": .string(q.text)]]],
            ])
        case "tools/call":
            guard let t = p["name"].text, Tools.all.contains(where: { $0.name == t }) else {
                return MCP.error(id, -32602, "There's no tool called \(p["name"].text ?? "that").")
            }
            let r = await call(t, p["arguments"].isNull ? .object([:]) : p["arguments"], lock.withLock { name })
            return ok(["content": [["type": "text", "text": .string(r.text)]], "isError": .bool(r.failed)])
        default: return MCP.error(id, -32601, "Composr doesn't support \(method).")
        }
    }
    static func error(_ id: JSON, _ code: Int, _ m: String) -> Data {
        JSON.object(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(m)]]).data
    }
    /// "claude-code" → "Claude Code"; only shown, never trusted.
    static func nice(_ n: String) -> String {
        let s = String(n.prefix(40))
        return s.contains(" ")
            ? s
            : s.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
