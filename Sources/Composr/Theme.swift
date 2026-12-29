import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// System colours under short names. Everything follows light, dark and the user's accent colour.
enum Look {
    static let desk = Color(nsColor: .windowBackgroundColor), panel = Color(nsColor: .controlBackgroundColor),
        well = Color(nsColor: .textBackgroundColor)
    static let line = Color(nsColor: .separatorColor), text = Color.primary, dim = Color.secondary
    static let now = Color.accentColor, head = Color.primary
    /// A toolbar button whose panel is open: grey, as in Logic, so the toolbar keeps to one color.
    static let lit = Color.gray
    /// The margin of every sheet, the same as a grouped form’s, so titles, rows and buttons share one edge.
    static let edge: CGFloat = 20
    /// Behind popovers. They hang over the tracks, and a thinner material lets their colors shine through what's written on it.
    static let over = Material.ultraThick
    /// How the inspector slides, measured. Everything that opens and closes beside the song moves like it, so nothing arrives before the rest.
    @MainActor static var slide: Animation? { still ? nil : .easeInOut(duration: 0.25) }
    /// Reduce Motion is on in System Settings: things are there at once instead of sliding in.
    @MainActor static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static let hues: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .mint, .yellow, .brown]
    static let hueNames = ["Blue", "Green", "Orange", "Purple", "Pink", "Teal", "Indigo", "Mint", "Yellow", "Brown"]
    static func hue(_ i: Int) -> Color { hues[mod(i, hues.count)] }
    /// Writing on a color: black on the bright ones when they're at full strength, whatever the appearance.
    static func ink(_ i: Int, strong: Bool) -> NSColor {
        strong ? [1, 2, 5, 7, 8].contains(mod(i, hues.count)) ? .black : .white : .labelColor
    }
}

struct Plain: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle()) }
}

