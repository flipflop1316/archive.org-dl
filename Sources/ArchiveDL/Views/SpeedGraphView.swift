import SwiftUI

struct SpeedGraphView: View {
    let samples: [Double]
    private let maxSamples = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Speed")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(humanRate(samples.last ?? 0))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Canvas { context, size in
                let leftPad: CGFloat = 64
                let rightPad: CGFloat = 6
                let topPad: CGFloat = 6
                let bottomPad: CGFloat = 16
                let plot = CGRect(x: leftPad, y: topPad,
                                  width: max(20, size.width - leftPad - rightPad),
                                  height: max(20, size.height - topPad - bottomPad))
                let maxValue = samples.max() ?? 0
                let top = niceCeiling(maxValue)

                for i in 0...4 {
                    let fraction = CGFloat(i) / 4
                    let y = plot.maxY - plot.height * fraction
                    var line = Path()
                    line.move(to: CGPoint(x: plot.minX, y: y))
                    line.addLine(to: CGPoint(x: plot.maxX, y: y))
                    context.stroke(line, with: .color(Color(nsColor: .separatorColor).opacity(i == 0 ? 0.9 : 0.45)),
                                   lineWidth: i == 0 ? 1 : 0.5)
                }

                let labelValue = top
                let midValue = top / 2
                let labelStyle = Font.system(size: 9, design: .monospaced)
                let labelColor = Color.secondary
                context.draw(Text(humanRate(labelValue)).font(labelStyle).foregroundColor(labelColor),
                             at: CGPoint(x: leftPad - 6, y: plot.minY + 4), anchor: .trailing)
                context.draw(Text(humanRate(midValue)).font(labelStyle).foregroundColor(labelColor),
                             at: CGPoint(x: leftPad - 6, y: plot.midY), anchor: .trailing)
                context.draw(Text(humanRate(0)).font(labelStyle).foregroundColor(labelColor),
                             at: CGPoint(x: leftPad - 6, y: plot.maxY - 2), anchor: .trailing)
                context.draw(Text("60s").font(labelStyle).foregroundColor(labelColor),
                             at: CGPoint(x: plot.minX, y: plot.maxY + 8), anchor: .leading)
                context.draw(Text("now").font(labelStyle).foregroundColor(labelColor),
                             at: CGPoint(x: plot.maxX, y: plot.maxY + 8), anchor: .trailing)

                guard !samples.isEmpty else {
                    context.draw(Text("Waiting for data…").font(.caption).foregroundColor(.secondary),
                                 at: CGPoint(x: plot.midX, y: plot.midY))
                    return
                }

                let slot = plot.width / CGFloat(maxSamples)
                let count = samples.count
                var linePath = Path()
                var areaPath = Path()
                for (index, value) in samples.enumerated() {
                    let x = plot.maxX - CGFloat(count - 1 - index) * slot
                    let clamped = max(0, min(value, top))
                    let y = plot.maxY - plot.height * CGFloat(clamped / top)
                    let point = CGPoint(x: x, y: y)
                    if index == 0 {
                        linePath.move(to: point)
                        areaPath.move(to: CGPoint(x: point.x, y: plot.maxY))
                        areaPath.addLine(to: point)
                    } else {
                        linePath.addLine(to: point)
                        areaPath.addLine(to: point)
                    }
                }
                areaPath.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
                areaPath.closeSubpath()

                context.fill(areaPath, with: .linearGradient(
                    Gradient(colors: [Color.accentColor.opacity(0.45), Color.accentColor.opacity(0.05)]),
                    startPoint: CGPoint(x: plot.midX, y: plot.minY),
                    endPoint: CGPoint(x: plot.midX, y: plot.maxY)))
                context.stroke(linePath, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            .frame(height: 150)
            .padding(.horizontal, 4)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
            .help("Download speed over the last 60 seconds. The top adjusts automatically.")
        }
    }

    private func niceCeiling(_ value: Double) -> Double {
        if value <= 0 { return 1000 }
        let exponent = pow(10, floor(log10(value)))
        for multiplier in [1.0, 2.0, 5.0, 10.0] {
            if value <= multiplier * exponent { return multiplier * exponent }
        }
        return 10 * exponent
    }
}
