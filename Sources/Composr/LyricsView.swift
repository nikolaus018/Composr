import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI

/// Your words, with how many syllables each line has and which lines rhyme. Claude can offer words and lines; you decide what goes in.
struct LyricsPanel: View {
    @Environment(AppModel.self) private var app
    @State private var line = 0
    /// Something was asked from here, so the answer belongs here too.
    @State private var asked = false
    var body: some View {
        let a = app.assistant
        let chat = a.chat
        let words = app.lyrics ?? ""
        let lines = words.components(separatedBy: "\n")
        let now = lines.indices.contains(line) ? Lyrics.words(lines[line]).trimmingCharacters(in: .whitespaces) : ""
        let ready = Chat.claude != nil && chat.signedIn != false
        let sings = app.singing && !words.isEmpty  // without words there's nothing to sing, only something to write
        VStack(spacing: 0) {
            HStack {
                Picker("Lyrics", selection: Binding(get: { sings }, set: { app.singing = $0 })) {
                    Text("Write").tag(false)
                    Text("Sing").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(words.isEmpty).help(
                    "Write the words, or follow them while the song plays")
                Spacer()
                if sings {
                    SingTools()
                } else {
                    // Without the picture where the column is narrow: too wide, it pushed everything here out of line.
                    ViewThatFits(in: .horizontal) {
                        headings.labelStyle(.titleAndIcon)
                        headings.labelStyle(.titleOnly)
                    }.help("Add a heading like Verse or Hook")
                }
            }.padding(.horizontal, 14).padding(.bottom, 8)
            if sings {
                SingView()
            } else {
                LyricsText(text: words, line: $line) { t in app.edit("lyrics", label: "Edit Lyrics") { $0.lyrics = t.isEmpty ? nil : t } }
                    .padding(.trailing, 9)
                    .overlay(alignment: .topLeading) {
                        if words.isEmpty {
                            Text("Write your lyrics here.\n\nThe number beside a line is its syllables. Lines with the same color rhyme.")
                                .foregroundStyle(.tertiary).padding(.leading, 47).padding(.top, 8).padding(.trailing, 14).allowsHitTesting(
                                    false)
                        }
                    }
                Divider()
                if !a.words.isEmpty {
                    ViewThatFits(in: .vertical) {
                        sets(a.words)
                        ScrollView { sets(a.words) }
                    }.frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true).background(Look.panel)
                }
                if chat.busy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Thinking…").foregroundStyle(.secondary)
                        Spacer()
                        Button("Stop") { chat.cancel() }.controlSize(.small)
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }
                if !app.usesClaude {
                    // Without Claude the words are all yours, and the page is only for them.
                } else if ready {
                    HStack(spacing: 6) {
                        ask("Rhymes", "Words that rhyme with the end of this line", now) {
                            "Offer 8 to 12 words or short phrases that rhyme with the end of line \(line + 1) of my lyrics (\"\(now)\") and fit what the song is about. Mix clean and near rhymes, no obvious ones first. Use the lyrics tool with kind words."
                        }
                        ask("Next Line", "Ideas for what comes after this line", now) {
                            "Offer 4 possible next lines after line \(line + 1) of my lyrics (\"\(now)\"). Match my voice, language and the syllable count nearby. Each should take the thought somewhere different. Use the lyrics tool with kind next."
                        }
                        ask("Rework", "Other ways to say this line", now) {
                            "Offer 4 other ways to say line \(line + 1) of my lyrics (\"\(now)\"): same meaning, same rhyme, about the same syllables, more concrete and less expected. Use the lyrics tool with kind replace."
                        }
                        ask("Flow", "Does this line fit the beat?", now) {
                            "Check how line \(line + 1) of my lyrics (\"\(now)\") sits on my beat: tempo, bars, syllables against the lines around it. If it’s too full or too empty, offer 3 versions that sit better with the lyrics tool and kind replace. Say in one short sentence what was off."
                        }
                    }.controlSize(.small).disabled(chat.busy || chat.signedIn != true).padding(.horizontal, 14).padding(.vertical, 10)
                    if asked, !chat.busy, let l = chat.lines.last, !l.mine {
                        Text(l.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).padding(.horizontal, 14).padding(.bottom, 10)
                    }
                } else {
                    Text(
                        Chat.claude == nil
                            ? "Install Claude Code to get rhymes and line ideas here."
                            : "Sign in to Claude to get rhymes and line ideas here."
                    ).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
            }
        }.onAppear {
            chat.checkSignIn()
            if words.isEmpty { app.singing = false }
        }.onChange(of: words.isEmpty) { if words.isEmpty { app.singing = false } }  // whoever writes the first word stays with writing
    }
    private func ask(_ t: String, _ help: String, _ now: String, _ q: @escaping () -> String) -> some View {
        Button {
            app.assistant.words = []
            asked = true
            app.assistant.chat.ask(q(), shown: "\(t): \(now)")
        } label: {
            Text(t).frame(maxWidth: .infinity)
        }.buttonStyle(.bordered).disabled(now.isEmpty || Lyrics.isHeading(now)).help(help)
    }
    private func sets(_ l: [Assistant.Words]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(l.enumerated()), id: \.1.id) { i, o in
                if i > 0 { Divider().padding(.horizontal, 14) }
                offers(o)
            }
        }
    }
    private func offers(_ o: Assistant.Words) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(
                    "\(Text(["words": "Rhymes for", "next": "After", "replace": "Instead of"][o.kind] ?? "").fontWeight(.semibold)) \u{201C}\(Lyrics.words(o.about).trimmingCharacters(in: .whitespaces))\u{201D}"
                ).font(.subheadline)
                Spacer()
                Button("Close", systemImage: "xmark") { app.assistant.words.removeAll { $0.id == o.id } }.labelStyle(.iconOnly).buttonStyle(
                    .borderless)
            }.foregroundStyle(.secondary).lineLimit(1)
            if o.kind == "words" {
                Wrap(spacing: 6) {
                    ForEach(o.items, id: \.self) { w in
                        Button(w) { LyricsText.insert(w) }.buttonStyle(.bordered).controlSize(.small).help("Put this where the cursor is")
                    }
                }
            } else {
                ForEach(o.items, id: \.self) { l in
                    Button {
                        use(l, o)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(l).multilineTextAlignment(.leading)
                            Spacer(minLength: 6)
                            Text("\(Lyrics.syllables(l))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }.padding(.horizontal, 10).padding(.vertical, 6).background(.quinary, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(Plain()).help(o.kind == "next" ? "Put this under that line" : "Use this instead")
                }
            }
        }.padding(14)
    }
    private func use(_ l: String, _ o: Assistant.Words) {
        var x = (app.song.lyrics ?? "").components(separatedBy: "\n")
        let a = app.assistant
        // The line may have moved since, or be gone.
        guard
            let at = x.indices.contains(o.line) && (o.about.isEmpty || x[o.line] == o.about)
                ? o.line : x.indices.filter({ x[$0] == o.about }).min(by: { abs($0 - o.line) < abs($1 - o.line) })
        else {
            app.notice = "That line has changed since, so there’s nothing to replace."
            a.words.removeAll { $0.id == o.id }
            return
        }
        if o.kind == "next" {
            x.insert(l, at: at + 1)
        } else {
            let cue = x[at].dropLast(Lyrics.words(x[at]).count)
            x[at] = cue + l
        }
        app.edit(label: "Use Line") { $0.lyrics = x.joined(separator: "\n") }
        if o.kind == "next" { line = at + 1 }
        a.words = a.words.filter { $0.id != o.id }.map { w in
            var w = w
            if o.kind == "next", w.line > at { w.line += 1 }
            if o.kind != "next", w.line == at { w.about = x[at] }
            return w
        }
    }
    private var headings: some View {
        Menu("Add Heading", systemImage: "text.badge.plus") {
            ForEach(["Intro", "Verse", "Hook", "Bridge", "Outro"], id: \.self) { h in Button(h) { heading(h) } }
        }.menuStyle(.button).buttonStyle(.bordered).fixedSize()
    }
    private func heading(_ h: String) {
        let t = app.song.lyrics ?? ""
        app.edit(label: "Add Heading") {
            $0.lyrics = t + (t.isEmpty ? "" : t.hasSuffix("\n\n") ? "" : t.hasSuffix("\n") ? "\n" : "\n\n") + "[\(h)]\n"
        }
        LyricsText.focus(atEnd: true)
    }
}

