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

    // Tile shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.035,
                  color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Black tile with a subtle monochrome sheen
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    let bgColors = [
        CGColor(red: 0.11, green: 0.11, blue: 0.11, alpha: 1),
        CGColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 1),
        CGColor(red: 0, green: 0, blue: 0, alpha: 1),
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bgGradient,
                           start: CGPoint(x: s * 0.2, y: s), end: CGPoint(x: s * 0.8, y: 0),
                           options: [])
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1, s * 0.008))
    ctx.addPath(CGPath(roundedRect: bgRect.insetBy(dx: s * 0.008, dy: s * 0.008),
                       cornerWidth: corner - s * 0.008, cornerHeight: corner - s * 0.008, transform: nil))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))

    func filledRect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
        ctx.fill(CGRect(x: x0 * s, y: y0 * s, width: (x1 - x0) * s, height: (y1 - y0) * s))
    }

    // Steps
    filledRect(0.195, 0.235, 0.805, 0.272)
    filledRect(0.220, 0.280, 0.780, 0.313)
    filledRect(0.245, 0.321, 0.755, 0.350)

    // Side columns with capitals and bases
    let columnCenters: [CGFloat] = [0.285, 0.715]
    for center in columnCenters {
        filledRect(center - 0.045, 0.365, center + 0.045, 0.392)
        filledRect(center - 0.032, 0.392, center + 0.032, 0.585)
        filledRect(center - 0.045, 0.585, center + 0.045, 0.612)
    }

    // Entablature with a thin black frieze line
    filledRect(0.235, 0.612, 0.765, 0.666)
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    filledRect(0.255, 0.634, 0.745, 0.643)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))

    // Pediment roof
    ctx.move(to: CGPoint(x: 0.205 * s, y: 0.666 * s))
    ctx.addLine(to: CGPoint(x: 0.795 * s, y: 0.666 * s))
    ctx.addLine(to: CGPoint(x: 0.500 * s, y: 0.842 * s))
    ctx.closePath()
    ctx.fillPath()

    // Central download arrow between the columns
    filledRect(0.453, 0.482, 0.547, 0.602)
    ctx.move(to: CGPoint(x: 0.365 * s, y: 0.490 * s))
    ctx.addLine(to: CGPoint(x: 0.635 * s, y: 0.490 * s))
    ctx.addLine(to: CGPoint(x: 0.500 * s, y: 0.360 * s))
    ctx.closePath()
    ctx.fillPath()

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
