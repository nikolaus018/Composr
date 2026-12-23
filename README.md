# Composr

A native Mac app for making songs. You see the song at the top and the one part you're working on below it. Everything else
stays out of the way until you ask for it.

## Run it
```bash
Scripts/app.sh
```
```bash
open build/Composr.app
```
Needs macOS 26 and Xcode's command-line tools. Songs are saved by themselves in `~/Music/Composr`.

## Making a song
1. **Start** with a beat, the piano or your voice, or pick a style.
2. **Add** drums, bass, chords, a melody or your voice. Each comes with a pattern that fits what's already there.
3. **Play it yourself** on a MIDI keyboard or the letter keys. Press Record: the first take sets the length, then it loops.
   Press ⇧⌘R to keep something you played without recording.
4. **Change notes** in the grid (below), or step through ready-made patterns with the arrows beside the pattern's name.
5. **Click a chord** to swap it. Bass, chords and melody follow.
6. **Hard to play in time?** Choose Play Notes, Then Tap Rhythm: play the pitches at your own pace, then tap when they should land.
7. **Add a section**, or choose Build a Whole Song from the + menu to turn one good loop into a full arrangement.
8. **Mix** (⌘2). Balance All Levels gives you a starting point. Then export (⌘E).

### The grid on a trackpad
| | |
|---|---|
| Click a note | Select it. ⇧-click adds more |
| Double-click a note, or point at it and press Delete | Delete it. Hold Delete and sweep to clear many |
| Double-click an empty spot | Add a note. Keep holding and drag to set its length |
| Drag a note, or either end | Move it, or change its length. ⌥ copies, ⇧ keeps it straight, ⌘ ignores the grid |
| Drag across an empty area | Select everything inside |
| Two-finger click | Menu with Delete first |
| Pinch | Zoom time (fingers side by side) or pitch (one above the other). Double-tap with two fingers zooms in and back |
| ⌘C, ⌘X, ⌘V | Copy, cut, paste where you last clicked, also into other parts |

The other editors follow the same rules: one click selects, a double-click adds or deletes, dragging moves, Delete takes what's
selected or under the pointer.

- **Beat:** click a box to add or remove a hit, or paint along a row. Drag a hit sideways to move it, up and down for strength.
  Drop a sound file on a drum's name to use your own sample.
- **Recordings:** drag the bar on top to move one, its ends to trim, its corners to fade. Drag across a take to use it there. With one
  take, drag across the sound and press Delete to cut a piece out.
- **Tuning:** drag a sung note up or down. Double-click puts it back.
- **Automation:** right-click any slider and choose Change Over Time. Drag points or the line, or double-click and keep holding to draw.

### The song
Click the bar numbers to play from there. Drag a section by its name to move it, by its end to change its length. Drag a chord to move it,
a part to put it in another section (⌥ copies), and a track name to reorder. Double-click a section or track to rename it. Pinch zooms.

### Keys
| Key | |
|---|---|
| Previous, play/pause, next | Back to the start (from the top if paused), play or stop, next section |
| Letters | Play the selected part (home row is the drum kit) |
| Z, X | Octave down, up |
| Space, Return | Play or stop, go to the beginning |
| ⌘R, ⇧⌘R | Record, keep what I just played |
| ⌘T | Tap a new rhythm |
| ⌘B, ⌘[ and ⌘] | Choose a sound, previous and next pattern |
| ⌘L | Loop the section or play the whole song |
| ⌘1, ⌘2, ⌘3 | Song, mixer, versions |
| ⌥⌘I | Settings for the selected part |
| ⌘J | Ask Claude |
| ⌘K | Find anything: commands, sounds, `tempo 96`, `key F minor`, `Am \| F \| C \| G` |

## Working with an AI
Claude, or any assistant that speaks MCP, can work in the song you have open. It never touches your screen: Composr listens on a private
socket on this Mac, and a small helper inside the app translates.

**Connect:** Composr › Settings › AI, then Connect beside the assistant you use. For others, Copy Setup gives you what to paste.
Or press ⌘J to ask Claude inside Composr (needs Claude Code, signed in).

Then ask for things in your own words: "drums that fit what I played", "three darker basslines", "why does the mix sound muddy?"

- **It knows what you're looking at,** so "this part" and "these notes" work.
- **Ideas are offered, not imposed.** You hear each one over your music and keep one, or none.
- **Every change is one undo step** with a name. A version from before its first change is kept.
- **It waits** while you record, tap or drag.
- **It can't hear, but it can measure:** loudness, tonal balance, and what gets in the way of what.

| Tool | |
|---|---|
| `look`, `find`, `listen` | Read the song, search sounds and patterns, measure the mix |
| `change`, `suggest`, `undo` | Edit, offer ideas to try, take its own changes back |
| `play`, `songs`, `versions`, `export` | Only when you ask |

Beats are written as `X..x..X.` and notes as `1:2.5 Eb4 0.5` (bar, beat, pitch, length).

## Layout
- `Sources/ComposrCore`: the music model. No audio, no interface.
- `Sources/ComposrEngine`: instruments, effects, sample-accurate renderer, devices, recording, export.
- `Sources/Composr`: the app.
- `Sources/ComposrAssist`: what an assistant can see and do, in words. No interface.
- `Sources/composr-mcp`: the helper assistants start. It lives in `Composr.app/Contents/Helpers`.
- `Sources/composr-cli`: measures sounds, builds the recorded instruments, renders songs from the command line.
- `Resources/Packs`: the recorded instruments. Sources and licences are in `SOUNDS.md`.

## Checks
- `Scripts/test.sh`: unit tests, and offline renders that measure when notes start.
- `Scripts/selftest.sh`: plays the real app through its features, silently, and drives it through the AI helper. Add `hands` for only the editing gestures, `speed` to measure dragging, `mic` to test recording (turn the speakers on), or
  `shots` to photograph every screen, `chat` to ask the real Claude something (uses a little of your plan).
- `Scripts/try.sh loud`: opens a separate copy with its own songs, for trying things out.
