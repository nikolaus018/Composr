# Progress

Rebuilt around patterns, steps, piano roll and a free playlist on 2026-12-23, with nothing premade.
Finished on 2026-12-26 as version 3.0, with 3.0.1 the same day: a list of all songs, takes you can hear or silence one by one, noise reduction.
Version 3.1, also that day: repairs, harmonies, alignment and effects for the voice, vocal presets, Match EQ.
Brought in line with standard DAWs on 2026-12-24: names, transport, loop range, trimming and splitting, M and S everywhere, a real keyboard in the piano roll, MIDI import.

## Done and checked
| Area | How it was checked |
|---|---|
| Patterns that overlap, repeat and are cut short | Unit tests on what the engine plays; self-test with real mouse events |
| Wrong notes are sent back, plain loops aren't | Unit tests, with the bass line the old bug made |
| Notes play exactly as written, whatever the chords are called | Unit tests; checked against the song that sounded wrong |
| Every 808 note hits | Unit test; measured in the same song before and after |
| Kits and loops from Logic Pro, fitted to the song | Unit tests; self-test in the real app; chords of one loop checked against its spectrum |
| Web search in the Claude panel | Real run with the app's own settings |
| Claude writing a beat from an empty song, offering versions of one that's liked, and lyrics | Real runs, read and measured, not heard |
| Builds, drops and fills pass, horror notes and copied loops don't | Unit tests, with grooves and a hook that had gone wrong before |
| Signing in to YouTube and fetching a song with it | Done once for real, by hand |
| A chat for each song, also when Claude opens another one | `selftest.sh window` with a stand-in for Claude |
| Playing, recording, pass choosing, quantize, loop range, split, drum pads, grid editing, undo | Self-test in the real app with timed key presses |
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
| 187 sounds, 30 effects | Each rendered: plays, stops, in tune, stable at extreme settings, similar loudness |
| MIDI | Virtual controller connected and removed while running: notes, pedal, knobs |
| Microphone recording, loop takes | Real recording on this Mac |
| Comping, tuning, time-stretch, tightening audio to the feel | Tests on generated audio; screens inspected |
| Mix, automation, limiter, sidechain, buses | Offline render tests; screens inspected |
| Trimmed and split blocks, solo for one drum, loops in the middle of a song | Unit tests on what the engine plays; self-test with real mouse events |
| A take survives a crash | A file written the same way was read back after the process was killed; self-test for putting it back. Not with a real recording |
| MIDI import | Files written by Composr read back note for note; damaged files; self-test. Not with files from other programs |
| Export: WAV, AIFF, FLAC, AAC, separate tracks, MIDI, loudness targets | Files written and read back |
| Every screen in light and dark, and at the smallest window size | Photographed, and looked at in the real window |
| Every panel opened, closed and interrupted over every screen, at three window sizes | 360 checks that nothing leaves the window (`selftest.sh panels`) |
| Careless use: random clicks, drags, menus, buttons, undo, saving | Thousands of steps per run (`selftest.sh monkey`) |
| A song with 40 channels, 40 patterns and 240 blocks | Opens in 0.2 s, plays at 20% of one core, edits stay quick (`selftest.sh big`) |
| Selecting notes and moving between screens | Timed (`selftest.sh quick`) |
| Recording into the open pattern, retakes, equal loudness, words that follow | `selftest.sh voice`, with a made-up voice; unit tests. Not with a real microphone |
| Singing feedback | The made-up voice's melody is read back note for note; slides, timing, vibrato and cut parts unit tested; compared on real takes |
| Recordings that stay in time | Simulated dropouts, stalls and drifting clocks: at most a few ms off afterwards (unit tests). Not with a real dropout |
| The list of songs: sort, listen, copy, rename, trash, Undo, true dates | Self-test, and by hand on copies of 34 real songs |
| Several takes heard at once, silenced, nudged, moved to a channel and back | Unit tests; `selftest.sh voice`; real Claude in a copy of the song where it had failed |
| Noise reduction | Unit tests; on eight real takes with singing the noise goes down by about 22 dB and the level of the voice stays the same. Measured, not heard |
| Voice isolation, room, breaths, pops | Unit tests on made-up voices with an echo, breaths and pops put in; run on eight real takes: isolation lowers the pauses by 9 to 50 dB, the colour of the voice below 11 kHz stays within 1 dB. Measured, not heard |
| Resonance control, leveler, exciter, doubler, transformer, vocoder, Match EQ | Unit tests for what each is there to do; stable at extreme settings, no memory use while playing |
| Harmonies and alignment | Unit tests: the notes, the sides, the lead left alone; doubles up to 120 ms off come within 22 ms |
| Claude and the voice tools | `selftest.sh voice`; the real Claude on a copy of a real song: a blocked nose, then harmonies in some bars |
| Recording into a pattern that got longer or shorter since the last take | Unit tests; `selftest.sh voice`. Earlier takes used to be replaced |
| Songs that are damaged or gone, and absurd numbers from an assistant | Unit tests; tried in the running app |
| A build from a fresh clone, without the listening models and without a certificate | Built, and all unit tests passed there |
| Memory errors | 207 unit tests under Address Sanitizer: none |
| Songs sound as before | Eight real songs rendered with 2.2 and 3.0. Nothing in the sound has changed since |
| New, earlier or both takes; settings that carry over; saved samples | `selftest.sh voice`; unit tests |

