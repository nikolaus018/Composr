import SwiftUI
import AppKit
import ComposrCore
import ComposrEngine

/// System colours under short names. Everything follows light, dark and the user's accent colour.
enum Look {
    static let desk = Color(nsColor: .windowBackgroundColor), panel = Color(nsColor: .controlBackgroundColor), well = Color(nsColor: .textBackgroundColor)
    static let line = Color(nsColor: .separatorColor), text = Color.primary, dim = Color.secondary
    static let now = Color.accentColor, head = Color.primary
    static let hues: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .mint, .red, .brown]
    static let hueNames = ["Blue", "Green", "Orange", "Purple", "Pink", "Teal", "Indigo", "Mint", "Red", "Brown"]
    static func hue(_ i: Int) -> Color { hues[mod(i, hues.count)] }
}

struct Plain: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle()) } }


/// A slider row for forms and popovers.
struct Slide: View {
    var name: String, value: Double, range: ClosedRange<Double>, reset: Double, text: String, neutral: Double? = nil, help: String = "", over: (track: ID, target: String)? = nil, learn: String? = nil, set: (Double) -> Void
    @Environment(AppModel.self) private var app
    var body: some View {
        let auto = over.map { o in app.section?.parts[o.track]?.automation.contains { $0.target == o.target } == true } ?? false
        VStack(alignment: .leading, spacing: 2) { LabeledContent { Text(text).monospacedDigit().foregroundStyle(.secondary) } label: { HStack(spacing: 5) { Text(name); if auto, let o = over { Button("Automated", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { app.automate(o.target, o.track) }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.caption).help("This is automated. Click to see the curve.") } } }; Slider(value: Binding(get: { value }, set: set), in: range, neutralValue: neutral) { Text(name) }.labelsHidden().controlSize(.small) }.help(help)
            .contextMenu { Button("Reset to Default") { set(reset) }; if let o = over { Button("Automate…") { app.automate(o.target, o.track) } }; if let k = learn { Divider(); Button("Assign MIDI Controller…") { app.learn = k }; if app.controllers.values.contains(k) { Button("Remove MIDI Assignment") { app.controllers = app.controllers.filter { $0.value != k } } } } }
            .simultaneousGesture(TapGesture(count: 2).onEnded { set(reset) }).accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(text).accessibilityAdjustableAction { set(min(range.upperBound, max(range.lowerBound, value + ($0 == .increment ? 0.05 : -0.05) * (range.upperBound - range.lowerBound)))) }
    }
}
/// A text field that commits on Return or when focus leaves, and puts the old value back if the new one makes no sense.
struct Field: View {
    var prompt: String, value: String, width: CGFloat?, big: Bool, small: Bool, first: Bool, ok: (String) -> Bool, done: (() -> Void)?
    @State private var draft: String
    @FocusState private var focus: Bool
    init(prompt: String = "", value: String, width: CGFloat? = nil, big: Bool = false, small: Bool = false, first: Bool = false, done: (() -> Void)? = nil, ok: @escaping (String) -> Bool) { self.done = done; self.small = small; self.first = first; self.prompt = prompt; self.value = value; self.width = width; self.big = big; self.ok = ok; _draft = State(initialValue: value) }
    var body: some View {
        TextField(prompt, text: $draft, prompt: Text(prompt)).textFieldStyle(.roundedBorder).controlSize(big ? .large : small ? .mini : .regular).labelsHidden().focused($focus).frame(width: width)
            .onAppear { draft = value; if first { DispatchQueue.main.async { focus = true } } }.onChange(of: value) { if !focus { draft = value } }.onSubmit { if draft != value, !ok(draft) { NSSound.beep() } else { NSApp.keyWindow?.makeFirstResponder(nil); done?() } }
            .onChange(of: focus) { if !focus, draft != value, !ok(draft) { draft = value } }.onExitCommand { if draft == value, let done { done(); return }; draft = value; NSApp.keyWindow?.makeFirstResponder(nil) }
    }
}
struct Meter: View {
    var strip: Strip?, height: CGFloat? = nil, horizontal = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 24)) { t in
            Canvas { g, s in
                let v = Peaks.shared.read(strip, t.date)
                func y(_ p: Float) -> CGFloat { CGFloat(max(0, min(1, (20 * log10(max(p, 1e-5)) + 54) / 57))) }
                for (i, p) in [v.0, v.1].enumerated() { let q = y(p), w = (s.width - 1) / 2, r = CGRect(x: CGFloat(i) * (w + 1), y: 0, width: w, height: s.height); g.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(.primary.opacity(0.1))); g.fill(Path(roundedRect: CGRect(x: r.minX, y: s.height * (1 - q), width: w, height: s.height * q), cornerRadius: 1), with: .color(p > 0.98 ? .red : q > 0.86 ? .yellow : .green)) }
            }
        }.accessibilityHidden(true)
    }
}
/// Turns the engine's raw peaks into falling meter readings, once per strip per moment.
@MainActor final class Peaks {
    static let shared = Peaks()
    private var v: [ObjectIdentifier: (Float, Float, Date)] = [:], tops: [ObjectIdentifier: Float] = [:]
    /// The highest peak since the last reset.
    func top(_ s: Strip?) -> Float { s.flatMap { tops[ObjectIdentifier($0)] } ?? 0 }
    func reset() { tops = [:] }
    func read(_ s: Strip?, _ now: Date) -> (Float, Float) {
        guard let s else { return (0, 0) }
        let k = ObjectIdentifier(s), o = v[k] ?? (0, 0, .distantPast), dt = now.timeIntervalSince(o.2)
        if dt < 0.01 { return (o.0, o.1) }
        // Just came into view: whatever peaked while nobody was looking is old news.
        if dt > 1 { _ = s.peakL.take(); _ = s.peakR.take(); v[k] = (0, 0, now); return (0, 0) }
        let f = Float(pow(0.05, min(1, dt))), n = (max(s.peakL.take(), o.0 * f), max(s.peakR.take(), o.1 * f)); v[k] = (n.0, n.1, now); tops[k] = max(tops[k] ?? 0, n.0, n.1)
        if v.count > 300 { v = v.filter { now.timeIntervalSince($0.value.2) < 5 }; tops = tops.filter { v[$0.key] != nil } }
        return n
    }
}
/// Flows children left to right, wrapping.
struct Wrap: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { let r = place(p.width ?? 1000, s); return CGSize(width: min(p.width ?? r.w, r.w), height: r.h) }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) { let r = place(b.width, s); for (v, q) in zip(s, r.at) { v.place(at: CGPoint(x: b.minX + q.x, y: b.minY + q.y), proposal: ProposedViewSize(width: b.width, height: nil)) } }
    private func place(_ w: CGFloat, _ s: Subviews) -> (at: [CGPoint], w: CGFloat, h: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, o: [CGPoint] = [], mx: CGFloat = 0
        for v in s { let z = v.sizeThatFits(ProposedViewSize(width: w, height: nil)); if x > 0, x + z.width > w + 0.5 { x = 0; y += row + spacing; row = 0 }; o.append(CGPoint(x: x, y: y)); x += z.width + spacing; row = max(row, z.height); mx = max(mx, x - spacing) }
        return (o, mx, y + row)
    }
}

/// A typed number, with a point or a comma.
func number(_ t: String) -> Double? { Double(t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
/// Decibels with a sign, except at zero.
func dB(_ v: Double) -> String { abs(v) < 0.05 ? "0.0 dB" : String(format: "%+.1f dB", v) }

/// A click felt on the trackpad when something snaps into place.
@MainActor func haptic(_ p: NSHapticFeedbackManager.FeedbackPattern = .alignment) { NSHapticFeedbackManager.defaultPerformer.perform(p, performanceTime: .now) }
