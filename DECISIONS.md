# Decisions

Each line: the choice, then why.

## What Composr is
- **A professional DAW first, with the option to vibemake everything.** Every tool works by hand at industry standard. Claude can do any of it when asked, the way vibecoding works for software.
- **You're the artist, Claude is the beatmaker and audio engineer.** You write the words, with help if you want it, and you sing. Claude makes beats, sets up and guides recording, edits, tunes and mixes your takes.
- **Never AI voices.** Composr doesn't generate, clone or imitate singing or rapping, and doesn't take a voice from someone else's song. Every vocal is a person at a microphone.
- **The result must not be AI slop.** That's what the strict guidelines are for: the critic, style notes from how records are really made, real recordings, listening to references, no stock patterns. A new AI feature has to make beats more particular and human, or it doesn't go in.

## Product
- **Everything the app needs is inside it.** The listening models used to be found only on this Mac, so a downloaded copy couldn't have heard a reference song.
- **Kept the Notes / Rhythm / Articulation / Feel split.** It removes note-edge dragging. Extended with *lanes* so one part can hold independent voices.
- **Drums use the same model as everything else.** A drum pad is a lane with one pitch and a rhythm, so rhythms can move freely between drums, bass and chords.
- **Playing normally still works.** A recorded performance is decomposed into notes + rhythm, keeping raw timing and lengths. Someone who plays the piano shouldn't have to program it.
- **Raw timing is always stored; "tighten" is part of Feel.** Quantising is then reversible at any time.
- **Tightening applies to playing, not to placing.** Notes put on a spot by hand, and rhythms in triplets or 1/32 steps, stay exactly there.
- **Chords are a label and never move a note.** Notes used to follow later chord changes. That silently turned written bass lines into other ones, a tritone off.
- **Lanes can still be driven by the chord track** (chord voicings, arpeggio, root), for songs from before. Nothing in the interface makes them any more.
- **Small nudges are stored as per-occurrence tweaks on top of the lane.** Changing notes or rhythm never destroys them silently, and they can be cleared.
- **Section uses store a typed patch against the section.** Editing the section still updates every use except the fields that use changed.
- **Automation and audio live inside section parts, on every track including buses and master.** One mechanism covers loops, one-off changes and song-length moves. Sections without automation use the control's own setting.
- **Letters always play notes, and nothing else is ever on a letter.** One rule is easier to trust than modes; shortcuts use ⌘.
- **The song as it was when you came back is kept as a version.** Undo ends when a song closes, and nobody remembers to save versions.
- **History = working state + named versions + branches, described in plain words ("versions", "alternates"),** with per-track copying between versions instead of automatic three-way merge. Musical conflicts have no sensible automatic answer.

## The workflow (rebuilt 2026-12-23)
- **Patterns, a step rack, a piano roll and a free playlist.** FL Studio's way of working, made easier. The song view with fixed sections and ready-made parts is gone.
- **Nothing premade in the interface.** No styles, patterns, progressions or auto-arranging. A song starts with four empty drum rows. The old starters remain only as test material.
- **One window.** Browser, playlist and editor sit together instead of floating, so there's nothing to arrange.
- **Standard names, standard places.** Velocity, quantize, swing, humanize, sends, automation, mute and solo as M and S, metronome, count-in and loop in the toolbar. The first version avoided such words as jargon, but anyone who has seen another DAW, or a tutorial, then had to translate. A short help tag says what each one does.
- **No modes of its own.** Entering notes first and tapping their rhythm afterwards, and a command palette, were clever and unlike any other DAW. Both are gone. ⌘K is musical typing, as in Logic and GarageBand.
- **The piano roll shows every key.** Folding to the scale is an option. Rows that were missing made people look for them.
- **A block can be cut at the front as well** (`skip`), and split. The music stays where it is; only the edge moves.
- **A pattern plays from its top every time,** or from where you put the playhead. It went on from where it had been stopped, so a beat started on a random step.
- **Choosing a block never moves the playhead.** Editing and listening are separate things.
- **A pattern that isn't in the playlist is played on its own,** also when Song was chosen. Otherwise a new pattern was silent.
- **Arrow keys never open another pattern.** With nothing selected, left and right move the playhead.
- **Steps, Piano Roll and Automation are three tabs.** Automation was hidden in a menu, and the lit tab beside it did nothing.
- **The editor bar leaves things out instead of pushing.** In a small window it shifted the whole view aside.
- **Key labels follow the keyboard layout.** Musical typing goes by where a key is, but showed the letters of a US keyboard: Y for Z, and ; for Ö.
- **The cursor stays where it was** when you come back from another app. It was cleared, and the next words played the drums. ⌘4 and ⌘J put it into the lyrics and the message box.
- **The clicked effect opens and the others fold up.** The mixer's panel shows the effects first. Scrolling to one inside a form didn't work reliably.
- **A step is at least thirteen points wide,** with bar numbers on top. Longer patterns scroll instead of shrinking to slivers.
- **Nothing covers an empty piano roll.** The hint sat where the first note goes.
- **A new song that was only talked about is kept.** It was removed together with its chat.
- **Signing out of Claude says what else it does.** Composr uses Claude Code's login, so signing out counts for the whole Mac.
- **A song with a playlist opens in Song mode.** Pressing Play on a finished song played its first four bars.
- **A drag across the bar numbers loops, a click moves the playhead.** Looping belongs to Song mode, because a pattern repeats anyway.
- **A pattern is still a `Section`, a block is still a `SectionUse`** in the code, with a place, a row and a length. Older songs open unchanged and sound the same.
- **Blocks without a place follow each other,** as before. Moving one writes every place down first.
- **Rack rows show the whole pattern.** What you see is what plays, with no hidden shorter loops.
- **A sample is a row of steps** until you choose to play it on the keys.
- **The lyrics helper offers and never writes.** Syllables and rhymes are counted by ear-like rules, so they work without a dictionary, in more than one language.

