import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

enum AppTheme {
    // Surfaces matching the approved mockups
    static let bgCanvas = Color(hex: 0x121418)
    static let bgSidebar = Color(hex: 0x1C1E24)
    static let bgCard = Color(hex: 0x191C23)
    static let bgChart = Color(hex: 0x161920)
    static let borderHairline = Color(hex: 0x2A2E37)
    static let gridLine = Color(hex: 0x262B35)

    // Typography
    static let textPrimary = Color(hex: 0xF3F4F6)
    static let textSecondary = Color(hex: 0x9CA3AF)
    static let textMuted = Color(hex: 0x6B7280)

    // Metric Accents
    static let cpuSuper = Color(hex: 0xF5A623)      // Warm Amber for Super cores
    static let cpuPerf = Color(hex: 0x3B9EFF)       // Crisp Sky Blue for Performance cores
    static let gpuDevice = Color(hex: 0x30D158)     // Emerald Green
    static let gpuRenderer = Color(hex: 0x32D2E8)   // Cyan / Teal
    static let gpuTiler = Color(hex: 0xA855F7)      // Violet / Purple
    static let gpuMemory = Color(hex: 0x4F8BFF)     // Cobalt Blue
    static let memoryPurple = Color(hex: 0xA855F7)  // Purple
    static let memoryWired = Color(hex: 0x3B82F6)   // Blue
    static let memoryCompressed = Color(hex: 0xF59E0B) // Amber
    static let memoryCached = Color(hex: 0x14B8A6)  // Teal
    static let memoryFree = Color(hex: 0x374151)    // Dark Gray
    static let thermalOrange = Color(hex: 0xFF7A2F) // Thermal Orange
    static let thermalHot = Color(hex: 0xEF4444)    // Hot Red
    static let thermalCool = Color(hex: 0x30D158)   // Cool Green
    static let powerGold = Color(hex: 0xFACC15)     // Power Watts Gold
    static let diskAmber = Color(hex: 0xF59E0B)     // Amber
    static let netTeal = Color(hex: 0x2DD4BF)       // Teal

    static func temperatureColor(_ celsius: Double?) -> Color {
        guard let c = celsius else { return textMuted }
        if c >= 82 { return thermalHot }
        if c >= 64 { return thermalOrange }
        if c >= 55 { return cpuSuper }
        return thermalCool
    }

    static func pressureColor(_ level: Int) -> Color {
        switch level {
        case 2: return cpuSuper
        case 4: return thermalHot
        default: return gpuDevice
        }
    }
}

enum Formatters {
    private static let ptBR = Locale(identifier: "pt_BR")

    private static let oneDecimal: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = ptBR
        f.minimumFractionDigits = 1
        f.maximumFractionDigits = 1
        return f
    }()

    private static let twoDecimals: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = ptBR
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static let integerFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = ptBR
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    static func formatPercent(_ value: Double, decimals: Int = 0) -> String {
        if decimals == 0 {
            return "\(Int(value.rounded()))%"
        }
        let s = oneDecimal.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value)
        return "\(s)%"
    }

    static func formatTemp(_ celsius: Double?, decimals: Int = 1) -> String {
        guard let c = celsius, c.isFinite else { return "—" }
        if decimals == 0 {
            return "\(Int(c.rounded()))°C"
        }
        let s = oneDecimal.string(from: NSNumber(value: c)) ?? String(format: "%.1f", c)
        return "\(s) °C"
    }

    static func formatGB(_ bytes: UInt64, decimals: Int = 1) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if decimals == 0 {
            return "\(Int(gb.rounded())) GB"
        }
        if decimals == 2 {
            let s = twoDecimals.string(from: NSNumber(value: gb)) ?? String(format: "%.2f", gb)
            return "\(s) GB"
        }
        let s = oneDecimal.string(from: NSNumber(value: gb)) ?? String(format: "%.1f", gb)
        return "\(s) GB"
    }

    /// "7,1 GB"
    static func gb(_ bytes: Int64) -> String { String(format: "%.1f GB", locale: ptBR, Double(max(0, bytes)) / 1e9) }

    static func formatMemoryActivity(_ bytes: UInt64) -> String {
        if bytes == 0 { return "0 bytes" }
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            let s = twoDecimals.string(from: NSNumber(value: gb)) ?? String(format: "%.2f", gb)
            return "\(s) GB"
        }
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1.0 {
            let s = oneDecimal.string(from: NSNumber(value: mb)) ?? String(format: "%.1f", mb)
            return "\(s) MB"
        }
        let kb = max(bytes / 1024, 1)
        return "\(kb) KB"
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        if bytes == 0 { return "0 B" }
        let tb = Double(bytes) / 1_099_511_627_776.0
        if tb >= 1.0 {
            let s = oneDecimal.string(from: NSNumber(value: tb)) ?? String(format: "%.1f", tb)
            return "\(s) TB"
        }
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            let s = oneDecimal.string(from: NSNumber(value: gb)) ?? String(format: "%.1f", gb)
            return "\(s) GB"
        }
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1.0 {
            let s = oneDecimal.string(from: NSNumber(value: mb)) ?? String(format: "%.1f", mb)
            return "\(s) MB"
        }
        let kb = Double(bytes) / 1024.0
        return "\(Int(kb.rounded())) KB"
    }

    static func formatSpeedMBs(_ bytesPerSec: Double) -> String {
        let mb = bytesPerSec / 1_048_576.0
        if mb >= 1000.0 {
            let gb = mb / 1024.0
            let s = oneDecimal.string(from: NSNumber(value: gb)) ?? String(format: "%.1f", gb)
            return "\(s) GB/s"
        }
        if mb >= 10.0 {
            return "\(Int(mb.rounded())) MB/s"
        }
        if mb >= 0.1 {
            let s = oneDecimal.string(from: NSNumber(value: mb)) ?? String(format: "%.1f", mb)
            return "\(s) MB/s"
        }
        let kb = bytesPerSec / 1024.0
        return "\(Int(kb.rounded())) KB/s"
    }

    static func formatMbps(_ bytesPerSec: Double) -> String {
        let mbps = bytesPerSec * 8.0 / 1_000_000.0
        if mbps >= 1000.0 {
            let gbps = mbps / 1000.0
            let s = oneDecimal.string(from: NSNumber(value: gbps)) ?? String(format: "%.1f", gbps)
            return "\(s) Gbps"
        }
        if mbps >= 10.0 {
            return "\(Int(mbps.rounded())) Mbps"
        }
        if mbps >= 0.1 {
            let s = oneDecimal.string(from: NSNumber(value: mbps)) ?? String(format: "%.1f", mbps)
            return "\(s) Mbps"
        }
        let kbps = bytesPerSec * 8.0 / 1000.0
        return "\(Int(kbps.rounded())) Kbps"
    }

    static func formatInt(_ value: Int) -> String {
        integerFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func formatRPM(_ rpm: Double) -> String {
        "\(formatInt(Int(rpm.rounded()))) RPM"
    }

    static func formatClockMHz(_ mhz: Double?) -> String {
        guard let m = mhz, m.isFinite, m > 0 else { return "—" }
        if m >= 1000.0 {
            let ghz = m / 1000.0
            let s = String(format: "%.2f", ghz).replacingOccurrences(of: ".", with: ",")
            return "\(s) GHz"
        }
        return "\(Int(m.rounded())) MHz"
    }

    static func formatWatts(_ watts: Double?) -> String {
        guard let w = watts, w.isFinite, w >= 0 else { return "—" }
        let s = oneDecimal.string(from: NSNumber(value: w)) ?? String(format: "%.1f", w)
        return "\(s) W"
    }

    static func formatUptime(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds), 0)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if days > 0 {
            return String(format: "%dd %02d:%02d:%02d", days, hours, mins, secs)
        }
        return String(format: "%02d:%02d:%02d", hours, mins, secs)
    }
}

