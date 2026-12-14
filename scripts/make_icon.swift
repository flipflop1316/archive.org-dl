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

    let inset = s * 0.045
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: s * 0.225, cornerHeight: s * 0.225, transform: nil)
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        CGColor(red: 0.06, green: 0.15, blue: 0.34, alpha: 1),
        CGColor(red: 0.04, green: 0.44, blue: 0.58, alpha: 1),
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient,
                           start: CGPoint(x: 0, y: s),
                           end: CGPoint(x: s, y: 0),
                           options: [])

    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))

    // Download tray
    let tray = CGRect(x: s * 0.24, y: s * 0.17, width: s * 0.52, height: s * 0.10)
    let trayPath = CGPath(roundedRect: tray, cornerWidth: s * 0.035, cornerHeight: s * 0.035, transform: nil)
    ctx.addPath(trayPath)
    ctx.fillPath()

    // Arrow shaft
    let shaft = CGRect(x: s * 0.44, y: s * 0.40, width: s * 0.12, height: s * 0.31)
    let shaftPath = CGPath(roundedRect: shaft, cornerWidth: s * 0.025, cornerHeight: s * 0.025, transform: nil)
    ctx.addPath(shaftPath)
    ctx.fillPath()

    // Arrow head
    ctx.move(to: CGPoint(x: s * 0.29, y: s * 0.62))
    ctx.addLine(to: CGPoint(x: s * 0.71, y: s * 0.62))
    ctx.addLine(to: CGPoint(x: s * 0.50, y: s * 0.32))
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
