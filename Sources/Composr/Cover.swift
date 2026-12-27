import AppKit
import ComposrCore
import SwiftUI
import UniformTypeIdentifiers

/// The song's cover. It's kept in the song's folder and goes into every file that's exported.
extension AppModel {
    private var coverURL: URL? { store?.url.appendingPathComponent("cover.jpg") }
    var cover: Data? {
        _ = covers
        return coverURL.flatMap { try? Data(contentsOf: $0) }
    }
    /// Cut square from the middle, and no larger than music services ask for.
    static func square(_ u: URL, _ most: Int = 3000) -> Data? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil),
            let i = CGImageSourceCreateThumbnailAtIndex(
                s, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: most * 2,
                ] as CFDictionary)
        else { return nil }
        let side = min(i.width, i.height)
        let to = min(side, most)
        guard let cut = i.cropping(to: CGRect(x: (i.width - side) / 2, y: (i.height - side) / 2, width: side, height: side)),
            let c = CGContext(
                data: nil, width: to, height: to, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: to, height: to))
        c.interpolationQuality = .high
        c.draw(cut, in: CGRect(x: 0, y: 0, width: to, height: to))
        guard let done = c.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: done).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }
    @discardableResult func setCover(_ u: URL?) -> Bool {
        guard let to = coverURL else { return false }
        defer { covers += 1 }
        guard let u else {
            try? FileManager.default.trashItem(at: to, resultingItemURL: nil)
            return true
        }
        guard let d = Self.square(u), (try? d.write(to: to, options: .atomic)) != nil else {
            notice = "\(u.lastPathComponent) isn\u{2019}t a picture that can be read."
            return false
        }
        return true
    }
}
/// Shows the cover, and takes another one by dropping or choosing it.
struct CoverWell: View {
    @Environment(AppModel.self) private var app
    @State private var over = false
    var body: some View {
        let c = app.cover.flatMap(NSImage.init(data:))
        LabeledContent("Cover") {
            HStack(spacing: 10) {
                Button {
                    let p = NSOpenPanel()
                    p.allowedContentTypes = [.image]
                    p.message = "Choose a cover. It\u{2019}s cut square from the middle."
                    if p.runModal() == .OK, let u = p.url { app.setCover(u) }
                } label: {
                    Group {
                        if let c {
                            Image(nsImage: c).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        }
                    }.frame(width: 44, height: 44).background(.quaternary).clipShape(RoundedRectangle(cornerRadius: 6)).overlay {
                        if over { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2) }
                    }
                }.buttonStyle(.plain).help("Click to choose a picture, or drop one here").accessibilityLabel(
                    c == nil ? "Choose a cover" : "Change the cover")
                if c != nil { Button("Remove") { app.setCover(nil) } }
            }
        }.onDrop(of: [.fileURL], isTargeted: $over) { l in
            guard let i = l.first else { return false }
            _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in app.setCover(u) } } }
            return true
        }
    }
}
