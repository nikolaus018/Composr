import ComposrEngine
import SwiftUI

/// Collects what comes in through the microphone and says how it sounds from there.
@MainActor @Observable final class MicWatch {
    /// Nil while nobody sings.
    private(set) var now: MicCheck?
    /// Whether anything has been heard at all since it was opened.
    private(set) var heard = false
    @ObservationIgnored private var sound: [Float] = []
    @ObservationIgnored private var rate = engineRate
    @ObservationIgnored private var at = 0
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var opened = 0
    @ObservationIgnored private var last: MicCheck?
    /// How high and low that was, the last time an assistant listened.
    @ObservationIgnored private(set) var range: VoiceRange?
    @ObservationIgnored private var when = Date.distantPast
    /// Tests give the sound, without a microphone.
    @ObservationIgnored var madeUp: ((Double) -> [Float])?
    @ObservationIgnored private var madeAt = 0.0

    private func take(_ app: AppModel) {
        if let madeUp {
            sound += madeUp(madeAt)
            madeAt += 0.15
            return
        }
        let c = app.track?.kind == .audio ? app.track!.input : 0
        let x = app.engine.inputSince(&at, c)
        rate = x.rate
        sound += x.sound
    }
    /// Called several times a second while the window is open. Judges the last seconds.
    func tick(_ app: AppModel) {
        take(app)
        let keep = Int(rate * 6)
        if sound.count > keep { sound.removeFirst(sound.count - keep) }
        guard !busy, sound.count > Int(rate * 1.5) else { return }
        busy = true
        let (x, r, o) = (sound, rate, opened)
        Task {
            let m = await Task.detached(priority: .userInitiated) { MicCheck(x, rate: r) }.value
            busy = false
            // Closed meanwhile: what was heard before isn't shown the next time.
            guard o == opened else { return }
            now = m
            if m != nil { heard = true }
        }
    }
    func stop() {
        opened += 1
        sound = []
        now = nil
        heard = false
        madeAt = 0
    }
    /// Listens once, from the moment somebody sings, for an assistant.
    /// - Parameter over: says that nobody waits for the answer any more. The microphone isn't left open then.
    func once(_ app: AppModel, seconds: Double, over: () -> Bool = { false }) async -> (now: MicCheck, before: MicCheck?)? {
        sound = []
        madeAt = 0
        _ = app.engine.inputSince(&at, 0)
        var waited = 0.0
        var sung = 0.0
        while sung < seconds, waited < 12 {
            try? await Task.sleep(for: .milliseconds(150))
            let from = sound.count
            take(app)
            let loud = sound[from...].contains { abs($0) > 0.01 }
            if sung == 0, !loud {
                waited += 0.15
                // A little of the silence before it is what the noise is measured in.
                let keep = Int(rate * 0.6)
                if sound.count > keep { sound.removeFirst(sound.count - keep) }
            } else {
                sung += 0.15
            }
            if Task.isCancelled || over() || app.recording != nil { return nil }
        }
        let (x, r) = (sound, rate)
        sound = []
        range = await Task.detached { VoiceRange([RangeWatch.at48(x, r)]) }.value
        guard sung > 0, let m = await Task.detached(operation: { MicCheck(x, rate: r) }).value else { return nil }
        // Another place is only compared while they're still at it.
        let was = Date().timeIntervalSince(when) < 600 ? last : nil
        last = m
        when = Date()
        return (m, was)
    }
}

/// How the voice comes in from where you stand: loudness, low end and noise, and which way to move.
struct MicCheckView: View {
    @Environment(AppModel.self) private var app
    private let clock = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()
    var body: some View {
        let m = app.mic.now
        VStack(spacing: 12) {
            Text(m?.hint.rawValue ?? (app.mic.heard ? "Go on singing" : "Sing a line at your usual volume")).font(.headline)
                .foregroundStyle(m == nil ? .secondary : .primary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 34)
            InputBar(bare: true)
            Grid(alignment: .leading, verticalSpacing: 6) {
                row("Voice", m.map { dB($0.voice) })
                row("Low End", m?.low.map { dB($0) })
                row("Above the Noise", m?.noise.map { dB($0) })
            }
            Text("Sing the same line from different distances and compare.").font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.onReceive(clock) { _ in app.mic.tick(app) }
    }
    private func row(_ n: String, _ v: String?) -> some View {
        GridRow {
            Text(n)
            Text(v ?? "–").foregroundStyle(.secondary).monospacedDigit().gridColumnAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