## Working with AI
- **You and the AI have exactly the same features.** The menus are built from one list, `Action`, where every command names its counterpart for the AI, and a test fails when one is missing. The AI's words are the interface's words, so what Claude says can be found on screen.
- **The Claude window inside the app is the main way in.** Outside assistants use the same tools and come second.
- **A critic reads what assistants write before anyone hears it.** It looks for what an ear catches at once: clashes, a bass off its chord, a groove that never settles. The first critic punished familiar chords and repeated bars, and the beats got strange. It never judges the musician's own playing, and lets a beat through after two rewrites.
- **Every sound has a plain description of what it's really like.** Claude can't hear, and preset names mislead: "Frozen Bells" for a dark beat came out as Christmas.
- **Claude may search the web and read pages, nothing else outside Composr.** Asked about a song it could only guess.
- **Claude listens to the song you name instead of reading about it.** Asked for a beat like a song it knew, it searched five times, found no chords and guessed. Tempo websites were its best source; the recording is a better one.
- **All rounds of a loop are laid over each other.** A detector mishears single hits, rarely the same one twice.
- **The drums overrule the beat tracker.** Programmed drums lie on an even grid. The tracker heard 97 bpm in 3/4 where the drums say 130 in 4/4.
- **The recording is thrown away, and its voice and main tune aren't handed over as parts to use.** A reference is there to learn from. The beat stays yours.
- **You can sign in to YouTube yourself.** YouTube stopped handing some songs out without. Only its cookies are kept, in the keychain. Copy-protected uploads stay locked.
- **A new beat starts from a real song.** Written from memory, they all came out the same.
- **Only what's broken is written again.** A rejected request waits, and Claude sends the correction. The critic never counts rests, builds, drops and fills as a groove, and small remarks never block.
- **Every song has a Claude of its own,** with short notes about you that carry over. One conversation ran through six songs and half a million tokens.
- **Claude reaches for recorded loops and kits where a style is built on them,** says which it used, and writes the rest itself.
- **No tool writes music by itself.** Automatic chords and stock patterns were the easy way out, so assistants took it.
- **Style notes describe habits, not loops.** Otherwise every trap beat would be the same trap beat.
- **Assistants use the same edits as the interface, over a private socket.** Screen control is slow, breaks easily and takes the Mac away from you. No network port, so no permission dialogs.
- **The helper only opens Composr when a tool is used.** Assistants start their helpers with every session, and that mustn't open an app.
- **Few tools, one `change` with many ops.** Related edits become one undo step, and either all happen or none.
- **Taste goes through `suggest`.** Ideas are heard over the music before anything counts.
- **Music is text a musician could read.** `X..x` and `1:2.5 Eb4 0.5` take little space, and what is read can be written back.
- **Errors say what would have worked,** so an assistant can correct itself without asking.
- **Edits wait while you record, tap or drag.** Otherwise one of you loses work.
- **The panel always shows that Claude is working, and for how long.** Between two steps it showed nothing, which looked stuck.
- **Claude stays with the music.** It's a music app, not a place for personal questions. It's told the country the Mac is set to, so prices and phone numbers fit.
- **A liked beat is never overwritten.** Asked to make it catchier, Claude offers versions. When it does replace something, the version before is kept and can be brought back.
- **A beat is held against the record it's modelled on,** without the record's voice: loudness of drums, bass and tunes, brightness and width.
- **Listening is measured.** Language models can't hear, and guesses about a mix are worse than none.

