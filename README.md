# Composr

A native Mac app for making beats and songs: steps, a piano roll, a playlist, a mixer and your own samples. It starts empty, and
nothing is ever written for you unless you ask.

## Run it
```bash
Scripts/app.sh
```
```bash
open build/Composr.app
```
Needs macOS 26 and Xcode's command-line tools. Songs are saved by themselves in `~/Music/Composr`.

**Your songs** (⌘O) are in one list with when you last changed them, length, tempo, key, takes and size. Click a column to sort, search by name, key or first line,
press Space to hear the fullest twenty seconds of a song without opening it. Rename, duplicate or move songs to the Trash from the toolbar, the File menu or
with a two-finger click; ⌘Z brings back what you threw away.

## How it works
- **A pattern** holds what every channel plays. Drums and samples have steps, everything else has a piano roll.
- **The playlist** places patterns in the song. They can overlap, repeat, and be cut short.
- **Pattern / Song** in the toolbar decides what Play plays.

1. **New Beat** gives you four empty drum rows. Click steps. Drag a step up or down for velocity. Every drum has its own mute and solo.
2. **Add sounds** from the browser on the left: click to hear, double-click or drag to use. Under Samples, add your own folders. Drop a
   file on a drum to replace it, or below the rows to add a channel. MIDI files come in as a pattern, with a channel for each part. If Logic Pro or GarageBand is on this Mac, its drum kits and loops are
   there already. **Save as Sample** in the menu of a block or a recording puts it under My Samples for every song, like a producer tag. A folder of drum hits works as a kit, and loops take the song's tempo and key.
3. **Write or record notes** in the piano roll. The first recording in an empty song sets its length, then it loops.
4. **New pattern** (⌘P) for the next idea. Double-click in the playlist to place it, pull its right edge to repeat it, its left edge to cut
   the front, and split it at the playhead (⌘T). Drag across the bar numbers to loop part of the song.
5. **Mix** (⌘3), then export (⌘E).

All gestures and keys are in the app under Help (⌘?).

## Lyrics
⌘4 opens a page for your words. It counts syllables and shows which lines rhyme, in any language written with vowels. Claude can offer
rhymes, a next line, or another way to say one. You click what you like; it never writes in your lyrics.

## Singing
Make a pattern for your voice, open it and press Record: the song plays underneath. Choose the microphone and check its level right there.
Singing again adds a take to the same pattern. Where it covers an earlier one you pick which you hear: the new one, the earlier one, or both
at once. The speaker beside each take plays all of it together with the others, or silences it, whenever you like. A take can be nudged in time, or moved to a channel of its own and back. In a loop, every time round is a take. A voice is set up once: level, pitch correction, noise reduction and effects carry over to every
later take. **Noise Reduction** in the channel settings takes out hiss, hum and cheap microphones, also under the words. If the microphone or the Mac stumbles, that moment is silent and the rest stays in time. Every take is written to disk while you
sing, so a crash doesn't cost you one. Channel › **Vocal Feedback** says how close to pitch and how in
time you were, measured against the beat itself. In Lyrics, **Sing** follows the song and counts you in; tap the lines in once, or let Claude time them.

## Working with an AI
Claude, or any assistant that speaks MCP, can work in the song you have open. It never touches your screen: Composr listens on a private
socket on this Mac, and a small helper inside the app translates.

**Connect:** Composr › Settings › AI, then Connect beside the assistant you use. For others, Copy Setup gives you what to paste.
Or press ⌘J to ask Claude inside Composr (needs Claude Code, signed in; the account and Sign Out are in the AI settings). Each song keeps its chats; New Chat starts another.

Then ask for things in your own words: "drums that answer my piano", "three darker basslines", "why does the mix sound muddy?"

- **It knows what you're looking at,** so "this part" and "these notes" work.
- **Ideas are offered, not imposed.** You hear each one over your music and keep one, or none.
- **Every change is one undo step** with a name. A version from before its first change is kept.
- **Wrong notes are sent back.** Before you hear anything, Composr checks what was written for clashes, a bass that doesn't fit the chord, a
  groove that never settles, a tune that never comes back. Repeating is fine: beats are loops.