/// A slider row for forms and popovers.
struct Slide: View {
    var name: String, value: Double, range: ClosedRange<Double>, reset: Double, text: String, neutral: Double? = nil, help: String = "",
        over: (track: ID, target: String)? = nil, learn: String? = nil, say: ((Double) -> String)? = nil, set: (Double) -> Void
    @Environment(AppModel.self) private var app
    var body: some View {
        if let o = over { Following(track: o.track, target: o.target) { n in row(n) } } else { row(nil) }
    }
    /// What automation says, on this slider's own scale and in its own words.
    private func place(_ n: Double) -> (Double, String?) {
        let t = over?.target ?? ""
        if t == "volume" { return (Fader.pos(n * 72 - 60), n < 0.008 ? "−∞" : dB(n * 72 - 60)) }
        if t == "pan" {
            let p = n * 2 - 1
            return (p, abs(p) < 0.02 ? "Center" : "\(Int((abs(p) * 100).rounded())) \(p < 0 ? "Left" : "Right")")
        }
        if t.hasPrefix("send.") { return (Send.percent(n * 66 - 60) / 100, Send.text(n * 66 - 60)) }
        return (n, say?(n))
    }
    @ViewBuilder private func row(_ n: Double?) -> some View {
        let now = n.map(place)
        let value = now?.0 ?? value
        let text = signed(now?.1 ?? text)
        let auto = over.map { o in app.automation(o.track).contains { $0.target == o.target } } ?? false
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent {
                Text(text).monospacedDigit().foregroundStyle(.secondary)
            } label: {
                HStack(spacing: 5) {
                    Text(name)
                    if auto, let o = over {
                        Button("Automated", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                            app.automate(o.target, o.track)
                        }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.caption).help("This is automated. Click to see the curve")
                    }
                }
            }
            Slider(value: Binding(get: { value }, set: set), in: range, neutralValue: neutral) { Text(name) }.labelsHidden().controlSize(
                .small)
        }.help(help)
            .contextMenu {
                Button("Reset to Default") { set(reset) }
                if let o = over { Button("Automate…") { app.automate(o.target, o.track) } }
                if let k = learn {
                    Divider()
                    Button("Assign MIDI Controller…") { app.learn = k }
                    if app.controllers.values.contains(k) {
                        Button("Remove MIDI Assignment") { app.controllers = app.controllers.filter { $0.value != k } }
                    }
                }
            }
            .resets { set(reset) }.accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(text)
            .accessibilityAdjustableAction {
                set(
                    min(
                        range.upperBound,
                        max(range.lowerBound, value + ($0 == .increment ? 0.05 : -0.05) * (range.upperBound - range.lowerBound))))
            }
    }
}
extension View {
    /// A double-click puts it back, on every slider and fader.
    func resets(_ f: @escaping () -> Void) -> some View { simultaneousGesture(TapGesture(count: 2).onEnded(f)) }
}
/// Takes the cursor out of a text field, so Space plays again. On Return the field takes it back once it's done with the key, so this comes after that.
@MainActor func letGoOfText() {
    guard let w = NSApp.keyWindow else { return }
    let field = w.firstResponder
    w.makeFirstResponder(nil)
    DispatchQueue.main.async { [weak w, weak field] in
        if let w, let f = w.firstResponder, f === field || f is NSTextView { w.makeFirstResponder(nil) }
    }
}
/// A text field that commits on Return or when focus leaves, and puts the old value back if the new one makes no sense.
struct Field: View {
    var prompt: String, value: String, width: CGFloat?, big: Bool, small: Bool, first: Bool, plain: Bool, ok: (String) -> Bool,
        done: (() -> Void)?
    @State private var draft: String
    @FocusState private var focus: Bool
    init(
        prompt: String = "", value: String, width: CGFloat? = nil, big: Bool = false, small: Bool = false, first: Bool = false,
        plain: Bool = false, done: (() -> Void)? = nil, ok: @escaping (String) -> Bool
    ) {
        self.done = done
        self.small = small
        self.first = first
        self.plain = plain
        self.prompt = prompt
        self.value = value
        self.width = width
        self.big = big
        self.ok = ok
        _draft = State(initialValue: value)
    }
    var body: some View {
        Group {
            // In a table the text stands by itself, as in the Finder.
            if plain {
                TextField(prompt, text: $draft, prompt: Text(prompt)).textFieldStyle(.plain)
            } else {
                TextField(prompt, text: $draft, prompt: Text(prompt)).textFieldStyle(.roundedBorder)
            }
        }.controlSize(big ? .large : small ? .mini : .regular).labelsHidden().focused($focus).frame(width: width)
            .onAppear {
                draft = value
                if first { DispatchQueue.main.async { focus = true } }
            }.onChange(of: value) { if !focus { draft = value } }.onSubmit {
                if draft != value, !ok(draft) {
                    beep()
                } else {
                    letGoOfText()
                    done?()
                }
            }
            .onChange(of: focus) { if !focus, draft != value, !ok(draft) { draft = value } }.onExitCommand {
                if draft == value, let done {
                    done()
                    return
                }
                draft = value
                letGoOfText()
            }
    }
}
/// The system's search field, for where there's no toolbar or sidebar to put one in: with its symbol, its round ends and the button that clears it.
struct SearchBox: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    /// Takes the keyboard as soon as it's on screen.
    var first = false
    var done: (() -> Void)?
    final class Box: NSSearchField {
        var first = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if first, let w = window { DispatchQueue.main.async { [weak self] in w.makeFirstResponder(self) } }
        }
    }
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchBox
        init(_ p: SearchBox) { parent = p }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSSearchField { parent.text = f.stringValue } }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            guard s == #selector(NSResponder.insertNewline(_:)), let done = parent.done else { return false }
            done()
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Box {
        let f = Box()
        f.first = first
        f.delegate = context.coordinator
        f.placeholderString = prompt
        f.setAccessibilityLabel(prompt)
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return f
    }
    func updateNSView(_ f: Box, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }
}
/// Two bars beside a fader, on the scale printed between them. Made of plain layers: drawn as a picture 24 times a second, ten channels kept a third of a processor core busy.
struct Meter: NSViewRepresentable {
    @Environment(AppModel.self) private var app
    var strip: Strip?
    func makeNSView(context: Context) -> MeterView { MeterView() }
    func updateNSView(_ v: MeterView, context: Context) {
        v.strip = strip
        v.running = app.audible
    }
}
final class MeterView: NSView {
    var strip: Strip?
    var running = false {
        didSet {
            if running != oldValue { MeterView.wake() }
            look()
        }
    }
    private let tracks = [CALayer(), CALayer()], bars = [CALayer(), CALayer()]
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for l in tracks + bars {
            l.cornerRadius = 1
            l.actions = ["position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(l)
        }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        look()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        look()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { MeterView.all.add(self) } else { MeterView.all.remove(self) }
        MeterView.wake()
    }
    /// How high a level reaches, from 0 to 1: the same as the fader standing at that level.
    static func height(_ peak: Float) -> CGFloat { peak < 0.001 ? 0 : CGFloat(min(1, Fader.pos(Double(20 * log10(peak))))) }
    private func look() {
        let v = Peaks.shared.read(strip, Date())
        let w = max(1, (bounds.width - 1) / 2)
        let room = max(0, bounds.height - 24)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (i, p) in [v.0, v.1].enumerated() {
                let x = CGFloat(i) * (w + 1)
                let h = Self.height(p) * room
                tracks[i].frame = CGRect(x: x, y: 12, width: w, height: room)
                tracks[i].backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
                bars[i].isHidden = h < 0.5
                bars[i].frame = CGRect(x: x, y: 12, width: w, height: h)
                bars[i].backgroundColor = (p > 0.98 ? NSColor.systemRed : p > 0.56 ? .systemYellow : .systemGreen).cgColor
            }
        }
    }
    // One clock for all of them, and only while there's something to hear.
    private static let all = NSHashTable<MeterView>.weakObjects()
    private static var clock: Timer?, ticks = 0
    private static func wake() {
        let on = all.allObjects.contains(where: \.running)
        if on, clock == nil {
            let t = Timer(timeInterval: 1.0 / 24, repeats: true) { _ in
                MainActor.assumeIsolated {
                    for v in all.allObjects where v.running { v.look() }
                    ticks += 1
                    if ticks % 5 == 0 { Peaks.shared.show() }
                }
            }
            RunLoop.main.add(t, forMode: .common)
            clock = t
        } else if !on {
            clock?.invalidate()
            clock = nil
        }
    }
}
/// Turns the engine's raw peaks into falling meter readings, once per strip per moment.
@MainActor @Observable final class Peaks {
    static let shared = Peaks()
    @ObservationIgnored private var v: [ObjectIdentifier: (Float, Float, Date)] = [:]
    @ObservationIgnored private var tops: [ObjectIdentifier: Float] = [:]
    /// The peak readings as they're shown. They only change when a new peak is reached, so nothing is drawn again before that.
    private(set) var shown: [ObjectIdentifier: Float] = [:]
    func show() {
        let t = tops.mapValues { (200 * log10(max($0, 1e-6))).rounded() / 10 }
        if t != shown { shown = t }
    }
    /// The highest peak since the last reset, in dB.
    func top(_ s: Strip?) -> Float { s.flatMap { shown[ObjectIdentifier($0)] } ?? -120 }
    func reset() {
        tops = [:]
        show()
    }
    func read(_ s: Strip?, _ now: Date) -> (Float, Float) {
        guard let s else { return (0, 0) }
        let k = ObjectIdentifier(s)
        let o = v[k] ?? (0, 0, .distantPast)
        let dt = now.timeIntervalSince(o.2)
        if dt < 0.01 { return (o.0, o.1) }
        // Just came into view: whatever peaked while nobody was looking is old news.
        if dt > 1 {
            _ = s.peakL.take()
            _ = s.peakR.take()
            v[k] = (0, 0, now)
            return (0, 0)
        }
        let f = Float(pow(0.05, min(1, dt)))
        let n = (max(s.peakL.take(), o.0 * f), max(s.peakR.take(), o.1 * f))
        v[k] = (n.0, n.1, now)
        tops[k] = max(tops[k] ?? 0, n.0, n.1)
        if v.count > 300 {
            v = v.filter { now.timeIntervalSince($0.value.2) < 5 }
            tops = tops.filter { v[$0.key] != nil }
        }
        return n
    }
}
/// Flows children left to right, wrapping.
struct Wrap: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
        let r = place(p.width ?? 1000, s)
        return CGSize(width: min(p.width ?? r.w, r.w), height: r.h)
    }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
        let r = place(b.width, s)
        for (v, q) in zip(s, r.at) {
            v.place(at: CGPoint(x: b.minX + q.x, y: b.minY + q.y), proposal: ProposedViewSize(width: b.width, height: nil))
        }
    }
    private func place(_ w: CGFloat, _ s: Subviews) -> (at: [CGPoint], w: CGFloat, h: CGFloat) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var row: CGFloat = 0
        var o: [CGPoint] = []
        var mx: CGFloat = 0
        for v in s {
            let z = v.sizeThatFits(ProposedViewSize(width: w, height: nil))
            if x > 0, x + z.width > w + 0.5 {
                x = 0
                y += row + spacing
                row = 0
            }
            o.append(CGPoint(x: x, y: y))
            x += z.width + spacing
            row = max(row, z.height)
            mx = max(mx, x - spacing)
        }
        return (o, mx, y + row)
    }
}

