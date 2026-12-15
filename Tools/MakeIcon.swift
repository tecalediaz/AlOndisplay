import AppKit
import Foundation

func writePNG(pixelsWide: Int, pixelsHigh: Int, to url: URL, draw: (NSRect) -> Void) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelsWide,
        pixelsHigh: pixelsHigh,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "AlOndisplay", code: 1)
    }
    rep.size = NSSize(width: pixelsWide, height: pixelsHigh)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh).fill()
    draw(NSRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "AlOndisplay", code: 2)
    }
    try data.write(to: url)
}

func renderIcon(pixels: Int, to url: URL) throws {
    try writePNG(pixelsWide: pixels, pixelsHigh: pixels, to: url) { rect in
        AlOndisplayArt.drawAppIcon(in: rect)
    }
}

func renderPreviews(into directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try renderIcon(pixels: 1024, to: directory.appendingPathComponent("icon-1024.png"))
    try renderIcon(pixels: 128, to: directory.appendingPathComponent("icon-128.png"))
    try renderIcon(pixels: 32, to: directory.appendingPathComponent("icon-32.png"))

    let states: [(String, DisplaySnapshot)] = [
        ("off", .idle),
        ("on", DisplaySnapshot(active: true, fraction: 0.62, warm: false, title: "AlOndisplay", big: "01:24:08", bigIsTime: true, subtitle: "Hasta las 18:45", remaining: "1:24:08", indefinite: false)),
        ("warm", DisplaySnapshot(active: true, fraction: 0.18, warm: true, title: "AlOndisplay", big: "00:42", bigIsTime: true, subtitle: "Queda menos de un minuto", remaining: "00:42", indefinite: false)),
        ("inf", DisplaySnapshot(active: true, fraction: 1, warm: false, title: "AlOndisplay", big: "∞", bigIsTime: false, subtitle: "Sin límite de tiempo", remaining: nil, indefinite: true)),
        ("lid", DisplaySnapshot(active: true, fraction: 0.35, warm: false, title: "AlOndisplay", big: "2:48:10", bigIsTime: true, subtitle: "Hasta mañana a la 1:05", remaining: "2:48:10", indefinite: false, badge: "Tapa cerrada"))
    ]

    for (name, snapshot) in states {
        try writePNG(pixelsWide: 144, pixelsHigh: 144, to: directory.appendingPathComponent("status-\(name).png")) { rect in
            NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1).setFill()
            rect.fill()
            AlOndisplayArt.drawStatus(in: rect.insetBy(dx: 12, dy: 40), snapshot: snapshot, darkMenuBar: true, idleColor: .white)
        }
        try writePNG(pixelsWide: 36, pixelsHigh: 36, to: directory.appendingPathComponent("status-\(name)-1x.png")) { rect in
            NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1).setFill()
            rect.fill()
            // The real 18pt slot, inset like statusImage, at 1x.
            AlOndisplayArt.drawStatus(in: rect.insetBy(dx: 10.5, dy: 10.5), snapshot: snapshot, darkMenuBar: false)
        }
    }
}

@main
enum MakeIconCommand {
    static func main() throws {
        let args = CommandLine.arguments
        if args.count < 2 {
            fputs("usage: make-icon <AppIcon.icns | --previews dir>\n", stderr)
            exit(2)
        }

        if args[1] == "--previews" {
            let dir = URL(fileURLWithPath: args.count > 2 ? args[2] : "build/previews", isDirectory: true)
            try renderPreviews(into: dir)
            fputs("previews \(dir.path)\n", stderr)
            return
        }

        let destination = URL(fileURLWithPath: args[1])
        let work = URL(fileURLWithPath: "build/AppIcon.iconset", isDirectory: true)
        if FileManager.default.fileExists(atPath: work.path) {
            try FileManager.default.removeItem(at: work)
        }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let files: [(String, Int)] = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024)
        ]
        for (name, pixels) in files {
            try renderIcon(pixels: pixels, to: work.appendingPathComponent(name))
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        process.arguments = ["-c", "icns", work.path, "-o", destination.path]
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            fputs("iconutil failed\n", stderr)
            exit(1)
        }
        try? FileManager.default.removeItem(at: work)
        fputs("wrote \(destination.path)\n", stderr)
    }
}
