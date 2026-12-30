<p align="center"><img src="docs/images/icon.png" width="96" alt=""></p>
<h1 align="center">Composr</h1>
<p align="center">A native Mac app for making beats and songs, with Claude as an optional bandmate.</p>

Composr has what you'd expect from a music program: tracks with regions, drum steps, a piano roll, a mixer, automation and vocal takes with pitch
correction. It starts empty, and nothing is written for you unless you ask.

If you do ask, Claude works in the song you have open, with the same features you have. Every change is one step you can undo.
Or switch it off in Settings, AI: the button, the panel and every command that asks Claude are gone then.
**It never makes voices.** Every vocal is a person at a microphone.

- **Everything included:** 213 sounds and 40 effects, among them recorded pianos, guitars, strings, brass and drums. No plug-ins, no account.
- **Made for the Mac:** SwiftUI and AppKit, light and dark, trackpad gestures, VoiceOver.
- **An audio engine of its own,** in Swift: sample-accurate, with no locks and no memory allocated while it plays.

## Get it
Download it from [Releases](https://github.com/nikolaus018/Composr/releases/latest), unzip it and move it to Applications. You need a Mac with
Apple silicon and macOS 26.

The app isn't notarized by Apple, so macOS stops it the first time you open it. Go to System Settings › Privacy & Security and click **Open Anyway**.

## Build it
You need macOS 26.6 or later, and Xcode 27.

```bash
git clone https://github.com/nikolaus018/Composr.git
```
```bash
cd Composr && Scripts/app.sh
```
```bash
open build/Composr.app
```

The first build takes about two minutes. If you have an Apple Development certificate it's used for signing, and macOS remembers the
permissions you give. Without one the app is signed ad hoc and asks for the microphone again after every build.

Listening to reference songs needs [models that aren't in this repository](#models). The download has them. A copy you build works without them, except for that.

## Make a beat
- **A track** is one voice, instrument or drum kit. Its lane shows what it plays, all through the song.
- **A region** is a recording, notes or a beat on a track. Move it, copy it, trim it, repeat it. Double-click it to edit it below.
- **Parts** name intro, verse and hook above the tracks. Drag one, and all its music moves along.

1. **New Song** gives you four empty drum rows. Click steps. Drag a step up or down for velocity. Every drum has its own mute and solo; ⌥-click S to hear only that one.
2. **Add sounds** from the browser on the left: click to hear, double-click or drag to use. Under Samples, add your own folders. A folder
   of drum hits works as a kit, loops take the song's tempo and key, and MIDI files come in as tracks. If Logic Pro or GarageBand is on
   your Mac, its drum kits and loops are there already.
3. **Write or record notes** in the piano roll. The first recording in an empty song sets its length, then it loops.
4. **Arrange:** drag across empty space to choose bars on any tracks, or click a part's name to choose all of it. ⌘D repeats it, ⇧⌘D as often
   as you say, and what follows moves along. Pull a region's edge to trim it, its upper right corner to repeat it, and split it at the
   playhead with ⌘T. ⌥ copies while you drag, with ⇧ the copies stay linked. Drag across the bar numbers to loop part of the song.
5. **Mix** (⌘3), then **export** (⌘E): WAV, AIFF, FLAC, AAC, stems or MIDI, with loudness targets if you want them.

![The mixer, with effects, sends, faders and meters for every track](docs/images/mixer.png)

Any slider can change over time. Control-click it and choose Automate.

![A filter opening over eight bars](docs/images/automation.png)

Songs are saved by themselves in `~/Music/Composr`. ⌘S marks a version you can go back to, compare with, or take single parts from.
All gestures and keys are in the app under Help (⌘?).

## Sing
Add a voice and press the red button beside it: the song plays underneath. Singing again adds a take. You pick which you
hear: the new one, the earlier one, or both at once. Level, pitch correction, noise reduction and effects belong to the voice, so every
later take has them.

- **Guide melody:** notes that carry the syllables of your lyrics, at the pitch and the moment they're meant to be sung. Ask Claude to propose one, or
  write it yourself in the piano roll and press *Put Lyrics on Notes*. It plays softly while you record, the words light up in time, and a line shows
  whether your voice is on the note. Switch it off whenever you like. It's played by an instrument, never by an artificial voice, and it's never in the export.
- **Pitch editor:** drag a sung note up or down, sideways to move it, or pull its end to hold it longer. Notes beside it stay where they are.
- **Edit the recording:** make a stretch louder, quieter or silent, split it into phrases, reverse or normalize it. Two recordings that overlap crossfade by themselves.
- **Repair** (in the inspector): voice isolation, noise reduction, room removal, breaths, pops and clicks. All on the recording itself, and all can be turned back.
- **Harmonies** out of your own take, in the scale or in the chords, everywhere or only in some bars. **Vocal Alignment** moves a double to the timing of the lead.
- **Voice effects:** Resonance control for nasal and boxy tones, Vocal leveler, Exciter, Doubler, Vocal transformer, Vocoder, and a Match EQ that takes on
  the tone of another voice or of a song you listened to.
- **Channel presets:** set your microphone up once, with effects, sends, level, pitch correction and repairs, and keep it under *Channel Preset* for every song.
  New voices can start with it. Ten ready-made vocal presets are there to begin from.

![Sung notes in the pitch editor, pulled to the scale](docs/images/pitch.png)

- **Sing a few bars again:** drag across them on the track and record. Everything around them stays.
- **Over a short beat** you can sing as long as you like: it goes on under your voice.
- **Split into Instruments** takes a finished recording apart into voice, drums, bass, guitar, piano and the rest, each on its own track. Tempo, key and time signature can change inside a song: Control-click on the ruler, and drag a change to move it. Recordings follow every tempo change.
- **Playback Speed** plays the song slower or faster without changing it. Sing something hard at 80%, and at full speed it fits.
- **Score** shows any track or the whole song as sheet music, to read along, print or save as a PDF. **Movie** plays a video along with the song and exports it with your music in it.
- **Scenes** play the parts of your song live, in any order and mix, started on the beat. What you performed can become the song.
- **The sampler** lays several recordings of an instrument out over the keys by itself, with louder ones for harder playing, or turns one recording into a cloud of grains.
- **MIDI out** plays synthesizers outside of the Mac, and MIDI files keep tempo changes, time signatures, keys and part names.
- **Track alternatives** keep several versions of one track to switch between. Groups fold into one row, and a locked track can't be changed by accident.
- **A reference track** in the mixer switches between your mix and a finished song, equally loud. Every effect can be compared the same way, *Mono* checks the mix as a phone plays it, and effects can be dragged from track to track.
- **Audio to Notes** writes a hummed melody down as notes and a beatboxed rhythm as drums. **Repair Selection** takes a bump, click or cough out of a take and leaves the word.
- **Sibilance:** evens out S sounds that stand out, all through a voice and in later takes too. Those that are fine stay as you sang them.
- **Sharp Spots:** Composr finds the single S sounds, breaths and shrill moments that hurt, and **Soften** turns down only those, so the rest of the voice stays as it was sung. **Soften Selection** does the same to a stretch you pick.
- **Find Tempo** hears how fast a recording was played, and the song can follow it. **Line Up with Song** fits a sample from another song: it takes on the tempo here, and its bars fall on the song's. A voice that was split out is heard together with its drums, since it has no beat of its own. **Shortcuts** in Settings lets you change the keys of every command.
- **Match Takes** makes recordings from different days, distances or microphones equally loud and alike in color. **Master** sets tone, glue and loudness for the whole song, and **Check Before Release** tells you what's still wrong: peaks, noise, distortion, muted tracks.
- **Finishing:** export the song, selected bars or stems (with or without effects) as WAV, AIFF, FLAC or AAC, and as MP3 when the free LAME encoder is installed (`brew install lame`). Titles and artist are written into the file, and *Share…* sends it on with AirDrop, Messages or Mail. *Save as Template* keeps your setup for new songs.
- **Several at once:** choose more than one region, and what you set in the inspector is set for all of them. *Apply to All Recordings on This Track* tunes and mends a whole voice like one of its takes.
- **Automation goes along** when a region is moved or copied. A switch above the track names leaves it where it is.
- **Step Input** (Track menu) writes melodies one note after the other with the keys, without playing in time: → is a rest, ⌫ goes back.
- **Notes About the Song** (File menu) is a page for ideas and things to do. Claude can read it.
- **Your own sounds:** *Save Sound* keeps a track's sound with its effects under My Sounds, for every song. **Layers** put several sounds on the same keys, or split the keyboard.
- **Mixing:** turn on *Transport > Record Automation* and every control you move while the song plays is written down. Tracks can be grouped, sends can leave before the fader, the EQ shows the live spectrum, and the mixer measures loudness and true peak while it plays.
- **Playing in:** pitch bend and the modulation wheel are recorded with the notes; click the name under the piano roll to draw them, or the sustain pedal. *Edit > Change Notes* has legato, strum, reverse and more, and **note effects** in the track settings arpeggiate or turn one key into a chord.
- **Several microphones at once:** ⌥-click the record button of each track that should record along. The **tuner** is in the Track menu, and so is **Microphone Check**, which helps you find the right distance while you sing.
- **Beat While Recording** (click the tempo) turns the song down while you sing, so you hear yourself. The mix stays as it is.
- Takes are written to disk while you sing. If the app or the Mac goes down, the take is back when you open the song again.
- If the microphone or the Mac stumbles, that moment is silent and the rest stays in time.
- **Vocal Feedback** says how close to pitch and how in time you were, measured against the beat itself and against the guide melody if there is one, and whether the recording sounds nasal, boxy, dull or echoey.
- **Lyrics** (⌘4) counts syllables and shows which lines rhyme, in any language written with vowels. **Sing** follows the song and counts you in.

![The piano roll beside lyrics that follow the song](docs/images/piano-roll-and-lyrics.png)

## Work with Claude
⌘J opens the chat. It uses [Claude Code](https://claude.com/claude-code) on your Mac, signed in with your own account. The Claude
app has a sign-in of its own; if the two differ, Settings › AI says which one Composr uses and switches it. Other assistants that
speak MCP work too: Settings › AI has Connect buttons and a setup to copy.

Ask in your own words: "drums that answer my piano", "three darker basslines", "why does the mix sound muddy?"

- **It knows what you're looking at,** so "this part" and "these notes" work.
- **It decides, unless you ask for ideas.** Then you hear each one over your music and keep one, or none.
- **It adds nothing you didn't ask for.** Told that something is bad, it repairs it, swaps it or takes it out. Whatever it does add has a
  switch in the chat, and it notices what you turn off, mute or change yourself.
- **Wrong notes are sent back.** Before you hear anything, Composr checks what was written for clashes, a bass that doesn't fit the chord, or a
  groove that never settles.
- **It can't hear, but it can measure:** loudness, tonal balance, and what gets in the way of what.
- **It waits** while you record, tap or drag.

<details><summary>The tools an assistant gets</summary>

| Tool | |
|---|---|
| `look`, `find`, `listen` | Read the song, search sounds and grooves, measure the mix |
| `reference` | Hear a real song and write down what it's made of. With `stored` it only reads songs heard before and never goes online |
| `change`, `suggest`, `undo` | Edit, offer ideas to try, take its own changes back |
| `lyrics` | Read your words, offer rhymes and lines beside them |
| `samples` | Find and use samples, kits and loops; bring in a finished song as its instruments; save a block as a sample |
| `remember` | Facts about your voice and gear, which you can read and edit. Never your taste |
| `show`, `settings` | Open a place in the app, change a setting |
| `play`, `songs`, `versions`, `export` | Only when you ask |

Beats are written as `X..x..X.` and notes as `1:2.5 Eb4 0.5` (bar, beat, pitch, length). A test makes sure that every menu command has a
counterpart here.
</details>

### Reference songs
"Make a beat that feels like …" works from the song itself. Name one, paste a YouTube, SoundCloud or Bandcamp link, or choose a file. Composr
separates the instruments on your Mac and writes down tempo, swing, key, chords, drums, bass and layout. It also measures how the
melodic parts sound and ranks its own sounds and the loops on your Mac by how close they come. An assistant that doesn't fetch songs itself can
read the ones you listened to in that window. Listening keeps no recording, and
the main tune of a new beat is new unless you ask for that very one.

**Add to Song** brings in the recording itself, taken apart into voice, drums, bass and what else plays, each on a track of its own with its bars
on yours. An empty song takes on its tempo and key. Claude can do the same when you want the real riff or drums of a song. What you may do
with someone else's recording is up to you to check, above all before you release anything.

Files on your Mac work as they are. Fetching songs from the internet needs `brew install yt-dlp ffmpeg`. Some sites don't allow it in their
terms, so check whether you may. Copy-protected uploads are left alone. If you sign in to YouTube for this, only its cookies are kept, in your keychain.

### Models
Three trained models listen to reference songs. Composr uses them as Core ML files in `Models/`, and `Scripts/app.sh` puts them inside the app.
At 380 MB they're too big for this repository, and there's no script yet that converts the originals. If you convert them yourself:

| File | Made from | Input → output |
|---|---|---|
| `StemRoformer.mlmodelc` | BS-RoFormer SW by jarredou, **non-commercial use only** | `spec` 1×2050×1151×2 → `masks` 1×6×1151×2050×2, with `instruments`, `chunk` and `hop` in its metadata |
| `BeatThis.mlmodelc` | [Beat This!](https://github.com/CPJKU/beat_this) (MIT) | `spect` 1×1500×513 → `beat`, `downbeat` 1×1500 |
| `Structure.mlmodelc` | [All-In-One](https://github.com/mir-aidj/all-in-one) (MIT) | `spec` 1×4×frames×bands → `section`, `function`, with `fixed_frames` in its metadata |

## Privacy
Composr has no server, no analytics and no account. It goes online only when you use Claude, look for a reference song or sign in to YouTube for one. What you
ask Claude, and what it reads of your song, goes to Anthropic through Claude Code. Assistants reach the app over a socket file
that only your user can open.

## Limits
- No Audio Units or other plug-ins.
- Audio is held in memory, about 11 MB per mono minute.
- Not checked with a physical MIDI keyboard yet, only with a virtual one.
- Listening to reference songs takes up to a minute the first time. Drums, bass and chords are reliable; single notes in dense parts can be wrong.

[PROGRESS.md](PROGRESS.md) lists what was checked and how, [DECISIONS.md](DECISIONS.md) why things are the way they are.

## Work on it
| | |
|---|---|
| `Sources/ComposrCore` | The music model. No audio, no interface |
| `Sources/ComposrEngine` | Instruments, effects, renderer, devices, recording, export |
| `Sources/ComposrReference` | Fetching a song, taking it apart, writing it down |
| `Sources/ComposrAssist` | What an assistant can see and do, in words |
| `Sources/Composr` | The app |
| `Sources/composr-mcp` | The helper assistants start. It lives inside the app |
| `Sources/composr-cli` | Measures sounds, builds the recorded instruments, renders songs |

- `Scripts/test.sh` runs the unit tests, with offline renders that measure when notes start.
- `Scripts/check.sh` runs everything that needs no microphone, silently: the unit tests, and the real app driven through its features, its editing
  gestures, the AI helper and a few thousand random clicks. `check.sh fast` leaves out the random users and the timed parts.
- `Scripts/selftest.sh mic` tests recording. Turn the speakers on.
- `Scripts/release.sh` packs the app for others.
- `Scripts/try.sh loud` opens a separate copy with its own songs, for trying things out.
- `COMPOSR_SELFTEST=drive` is a remote control for a test copy: it clicks, drags and types in the window and answers with a picture.

Build and test in release. Unoptimised, the sound can't keep up with real time.

## Licence
The code is under the [MIT licence](LICENSE). The recorded instruments in `Resources/Packs` have licences of their own, CC0 and CC BY: see
[SOUNDS.md](SOUNDS.md). So do the [models](#models) in the download, one of which is for non-commercial use only.
