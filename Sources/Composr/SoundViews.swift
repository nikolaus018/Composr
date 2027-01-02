import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

struct EQCurve: View {
    var slot: EffectSlot, tint: Color, track: ID, set: (String, Double) -> Void
    @State private var grab: Int?
    static let bands = [
        ("lowF", "lowG"), ("midF", "midG"), ("mid2F", "mid2G"), ("highF", "highG"), ("mid3F", "mid3G"), ("mid4F", "mid4G"),
    ]
    private func v(_ i: String) -> Double { slot.params[i] ?? Double(EffectKind.find("eq")!.specs.first { $0.id == i }!.def) }
    private func x(_ f: Double, _ W: CGFloat) -> CGFloat { log(f / 20) / log(1000) * W }
    private func y(_ d: Double, _ H: CGFloat) -> CGFloat { H / 2 - d / 20 * H / 2 }
    var body: some View {
        GeometryReader { g in
            Canvas { c, s in draw(&c, s) }.background { SpectrumShape(track: track) }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag($0, g.size) }.onEnded { _ in grab = nil })
                .simultaneousGesture(
                    SpatialTapGesture(count: 2).onEnded { t in
                        // The point under the pointer goes back to 0 dB, as every slider and fader does.
                        if let b = Self.bands.first(where: {
                            hypot(x(v($0.0), g.size.width) - t.location.x, y(v($0.1), g.size.height) - t.location.y) < 12
                        }), v(b.1) != 0 {
                            set(b.1, 0)
                        }
                    })
        }.help("Drag a point to shape the sound. Double-click it for 0 dB").background(Look.well, in: RoundedRectangle(cornerRadius: 6))
            .clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Look.line))
            .accessibilityLabel("EQ curve")
    }
    private func draw(_ c: inout GraphicsContext, _ s: CGSize) {
        let W = s.width
        let H = s.height
        for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
            c.fill(Path(CGRect(x: x(f, W), y: 0, width: 1, height: H)), with: .color(Look.line))
            if [100.0, 1000, 10000].contains(f) {
                c.draw(
                    Text(f < 1000 ? "100" : f < 10000 ? "1k" : "10k").font(.caption2.weight(.regular)).foregroundStyle(.tertiary),
                    at: CGPoint(x: x(f, W) + 3, y: H - 7), anchor: .leading)
            }
        }
        for d in [-12.0, 12] {
            c.draw(
                Text(d > 0 ? "+12" : "−12").font(.caption2.weight(.regular)).foregroundStyle(.tertiary), at: CGPoint(x: 3, y: y(d, H)),
                anchor: .leading)
        }
        c.fill(Path(CGRect(x: 0, y: H / 2, width: W, height: 1)), with: .color(.primary.opacity(0.2)))
        let fs = (0...Int(W / 3)).map { (i: Int) -> Float in 20 * powf(1000, Float(i) * 3 / Float(W)) }
        let r = eqResponse(slot.params, at: fs)
        var p = Path()
        for (i, d) in r.enumerated() {
            let q = CGPoint(x: CGFloat(i) * 3, y: min(H, max(0, y(Double(d), H))))
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        var fill = p
        fill.addLine(to: CGPoint(x: W, y: H / 2))
        fill.addLine(to: CGPoint(x: 0, y: H / 2))
        c.fill(fill, with: .color(tint.opacity(0.15)))
        c.stroke(p, with: .color(tint), lineWidth: 2)
        for (i, b) in Self.bands.enumerated() {
            let q = CGPoint(x: x(v(b.0), W), y: y(v(b.1), H))
            c.fill(Path(ellipseIn: CGRect(x: q.x - 6, y: q.y - 6, width: 12, height: 12)), with: .color(grab == i ? Look.now : Look.text))
        }
    }
    private func drag(_ d: DragGesture.Value, _ s: CGSize) {
        func far(_ i: Int) -> CGFloat {
            hypot(x(v(Self.bands[i].0), s.width) - d.startLocation.x, y(v(Self.bands[i].1), s.height) - d.startLocation.y)
        }
        if grab == nil { grab = Self.bands.indices.min { far($0) < far($1) } }
        guard hypot(d.translation.width, d.translation.height) > 2, let k = grab else { return }
        set(Self.bands[k].0, 20 * pow(1000.0, Double(min(1, max(0, d.location.x / s.width)))))
        set(Self.bands[k].1, min(18, max(-18, (s.height / 2 - d.location.y) / (s.height / 2) * 20)))
    }
}

