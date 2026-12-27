import ComposrCore

/// Sounds that use the second movement, tempo sync and drift.
extension Presets {
    static let more: [Preset] = [
        // Basses
        S(
            "808 Long", "Bass", ["808", "trap", "emorap", "cloud"], 33, bassM,
            [
                "aWave": sine, "aPos": 0.12, "ampA": 0.001, "ampD": 9, "ampS": 0, "ampR": 0.12, "pEnv": 12, "pDecay": 0.04, "cutoff": 3200,
                "mono": 1,
                "glide": 0.08, "drive": 0.3, "velocity": 0.3, "keytrack": 0, "level": 4,
            ], [], .cut),
        S(
            "808 Punch", "Bass", ["808", "trap", "hiphop", "short"], 33, bassM,
            [
                "aWave": sine, "aPos": 0.25, "ampA": 0.0008, "ampD": 1.3, "ampS": 0, "ampR": 0.06, "pEnv": 26, "pDecay": 0.028,
                "cutoff": 7000,
                "mono": 1, "glide": 0.04, "drive": 0.5, "velocity": 0.35, "keytrack": 0, "level": 4,
            ], [], .cut),
        S(
            "Drill Slide", "Bass", ["808", "drill", "uk", "slide"], 31, bassM,
            [
                "aWave": sine, "aPos": 0.3, "bWave": tri, "bLevel": 0.18, "bOct": 1, "ampA": 0.001, "ampD": 6, "ampS": 0.15, "ampR": 0.07,
                "pEnv": 10,
                "pDecay": 0.03, "cutoff": 2600, "mono": 1, "glide": 0.14, "drive": 0.55, "velocity": 0.25, "keytrack": 0, "level": 3,
            ], [], .cut),
        S(
            "Tape Bass", "Bass", ["analog", "rnb", "lofi", "neosoul"], 36, bassM,
            [
                "aWave": tri, "bWave": saw, "bLevel": 0.25, "sub": 0.55, "cutoff": 520, "fEnv": 0.2, "fltD": 0.3, "fltS": 0.2, "ampS": 0.8,
                "ampR": 0.1,
                "mono": 1, "drive": 0.3, "drift": 0.6, "level": 2,
            ]),
        S(
            "Rolling Bass", "Bass", ["techno", "house", "dark", "hypnotic"], 33, bassM,
            [
                "aWave": saw, "sub": 0.6, "cutoff": 240, "reso": 0.35, "ampS": 1, "ampR": 0.05, "mono": 1, "drive": 0.35, "lfo2Sync": 3,
                "lfo2Shape": 2,
                "lfo2Cut": 0.35, "level": 1,
            ]),
        S(
            "Foghorn", "Bass", ["dnb", "halftime", "dark", "aggressive"], 31, bassM + [width],
            [
                "aWave": growl, "aPos": 0.25, "bWave": saw, "bLevel": 0.5, "bFine": 18, "sub": 0.7, "cutoff": 420, "reso": 0.3,
                "drive": 0.75, "ampA": 0.02,
                "ampS": 1, "ampR": 0.12, "mono": 1, "glide": 0.06, "lfo2Rate": 0.35, "lfo2Pos": 0.6, "lfo2Cut": 0.15,
            ], [fx("width", ["width": 1, "monoBelow": 140])]),
        // Leads
        lead(
            "Melodic Drill Lead", ["drill", "trap", "dark"],
            ["aWave": pulse, "aPos": 0.35, "bWave": sine, "bLevel": 0.5, "cutoff": 2600, "glide": 0.09, "drift": 0.4, "drive": 0.15]),
        lead(
            "Cloud Lead", ["cloud", "emorap", "soft"],
            [
                "aWave": sine, "aPos": 0.18, "bWave": tri, "bLevel": 0.4, "bOct": 1, "cutoff": 3800, "ampA": 0.03, "ampR": 0.5,
                "glide": 0.07, "drift": 0.8, "lfo2Rate": 0.22, "lfo2Pan": 0.35,
            ],
            [fx("delay", ["time": 7, "mix": 0.24]), fx("reverb", ["type": 2, "decay": 3.2, "mix": 0.3])]),
        lead(
            "Tape Lead", ["lofi", "rnb", "analog"],
            ["aWave": saw, "aPos": 0.4, "cutoff": 1500, "fEnv": 0.2, "drift": 1, "lfo2Rate": 0.6, "lfo2Pitch": 0.12, "drive": 0.25],
            [fx("lofi", ["wow": 0.3, "age": 0.35, "hiss": 0.04, "crackle": 0])]),
        lead(
            "Trance Gate Lead", ["trance", "edm", "dance"],
            ["aWave": saw, "unison": 5, "detune": 0.3, "cutoff": 7000, "mono": 0, "lfo2Sync": 3, "lfo2Shape": 3, "lfo2Amp": 0.85]),
        // An effect that goes up and down, so it's kept with the textures and not with what plays melodies.
        S(
            "Siren", "Textures", ["dancehall", "reggae", "drill", "fx"], 69, leadM,
            [
                "aWave": pulse, "aPos": 0.2, "cutoff": 5000, "lfo2Sync": 9, "lfo2Shape": 1, "lfo2Pitch": 5, "mono": 1, "glide": 0.02,
                "ampS": 0.9,
                "ampR": 0.12,
            ], [fx("delay", ["mix": 0.18]), fx("reverb", ["mix": 0.14])]),
        // Plucks
        S(
            "Dark Pluck", "Plucks", ["trap", "drill", "dark", "minor"], 60, pluckM,
            [
                "aWave": tri, "aPos": 0.3, "bWave": sine, "bLevel": 0.4, "bOct": 1, "cutoff": 900, "fEnv": 0.42, "fltD": 0.18, "fltS": 0,
                "ampD": 0.7,
                "ampS": 0, "ampR": 0.35, "drift": 0.4,
            ], [fx("delay", ["time": 7, "mix": 0.2, "highCut": 3500]), fx("reverb", ["type": 2, "decay": 2.6, "mix": 0.2])], .ring),
        S(
            "Crystal Pluck", "Plucks", ["pop", "rnb", "bright", "emorap"], 72, pluckM,
            [
                "aWave": glass, "aPos": 0.35, "cutoff": 5200, "fEnv": 0.25, "fltD": 0.2, "fltS": 0, "ampD": 0.9, "ampS": 0, "ampR": 0.5,
                "unison": 2,
                "detune": 0.12,
            ], [fx("delay", ["time": 5, "mix": 0.18]), fx("reverb", ["mix": 0.18])], .ring),
        S(
            "Afro Pluck", "Plucks", ["afrobeats", "amapiano", "dancehall"], 65, pluckM,
            [
                "aWave": sine, "aPos": 0.45, "bWave": tri, "bLevel": 0.35, "bSemi": 7, "cutoff": 2400, "fEnv": 0.3, "fltD": 0.1, "fltS": 0,
                "ampD": 0.35,
                "ampS": 0, "ampR": 0.14, "pEnv": 5, "pDecay": 0.02,
            ], [fx("delay", ["time": 5, "mix": 0.14])], .ring),
        S(
            "Pulse Arp", "Plucks", ["synthwave", "techno", "melodic", "arp"], 60, pluckM,
            [
                "aWave": pulse, "aPos": 0.15, "bWave": saw, "bLevel": 0.4, "bFine": -9, "cutoff": 1100, "fEnv": 0.35, "fltD": 0.22,
                "fltS": 0.05,
                "ampD": 0.4, "ampS": 0.2, "ampR": 0.12, "drift": 0.5, "lfo2Rate": 0.12, "lfo2Cut": 0.25,
            ], [fx("delay", ["time": 7, "mix": 0.24])], .short),
        // Pads
        pad(
            "Night Pad", ["trap", "dark", "cloud", "rnb"],
            [
                "aWave": saw, "aPos": 0.3, "bWave": strings, "bLevel": 0.4, "unison": 3, "detune": 0.22, "cutoff": 850, "ampA": 0.5,
                "drift": 0.8, "lfo2Rate": 0.09, "lfo2Cut": 0.3,
            ]),
        pad(
            "Breathing Pad", ["ambient", "cinematic", "soft"],
            [
                "aWave": voice, "aPos": 0.4, "bWave": sine, "bLevel": 0.5, "unison": 3, "detune": 0.18, "cutoff": 1700, "ampA": 0.9,
                "lfo2Sync": 14, "lfo2Amp": 0.45, "lfo2Cut": 0.25, "drift": 0.4,
            ]),
        pad(
            "Pulsing Pad", ["techno", "melodic", "trance"],
            [
                "aWave": saw, "unison": 5, "detune": 0.3, "cutoff": 1300, "ampA": 0.08, "lfo2Sync": 6, "lfo2Shape": 2, "lfo2Amp": 0.75,
                "lfo2Cut": 0.3,
            ]),
        pad(
            "Wide Drift Pad", ["ambient", "lofi", "film"],
            [
                "aWave": tri, "aPos": 0.2, "bWave": glass, "bLevel": 0.3, "unison": 4, "detune": 0.35, "spread": 1, "cutoff": 2200,
                "ampA": 1.1, "drift": 1, "lfo2Rate": 0.07, "lfo2Pan": 0.6,
            ]),
        pad(
            "Villain Strings", ["trap", "drill", "orchestral", "dark"],
            [
                "aWave": strings, "aPos": 0.25, "bWave": strings, "bLevel": 0.7, "bOct": -1, "unison": 4, "detune": 0.24, "cutoff": 1900,
                "ampA": 0.18, "ampR": 0.5, "drift": 0.7,
            ]),
        pad(
            "Shape Shifter", ["film", "scifi", "evolving"],
            [
                "aWave": digital, "aPos": 0.2, "bWave": growl, "bLevel": 0.35, "unison": 2, "detune": 0.2, "cutoff": 2600, "ampA": 0.7,
                "lfoRate": 0.11, "lfoPos": 0.8, "lfo2Rate": 0.07, "lfo2Cut": 0.35,
            ]),
        // Keys and bells
        F(
            "Soft Tines", "Keys", ["rnb", "neosoul", "lofi", "ep"], 60, 0,
            [
                [1, 0.8, 0.002, 2.6, 0, 0.4, 0.4], [1, 0.32, 0.001, 1.1, 0, 0.3, 0.7], [1, 0.5, 0.002, 2, 0, 0.4, 0.3],
                [14, 0.12, 0.001, 0.25, 0, 0.1, 0.8],
            ],
            ["bright": 0.35], [fx("chorus", ["mix": 0.25, "depth": 0.25])], .ring),
        S(
            "Emo Keys", "Keys", ["emorap", "cloud", "sad", "soft"], 60, pluckM,
            [
                "aWave": tri, "aPos": 0.15, "bWave": sine, "bLevel": 0.5, "bOct": 1, "cutoff": 1800, "fEnv": 0.2, "fltD": 0.5, "fltS": 0.1,
                "ampD": 2.2,
                "ampS": 0.05, "ampR": 0.6, "drift": 1, "lfo2Rate": 0.4, "lfo2Pan": 0.3,
            ], [fx("lofi", ["wow": 0.25, "age": 0.3, "hiss": 0.03, "crackle": 0]), fx("reverb", ["type": 2, "decay": 2.8, "mix": 0.24])],
            .ring),
        S(
            "Horror Bell", "Mallets", ["horror", "phonk", "trap", "dark"], 60, pluckM,
            [
                "aWave": sine, "fm": 0.42, "bSemi": 6, "bOct": 1, "cutoff": 6000, "ampD": 3.2, "ampS": 0, "ampR": 1.4, "drift": 0.9,
                "pEnv": -0.4,
                "pDecay": 1.2,
            ], [fx("reverb", ["type": 3, "decay": 4.5, "mix": 0.28])], .ring),
        // Textures
        S(
            "Slow Weather", "Textures", ["ambient", "noise", "wind", "intro"], 48, padM,
            [
                "aLevel": 0.15, "aWave": sine, "noise": 0.5, "noiseColor": 0.35, "fType": 2, "cutoff": 700, "reso": 0.35, "ampA": 2,
                "ampS": 1, "ampR": 3,
                "lfo2Rate": 0.06, "lfo2Cut": 0.8, "lfo2Pan": 0.5,
            ], [fx("reverb", ["type": 3, "decay": 7, "mix": 0.4])]),
        S(
            "Engine Room", "Textures", ["industrial", "techno", "dark", "drone"], 33, padM,
            [
                "aWave": growl, "aPos": 0.3, "bWave": saw, "bLevel": 0.4, "bFine": 30, "noise": 0.12, "cutoff": 500, "reso": 0.4,
                "drive": 0.6, "ampA": 1.2,
                "ampS": 1, "ampR": 2, "lfo2Sync": 6, "lfo2Shape": 4, "lfo2Cut": 0.35, "lfoRate": 0.08, "lfoPos": 0.7,
            ], [fx("reverb", ["type": 2, "decay": 4, "mix": 0.25])]),
    ]
}