/// A plain text editor with a margin for syllables and rhymes.
struct LyricsText: NSViewRepresentable {
    var text: String, line: Binding<Int>, set: (String) -> Void
    /// The editor on screen, for words that are clicked beside it.
    @MainActor private static weak var editor: NSTextView?
    /// The cursor is in the words, and not in some other text.
    @MainActor static var typing: Bool { editor.map { $0.window != nil && $0.window?.firstResponder === $0 } ?? false }
    /// Whoever opens the lyrics by key wants to write. Without this the letters would play the drums.
    @MainActor static func focus(atEnd: Bool = false) {
        Task {
            var held = 0
            for _ in 0..<14 {
                if typing {
                    // While the panel slides in, SwiftUI can take the cursor away once more. It's done when it stays.
                    held += 1
                    if held > 5 { return }
                } else if NSApp.currentEvent?.type == .leftMouseDown {
                    return
                } else if let v = editor, let w = v.window {
                    held = 0
                    w.makeFirstResponder(v)
                    if atEnd {
                        let n = (v.string as NSString).length
                        v.setSelectedRange(NSRange(location: n, length: 0))
                        v.scrollRangeToVisible(NSRange(location: n, length: 0))
                    }
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
    /// Puts a word where the cursor is, with a space before it if it needs one. Its own undo takes it back.
    @MainActor static func insert(_ w: String) {
        guard let v = editor else { return }
        let s = v.string as NSString
        let r = v.selectedRange()
        let gap =
            r.location > 0
            && !(s.substring(with: NSRange(location: r.location - 1, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        v.window?.makeFirstResponder(v)
        v.insertText((gap ? " " : "") + w, replacementRange: r)
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LyricsText
        weak var margin: Margin?
        init(_ p: LyricsText) { parent = p }
        /// The words have an undo of their own. Shared with the window, steps from an earlier text could be applied to this one and eat it.
        let undo = UndoManager()
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
        /// Undo goes line by line. macOS takes everything typed in one go back at once, which could be the whole verse.
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            if s == #selector(NSResponder.insertNewline(_:)) { v.breakUndoCoalescing() }
            return false
        }
        func textDidChange(_ n: Notification) {
            guard let v = n.object as? NSTextView else { return }
            parent.set(v.string)
            LyricsText.quieten(v)
            margin?.needsDisplay = true
        }
        func textViewDidChangeSelection(_ n: Notification) {
            guard let v = n.object as? NSTextView else { return }
            let at = v.selectedRange().location
            let s = v.string as NSString
            let l = s.substring(to: min(at, s.length)).components(separatedBy: "\n").count - 1
            if l != parent.line.wrappedValue { DispatchQueue.main.async { self.parent.line.wrappedValue = l } }
            margin?.current = l
            margin?.needsDisplay = true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSScrollView()
        s.hasVerticalScroller = true
        s.scrollerStyle = .overlay
        s.drawsBackground = false
        let store = NSTextStorage()
        let lm = NSLayoutManager()
        let box = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        store.addLayoutManager(lm)
        box.widthTracksTextView = true
        lm.addTextContainer(box)
        let v = NSTextView(frame: .zero, textContainer: box)
        v.isVerticallyResizable = true
        v.isHorizontallyResizable = false
        v.autoresizingMask = [.width]
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.isRichText = false
        v.allowsUndo = true
        v.font = .systemFont(ofSize: 14)
        v.textColor = .labelColor
        v.drawsBackground = false
        v.textContainerInset = NSSize(width: 0, height: 8)
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.delegate = context.coordinator
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
        v.defaultParagraphStyle = p
        v.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
        v.string = text
        LyricsText.editor = v
        s.documentView = v
        let m = Margin(s, v)
        s.verticalRulerView = m
        s.hasVerticalRuler = true
        s.rulersVisible = true
        context.coordinator.margin = m
        return s
    }
    /// Places in the song are written smaller than the words they belong to.
    static func quieten(_ v: NSTextView) {
        guard let lm = v.layoutManager else { return }
        let all = v.string as NSString
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: all.length))
        var at = 0
        for l in v.string.components(separatedBy: "\n") {
            let n = (l as NSString).length
            let w = (Lyrics.words(l) as NSString).length
            if w < n {
                lm.addTemporaryAttribute(
                    .foregroundColor, value: NSColor.secondaryLabelColor, forCharacterRange: NSRange(location: at, length: n - w))
            }
            at += n + 1
        }
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        defer { if let v = s.documentView as? NSTextView { LyricsText.quieten(v) } }
        context.coordinator.parent = self
        guard let v = s.documentView as? NSTextView else { return }
        if v.string != text, !v.hasMarkedText() {
            let r = v.selectedRange()
            v.string = text
            context.coordinator.undo.removeAllActions()
            v.setSelectedRange(NSRange(location: min(r.location, (text as NSString).length), length: 0))
        }
        context.coordinator.margin?.needsDisplay = true
    }
    final class Margin: NSRulerView {
        weak var text: NSTextView?
        var current = 0
        init(_ s: NSScrollView, _ t: NSTextView) {
            text = t
            super.init(scrollView: s, orientation: .verticalRuler)
            clientView = t
            ruleThickness = 42
            clipsToBounds = true
        }
        required init(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func draw(_ r: NSRect) { drawHashMarksAndLabels(in: r) }
        override func drawHashMarksAndLabels(in r: NSRect) {
            guard let v = text, let lm = v.layoutManager else { return }
            let lines = v.string.components(separatedBy: "\n")
            let rhyme = Lyrics.rhymes(lines)
            let y0 = convert(NSPoint.zero, from: v).y + v.textContainerInset.height
            var at = 0
            for (i, l) in lines.enumerated() {
                let n = (l as NSString).length
                let end = (v.string as NSString).length
                let f =
                    at < end
                    ? lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: at), effectiveRange: nil) : lm.extraLineFragmentRect
                at += n + 1
                let y = y0 + f.minY
                if y > bounds.maxY || y < -30 { continue }
                let c = Lyrics.syllables(l)
                if c > 0 {
                    let t = NSAttributedString(
                        string: "\(c)",
                        attributes: [
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: i == current ? .semibold : .regular),
                            .foregroundColor: i == current ? NSColor.labelColor : .tertiaryLabelColor,
                        ])
                    t.draw(at: NSPoint(x: 24 - t.size().width, y: y + 2))
                }
                if let g = rhyme[i] {
                    NSColor(Look.hue(g)).setFill()
                    NSBezierPath(roundedRect: NSRect(x: 30, y: y + 3, width: 4, height: 13), xRadius: 2, yRadius: 2).fill()
                }
            }
        }
    }
}
