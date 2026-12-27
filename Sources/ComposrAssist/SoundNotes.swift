import ComposrEngine
import Foundation

/// What each sound is really like, for someone who can't hear it. Written from how it's made and from measurements (`composr-cli character`).
public enum SoundNotes {
    static let text: [String: String] = Dictionary(
        uniqueKeysWithValues: """
            808 Long|very long, round 808 that rings under a whole bar; emo rap, cloud, slow trap
            808 Punch|short 808 with a hard front; busy trap patterns, kicks that need a tail
            Drill Slide|dark 808 made to glide; UK and NY drill. Overlap notes to slide
            Tape Bass|warm analog bass that drifts a little; R&B, neo-soul, lo-fi
            Rolling Bass|low techno bass whose filter opens and shuts in sixteenths by itself; hold long notes
            Foghorn|loud distorted low growl; halftime and drum and bass drops, one note at a time
            Melodic Drill Lead|hollow, slightly unstable lead; drill and dark trap melodies
            Cloud Lead|soft round lead in echo and reverb that wanders left and right; cloud and emo rap
            Tape Lead|muffled wobbling saw lead; lo-fi, R&B
            Trance Gate Lead|wide saws chopped in sixteenths by themselves; hold chords
            Siren|dancehall air siren that goes up and down in time; an effect, not a melody
            Dark Pluck|short dull pluck with dark echo; trap and drill arpeggios in minor
            Crystal Pluck|bright clean pluck with a glassy ring; pop, R&B, emo rap
            Afro Pluck|very short knocking pluck; afrobeats, amapiano, dancehall offbeats
            Pulse Arp|analog arpeggio sound whose filter slowly moves; synthwave, melodic techno
            Night Pad|dark, slowly moving pad; trap, cloud, R&B beds
            Breathing Pad|voice-like pad that swells once a bar by itself
            Pulsing Pad|saw pad that pumps in eighths by itself; melodic techno, trance
            Wide Drift Pad|very wide soft pad that never stands still; ambient, film
            Villain Strings|low synthetic strings, menacing; trap and drill
            Shape Shifter|evolving digital pad; film, intros
            Soft Tines|gentle FM electric piano; R&B, neo-soul
            Emo Keys|sad detuned keys on worn tape in reverb; emo rap, cloud
            Horror Bell|out-of-tune metallic bell in a cathedral; phonk, horrorcore, one hit at a time
            Slow Weather|wind and noise that moves by itself; intros and breaks, far back
            Engine Room|industrial drone that stutters in eighths; dark techno intros
            Grand Piano|real grand, rich and serious; ballads, sad rap loops when darkened
            Bright Grand|real grand, compressed and bright; pop and house chords
            Concert Hall Grand|real grand in a hall; cinematic, too wet for tight beats
            Upright Piano|real upright, woody and homely; indie, sampled-sounding hip-hop
            Felt Piano|real, soft and muffled, intimate; lo-fi, sad and slow. No attack to cut through drums
            Lo-fi Piano|real upright through worn tape, wobbly; lo-fi and boom bap
            Suitcase EP|real Rhodes with slow stereo tremolo, warm and round; R&B, neo-soul, jazz rap
            Electric Piano|real Rhodes, dry and plain
            Dirty EP|real Rhodes with grit and phaser; funk
            Toy Piano|plinky and childish; a joke unless pitched down
            Reed EP|barky vintage reed piano; soul, rock
            80s Digital EP|glassy DX ballad piano; 80s, dated anywhere else
            Clavinet|funky, biting and short; riffs, not chords
            Harpsichord|baroque and jangly; eerie trap in a low register
            Synth Brass Keys|80s brass pad with bite; synthwave
            House Organ|short hollow organ; 90s house stabs and bass
            House Piano Stack|bright plastic rave piano; house only
            Jazz Organ|mellow drawbar organ, rotating
            Rock Organ|overdriven organ, loud
            Gospel Organ|full bright church organ, fast rotor
            Soft Organ|quiet round organ, a bed under chords
            Reggae Bubble Organ|short offbeat organ; reggae, dancehall
            Pipe Organ|huge church organ; dark intros, villain trap
            Glockenspiel|real, icy high bells. Sounds like Christmas in almost any beat
            Marimba|real wooden mallets, warm and short; afrobeats, dancehall, pop
            Xylophone|real, dry and cartoonish
            Vibraphone|soft metal with tremolo; jazz rap
            Celesta|sugary music-box bells. Christmas, fairy tale
            Music Box|tinkling lullaby. Christmas or horror; only low and dark
            Kalimba|small, woody and sweet thumb piano; afro, lo-fi. Light, never menacing
            Tubular Bells|church chimes; one hit at a time
            Steel Drum|Caribbean pan; dancehall, tropical, playful trap
            Handpan|mellow metal, meditative
            Glass Harp|thin singing glass; eerie held notes
            Church Bell|slow tolling bell; phonk and dark intros, one hit per bar or less
            FM Bell|bright digital bell with a long ring; plugg and 80s. High it turns festive, below C5 it turns dark
            Frozen Bells|cold detuned bell in reverb, long ring. Above C5 it reads as Christmas; between C4 and B4, few notes, it's dark trap
            Steel Guitar|real steel-string acoustic, crisp; acoustic pop, sad rap picking
            Nylon Guitar|real classical guitar, soft and round; Latin trap, sad picking, bossa
            Clean Electric|real electric, clean with chorus, glassy; THE emo-rap and indie arpeggio sound. Add reverb, take lows out below 150 Hz
            Crunch Guitar|real electric through a driven amp; pop-punk and rock chords. Root and fifth only
            Lead Guitar|real electric, singing high gain; single notes and solos
            Lo-fi Guitar|real nylon guitar through worn tape; muffled, plucky. Not an electric emo guitar
            Harp|real concert harp; magical, cinematic
            Ukulele|real, small and cheerful; adverts
            12-String Guitar|imitation, shimmering
            Funk Guitar|imitation, short and thin; sixteenth-note scratches
            Metal Rhythm|imitation, very distorted palm mutes
            Muted Guitar|imitation, a short dull pluck with echo; afrobeats and pop plucks. Weak alone
            Finger Bass|real electric bass, round; pop, soul, indie, pop-punk
            Pick Bass|real electric bass with pick, driving; rock, pop-punk
            Muted Bass|real electric bass, damped and short; soul, funk, dancehall
            Upright Bass|real double bass; jazz, boom bap
            Slap Bass|imitation, clanky; disco
            808 Sub|clean modern 808: punchy start, about 2 s of fading sub with some harmonics, glides when notes overlap; trap, R&B, plugg
            808 Distorted|gritty 808 heard on phones; drill, rage, phonk, hard trap. Too aggressive for sad or soft songs unless quiet
            Pure Sub|plain sine, felt more than heard; under another bass
            Analog Bass|fat saw and square, warm; synth-pop, funk, dancehall pop
            Acid Bass|squelchy 303; techno, house
            Reese Bass|wide growling detuned saws; drum & bass, garage
            Wobble Bass|dubstep wobble; nothing else
            Growl Bass|talking dubstep growl
            Pluck Bass|short round pluck; house, garage, pop
            Techno Rumble|low roar between kicks
            FM Bass|clean 80s digital bass, knocky
            Lately Bass|90s house bass, short
            Donk Bass|very short metallic donk, no sustain
            Log Drum|short knocking pitched drum; amapiano, afrobeats
            String Ensemble|real string section; pop, drill, cinematic
            Soft Strings|real strings, slow and dark; beds
            Violins|real violins, high and smooth
            Cellos|real cellos, dark; drill and sad intros
            Spiccato Strings|real short bows; drill and epic trap ostinatos
            Pizzicato Strings|real plucked strings; sneaky, playful
            Solo Violin|real, exposed; slow lines
            Tape Strings|Mellotron-like strings; dusty, sad, great under emo guitars
            Tremolo Strings|imitation, nervous
            French Horns|real, noble; epic
            Solo Trumpet|real; jazz rap, Latin
            Brass Section|real mixed brass; funk, triumphant rap
            Muted Trumpet|imitation, nasal; noir
            Synth Brass|80s brass; synthwave
            Brass Stab|hard synthetic hit; trap accents, dancehall horns
            Flute|real flute with breath; dark trap and drill melodies, low register
            Pan Flute|imitation, airy; trap and Latin hooks
            Shakuhachi|imitation, breathy; dark trap
            Whistle|clean human-like whistle; pop hooks
            Alto Sax|real; soul, smooth
            Tenor Sax|real, husky; R&B, noir
            Choir Ahh|synthetic choir; cinematic, drill
            Choir Ooh|synthetic oohs, over a second to swell; never for rhythms
            Vocal Chop|synthetic vowel stabs; pop, garage, dancehall fills
            Angel Pad|slow heavenly voices
            Dark Monks|low male chant; dark trap intros
            Warm Analog Pad|soft slow pad, stays out of the way
            Super Pad|bright wide saws; EDM, trance
            Glass Pad|thin and icy, slow
            Dark Pad|very dark and low; bed under trap
            Shimmer Pad|glowing octave reverb; ambient
            Juno Chorus Pad|80s chorus pad; synthwave, dreamy pop, cloud rap
            Tape Pad|wobbly and muffled; lo-fi, sad
            Frozen Air|breathy wash, barely a pitch
            Sidechain Pad|pumps by itself; house
            Future Chords|bright pumping saw chords; future bass
            Saw Lead|buzzy EDM lead; rage when short
            Super Saw|huge wide lead; EDM, rage, hyperpop
            Square Lead|hollow, game-like
            Sine Lead|pure soft whistle; plugg, R&B answers. Blends in, no edge
            G-Funk Whistle|high portamento whine; West Coast only
            Analog Mono|classic fat mono lead; funk, hip-hop
            Hard Sync Lead|tearing and aggressive
            Detuned Lead|sour detuned square; phonk, dark trap. Unpleasant in sad or bright songs
            Future Lead|bright wide pop lead
            Rave Hoover|screaming rave; hardcore
            Analog Pluck|short warm pluck; pop, trap arps
            Trance Pluck|bright short pluck; EDM
            Tropical Pluck|soft round marimba-like pluck; tropical house, dancehall pop
            Digital Pluck|sharp, glassy, thin
            Glass Pluck|icy short pluck; cloud rap, pop
            Muted Synth|dull short pluck; background rhythm
            Bell Pluck|soft bell pluck; plugg, melodic trap
            Techno Stab|minor chord stab in reverb. One key plays the whole chord
            Sitar|imitation, buzzing
            Koto|imitation, Japanese pluck; dark trap
            Oud|imitation, dark lute; drill, trap
            Kora|imitation, West African harp; afrobeats
            Duduk|imitation, mournful reed
            Noise Sweep|rises over 1.5 s; before a chorus, once
            Down Lifter|falls for 3 s; on a first beat, once
            Vinyl Noise|obvious crackle loop. A cliché; leave it out unless asked
            Drone|low moving hum; dark intros
            Rain|rain noise; only if asked
            808 Kit|classic 808: soft snare, ticking hats, medium-long boomy kick. Shorten its kick under an 808 bass
            Trap Kit|short knocking kick, cracking snare, tight hats; trap, drill, emo rap, pop-rap
            Phonk Kit|clipped kick and snare with cowbell
            Boom Bap Kit|driven, dusty acoustic hits
            Lo-fi Kit|soft and dull with tape noise
            Studio Kit|real acoustic drums, clean; pop, indie, singer-songwriter
            Rock Kit|real acoustic drums, compressed and roomy; rock, pop-punk choruses
            Jazz Kit|real, light
            Funk Kit|real, tight and dry; funk, soul, disco
            909 Kit|punchy house and techno machine
            Deep House Kit|soft kick, finger snaps
            Afro Kit|round kick, rim for a snare, congas, crisp shaker; afrobeats, amapiano, dancehall
            Latin Percussion|timbales, bongos, guiro; layer over another kit
            DnB Kit|snappy high-tuned break sounds
            Drill Kit|short hard kick, sharp snare, woodblocks for the counter rhythm; drill, dark trap
            R&B Kit|soft round kick, finger snaps, quiet dark hats; R&B, neo soul
            Hyperpop Kit|distorted kick, snare and clap with blips; hyperpop, loud pop
            Jersey Club Kit|punchy kick for fast doubles, wide claps
            Reggaeton Kit|timbale snare for the dembow, guiro
            Trip-Hop Kit|slow heavy driven drums with vinyl; trip-hop, dark downtempo
            """.split(separator: "\n").compactMap { l in
                let p = l.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return p.count == 2 ? (p[0], p[1]) : nil
            })
    public static func about(_ p: Preset) -> String {
        if let t = text[p.name] { return t }
        let kind =
            p.isDrums
            ? "synthesised drums"
            : p.tags.contains("recorded")
                ? "real recording" : p.engineName == "Wavetable" || p.engineName == "FM" ? "synthesised" : "imitation"
        return kind + (p.tags.isEmpty ? "" : "; " + p.tags.filter { $0 != "recorded" && $0 != "drums" }.joined(separator: ", "))
    }
    /// What musicians call these sounds, mostly after the instruments that made them famous.
    static let nicknames = [
        "wurli": "reed ep", "wurlitzer": "reed ep", "e piano": "electric piano", "e-piano": "electric piano", "epiano": "electric piano",
        "hammond": "organ", "b3": "organ", "moog": "analog", "prophet": "analog", "vibes": "vibraphone", "supersaw": "super saw",
        "supersaws": "super saw", "tr-808": "808", "tr808": "808", "tr-909": "909", "tr909": "909", "double bass": "upright bass",
        "contrabass": "upright bass",
    ]
    static func meant(_ q: String) -> String {
        var s = " " + q.lowercased().split(separator: " ").joined(separator: " ") + " "
        for (a, b) in nicknames { s = s.replacingOccurrences(of: " \(a) ", with: " \(b) ") }
        return s.trimmingCharacters(in: .whitespaces)
    }
    /// For a list that narrows while you type: what's called that, and only when nothing is, what's described that way. "Rhodes" is in no name, and found nothing.
    public static func named(_ q: String) -> [Preset] {
        for x in [q, meant(q)] {
            let l = Library.search(x)
            if !l.isEmpty { return l }
        }
        return q.count < 3 ? [] : search(q)
    }
    /// Sounds matching any of the words, best first, so a search for several things finds something.
    public static func search(_ q: String) -> [Preset] {
        let words = meant(q).split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map { w -> String in
            let s = String(w)
            return s.count > 4 && s.hasSuffix("s") ? String(s.dropLast()) : s
        }
        guard !words.isEmpty else { return Library.presets }
        return Library.presets.enumerated().map { i, p -> (Preset, Int, Int) in
            let n = p.name.lowercased()
            let c = p.category.lowercased()
            let t = p.tags.joined(separator: " ")
            let a = about(p).lowercased()
            return (
                p, i,
                words.reduce(0) { $0 + (n.contains($1) ? 5 : 0) + (c.contains($1) || t.contains($1) ? 3 : 0) + (a.contains($1) ? 2 : 0) }
            )
        }.filter { $0.2 > 0 }.sorted { ($1.2, $0.1) < ($0.2, $1.1) }.map(\.0)
    }
}
