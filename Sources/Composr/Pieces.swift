import SwiftUI
import ComposrCore
import ComposrEngine

struct Waveform: View {
    var peaks: [Float], tint: Color, gain: CGFloat = 1
    var body: some View {
        Canvas { g, s in
            guard !peaks.isEmpty else { return }
            let step = max(1, Double(peaks.count) / max(1, s.width)), gain = gain * 0.92 / CGFloat(max(0.08, peaks.max() ?? 1))   // quiet recordings still fill the lane
            var p = Path()
            for x in 0..<min(Int(s.width), Int(Double(peaks.count) / step)) { let a = Int(Double(x) * step), b = min(peaks.count, max(a + 1, Int(Double(x + 1) * step))), v = CGFloat(peaks[a..<b].max() ?? 0), h = max(1, min(1, v * gain) * s.height); p.addRect(CGRect(x: CGFloat(x), y: (s.height - h) / 2, width: 1, height: h)) }
            g.fill(p, with: .color(tint))
        }
    }
}
struct ClipWave: View {
    @Environment(AppModel.self) private var app
    var clip: AudioClip, tint: Color, take: ID? = nil
    @State private var peaks: [Float] = []
    var body: some View {
        Waveform(peaks: peaks, tint: tint).padding(.vertical, 3).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            .task(id: key) {
                var c = clip; if let take { c.comp = [CompSpan(start: 0, take: take)] }
                let st = app.engine.store, q = c
                peaks = await Task.detached { let x = st.flatten(q)[0]; return stride(from: 0, to: x.count, by: 256).map { i in var m: Float = 0; for k in i..<min(x.count, i + 256) { m = max(m, abs(x[k])) }; return m } }.value
            }
    }
    private var key: String { "\(clip.takes.count)\(clip.comp)\(clip.length)\(take ?? "")\(clip.takes.first?.offset ?? 0)\(clip.takes.last?.offset ?? 0)" }
}