- **It listens to the songs you name.** See Reference songs below. For how something was made it searches the web. It can't touch your files.
- **It waits** while you record, tap or drag.
- **It can't hear, but it can measure:** loudness, tonal balance, and what gets in the way of what.

| Tool | |
|---|---|
| `look`, `find`, `listen` | Read the song, search sounds and patterns, measure the mix |
| `reference` | Hear a real song and write down what it's made of |
| `change`, `suggest`, `undo` | Edit, offer ideas to try, take its own changes back |
| `lyrics` | Read your words, offer rhymes and lines beside them |
| `play`, `songs`, `versions`, `export` | Only when you ask |

Beats are written as `X..x..X.` and notes as `1:2.5 Eb4 0.5` (bar, beat, pitch, length).

## Reference songs
"Make a beat that feels like …" works from the song itself. Song › **Listen to a Reference Song…**, or just name one to Claude: Composr fetches it,
separates drums, bass, guitar, piano, voice and the rest on this Mac, and writes down tempo, swing, key, chords, the drum pattern, the bass line,
the layout and how each instrument sounds. A name, a YouTube, SoundCloud or Bandcamp link, or a file on your Mac all work. It takes up to a minute
the first time. Only the notes are kept, in `~/Library/Application Support/Composr/References`, never the recording.

- Needs `brew install yt-dlp ffmpeg` to fetch songs from the internet. A file on your Mac works without. The models that take a song apart are inside the app.
- If YouTube wants a sign-in, you can sign in yourself (Settings › AI). Only YouTube's cookies are kept, in your keychain, and only to fetch songs you ask for. Copy protection is left alone.
- Drums, bass and chords are reliable. Single notes in dense guitar or synth parts can be wrong; Composr says how well the repeats of a loop agree.

## Models
Three trained models listen to reference songs: BS-RoFormer SW (jarredou; free, non-commercial use), Beat This! (MIT) and All-In-One (MIT). `Scripts/app.sh` puts them inside the app,
so whoever has the app has them. At 380 MB they're too big for this repository. To build from a fresh clone, copy `StemRoformer.mlmodelc`, `BeatThis.mlmodelc` and `Structure.mlmodelc`
into `Models/`, for example from `Composr.app/Contents/Resources/Models`.

## Layout
- `Sources/ComposrReference`: fetching a song, taking it apart, writing it down.
- `Sources/ComposrCore`: the music model. No audio, no interface.
- `Sources/ComposrEngine`: instruments, effects, sample-accurate renderer, devices, recording, export.
- `Sources/Composr`: the app.
- `Sources/ComposrAssist`: what an assistant can see and do, in words. No interface.
- `Sources/composr-mcp`: the helper assistants start. It lives in `Composr.app/Contents/Helpers`.
- `Sources/composr-cli`: measures sounds, builds the recorded instruments, renders songs from the command line.
- `Resources/Packs`: the recorded instruments. Sources and licences are in `SOUNDS.md`.

## Checks
- `Scripts/check.sh`: all of the below that needs no microphone, side by side. `check.sh fast` leaves out the random users and the timed parts.
- `Scripts/test.sh`: unit tests, and offline renders that measure when notes start.
- `Scripts/selftest.sh panels`, `monkey`, `quick`, `big`: the window under every panel, careless use, how fast common clicks are, and a very big song.
- `Scripts/selftest.sh`: plays the real app through its features, silently, and drives it through the AI helper. Add `hands` for only the editing gestures, `speed` to measure dragging, `mic` to test recording (turn the speakers on), or
  `shots` to photograph every screen, `chat` for the lyrics helper and `beat` for a whole beat
  with the real Claude (these use a little of your plan).
- `Scripts/selftest.sh byhand`: makes a beat from a blank song with real clicks and keys, and photographs every step.
- `COMPOSR_SELFTEST=drive`: a remote control for a test copy. It clicks, drags and types at real places in the window, line by line from a file, and answers with a picture.
- `Scripts/try.sh loud`: opens a separate copy with its own songs, for trying things out.
