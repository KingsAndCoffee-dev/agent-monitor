import AppKit

// Renders the Agent Monitor app icon (dark squircle, teal coffee cup) into an
// .iconset folder. build.sh runs this, then iconutil turns it into AppIcon.icns.
// Usage: swift make-icon.swift <output.iconset>

func render(pixels: Int) -> Data? {
    let s = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }

    // Standard macOS icon grid: the artwork fills 80% of the canvas.
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let squircle = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.12, blue: 0.14, alpha: 1),
               ending: NSColor(srgbRed: 0.055, green: 0.063, blue: 0.075, alpha: 1))?
        .draw(in: squircle, angle: -90)
    NSColor.white.withAlphaComponent(0.10).setStroke()
    squircle.lineWidth = max(1, s * 0.004)
    squircle.stroke()

    let accent = NSColor(srgbRed: 0.239, green: 0.839, blue: 0.776, alpha: 1)   // Theme.accent, 0x3DD6C6
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.46, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [accent]))
    if let cup = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let size = cup.size
        cup.draw(in: NSRect(x: (s - size.width) / 2, y: (s - size.height) / 2 - s * 0.01,
                            width: size.width, height: size.height))
    }
    return rep.representation(using: .png, properties: [:])
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(2)
}
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        guard let data = render(pixels: base * scale) else { exit(1) }
        try data.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
    }
}
