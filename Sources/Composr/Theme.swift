import SwiftUI
import ComposrCore
import ComposrEngine

/// The look: quiet slate surfaces so the tracks' own colours carry the meaning, and one warm light for "now".
enum Look {
    static let desk = Color(red: 0.098, green: 0.106, blue: 0.125), panel = Color(red: 0.137, green: 0.149, blue: 0.173), raised = Color(red: 0.184, green: 0.200, blue: 0.231), well = Color(red: 0.075, green: 0.082, blue: 0.098)
    static let line = Color.white.opacity(0.075), text = Color(red: 0.925, green: 0.933, blue: 0.949), dim = Color(red: 0.62, green: 0.65, blue: 0.71), faint = Color(red: 0.42, green: 0.45, blue: 0.51)
    static let now = Color(red: 1, green: 0.76, blue: 0.42), rec = Color(red: 0.95, green: 0.36, blue: 0.36)
    static let hues: [Color] = [(0.96, 0.55, 0.44), (0.42, 0.72, 0.95), (0.55, 0.83, 0.56), (0.80, 0.62, 0.95), (0.97, 0.78, 0.42), (0.36, 0.82, 0.78), (0.95, 0.56, 0.75), (0.66, 0.75, 0.38), (0.56, 0.62, 0.95), (0.74, 0.70, 0.64)].map { Color(red: $0.0, green: $0.1, blue: $0.2) }
    static func hue(_ i: Int) -> Color { hues[mod(i, hues.count)] }
    static let radius: CGFloat = 9
}
extension Text {
    func label() -> some View { font(.system(size: 11, weight: .medium)).foregroundStyle(Look.dim) }
    func heading() -> some View { font(.system(size: 13, weight: .semibold)).foregroundStyle(Look.text) }
    func readout() -> some View { font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Look.dim) }
}
extension View {
    func card(_ p: CGFloat = 12) -> some View { padding(p).background(Look.panel, in: RoundedRectangle(cornerRadius: Look.radius)) }
    func well() -> some View { background(Look.well, in: RoundedRectangle(cornerRadius: 6)) }
}

/// Text-and-icon buttons used everywhere. `on` marks an active state.
struct Soft: ButtonStyle {
    var on = false, tint = Look.now, compact = false
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12, weight: .medium)).lineLimit(1).padding(.horizontal, compact ? 7 : 10).frame(minWidth: 26, minHeight: compact ? 22 : 26)
            .foregroundStyle(on ? Color.black.opacity(0.85) : enabled ? Look.text : Look.faint)
            .background(on ? tint : hover && enabled ? Look.raised.opacity(1) : Look.raised.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
            .opacity(c.isPressed ? 0.7 : 1).contentShape(Rectangle()).onHover { hover = $0 }
    }
}
struct Plain: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle()) } }

struct Picks<T: Hashable>: View {
    var items: [(T, String)], value: T, tint = Look.now, set: (T) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { i in
                Button { set(i.0) } label: {
                    Text(i.1).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 24)
                        .foregroundStyle(i.0 == value ? Color.black.opacity(0.85) : Look.text).background(i.0 == value ? tint : .clear, in: RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
                }.buttonStyle(Plain()).accessibilityAddTraits(i.0 == value ? .isSelected : [])
            }
        }.padding(2).background(Look.well, in: RoundedRectangle(cornerRadius: 7))
    }
}

