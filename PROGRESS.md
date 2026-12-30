# Progress

Rebuilt around patterns, steps, piano roll and a free playlist on 2026-12-23, with nothing premade.
Finished on 2026-12-26 as version 3.0, with 3.0.1 the same day: a list of all songs, takes you can hear or silence one by one, noise reduction.
Version 3.1, also that day: repairs, harmonies, alignment and effects for the voice, vocal presets, Match EQ.
Version 3.2, the same day: a full review, see below.
Version 5.26, 2026-12-30: a review before a recording session. The changes since 5.23 were read line by line, along with the first chat after 5.25, and an evening of recording was rehearsed on a copy of a real song: old takes deleted, sung again, undone, closed and opened.
Fixed: a take sung again after deleting the old one took over the setup of the newest recording on its track. In that song one part of six was set up differently, so all the others would have come back with stronger tuning, more noise reduction and no softening of S sounds. What's sung where a deleted take was gets that take's setup now. Once the song was closed in between, it's what most of the voice had. Whoever sets the voice up anew afterwards has the last word.
A voice with two EQs could only have the first one automated, by Claude and in the menu, where both were called the same. The second is EQ 2 now.
Beat While Recording left echo and reverb that are sent before the fader at full level. The microphone check could show what it had heard before it was closed. Claude is told that both halves of a split region are still linked: it had emptied both by changing one.
How it was checked: Record and Stop run in a self-test now as a singer presses them, with only the microphone made up, at full level, with the beat turned down, and with input monitoring. All unit tests and self-tests, without windows because somebody was working on the Mac; the four that need a real mouse can't pass that way. 36 real songs sound the same as in 5.25. Not checked: a take through a real microphone with the beat turned down, and by ear.

Version 5.25, 2026-12-29: what the evening's chats showed. All in-app chats up to now were gone through again, the newest ones line by line, and each fault was confirmed on copies of the real songs before anything was changed.
New: **Microphone Check**, beside the tuner: level, low end and distance from the noise while you sing, with a word on which way to move. Claude can listen live the same way and compares each place with the one before; it had said that it can't. **Beat While Recording** turns the rest of the song down by 3 to 12 dB while a voice is recorded. Twice that evening the beat was too loud to sing over, and Claude had built a bus into the song for it. The take, the mix and exports know nothing of it.
Fixed: moving a take left softened S sounds and levels behind when they were set without naming the take. The release check went on finding noise in a take that had been deleted, so noise reduction seemed to do nothing. A copy of a voice also copied Input Monitoring, and you heard yourself through every copy. A beat that was refused because no song had been listened to yet was thrown away, and Claude wrote all of it down a second time; it waits now. "All recordings" of a track with a single one may name places in it.
Claude moved a verse by 45 ms onto the beat because of a timing number that chance could have made. The number is only given when it's sure, and takes are moved only when the singer says that the timing is off.
Long chats are summed up later, and the chat says so while it happens. That half minute had looked like nothing going on.
Looked into and not confirmed: that copies of one take, left and right, are what sounded like a tin can. In that mix they change single frequencies by less than 2 dB. Recordings aren't placed too early either: a clear take lies 12 ms from the beat.
How it was checked: unit tests, all self-tests, the ones with the mouse in a real window, 36 real songs that sound the same as in 5.24, the real Claude on copies, and a look at the new popover on screen. The microphone check was run over the raw takes of three songs, which showed that it took soft syllables for noise; it waits for a pause now. Not checked: a live microphone. What still makes the vocals sound unfinished is open; only the ear can judge that.

