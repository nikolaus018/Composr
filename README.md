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
4. **Change notes** by clicking in the grid, or step through ready-made patterns with the arrows beside the pattern's name.
5. **Click a chord** to swap it. Bass, chords and melody follow.
6. **Hard to play in time?** Choose Play Notes, Then Tap Rhythm: play the pitches at your own pace, then tap when they should land.
7. **Add a section**, change what's different, then mix (⌘2) and export (⌘E).

| Key | |
|---|---|
| Letters | Play the selected part (home row is the drum kit) |
| Z, X | Octave down, up |
| Space, Return | Play or stop, go to the beginning |
| ⌘R, ⇧⌘R | Record, keep what I just played |
| ⌘T | Tap a new rhythm |
| ⌘B, ⌘[ and ⌘] | Choose a sound, previous and next pattern |
| ⌘L | Loop the section or play the whole song |
| ⌘1, ⌘2, ⌘3 | Song, mixer, versions |
| ⌥⌘I | Settings for the selected part |
| ⌘K | Find anything: commands, sounds, `tempo 96`, `key F minor`, `Am \| F \| C \| G` |

## Layout
- `Sources/ComposrCore`: the music model. No audio, no interface.
- `Sources/ComposrEngine`: instruments, effects, sample-accurate renderer, devices, recording, export.
- `Sources/Composr`: the app.
- `Sources/composr-cli`: measures sounds, builds the recorded instruments, renders songs from the command line.
- `Resources/Packs`: the recorded instruments. Sources and licences are in `SOUNDS.md`.

## Checks
- `Scripts/test.sh`: unit tests, and offline renders that measure when notes start.
- `Scripts/selftest.sh`: plays the real app through its features, silently. Add `mic` to test recording (turn the speakers on), or
  `shots` to photograph every screen.
- `Scripts/try.sh loud`: opens a separate copy with its own songs, for trying things out.
