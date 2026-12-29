import AppKit
import ComposrCore
import ComposrEngine
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
    /// The score of one track, or of all of them under each other.
    func score(_ t: ID?) -> [Score] {
        let l =
            t.map { x in song.parts.filter { $0.id == x } }
            ?? song.parts.filter { p in p.kind != .audio && !song.regions(on: p.id).isEmpty }
        return l.compactMap { song.score(of: $0.id, from: 0, to: song.totalBeats) }
    }
    static let paper: CGSize = {
        let p = NSPrintInfo.shared.paperSize
        return p.width > 100 ? p : CGSize(width: 595, height: 842)
    }()
}
/// Sheet music of a track or the whole song, to read along, print or save.
struct ScoreView: View {
    @Environment(AppModel.self) private var app
    @State private var track: ID?
    @State private var chosen = false
    var body: some View {
        let parts = app.isOpen ? app.score(track) : []
        let pages = ScorePages(title: app.song.name, parts: parts, size: AppModel.paper, sp: parts.count > 1 ? 4.6 : 6.4)
        Group {
            if parts.isEmpty || parts[0].bars.isEmpty {
                ContentUnavailableView(
                    "Nothing to Read Yet", systemImage: "music.note",
                    description: Text("Tracks with notes or drums are written as sheet music here."))
            } else {
                GeometryReader { g in
                    let k = max(0.4, min(1.8, (g.size.width - 40) / pages.size.width))
                    ScrollViewReader { s in
                        ScrollView {
                            LazyVStack(spacing: 20) {
                                ForEach(pages.pages.indices, id: \.self) { n in ScorePage(pages: pages, n: n, scale: k).id(n) }
                            }.padding(20).frame(maxWidth: .infinity)
                        }.onChange(of: app.playing) {
                            if app.playing, let i = here(parts[0]), let p = pages.rect(bar: i)?.page {
                                withAnimation(Look.still ? nil : .default) { s.scrollTo(p, anchor: .top) }
                            }
                        }
                    }
                }
            }
        }.background(Color(nsColor: .underPageBackgroundColor)).toolbar {
            ToolbarItem {
                Picker("Track", selection: $track) {
                    Text("All Tracks").tag(ID?.none)
                    Divider()
                    ForEach(app.song.parts.filter { $0.kind != .audio }) { Text($0.name).tag(ID?.some($0.id)) }
                }.fixedSize()
            }
            ToolbarItem {
                Button("Save as PDF", systemImage: "square.and.arrow.down") { save(pages) }.disabled(parts.isEmpty).help("Save as a PDF")
            }
            ToolbarItem {
                Button("Print", systemImage: "printer") { ScorePaper.run(pages) }.disabled(parts.isEmpty).keyboardShortcut("p").help(
                    "Print (⌘P)")
            }
        }.navigationTitle(app.isOpen ? app.song.name : "Score").task(id: app.printing) {
            guard app.printing else { return }
            // The window has to be there first, or there's nothing to hang the print window on.
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled, app.printing else { return }
            app.printing = false
            if parts.isEmpty { beep() } else { ScorePaper.run(pages) }
        }.onAppear {
            if !chosen { track = app.track.flatMap { $0.kind == .audio || $0.kind == .bus ? nil : $0.id } }
            chosen = true
        }.onDisappear { (app.scoring, app.printing) = (false, false) }
    }
    private func here(_ s: Score) -> Int? {
        let b = app.engine.beat()
        return s.bars.firstIndex { b >= $0.at - 0.01 && b < $0.at + $0.length }
    }
    private func save(_ p: ScorePages) {
        let s = NSSavePanel()
        s.allowedContentTypes = [.pdf]
        s.nameFieldStringValue = app.song.name + (p.parts.count == 1 ? " – \(p.parts[0].name)" : "") + ".pdf"
        if s.runModal() == .OK, let u = s.url {
            do { try p.pdf().write(to: u, options: .atomic) } catch {
                app.notice = "Couldn\u{2019}t save the score: \(error.localizedDescription)"
            }
        }
    }
}
/// One sheet of paper. A click on a bar goes there in the song.
private struct ScorePage: View {
    @Environment(AppModel.self) private var app
    var pages: ScorePages, n: Int, scale: CGFloat
    var body: some View {
        Canvas(opaque: true) { c, _ in
            c.withCGContext { g in
                g.scaleBy(x: scale, y: scale)
                pages.draw(n, g)
            }
        }.overlay(alignment: .topLeading) {
            TimelineView(.periodic(from: .now, by: app.playing ? 0.1 : 60)) { _ in
                let b = app.engine.beat()
                if app.playing, !app.live.on, let i = pages.parts[0].bars.firstIndex(where: { b >= $0.at - 0.01 && b < $0.at + $0.length }),
                    let r = pages.rect(bar: i), r.page == n
                {
                    RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.16)).frame(
                        width: r.rect.width * scale, height: r.rect.height * scale
                    ).offset(
                        x: r.rect.minX * scale, y: r.rect.minY * scale)
                }
            }.allowsHitTesting(false)
        }.frame(width: pages.size.width * scale, height: pages.size.height * scale).shadow(color: .black.opacity(0.25), radius: 5, y: 2)
            .onTapGesture { p in
                if let i = pages.bar(at: CGPoint(x: p.x / scale, y: p.y / scale), page: n) { app.seek(pages.parts[0].bars[i].at) }
            }.accessibilityLabel("Page \(n + 1) of \(pages.pages.count): \(pages.parts.map(\.name).joined(separator: ", "))")
    }
}
/// Hands the pages to the system's print window.
private final class ScorePaper: NSView {
    private let pages: ScorePages
    init(_ p: ScorePages) {
        pages = p
        super.init(frame: NSRect(x: 0, y: 0, width: p.size.width, height: p.size.height * CGFloat(p.pages.count)))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func knowsPageRange(_ r: NSRangePointer) -> Bool {
        r.pointee = NSRange(location: 1, length: pages.pages.count)
        return true
    }
    override func rectForPage(_ n: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(n - 1) * pages.size.height, width: pages.size.width, height: pages.size.height)
    }
    override func draw(_ d: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        for n in pages.pages.indices where rectForPage(n + 1).intersects(d) {
            c.saveGState()
            c.translateBy(x: 0, y: CGFloat(n) * pages.size.height)
            pages.draw(n, c)
            c.restoreGState()
        }
    }
    static func run(_ p: ScorePages) {
        let i = NSPrintInfo.shared.copy() as! NSPrintInfo
        i.leftMargin = 0
        i.rightMargin = 0
        i.topMargin = 0
        i.bottomMargin = 0
        i.horizontalPagination = .fit
        i.isVerticallyCentered = false
        let o = NSPrintOperation(view: ScorePaper(p), printInfo: i)
        o.jobTitle = p.title
        o.run()
    }
}
