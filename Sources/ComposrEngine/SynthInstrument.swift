import Foundation

/// Wavetable synthesiser behind the pads, leads, basses, strings, brass, winds, choirs and organs.
final class SynthInstrument: Instrument, @unchecked Sendable {
    enum P: Int, CaseIterable {
        case aWave, aPos, aLevel, aOct, aSemi, aFine, unison, detune, spread
        case bWave, bPos, bLevel, bOct, bSemi, bFine, sub, noise, noiseColor, fm
        case fType, cutoff, reso, drive, keytrack, fEnv, fVel, vowel, posEnv
        case ampA, ampD, ampS, ampR, fltA, fltD, fltS, fltR, pEnv, pDecay
        case lfoRate, lfoShape, lfoDelay, lfoPitch, lfoCut, lfoAmp, lfoPos
        case mono, glide, velocity, breath, level
        case lfoSync, lfo2Rate, lfo2Sync, lfo2Shape, lfo2Delay, lfo2Pitch, lfo2Cut, lfo2Pos, lfo2Amp, lfo2Pan, drift
        case wide, chordGlide
    }
    static let filterNames = ["Low-pass 24", "Low-pass 12", "Band-pass", "High-pass", "Notch", "Vowel"]
    static let specs: [ParamSpec] = {
        func s(_ p: P, _ n: String, _ a: Float, _ b: Float, _ d: Float, _ k: ParamSpec.Kind = .linear, _ u: String = "", _ g: String)
            -> ParamSpec
        {
            ParamSpec("\(p)", n, a, b, d, k, u, group: g)
        }
        let w = ParamSpec.Kind.choice(Wavetable.names)
        let nw = Float(Wavetable.names.count - 1)
        let list: [ParamSpec] = [
            s(.aWave, "Wave", 0, nw, 1, w, "", "Oscillator A"), s(.aPos, "Shape", 0, 1, 0, .linear, "%", "Oscillator A"),
            s(.aLevel, "Level", 0, 1, 0.8, .linear, "%", "Oscillator A"),
            s(.aOct, "Octave", -3, 3, 0, .integer, "", "Oscillator A"), s(.aSemi, "Semitones", -12, 12, 0, .integer, "", "Oscillator A"),
            s(.aFine, "Fine", -50, 50, 0, .linear, "ct", "Oscillator A"),
            s(.unison, "Unison", 1, 7, 1, .integer, "", "Oscillator A"), s(.detune, "Detune", 0, 1, 0.2, .linear, "%", "Oscillator A"),
            s(.spread, "Stereo spread", 0, 1, 0.6, .linear, "%", "Oscillator A"),
            s(.bWave, "Wave", 0, nw, 1, w, "", "Oscillator B"), s(.bPos, "Shape", 0, 1, 0, .linear, "%", "Oscillator B"),
            s(.bLevel, "Level", 0, 1, 0, .linear, "%", "Oscillator B"),
            s(.bOct, "Octave", -3, 3, 0, .integer, "", "Oscillator B"), s(.bSemi, "Semitones", -12, 12, 0, .integer, "", "Oscillator B"),
            s(.bFine, "Fine", -50, 50, 6, .linear, "ct", "Oscillator B"),
            s(.sub, "Sub", 0, 1, 0, .linear, "%", "Oscillator B"), s(.noise, "Noise", 0, 1, 0, .linear, "%", "Oscillator B"),
            s(.noiseColor, "Noise color", 0, 1, 0.6, .linear, "%", "Oscillator B"),
            s(.fm, "B bends A (FM)", 0, 1, 0, .linear, "%", "Oscillator B"),
            s(.fType, "Type", 0, 5, 0, .choice(filterNames), "", "Filter"), s(.cutoff, "Cutoff", 20, 20000, 8000, .log, "Hz", "Filter"),
            s(.reso, "Resonance", 0, 1, 0.1, .linear, "%", "Filter"),
            s(.drive, "Drive", 0, 1, 0, .linear, "%", "Filter"), s(.keytrack, "Key tracking", 0, 1, 0.3, .linear, "%", "Filter"),
            s(.fEnv, "Envelope", -1, 1, 0, .linear, "%", "Filter"),
            s(.fVel, "Velocity", 0, 1, 0.2, .linear, "%", "Filter"), s(.vowel, "Vowel", 0, 1, 0, .linear, "%", "Filter"),
            s(.posEnv, "Envelope to shape", -1, 1, 0, .linear, "%", "Filter"),
            s(.ampA, "Attack", 0.0005, 5, 0.004, .log, "s", "Loudness"), s(.ampD, "Decay", 0.01, 12, 0.6, .log, "s", "Loudness"),
            s(.ampS, "Sustain", 0, 1, 0.8, .linear, "%", "Loudness"), s(.ampR, "Release", 0.005, 10, 0.2, .log, "s", "Loudness"),
            s(.fltA, "Attack", 0.0005, 5, 0.002, .log, "s", "Filter envelope"),
            s(.fltD, "Decay", 0.01, 12, 0.4, .log, "s", "Filter envelope"), s(.fltS, "Sustain", 0, 1, 0.3, .linear, "%", "Filter envelope"),
            s(.fltR, "Release", 0.005, 10, 0.3, .log, "s", "Filter envelope"),
            s(.pEnv, "Pitch drop", -48, 48, 0, .linear, "st", "Filter envelope"),
            s(.pDecay, "Drop time", 0.005, 2, 0.05, .log, "s", "Filter envelope"),
            s(.lfoRate, "Rate", 0.05, 30, 5, .log, "Hz", "Movement"),
            s(.lfoShape, "Shape", 0, 4, 0, .choice(["Sine", "Triangle", "Saw", "Square", "Random"]), "", "Movement"),
            s(.lfoDelay, "Fade in", 0, 3, 0, .linear, "s", "Movement"),
            s(.lfoPitch, "Vibrato", 0, 2, 0, .linear, "st", "Movement"), s(.lfoCut, "To filter", 0, 1, 0, .linear, "%", "Movement"),
            s(.lfoAmp, "Tremolo", 0, 1, 0, .linear, "%", "Movement"), s(.lfoPos, "To shape", 0, 1, 0, .linear, "%", "Movement"),
            s(.mono, "Mono", 0, 1, 0, .toggle, "", "Playing"), s(.glide, "Glide", 0, 1, 0.0, .linear, "s", "Playing"),
            s(.velocity, "Velocity to loudness", 0, 1, 0.6, .linear, "%", "Playing"),
            s(.breath, "Breath", 0, 1, 0, .linear, "%", "Playing"), s(.level, "Level", -24, 12, 0, .linear, "dB", "Playing"),
            s(.lfoSync, "In time", 0, Float(syncNames.count), 0, .choice(["Off"] + syncNames), "", "Movement"),
            s(.lfo2Rate, "Rate", 0.05, 30, 0.3, .log, "Hz", "Movement 2"),
            s(.lfo2Sync, "In time", 0, Float(syncNames.count), 0, .choice(["Off"] + syncNames), "", "Movement 2"),
            s(.lfo2Shape, "Shape", 0, 4, 0, .choice(["Sine", "Triangle", "Saw", "Square", "Random"]), "", "Movement 2"),
            s(.lfo2Delay, "Fade in", 0, 3, 0, .linear, "s", "Movement 2"), s(.lfo2Pitch, "To pitch", 0, 12, 0, .linear, "st", "Movement 2"),
            s(.lfo2Cut, "To filter", 0, 1, 0, .linear, "%", "Movement 2"), s(.lfo2Pos, "To shape", 0, 1, 0, .linear, "%", "Movement 2"),
            s(.lfo2Amp, "Tremolo", 0, 1, 0, .linear, "%", "Movement 2"), s(.lfo2Pan, "To pan", 0, 1, 0, .linear, "%", "Movement 2"),
            s(.drift, "Drift", 0, 1, 0, .linear, "%", "Playing"), s(.wide, "Width", 0, 1, 0, .linear, "%", "Playing"),
            s(.chordGlide, "Glide without Mono", 0, 1, 0, .linear, "s", "Playing"),
        ]
        precondition(list.map(\.id) == P.allCases.map { "\($0)" })
        return list
    }()

