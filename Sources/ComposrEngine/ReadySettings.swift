/// Settings that come with the effects: places to start from, named after what they're for.
public enum ReadySettings {
    public static func of(_ kind: String) -> [(name: String, params: [String: Double])] { all[kind] ?? [] }
    static let all: [String: [(name: String, params: [String: Double])]] = [
        "eq": [
            (
                "Clear Voice",
                ["lowCut": 90, "lowSlope": 1, "midF": 300, "midG": -2.5, "mid2F": 3500, "mid2G": 2, "highF": 11000, "highG": 2.5]
            ),
            ("Warm Voice", ["lowCut": 75, "lowF": 180, "lowG": 2, "mid2F": 2800, "mid2G": -1.5, "highF": 10000, "highG": 1]),
            (
                "Voice Under a Beat",
                ["lowCut": 120, "lowSlope": 1, "midF": 450, "midG": -3, "mid2F": 4200, "mid2G": 3, "highF": 12000, "highG": 3]
            ),
            ("Telephone", ["lowCut": 400, "lowSlope": 2, "highCut": 3200, "highSlope": 2, "midF": 1600, "midG": 4]),
            ("Tight Kick", ["lowF": 60, "lowG": 3, "midF": 350, "midG": -5, "mid2F": 4000, "mid2G": 3]),
            ("Snare with Body", ["lowCut": 80, "midF": 200, "midG": 3, "mid2F": 5000, "mid2G": 2.5, "highF": 10000, "highG": 2]),
            ("808 with Bite", ["lowF": 50, "lowG": 2, "midF": 250, "midG": -3, "mid2F": 900, "mid2G": 3]),
            ("Room for the Voice", ["mid2F": 2800, "mid2G": -3.5, "mid2Q": 0.7, "midF": 350, "midG": -1.5]),
            ("Bright and Airy", ["lowCut": 60, "highF": 9000, "highG": 4]), ("Dark", ["highCut": 4500, "highSlope": 1]),
        ],
        "comp": [
            ("Voice, Even", ["threshold": -22, "ratio": 3.5, "attack": 0.005, "release": 0.09, "makeup": 3]),
            ("Voice, Up Front", ["threshold": -26, "ratio": 5, "attack": 0.003, "release": 0.07, "makeup": 6, "model": 1]),
            ("Voice, Gentle", ["threshold": -20, "ratio": 2.5, "attack": 0.012, "release": 0.2, "makeup": 2, "model": 2]),
            ("Rap, Tight", ["threshold": -24, "ratio": 6, "attack": 0.002, "release": 0.05, "makeup": 6, "model": 1, "drive": 0.1]),
            ("Drums with Punch", ["threshold": -18, "ratio": 4, "attack": 0.025, "release": 0.08, "makeup": 3]),
            (
                "Drums, Smashed Beside",
                ["threshold": -36, "ratio": 12, "attack": 0.001, "release": 0.06, "makeup": 12, "model": 1, "mix": 0.35]
            ),
            ("Bass, Steady", ["threshold": -22, "ratio": 4, "attack": 0.015, "release": 0.15, "makeup": 3, "model": 2]),
            (
                "Glue on the Whole Mix",
                ["threshold": -14, "ratio": 2, "attack": 0.03, "release": 0.15, "model": 3, "makeup": 1, "scHP": 90]
            ),
        ],
        "limiter": [
            ("Safe", ["gain": 0, "ceiling": -1, "tp": 1]), ("Streaming", ["gain": 4, "ceiling": -1, "tp": 1, "release": 0.12]),
            ("Loud", ["gain": 8, "ceiling": -1, "tp": 1, "release": 0.06]),
        ],
        "clip": [
            ("Drums, Clean", ["drive": 4, "ceiling": -1, "soft": 0.1]), ("808, Loud", ["drive": 8, "ceiling": -1.5, "soft": 0.5]),
            ("Before the Limiter", ["drive": 2, "ceiling": -0.5, "soft": 0.2]),
        ],
        "gate": [
            ("Between Words", ["threshold": -48, "attack": 0.002, "hold": 0.12, "release": 0.18, "floor": -18]),
            ("Tight Drums", ["threshold": -32, "attack": 0.0005, "hold": 0.04, "release": 0.06, "floor": -60]),
        ],
        "deess": [
            ("Light", ["freq": 6800, "threshold": -28, "amount": 0.4]), ("Strong", ["freq": 6200, "threshold": -36, "amount": 0.8]),
            ("Deep Voice", ["freq": 5000, "threshold": -32, "amount": 0.6]),
        ],
        "delay": [
            ("Behind the Voice", ["time": 7, "feedback": 0.25, "mix": 0.18, "duck": 0.6, "lowCut": 300, "highCut": 4000]),
            ("Quarter Throw", ["time": 8, "feedback": 0.45, "mix": 0.35, "lowCut": 400, "highCut": 3500]),
            ("Slap", ["time": 0, "feedback": 0.05, "pingpong": 0, "mix": 0.3, "tape": 0.3]),
            ("Tape Echo", ["time": 5, "feedback": 0.55, "pingpong": 0, "wobble": 0.5, "tape": 0.6, "highCut": 3500, "mix": 0.3]),
            ("Wide", ["time": 5, "right": 8, "pingpong": 0, "feedback": 0.35, "mix": 0.28]),
            ("Dub", ["time": 7, "feedback": 0.78, "tape": 0.7, "wobble": 0.3, "lowCut": 350, "highCut": 2200, "mix": 0.35]),
        ],
        "reverb": [
            ("Short and Close", ["type": 0, "decay": 0.5, "pre": 0.005, "mix": 0.16]),
            ("Vocal Plate", ["type": 1, "decay": 1.6, "pre": 0.03, "lowCut": 250, "mix": 0.2]),
            ("Big Ballad", ["type": 2, "decay": 3.4, "pre": 0.045, "lowCut": 250, "damp": 0.5, "mix": 0.28]),
            ("Endless Pad", ["type": 3, "decay": 9, "damp": 0.55, "mix": 0.45]), ("Shimmer", ["type": 4, "decay": 6, "mix": 0.35]),
            ("Dark Trap Room", ["type": 0, "decay": 1.1, "damp": 0.85, "lowCut": 200, "mix": 0.2]),
        ],
        "convolution": [
            ("Voice in a Studio", ["space": 1, "mix": 0.18, "lowCut": 200]),
            ("Voice on a Plate", ["space": 9, "mix": 0.2, "pre": 0.03, "lowCut": 250]),
            ("Drums in a Room", ["space": 2, "mix": 0.22, "size": 70]),
            ("Far Away in a Church", ["space": 6, "mix": 0.5, "pre": 0.05, "lowCut": 180]),
            ("Old Spring", ["space": 11, "mix": 0.3, "lowCut": 200, "highCut": 5000]), ("Strings on Stage", ["space": 5, "mix": 0.32]),
        ],
        "tune": [
            ("Natural", ["speed": 0.12, "amount": 0.8]), ("Modern Pop", ["speed": 0.03]), ("Hard-Tuned", ["speed": 0]),
            ("Hard-Tuned to the Chords", ["speed": 0, "to": 1]),
        ],
        "drive": [
            ("Warmth", ["type": 0, "drive": 0.18, "mix": 0.7]), ("Tape", ["type": 1, "drive": 0.35]),
            ("808 Grit", ["type": 0, "drive": 0.55, "tone": -0.2, "mix": 0.6]),
            ("Broken Speaker", ["type": 3, "drive": 0.7, "tone": -0.3, "level": -6]),
        ],
        "lofi": [
            ("Old Cassette", ["wow": 0.4, "flutter": 0.3, "age": 0.5, "hiss": 0.25, "crackle": 0]),
            ("Dusty Vinyl", ["wow": 0.2, "flutter": 0.05, "age": 0.35, "hiss": 0.08, "crackle": 0.4]),
            ("Just the Wobble", ["wow": 0.45, "flutter": 0.15, "age": 0, "hiss": 0, "crackle": 0]),
        ],
        "chorus": [
            ("Soft Width", ["rate": 0.4, "depth": 0.25, "mix": 0.35]), ("Eighties", ["rate": 0.7, "depth": 0.6, "mix": 0.5]),
            ("Seasick", ["rate": 2.5, "depth": 0.9, "mix": 0.6]),
        ],
        "filter": [
            ("Under Water", ["type": 0, "cutoff": 420, "reso": 0.15]), ("Thin Radio", ["type": 2, "cutoff": 1500, "reso": 0.35]),
            ("Wobble in Eighths", ["type": 0, "cutoff": 600, "depth": 0.5, "rate": 5, "reso": 0.35]),
            ("Opens When Loud", ["type": 0, "cutoff": 500, "follow": 0.6, "reso": 0.3]),
        ],
        "pump": [
            ("House, Every Beat", ["rate": 8, "depth": 0.75, "shape": 0.55]), ("Barely There", ["rate": 8, "depth": 0.3, "shape": 0.5]),
            ("Deep and Slow", ["rate": 11, "depth": 0.85, "shape": 0.8]),
        ],
        "width": [
            ("Wider", ["width": 1.4, "monoBelow": 150]), ("Bass in the Middle", ["width": 1, "monoBelow": 120]), ("Mono", ["width": 0]),
        ],
        "sub": [
            ("Under a Kick", ["freq": 90, "amount": 0.35]), ("Under a Bass", ["freq": 140, "amount": 0.45, "warmth": 0.4]),
        ],
        "vintage": [
            ("Weight and Air", ["lowF": 2, "lowBoost": 4, "lowCut": 3, "highF": 5, "highBoost": 4]),
            ("Silky Voice", ["highF": 5, "highBoost": 5, "width": 0.8, "highCut": 1]),
            ("Fat Bass", ["lowF": 2, "lowBoost": 6, "lowCut": 4, "tube": 0.5]),
        ],
        "steps": [
            ("Trance", Dictionary(uniqueKeysWithValues: (1...16).map { ("s\($0)", [1, 0.2, 1, 1][($0 - 1) % 4]) })),
            ("Off the Beat", Dictionary(uniqueKeysWithValues: (1...16).map { ("s\($0)", $0 % 4 == 3 ? 1.0 : 0) })),
            ("Stutter at the End", Dictionary(uniqueKeysWithValues: (1...16).map { ("s\($0)", $0 < 9 || $0 % 2 == 1 ? 1.0 : 0) })),
        ],
        "multiband": [
            ("Gentle Master", ["amount": 0.25]), ("Loud Master", ["amount": 0.6, "speed": 0.6]),
            ("Tame the Bass", ["amount": 0.4, "low": -2]),
        ],
        "multipressor": [
            ("Glue the Mix", ["t1": -24, "t2": -24, "t3": -26, "t4": -30, "r1": 1.6, "r2": 1.5, "r3": 1.5, "r4": 1.6, "attack": 0.03]),
            ("Tight Low End", ["t1": -28, "r1": 4, "g1": 2, "r2": 1, "r3": 1, "r4": 1, "attack": 0.02]),
            ("Softer Highs", ["r1": 1, "r2": 1, "t3": -28, "r3": 2, "t4": -34, "r4": 4, "attack": 0.004, "release": 0.08]),
        ],
        "amp": [
            ("Clean Guitar", ["model": 0, "gain": 0.3, "treble": 2]), ("Rock Rhythm", ["model": 1, "gain": 0.55, "mid": 2]),
            ("Lead", ["model": 2, "gain": 0.7, "mid": 4]), ("Bass Amp", ["model": 3, "gain": 0.4, "bass": 3]),
        ],
        "doubler": [
            ("Thicker", ["voices": 0, "detune": 8, "mix": 0.35]), ("Wide Hook", ["voices": 1, "detune": 14, "width": 1, "mix": 0.5]),
        ],
    ]
}
