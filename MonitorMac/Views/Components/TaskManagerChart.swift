import SwiftUI

struct TaskManagerChart: View {
    let values: [Double]
    var maxValue: Double = 100
    var minValue: Double = 0
    var accent: Color = AppTheme.cpuPerf
    var horizontalGridLines: Int = 4
    var verticalGridLines: Int = 10
    var showLabels: Bool = true
    var topRightLabel: String? = nil
    var bottomLeftLabel: String = "60s"
    var bottomRightLabel: String = "0"
    var lineWidth: CGFloat = 1.6
    var cornerRadius: CGFloat = 8

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Canvas { context, size in
                    let w = size.width
                    let h = size.height
                    guard w > 4, h > 4 else { return }

                    // Grid lines
                    var gridPath = Path()
                    if horizontalGridLines > 1 {
                        for i in 1..<horizontalGridLines {
                            let y = h * CGFloat(i) / CGFloat(horizontalGridLines)
                            gridPath.move(to: CGPoint(x: 0, y: y))
                            gridPath.addLine(to: CGPoint(x: w, y: y))
                        }
                    }
                    if verticalGridLines > 1 {
                        for i in 1..<verticalGridLines {
                            let x = w * CGFloat(i) / CGFloat(verticalGridLines)
                            gridPath.move(to: CGPoint(x: x, y: 0))
                            gridPath.addLine(to: CGPoint(x: x, y: h))
                        }
                    }
                    context.stroke(gridPath, with: .color(AppTheme.gridLine), lineWidth: 0.7)

                    guard values.count >= 2 else { return }
                    let span = max(maxValue - minValue, 0.0001)
                    let stepX = w / CGFloat(values.count - 1)

                    var linePath = Path()
                    var fillPath = Path()

                    for (index, val) in values.enumerated() {
                        let clamped = min(max((val - minValue) / span, 0), 1)
                        let x = CGFloat(index) * stepX
                        let y = h - CGFloat(clamped) * (h - 2) - 1

                        if index == 0 {
                            linePath.move(to: CGPoint(x: x, y: y))
                            fillPath.move(to: CGPoint(x: x, y: h))
                            fillPath.addLine(to: CGPoint(x: x, y: y))
                        } else {
                            linePath.addLine(to: CGPoint(x: x, y: y))
                            fillPath.addLine(to: CGPoint(x: x, y: y))
                        }
                    }

                    fillPath.addLine(to: CGPoint(x: w, y: h))
                    fillPath.closeSubpath()

                    let gradient = Gradient(colors: [
                        accent.opacity(0.32),
                        accent.opacity(0.05)
                    ])
                    context.fill(
                        fillPath,
                        with: .linearGradient(
                            gradient,
                            startPoint: CGPoint(x: 0, y: 0),
                            endPoint: CGPoint(x: 0, y: h)
                        )
                    )
                    context.stroke(linePath, with: .color(accent), lineWidth: lineWidth)
                }
                .background(AppTheme.bgChart)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )

                if showLabels, let label = topRightLabel {
                    Text(label)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                }
            }

            if showLabels {
                HStack {
                    Text(bottomLeftLabel)
                    Spacer()
                    Text(bottomRightLabel)
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(AppTheme.textMuted)
                .padding(.horizontal, 2)
            }
        }
    }
}