    struct Voice {
        var amp = Env(), flt = Env()
        var note: Float = 60, target: Float = 60, vel: Float = 1
        var pEnv: Float = 0, lfo: Float = 0, lfoHold: Float = 0, lfoFade: Float = 0
        var lfo2: Float = 0, lfo2Hold: Float = 0, lfo2Fade: Float = 0, off: Float = 0, offTo: Float = 0, pan: Float = 0
        var noise = Noise(), nz: Float = 0, subPhase: Float = 0
        var f1L = SVF(), f1R = SVF(), f2L = SVF(), f2R = SVF(), f3L = SVF(), f3R = SVF()
        var gain: Float = 0
    }
    private let vs: UnsafeMutablePointer<Voice>
    private let phases: Buf  // 16 per voice: 7 for A, 7 for B
    private let tmpL = allocate(16), tmpR = allocate(16), tmpB = allocate(16)
    private let tables: UnsafeMutablePointer<Unmanaged<Wavetable>>
    private let sine = Wavetable.sine
    private var uni = 1
    private let uDet = allocate(8), uL = allocate(8), uR = allocate(8)
    private var seed = Noise(12345)
    // For Width: three all-passes, one behind the other. What comes out sounds the same and lies elsewhere in time.
    private static let wideLengths = [Int(engineRate * 0.0071), Int(engineRate * 0.0113), Int(engineRate * 0.0179)]
    private let wideBuf = SynthInstrument.wideLengths.map { allocate($0) }
    private var wideAt = (0, 0, 0), wideLow: Float = 0, wideNow: Float = 0
    // For Glide where notes ring together: what was struck last, and before that. Notes of one chord belong together.
    private let struck = allocate(16)
    private var strikes = (now: 0, before: 0), clock = 0, chordAt = -1_000_000

