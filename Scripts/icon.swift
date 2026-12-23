// Draws the app icon: four beats rising out of the grid, one of them lit.
import AppKit
let out = CommandLine.arguments[1]
for (px, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"), (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let s = CGFloat(px) / 1024
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: NSRect(x: x * s, y: y * s, width: w * s, height: h * s), xRadius: rad * s, yRadius: rad * s) }
    NSGradient(starting: NSColor(red: 0.22, green: 0.24, blue: 0.29, alpha: 1), ending: NSColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1))!.draw(in: box(100, 100, 824, 824, 185), angle: -90)
    let hues = [NSColor(red: 0.96, green: 0.55, blue: 0.44, alpha: 1), NSColor(red: 0.42, green: 0.72, blue: 0.95, alpha: 1), NSColor(red: 1, green: 0.76, blue: 0.42, alpha: 1), NSColor(red: 0.55, green: 0.83, blue: 0.56, alpha: 1)]
    for (i, h) in [330.0, 210, 470, 270].enumerated() {
        let x = 222 + CGFloat(i) * 152
        NSColor.white.withAlphaComponent(0.07).setFill(); box(x, 262, 124, 500, 34).fill()
        hues[i].setFill(); box(x, 262, 124, h, 34).fill()
    }
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
