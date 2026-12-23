# Decisions

Each line: the choice, then why.

## Product
- **Name: Composr.** The Renaissance word for the felt beat, and timing is the product.
- **Kept the Notes / Rhythm / Articulation / Feel split.** It removes note-edge dragging. Extended with *lanes* so one part can hold independent voices.
- **Drums use the same model as everything else.** A drum pad is a lane with one pitch and a rhythm, so rhythms can move freely between drums, bass and chords.
- **Playing normally still works.** A recorded performance is decomposed into notes + rhythm, keeping raw timing and lengths, because the user plays piano.
- **Raw timing is always stored; "tighten" is part of Feel.** Quantising is then reversible at any time.
- **Notes remember the chord they were written over.** They can be remapped when the progression changes, while the editor still shows real pitches.
- **Lanes can also be driven directly by the chord track** (chord voicings, arpeggio, root). Often no notes need entering at all.
- **Small nudges are stored as per-occurrence tweaks on top of the lane.** Changing notes or rhythm never destroys them silently, and they can be cleared.
- **Section uses store a typed patch against the section.** Editing the section still updates every use except the fields that use changed.
- **Automation and audio live inside section parts, on every track including buses and master.** One mechanism covers loops, one-off changes and song-length moves.
- **No code-editor styling or modes.** The user asked for whatever suits music best. The computer keyboard plays notes when the on-screen piano is open; otherwise keys are shortcuts.
- **History = working state + named versions + branches, described in plain words ("versions", "alternates"),** with per-track copying between versions instead of automatic three-way merge. Musical conflicts have no sensible automatic answer.

## Sound
- **Every sound is synthesised by this code; no samples ship.** Zero licensing risk, small app, and every sound stays editable.
- **Piano and mallets are modal synthesis with up to 64 partials in SIMD.** Continuous velocity response without gigabytes of samples.
- **Drum hits are rendered once from recipes, then played back.** Offline synthesis can be as expensive as the sound needs.

## Engineering
- **SwiftPM with a bundling script, not a hand-kept Xcode project.** Diffable, and Xcode opens Package.swift directly.
- **Raw AUHAL units rather than AVAudioEngine.** Direct host timestamps for recording alignment, and separate input/output devices without hidden aggregates.
- **Engine runs at a fixed 48 kHz.** The output unit converts for other devices; imported audio is converted once.
- **Audio thread reads an immutable plan swapped by one atomic pointer.** No locks; old plans are freed on the main side.
- **Notes carry their length into the voice.** There are no note-off events to lose, so edits during playback can't leave stuck notes.
- **Audio clips are held in RAM.** Keeps file access off the audio thread; costs about 11 MB per mono minute.
- **Ad-hoc code signing by default.** Needs no account; set `COMPOSR_SIGN_ID` to keep microphone permission across rebuilds.
- **Swift 5 language mode.** Real-time code needs unchecked sharing that strict concurrency can't express usefully.
- **Always build and test with `-c release`.** Debug DSP is far too slow for real time.
- **Project lives in `~/Documents/Composr`, mirrored to a private GitHub repo.** The user asked for both; private is the safer default.
