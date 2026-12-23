# Composr

A native macOS studio for making songs, built around one idea: decide **which notes**, **when they hit**, **how long they last**
and **how they feel** separately, instead of dragging note edges in a piano roll.

## Run it
```bash
Scripts/app.sh
```
```bash
open build/Composr.app
```
Needs macOS 15 or later and Xcode's command-line tools. Songs are saved in `~/Music/Composr`.

## Making something
1. Pick a starting point, or Empty.
2. **Chords:** click the chord row, or press ⌘K and type `Am | F | C | G`. Bass, chords and melodies follow.
3. **Notes:** press **N** and play pitches in your own time. No timing needed.
4. **Rhythm:** press **T** and tap any key along with the music. Each tap plays your next note.
5. **Length** and **Feel:** set once for the part.
6. Or press **R** and just play. Your performance is split into notes and rhythm that you can edit separately.

| Key | |
|---|---|
| Space, Return | Play or stop, go to start |
| R, ⇧R | Record, keep what I just played |
| N, T, K | Play notes, tap rhythm, show keyboard |
| L, M | Loop section or play song, metronome |
| B, ⌘K | Browse sounds, find anything |
| 1–5 | Legato, short, let ring, cut previous, as played |
| Arrows | Move or nudge what's selected |
| C, ⌘S | Switch between compared versions, save version |

## Layout
- `Sources/ComposrCore`: the music model. No audio, no UI.
- `Sources/ComposrEngine`: instruments, effects, sample-accurate renderer, devices, recording, export.
- `Sources/Composr`: the app.
- `Sources/composr-cli`: measures every sound and renders songs from the command line.

## Checks
- `Scripts/test.sh`: unit tests and offline renders that measure when notes start.
- `Scripts/selftest.sh`: plays the real app through its features against live audio, silently.

See `DECISIONS.md`, `PROGRESS.md` and `SOUNDS.md`.