/// The four bands of the Multipressor: the spectrum behind, how far each is turned down, and what can be dragged.
struct BandDisplay: View {
    @Environment(AppModel.self) private var app
    var slot: EffectSlot, track: ID, set: (String, Double) -> Void
    private enum Grab: Equatable {
        case split(Int)
        case level(Int)
    }
    @State private var grab: Grab?
    @State private var from = 0.0
    private func v(_ i: String) -> Double { slot.params[i] ?? Double(EffectKind.find("multipressor")!.specs.first { $0.id == i }!.def) }
    private func x(_ f: Double, _ W: CGFloat) -> CGFloat { log(f / 20) / log(1000) * W }
    private var splits: [Double] { [v("x1"), v("x2"), v("x3")] }
    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1 / 20, paused: !app.playing)) { _ in
                let down = app.playing ? app.engine.currentPlan()?.effect(track, slot.id)?.reductions.map { Double($0.value) } ?? [] : []
                Canvas { c, s in draw(&c, s, down) }.background { SpectrumShape(track: track) }
            }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { drag($0, g.size) }.onEnded { _ in grab = nil })
        }.help("Drag a line to move where bands meet, or a band up and down for its gain").background(
            Look.well, in: RoundedRectangle(cornerRadius: 6)
        ).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Look.line))
            .accessibilityLabel("Bands")
    }
    private func draw(_ c: inout GraphicsContext, _ s: CGSize, _ down: [Double]) {
        let e = [0] + splits.map { x($0, s.width) } + [s.width]
        let mid = s.height / 2
        c.fill(Path(CGRect(x: 0, y: mid, width: s.width, height: 1)), with: .color(.primary.opacity(0.2)))
        for i in 0..<4 {
            // Where the band sits now: its gain, minus what it's turned down by.
            let gain = v("g\(i + 1)")
            let now = gain + (down.count == 4 ? down[i] : 0)
            func y(_ d: Double) -> CGFloat { min(s.height - 1, max(1, mid - d / 24 * s.height)) }
            let box = CGRect(x: e[i] + 1, y: min(y(gain), y(now)), width: max(0, e[i + 1] - e[i] - 2), height: abs(y(gain) - y(now)))
            c.fill(Path(box), with: .color(.orange.opacity(0.35)))
            c.fill(Path(CGRect(x: box.minX, y: y(gain) - 1, width: box.width, height: 2)), with: .color(.accentColor))
        }
        for i in 1...3 { c.fill(Path(CGRect(x: e[i] - 0.75, y: 0, width: 1.5, height: s.height)), with: .color(Look.text.opacity(0.6))) }
    }
    private func drag(_ d: DragGesture.Value, _ s: CGSize) {
        if grab == nil {
            let e = splits.map { x($0, s.width) }
            if let i = e.indices.min(by: { abs(e[$0] - d.startLocation.x) < abs(e[$1] - d.startLocation.x) }),
                abs(e[i] - d.startLocation.x) < 7
            {
                grab = .split(i)
            } else {
                let i = e.filter { $0 < d.startLocation.x }.count
                grab = .level(i)
                from = v("g\(i + 1)")
            }
        }
        guard hypot(d.translation.width, d.translation.height) > 2, let k = grab else { return }
        switch k {
        case .split(let i):
            let sp = EffectKind.find("multipressor")!.specs[i]
            var f = 20 * pow(1000.0, Double(min(1, max(0, d.location.x / s.width))))
            // Bands never pass each other.
            if i > 0 { f = max(f, splits[i - 1] * 1.25) }
            if i < 2 { f = min(f, splits[i + 1] / 1.25) }
            set("x\(i + 1)", min(Double(sp.max), max(Double(sp.min), f)))
        case .level(let i): set("g\(i + 1)", min(12, max(-12, from - d.translation.height / s.height * 24)))
        }
    }
}

// MARK: Audio

