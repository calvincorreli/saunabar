import AppKit

/// Pre-renders Option D (Cedar-Slatted Sauna Box):
/// - Active: 8 smooth Retina frames (`isTemplate = false`) with warm box frame, cedar slats,
///   and an animated red-orange & yellow flickering flame.
/// - Off: crisp monochrome template image (`isTemplate = true`) with transparent cutouts so
///   macOS automatically renders it white in dark menu bars and dark in light menu bars.
enum MenuBarFlameRenderer {
    static let frameCount = 8

    static let activeFrames: [NSImage] = (0..<frameCount).map { renderActiveFrame(index: $0) }
    static let inactiveImage: NSImage = renderInactiveTemplate()

    private static let iconSize = NSSize(width: 18, height: 18)

    private static func organicFlamePath(
        cx: CGFloat,
        baseY: CGFloat,
        width: CGFloat,
        height: CGFloat,
        sway: CGFloat = 0
    ) -> NSBezierPath {
        let p = NSBezierPath()
        let hw = width / 2.0
        let tipX = cx + sway * 1.1
        let tipY = baseY + height

        p.move(to: NSPoint(x: cx, y: baseY))
        p.curve(
            to: NSPoint(x: cx + hw * 0.98, y: baseY + height * 0.36),
            controlPoint1: NSPoint(x: cx + hw * 0.70, y: baseY),
            controlPoint2: NSPoint(x: cx + hw * 1.05, y: baseY + height * 0.14)
        )
        p.curve(
            to: NSPoint(x: tipX + hw * 0.08, y: tipY),
            controlPoint1: NSPoint(x: cx + hw * 0.94, y: baseY + height * 0.64),
            controlPoint2: NSPoint(x: tipX + hw * 0.44, y: baseY + height * 0.82)
        )
        p.curve(
            to: NSPoint(x: cx - hw * 0.24, y: baseY + height * 0.56),
            controlPoint1: NSPoint(x: tipX - hw * 0.26, y: baseY + height * 0.84),
            controlPoint2: NSPoint(x: cx - hw * 0.18, y: baseY + height * 0.68)
        )
        p.curve(
            to: NSPoint(x: cx - hw * 0.54 + sway * 0.35, y: baseY + height * 0.68),
            controlPoint1: NSPoint(x: cx - hw * 0.34, y: baseY + height * 0.60),
            controlPoint2: NSPoint(x: cx - hw * 0.44, y: baseY + height * 0.68)
        )
        p.curve(
            to: NSPoint(x: cx - hw * 0.98, y: baseY + height * 0.33),
            controlPoint1: NSPoint(x: cx - hw * 0.82, y: baseY + height * 0.60),
            controlPoint2: NSPoint(x: cx - hw * 1.02, y: baseY + height * 0.48)
        )
        p.curve(
            to: NSPoint(x: cx, y: baseY),
            controlPoint1: NSPoint(x: cx - hw * 0.96, y: baseY + height * 0.12),
            controlPoint2: NSPoint(x: cx - hw * 0.68, y: baseY)
        )
        p.close()
        return p
    }

