import AppKit
import QuartzCore
import SwiftUI

// Drawing for the menu-bar cup and the Dock tile ring.

enum MenuBarIcon {
    private static let pulseKey = "pulse"

    /// A template image, so it follows the menu bar tint. Done is a filled cup
    /// with a check mark cut out of it.
    static func image(_ state: IconState, description: String) -> NSImage? {
        let name = state == .idle ? "cup.and.saucer" : "cup.and.saucer.fill"
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let cup = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(config) else { return nil }
        let image = state == .done ? checked(cup) : cup
        image.accessibilityDescription = description
        image.isTemplate = true
        return image
    }

    private static func checked(_ cup: NSImage) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 7, weight: .black)
        guard let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return cup }
        return NSImage(size: cup.size, flipped: false) { rect in
            cup.draw(in: rect)
            // Centred on the cup's body, which sits left of the handle and above the saucer.
            let origin = NSPoint(x: rect.width * 0.42 - check.size.width / 2,
                                 y: rect.height * 0.6 - check.size.height / 2)
            check.draw(in: NSRect(origin: origin, size: check.size),
                       from: .zero, operation: .destinationOut, fraction: 1)
            return true
        }
    }

    /// A gentle fade in and out. Safe to call on every refresh.
    static func setPulsing(_ pulsing: Bool, on view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        guard pulsing else { return layer.removeAnimation(forKey: pulseKey) }
        guard layer.animation(forKey: pulseKey) == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1.0
        pulse.toValue = 0.45
        pulse.duration = 1.2
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(pulse, forKey: pulseKey)
    }
}

/// A static progress ring over the app icon on the Dock tile. The tile is only
/// visible while the app is a regular app, which is while Settings is open.
@MainActor
final class DockProgress {
    private var shown: Double?

    /// 0...1 draws the ring; nil restores the plain icon.
    func set(fraction: Double?) {
        let next = fraction.map { min(max($0, 0), 1) }
        guard next != shown else { return }
        shown = next
        let tile = NSApp.dockTile
        tile.contentView = next.map { DockRingView(fraction: $0, size: tile.size) }
        tile.display()
    }

    /// For when the Dock icon has only just appeared.
    func redraw() { NSApp.dockTile.display() }
}

private final class DockRingView: NSView {
    private let fraction: Double

    init(fraction: Double, size: NSSize) {
        self.fraction = fraction
        super.init(frame: NSRect(origin: .zero, size: size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage.draw(in: bounds)
        let side = min(bounds.width, bounds.height)
        let width = side * 0.09
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius = (side - width) / 2 - side * 0.02

        func stroke(to end: Double, color: NSColor) {
            let path = NSBezierPath()
            // Clockwise from twelve o'clock.
            path.appendArc(withCenter: center, radius: radius, startAngle: 90,
                           endAngle: 90 - 360 * CGFloat(end), clockwise: true)
            path.lineWidth = width
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }
        stroke(to: 1, color: NSColor.black.withAlphaComponent(0.55))
        if fraction > 0 { stroke(to: fraction, color: NSColor(Theme.accent)) }
    }
}
