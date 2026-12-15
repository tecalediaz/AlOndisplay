import Cocoa

struct DisplaySnapshot: Equatable {
    var active: Bool
    var fraction: CGFloat
    var warm: Bool
    var title: String
    var big: String
    var bigIsTime: Bool
    var subtitle: String
    var remaining: String?
    var indefinite: Bool
    /// Short state shown next to the title, such as "Tapa cerrada".
    var badge: String? = nil
    /// The command a session waits for, if it lasts until one exits.
    var task: String? = nil

    /// Whether the panel and the menu-bar mark show how much time is left.
    var showsProgress: Bool { active && !indefinite }

    /// Text beside the menu-bar icon: the countdown, ∞, or nothing.
    var statusText: String {
        guard active, task == nil else { return "" }
        if let remaining { return " " + remaining }
        return indefinite ? " ∞" : ""
    }

    var accessibilityText: String {
        guard active else { return "AlOndisplay apagado. \(subtitle)" }
        if let task { return "AlOndisplay encendido hasta que termine \(task). \(subtitle)" + (badge.map { ". \($0)" } ?? "") }
        var parts = [indefinite ? "AlOndisplay encendido, sin límite" : "AlOndisplay, quedan \(big)"]
        parts.append(subtitle)
        if let badge { parts.append(badge) }
        return parts.joined(separator: ". ")
    }

    static let idle = DisplaySnapshot(
        active: false,
        fraction: 0,
        warm: false,
        title: "AlOndisplay",
        big: "Apagado",
        bigIsTime: false,
        subtitle: "La Mac duerme normalmente",
        remaining: nil,
        indefinite: false
    )
}

enum AlOndisplayArt {
    /// Menu-bar slot, square like the mark, inside an 18pt row.
    static let statusSize = NSSize(width: 18, height: 18)

    // The mark is a ring with a pupil, drawn as circles in a square. Sizes are
    // fractions of the square's side. Resources/isotipo.svg is the same mark.
    static let ringStroke: CGFloat = 0.111
    static let pupilRadius: CGFloat = 0.16
    /// Night blue behind the mark on the app icon.
    private static let iconBackground = NSColor(srgbRed: 0.043, green: 0.071, blue: 0.125, alpha: 1)
    /// The brand blue (#4d94ff), for the pupil on the app icon.
    private static let accent = NSColor(srgbRed: 0.302, green: 0.580, blue: 1.000, alpha: 1)

    /// The ring's stroke is centered on `radius`, so its outer edge touches the square.
    private struct Ring {
        let center: NSPoint
        let radius: CGFloat
        let width: CGFloat
        let pupil: CGFloat

        init(in square: NSRect) {
            let side = min(square.width, square.height)
            center = NSPoint(x: square.midX, y: square.midY)
            width = side * ringStroke
            radius = side / 2 - width / 2
            pupil = side * pupilRadius
        }
    }

    static func format(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.up)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func statusInk(active: Bool, warm: Bool, darkMenuBar: Bool) -> NSColor {
        if warm {
            return darkMenuBar
                ? NSColor(srgbRed: 1.00, green: 0.74, blue: 0.38, alpha: 1)
                : NSColor(srgbRed: 0.76, green: 0.34, blue: 0.04, alpha: 1)
        }
        if active {
            return darkMenuBar
                ? NSColor(srgbRed: 0.302, green: 0.580, blue: 1.000, alpha: 1)
                : NSColor(srgbRed: 0.000, green: 0.400, blue: 0.800, alpha: 1)
        }
        return .black
    }

