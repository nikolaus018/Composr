# Progress

Everything in the brief is built. The interface was then rebuilt from scratch, and the main instruments replaced with recordings.

## Done and checked
| Area | How it was checked |
|---|---|
| Making a song from a blank start | By hand in the running app: beat, chords, bass, melody, clap, second section, chord change, mix |
| Playing, recording, pass choosing, notes-then-tap, drum pads, grid editing, undo | Self-test in the real app with timed key presses |
| Grid gestures: select, add, delete, move, resize, copy, paste, zoom, edge scrolling | Self-test with real mouse events, and by hand. Pinch itself and haptics need fingers |
| Beat, takes, tuning and automation: every gesture | Self-test with real mouse events, and by hand |
| Speed of editing | Measured in the busiest starters while playing: a drag step takes 8 to 15 ms |
| Previous, play/pause and next keys | Real key presses sent to the Mac |
| Key and chord detection, parts that follow them | Unit tests; self-test |
| Sections, versions, alternates, copying a track between versions, renaming | Unit tests; self-test |
| AI assistants: every tool, ideas, waiting, undo, errors | Self-test drives the running app through the real helper; unit tests |
| A whole beat made only through the AI tools | By hand: written, mixed, arranged, exported |
| Songs from before version 1.1 | Eight real songs rendered with the old and new version: identical loudness, section by section |
| Note timing | Offline renders: every note within 1 sample at five tempos and buffer sizes, through loops, live edits, tempo changes |
| Audio thread | Heap watched while songs play: zero allocations |
| 187 sounds, 23 effects | Each rendered: plays, stops, in tune, stable at extreme settings, similar loudness |
| 16 starter songs | Rendered: −12 to −15 LUFS, no clipping |
| MIDI | Virtual controller connected and removed while running: notes, pedal, knobs |
| Microphone recording, loop takes | Real recording on this Mac |
| Comping, tuning, time-stretch, tightening audio to the feel | Tests on generated audio; screens inspected |
| Mix, automation, limiter, sidechain, buses | Offline render tests; screens inspected |
| Export: WAV, AIFF, FLAC, AAC, separate tracks, MIDI, loudness targets | Files written and read back |
| Every screen in light and dark, and at the smallest window size | Photographed and looked at |

## Falls short
- **Not everything is a recording.** Some solo instruments, choirs and synths are synthesised. `SOUNDS.md` lists which are recorded.
- **Sounds were balanced by measurement.** Taste needs ears.
- Device delay can shift by about 2 ms between sessions.
- The time signature is the same for the whole song. Key changes work by transposing sections.
- Audio is held in memory: about 11 MB per mono minute.
- The app is signed for development, so it runs on this Mac but can't be handed to others without notarizing.

## Not checked
- A physical MIDI keyboard, and an external audio interface.
- Hearing yourself through effects while recording (needs headphones).
- Recording alignment in the latest build: the speakers were muted. It measured 0.0 ms off in an earlier build, and that code hasn't changed.
- Asking Claude from inside the app (⌘J): Claude Code isn't signed in on this Mac. The connection it uses is tested; the conversation isn't.
- The Connect buttons for Claude Code, Claude and Cursor: they change those apps' settings, so they were left for you.
- The save and open dialogs and drag and drop by hand; the code behind them is tested, except for replacing an existing file on export.

## Continue from here
`Scripts/test.sh`, `Scripts/selftest.sh`, then `Scripts/app.sh`. After changing sounds, run `composr-cli calibrate` (rebuild and repeat until
it settles), then `composr-cli balance`.
