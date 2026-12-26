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
Not finished. Pass 1 touched every area, some only lightly. Passes 2 and 3 so far went through some of them, as marked. It's done when one pass over all of them finds nothing to change.

| Area | Pass 1 | Pass 2 | Pass 3 | What changed |
|---|---|---|---|---|
| First launch, blank song | By hand, all three ways to start | – | – | 98 MB at the list of songs instead of 705: recorded instruments load when a song needs them |
| Drum steps and patterns | Clicks and painting; 1/32 steps, 16 bars, 6/8 and 7/8 set by tool and looked at | Lengths | Painting, velocity, rolls, zoom | Every time signature counts its own beats. A longer pattern no longer slides over the next block |
| Piano roll | Adding, menus, copying, undo while playing | – | Barely | Zoom and place are kept, notes stay in view |
| Playlist | Moving, loops, copying | Overlaps | Placing, pasting, loops | Copied blocks survive the mixer, Paste lands where you clicked |
| Recording notes, tapping, MIDI | Three notes with count-in by hand; self-test | Interrupted by hand | – | The metronome was off the bar line in 6/8, 7/8 and 12/8 |
| Mixer, effects, sends | Looked at, processor time and clicks measured. Few controls moved by hand | – | – | Meters follow the scale beside them and cost far less. No clicks when effects change |
| Automation | Points, menu, undo | Copying | Points, undo | Paste lands where you clicked |
| Sound browser, samples, kits | Search and use by tool, damaged and missing files | – | – | Three drums are a kit. Damaged files say so in words |
| Vocals | A whole song: takes, retake, Both, double, preset, harmonies, alignment, by hand and by tool. Pitch editor only as a picture | Two voices taking turns, copying recordings | Looked at | A take is held in memory once, not three times. Recordings can be copied |
| Lyrics and Sing | Typing, places by tool, countdown. Tapping lines in not tried | – | – | Claude can give places as a list |
| Claude panel, ideas, MCP tools | A song made with the tools; ideas shown. Not with the real Claude | A second song | Ideas picked, undo, settings | A leak of 76 MB for every listen, export and preview. All slips in a request named at once |
| Reference songs | One file heard | – | – | – |
| Saving, versions, undo, crash recovery | Comparing versions; self-test | Odd names, copies | Listed by tool | – |
| Export | Song and stems by tool | AAC | – | – |
| Settings, menus, shortcuts, help | Menus listed, help and AI settings looked at | – | – | Help names every shortcut |
| Light and dark, small windows, VoiceOver | Every screen as an off-screen picture; VoiceOver from the code only | Panels in the real window | – | Automation points and sung notes can be reached |
| Audio engine | Read in part, clicks and levels measured | Five songs rendered with 3.1 and 3.2: the same | – | No clicks when a playing recording changes. Balance Levels and Listen agree |
| Code | Thread Sanitizer, `leaks` | Unused code. Instruments, effects, repairs and the listening code are still unread | – | Leftovers of the first interface removed |
| README and help | Numbers checked | – | – | Mixer picture renewed |

Open: in one full check the self-test's "a held key stops when you go to another channel" failed because the held organ made no sound at all. A build was running beside it. It passed in 12 further runs, 9 of them under load, and a key pressed right after adding a channel sounded 300 times out of 300. The cause isn't known; the check now says more when it fails.

## Falls short
- **Not everything is a recording.** Some solo instruments, choirs and synths are synthesised. `SOUNDS.md` lists which are recorded.
- **Sounds were balanced by measurement.** Taste needs ears.
- Device delay can shift by about 2 ms between sessions.
- No plug-ins (Audio Units). Everything comes with the app.
- The time signature is the same for the whole song. Key changes work by transposing sections.
- Audio is held in memory: about 11 MB per mono minute, and more for takes that are repaired, tuned or harmonized.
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