Version 5.24, 2026-12-29: the real recording of a song. Asked for a 1:1 copy, Claude went from strings to a piano to a bell, and then asked for a file, because listening to a song keeps no sound.
New: **Add to Song** in the window for reference songs, and `samples` song for Claude. The song is fetched, taken apart, and every instrument lies on a track of its own with its bars on yours, in one step. An empty song takes on its tempo and key. Claude can open that window at the song you talked about, and no longer asks for files.
Fixed: what Claude had heard for a beat was forgotten when the song was closed and opened again, so the finished beat was turned down and written a second time.
A voice kept its tuning, level, noise reduction and repairs only as long as a recording was there to copy them from. Whoever deleted a take to sing it again got an untuned one at another level, right after Claude had promised the same mix. The track keeps them now, and Claude is told what the next recording starts with.
Claude took a boomy sound for a wrong place in front of the microphone and asked for another take, which measured the same. Low notes lie around 200 Hz themselves, so it takes that out with the EQ first, and the hint says by how much.
How it was checked: a beat at a known tempo was brought in, rendered and measured. That showed every hit 35 ms early, because the listener reports attacks late; the real attacks in the recording correct it now, and all 72 beats land within 2 ms, or within about 10 when the song is stretched. A freely licensed song was fetched from the internet and taken apart. The self-tests ran without a window, among them recording, tuning, deleting and recording again. The real Claude was asked the same question as in that chat: it opened the window for the song instead of asking for a file. Not checked: how a brought-in song and a sung-again take sound to the ear, and the new menu clicked by hand.

