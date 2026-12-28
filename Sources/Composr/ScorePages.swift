import AppKit
import ComposrCore

/// Engraves scores: breaks them into lines and pages and draws them, on screen, on paper and into a PDF alike.
@MainActor struct ScorePages {
    struct Line { var bars: Range<Int>, y: CGFloat, x: [CGFloat], widths: [CGFloat], first: Bool }
    struct Page { var lines: [Line] }
    var title: String, parts: [Score], size: CGSize, pages: [Page] = []
    /// The space between two lines of a staff. Everything else is measured in it.
    let sp: CGFloat
    private let margin: CGFloat = 44, top: CGFloat = 96
    private var names: CGFloat { parts.count > 1 ? 74 : 0 }

    init(title: String, parts: [Score], size: CGSize, sp: CGFloat = 6.4) {
        self.title = title
        self.parts = parts
        self.size = size
        self.sp = sp
        lay()
    }

    // MARK: Layout

    /// How far down each staff of a line begins, and how high the whole line is.
    private var staves: (tops: [[CGFloat]], height: CGFloat) {
        var y: CGFloat = 0
        var o: [[CGFloat]] = []
        for p in parts {
            var l: [CGFloat] = []
            for k in p.clefs.indices {
                l.append(y)
                y += (k + 1 < p.clefs.count ? 10 : parts.count > 1 ? 11 : 13) * sp
            }
            o.append(l)
        }
        return (o, y)
    }
    private func onsets(_ i: Int) -> [Double] {
        Array(Set(parts.flatMap { $0.bars[i].staves.flatMap { $0.map { ($0.at * 1000).rounded() / 1000 } } })).sorted()
    }
    /// The room a note needs: longer ones more, but not twice as much for twice the length.
    private func room(_ beats: Double) -> CGFloat { sp * CGFloat(2.1 + 1.9 * log2(1 + beats * 2)) }
    private static func font(_ sp: CGFloat) -> NSFont { .systemFont(ofSize: max(7, 1.75 * sp)) }
    /// The room from one beginning to the next, with enough for the words under it.
    private func room(_ i: Int, _ o: [Double], _ k: Int, _ len: Double) -> CGFloat {
        let notes = room((k + 1 < o.count ? o[k + 1] : len) - o[k])
        let words = parts.flatMap { $0.bars[i].staves.flatMap { $0 } }.filter { abs($0.at - o[k]) < 0.001 }.compactMap(\.lyric)
        return words.reduce(notes) { max($0, ($1 as NSString).size(withAttributes: [.font: Self.font(sp)]).width + 0.8 * sp) }
    }
    private func inner(_ i: Int) -> CGFloat {
        let o = onsets(i)
        guard !o.isEmpty else { return 10 * sp }
        let len = parts[0].bars[i].length
        var w: CGFloat = 0
        for k in o.indices { w += room(i, o, k, len) }
        let signs = parts.contains { $0.bars[i].staves.contains { $0.contains { $0.heads.contains { $0.sign != nil } } } }
        return max(9 * sp, w + (signs ? 1.5 : 0.5) * sp)
    }
    private func signature(_ i: Int, first: Bool) -> (key: Key?, meter: (top: Int, bottom: Int)?) {
        let b = parts[0].bars
        guard first else { return (b[i].key, b[i].meter) }
        return (b[...i].last { $0.key != nil }?.key, b[i].meter)
    }
    /// What stands in front of the notes: clef, key and time signature.
    private func front(_ i: Int, first: Bool) -> CGFloat {
        let s = signature(i, first: first)
        return (first ? 4 : 0) * sp + CGFloat(s.key.map { abs(Score.fifths($0)) } ?? 0) * 1.05 * sp + (s.meter != nil ? 2.6 : 0) * sp + 1.6
            * sp
    }
    private mutating func lay() {
        guard let n = parts.first?.bars.count, n > 0 else { return }
        let wide = size.width - margin * 2 - names
        let high = staves.height
        var lines: [Line] = []
        var i = 0
        while i < n {
            var j = i
            var w: CGFloat = 0
            while j < n {
                let more = front(j, first: j == i) + inner(j)
                if j > i, w + more > wide { break }
                w += more
                j += 1
            }
            // Full lines reach the margin. The last one only when it's nearly there.
            let free = wide - w
            let grow = j < n || w > wide * 0.72 ? free / CGFloat(j - i) : 0
            var x = margin + names
            var xs: [CGFloat] = []
            var ws: [CGFloat] = []
            for k in i..<j {
                let own = front(k, first: k == i) + inner(k) + grow
                xs.append(x)
                ws.append(own)
                x += own
            }
            lines.append(Line(bars: i..<j, y: 0, x: xs, widths: ws, first: i == 0))
            i = j
        }
        var y = top + 30
        var page = Page(lines: [])
        for var l in lines {
            if y + high > size.height - 40, !page.lines.isEmpty {
                pages.append(page)
                page = Page(lines: [])
                y = 60
            }
            l.y = y
            page.lines.append(l)
            y += high
        }
        pages.append(page)
    }
    /// The bar at a point of a page.
    func bar(at p: CGPoint, page: Int) -> Int? {
        let h = staves.height
        guard pages.indices.contains(page), let l = pages[page].lines.first(where: { p.y > $0.y - 4 * sp && p.y < $0.y + h - 5 * sp })
        else { return nil }
        for (k, i) in l.bars.enumerated() where p.x >= l.x[k] && p.x < l.x[k] + l.widths[k] { return i }
        return nil
    }
    func rect(bar i: Int) -> (page: Int, rect: CGRect)? {
        for (n, p) in pages.enumerated() {
            for l in p.lines where l.bars.contains(i) {
                let k = i - l.bars.lowerBound
                return (n, CGRect(x: l.x[k], y: l.y - 2 * sp, width: l.widths[k], height: staves.height - 5 * sp))
            }
        }
        return nil
    }