extension AppTheme {
    /// Cada motor de IA tem a sua cor, igual no Mac, no iPhone e na extensão.
    static func engine(_ n: String) -> Color { n == "oMLX" ? memoryPurple : n == "Meta" ? gpuDevice : cpuPerf }
}

/// Etiqueta pequena: o motor, na cor dele, ou a quantização.
struct ModelTag: View {
    let text: String; var color: Color = AppTheme.textSecondary; var size: CGFloat = 9.5
    init(_ t: String, _ c: Color = AppTheme.textSecondary, size: CGFloat = 9.5) { text = t; color = c; self.size = size }
    init(engine n: String, size: CGFloat = 9.5) { self.init(n, AppTheme.engine(n), size: size) }
    var body: some View { Text(text).font(.system(size: size, weight: .semibold)).foregroundStyle(color).padding(.horizontal, size * 0.55).padding(.vertical, size * 0.18).background(color.opacity(0.15)).clipShape(Capsule()).fixedSize() }
}

/// Bateria: desenho e porcentagem.
struct BatteryTag: View {
    let b: MacBattery; var size: CGFloat = 14
    static func color(_ b: MacBattery) -> Color { b.plugged ? AppTheme.gpuDevice : b.percent <= 10 ? AppTheme.thermalHot : b.percent <= 20 ? AppTheme.thermalOrange : AppTheme.textPrimary }
    private var icon: String { b.charging ? "battery.100percent.bolt" : "battery.\(b.percent <= 10 ? 0 : b.percent <= 37 ? 25 : b.percent <= 62 ? 50 : b.percent <= 87 ? 75 : 100)percent" }
    var body: some View { HStack(spacing: 5) { Image(systemName: icon).foregroundStyle(Self.color(b)); Text("\(b.percent)%").monospacedDigit().foregroundStyle(AppTheme.textPrimary) }.font(.system(size: size, weight: .semibold)).accessibilityElement(children: .ignore).accessibilityLabel("Bateria em \(b.percent)%. \(b.text)") }
}

/// Bateria com barra, para as telas de gráficos.
struct BatteryBar: View {
    let b: MacBattery
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) { Text("Bateria").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AppTheme.textPrimary); Text(b.text).font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 6); BatteryTag(b: b, size: 15) }
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(AppTheme.bgChart); Capsule().fill(BatteryTag.color(b) == AppTheme.textPrimary ? AppTheme.gpuDevice : BatteryTag.color(b)).frame(width: g.size.width * Double(b.percent) / 100) } }.frame(height: 8)
        }.padding(12).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1)).accessibilityElement(children: .ignore).accessibilityLabel("Bateria em \(b.percent)%. \(b.text)")
    }
}