Version 5.23, 2026-12-29: what was missing. Asked whether a microphone's setup can be kept, the answer was "only its effects". The list of 26 December had named whole channels, 3.3 built two of the three things on that line, and every review since tested only what was there. So Logic's guide was gone through again topic by topic instead of area by area.
New: **Channel Preset** keeps a whole channel for every song (effects, sends with their buses, level, pan, pitch correction, repairs), and new voices can start with one; instruments and drums can start with a sound of your own. Automation goes along when regions are moved, copied or repeated, unless it's switched off. With several regions chosen, the inspector sets all of them, and one recording's tuning and repairs can go to the whole voice; by hand that took one region at a time, while Claude always could. Step Input, Notes About the Song, Turn Repeats into Regions, Move End to Playhead, ⌥-click S to hear one track alone, Turn Off All Solos and Mutes, Share after an export, position in minutes, the tempo and key under the playhead, the wave on the track while it's recorded, single lyric lines timed by hand, Delete All Silent Takes, and drums, instruments and buses in the Track menu.
Fixed: a region cut less than a quarter of a beat before its end was heard twice there. Bounce in Place from a region's own menu muted chosen regions on other tracks without bouncing them. Your own sounds couldn't be dragged onto the tracks. Of several files dropped on a track's name, only the first came in. Audio to Notes took the first chosen recording instead of the one clicked. Saving a sound, chain or settings under a name that was taken replaced it without asking. Naming a part and pressing Cancel left it there.
Known and not solved: under an artificial overload, with ten copies at once and every core busy, a copy sometimes quit while the list of songs was updated (SwiftUI's table with columns). It wasn't seen in normal use. Two attempts didn't stop it or did harm and are out again; the list only no longer animates its rows, which is a guess.
How it was checked: unit tests with random songs ten times as many as usual, which found the cut; the self-tests with real windows, 36 real songs that sound the same, random users who know the new features (before the last cleanup), and the real Claude, who saved a microphone's setup and landed a region on a bar when asked in one sentence. Looked at on screen: the inspector, song notes, the tempo popover, step input and the naming dialogs. The screen was locked after that, so the recording wave, the inspector with several regions, the view menu and Share were only tested, not looked at. Not checked: a real microphone.

Version 5.22, 2026-12-29: the interface looked at again, this time at real size.
Toolbar: the lit panel buttons filled the whole height of their bar, and two were circles while the third was a box. They lie inside it with the same space all around now. It was missed in 5.21 because the photos were looked at at half their size; every screen, sheet and popover has been looked at pixel for pixel since.
Found that way: names of short parts were cut in the middle of a letter. Every sheet had margins of its own, and Export's buttons stood further right than its form. In the mixer, the first time it opened, some volume fields came out higher than others and their faders ended elsewhere. The lyrics header moved by two points between Write and Sing. The curve of the EQ reached past its rounded corner, and the first velocity in the piano roll lost half its head.
Words and numbers: a real minus sign in every effect, sizes with a point everywhere, printed apostrophes in what the engine says, "Arrangement" instead of "Playlist" among the differences between versions, and drum names in one size on the pads.

Version 5.21, 2026-12-29: the whole interface held against Apple's guidelines and against Logic Pro.
Toolbar: every button that opens a panel lights up in the same grey, the inspector's too, as in Logic. Blue is left for loop, metronome and count-in. Export stands apart from them.
Inspector: the groove and note settings had lost their lines and headings in 5.20 and are ordinary rows again. Menus stand in line with everything else.
Messages and long tasks lie at the lower edge instead of over Add Track and the bar numbers. The tempo, sound and tuner popovers can be read over any track, and the tempo popover is sorted into groups.
Menus: items say Show or Hide or have a checkmark. ⌘F finds a sound or a song, ⇧⌘A selects nothing, ⌘P prints the score, and the browser is on ⌃⌘S like every other sidebar. Track Settings (⌘7) was the same command as Show Inspector (⌥⌘I) and is gone.
Controls: Mute is teal, so red only means recording. Pop-up buttons where one of several things is chosen, the system's search field, faders that go grey in a window at the back, no text under 10 points, short help tags, and the whole name of a short region when you point at it.
Accessibility: Reduce Motion stops the slides, and VoiceOver reads messages.
How it was decided, and what stays as it is: DECISIONS, Interface.

Version 5.20, night of 2026-12-28: a mixer that stays quick, panels that slide as one piece, and a search for lost music.
Speed: the mixer drew every channel again with every fader move, so it got slower with every track. A move takes 14 ms with six tracks and with sixty, where sixty took 130. It opens in 0.17 s instead of 0.84. The track list had the same fault, more mildly. Big songs change about a third quicker. Dragging a note with the inspector open takes 16 ms a step instead of 33, because the inspector and the toolbar rest while the chosen track stays as it is.
Panels: lyrics and Claude slide like the inspector, laid out from the start, so words don't wrap anew on the way. In a small window, opening and closing the settings quickly could make the whole window wider; the panels wait for each other now. Closing the browser frees the keyboard. The tuner's needle glides, and it can be read over any track.
Lost music, found with random songs that are changed at random and compared note by note (`ShuffleTests`): moving a part that brings another time signature to the front, or cutting off the beginning, made regions shorter and dropped their notes. Moving or repeating parts lost keys and time signatures further on, and the places of the lyrics. A copied voice took the words away from the original. Automation in steps became slopes when time was cut. Versions of a track that weren't playing stayed behind when time was put in. Two pieces of a recording that were joined lost the takes chosen in the second and got their gain twice, cut recordings with moved words shifted by up to 0.06 s, and in reversed ones louder spots stayed where they were. Singing over a take whose words had been moved or turned up by hand did the same to the new one. Regions pulled or looped over the next one played on top of it. Cropping a region that comes round to its beginning lost notes. Normalize, Split into Phrases and Soften Sharp Spots wrote their result into whatever region was open by the time they were done. All fixed, each with a test.
Damaged songs: a file with numbers no song has could stop the app each time it was opened. Every number is checked when a song opens now (`DamagedTests`); 125,000 damaged files open or are refused, and 50 real songs pass unchanged. Killed in the middle of work twenty times, the app left no broken song.
For assistants: an impossible bar number took the whole app down. Half a million careless requests to the change tool and some thousands to the others in the running app bring no crash now (`CarelessTests`, `selftest.sh careless`).
Checked: unit tests, the self-tests without a window, random users, every effect and instrument with random settings, and 36 real songs, which sound the same as in 5.19. The real Claude made a beat, repaired a hook and wrote a guide melody on copies; one change was sent back twice because two notes clashed. Not checked: how the panels look in motion after the last fixes, since the display was asleep (that the window keeps its size was), and anything with a real microphone.

Version 5.19, 2026-12-28: a review of the day's versions, in the real window and in the day's real chats.
Panels: track settings, lyrics and Claude fit beside each other on a small MacBook, because lyrics and Claude get narrower before one of them has to go. None can be pulled so wide that the song is cut off. A panel that only made room is open again after quitting. With lyrics and Claude both open, ⌘J and ⌘4 go to the one you want to write in; since 5.18 they closed it. What's typed to Claude and not sent yet stays when the panel closes. The mixer shows the chosen track, and its bar fits beside open panels.
Without AI: a switch in Settings, AI takes Claude out of the interface, with its button, its panel and every command that asks it. Export has moved to the right end of the toolbar.
Claude: Try Again works in a song that was closed since. Messages typed ahead are no longer lost when an answer fails, and Stop puts them back into the box. A beat may be as long as the voice it's made for: a recording of nine bars was sent back three times as too long a beat. Places like "8:4.5" are understood wherever a region begins or ends, and versions brings things back by the names compare gives them.
Reference songs: they're fetched without the YouTube sign-in first, and with it where YouTube asks for that. Every song that wasn't known yet had failed with a 403 since the afternoon. When one copy can't be had, the next one is tried, on SoundCloud too. A song that had failed was fetched again without the account; that the sign-in was the cause is likely, but wasn't tried with it.
Tests: without a window, the self-tests for tracks and for use by hand had stopped halfway since 5.11 and said that all was well, because the app quit when a dialog closed. Tracks ran 21 of its 136 checks. An early end counts as a failure now. Running in full, and for the first time in weeks with real windows, they found that the inspector closed by itself when it was opened again while still sliding away, which is fixed, and one check that had been out of date since 5.12.
Also: the helper for assistants no longer crashes when the assistant quits in the middle of a request.
Read this time: everything new since 5.12 in the interface, most of the rest of the interface, the panels, chat and reference songs, the repairs and effects for voices. Not read again: the core, the other engine parts and the score. Not checked: monitoring and singing along with a real microphone.

Version 5.18, 2026-12-28: input monitoring is a button on the track and in the mixer, and the inspector is the chosen track and nothing else. Lyrics and Claude have a button and a panel of their own; Claude is closed until it's opened. When the song would get narrower than 600 points, panels make room and come back later. A song left with input monitoring on is heard when it's reopened; the switch was on and nothing came through. A closed inspector no longer slows down edits. SwiftUI's list quits the app when the browser closes while it's still being filled, so panels wait a moment before they make room. Checked with the unit tests and the self-tests without a window, apart from the four mouse tests that need one. Not checked: monitoring with a real microphone, and how the panels look while they slide.

Version 5.17, 2026-12-28: words to sing along to stand still. The guide melody slid past without a break, which made the user motion sick. Now it stands in two rows: one is sung while the other shows what comes next, and a row only changes, by fading, while the other is sung. Lyrics in the Sing view stay where they are until the page is full, then it's turned; words light up whole, and only real pauses are counted in. In quick lines the last syllable no longer belongs to the next line. Looked at in pictures of a hidden window; how it feels in motion is for the user to say. Known from before: with many test copies at once, the assistant test sometimes quits early without a failed check; 5.16 does too.

Version 5.16, 2026-12-28: the Claude panel says when Claude Code is too old for the newest Opus, and updates it when asked. It goes by a note Claude Code keeps in its own settings, so small releases aren't mentioned; if that note ever changes its form, nothing is said. An answer under way is finished first, and the chat goes on with the new version. Tested with a stand-in, including an update that fails; the line itself hasn't been looked at on screen.

Version 5.15, 2026-12-28: judgements that hold for real music. 5.14 cut S sounds until they lisped, because the limit for them was a guess. So every number Composr judges sound by was held against the 34 released songs it has listened to, 23 of them with a voice, and against a released vocal. Wrong were: what counts as a sharp S or a shrill moment (a hit had 111 shrill ones a minute), how a balanced voice sounds (up to 10 dB too dark on top, nearly every Pashanim and Lyno song counted as sharp), how loud a voice sits (half a decibel under the beat, released are 4 to 6), how loud all tunes are together, how low a bass may go (C1 was sent back), and the curve for mastering. The rules for drums held. Sibilance, De-esser, Soften and click removal were rebuilt so that none of them can take an S or a T away.
Also: the live Pitch correction and the Vocal transformer roughened a voice like the correction of takes once did, and are rebuilt; vocal presets take the boom out of deep voices; Robot no longer hisses; mastering reaches the loudness it's asked for.
For Claude: a real song that's wanted 1:1 is no longer sent back for repeating or for notes that rub where the original does the same; notes counted from the start of their region are understood; all mistakes in a request are told at once, where nine of the same kind had taken nine rounds.
`composr-cli` has new commands to check all this again: vocals, voicefx, sibilance, levels, master, against, split. How loud S sounds are in released songs comes from one song only; the rest from 23 to 36. The real Claude was given three requests from real chats and two new ones, on copies: no S was lost, a lisp was undone in one answer, a new beat came out balanced. Measured, not judged by ear.

Version 5.14, 2026-12-28: S sounds, tuning and repairs that do what they say. The De-esser took nothing away at the frequency it was set to: asked for 12 dB less at 8 kHz, it gave 0.8 dB more. It's rewritten. Sibilance is a new repair for every sharp S of a voice at once, also in later takes; Claude used to soften them a dozen at a time and never got through. Harmonies, formants and transpositions use the new way of moving a voice too, so the old one is gone. Notes that are far off are pulled in further than the amount alone would, and between two notes of the key the chord decides. Mouth clicks go away instead of getting half as loud.
For Claude: listen says what's still off after pitch correction, one change reaches every recording of a voice, a tuned note told roughly takes hold of the note beside it, tuning changed by hand is told, a song it opened itself no longer counts as a new beat, and tidying up empty tracks isn't held up by notes nobody could see.
Found by going through the day's real chats, then by asking of each effect whether it does what its controls say. Thirteen had no test for that; now they all pass one. On a real take the sharpest S goes from 17 to 9 dB over, and the real Claude got there in one answer where it had taken four. Read this time: what's new since 5.8, the effects, voice and recording code, saving. The rest was read for 5.12 and only tested now. Measured, not yet judged by ear. Songs with a De-esser or corrected vocals sound different than before.

Version 5.13, 2026-12-28: pitch correction that leaves a voice natural. It rebuilt every voice from its periods, which made it rough and robotic even at 0%. Now the recording is played a touch faster or slower, and at 0% it's untouched. Corrections no longer jump between notes sung in one go. A voice can be added dry, without the tuning, timing and gain of the one before, and Claude is told what a new voice takes along.
Measured on a real take at a condenser microphone: at 85% the held notes come from 55 to 17 cents off, and the texture of the voice stays as sung. Not yet judged by ear. Songs with corrected vocals sound a little different than before. Harmonies, formants and shifts of more than two semitones still work the old way.

Version 5.12, 2026-12-28: a guide melody: notes with the syllables of the lyrics on them, written by you or proposed by Claude, played by an instrument while you record. The words light up syllable by syllable, a line shows your pitch against the notes, and feedback on a take compares it with the guide. It's never in the mix, the export or the stems. Words on notes also appear in the score, the event list and MIDI files.
The same version is a review of the project. Fixed, among others: Vocal Alignment never appeared for songs made of tracks, for you or for Claude; exporting a movie over its own file could lose the original; transposing a song left chords and alternatives behind; a new time signature left chords, parts, tempo changes and automation in the wrong place; comparing versions missed chords, parts and automation, and couldn't bring single regions back; copied tracks shared effects with the original; checks for clashing notes did nothing in songs made of tracks; templates kept key changes and track alternatives; samples saved from a recording used the tempo and automation of the song's beginning.
Read line by line: the app's interface, the core, and most of the engine, the assistant and the listening to references. Only skimmed or not read: the tables of sounds and starter songs, the texts Claude reads about styles, and the self-tests themselves.
Checked with 442 unit tests, eleven self-tests of the real app without a window and four random users. 36 real songs sound the same as before. The real Claude wrote a melody for four lines on request, a note for every syllable, and started the recording. Not checked: a real voice singing along with a microphone, how good the melodies are, and the four mouse tests that need a window on screen.

Version 5.11, 2026-12-27: Claude holds back. After criticism it repairs, swaps or takes out instead of adding; new sounds and effects need the musician's own words, checked by the app, and each has a switch in the chat. Claude hears what was changed by hand since its last answer and what it added that didn't last. Every new beat starts as 8 bars. It decides instead of offering ideas nobody asked for. A fade at the end no longer silences stretches that are listened to or exported alone, or what's left after the end is cut off. Checked with unit tests, the self-tests without a window, and the real Claude on copies of real songs: five requests from real chats and two written for it. In none did it add something unasked, claim a mood or offer choices. Whether the beats are better needs ears. The four mouse tests that need a window on screen haven't been run.

Version 5.10, 2026-12-27: beats that sound like the song they're modelled on. A reference song's melodic sound is measured, and Composr's sounds and the loops on the Mac are ranked by how close they come; `listen` compares tempo, width, colour, decay and density of the melodic parts, not only loudness. Style notes for Berlin rap from ten songs. A beat like a certain artist starts with eight bars. A song that was asked for is never swapped for one heard before. Claude keeps facts about voice and gear from song to song, no taste and no earlier beats. Listening to a take no longer crashes when its end rounds up by one sample. Checked with unit tests, the ranking also with real songs; window tests and a beat by the Claude in the app not run.

Version 5.9, 2026-12-27: samples from other songs fit. Line Up with Song finds their tempo, for a split voice together with its drums, and puts their bars on the song's; Claude is no longer told to refuse them. Split voices count as voices, a recording's region follows its tempo, and slow work shows how far it is and can be stopped. The new progress row and commands haven't been through the window tests yet.

Version 5.8.1, 2026-12-27: after a review, sharp spots are told once for linked regions and grouped by recording, stretches listened to alone give ruler bars, and softening again never brings a moment back up.

Version 5.8, 2026-12-27: sharp S sounds, breaths and shrill moments are found one by one and softened alone (Track panel, clip menu, `listen`, `level_at` soften); matching another voice no longer pushes a voice nasal or thin. Checked with unit tests and on a real take; window tests not run.

Version 5.7, 2026-12-27: playback speed for practicing and slow recording, mono check, going to a typed position and by bars and parts, names for takes. Checked with unit tests and most window tests, not with the full window check.
Version 5.6, 2026-12-27: recordings follow every tempo change under them; cuts through corrected notes are never heard; tempo, key and time signature changes dragged on the ruler; effects dragged between tracks; damaged songs open as their newest version; all tracks come back after a crash; silent takes thin or hidden; Balance Levels goes by where most is played; stems nine times as quick.
Version 5.5, 2026-12-27: what the first testers found: sung notes held where takes meet, pasting at the playhead, splits of their own, songs whose length counts tempo changes; one name for each thing, titles on sheets, messages under the toolbar, better contrast; a sidechain from one drum alone.
Version 5.4, 2026-12-27: sheet music to read, print and save; a movie that plays along and is exported with the song; concert pitch and temperaments.
Version 5.3, 2026-12-27: the song's parts as scenes, played live and kept as an arrangement; sampler with several recordings over keys and velocities, granular; six more kits; MIDI files with tempo, time signatures, keys and part names; MIDI out; a list of the song's recordings; cover art; songs with a picture in Finder and Quick Look.
Version 5.2, 2026-12-27: automation on the tracks; several tracks chosen at once, locked, folded into groups, and with alternatives; held keys that repeat; one drum on its own track; a reference track in the mixer; Multipressor; any effect compared at equal loudness.
Version 5.1, 2026-12-27: hum a melody and get notes, beatbox and get drums; sung notes split, joined and sized; repairing one spot; tape stretching; grooves taken from any region; quantize strength, humanize, drawn chords; time signatures inside a song.
Version 5.0, 2026-12-27: the pattern view is gone, songs are tracks everywhere. Shortcuts of your own, an event list, the tempo of recordings, a first recording as long as you like, loop rounds as takes for notes, chords read from loops and playing, takes moved to tracks of their own and back, big songs three times as quick, saved within a second.
Version 4.9, 2026-12-27: recordings split into their instruments, key changes inside a song, hidden tracks, notes on tracks, the wave itself when zoomed in, sound files come in whole at the playhead.
Version 4.8, 2026-12-27: takes from different recordings match in level and colour, mastering to a loudness with true peak, a check before release, Claude uses the velocity numbers on the screen. Matching and mastering are measured, not yet judged by ear.
Version 4.7, 2026-12-27: export at 44.1 and 96 kHz, in mono, as MP3 (with LAME installed), with title and artist inside, dry stems; templates, tracks from other songs, clean-up of unused recordings, undo history.
Version 4.6, 2026-12-27: own sounds kept for every song, several sounds on one track with key ranges and splits, a second movement with tempo sync and drift in the synth, loop points in the sampler, 26 more sounds. Measured, not yet judged by ear.
Version 4.5, 2026-12-27: ten new effects (convolution reverb, live pitch correction, clipper, expander, sub bass, vintage EQ, ring modulator, half time, tape stop, step gate), true peak limiting, compressor characters, steeper EQ cuts, ready-made settings. Measured, not yet judged by ear.
Version 4.4, 2026-12-27: automation written by moving controls (touch, latch), faders that follow it, track groups, sends before the fader, a mixer bar with running loudness, true peak and correlation, the spectrum behind the EQ.
Version 4.3, 2026-12-27: pitch bend, modulation and sustain recorded and drawn, note tools, note effects (arpeggiator, chord trigger, transpose, velocity). Not tried with a real MIDI keyboard yet.
Version 4.2, 2026-12-26: several tracks recorded at once, a tuner, count-in of up to four bars, metronome sounds. Several real microphones at once not tried yet.
Version 4.1, 2026-12-26: punch in, a short beat goes on under the voice, tempo changes on the ruler.
Version 4.0, 2026-12-26: tracks with regions instead of patterns in a playlist.
Version 3.3, 2026-12-26: sung notes can be held and moved, crossfades, levels for stretches, saved effects and chains.
Brought in line with standard DAWs on 2026-12-24: names, transport, loop range, trimming and splitting, M and S everywhere, a real keyboard in the piano roll, MIDI import.

## Done and checked
| Area | How it was checked |
|---|---|
| Songs as tracks | 36 real songs rendered before and after converting: identical. Unit tests for every operation; `selftest.sh tracks` with real mouse events |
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

## Full review for 3.2, 2026-12-26
Rounds went over the app until one found nothing to change. The first few were uneven, some areas only glanced at, as noted in earlier versions of this page. Then four more: the first of those found about ten things, the second one, the third one, the fourth none. "By hand" means clicks, drags and keys sent to the real window of a test copy by a remote control (`COMPOSR_SELFTEST=drive`), with a look at the song and pictures of the window. Nobody listened to it, and no finger touched a trackpad.

| Area | The last round | What changed in the review |
|---|---|---|
| First launch, blank song | All three ways to start, by hand | 98 MB at the list of songs instead of 705: recorded instruments load when a song needs them, and a note played meanwhile is still heard |
| Drum steps and patterns | Clicks, painting, velocity, a roll, doubling, by hand | Every time signature counts its own beats. A longer pattern no longer slides over the next block |
| Piano roll | Selecting, quantizing, moving, by hand. Writing, stretching, copying in the rounds before | Zoom and place are kept. Notes that don't fit are mentioned |
| Playlist | Copying, deleting after playing, looping, by hand. Trimming, splitting, ⌥-copying in the rounds before | A chosen block keeps Delete, ⌘C and ⌘D for itself. They went to the piano roll as soon as you played or opened another block |
| Recording notes, tapping, MIDI | Recording by hand; a MIDI file out and in. Controllers by self-test with a made-up one | Recording adds to the notes that are there instead of deleting them. The metronome was off in 6/8, 7/8 and 12/8 |
| Mixer, effects, sends | Fader, solo and reset, by hand. Effects at the ends of all controls by test | A double-click resets every slider. Meters cost far less. No clicks when effects change. Beat repeat and Pitch shift repaired |
| Automation | Adding and deleting points, by hand. The Shapes menu only read in the code | Paste lands where you clicked |
| Sound browser, samples, kits | A sound changed by key; in the first round searched and chosen by keyboard. Kits by tool | "Rhodes" or "Hammond" finds something, for you and for Claude. Arrows and Return work in the list of sounds. Drums a kit doesn't have stay |
| Vocals | Two takes, comping, splitting and the pitch editor by hand; repair and presets by tool. All with a made-up voice | A note tuned by hand lands where it's put. It was drawn in tune and sounded flat, by a third of a semitone at the usual setting. Moving one note no longer corrects the others |
| Lyrics and Sing | Writing and following along, by hand. Tapping lines in, in the first round | Space and Return tap. Undo goes line by line |
| Claude panel, ideas, MCP tools | Ideas offered and picked, with a stand-in for Claude | Places inside a recording are bars of the pattern. Claude knows that velocity 100 on screen is 79 for it. A used-up account says whose it is and can be switched. Ignored fields are named |
| Reference songs | Not in the last round. In the first: one local file, through the window | – |
| Saving, versions, undo, crash recovery | Saving, comparing, and the app killed: what was done in the last 0.8 seconds is lost, no more | – |
| Export | A song to −14 LUFS and MIDI. All formats and tracks in the first round | – |
| Settings, menus, shortcuts, help | Not in the last round. Settings and help looked at in the rounds before, shortcuts used all along | Notes you play don't end up in the chat after a list of sounds closes |
| Light and dark, small windows, VoiceOver | Light mode and the smallest window, in the real window. VoiceOver only from the code | Automation points and sung notes can be reached |
| Audio engine | By test and measurement; self-tests while playing | No clicks when a playing recording changes. A leak of 76 MB for every listen, export and preview |
| Code | Changes since 3.1 read line by line, and the listening, repair and notation code. The table of sounds and parts of the self-tests and tools weren't read | Leftovers of the first interface removed |
| README and help | Read against what changed | Mixer picture renewed |

The self-test's "a held key stops when you go to another channel" had once failed without a reason. It was the test: keys are let go when a controller is unplugged, the test unplugs one just before, and on a busy Mac word of that came late. Reproduced by unplugging it 0.1 to 0.2 seconds before the key. The test now waits for it.

## Falls short
- **Not everything is a recording.** Some solo instruments, choirs and synths are synthesised. `SOUNDS.md` lists which are recorded.
- **Sounds were balanced by measurement.** Taste needs ears.
- Device delay can shift by about 2 ms between sessions.
- No plug-ins (Audio Units). Everything comes with the app.
- Audio is held in memory: about 11 MB per mono minute, and more for takes that are repaired, tuned or harmonized.
- The download isn't notarized, so macOS asks people to confirm it the first time.

## Not checked
- A physical MIDI keyboard, and an external audio interface.
- Hearing yourself through effects while recording (needs headphones).
- Recording alignment in the latest build: the speakers were muted. It measured 0.0 ms off in an earlier build, and that code hasn't changed.
- The slide animations of the panels. The layout at rest was checked.
- VoiceOver itself, and fetching a song from the internet since 3.1.
- Signing in with another Claude account for real. The self-test does it with a stand-in.
- The real Claude with the last changes. The account on this Mac was used up that day.
- The Connect buttons for Claude and Cursor: they change those apps' settings, so no test presses them.
- What a beat is worth musically. It's measured, compared with rules of the style and rewritten when it's generic, but taste has no test.
- Dragging from the browser and from Finder by hand.
- The save and open dialogs and drag and drop by hand; the code behind them is tested, except for replacing an existing file on export.

## Continue from here
`Scripts/check.sh`. After changing sounds, run `composr-cli calibrate` (rebuild and repeat until
it settles), then `composr-cli balance`.
