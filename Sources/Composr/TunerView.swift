import ComposrCore
import ComposrEngine
import SwiftUI

/// What the microphone hears: which note, or how the voice sounds from there.
struct MicPopover: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: 14) {
            Picker(
                "Show",
                selection: Binding(
                    get: { app.findsKey ? 2 : app.checksMic ? 1 : 0 },
                    set: {
                        app.findsKey = $0 == 2
                        app.checksMic = $0 == 1
                    })
            ) {
                Text("Tuner").tag(0)
                Text("Microphone").tag(1)
                Text("Key").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            if app.findsKey { KeyFinderView() } else if app.checksMic { MicCheckView() } else { TunerView() }
        }.padding(18).frame(width: 290)
    }
}
/// Which note comes in through the microphone, and how far it's off.
struct TunerView: View {
    @Environment(AppModel.self) private var app
    @State private var shown: Double?
    @State private var at = Date.distantPast
    private let clock = Timer.publish(every: 0.07, on: .main, in: .common).autoconnect()
    var body: some View {
        let note = shown.map { Int($0.rounded()) }
        let off = shown.map { ($0 - $0.rounded()) * 100 } ?? 0
        let good = shown != nil && abs(off) < 5
        VStack(spacing: 10) {
            Text(note.map { noteName($0, flats: app.song.key.prefersFlats) } ?? "–").font(
                .system(size: 54, weight: .semibold, design: .rounded)
            )
            .foregroundStyle(good ? AnyShapeStyle(.green) : shown == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.primary))
            .contentTransition(.identity)
            Canvas { c, s in
                let mid = s.width / 2
                for k in stride(from: -50, through: 50, by: 10) {
                    let x = mid + CGFloat(k) / 50 * (mid - 8)
                    let h: CGFloat = k == 0 ? 22 : k % 50 == 0 ? 14 : 8
                    c.fill(
                        Path(CGRect(x: x - 0.75, y: s.height - h, width: 1.5, height: h)),
                        with: .color(.primary.opacity(k == 0 ? 0.7 : 0.3)))
                }
            }.frame(width: 230, height: 38).overlay(alignment: .top) {
                // It glides from one reading to the next, as a needle does.
                Capsule().fill(good ? .green : .orange).frame(width: 4, height: 34).offset(x: max(-50, min(50, off)) / 50 * 107).opacity(
                    shown == nil ? 0 : 1
                ).animation(.linear(duration: 0.1), value: shown)
            }
            Text(
                shown == nil
                    ? "Play or sing one note" : good ? "In tune" : "\(Int(abs(off).rounded())) cents \(off < 0 ? "too low" : "too high")"
            ).foregroundStyle(.secondary).monospacedDigit()
        }.frame(maxWidth: .infinity).onReceive(clock) { t in
            guard let p = app.heardPitch else {
                // A note that fades away stays to be read for a moment.
                if t.timeIntervalSince(at) > 1.2 { shown = nil }
                return
            }
            at = t
            // Steady while it's the same note, at once when it's another.
            shown = shown.map { abs($0 - p) < 0.6 ? $0 + (p - $0) * 0.35 : p } ?? p
        }.accessibilityElement(children: .combine).accessibilityLabel("Tuner")
    }
}

/// Turns everything else down while a voice is recorded, so it's heard over a finished beat.
struct BeatWhileRecording: View {
    @Environment(AppModel.self) private var app
    static let steps = [0.0, -3, -6, -9, -12]
    var body: some View {
        Picker("Beat While Recording", selection: Bindable(app).beatWhileRecording) {
            ForEach((Self.steps + (Self.steps.contains(app.beatWhileRecording) ? [] : [app.beatWhileRecording])).sorted(by: >), id: \.self) {
                Text($0 == 0 ? "Full Level" : dB($0)).tag($0)
            }
        }.help("Turns the rest of the song down while you record, so you hear yourself. The take and the mix stay as they are")
    }
}
