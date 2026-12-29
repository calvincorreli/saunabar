import AppKit

/// Pre-renders a crisp Retina animated red/yellow flame (non-template) for active heating
/// and a clean monochrome template flame for when the sauna is off.
enum MenuBarFlameRenderer {
    static let frameCount = 8

    static let activeFrames: [NSImage] = (0..<frameCount).map { renderActiveFrame(index: $0) }
    static let inactiveImage: NSImage = renderInactiveTemplate()

    private static let iconSize = NSSize(width: 16, height: 18)

    private static func renderActiveFrame(index: Int) -> NSImage {
        let phase = (Double(index) / Double(frameCount)) * 2.0 * .pi
        let sway = CGFloat(sin(phase)) * 1.35
        let stretch = CGFloat(cos(phase * 2.0)) * 0.75
        let innerSway = CGFloat(sin(phase + 1.1)) * 0.95
        let innerStretch = CGFloat(sin(phase * 2.0 + 0.6)) * 0.65

        let image = NSImage(size: iconSize, flipped: false) { rect in
            let w = rect.width
            let h = rect.height
            let cx = w / 2.0

            // Outer flame silhouette (vivid crimson-red base -> fiery orange tip)
            let outer = NSBezierPath()
            let baseY: CGFloat = 1.4
            let tipY: CGFloat = h - 1.3 + stretch
            let tipX: CGFloat = cx + sway

            outer.move(to: NSPoint(x: cx, y: baseY))
            // Right belly up to flickering tip
            outer.curve(
                to: NSPoint(x: w - 1.6, y: h * 0.38),
                controlPoint1: NSPoint(x: cx + 4.4, y: baseY),
                controlPoint2: NSPoint(x: w - 1.4, y: h * 0.16)
            )
            outer.curve(
                to: NSPoint(x: tipX, y: tipY),
                controlPoint1: NSPoint(x: w - 1.8, y: h * 0.62),
                controlPoint2: NSPoint(x: tipX + 2.8, y: h * 0.78)
            )
            // Left side down to base with a subtle side lick
            outer.curve(
                to: NSPoint(x: 2.0, y: h * 0.42),
                controlPoint1: NSPoint(x: tipX - 3.6, y: h * 0.74),
                controlPoint2: NSPoint(x: 1.8, y: h * 0.62)
            )
            outer.curve(
                to: NSPoint(x: cx, y: baseY),
                controlPoint1: NSPoint(x: 2.1, y: h * 0.16),
                controlPoint2: NSPoint(x: cx - 4.4, y: baseY)
            )
            outer.close()

            let outerGrad = NSGradient(colorsAndLocations:
                (NSColor(calibratedRed: 0.90, green: 0.12, blue: 0.08, alpha: 1.0), 0.0),
                (NSColor(calibratedRed: 1.00, green: 0.34, blue: 0.04, alpha: 1.0), 0.55),
                (NSColor(calibratedRed: 1.00, green: 0.64, blue: 0.05, alpha: 1.0), 1.0)
            )
            outerGrad?.draw(in: outer, angle: 90)

            // Inner glowing yellow core flame
            let inner = NSBezierPath()
            let innerBaseY: CGFloat = 2.6
            let innerTipY: CGFloat = h * 0.64 + innerStretch
            let innerTipX: CGFloat = cx + innerSway

            inner.move(to: NSPoint(x: cx, y: innerBaseY))
            inner.curve(
                to: NSPoint(x: cx + 3.1, y: h * 0.32),
                controlPoint1: NSPoint(x: cx + 2.4, y: innerBaseY),
                controlPoint2: NSPoint(x: cx + 3.2, y: h * 0.21)
            )
            inner.curve(
                to: NSPoint(x: innerTipX, y: innerTipY),
                controlPoint1: NSPoint(x: cx + 3.0, y: h * 0.46),
                controlPoint2: NSPoint(x: innerTipX + 1.4, y: h * 0.56)
            )
            inner.curve(
                to: NSPoint(x: cx - 3.0, y: h * 0.33),
                controlPoint1: NSPoint(x: innerTipX - 1.6, y: h * 0.54),
                controlPoint2: NSPoint(x: cx - 3.1, y: h * 0.46)
            )
            inner.curve(
                to: NSPoint(x: cx, y: innerBaseY),
                controlPoint1: NSPoint(x: cx - 3.0, y: h * 0.21),
                controlPoint2: NSPoint(x: cx - 2.4, y: innerBaseY)
            )
            inner.close()

            let innerGrad = NSGradient(colorsAndLocations:
                (NSColor(calibratedRed: 1.00, green: 0.78, blue: 0.04, alpha: 1.0), 0.0),
                (NSColor(calibratedRed: 1.00, green: 0.94, blue: 0.45, alpha: 1.0), 0.7),
                (NSColor(calibratedRed: 1.00, green: 0.99, blue: 0.80, alpha: 1.0), 1.0)
            )
            innerGrad?.draw(in: inner, angle: 90)

            return true
        }
        image.isTemplate = false
        return image
    }

    private static func renderInactiveTemplate() -> NSImage {
        let image = NSImage(size: iconSize, flipped: false) { rect in
            if let symbol = NSImage(systemSymbolName: "flame", accessibilityDescription: "Sauna") {
                let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
                let configured = symbol.withSymbolConfiguration(cfg) ?? symbol
                let sz = configured.size
                let drawRect = NSRect(
                    x: (rect.width - sz.width) / 2.0,
                    y: (rect.height - sz.height) / 2.0,
                    width: sz.width,
                    height: sz.height
                )
                configured.draw(in: drawRect)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