    init() {
        vs = .allocate(capacity: 24)
        vs.initialize(repeating: Voice(), count: 24)
        phases = allocate(24 * 16)
        let all = Wavetable.all
        tables = .allocate(capacity: all.count)
        for (i, t) in all.enumerated() { (tables + i).initialize(to: Unmanaged.passUnretained(t)) }  // `all` is static, so it outlives us
        super.init(specs: SynthInstrument.specs, voices: 24)
    }
    deinit {
        vs.deallocate()
        phases.deallocate()
        tmpL.deallocate()
        tmpR.deallocate()
        tmpB.deallocate()
        tables.deallocate()
        struck.deallocate()
        for b in wideBuf { b.deallocate() }
        uDet.deallocate()
        uL.deallocate()
        uR.deallocate()
    }

    @inline(__always) private func p(_ i: P) -> Float { params[i.rawValue] }
    override var isMono: Bool { p(.mono) > 0.5 }

    override func prepare(_ n: Int) {
        clock += n
        uni = Int(p(.unison))
        let det = p(.detune) * p(.detune) * 0.9 + p(.detune) * 0.1
        let spread = p(.spread)
        let norm = 1 / sqrt(Float(uni))
        for u in 0..<uni {
            let x = uni == 1 ? 0 : Float(u) / Float(uni - 1) * 2 - 1
            // Slightly uneven spacing avoids a pulsing, combed unison.
            uDet[u] = semis(det * (x + (u % 2 == 1 ? 0.07 : 0)))
            let pan = uni == 1 ? 0 : (u % 2 == 0 ? x : -x) * spread
            uL[u] = sqrt(0.5 * (1 - pan)) * norm * 1.414
            uR[u] = sqrt(0.5 * (1 + pan)) * norm * 1.414
        }
    }

