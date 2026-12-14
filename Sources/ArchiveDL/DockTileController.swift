import AppKit

final class DockTileView: NSView {
    var mode: DockTileMode = .progress
    var progress: Double = 0
    var speedText: String = ""
    var hasActive = false

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds
        let icon = NSApp.applicationIconImage
        icon?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: nil)

        guard hasActive, mode != .off else { return }

        if mode == .progress || mode == .both {
            let insetX = bounds.width * 0.12
            let barHeight = max(6, bounds.height * 0.11)
            let barRect = NSRect(x: insetX, y: bounds.height * 0.07,
                                 width: bounds.width - insetX * 2, height: barHeight)
            let track = NSBezierPath(roundedRect: barRect, xRadius: barHeight / 2, yRadius: barHeight / 2)
            NSColor(calibratedWhite: 0, alpha: 0.55).setFill()
            track.fill()
            let clamped = CGFloat(max(0, min(1, progress)))
            if clamped > 0 {
                let fillRect = NSRect(x: barRect.minX, y: barRect.minY,
                                      width: max(barHeight, barRect.width * clamped), height: barHeight)
                let fill = NSBezierPath(roundedRect: fillRect, xRadius: barHeight / 2, yRadius: barHeight / 2)
                NSColor.white.setFill()
                fill.fill()
            }
        }

        if mode == .speed || mode == .both {
            guard !speedText.isEmpty else { return }
            let font = NSFont.monospacedDigitSystemFont(ofSize: max(11, bounds.height * 0.11), weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white,
            ]
            let text = NSString(string: speedText)
            let textSize = text.size(withAttributes: attrs)
            let padX = bounds.width * 0.06
            let padY = bounds.height * 0.03
            let pillSize = NSSize(width: textSize.width + padX * 2, height: textSize.height + padY * 2)
            let pillRect = NSRect(x: (bounds.width - pillSize.width) / 2,
                                  y: bounds.height * (mode == .both ? 0.20 : 0.08),
                                  width: pillSize.width, height: pillSize.height)
            let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height / 2, yRadius: pillRect.height / 2)
            NSColor(calibratedWhite: 0, alpha: 0.72).setFill()
            pill.fill()
            text.draw(at: NSPoint(x: pillRect.minX + padX,
                                  y: pillRect.minY + padY), withAttributes: attrs)
        }
    }
}

@MainActor
final class DockTileController {
    private let view = DockTileView()
    private var installed = false
    private var lastMode: DockTileMode = .progress

    init() {
        view.frame = NSRect(x: 0, y: 0, width: 128, height: 128)
    }

    func update(mode: DockTileMode, progress: Double, speed: Double, hasActive: Bool) {
        if mode == .off || !hasActive {
            if installed {
                NSApp.dockTile.contentView = nil
                installed = false
                NSApp.dockTile.display()
            }
            lastMode = mode
            return
        }
        if !installed || lastMode != mode {
            NSApp.dockTile.contentView = view
            installed = true
            lastMode = mode
        }
        view.mode = mode
        view.progress = progress
        view.speedText = humanRate(speed)
        view.hasActive = hasActive
        view.frame = NSRect(origin: .zero, size: NSApp.dockTile.size)
        view.needsDisplay = true
        NSApp.dockTile.display()
    }
}
