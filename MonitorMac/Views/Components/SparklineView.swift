import SwiftUI

struct SparklineView: View {
    let values: [Double]
    var maxValue: Double = 100
    var minValue: Double = 0
    var accent: Color = AppTheme.cpuPerf

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 2, h > 2, values.count >= 2 else { return }

            let span = max(maxValue - minValue, 0.0001)
            let stepX = w / CGFloat(values.count - 1)

            var line = Path()
            var fill = Path()

            for (i, val) in values.enumerated() {
                let norm = min(max((val - minValue) / span, 0), 1)
                let x = CGFloat(i) * stepX
                let y = h - CGFloat(norm) * (h - 2) - 1
                if i == 0 {
                    line.move(to: CGPoint(x: x, y: y))
                    fill.move(to: CGPoint(x: x, y: h))
                    fill.addLine(to: CGPoint(x: x, y: y))
                } else {
                    line.addLine(to: CGPoint(x: x, y: y))
                    fill.addLine(to: CGPoint(x: x, y: y))
                }
            }

            fill.addLine(to: CGPoint(x: w, y: h))
            fill.closeSubpath()

            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.32), accent.opacity(0.03)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: h)
                )
            )
            context.stroke(line, with: .color(accent), lineWidth: 1.35)
        }
        .background(AppTheme.bgChart)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(accent.opacity(0.35), lineWidth: 0.8)
        )
    }
}