## Full review for 3.2, started 2026-12-26
Every area is used by hand in the real window (`COMPOSR_SELFTEST=drive`) as well as read. "Open" means it hasn't been gone through yet in this pass.

| Area | Pass 1 | What was found and changed |
|---|---|---|
| First launch, blank song | Used by hand: all three ways to start | The app took 705 MB at the list of songs, now 98: the grand piano is only loaded when a song needs it |
| Drum steps and patterns | Used by hand, code read | Open: long patterns, 1/32 and triplet steps |
| Piano roll | Used by hand, code read | Zoom and place are kept over a look at the mixer, and notes stay in view |
| Playlist | Used by hand, code read, loops and trims in a 48-bar song | Copied blocks survive the mixer, Paste lands where you clicked, also from the context menu |
| Recording notes, tapping, MIDI | Code read | Open |
| Mixer, effects, sends | Used by hand, code read, measured | Meters follow the scale printed beside them; −0.8 dB used to end beside +10. At rest 26% of a core, now under 2; playing ten channels 41%, now 8. Effects switched while playing clicked, steps up to 0.56, now none. Balance Levels buried the voice that Listen then complained about: both use one measure now, and a double keeps its distance from the lead |
| Automation | Used by hand, code read | Nothing yet |
| Sound browser, samples, kits | Code read | Open. Sound packs load in a third of a second or less, checked sample by sample against the old way |
| Vocals | By hand in a whole song: take, retake over part of it, Both, a second voice, preset, noise reduction, harmonies in some bars, alignment. With a made-up voice | A mono take is held once instead of three times. Changing a playing recording clicked, now it glides. Listen no longer calls a double buried |
| Lyrics and Sing | Code read, words written in the panel | Open: Sing and tapping lines in |
| Claude panel, ideas, MCP tools | Code read; a whole song written, recorded, mixed and exported with the tools | **Every listen, export, preview and loudness measurement left the whole song's instruments in memory, 76 MB each time.** Found with `leaks`, fixed, tested. All slips in a request are named at once instead of one per round. `edit_pattern` takes chords like `add_pattern` |
| Reference songs | Partly read | Open |
| Saving, versions, undo, crash recovery | Code read; a version saved, the song closed and opened again | Open: comparing and bringing over by hand |
| Export | Song and stems written and measured: 2.4 s for a 48-bar song, −14.1 LUFS asked for −14 | Open: the dialog's save panel |
| Settings, menus, shortcuts, help | Menus listed with a German keyboard: every key is right | Open: help against the app |
| Light and dark, small windows, VoiceOver | | Open. The display was asleep, so nothing was judged from glass or panels |
| Audio engine | Read. Clicks measured: loops, edits, effects, recordings | Three kinds of clicks gone (see mixer and vocals), with tests in `ClickTests` |
| Code | Thread Sanitizer over 138 unit tests and the running app (voice and gesture walkthroughs), `leaks` on the running app | One report, deliberate and noted in `Params.swift`: slider values handed to the audio thread as plain numbers |
| README and help | | Open |

## Falls short
- **Not everything is a recording.** Some solo instruments, choirs and synths are synthesised. `SOUNDS.md` lists which are recorded.
- **Sounds were balanced by measurement.** Taste needs ears.
- Device delay can shift by about 2 ms between sessions.
- No plug-ins (Audio Units). Everything comes with the app.
- The time signature is the same for the whole song. Key changes work by transposing sections.
- Audio is held in memory: about 11 MB per mono minute.
- The download isn't notarized, so macOS asks people to confirm it the first time.

## Not checked
- A physical MIDI keyboard, and an external audio interface.
- Hearing yourself through effects while recording (needs headphones).
- Recording alignment in the latest build: the speakers were muted. It measured 0.0 ms off in an earlier build, and that code hasn't changed.
- The slide animations of the panels: the display was asleep during the last round, so only the layout at rest was checked.
- The Connect buttons for Claude and Cursor: they change those apps' settings, so no test presses them.
- What a beat is worth musically. It's measured, compared with rules of the style and rewritten when it's generic, but taste has no test.
- Dragging from the browser and from Finder by hand.
- The save and open dialogs and drag and drop by hand; the code behind them is tested, except for replacing an existing file on export.

## Continue from here
`Scripts/check.sh`. After changing sounds, run `composr-cli calibrate` (rebuild and repeat until
it settles), then `composr-cli balance`.
