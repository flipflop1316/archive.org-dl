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

        let clamped = max(0, min(1, progress))
        let percentText = "\(Int((clamped * 100).rounded()))%"
        let topMargin = bounds.height * 0.055
        let percentTopMargin = bounds.height * 0.02

        switch mode {
        case .progress:
            _ = drawPill(percentText, fontSize: max(14, bounds.height * 0.22),
                         weight: .bold, top: percentTopMargin, bounds: bounds)
        case .speed:
            if !speedText.isEmpty {
                _ = drawPill(speedText, fontSize: max(11, bounds.height * 0.12),
                             weight: .semibold, top: topMargin, bounds: bounds)
            }
        case .both:
            let firstHeight = drawPill(percentText, fontSize: max(12, bounds.height * 0.16),
                                       weight: .bold, top: percentTopMargin, bounds: bounds)
            if !speedText.isEmpty {
                _ = drawPill(speedText, fontSize: max(9, bounds.height * 0.09),
                             weight: .semibold, top: percentTopMargin + firstHeight + bounds.height * 0.025,
                             bounds: bounds)
            }
        case .off:
            break
        }
    }

    @discardableResult
    private func drawPill(_ text: String, fontSize: CGFloat, weight: NSFont.Weight,
                          top: CGFloat, bounds: NSRect) -> CGFloat {
        let padX = bounds.width * 0.055
        let padY = bounds.height * 0.028
        let maxWidth = bounds.width * 0.88 - padX * 2

        var font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: weight)
        let string = NSString(string: text)
        var textSize = string.size(withAttributes: [.font: font])
        if textSize.width > maxWidth, maxWidth > 0 {
            let scaled = fontSize * (maxWidth / textSize.width)
            font = NSFont.monospacedDigitSystemFont(ofSize: max(8, scaled), weight: weight)
            textSize = string.size(withAttributes: [.font: font])
        }

        let pillSize = NSSize(width: textSize.width + padX * 2, height: textSize.height + padY * 2)
        let pillRect = NSRect(x: (bounds.width - pillSize.width) / 2,
                              y: bounds.height - top - pillSize.height,
                              width: pillSize.width, height: pillSize.height)
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height / 2, yRadius: pillRect.height / 2)
        NSColor(calibratedWhite: 0, alpha: 0.74).setFill()
        pill.fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
        ]
        string.draw(at: NSPoint(x: pillRect.minX + padX, y: pillRect.minY + padY), withAttributes: attrs)
        return pillSize.height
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
