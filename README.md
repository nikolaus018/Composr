<p align="center"><img src="docs/images/icon.png" width="96" alt=""></p>
<h1 align="center">Composr</h1>
<p align="center">A native Mac app for making beats and songs, with Producer as an optional bandmate.</p>

![A song in Composr: the playlist on top, drum steps below, and three ideas from Producer waiting on the right](docs/images/claude.png)

Composr has what you'd expect from a music program: drum steps, a piano roll, a playlist, a mixer, automation and vocal takes with pitch
correction. It starts empty, and nothing is written for you unless you ask.

If you do ask, Producer works in the song you have open, with the same features you have. Every change is one step you can undo.
**It never makes voices.** Every vocal is a person at a microphone.

- **Everything included:** 187 sounds and 30 effects, among them recorded pianos, guitars, strings, brass and drums. No plug-ins, no account.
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
- **A pattern** holds what every channel plays. Drums and samples have steps, everything else has a piano roll.
- **The playlist** places patterns in the song. They can overlap, repeat, and be cut short.
- **Pattern / Song** in the toolbar decides what Play plays.

1. **New Beat** gives you four empty drum rows. Click steps. Drag a step up or down for velocity. Every drum has its own mute and solo.
2. **Add sounds** from the browser on the left: click to hear, double-click or drag to use. Under Samples, add your own folders. A folder
   of drum hits works as a kit, loops take the song's tempo and key, and MIDI files come in as a pattern. If Logic Pro or GarageBand is on
   your Mac, its drum kits and loops are there already.
3. **Write or record notes** in the piano roll. The first recording in an empty song sets its length, then it loops.
4. **New pattern** (⌘P) for the next idea. Double-click in the playlist to place it, pull its right edge to repeat it, its left edge to cut
   the front, and split it at the playhead (⌘T). Drag across the bar numbers to loop part of the song.
5. **Mix** (⌘3), then **export** (⌘E): WAV, AIFF, FLAC, AAC, stems or MIDI, with loudness targets if you want them.

![The mixer, with effects, sends, faders and meters for every channel](docs/images/mixer.png)

Any slider can change over time. Two-finger click it and choose Automate.

![A filter opening over eight bars](docs/images/automation.png)

Songs are saved by themselves in `~/Music/Composr`. ⌘S marks a version you can go back to, compare with, or take single parts from.
All gestures and keys are in the app under Help (⌘?).

## Sing
Make a vocal pattern and press the red button beside a voice: the song plays underneath. Singing again adds a take. You pick which you
hear: the new one, the earlier one, or both at once. Level, pitch correction, noise reduction and effects belong to the voice, so every
later take has them.

- **Repair** (in the Channel panel): voice isolation, noise reduction, room removal, breaths, pops and clicks. All on the recording itself, and all can be turned back.
- **Harmonies** out of your own take, in the scale or in the chords, everywhere or only in some bars. **Vocal Alignment** moves a double to the timing of the lead.
- **Voice effects:** Resonance control for nasal and boxy tones, Vocal leveler, Exciter, Doubler, Vocal transformer, Vocoder, and a Match EQ that takes on
  the tone of another voice or of a song you listened to. **Vocal Presets** set a whole chain at once.

![Sung notes in the pitch editor, pulled to the scale](docs/images/pitch.png)

- Takes are written to disk while you sing. If the app or the Mac goes down, the take is back when you open the song again.
- If the microphone or the Mac stumbles, that moment is silent and the rest stays in time.
- **Vocal Feedback** says how close to pitch and how in time you were, measured against the beat itself, and whether the recording sounds nasal, boxy, dull or echoey.
- **Lyrics** (⌘4) counts syllables and shows which lines rhyme, in any language written with vowels. **Sing** follows the song and counts you in.

![The piano roll beside lyrics that follow the song](docs/images/piano-roll-and-lyrics.png)

## Work with Producer
⌘J opens Producer. Choose OpenAI, Anthropic / Claude, or Google Gemini and select a model. Add the provider's API key in Settings › Producer; Composr stores it in macOS Keychain. Provider API usage is billed separately from ChatGPT, Claude, or Google consumer subscriptions. Producer keeps the conversation with the song when you switch providers.

External assistants can use Composr's tools over MCP. Configure them separately in Settings › Producer › External Assistants / MCP. They reach the open app through a local socket.

Ask in your own words: "drums that answer my piano", "three darker basslines", "why does the mix sound muddy?"

- **It knows what you're looking at,** so "this part" and "these notes" work.
- **Ideas are offered.** You hear each one over your music and keep one, or none.
- **Wrong notes are sent back.** Before you hear anything, Composr checks what was written for clashes, a bass that doesn't fit the chord, or a
  groove that never settles.
- **It can't hear, but it can measure:** loudness, tonal balance, and what gets in the way of what.
- **It waits** while you record, tap or drag.

<details><summary>The tools an assistant gets</summary>

| Tool | |
|---|---|
| `look`, `find`, `listen` | Read the song, search sounds and patterns, measure the mix |
| `reference` | Hear a real song and write down what it's made of |
| `change`, `suggest`, `undo` | Edit, offer ideas to try, take its own changes back |
| `lyrics` | Read your words, offer rhymes and lines beside them |
| `samples` | Find and use samples, kits and loops; save a block as a sample |
| `remember` | Short notes about how you work, which you can read and edit |
| `show`, `settings` | Open a place in the app, change a setting |
| `play`, `songs`, `versions`, `export` | Only when you ask |

Beats are written as `X..x..X.` and notes as `1:2.5 Eb4 0.5` (bar, beat, pitch, length). A test makes sure that every menu command has a
counterpart here.
</details>

### Reference songs
"Make a beat that feels like …" works from the song itself. Name one, paste a YouTube, SoundCloud or Bandcamp link, or choose a file. Composr
separates the instruments on your Mac and writes down tempo, swing, key, chords, drums, bass and layout. The recording is thrown away, and the
main tune of a new beat is always new.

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
Composr has no server, no analytics and no Composr account. When you use Producer, your prompt and the song context it needs go directly to the selected provider using your API key. The provider handles billing under its API terms. MCP assistants reach the app over a local socket available only to your user.

## Limits
- No Audio Units or other plug-ins.
- One time signature for a whole song.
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