    /// Draws the menu-bar mark. Active, the ring empties as the session runs
    /// out, like a timer: what is left runs clockwise from 12 o'clock, and the
    /// spent part stays faint. The pupil stays lit.
    static func drawStatus(in rect: NSRect, snapshot: DisplaySnapshot, darkMenuBar: Bool, idleColor: NSColor = .black) {
        let mark = fittedMarkRect(in: rect)
        guard snapshot.active else {
            drawMark(in: mark, color: idleColor)
            return
        }
        let ink = statusInk(active: true, warm: snapshot.warm, darkMenuBar: darkMenuBar)
        let fraction = snapshot.showsProgress ? min(1, max(0, snapshot.fraction)) : 1
        guard fraction < 1, mark.width > 0.5 else {
            drawMark(in: mark, color: ink)
            return
        }
        let ring = Ring(in: mark)
        strokeRing(ring, color: ink.withAlphaComponent(darkMenuBar ? 0.38 : 0.32))
        strokeRing(ring, color: ink, fraction: fraction)
        fillPupil(ring, color: ink)
    }

    static func statusImage(snapshot: DisplaySnapshot, darkMenuBar: Bool) -> NSImage {
        let image = NSImage(size: statusSize, flipped: false) { rect in
            drawStatus(in: rect.insetBy(dx: 1.5, dy: 1.5), snapshot: snapshot, darkMenuBar: darkMenuBar)
            return true
        }
        image.isTemplate = !snapshot.active
        if snapshot.active, let task = snapshot.task {
            image.accessibilityDescription = "AlOndisplay, hasta que termine \(task)"
        } else if snapshot.active, let remaining = snapshot.remaining {
            image.accessibilityDescription = "AlOndisplay, quedan \(remaining)"
        } else if snapshot.active {
            image.accessibilityDescription = "AlOndisplay encendido, sin límite"
        } else {
            image.accessibilityDescription = "AlOndisplay apagado"
        }
        return image
    }

    /// On Apple's macOS icon grid: a rounded square 824/1024 of the canvas,
    /// centered over a soft shadow, with the mark at about half its side.
    static func drawAppIcon(in rect: NSRect) {
        let side = min(rect.width, rect.height) * 824 / 1024
        let tile = NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        let corner = side * 0.225
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowOffset = NSSize(width: 0, height: -side * 0.012)
        shadow.shadowBlurRadius = side * 0.03
        shadow.set()
        iconBackground.setFill()
        NSBezierPath(roundedRect: tile, xRadius: corner, yRadius: corner).fill()
        NSGraphicsContext.restoreGraphicsState()
        let markSide = side * 0.52
        let mark = NSRect(x: tile.midX - markSide / 2, y: tile.midY - markSide / 2, width: markSide, height: markSide)
        drawMark(in: mark, color: .white, pupilColor: accent)
    }

    /// The largest square that fits, centered.
    static func fittedMarkRect(in bounds: NSRect) -> NSRect {
        let side = min(bounds.width, bounds.height)
        return NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }

    static func drawMark(in rect: NSRect, color: NSColor, pupilColor: NSColor? = nil) {
        guard rect.width > 0.5, rect.height > 0.5 else { return }
        let ring = Ring(in: rect)
        strokeRing(ring, color: color)
        fillPupil(ring, color: pupilColor ?? color)
    }

    /// Strokes the share of the ring given by `fraction`, from 12 o'clock clockwise.
    private static func strokeRing(_ ring: Ring, color: NSColor, fraction: CGFloat = 1) {
        let path = NSBezierPath()
        if fraction >= 1 {
            path.appendOval(in: NSRect(
                x: ring.center.x - ring.radius,
                y: ring.center.y - ring.radius,
                width: ring.radius * 2,
                height: ring.radius * 2
            ))
        } else {
            guard fraction > 0 else { return }
            path.appendArc(
                withCenter: ring.center,
                radius: ring.radius,
                startAngle: 90,
                endAngle: 90 - 360 * fraction,
                clockwise: true
            )
            path.lineCapStyle = .round
        }
        path.lineWidth = ring.width
        color.setStroke()
        path.stroke()
    }

    private static func fillPupil(_ ring: Ring, color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(
            x: ring.center.x - ring.pupil,
            y: ring.center.y - ring.pupil,
            width: ring.pupil * 2,
            height: ring.pupil * 2
        )).fill()
    }
}
