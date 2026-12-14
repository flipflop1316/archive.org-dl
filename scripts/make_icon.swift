import AppKit
import CoreGraphics

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.icns"
let iconsetURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("ArchiveDL-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderPNG(pixelSize: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelSize, pixelsHigh: pixelSize,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { fatalError("no graphics context") }
    let s = CGFloat(pixelSize)

    let inset = s * 0.055
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = s * 0.205
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Soft drop shadow under the tile
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.035,
                  color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.22, blue: 0.62, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Tile background
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        CGColor(red: 0.31, green: 0.62, blue: 1.00, alpha: 1),
        CGColor(red: 0.12, green: 0.38, blue: 0.88, alpha: 1),
        CGColor(red: 0.04, green: 0.16, blue: 0.52, alpha: 1),
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(gradient,
                           start: CGPoint(x: s * 0.15, y: s),
                           end: CGPoint(x: s * 0.85, y: 0),
                           options: [])

    // Soft top-left sheen
    let sheenColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.30),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
    ] as CFArray
    let sheen = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sheenColors, locations: [0, 1])!
    ctx.drawRadialGradient(sheen,
                           startCenter: CGPoint(x: s * 0.26, y: s * 0.82), startRadius: 0,
                           endCenter: CGPoint(x: s * 0.26, y: s * 0.82), endRadius: s * 0.62,
                           options: [])

    // Subtle bottom glow
    let glowColors = [
        CGColor(red: 0.25, green: 0.80, blue: 1.0, alpha: 0.28),
        CGColor(red: 0.25, green: 0.80, blue: 1.0, alpha: 0.0),
    ] as CFArray
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1])!
    ctx.drawRadialGradient(glow,
                           startCenter: CGPoint(x: s * 0.78, y: s * 0.16), startRadius: 0,
                           endCenter: CGPoint(x: s * 0.78, y: s * 0.16), endRadius: s * 0.50,
                           options: [])

    // Thin inner highlight around the tile
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1, s * 0.008))
    ctx.addPath(CGPath(roundedRect: bgRect.insetBy(dx: s * 0.008, dy: s * 0.008),
                       cornerWidth: corner - s * 0.008, cornerHeight: corner - s * 0.008, transform: nil))
    ctx.strokePath()
    ctx.restoreGState()

    // White download symbol with a soft shadow
    let symbolName = "arrow.down.to.line"
    let symbolSize = s * 0.46
    if let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
        let config = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let symbol = base.withSymbolConfiguration(config) {
            let target = NSRect(x: (s - symbol.size.width) / 2,
                                y: (s - symbol.size.height) / 2 - s * 0.005,
                                width: symbol.size.width, height: symbol.size.height)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.30)
            shadow.shadowBlurRadius = s * 0.035
            shadow.shadowOffset = NSSize(width: 0, height: -s * 0.022)
            shadow.set()
            symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1.0,
                        respectFlipped: false, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, size) in entries {
    try renderPNG(pixelSize: size).write(to: iconsetURL.appendingPathComponent(name))
}

let outURL = URL(fileURLWithPath: outputPath)
try? FileManager.default.removeItem(at: outURL)
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconsetURL.path, "-o", outURL.path]
try task.run()
task.waitUntilExit()
try? FileManager.default.removeItem(at: iconsetURL)
if task.terminationStatus != 0 {
    fputs("iconutil failed\n", stderr)
    exit(1)
}
print("Wrote \(outURL.path)")