    override func start(_ i: Int, pitch: Int, velocity: Float, tied: Bool, reuse: Bool) {
        let v = vs + i
        v.pointee.target = tuned(pitch)
        let gl = p(.glide)
        if tied {
            if gl <= 0.001 { v.pointee.note = tuned(pitch) }
            if v.pointee.amp.stage == .release || v.pointee.amp.stage == .off {
                v.pointee.amp.stage = .attack
                v.pointee.flt.stage = .attack
            }
            if velocity > 0 { v.pointee.vel = velocity }
            return
        }
        // A new hit starts at its own pitch. Only overlapping notes glide.
        v.pointee.note = isMono || p(.chordGlide) <= 0.001 ? tuned(pitch) : from(tuned(pitch))
        v.pointee.vel = velocity
        v.pointee.pEnv = 1
        v.pointee.lfoFade = 0
        v.pointee.lfo = 0
        v.pointee.lfo2Fade = 0
        v.pointee.lfo2 = 0
        v.pointee.amp.start()
        v.pointee.flt.level = 0
        v.pointee.flt.start()
        if !reuse {
            v.pointee.amp.level = 0
            v.pointee.gain = 0
            v.pointee.noise = Noise(seed.s)
            _ = seed.next()
            v.pointee.f1L.reset()
            v.pointee.f1R.reset()
            v.pointee.f2L.reset()
            v.pointee.f2R.reset()
            v.pointee.f3L.reset()
            v.pointee.f3R.reset()
            v.pointee.subPhase = 0
            // One voice starts at zero for a consistent attack; unison voices start scattered.
            for k in 0..<16 { phases[i * 16 + k] = (uni > 1 && k % 8 != 0) ? seed.unit() : 0 }
        }
    }
    /// Where a note of a new chord slides from: the closest one of the chord before.
    private func from(_ pitch: Float) -> Float {
        if clock - chordAt > Int(engineRate * 0.08) {
            for k in 0..<strikes.now { struck[8 + k] = struck[k] }
            strikes = (0, strikes.now)
            chordAt = clock
        }
        if strikes.now < 8 {
            struck[strikes.now] = pitch
            strikes.now += 1
        }
        var best = pitch
        for k in 0..<strikes.before where k == 0 || abs(struck[8 + k] - pitch) < abs(best - pitch) { best = struck[8 + k] }
        return best
    }
    /// The same sound a little later, added on one side and taken away on the other. Heard on one speaker it cancels out, so nothing gets thinner there.
    override func finish(_ l: Buf, _ r: Buf, _ n: Int) {
        let goal = p(.wide)
        guard goal > 0.001 || wideNow > 0.001 else { return }
        let step = (goal - wideNow) / Float(max(1, n))
        let hp = 1 - exp(-2 * Float.pi * 170 / Float(engineRate))
        @inline(__always) func pass(_ x: Float, _ b: Buf, _ at: inout Int, _ len: Int) -> Float {
            let d = b[at]
            let y = d - 0.55 * x
            b[at] = x + 0.55 * y
            at = at + 1 == len ? 0 : at + 1
            return y
        }
        let (a, b, c) = (wideBuf[0], wideBuf[1], wideBuf[2])
        let (la, lb, lc) = (Self.wideLengths[0], Self.wideLengths[1], Self.wideLengths[2])
        for k in 0..<n {
            wideNow += step
            let m = (l[k] + r[k]) * 0.5
            wideLow += (m - wideLow) * hp
            // The low end stays in the middle.
            let s = pass(pass(pass(m - wideLow, a, &wideAt.0, la), b, &wideAt.1, lb), c, &wideAt.2, lc) * wideNow * 0.75
            l[k] += s
            r[k] -= s
        }
        wideNow = goal
    }
    override func release(_ i: Int) {
        vs[i].amp.release()
        vs[i].flt.release()
    }

