import AppKit
import ComposrAssist
import ComposrCore
import ComposrEngine
import SwiftUI

/// A small drawing of the song's tracks in its folder, which Finder shows as its icon and in Quick Look.
@MainActor enum Portrait {
    static let size = CGSize(width: 1200, height: 760)
    /// Drawn when a song that was changed is left.
    static func keep(_ s: Song, in folder: URL, store: AudioStore, cover: Data?) {
        let dir = folder.appendingPathComponent("QuickLook")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdf = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        if let to = CGDataConsumer(data: pdf), let c = CGContext(consumer: to, mediaBox: &box, nil) {
            c.beginPDFPage(nil)
            draw(s, c, store, cover)
            c.endPDFPage()
            c.closePDF()
            try? (pdf as Data).write(to: dir.appendingPathComponent("Preview.pdf"), options: .atomic)
        }
        // The icon is square and small: the cover, or the tracks without any words.
        var icon = cover
        if icon == nil,
            let c = CGContext(
                data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        {
            c.setFillColor(paper)
            c.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            c.translateBy(x: 0, y: 512)
            c.scaleBy(x: 1, y: -1)
            tracks(s, c, CGRect(x: 24, y: 24, width: 464, height: 464), store, named: false)
            icon = c.makeImage().flatMap {
                NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
            }
        }
        try? icon?.write(to: dir.appendingPathComponent("Thumbnail.jpg"), options: .atomic)
    }
    private static let paper = CGColor(gray: 0.97, alpha: 1)

    private static func draw(_ s: Song, _ c: CGContext, _ store: AudioStore, _ cover: Data?) {
        c.setFillColor(paper)
        c.fill(CGRect(origin: .zero, size: size))
        c.translateBy(x: 0, y: size.height)
        c.scaleBy(x: 1, y: -1)
        var x: CGFloat = 48
        if let i = cover.flatMap(NSImage.init(data:))?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            c.saveGState()
            c.translateBy(x: 48, y: 40 + 96)
            c.scaleBy(x: 1, y: -1)
            c.draw(i, in: CGRect(x: 0, y: 0, width: 96, height: 96))
            c.restoreGState()
            x += 120
        }
        write(s.name, 40, .bold, CGPoint(x: x, y: 44), size.width - x - 48, 0.1, c)
        let secs = s.totalBeats * 60 / max(1, s.tempo)
        let facts = [
            secs > 1 ? Duration.seconds(secs).formatted(.time(pattern: .minuteSecond)) : nil, "\(Notation.short(s.tempo)) bpm", s.key.name,
            "\(s.parts.count) track\(s.parts.count == 1 ? "" : "s")",
        ].compactMap { $0 }
        write(facts.joined(separator: "   "), 22, .regular, CGPoint(x: x, y: 98), size.width - x - 48, 0.4, c)
        tracks(s, c, CGRect(x: 48, y: 168, width: size.width - 96, height: size.height - 208), store, named: true)
    }
    private static func write(
        _ t: String, _ pt: CGFloat, _ w: NSFont.Weight, _ at: CGPoint, _ most: CGFloat, _ gray: CGFloat, _ c: CGContext
    ) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        NSAttributedString(
            string: t,
            attributes: [
                .font: NSFont.systemFont(ofSize: pt, weight: w), .foregroundColor: NSColor(white: gray, alpha: 1), .paragraphStyle: p,
            ]
        ).draw(in: CGRect(x: at.x, y: at.y, width: most, height: pt * 1.4))
        NSGraphicsContext.restoreGraphicsState()
    }
    private static func tracks(_ s: Song, _ c: CGContext, _ r: CGRect, _ store: AudioStore, named: Bool) {
        let list = Array(s.parts.filter { t in s.sections.contains { $0.track == t.id } }.prefix(24))
        let end = max(s.barLength * 4, s.totalBeats)
        guard !list.isEmpty else { return }
        let left: CGFloat = named ? 170 : 0
        let row = min(named ? 64 : 120, r.height / CGFloat(list.count))
        let w = (r.width - left) / end
        let known = PatternArt.Known(s)
        let placed = Dictionary(grouping: s.placed) { s.track(of: $0.use) ?? "" }
        for (i, t) in list.enumerated() {
            let y = r.minY + CGFloat(i) * row
            let tint = NSColor(Look.hue(t.color)).usingColorSpace(.sRGB)?.cgColor ?? CGColor(gray: 0.5, alpha: 1)
            if named { write(t.name, min(18, row * 0.5), .medium, CGPoint(x: r.minX, y: y + row * 0.22), left - 16, 0.25, c) }
            for p in placed[t.id] ?? [] {
                guard let x = s.section(p.use.section) else { continue }
                let b = CGRect(x: r.minX + left + p.start * w, y: y + 2, width: max(2, p.length * w - 1.5), height: row - 4)
                c.saveGState()
                c.addPath(CGPath(roundedRect: b, cornerWidth: min(5, b.width / 2), cornerHeight: min(5, b.height / 2), transform: nil))
                c.clip()
                c.setFillColor(tint.copy(alpha: 0.28)!)
                c.fill(b)
                c.setFillColor(tint)
                let art = PatternArt.of(x, s, known)
                for k in stride(from: -p.skip, to: p.length - 0.001, by: max(0.25, p.natural)) {
                    let x0 = b.minX + k * w
                    for m in art.marks {
                        c.fill(CGRect(x: x0 + m.x * w, y: b.minY + 3 + m.y * (b.height - 9), width: max(1, m.w * w - 0.5), height: 3))
                    }
                    for v in art.waves {
                        guard let q = store.channels(v.file)?.first, !q.isEmpty else { continue }
                        let per = 60 / v.tempo * engineRate
                        for px in stride(from: 0.0, to: v.w * w, by: 2) {
                            let a = Int(v.from * engineRate + (v.back ? -1 : 1) * px / w * per)
                            guard a >= 0, a < q.count else { continue }
                            var loud: Float = 0
                            for n in stride(from: a, to: min(q.count, a + Int(2 / w * per)), by: 32) { loud = max(loud, abs(q[n])) }
                            let h = max(1, CGFloat(min(1, loud * Float(pow(10, v.gain / 20)))) * (b.height - 6))
                            c.fill(CGRect(x: x0 + v.x * w + px, y: b.midY - h / 2, width: 1.5, height: h))
                        }
                    }
                }
                c.restoreGState()
            }
        }
    }
}