    // MARK: Drawing

    /// One page, in a context whose y goes down.
    func draw(_ n: Int, _ c: CGContext) {
        guard pages.indices.contains(n) else { return }
        c.setFillColor(.white)
        c.fill(CGRect(origin: .zero, size: size))
        c.setFillColor(.black)
        c.setStrokeColor(.black)
        if n == 0 {
            text(title, 22, .bold, CGPoint(x: size.width / 2, y: 40), c, center: true)
            if parts.count == 1 { text(parts[0].name, 12, .regular, CGPoint(x: size.width / 2, y: 70), c, center: true) }
        } else {
            text("\(n + 1)", 10, .regular, CGPoint(x: size.width / 2, y: 28), c, center: true)
        }
        for l in pages[n].lines { draw(l, c) }
    }
    private func text(
        _ t: String, _ pt: CGFloat, _ w: NSFont.Weight, _ p: CGPoint, _ c: CGContext, center: Bool = false, right: Bool = false
    ) {
        let a = NSAttributedString(
            string: t, attributes: [.font: NSFont.systemFont(ofSize: pt, weight: w), .foregroundColor: NSColor.black])
        let z = a.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        a.draw(at: CGPoint(x: p.x - (center ? z.width / 2 : right ? z.width : 0), y: p.y))
        NSGraphicsContext.restoreGraphicsState()
    }
    /// A sign of the music font as an outline, sized by its height and put with its middle at a point.
    private func sign(_ u: String, height h: CGFloat, middle p: CGPoint, _ c: CGContext) {
        let f = CTFontCreateWithName("Apple Symbols" as CFString, 100, nil)
        var ch = Array(u.utf16)
        var g = [CGGlyph](repeating: 0, count: ch.count)
        guard CTFontGetGlyphsForCharacters(f, &ch, &g, ch.count), let o = CTFontCreatePathForGlyph(f, g[0], nil) else { return }
        let b = o.boundingBoxOfPath
        let k = h / max(1, b.height)
        c.saveGState()
        c.translateBy(x: p.x, y: p.y)
        c.scaleBy(x: k, y: -k)
        c.translateBy(x: -b.midX, y: -b.midY)
        c.addPath(o)
        c.fillPath()
        c.restoreGState()
    }
    private func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat, _ c: CGContext) {
        c.setLineWidth(w)
        c.move(to: a)
        c.addLine(to: b)
        c.strokePath()
    }
    /// The step on the lowest line of a staff: E4, G2, and drums as in the treble clef.
    private func low(_ k: Score.Clef) -> Int { k == .bass ? 25 : 37 }

    private func draw(_ l: Line, _ c: CGContext) {
        let place = staves.tops
        let thin = sp * 0.13
        let right = l.x.last! + l.widths.last!
        for (pi, p) in parts.enumerated() {
            let y0 = l.y + place[pi][0]
            let y1 = l.y + place[pi].last! + 4 * sp
            for t in place[pi] {
                for k in 0..<5 {
                    line(CGPoint(x: l.x[0], y: l.y + t + CGFloat(k) * sp), CGPoint(x: right, y: l.y + t + CGFloat(k) * sp), thin, c)
                }
            }
            if parts.count > 1 {
                text(
                    l.first ? p.name : String(p.name.prefix(5)), 10, .regular, CGPoint(x: l.x[0] - 10, y: (y0 + y1) / 2 - 6), c, right: true
                )
            }
            line(CGPoint(x: l.x[0], y: y0), CGPoint(x: l.x[0], y: y1), thin * (p.clefs.count > 1 ? 3 : 1), c)
            for (k, i) in l.bars.enumerated() {
                let x = l.x[k] + l.widths[k]
                let end = i == p.bars.count - 1
                line(CGPoint(x: end ? x - sp * 0.25 : x, y: y0), CGPoint(x: end ? x - sp * 0.25 : x, y: y1), end ? sp * 0.5 : thin, c)
                if end { line(CGPoint(x: x - sp, y: y0), CGPoint(x: x - sp, y: y1), thin, c) }
            }
        }
        if parts.count > 1 { line(CGPoint(x: l.x[0], y: l.y), CGPoint(x: l.x[0], y: l.y + place.last!.last! + 4 * sp), thin * 2, c) }
        text("\(parts[0].bars[l.bars.lowerBound].number)", 8, .regular, CGPoint(x: l.x[0], y: l.y - 2.6 * sp), c)
        for (k, i) in l.bars.enumerated() {
            let first = k == 0
            let s = signature(i, first: first)
            var x0 = l.x[k] + (first ? 0.6 * sp : 0.8 * sp)
            for (pi, p) in parts.enumerated() {
                for (si, clef) in p.clefs.enumerated() {
                    var x = x0
                    let y = l.y + place[pi][si]
                    if first {
                        switch clef {
                        case .treble: sign("\u{1D11E}", height: 7.2 * sp, middle: CGPoint(x: x + 1.5 * sp, y: y + 2.15 * sp), c)
                        case .bass: sign("\u{1D122}", height: 3.3 * sp, middle: CGPoint(x: x + 1.5 * sp, y: y + 1.65 * sp), c)
                        case .drums:
                            c.fill(CGRect(x: x + 0.8 * sp, y: y + sp, width: 0.5 * sp, height: 2 * sp))
                            c.fill(CGRect(x: x + 1.7 * sp, y: y + sp, width: 0.5 * sp, height: 2 * sp))
                        }
                        x += 3.4 * sp
                    }
                    if let key = s.key, clef != .drums {
                        let n = Score.fifths(key)
                        // Where each sharp and flat has its place, from the top line of a treble staff down.
                        let at = n > 0 ? [0, 3, -1, 2, 5, 1, 4] : [4, 1, 5, 2, 6, 3, 7]
                        for q in 0..<abs(n) {
                            let yy = y + (CGFloat(at[q]) + (clef == .bass ? 2 : 0)) * sp / 2
                            accidental(n > 0 ? 1 : -1, CGPoint(x: x + CGFloat(q) * 1.05 * sp + 0.5 * sp, y: yy), c)
                        }
                    }
                    if let m = s.meter {
                        let xx = x + CGFloat(s.key.map { abs(Score.fifths($0)) } ?? 0) * 1.05 * sp + 1.1 * sp
                        for (t, yy) in [("\(m.top)", y - 0.35 * sp), ("\(m.bottom)", y + 1.65 * sp)] {
                            let f = NSFont(name: "Times New Roman Bold", size: 2.75 * sp) ?? .boldSystemFont(ofSize: 2.7 * sp)
                            let a = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: NSColor.black])
                            NSGraphicsContext.saveGraphicsState()
                            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
                            a.draw(at: CGPoint(x: xx - a.size().width / 2, y: yy - 0.18 * sp))
                            NSGraphicsContext.restoreGraphicsState()
                        }
                    }
                }
            }
            x0 = l.x[k] + front(i, first: first)
            let o = onsets(i)
            let len = parts[0].bars[i].length
            // Chord names stand once, above the first staff that isn't drums.
            let chorded = parts.firstIndex { $0.clefs[0] != .drums }
            // The free width goes to the notes in proportion.
            let need = o.indices.reduce(CGFloat(0)) { $0 + room(i, o, $1, len) }
            let have = l.x[k] + l.widths[k] - x0 - 0.8 * sp
            var xs: [Double: CGFloat] = [:]
            var x = x0
            for (q, a) in o.enumerated() {
                xs[a] = x
                x += room(i, o, q, len) * have / max(1, need)
            }
            for (pi, p) in parts.enumerated() {
                let b = p.bars[i]
                let key = p.bars[...i].last { $0.key != nil }?.key ?? Key(0, .major)
                for h in b.chords where pi == chorded {
                    let near = o.last { $0 <= h.beat + 0.01 }.flatMap { xs[$0] } ?? x0
                    let off = o.isEmpty ? CGFloat(h.beat / len) * have : 0
                    text(
                        h.chord.symbol(flats: key.prefersFlats), 10, .semibold,
                        CGPoint(x: near + off - sp * 0.4, y: l.y + place[pi][0] - 4.4 * sp), c)
                }
                for (si, clef) in p.clefs.enumerated() {
                    staff(
                        b.staves[si], clef, b, y: l.y + place[pi][si], { xs[($0 * 1000).rounded() / 1000] ?? x0 }, from: l.x[k],
                        to: l.x[k] + l.widths[k], c)
                }
            }
        }
    }
    private func accidental(_ a: Int, _ p: CGPoint, _ c: CGContext) {
        sign(
            a > 0 ? "\u{266F}" : a < 0 ? "\u{266D}" : "\u{266E}", height: (a < 0 ? 2.3 : 2.7) * sp,
            middle: CGPoint(x: p.x, y: p.y - (a < 0 ? 0.55 * sp : 0)), c)
    }
    private func staff(
        _ ev: [Score.Event], _ clef: Score.Clef, _ b: Score.Bar, y: CGFloat, _ at: (Double) -> CGFloat, from: CGFloat, to: CGFloat,
        _ c: CGContext
    ) {
        func yy(_ step: Int) -> CGFloat { y + 4 * sp - CGFloat(step - low(clef)) * sp / 2 }
        if ev.isEmpty {
            c.fill(CGRect(x: (from + to) / 2 - 0.7 * sp, y: y + sp, width: 1.4 * sp, height: 0.5 * sp))
            return
        }
        let wide = 1.24 * sp
        // Shorter notes of one beat share a beam.
        var groups: [[Int]] = []
        for (i, e) in ev.enumerated() where !e.isRest && e.value >= 3 {
            let g = ((e.at + 1e-6) / b.group).rounded(.down)
            if let l = groups.last?.last, l == i - 1, ((ev[l].at + 1e-6) / b.group).rounded(.down) == g {
                groups[groups.count - 1].append(i)
            } else {
                groups.append([i])
            }
        }
        let grouped = Dictionary(uniqueKeysWithValues: groups.enumerated().flatMap { g, l in l.map { ($0, g) } })
        /// Stems go up below the middle line and down above it, all of a beam the same way. Drums always go up.
        func up(_ l: [Int]) -> Bool {
            let s = l.flatMap { ev[$0].heads.map(\.step) }
            return clef == .drums || Double(s.reduce(0, +)) / Double(max(1, s.count)) < Double(low(clef) + 4)
        }
        var tips: [Int: CGPoint] = [:]
        // Words stand under the staff, all on one line, and lower where notes reach down there.
        let down = max(5.6 * sp, (ev.flatMap { $0.heads.map(\.step) }.min().map { yy($0) - y } ?? 0) + 1.3 * sp)
        for (i, e) in ev.enumerated() {
            let x = at(e.at)
            if let l = e.lyric { text(l, Self.font(sp).pointSize, .regular, CGPoint(x: x, y: y + down), c) }
            if e.isRest {
                rest(e, x, y, c)
                continue
            }
            let stem = up(grouped[i].map { groups[$0] } ?? [i])
            let steps = e.heads.map(\.step)
            // Lines above and below the staff, for notes beyond it.
            let over = (e.value == 0 ? 0.75 : 0.5) * sp
            for s in stride(from: low(clef) - 2, through: min(steps.min()!, low(clef)), by: -2) {
                line(CGPoint(x: x - over, y: yy(s)), CGPoint(x: x + wide + over, y: yy(s)), sp * 0.15, c)
            }
            for s in stride(from: low(clef) + 10, through: max(steps.max()!, low(clef)), by: 2) {
                line(CGPoint(x: x - over, y: yy(s)), CGPoint(x: x + wide + over, y: yy(s)), sp * 0.15, c)
            }
            var shifted = false
            var signs = 0
            for (k, h) in e.heads.enumerated() {
                // Neighbors stand side by side.
                shifted = k > 0 && h.step - e.heads[k - 1].step == 1 && !shifted
                let hx = x + (shifted ? wide * 0.95 * (stem ? 1 : -1) : 0)
                head(h, e.value, CGPoint(x: hx + wide / 2, y: yy(h.step)), wide, c)
                if let s = h.sign {
                    accidental(s, CGPoint(x: x - (0.95 + CGFloat(signs % 3) * 1.0) * sp, y: yy(h.step)), c)
                    signs += 1
                }
                if e.dots > 0 {
                    // Dots stand in a space, also for notes on a line.
                    let onLine = (h.step - low(clef)) % 2 == 0
                    let dx = x + wide + (shifted ? wide : 0) + 0.45 * sp
                    let dy = yy(h.step) - (onLine ? 0.5 * sp : 0) - 0.2 * sp
                    let r = CGRect(x: dx, y: dy, width: 0.4 * sp, height: 0.4 * sp)
                    c.fillEllipse(in: r)
                }
                if h.tied {
                    let next = i + 1 < ev.count ? at(ev[i + 1].at) : to + 0.8 * sp
                    let below: CGFloat = stem ? 1 : -1
                    let a = CGPoint(x: hx + wide * 0.9, y: yy(h.step) + below * 0.55 * sp)
                    let z = CGPoint(x: next + wide * 0.1, y: a.y)
                    c.setLineWidth(sp * 0.16)
                    c.move(to: a)
                    c.addQuadCurve(
                        to: z, control: CGPoint(x: (a.x + z.x) / 2, y: a.y + below * min(1.4 * sp, (z.x - a.x) * 0.25 + 0.4 * sp)))
                    c.strokePath()
                }
            }
            guard e.value >= 1 else { continue }
            let sx = stem ? x + wide - sp * 0.07 : x + sp * 0.07
            let root = yy(stem ? steps.min()! : steps.max()!)
            let far = yy(stem ? steps.max()! : steps.min()!) + (stem ? -3.4 : 3.4) * sp
            tips[i] = CGPoint(x: sx, y: far)
            if grouped[i].map({ groups[$0].count > 1 }) != true {
                line(CGPoint(x: sx, y: root), CGPoint(x: sx, y: far), sp * 0.14, c)
                for k in 0..<max(0, e.value - 2) {
                    // A flag for every halving after the quarter.
                    let fy = far + (stem ? 1 : -1) * CGFloat(k) * 0.85 * sp
                    c.setLineWidth(sp * 0.28)
                    c.move(to: CGPoint(x: sx, y: fy))
                    c.addCurve(
                        to: CGPoint(x: sx + 0.95 * sp, y: fy + (stem ? 2.3 : -2.3) * sp),
                        control1: CGPoint(x: sx + 0.1 * sp, y: fy + (stem ? 0.9 : -0.9) * sp),
                        control2: CGPoint(x: sx + 1.4 * sp, y: fy + (stem ? 1.1 : -1.1) * sp))
                    c.strokePath()
                }
            }
        }
        for g in groups where g.count > 1 {
            let stem = up(g)
            // The beam follows the notes a little, and never comes too close to any of them.
            let a = tips[g.first!]!
            let z = tips[g.last!]!
            let tilt = max(-0.9 * sp, min(0.9 * sp, z.y - a.y))
            func by(_ x: CGFloat) -> CGFloat { tilt * (x - a.x) / max(1, z.x - a.x) }
            let off = g.map { tips[$0]!.y - by(tips[$0]!.x) }
            let base = stem ? off.min()! : off.max()!
            for i in g {
                let steps = ev[i].heads.map(\.step)
                line(
                    CGPoint(x: tips[i]!.x, y: yy(stem ? steps.min()! : steps.max()!)), CGPoint(x: tips[i]!.x, y: base + by(tips[i]!.x)),
                    sp * 0.14, c)
            }
            func beam(_ x: CGFloat, _ w: CGFloat, _ level: Int) {
                let d = (stem ? 1 : -1) * CGFloat(level) * 0.75 * sp
                let t = (stem ? 0.5 : -0.5) * sp
                c.move(to: CGPoint(x: x, y: base + by(x) + d))
                c.addLine(to: CGPoint(x: w, y: base + by(w) + d))
                c.addLine(to: CGPoint(x: w, y: base + by(w) + d + t))
                c.addLine(to: CGPoint(x: x, y: base + by(x) + d + t))
                c.closePath()
                c.fillPath()
            }
            beam(a.x - sp * 0.07, z.x + sp * 0.07, 0)
            for level in 1...2 {
                var k = 0
                while k < g.count {
                    guard ev[g[k]].value >= level + 3 else {
                        k += 1
                        continue
                    }
                    var m = k
                    while m + 1 < g.count, ev[g[m + 1]].value >= level + 3 { m += 1 }
                    let x = tips[g[k]]!.x
                    if m > k {
                        beam(x, tips[g[m]]!.x, level)
                    } else if k > 0 {
                        beam(x - 1.1 * sp, x, level)
                    } else {
                        beam(x, x + 1.1 * sp, level)
                    }
                    k = m + 1
                }
            }
        }
        // A 3 over every beat of triplets.
        for (_, l) in Dictionary(grouping: ev.indices.filter { ev[$0].triplet }, by: { Int(ev[$0].at + 1e-6) }) {
            let x = (at(ev[l.first!].at) + at(ev[l.last!].at) + wide) / 2
            let ys = l.compactMap { tips[$0]?.y } + [y]
            text("3", 8, .medium, CGPoint(x: x, y: min(y, ys.min()!) - 2.0 * sp), c, center: true)
        }
    }
    private func head(_ h: Score.Head, _ value: Int, _ p: CGPoint, _ wide: CGFloat, _ c: CGContext) {
        if h.cross {
            let r = 0.5 * sp
            line(CGPoint(x: p.x - r, y: p.y - r), CGPoint(x: p.x + r, y: p.y + r), sp * 0.18, c)
            line(CGPoint(x: p.x - r, y: p.y + r), CGPoint(x: p.x + r, y: p.y - r), sp * 0.18, c)
            return
        }
        c.saveGState()
        c.translateBy(x: p.x, y: p.y)
        if value > 0 { c.rotate(by: -0.38) }
        let w = value == 0 ? wide * 1.3 : wide
        let r = CGRect(x: -w / 2, y: -0.43 * sp, width: w, height: 0.86 * sp)
        if value >= 2 {
            c.fillEllipse(in: r)
        } else {
            // Hollow, with a slanted hole.
            c.addEllipse(in: r)
            c.saveGState()
            c.rotate(by: value == 0 ? 0.9 : -0.1)
            c.addEllipse(
                in: value == 0
                    ? CGRect(x: -0.42 * sp, y: -0.27 * sp, width: 0.84 * sp, height: 0.54 * sp)
                    : CGRect(x: -w * 0.42, y: -0.2 * sp, width: w * 0.84, height: 0.4 * sp))
            c.restoreGState()
            c.fillPath(using: .evenOdd)
        }
        c.restoreGState()
    }
    private func rest(_ e: Score.Event, _ x: CGFloat, _ y: CGFloat, _ c: CGContext) {
        switch e.value {
        case 0: c.fill(CGRect(x: x, y: y + sp, width: 1.4 * sp, height: 0.5 * sp))
        case 1: c.fill(CGRect(x: x, y: y + 1.5 * sp, width: 1.4 * sp, height: 0.5 * sp))
        case 2:
            // The squiggle of a quarter rest, drawn since the Mac's symbol font has none.
            func p(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: x + u * sp, y: y + (0.55 + v) * sp) }
            c.move(to: p(0.15, 0))
            c.addLine(to: p(0.95, 1.0))
            c.addCurve(to: p(1.0, 2.05), control1: p(0.55, 1.45), control2: p(0.6, 1.6))
            c.addCurve(to: p(0.62, 2.9), control1: p(0.35, 1.8), control2: p(0.2, 2.4))
            c.addCurve(to: p(0.75, 1.75), control1: p(-0.35, 2.35), control2: p(-0.05, 1.35))
            c.addLine(to: p(0.1, 0.95))
            c.addCurve(to: p(0.15, 0), control1: p(0.5, 0.6), control2: p(0.45, 0.4))
            c.closePath()
            c.fillPath()
        default:
            // An eighth rest has one dot on its stem, shorter ones have more.
            let n = e.value - 2
            let foot = CGPoint(x: x + 0.35 * sp, y: y + (n > 1 ? 4 : 3) * sp)
            let head = CGPoint(x: x + 1.15 * sp, y: y + 1.15 * sp - CGFloat(max(0, n - 2)) * sp)
            line(head, foot, sp * 0.16, c)
            for k in 0..<n {
                let v = CGFloat(k) * sp
                let on = head.x + (foot.x - head.x) * v / (foot.y - head.y)
                let d = CGPoint(x: on - 0.85 * sp, y: head.y + v + 0.12 * sp)
                c.fillEllipse(in: CGRect(x: d.x - 0.27 * sp, y: d.y - 0.27 * sp, width: 0.54 * sp, height: 0.54 * sp))
                c.setLineWidth(sp * 0.16)
                c.move(to: CGPoint(x: d.x, y: d.y + 0.2 * sp))
                c.addQuadCurve(to: CGPoint(x: on, y: head.y + v), control: CGPoint(x: d.x + 0.6 * sp, y: d.y + 0.4 * sp))
                c.strokePath()
            }
        }
        if e.dots > 0 { c.fillEllipse(in: CGRect(x: x + 1.7 * sp, y: y + 1.3 * sp, width: 0.4 * sp, height: 0.4 * sp)) }
    }
    func pdf() -> Data {
        let d = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let to = CGDataConsumer(data: d), let c = CGContext(consumer: to, mediaBox: &box, [kCGPDFContextTitle: title] as CFDictionary)
        else { return Data() }
        for n in pages.indices {
            c.beginPDFPage(nil)
            c.translateBy(x: 0, y: size.height)
            c.scaleBy(x: 1, y: -1)
            draw(n, c)
            c.endPDFPage()
        }
        c.closePDF()
        return d as Data
    }
}