struct ClipSettings: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let clips = app.part?.clips ?? []
        let clip = clips.first { $0.id == app.clipID } ?? clips.first
        if let t = app.track {
            SwiftUI.Section("Input") {
                Picker(
                    "Channel",
                    selection: Binding(
                        get: { t.stereoInput ? t.input + 100 : t.input },
                        set: { v in
                            app.editTrack {
                                $0.input = v % 100
                                $0.stereoInput = v >= 100
                            }
                        })
                ) {
                    ForEach(0..<max(1, app.engine.inputChannels), id: \.self) { i in
                        Text("Input \(i + 1)").tag(i)
                        if i + 1 < app.engine.inputChannels { Text("Inputs \(i + 1) and \(i + 2)").tag(i + 100) }
                    }
                }
                Toggle("Input Monitoring", isOn: Binding(get: { t.monitor }, set: { _ in app.toggleMonitor() })).help(
                    "Hear yourself through this track’s effects while you record. Use headphones"
                )
                Toggle("Count-In", isOn: Bindable(app).countIn)
                BeatWhileRecording()
            }.id(Side.part)
        }
        if let c = clip {
            let more = app.alongside.filter { app.song.clip(in: $0) != nil }.count
            SwiftUI.Section(more > 0 ? "Audio: \(more + 1) Recordings" : "Audio") {
                Slide(name: "Gain", value: c.gain, range: -24...18, reset: 0, text: dB(c.gain)) { v in change(c, "gain") { $0.gain = v } }
                Picker("Time Stretch", selection: Binding(get: { c.stretch }, set: { v in change(c) { $0.stretch = v } })) {
                    Text("Voice").tag(AudioClip.Stretch.voice)
                    Text("Instrument").tag(AudioClip.Stretch.instrument)
                    Text("Tape (Pitch Follows Speed)").tag(AudioClip.Stretch.tape)
                    Text("Off").tag(AudioClip.Stretch.off)
                }
                Toggle(
                    "Quantize Audio",
                    isOn: Binding(
                        get: { c.useFeel },
                        set: { v in
                            change(c) {
                                $0.useFeel = v
                                if v, $0.stretch == .off { $0.stretch = .instrument }
                            }
                        })
                ).help("Moves each word or strum to the track’s groove")
                Slide(name: "Fade In", value: c.fadeIn, range: 0...4, reset: 0.005, text: String(format: "%.2f s", c.fadeIn)) { v in
                    change(c, "fi") { $0.fadeIn = v }
                }
                Slide(name: "Fade Out", value: c.fadeOut, range: 0...4, reset: 0.01, text: String(format: "%.2f s", c.fadeOut)) { v in
                    change(c, "fo") { $0.fadeOut = v }
                }
                LabeledContent("Start Beat") {
                    Field(value: Notation.short(c.start + 1), width: 60) { t in
                        guard let v = number(t), v >= 1 else { return false }
                        change(c, alone: true) { $0.start = v - 1 }
                        return true
                    }
                }
                LabeledContent("Original Tempo") {
                    Field(value: String(format: "%g", c.tempo), width: 60) { t in
                        guard let v = number(t), (20...300).contains(v) else { return false }
                        app.asOne("Original Tempo") {
                            change(c, alone: true) { $0.madeAt(v) }
                            if let s = app.sectionID { app.edit(label: "Original Tempo") { $0.refit(s, by: v / c.tempo) } }
                        }
                        return true
                    }
                }
                HStack {
                    Button("Find Tempo") { app.findTempo(c.id, follow: false) }.help(
                        "Listens for the beat in this recording, so it plays in time with the song")
                    Button("Song Follows This") { app.findTempo(c.id, follow: true) }.help(
                        "Finds how fast this was played and sets the song to it, from here on")
                }.disabled(app.finishing != nil)
                if let u = app.useID, app.song.clip(in: u)?.id == c.id {
                    Button("Line Up with Song") { app.lineUp(u) }.help(
                        "Find the sample’s tempo and move it so its bars fall on the bars here"
                    ).disabled(app.finishing != nil)
                }
                Button("Slice to Instrument") {
                    if let t = c.heard.first?.take, let f = app.song.files.first(where: { $0.id == t.file }) {
                        app.sampler(f, chop: true, offset: max(0, t.offset), length: c.length * 60 / c.tempo)
                    }
                }
                Button("Delete Recording", role: .destructive) { app.editPart { p, _ in p.clips.removeAll { $0.id == c.id } } }
            }
            if c.stretch == .voice, c.takes.count > 1 {
                SwiftUI.Section {
                    LabeledContent("\(c.takes.count) Takes") {
                        Button("Choose Best Lines") { app.bestLines() }.disabled(app.finishing != nil || app.recording != nil)
                    }.help("Takes every line from the take that sang it best, and cuts only where nobody sings")
                }
            }
            if c.stretch == .voice { SungSection(clip: c) }
            RepairSection(clip: c) { k, f in change(c, k, f) }
            let u = c.tuning
            SwiftUI.Section {
                Toggle(
                    "Pitch Correction",
                    isOn: Binding(
                        // Notes moved by hand need it running, but that corrects nothing else.
                        get: { u.on && u.strength > 0.004 },
                        set: { v in
                            change(c) {
                                // Switched off, notes that were moved by hand stay where they were put.
                                if !v, !$0.tuning.edits.isEmpty { $0.tuning.strength = 0 } else { $0.tuning.turn(v) }
                                if v, $0.stretch == .off { $0.stretch = .voice }
                            }
                        }))
                if !u.edits.isEmpty {
                    LabeledContent("\(u.edits.count) Note\(u.edits.count == 1 ? "" : "s") Moved by Hand") {
                        Button("Reset") { change(c) { $0.tuning.edits = [] } }
                    }
                }
                if u.on, u.strength > 0.004 {
                    Picker("Tune To", selection: Binding(get: { u.target }, set: { v in change(c) { $0.tuning.target = v } })) {
                        Text("Scale").tag(PitchCorrection.Target.key)
                        Text("Chords").tag(PitchCorrection.Target.chords)
                        Text("Chromatic").tag(PitchCorrection.Target.chromatic)
                    }
                    Slide(name: "Amount", value: u.strength, range: 0...1, reset: 0.8, text: "\(Int((u.strength * 100).rounded()))%") { v in
                        change(c, "ta") { $0.tuning.strength = v }
                    }
                    Slide(
                        name: "Retune Speed", value: u.glide, range: 0...300, reset: 60, text: "\(Int(u.glide)) ms",
                        help: "How quickly a note is pulled in tune. 0 ms is the hard-tuned effect."
                    ) { v in change(c, "tg") { $0.tuning.glide = v } }
                    Slide(
                        name: "Transpose", value: u.transpose, range: -12...12, reset: 0,
                        text: u.transpose == 0 ? "0" : String(format: "%+.0f semitones", u.transpose), neutral: 0
                    ) { v in change(c, "tt") { $0.tuning.transpose = v.rounded() } }
                    Slide(
                        name: "Formant", value: u.formant, range: -6...6, reset: 0,
                        text: abs(u.formant) < 0.05 ? "0" : String(format: "%+.1f", u.formant), neutral: 0,
                        help: "Makes the voice deeper or brighter without changing the notes."
                    ) { v in change(c, "tf") { $0.tuning.formant = v } }
                    Slide(
                        name: "Vibrato", value: u.vibrato, range: 0...2, reset: 1, text: "\(Int((u.vibrato * 100).rounded()))%",
                        help: "How much of your natural vibrato is kept."
                    ) { v in change(c, "tv") { $0.tuning.vibrato = v } }
                }
            }
            if c.stretch == .voice {
                HarmonySection(clip: c) { k, f in change(c, k, f) }
                TimingSection(clip: c) { k, f in change(c, k, f) }
            }
            if c.stretch == .voice, let t = app.track, app.song.regions(on: t.id).count > 1 {
                SwiftUI.Section {
                    Button("Apply to All Recordings on This Track") { app.spreadVoice(c.id, on: t.id) }.help(
                        "Pitch correction, noise reduction and repairs of this recording for all others on the track, and for the next ones"
                    )
                }
            }
            if c.useFeel { PartSettings() }
        }
    }
    private func change(_ c: AudioClip, _ key: String? = nil, alone: Bool = false, _ f: @escaping (inout AudioClip) -> Void) {
        if !alone, !app.alongside.isEmpty, app.useID.flatMap({ app.song.clip(in: $0) })?.id == c.id {
            return app.editClips(key.map { "clip" + $0 }, f)
        }
        app.editPart(nil, key.map { "clip" + $0 }) { p, _ in if let i = p.clips.firstIndex(where: { $0.id == c.id }) { f(&p.clips[i]) } }
    }
}