/// A typed number, with a point or a comma.
func number(_ t: String) -> Double? { Double(t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
/// Decibels with a sign, except at zero.
func dB(_ v: Double) -> String { abs(v) < 0.05 ? "0.0 dB" : String(format: "%+.1f dB", v).replacingOccurrences(of: "-", with: "\u{2212}") }
/// Names of notes and keys as they're printed: E♭ and F♯, not Eb and F#.
func noteName(_ p: Int, flats: Bool = false) -> String { printed(Pitch.name(p, flats: flats)) }
func printed(_ s: String) -> String {
    s.replacingOccurrences(of: "([A-G])b(?![a-z])", with: "$1\u{266D}", options: .regularExpression).replacingOccurrences(
        of: "([A-G])#", with: "$1\u{266F}", options: .regularExpression)
}
/// Numbers with a real minus sign, as wide as the plus: "\u{2212}2.0 dB". A hyphen inside a word stays one.
func signed(_ s: String) -> String { s.replacingOccurrences(of: "(^|[ (,])-(?=[0-9])", with: "$1\u{2212}", options: .regularExpression) }
/// Sentences from the engine are written for the AI too, with plain apostrophes. On screen they’re printed ones.
func curled(_ s: String) -> String { s.replacingOccurrences(of: "'", with: "\u{2019}") }
/// Labels of controls in capitals, as on every other Mac: "Low cut" is Low Cut.
func titled(_ s: String) -> String {
    let small: Set<String> = ["to", "of", "the", "and", "in", "on", "by"]
    return s.split(separator: " ").enumerated().map { i, w in
        let w = w == "freq" ? "frequency" : String(w)
        return i > 0 && small.contains(w) ? w : w.prefix(1).uppercased() + w.dropFirst()
    }.joined(separator: " ")
}

/// A click felt on the trackpad when something snaps into place.
@MainActor func haptic(_ p: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
    NSHapticFeedbackManager.defaultPerformer.perform(p, performanceTime: .now)
}

/// Says how something works the first few times it's seen. After that it's in the way, and the help tag still has it.
struct Hint: View {
    var text: String, key: String?
    @State private var shows = true
    /// Without a key it's no hint but something to know, and always there.
    init(_ t: String, key: String?) {
        text = t
        self.key = key.map { "hint." + $0 }
    }
    var body: some View {
        Text(shows || key == nil ? text : " ").help(text).onAppear {
            guard let key else { return }
            let n = UserDefaults.standard.integer(forKey: key)
            shows = n < 5
            if shows { UserDefaults.standard.set(n + 1, forKey: key) }
        }
    }
}

/// Only the picture, but as high as a button with words, so the two can stand side by side.
struct EvenIcon: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View {
        ZStack {
            Text(" ").accessibilityHidden(true)
            c.icon
        }.accessibilityLabel { _ in c.title }
    }
}