    @inline(__always) private func osc(_ wave: P, _ posP: Float, _ ph: Buf, _ inc: Float, _ level: Float, fm: Float, _ m: Int) {
        let t = tables[Int(params[wave.rawValue])]._withUnsafeGuaranteedRef { $0 }
        let fpos = clampf(posP, 0, 1) * Float(t.frames - 1)
        let f0 = Int(fpos)
        let f1 = min(f0 + 1, t.frames - 1)
        let fx = fpos - Float(f0)
        let mip = Wavetable.mip(inc * (1 + fm * 2))
        let a = t.pointer(frame: f0, mip: mip)
        let b = t.pointer(frame: f1, mip: mip)
        for u in 0..<uni {
            var x = ph[u]
            let di = inc * uDet[u]
            let gl = uL[u] * level
            let gr = uR[u] * level
            for k in 0..<m {
                var q = x
                if fm > 0 {
                    q += tmpB[k] * fm
                    q -= q.rounded(.down)
                }
                let pos = q * 2048
                let i = min(2047, Int(pos))
                let f = pos - Float(i)
                let sa = a[i] + (a[i + 1] - a[i]) * f
                let sb = b[i] + (b[i + 1] - b[i]) * f
                let s = sa + (sb - sa) * fx
                tmpL[k] += s * gl
                tmpR[k] += s * gr
                x += di
                if x >= 1 { x -= 1 }
            }
            ph[u] = x
        }
    }