/// Sixteen steps to draw across, for the step gate.
struct StepBars: View {
    var slot: EffectSlot, set: (String, Double) -> Void
    private static let start = Dictionary(uniqueKeysWithValues: EffectKind.find("steps")!.specs.map { ($0.id, Double($0.def)) })
    private func v(_ i: Int) -> Double { slot.params["s\(i + 1)"] ?? Self.start["s\(i + 1)"] ?? 0 }
    var body: some View {
        GeometryReader { g in
            Canvas { c, s in
                let w = s.width / 16
                for i in 0..<16 {
                    let r = CGRect(x: CGFloat(i) * w + 1, y: 0, width: w - 2, height: s.height)
                    c.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(.primary.opacity(i % 4 == 0 ? 0.12 : 0.07)))
                    let h = s.height * v(i)
                    c.fill(
                        Path(roundedRect: CGRect(x: r.minX, y: s.height - h, width: r.width, height: h), cornerRadius: 3),
                        with: .color(.accentColor))
                }
            }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { d in
                    let i = min(15, max(0, Int(d.location.x / g.size.width * 16)))
                    let y = 1 - d.location.y / g.size.height
                    // A click switches a step on or off, a drag draws.
                    let still = hypot(d.translation.width, d.translation.height) < 3
                    if still, d.location == d.startLocation {
                        set("s\(i + 1)", v(i) > 0.5 ? 0 : 1)
                    } else if !still {
                        set("s\(i + 1)", min(1, max(0, y > 0.94 ? 1 : y < 0.06 ? 0 : y)))
                    }
                })
        }.help("Click a step to switch it, or drag across to draw").accessibilityLabel("Steps")
    }
}