## Interface
- **A recording goes into the pattern that's open.** Then into earlier takes at that place, and only then into a new pattern. Retakes used to pile up as "Vocals take" patterns, and the vocal pattern stayed empty.
- **One pattern holds all the voices of a song, each on its own channel.** A pattern is for singing when it has nothing but voices in it; then the song plays along, the rack shows only the voices with a record button each, and it grows to the front or the back as needed. A second voice once turned it into an ordinary pattern: the beat went silent and the next take made a new pattern.
- **Add Voice copies the sound, not the singing.** Duplicate Channel copies both.
- **Level and tuning belong to the voice, not to the take.** They sat on each recording, so every new part came in raw and quiet and had to be fixed again. New recordings start like the newest one on their channel.
- **The first take is put at the level of the beat.** Measured over the moments with singing in them. It matched mixes that were already found good to within 1.5 dB.
- **Covering an earlier take asks: new, earlier or both.** A canon was cut off, because takes on one channel replace each other as in every DAW. Both plays them on the same channel.
- **Every take has a speaker.** Newer takes silently covered older ones, and "why is take 8 muted" had no answer on screen. Now each take says whether it's heard, partly heard or silent, and a click changes it. Takes that sound together are tuned and timed one by one, because two voices at once have no pitch.
- **Both used to make a new channel, and doesn't any more.** Takes belong in the channel they were sung on. A channel of its own is still there for a take that needs its own level or effects.
- **A note pinned by hand belongs to its take.** Pins stayed where they were in time, so they bent the next take sung over them.
- **Which part of a take has singing in it is kept with the take.** Without it, playing all of a take would also play the minutes of waiting.
- **Noise reduction works on the recording, not as an effect.** It can learn the noise from the whole take, costs nothing while playing, and carries over to later takes. A gate only helps between the words.
- **A recording is put back in time from timestamps.** Both devices note when each block came. A gap becomes silence, a stall and drifting clocks are taken out. A phone as microphone once dropped out and shifted the rest of a take.
- **A silent input is checked against its neighbour.** On some interfaces the microphone is input 2. Only the first two count, because later ones may loop the song back.
- **Being in time is judged by the beat, never by lyric cues.** Those are a rough reading guide, and judging by them called good timing late.
- **A note's pitch is where it settles.** Slides into it used to count as flat. Only the part of a recording you can hear is judged.
- **A take is never thrown away for being quiet.** It used to be, with "Nobody sang". Now it's kept, and only doesn't replace what was already there.
- **A take is on disk while it's being recorded** (`unfinished.caf`, a format that can be read even when it was never closed), and comes back if Composr or the Mac goes down.
- **Only the stretch that was sung counts as a take.** People listen to the last part and sing the next; their silence once replaced what was already there. A short overlap at a join ends the older part, a longer one is a second voice and stays.
- **Recording begins on a bar line, and trying again goes back to where the last take began.**
- **A pattern with only a voice in it records over the whole song,** whatever the Pattern / Song switch says. On its own there'd be nothing to sing to.
- **When a line is sung is part of the line** (`▸17.3 words`). It survives editing, can be typed, and the Sing view follows it.
- **Rebuilt after the first version.** It showed everything at once. Now only the song and one part are visible, and the rest opens on request.
- **Apple's own controls everywhere, custom drawing only for the grids, waveforms and faders.** It should look as if Apple had made it.
- **One panel on the right, with named tabs: Claude, Lyrics, Channel.** Five look-alike toolbar toggles made people guess. The panel keeps its place and its tab, also between songs.
- **The browser is a real sidebar.** Same look, search field and button as in every other Mac app. In a small window it takes turns with the panel, so there's always room to work.
- **The message box is always there; suggestions are extras.** New Chat is always visible, and earlier chats are kept with the song.
- **Content never decides the window's size.** Everything sits in `Steady`, which only takes the space it's given. A new chat once made the panel ask for more height than the screen has, and the whole window came apart.
- **Double-clicking a kit changes the kit; it doesn't add another.** People try kits over a beat. An instrument without notes is replaced too. "Add as New Channel" is in the browser's menu.
- **A block that differs from its pattern says so, and edits stay in it.** Otherwise changing one block by hand would change them all.
- **A new time signature keeps blocks and chords in their bars, and notes in their timing.** Only the bar lines move.
- **Views listen only to what they show.** The toolbar and menus follow `head`, a small copy of the song's name, tempo and key. Reading the whole song there rebuilt the window on every note.
- **A random user is part of the tests.** `selftest.sh monkey` clicks, drags, types and undoes at random, and checks the window, the song, undo and saving after each step. It found bugs that planned tests hadn't, a crash among them.
- **Volume, mute and solo are always visible, in the same place.** They used to appear under the pointer, and balancing meant leaving the song.
- **One list of all songs is the first thing you see,** as a plain Mac table: sort, search, rename, duplicate, trash with Undo. The narrow list before it had no columns, and with "Untitled 12" to "Untitled 19" nobody could tell which was which. Space plays a song's fullest part, because names don't say how something sounds.
- **Opening a song never creates anything.** A song that had been deleted came back as an empty folder, and a folder picked by mistake got two new ones inside.
- **Numbers no song has are put right as it opens.** Songs get passed on, and a tempo of zero would stop the app.
- **A song that was only opened isn't saved again.** The date in the list says when you last worked on it.
- **A song nobody changed is removed when you leave it.** The folder used to fill up with "Untitled 27".
- **A failed save stays on screen until it works.** It used to be recorded and never shown.
- **The Add row never changes.** Buttons that come and go make people miss.
- **The note grid always covers the whole keyboard.** Rows that appear as you add notes move the grid under the pointer.
- **One click selects, two add or delete.** On a trackpad a near miss is common, and a near miss must never change the music.
- **The note grid is an AppKit view.** Pinch around the fingers, momentum, haptics and exact two-finger clicks need real trackpad events.
- **Editing one note never changes another.** Notes keep the lengths you see, even in parts that connect their notes automatically.
- **Menus wait while a sheet is open, and Esc closes every sheet.** Commands used to change the song behind it.
- **A test picture isn't the window.** Pictures drawn off screen show glass and segmented controls wrongly. Standard controls were once replaced because of that. Look at the real window (`screencapture -l`) first.
- **Every editor follows the note grid's rules.** Learn one, know them all.
- **A first take starts at the first note, to the bar.** Bars spent getting ready aren't music.
- **Automation starts from the slider it changes.** A separate screen with a list of targets was hard to find and to connect to a sound.
- **Drum kits and recordings are kept only while in use.** Loading everything up front took 1.3 GB.
- **Test songs live outside Documents, and builds are signed with one certificate.** Otherwise macOS asks for permission again after every build.
- **The click that closes a popover does nothing else.** Otherwise it leaves stray notes.
- **The first recording has no fixed length.** You don't have to know how long the idea is before playing it.
- **Exports are As Mixed unless you choose otherwise.** The old default turned a finished, loud mix down to −14.
- **Exports are written elsewhere and moved into place when complete.** Cancelling must never cost you the older file.
- **`~/Music/Composr`, saved continuously, and a song's name is its file name.** Nothing to remember, and Finder shows the same names.

