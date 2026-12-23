# Progress

Everything in the brief is built. This file says how each part was checked, and what falls short.

## Done and checked
| Area | How it was checked |
|---|---|
| Notes, rhythm, articulation, feel, chords driving parts | Unit tests; used in the app |
| Sections, one-block changes, versions, alternates, compare, copying a track between versions | Unit tests; self-test; used in the app |
| Note timing | Offline renders: every note within 1 sample at five tempos and buffer sizes, through loops, live edits, tempo changes |
| Audio thread | Heap watched while eight songs play: zero allocations |
| 189 sounds, 21 kits, 23 effects | Each rendered: plays, stops, in tune (within 20 cents), stable at extreme settings, similar loudness |
| Playing notes, tapping, recording performances, keep-last-playing | Self-test with timed key presses against live audio; taps land within 1 ms |
| MIDI | Virtual controller connected and removed while running: notes and knobs |
| Microphone recording, loop takes | Real recording on this Mac |
| Recording alignment | Measured through speakers and mic: 0.0 ms off after "Measure delay" |
| Comping, tuning, time-stretch, tightening audio to the feel | Tests on generated audio; takes and tuning used in the app |
| Arrange, mix, automation, limiter, sidechain, buses | Offline render tests; screens inspected |
| Export: WAV, AIFF, FLAC, AAC, stems, MIDI, loudness targets | Files written and read back; loudness within 0.5 LUFS |

## Falls short
- **Realism.** Everything is synthesised. Pianos, electric pianos, mallets, plucked strings, synths and drums suit this well.
  Solo violin, sax, trumpet and choirs sound like good synths, not recordings.
- **Sounds were tuned by measurement, not by ear.** Levels, pitch and spectra are checked; taste isn't.
- Device delay can shift by about 2 ms between sessions.
- Meter is the same for the whole song. Key changes work by transposing blocks.
- Audio is held in memory: about 11 MB per mono minute.
- The app is signed for this Mac only. macOS asks for the microphone again after each rebuild unless `COMPOSR_SIGN_ID` is set.

## Not checked
- A physical MIDI controller, and an external audio interface.
- Hearing yourself through effects while recording (needs headphones).
- The save and open dialogs and drag-and-drop by hand; the code behind them is tested.

## Continue from here
`Scripts/test.sh`, `Scripts/selftest.sh`, then `Scripts/app.sh`. `composr-cli sounds` measures the library; `composr-cli calibrate` and `balance`
regenerate loudness tables after changing sounds.
