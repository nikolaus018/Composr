import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// Which channels the mixer shows.
enum MixFilter: String, CaseIterable {
    case all = "All Tracks"
    case audio = "Audio"
    case instruments = "Instruments and Drums"
    case buses = "Buses"
    case group = "Selected Track’s Group"
    func shows(_ t: Track, _ chosen: Track?) -> Bool {
        switch self {
        case .all: true
        case .audio: t.kind == .audio
        case .instruments: t.kind == .instrument || t.kind == .drums
        case .buses: t.kind == .bus
        case .group: chosen?.group == nil || t.group == chosen?.group
        }
    }
}
/// Above the channels: what's shown, recording automation, and how loud the song is while it plays.
struct MixBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        // Beside open panels there's less room: first the words before the menus go.
        ViewThatFits(in: .horizontal) {
            bar(words: true)
            bar(words: false)
        }.controlSize(.small).padding(.horizontal, 14).frame(height: 36)
    }
    private func bar(words: Bool) -> some View {
        @Bindable var app = app
        return HStack(spacing: words ? 14 : 10) {
            named("Show", words) {
                Picker("Show", selection: $app.mixFilter) { ForEach(MixFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }.help("Which channels are shown")
            named("Record Automation", words) {
                Picker("Record Automation", selection: $app.autoWrite) {
                    ForEach(AutomationMode.allCases, id: \.self) { Text(words || $0 != .off ? $0.title : "Automation Off").tag($0) }
                }
            }.help(
                "Move any control while the song plays and it’s written down. Touch: until you let go. Latch: until the song stops.")
            ReferenceSwitch().fixedSize()
            Toggle("Mono", isOn: $app.hearsMono).toggleStyle(.button).fixedSize().help(
                "Hear the mix in mono, as on a phone. Nothing in the song changes, and exports stay in stereo.")
            Spacer(minLength: 0)
            LoudnessReadout()
        }
    }
    @ViewBuilder private func named(_ n: String, _ words: Bool, @ViewBuilder _ p: () -> some View) -> some View {
        if words { p().fixedSize() } else { p().labelsHidden().frame(maxWidth: 112).accessibilityLabel(n) }
    }
}
struct LoudnessReadout: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 10) {
            LoudnessNumbers(app: app, playing: app.playing).frame(minWidth: 0, idealWidth: 126, maxWidth: .infinity).frame(height: 24)
            Button("Reset", systemImage: "arrow.counterclockwise") { app.loudness.reset() }.labelStyle(.iconOnly).buttonStyle(.borderless)
                .help(
                    "Start measuring again")
        }
    }
}
struct LoudnessNumbers: NSViewRepresentable {
    var app: AppModel, playing: Bool
    func makeNSView(context: Context) -> LoudnessCanvas { LoudnessCanvas(app) }
    func updateNSView(_ v: LoudnessCanvas, context: Context) { v.run(playing) }
}
/// Draws the numbers itself, as many as there's room for: ten times a second is too often for a layout.
final class LoudnessCanvas: NSView {
    private weak var app: AppModel?
    private var timer: Timer?, shown: [String] = []
    private struct Item { var name: String, value: Double, help: String, over = false, needed: Int }
    init(_ a: AppModel) {
        app = a
        super.init(frame: .zero)
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 24) }
    override func viewDidMoveToWindow() { if window == nil { run(false) } }
    func run(_ on: Bool) {
        look()
        if !on || window == nil && timer != nil {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
    private func text(_ v: Double) -> String { v < -70 ? "–" : String(format: "%.1f", v).replacingOccurrences(of: "-", with: "−") }
    private var items: [Item] {
        guard let m = app?.loudness else { return [] }
        return [
            Item(name: "Momentary", value: m.momentary, help: "How loud it is right now, over 0.4 seconds, in LUFS", needed: 3),
            Item(name: "Short Term", value: m.short, help: "Over the last three seconds, in LUFS", needed: 2),
            Item(
                name: "Integrated", value: m.integrated,
                help: "Everything since you pressed play. Streaming services play songs at about −14 LUFS", needed: 0),
            Item(
                name: "True Peak", value: m.truePeak,
                help: "The highest peak in dB, also between the samples. Above −1 it can distort on streaming services",
                over: m.truePeak > -0.75,
                needed: 1),
        ]
    }
    /// Only a number that changed is a reason to draw.
    private func look() {
        guard let m = app?.loudness else { return }
        let n = items.map { text($0.value) } + ["\(Int((m.correlation * 30).rounded()))"]
        guard n != shown else { return }
        shown = n
        needsDisplay = true
    }
    private static let gap: CGFloat = 14, number: CGFloat = 40, bar: CGFloat = 70
    private static let label: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
    ]
    /// What fits, from the right: the loudness of the whole song is the last to go.
    private func fitting() -> (items: [Item], bar: Bool) {
        let all = items
        for level in (0...3).reversed() {
            let i = all.filter { $0.needed <= level }
            let w = i.reduce(0) { $0 + ($1.name as NSString).size(withAttributes: Self.label).width + 5 + Self.number + Self.gap }
            if w + (level > 0 ? Self.bar : 0) <= bounds.width { return (i, level > 0) }
        }
        return ([], false)
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        guard let m = app?.loudness else { return }
        let f = fitting()
        // Put up again only when something has moved, or they'd go away before anyone could read them.
        let place = "\(bounds.width) \(f.items.count)"
        let anew = place != tipped
        if anew {
            removeAllToolTips()
            tips = []
            tipped = place
        }
        var x = bounds.width
        let mid = bounds.midY
        if f.bar {
            x -= Self.bar
            let w = Self.bar
            NSColor.labelColor.withAlphaComponent(0.15).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: mid - 2, width: w, height: 4), xRadius: 2, yRadius: 2).fill()
            NSColor.labelColor.withAlphaComponent(0.3).setFill()
            NSRect(x: x + w / 2 - 0.5, y: mid - 6, width: 1, height: 12).fill(using: .sourceOver)
            if m.momentary > -70 {
                (m.correlation < 0 ? NSColor.systemRed : .systemGreen).setFill()
                NSBezierPath(
                    roundedRect: NSRect(x: x + CGFloat(m.correlation + 1) / 2 * (w - 6), y: mid - 6, width: 6, height: 12), xRadius: 2,
                    yRadius: 2
                ).fill()
            }
            if anew {
                tip(
                    NSRect(x: x, y: 0, width: w, height: bounds.height),
                    "Stereo correlation. In red, on the left, parts of the song disappear when it’s played in mono")
            }
        }
        for i in f.items.reversed() {
            x -= Self.gap + Self.number
            let t = text(i.value) as NSString
            let a: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: i.over ? NSColor.systemRed : NSColor.labelColor,
            ]
            let s = t.size(withAttributes: a)
            t.draw(at: NSPoint(x: x + Self.number - s.width, y: mid - s.height / 2), withAttributes: a)
            let l = (i.name as NSString).size(withAttributes: Self.label)
            x -= 5 + l.width
            (i.name as NSString).draw(at: NSPoint(x: x, y: mid - l.height / 2), withAttributes: Self.label)
            if anew { tip(NSRect(x: x, y: 0, width: l.width + 5 + Self.number, height: bounds.height), i.help) }
        }
    }
    /// Tool tips don't keep their words alive by themselves.
    private var tips: [NSString] = [], tipped = ""
    private func tip(_ r: NSRect, _ s: String) {
        tips.append(s as NSString)
        addToolTip(r, owner: tips[tips.count - 1], userData: nil)
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { "Loudness" }
    override func accessibilityValue() -> Any? { items.map { "\($0.name) \(text($0.value))" }.joined(separator: ", ") }
}
/// The spectrum of one track, for every view that shows it.
@MainActor @Observable final class SpectrumFeed {
    static let shared = SpectrumFeed()
    private(set) var levels: [Float] = []
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var meter = SpectrumMeter()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var track: ID?
    func begin(_ t: ID) {
        users += 1
        look(at: t)
        guard timer == nil else { return }
        let x = Timer(timeInterval: 1.0 / 24, repeats: true) { _ in MainActor.assumeIsolated { SpectrumFeed.shared.read() } }
        RunLoop.main.add(x, forMode: .common)
        timer = x
    }
    func look(at t: ID) {
        guard t != track else { return }
        track = t
        meter = SpectrumMeter()
        levels = []
        AppModel.shared?.engine.renderer.watch.store(trackKey(t), ordering: .relaxed)
    }
    func end() {
        users -= 1
        guard users <= 0 else { return }
        users = 0
        timer?.invalidate()
        timer = nil
        track = nil
        AppModel.shared?.engine.renderer.watch.store(0, ordering: .relaxed)
    }
    private func read() {
        guard let r = AppModel.shared?.engine.renderer else { return }
        var x: [Float] = []
        while let v = r.watched.pop() { x.append(v) }
        // Quiet and already at the bottom: nothing to draw.
        if x.isEmpty, levels.allSatisfy({ $0 < -90 }) { return }
        if x.isEmpty { x = [Float](repeating: 0, count: 2000) }
        meter.feed(x)
        levels = meter.levels
    }
}
/// The spectrum drawn as a soft shape, from 20 Hz to 20 kHz.
struct SpectrumShape: View {
    var track: ID
    var body: some View {
        let l = SpectrumFeed.shared.levels
        Canvas { c, s in
            guard l.count > 1 else { return }
            // Tilted the way music falls off, so a balanced song looks level.
            func y(_ i: Int) -> CGFloat {
                let oct = Float(i) / Float(l.count - 1) * 9.97 - 5.6
                return s.height * CGFloat(min(1, max(0, -(l[i] + oct * 3) / 84)))
            }
            var p = Path()
            p.move(to: CGPoint(x: 0, y: s.height))
            for i in l.indices { p.addLine(to: CGPoint(x: CGFloat(i) / CGFloat(l.count - 1) * s.width, y: y(i))) }
            p.addLine(to: CGPoint(x: s.width, y: s.height))
            c.fill(p, with: .color(.primary.opacity(0.16)))
        }.onAppear { SpectrumFeed.shared.begin(track) }.onDisappear { SpectrumFeed.shared.end() }
            .onChange(of: track) { SpectrumFeed.shared.look(at: track) }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
/// Puts a track into a group whose faders, mutes and solos move together.
struct GroupMenu: View {
    @Environment(AppModel.self) private var app
    var track: Track, groups: [String]
    var body: some View {
        Menu("Group") {
            Picker("Group", selection: Binding(get: { track.group ?? "" }, set: { app.group(track.id, $0.isEmpty ? nil : $0) })) {
                Text("None").tag("")
                ForEach(groups, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Button("New Group…") {
                app.named = ""
                app.naming = AppModel.Naming(title: "New Group", ask: "A name for this group, like Drums") { n in app.group(track.id, n) }
            }
        }
    }
}
extension AppModel {
    func group(_ t: ID, _ name: String?) {
        let all = together(t)
        edit(label: name == nil ? "Leave Group" : "Group Tracks") { s in
            for i in s.tracks.indices where all.contains(s.tracks[i].id) { s.tracks[i].group = name }
        }
    }
}
