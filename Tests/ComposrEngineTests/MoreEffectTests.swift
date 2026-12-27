import Foundation
import Testing

@testable import ComposrCore
@testable import ComposrEngine

@Suite struct MoreEffectTests {
    static func tone(_ hz: Double, _ n: Int, _ g: Double = 0.3) -> [Float] {
        (0..<n).map { Float(sin(2 * .pi * hz * Double($0) / 48000) * g) }
    }
    static func voice(_ hz: Double, _ n: Int) -> [Float] {
        (0..<n).map { i in
            let p = 2 * .pi * hz * Double(i) / 48000
            return Float((1...12).reduce(0.0) { $0 + sin(p * Double($1)) / Double($1) } * 0.15)
        }
    }
    static func rms(_ x: ArraySlice<Float>) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(max(1, x.count))).squareRoot() }
    /// How much of one frequency there is.
    static func level(_ x: ArraySlice<Float>, _ hz: Double) -> Double {
        var a = 0.0
        var b = 0.0
        for (i, v) in x.enumerated() {
            let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(x.count))
            a += Double(v) * w * cos(2 * .pi * hz * Double(i) / 48000)
            b += Double(v) * w * sin(2 * .pi * hz * Double(i) / 48000)
        }
        return 4 * (a * a + b * b).squareRoot() / Double(x.count)
    }

    static func run(_ e: Effect, _ l: inout [Float], _ r: inout [Float], whole: Bool = false) {
        var a = [Float](repeating: 0, count: 256)
        var b = a
        l.withUnsafeMutableBufferPointer { x in
            r.withUnsafeMutableBufferPointer { y in
                for at in stride(from: 0, to: x.count - 255, by: 256) {
                    e.params.smooth()
                    if whole {
                        e.run(x.baseAddress! + at, y.baseAddress! + at, 256, FXContext(), &a, &b)
                    } else {
                        e.process(x.baseAddress! + at, y.baseAddress! + at, 256, FXContext())
                    }
                }
            }
        }
    }
    /// At rest the four bands are the sound that came in. Turned on, only the band that's too loud goes down.
    @Test func multipressorTurnsDownOneBandAndLeavesTheOthers() {
        let k = EffectKind.find("multipressor")!
        let n = 256 * 400
        let mix = zip(Self.tone(60, n, 0.6), Self.tone(9000, n, 0.05)).map { $0 + $1 }
        let e = k.make(k)
        e.params.apply(["t1": 0, "t2": 0, "t3": 0, "t4": 0, "r1": 1, "r2": 1, "r3": 1, "r4": 1])
        var l = mix
        var r = mix
        Self.run(e, &l, &r)
        let half = n / 2
        for hz in [60.0, 9000] { #expect(abs(Self.level(l[half...], hz) / Self.level(mix[half...], hz) - 1) < 0.01) }
        // Also right where the bands meet.
        for hz in [120.0, 700, 4500] {
            let x = Self.tone(hz, n, 0.3)
            l = x
            r = x
            Self.run(e, &l, &r)
            #expect(abs(Self.level(l[half...], hz) / 0.3 - 1) < 0.01, "\(hz)")
        }
        let f = k.make(k)
        f.params.apply(["t1": -30, "r1": 8, "t2": 0, "t3": 0, "t4": 0])
        l = mix
        r = mix
        Self.run(f, &l, &r)
        #expect(Self.level(l[half...], 60) < Self.level(mix[half...], 60) * 0.3)
        #expect(abs(Self.level(l[half...], 9000) / Self.level(mix[half...], 9000) - 1) < 0.1)
        #expect(f.reductions[0].value < -10 && f.reductions[3].value > -0.5)
    }
    /// Without the effect it's the same sound as before it, only as loud as after it.
    @Test func comparingWithoutAnEffectIsEquallyLoud() {
        let k = EffectKind.find("limiter")!
        let e = k.make(k)
        e.params.apply(["gain": 9, "ceiling": 0])
        let n = 256 * 800
        // Whole waves, so starting over isn't a jump of its own.
        let x = Self.tone(234.375, n, 0.1)
        var l = x
        var r = x
        Self.run(e, &l, &r, whole: true)
        let loud = Self.rms(l[(n / 2)...])
        #expect(loud > Self.rms(x[(n / 2)...]) * 2)
        e.without.value = 1
        l = x
        r = x
        Self.run(e, &l, &r, whole: true)
        let same = Self.rms(l[(n / 2)...])
        #expect(abs(same / loud - 1) < 0.03, "\(same) \(loud)")
        #expect(zip(l.dropFirst(), l).map { abs($0 - $1) }.max()! < 0.03, "no click")
    }
    /// A click comes out as exactly the space it's played in: the fast way of working it out changes nothing.
    @Test func convolutionPlaysTheSpaceItWasGiven() {
        let want = Space.all[1].build(length: 1)[0]
        let k = EffectKind.find("convolution")!
        let e = k.make(k)
        e.params.apply(["space": 1, "mix": 1, "lowCut": 20, "highCut": 20000, "pre": 0, "size": 100])
        e.ready()
        var l = [Float](repeating: 0, count: 48000)
        l[1000] = 1
        var r = l
        l.withUnsafeMutableBufferPointer { a in
            r.withUnsafeMutableBufferPointer { b in
                for at in stride(from: 0, to: 48000 - 63, by: 64) {
                    e.params.smooth()
                    e.process(a.baseAddress! + at, b.baseAddress! + at, 64, FXContext())
                }
            }
        }
        let first = l.firstIndex { abs($0) > 1e-5 }!
        #expect(first >= 1000 && first < 1300, "\(first)")
        var best = 0.0
        for d in 1000..<1300 {
            var p = 0.0
            var q = 0.0
            var s = 0.0
            for i in 0..<20000 {
                p += Double(l[d + i]) * Double(want[i])
                q += Double(l[d + i]) * Double(l[d + i])
                s += Double(want[i]) * Double(want[i])
            }
            best = max(best, p / max(1e-12, (q * s).squareRoot()))
        }
        #expect(best > 0.97, "\(best)")
    }
    @Test func everySpaceDiesAwayAsLongAsItShould() {
        for s in Space.all where s.make != .spring {
            let x = s.build(length: 1)
            #expect(
                x.allSatisfy { $0.allSatisfy(\.isFinite) } && abs(Self.rms(x[0][...]) * Float(x[0].count).squareRoot() - 1) < 0.3,
                "\(s.name)")
            // From −5 to −25 dB of what's still to come, times three.
            var left = x[0].map { Double($0 * $0) }
            for i in stride(from: left.count - 2, through: 0, by: -1) { left[i] += left[i + 1] }
            let a = left.firstIndex { $0 < left[0] * pow(10, -0.5) }!
            let b = left.firstIndex { $0 < left[0] * pow(10, -2.5) }!
            let t = Double(b - a) / 48000 * 3
            #expect(t > s.decay[4] * 0.45 && t < s.decay[2] * 1.7, "\(s.name): \(t) for \(s.decay[4])")
            // The sides differ, or it wouldn't sound like a space.
            let c = EffectTests.alike(x[0] + x[1], 4800, x[0].count + 4800, x[0].count - 4800)
            #expect(abs(c) < 0.5, "\(s.name) \(c)")
        }
        let spring = Space.all.last!.build(length: 1)[0]
        #expect(Self.rms(spring[1500..<20000]) > 0 && spring[0..<1000].allSatisfy { abs($0) < 0.02 })
    }
    @Test func liveTuningPullsAVoiceOntoTheNote() {
        // 40 cents too high, then 30 too low.
        for off in [0.4, -0.3] {
            let x = Self.voice(220 * pow(2, off / 12), 96000)
            let y = EffectTests.run("tune", ["speed": 0], x)
            let p = PitchMeter.read(Array(y[60000..<68192]), rate: 48000) ?? 0
            #expect(abs(p - 57) < 0.06, "\(off): \(p)")
            let z = EffectTests.run("tune", ["speed": 0, "amount": 0], x)
            #expect(abs((PitchMeter.read(Array(z[60000..<68192]), rate: 48000) ?? 0) - 57 - off) < 0.03)
        }
    }
    @Test func truePeaksStayUnderTheCeiling() {
        // A tone whose peaks fall between the samples, and noise.
        var n = Noise(5)
        for x in [(0..<48000).map { Float(sin(.pi / 2 * Double($0) + .pi / 4)) }, (0..<48000).map { _ in n.next() }] {
            let y = EffectTests.run("limiter", ["gain": 6, "ceiling": -1, "tp": 1], x)
            let top = 20 * log10(LoudnessMeter.truePeak(Array(y[2000...])))
            #expect(top < -0.8 && top > -3, "\(top)")
            let z = EffectTests.run("limiter", ["gain": 6, "ceiling": -1], x)
            #expect(20 * log10(z[2000...].map(abs).max()!) <= -0.99)
        }
    }
    @Test func theClipperIsCleanAndLeavesQuietSoundAlone() {
        let q = Self.tone(1000, 24000, 0.1)
        let y = EffectTests.run("clip", ["drive": 0, "soft": 0], q)
        for i in 4000..<20000 { #expect(abs(y[i + Oversampler.late] - q[i]) < 0.002) }
        let loud = EffectTests.run("clip", ["drive": 18, "soft": 0, "ceiling": -1], Self.tone(5000, 48000, 0.8))
        // A bass is cut off where it says. Only where the missing harmonics lie above hearing does the wave swing over a little.
        let bass = EffectTests.run("clip", ["drive": 18, "soft": 0, "ceiling": -1], Self.tone(60, 48000, 0.8))
        #expect(bass.map(abs).max()! < 0.95 && Self.rms(bass[8000..<40000]) > 0.8)
        // 35 kHz, the seventh harmonic, would fold down to 13 kHz.
        let folded = 20 * log10(Self.level(loud[8000..<40000], 13000) / Self.level(loud[8000..<40000], 5000))
        #expect(folded < -50, "\(folded)")
    }
    @Test func subBassAddsTheOctaveBelow() {
        let y = EffectTests.run("sub", ["amount": 1, "warmth": 0], Self.tone(90, 96000))
        #expect(Self.level(y[40000..<88000], 45) > 0.1 && Self.level(y[40000..<88000], 90) > 0.2)
        let z = EffectTests.run("sub", ["amount": 0], Self.tone(90, 96000))
        #expect(Self.level(z[40000..<88000], 45) < 0.001)
    }
    @Test func halfTimeIsAnOctaveLowerAndReverseIsBackwards() {
        let y = EffectTests.run("halftime", ["mode": 0], Self.tone(440, 192000))
        #expect(Self.level(y[100_000..<140_000], 220) > 0.25 && Self.level(y[100_000..<140_000], 440) < 0.03)
        // A sound that rises falls.
        let up = (0..<192000).map { i -> Float in Float(i % 96000) / 96000 * Float(sin(Double(i) * 0.1)) }
        let z = EffectTests.run("halftime", ["mode": 1], up)
        #expect(Self.rms(z[100_000..<110_000]) > 2 * Self.rms(z[175_000..<185_000]))
    }
    @Test func theTapeStopsAndComesBack() {
        let x = Self.tone(440, 192000)
        let y = EffectTests.run("tapestop", ["stop": 1, "time": 0.5], x, change: (96000, ["stop": 0, "time": 0.5]))
        #expect(y[60000..<90000].map(abs).max()! < 0.001)
        for i in 150_000..<150_500 { #expect(y[i] == x[i]) }
    }
    @Test func stepsOpenAndClose() {
        // Sixteenths at 120: 6000 samples each. The first is open, the second closed.
        let y = EffectTests.run("steps", ["rate": 2, "smooth": 0.001], Self.tone(440, 48000))
        #expect(Self.rms(y[2000..<5500]) > 0.2 && Self.rms(y[7500..<11500]) < 0.001 && Self.rms(y[14000..<17500]) > 0.2)
    }
    @Test func compressorsHaveTheirOwnCharacter() {
        let x = Self.tone(200, 48000, 0.05) + Self.tone(200, 48000, 0.8) + Self.tone(200, 96000, 0.05)
        func after(_ v: [String: Float]) -> [Float] { EffectTests.run("comp", ["threshold": -20, "ratio": 8].merging(v) { $1 }, x) }
        for m in 0..<4 {
            let y = after(["model": Float(m)])
            #expect(Self.rms(y[80000..<94000]) < Self.rms(x[80000..<94000]) * 0.75, "\(m)")
            #expect(abs(Self.rms(y[30000..<46000]) - Self.rms(x[30000..<46000])) < 0.004, "\(m)")
        }
        // Held down for a second, automatic release lets go in two steps.
        let a = after(["release": 0.05])
        let b = after(["release": 0.05, "auto": 1])
        #expect(Self.rms(b[110_000..<113_000]) < Self.rms(a[110_000..<113_000]) * 0.97)
        #expect(Self.rms(b[180_000..<190_000]) > Self.rms(a[180_000..<190_000]) * 0.95)
        let h = after(["listen": 1, "scHP": 500])
        #expect(Self.rms(h[80000..<94000]) < 0.2)
    }
    @Test func theCurveIsWhatTheEQDoes() {
        let sets: [[String: Double]] = [
            ["lowCut": 200], ["lowCut": 200, "lowSlope": 1], ["lowCut": 200, "lowSlope": 2], ["highCut": 3000, "highSlope": 2],
            ["mid3F": 1000, "mid3G": 9], ["mid4F": 2000, "mid4G": -12, "mid4Q": 4],
        ]
        for v in sets {
            for hz in [100.0, 200, 1000, 2000, 6000] {
                let y = EffectTests.run("eq", v.mapValues { Float($0) }, Self.tone(hz, 48000))
                let got = 20 * log10(max(1e-7, Self.level(y[16000..<48000 - 64], hz) / 0.3))
                let want = Double(eqResponse(v, at: [Float(hz)])[0])
                #expect(abs(got - want) < 0.5 || want < -60 && got < -55, "\(v) at \(hz): \(got) for \(want)")
            }
        }
        #expect(
            abs(eqResponse(["lowCut": 200, "lowSlope": 2], at: [100])[0] + 48) < 2
                && abs(eqResponse(["lowCut": 200, "lowSlope": 1], at: [200])[0] + 3) < 0.3)
    }
    @Test func theDelayCanDifferLeftAndRight() {
        let k = EffectKind.find("delay")!
        let e = k.make(k)
        e.params.apply(["time": 8, "right": 6, "pingpong": 0, "feedback": 0, "wobble": 0, "mix": 1])  // 1/4, and 1/8 on the right
        var l = [Float](repeating: 0, count: 48000)
        l[0] = 1
        var r = l
        l.withUnsafeMutableBufferPointer { a in
            r.withUnsafeMutableBufferPointer { b in
                for at in stride(from: 0, to: 48000 - 63, by: 64) {
                    e.params.smooth()
                    e.process(a.baseAddress! + at, b.baseAddress! + at, 64, FXContext())
                }
            }
        }
        func top(_ x: [Float]) -> Int { x.indices.max { abs(x[$0]) < abs(x[$1]) }! }
        #expect(abs(top(l) - 24000) < 60 && abs(top(r) - 12000) < 60, "\(top(l)) \(top(r))")
    }
    @Test func ringModulationMakesTheTwoSidesOfEveryTone() {
        let y = EffectTests.run("ring", ["freq": 300, "mix": 1], Self.tone(1000, 48000))
        #expect(
            Self.level(y[10000..<42000], 700) > 0.12 && Self.level(y[10000..<42000], 1300) > 0.12
                && Self.level(y[10000..<42000], 1000) < 0.01)
    }
    /// Every ready-made setting turns controls that exist, within what they can do, and none is far louder than the sound itself.
    @Test func readySettingsFit() {
        var n = Noise(4)
        let x = (0..<48000).map { _ in n.next() * 0.2 }
        for (id, l) in ReadySettings.all {
            let k = EffectKind.find(id)
            #expect(k != nil && Set(l.map(\.name)).count == l.count, "\(id)")
            for r in l {
                for (p, v) in r.params {
                    let s = k?.specs.first { $0.id == p }
                    #expect(s.map { Double($0.min) <= v && v <= Double($0.max) } == true, "\(id) \(r.name) \(p)")
                }
                let y = EffectTests.run(id, r.params.mapValues { Float($0) }, x)
                let d = 20 * log10(Self.rms(y[20000..<46000]) / Self.rms(x[20000..<46000]))
                #expect(d < 14 && d.isFinite || r.name == "Between Words", "\(id) \(r.name): \(d) dB")
            }
        }
    }
}