/// Rotary control. Drag up or down (Shift for fine), scroll, or double-click to reset.
struct Knob: View {
    var name: String, value: Double, reset: Double, text: String, tint: Color = Look.now, size: CGFloat = 40, bipolar = false, learn: String? = nil
    var set: (Double) -> Void
    @State private var from: Double?
    @State private var last = 0.0
    @State private var hover = false
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: 4) {
            Canvas { g, s in
                let c = CGPoint(x: s.width / 2, y: s.height / 2), r = s.width / 2 - 3, a0 = 135.0, span = 270.0
                func arc(_ a: Double, _ b: Double) -> Path { Path { $0.addArc(center: c, radius: r, startAngle: .degrees(a0 + span * min(a, b)), endAngle: .degrees(a0 + span * max(a, b)), clockwise: false) } }
                g.stroke(arc(0, 1), with: .color(.white.opacity(0.1)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                g.stroke(arc(bipolar ? 0.5 : 0, value), with: .color(tint), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                g.fill(Path(ellipseIn: CGRect(x: c.x - r + 5, y: c.y - r + 5, width: 2 * r - 10, height: 2 * r - 10)), with: .color(Look.raised))
                let t = (a0 + span * value) * .pi / 180
                g.stroke(Path { $0.move(to: CGPoint(x: c.x + cos(t) * (r - 13), y: c.y + sin(t) * (r - 13))); $0.addLine(to: CGPoint(x: c.x + cos(t) * (r - 6.5), y: c.y + sin(t) * (r - 6.5))) }, with: .color(Look.text), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }.frame(width: size, height: size)
            Text(from != nil || hover ? text : name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(app.learn != nil && app.learn == learn ? Look.now : from != nil ? Look.text : Look.dim).lineLimit(1).frame(width: max(size + 22, 58))
        }
        .contentShape(Rectangle()).onHover { hover = $0 }
        .gesture(DragGesture(minimumDistance: 1).onChanged { g in
            if from == nil { from = value; last = 0 }
            let fine = NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1.0, d = -g.translation.height + g.translation.width * 0.5
            from = min(1, max(0, from! + (d - last) / 170 * fine)); last = d; set(from!)
        }.onEnded { _ in from = nil })
        .simultaneousGesture(TapGesture(count: 2).onEnded { set(reset) })
        .contextMenu { Button("Reset") { set(reset) }; if let learn { Button("Control from a MIDI knob…") { app.learn = learn }; if app.controllers.values.contains(learn) { Button("Stop controlling from MIDI") { app.controllers = app.controllers.filter { $0.value != learn } } } } }
        .accessibilityElement().accessibilityLabel(name).accessibilityValue(text)
        .accessibilityAdjustableAction { set(min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05)))) }
    }
}
/// A knob bound to an engine parameter.
struct ParamKnob: View {
    var spec: ParamSpec, value: Float, tint: Color = Look.now, size: CGFloat = 40, def: Float? = nil
    var set: (Double) -> Void
    var body: some View {
        switch spec.kind {
        case .choice(let o):
            VStack(spacing: 4) {
                Menu { ForEach(o.indices, id: \.self) { i in Button { set(Double(i)) } label: { if Int(value.rounded()) == i { Label(o[i], systemImage: "checkmark") } else { Text(o[i]) } } } } label: { Text(spec.text(value)).font(.system(size: 11, weight: .medium)).lineLimit(1) }
                    .menuStyle(.button).buttonStyle(Soft(compact: true)).frame(height: size).fixedSize()
                Text(spec.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Look.dim).lineLimit(1)
            }.frame(minWidth: 62).accessibilityElement(children: .combine)
        case .toggle:
            VStack(spacing: 4) { Button(value > 0.5 ? "On" : "Off") { set(value > 0.5 ? 0 : 1) }.buttonStyle(Soft(on: value > 0.5, tint: tint, compact: true)).frame(height: size); Text(spec.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Look.dim).lineLimit(1) }.frame(minWidth: 58)
        default:
            Knob(name: spec.name, value: Double(spec.normalized(value)), reset: Double(spec.normalized(def ?? spec.def)), text: spec.text(value), tint: tint, size: size, bipolar: spec.min < 0 && spec.max > 0 && spec.unit != "Hz") { set(Double(spec.value(Float($0)))) }
        }
    }
}
struct Slide: View {
    var name: String, value: Double, range: ClosedRange<Double>, reset: Double, text: String, tint: Color = Look.now, set: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(name).label(); Spacer(); Text(text).readout() }
            GeometryReader { g in
                let w = g.size.width, two = range.lowerBound < 0 && range.upperBound > 0, x = (value - range.lowerBound) / (range.upperBound - range.lowerBound), z = two ? -range.lowerBound / (range.upperBound - range.lowerBound) : 0.0
                ZStack(alignment: .leading) {
                    Capsule().fill(Look.well).frame(height: 5)
                    Capsule().fill(tint).frame(width: max(2, abs(x - z) * w), height: 5).offset(x: min(x, z) * w)
                    Circle().fill(Look.text).frame(width: 13, height: 13).offset(x: x * (w - 13))
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { d in set(range.lowerBound + min(1, max(0, d.location.x / w)) * (range.upperBound - range.lowerBound)) })
                    .simultaneousGesture(TapGesture(count: 2).onEnded { set(reset) })
            }.frame(height: 18)
        }.accessibilityElement().accessibilityLabel(name).accessibilityValue(text).accessibilityAdjustableAction { set(min(range.upperBound, max(range.lowerBound, value + ($0 == .increment ? 0.05 : -0.05) * (range.upperBound - range.lowerBound)))) }
    }
}
/// Commits on Return or when focus leaves.
struct Field: View {
    var prompt = "", value: String, width: CGFloat? = nil, mono = false, big = false, ok: (String) -> Bool
    @State private var draft = ""
    @State private var bad = false
    @FocusState private var focus: Bool
    var body: some View {
        TextField(prompt, text: $draft).textFieldStyle(.plain).font(.system(size: big ? 14 : 12, weight: .medium)).foregroundStyle(bad ? Look.rec : Look.text).focused($focus).padding(.horizontal, 7).frame(width: width, height: big ? 28 : 24)
            .background(focus ? Look.well : Look.well.opacity(0.6), in: RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(focus ? Look.now.opacity(0.7) : .clear))
            .onAppear { draft = value }.onChange(of: value) { if !focus { draft = value } }.onChange(of: draft) { bad = false }
            .onSubmit { commit(); if !bad { NSApp.keyWindow?.makeFirstResponder(nil) } }.onChange(of: focus) { if !focus { if draft != value { commit() }; if bad { draft = value; bad = false } } }
            .onExitCommand { draft = value; NSApp.keyWindow?.makeFirstResponder(nil) }
    }
    private func commit() { if draft != value { bad = !ok(draft) } }
}
struct Meter: View {
    var strip: Strip?, height: CGFloat? = nil, horizontal = false
    @State private var hold: (Float, Float) = (0, 0)
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 24)) { t in
            Canvas { g, s in
                let v = Peaks.shared.read(strip, t.date)
                func y(_ p: Float) -> CGFloat { CGFloat(max(0, min(1, (20 * log10(max(p, 1e-5)) + 54) / 57))) }
                for (i, p) in [v.0, v.1].enumerated() {
                    let q = y(p), hot = p > 0.98
                    if horizontal { let h = (s.height - 2) / 2, r = CGRect(x: 0, y: CGFloat(i) * (h + 2), width: s.width, height: h); g.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(Look.well)); g.fill(Path(roundedRect: CGRect(x: 0, y: r.minY, width: s.width * q, height: h), cornerRadius: 1.5), with: .color(hot ? Look.rec : q > 0.86 ? Look.now : Look.hues[2])) } else {
                        let w = (s.width - 2) / 2, r = CGRect(x: CGFloat(i) * (w + 2), y: 0, width: w, height: s.height); g.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(Look.well)); g.fill(Path(roundedRect: CGRect(x: r.minX, y: s.height * (1 - q), width: w, height: s.height * q), cornerRadius: 1.5), with: .color(hot ? Look.rec : q > 0.86 ? Look.now : Look.hues[2])) }
                }
            }
        }.accessibilityHidden(true)
    }
}
/// Turns the engine's raw peaks into falling meter readings, once per strip per moment.
@MainActor final class Peaks {
    static let shared = Peaks()
    private var v: [ObjectIdentifier: (Float, Float, Date)] = [:]
    func read(_ s: Strip?, _ now: Date) -> (Float, Float) {
        guard let s else { return (0, 0) }
        let k = ObjectIdentifier(s), o = v[k] ?? (0, 0, .distantPast), dt = now.timeIntervalSince(o.2)
        if dt < 0.01 { return (o.0, o.1) }
        let f = Float(pow(0.05, min(1, dt))), n = (max(s.peakL.take(), o.0 * f), max(s.peakR.take(), o.1 * f)); v[k] = (n.0, n.1, now)
        if v.count > 300 { v = v.filter { now.timeIntervalSince($0.value.2) < 5 } }
        return n
    }
}