## Sound
- **A loop in the middle of a song picks up what's already sounding at its start,** and stops what hangs over its end. Otherwise pads go missing in the second round.
- **Notes with a length of their own are always struck anew; only overlapping ones slide.** Back-to-back 808 notes used to be one hit that faded through the whole line.
- **Logic Pro's and GarageBand's sounds are read where they are.** Songs get copies of what they use; nothing of Apple's is in this repo.
- **Built-in drums are tuned against 78 professional kits by measurement** (`composr-cli drums`): length, brightness, balance.
- **Recorded instruments for the everyday sounds, synthesis for the rest.** A pianist hears a fake piano at once. Only recordings that may be redistributed are used; see `SOUNDS.md`.
- **Recordings ship as compressed files and open into memory.** Keeps the app near 125 MB and file access off the audio thread.
- **Synthesised pianos and mallets use up to 64 partials in SIMD.** They stay as alternatives, and as the fallback if the recordings are missing.
- **Drum hits are rendered once from recipes, then played back.** Offline synthesis can be as expensive as the sound needs.

## Engineering
- **SwiftPM with a bundling script, not a hand-kept Xcode project.** Diffable, and Xcode opens Package.swift directly.
- **Raw AUHAL units rather than AVAudioEngine.** Direct host timestamps for recording alignment, and separate input/output devices without hidden aggregates.
- **Engine runs at a fixed 48 kHz.** The output unit converts for other devices; imported audio is converted once.
- **Audio thread reads an immutable plan swapped by one atomic pointer.** No locks; old plans are freed on the main side.
- **Notes carry their length into the voice.** There are no note-off events to lose, so edits during playback can't leave stuck notes.
- **A processed recording is filed under a name with a fixed key order.** Without it the same clip was never found again and rendered for ever, on every core.
- **Audio clips are held in RAM.** Keeps file access off the audio thread; costs about 11 MB per mono minute.
- **Signed with the Apple Development certificate when there is one, ad hoc otherwise.** Permissions then survive rebuilds.
- **Swift 5 language mode.** Real-time code needs unchecked sharing that strict concurrency can't express usefully.
- **Always build and test with `-c release`.** Debug DSP is far too slow for real time.
- **The models aren't in the repository, and the app builds without them.** They're 380 MB, and one of them may not be used commercially. A copy without them does everything except listening to reference songs, and says so.
