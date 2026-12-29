import SwiftUI

struct MetricStatItem: View {
    let label: String
    let value: String
    var valueColor: Color = AppTheme.textPrimary
    var dotColor: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)

            HStack(spacing: 5) {
                if let dot = dotColor {
                    Circle()
                        .fill(dot)
                        .frame(width: 7, height: 7)
                }
                Text(value)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TempBadge: View {
    let label: String
    let celsius: Double?

    var body: some View {
        let color = AppTheme.temperatureColor(celsius)
        HStack(spacing: 5) {
            Image(systemName: "thermometer.medium")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
            Text("\(label) \(Formatters.formatTemp(celsius, decimals: 0))")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(color.opacity(0.35), lineWidth: 0.8)
        )
    }
}

struct MetricsStrip<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            content
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppTheme.bgChart.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }
}