    override func render(_ i: Int, _ l: Buf, _ r: Buf, _ n: Int) -> Bool {
        let v = vs + i
        let ph = phases + i * 16
        v.pointee.amp.set(p(.ampA), p(.ampD), p(.ampS), p(.ampR))
        v.pointee.flt.set(p(.fltA), p(.fltD), p(.fltS), p(.fltR))
        let velGain = 1 - p(.velocity) + p(.velocity) * v.pointee.vel * v.pointee.vel
        let outGain = dbToGain(p(.level)) * 0.32 * velGain
        let glide = isMono ? p(.glide) : p(.chordGlide)
        let type = Int(p(.fType))
        let shape = Int(p(.lfoShape))
        let drive = p(.drive)
        let breath = p(.breath)
        // In time with the song, or as fast as it's set.
        func rate(_ sync: P, _ free: P) -> Float {
            let k = Int(p(sync))
            return k == 0 ? p(free) : bpm / 60 / syncBeats(k - 1, 4)
        }
        let rate1 = rate(.lfoSync, .lfoRate)
        let rate2 = rate(.lfo2Sync, .lfo2Rate)
        let two = p(.lfo2Pitch) + p(.lfo2Cut) + p(.lfo2Pos) + p(.lfo2Amp) + p(.lfo2Pan) > 0.0001
        let drift = p(.drift)
        var done = 0
        while done < n {
            let m = min(16, n - done)
            let dt = Float(m) / sr
            // Control rate: pitch, filter and movement settle every 16 samples.
            if glide > 0.001 {
                v.pointee.note += (v.pointee.target - v.pointee.note) * (1 - exp(-dt * 4 / glide))
            } else {
                v.pointee.note = v.pointee.target
            }
            v.pointee.pEnv *= exp(-dt * 5 / p(.pDecay))
            v.pointee.lfo += dt * rate1
            if v.pointee.lfo >= 1 {
                v.pointee.lfo -= 1
                v.pointee.lfoHold = v.pointee.noise.next()
            }
            v.pointee.lfoFade = min(1, v.pointee.lfoFade + dt / max(0.001, p(.lfoDelay)))
            let x = v.pointee.lfo
            var w: Float
            switch shape {
            case 0: w = sinCycles(x, sine)
            case 1: w = 1 - 4 * abs(x - 0.5)
            case 2: w = 1 - 2 * x
            case 3: w = x < 0.5 ? 1 : -1
            default: w = v.pointee.lfoHold
            }
            w *= v.pointee.lfoFade
            var w2: Float = 0
            if two {
                v.pointee.lfo2 += dt * rate2
                if v.pointee.lfo2 >= 1 {
                    v.pointee.lfo2 -= 1
                    v.pointee.lfo2Hold = v.pointee.noise.next()
                }
                v.pointee.lfo2Fade = min(1, v.pointee.lfo2Fade + dt / max(0.001, p(.lfo2Delay)))
                let y = v.pointee.lfo2
                switch Int(p(.lfo2Shape)) {
                case 0: w2 = sinCycles(y, sine)
                case 1: w2 = 1 - 4 * abs(y - 0.5)
                case 2: w2 = 1 - 2 * y
                case 3: w2 = y < 0.5 ? 1 : -1
                default: w2 = v.pointee.lfo2Hold
                }
                w2 *= v.pointee.lfo2Fade
            }
            if drift > 0.001 {
                // Slowly wanders off, each voice its own way, like oscillators made of parts that warm up.
                if abs(v.pointee.offTo - v.pointee.off) < 0.02 { v.pointee.offTo = v.pointee.noise.next() }
                v.pointee.off += (v.pointee.offTo - v.pointee.off) * dt * 1.5
            }
            let note =
                v.pointee.note + bend * 2 + w * (p(.lfoPitch) + mod * 0.5) + p(.pEnv) * v.pointee.pEnv + w2 * p(.lfo2Pitch) + v.pointee.off
                * drift
                * 0.22
            let hz = 440 * exp2((note - 69) / 12)
            let fe = v.pointee.flt.level
            for k in 0..<m {
                tmpL[k] = 0
                tmpR[k] = 0
            }

            let bl = p(.bLevel)
            let fm = p(.fm)
            let bInc = min(0.45, hz * exp2(p(.bOct) + (p(.bSemi) + p(.bFine) * 0.01) / 12) / sr)
            let posMod = p(.posEnv) * fe + p(.lfoPos) * w * 0.5 + p(.lfo2Pos) * w2 * 0.5
            if fm > 0 {
                // As a modulator, B is a single clean wave.
                var q = ph[15]
                for k in 0..<m {
                    tmpB[k] = sinCycles(q, sine)
                    q += bInc
                    if q >= 1 { q -= 1 }
                }
                ph[15] = q
            }
            if bl > 0.001 { osc(.bWave, p(.bPos) + posMod, ph + 8, bInc, bl, fm: 0, m) }
            let aInc = min(0.45, hz * exp2(p(.aOct) + (p(.aSemi) + p(.aFine) * 0.01) / 12) / sr)
            if p(.aLevel) > 0.001 { osc(.aWave, p(.aPos) + posMod, ph, aInc, p(.aLevel), fm: fm * fm * (0.3 + fe), m) }
            if p(.sub) > 0.001 {
                var q = v.pointee.subPhase
                let di = hz * 0.5 / sr
                let g = p(.sub) * 0.75
                for k in 0..<m {
                    let s = sinCycles(q, sine) * g
                    tmpL[k] += s
                    tmpR[k] += s
                    q += di
                    if q >= 1 { q -= 1 }
                }
                v.pointee.subPhase = q
            }
            let ng = p(.noise) * 0.5 + breath * (0.05 + 0.18 * (v.pointee.amp.stage == .attack ? 1 : 0.35))
            if ng > 0.001 {
                let c = 0.02 + p(.noiseColor) * p(.noiseColor) * 0.98
                for k in 0..<m {
                    let s = v.pointee.noise.next()
                    v.pointee.nz += (s - v.pointee.nz) * c
                    let y = v.pointee.nz * ng / sqrt(c)
                    tmpL[k] += y
                    tmpR[k] += y
                }
            }
            if drive > 0.001 {
                let g = 1 + drive * drive * 14
                let back = 1 / (1 + drive * 1.6)
                for k in 0..<m {
                    tmpL[k] = softclip(tmpL[k] * g) * back
                    tmpR[k] = softclip(tmpR[k] * g) * back
                }
            }

            let oct =
                p(.fEnv) * fe * 7 + p(.fVel) * (v.pointee.vel - 0.7) * 3 + p(.lfoCut) * w * 2.5 + p(.keytrack) * (note - 60) / 12 + mod
                * 0.6
            let fc = p(.cutoff) * exp2(oct + p(.lfo2Cut) * w2 * 2.5 + v.pointee.off * drift * 0.15)
            let res = p(.reso)
            switch type {
            case 0:
                v.pointee.f1L.set(fc, 0.54 + res * 1.2)
                v.pointee.f1R.copyCoefs(v.pointee.f1L)
                v.pointee.f2L.set(fc, 1.3 + res * res * 11)
                v.pointee.f2R.copyCoefs(v.pointee.f2L)
                let trim = 1 / (1 + res * 0.7)
                for k in 0..<m {
                    tmpL[k] = v.pointee.f2L.tick(v.pointee.f1L.tick(tmpL[k]).lp).lp * trim
                    tmpR[k] = v.pointee.f2R.tick(v.pointee.f1R.tick(tmpR[k]).lp).lp * trim
                }
            case 5:
                let vp = clampf(p(.vowel) + p(.lfoPos) * w, 0, 1) * 4
                let a = SynthInstrument.vowelAt(vp)
                let up = 1 + (note - 60) * 0.004
                v.pointee.f1L.set(a.0 * up, 7)
                v.pointee.f1R.copyCoefs(v.pointee.f1L)
                v.pointee.f2L.set(a.1 * up, 9)
                v.pointee.f2R.copyCoefs(v.pointee.f2L)
                v.pointee.f3L.set(a.2 * up, 10)
                v.pointee.f3R.copyCoefs(v.pointee.f3L)
                let air = 0.12 + 0.2 * min(1, fc / 12000)
                for k in 0..<m {
                    let a = tmpL[k]
                    let b = tmpR[k]
                    tmpL[k] = a * air + v.pointee.f1L.tick(a).bp * 0.5 + v.pointee.f2L.tick(a).bp * 0.33 + v.pointee.f3L.tick(a).bp * 0.2
                    tmpR[k] = b * air + v.pointee.f1R.tick(b).bp * 0.5 + v.pointee.f2R.tick(b).bp * 0.33 + v.pointee.f3R.tick(b).bp * 0.2
                }
            default:
                v.pointee.f1L.set(fc, 0.6 + res * res * 12)
                v.pointee.f1R.copyCoefs(v.pointee.f1L)
                for k in 0..<m {
                    let a = v.pointee.f1L.tick(tmpL[k])
                    let b = v.pointee.f1R.tick(tmpR[k])
                    switch type {
                    case 1:
                        tmpL[k] = a.lp
                        tmpR[k] = b.lp
                    case 2:
                        tmpL[k] = a.bp
                        tmpR[k] = b.bp
                    case 3:
                        tmpL[k] = a.hp
                        tmpR[k] = b.hp
                    default:
                        tmpL[k] = a.lp + a.hp
                        tmpR[k] = b.lp + b.hp
                    }
                }
            }
            let trem = (1 - p(.lfoAmp) * 0.5 * (1 + w)) * (1 - p(.lfo2Amp) * 0.5 * (1 + w2))
            let pan0 = v.pointee.pan
            let pan1 = p(.lfo2Pan) * w2
            v.pointee.pan = pan1
            let g1 = outGain * trem
            let g0 = v.pointee.gain == 0 ? g1 : v.pointee.gain
            v.pointee.gain = g1
            for k in 0..<m {
                let e = v.pointee.amp.tick()
                _ = v.pointee.flt.tick()
                let g = e * (g0 + (g1 - g0) * Float(k) / Float(m))
                let q = pan0 + (pan1 - pan0) * Float(k) / Float(m)
                l[done + k] += tmpL[k] * g * min(1, 1 - q)
                r[done + k] += tmpR[k] * g * min(1, 1 + q)
            }
            done += m
        }
        return v.pointee.amp.stage != .off
    }
    @inline(__always) static func vowelAt(_ x: Float) -> (Float, Float, Float) {
        // A, E, I, O, U written out: indexing a static array would touch reference counts here.
        @inline(__always) func f(_ i: Int) -> (Float, Float, Float) {
            switch i {
            case 0: (800, 1150, 2900)
            case 1: (450, 1700, 2600)
            case 2: (320, 2200, 3000)
            case 3: (450, 850, 2830)
            default: (340, 700, 2700)
            }
        }
        let i = min(3, Int(x))
        let t = x - Float(i)
        let a = f(i)
        let b = f(i + 1)
        return (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }
}