    private static func renderActiveFrame(index: Int) -> NSImage {
        let phase = (Double(index) / Double(frameCount)) * 2.0 * .pi
        let sway = CGFloat(sin(phase)) * 0.85
        let stretch = CGFloat(cos(phase * 2.0)) * 0.55
        let innerSway = CGFloat(sin(phase + 1.0)) * 0.6
        let innerStretch = CGFloat(sin(phase * 2.0 + 0.6)) * 0.45

        let image = NSImage(size: iconSize, flipped: false) { _ in
            // Outer sauna box frame
            let box = NSBezierPath(roundedRect: NSRect(x: 1.2, y: 1.2, width: 15.6, height: 15.6), xRadius: 3.4, yRadius: 3.4)
            NSColor(calibratedRed: 0.95, green: 0.30, blue: 0.08, alpha: 0.18).setFill()
            box.fill()

            // Horizontal cedar slats inside box
            NSColor(calibratedRed: 0.96, green: 0.68, blue: 0.42, alpha: 0.58).setStroke()
            for y in [4.6, 8.2, 11.8] as [CGFloat] {
                let slat = NSBezierPath()
                slat.move(to: NSPoint(x: 2.2, y: y))
                slat.line(to: NSPoint(x: 15.8, y: y))
                slat.lineWidth = 1.05
                slat.stroke()
            }

            // Clear a clean transparent halo around the flame so slats break cleanly behind it
            if let cg = NSGraphicsContext.current?.cgContext {
                cg.saveGState()
                cg.setBlendMode(.clear)
                let halo = organicFlamePath(cx: 9.0, baseY: 2.7, width: 10.4, height: 12.2 + stretch, sway: sway)
                halo.fill()
                cg.restoreGState()
            }

            // Re-stroke warm cedar-gold box border cleanly on top
            NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.64, alpha: 0.95).setStroke()
            box.lineWidth = 1.45
            box.stroke()

            // Animated red-orange outer flame
            let outer = organicFlamePath(cx: 9.0, baseY: 3.2, width: 9.0, height: 11.2 + stretch, sway: sway)
            let outerGrad = NSGradient(colorsAndLocations:
                (NSColor(calibratedRed: 0.90, green: 0.11, blue: 0.06, alpha: 1.0), 0.0),
                (NSColor(calibratedRed: 1.00, green: 0.36, blue: 0.03, alpha: 1.0), 0.52),
                (NSColor(calibratedRed: 1.00, green: 0.66, blue: 0.04, alpha: 1.0), 1.0)
            )
            outerGrad?.draw(in: outer, angle: 90)

            // Dancing golden-yellow inner flame core
            let inner = organicFlamePath(cx: 9.3, baseY: 3.8, width: 4.8, height: 6.3 + innerStretch, sway: innerSway)
            let innerGrad = NSGradient(colorsAndLocations:
                (NSColor(calibratedRed: 1.00, green: 0.80, blue: 0.04, alpha: 1.0), 0.0),
                (NSColor(calibratedRed: 1.00, green: 0.95, blue: 0.48, alpha: 1.0), 0.68),
                (NSColor(calibratedRed: 1.00, green: 0.99, blue: 0.86, alpha: 1.0), 1.0)
            )
            innerGrad?.draw(in: inner, angle: 90)

            return true
        }
        image.isTemplate = false
        return image
    }

    private static func renderInactiveTemplate() -> NSImage {
        let image = NSImage(size: iconSize, flipped: false) { _ in
            let ink = NSColor.black

            // Subtle horizontal cedar slats
            ink.withAlphaComponent(0.45).setStroke()
            for y in [4.6, 8.2, 11.8] as [CGFloat] {
                let slat = NSBezierPath()
                slat.move(to: NSPoint(x: 2.2, y: y))
                slat.line(to: NSPoint(x: 15.8, y: y))
                slat.lineWidth = 1.05
                slat.stroke()
            }

            // Clear slats behind the flame so the silhouette stays razor-sharp at 18pt
            if let cg = NSGraphicsContext.current?.cgContext {
                cg.saveGState()
                cg.setBlendMode(.clear)
                organicFlamePath(cx: 9.0, baseY: 2.8, width: 10.2, height: 12.0, sway: 0).fill()
                cg.restoreGState()
            }

            // Outer sauna box
            let box = NSBezierPath(roundedRect: NSRect(x: 1.2, y: 1.2, width: 15.6, height: 15.6), xRadius: 3.4, yRadius: 3.4)
            ink.setStroke()
            box.lineWidth = 1.45
            box.stroke()

            // Monochrome flame silhouette with transparent inner cutout
            ink.setFill()
            organicFlamePath(cx: 9.0, baseY: 3.3, width: 8.6, height: 10.8, sway: 0).fill()

            if let cg = NSGraphicsContext.current?.cgContext {
                cg.saveGState()
                cg.setBlendMode(.clear)
                organicFlamePath(cx: 9.3, baseY: 3.9, width: 3.9, height: 5.0, sway: 0).fill()
                cg.restoreGState()
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}
