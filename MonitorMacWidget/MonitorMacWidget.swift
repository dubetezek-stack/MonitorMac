import WidgetKit
import SwiftUI

private enum WColor {
    static let bg = Color(red: 0.08, green: 0.09, blue: 0.11)
    static let card = Color(red: 0.11, green: 0.125, blue: 0.155)
    static let border = Color(red: 0.18, green: 0.20, blue: 0.24)
    static let textPrimary = Color(red: 0.95, green: 0.96, blue: 0.97)
    static let textSecondary = Color(red: 0.62, green: 0.65, blue: 0.70)
    static let cpuSuper = Color(red: 0.96, green: 0.65, blue: 0.14)
    static let cpuPerf = Color(red: 0.23, green: 0.62, blue: 1.0)
    static let gpuGreen = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let memPurple = Color(red: 0.66, green: 0.33, blue: 0.97)
    static let thermalOrange = Color(red: 1.0, green: 0.48, blue: 0.18)
    static let thermalRed = Color(red: 0.94, green: 0.27, blue: 0.27)
    static let cyan = Color(red: 0.20, green: 0.82, blue: 0.91)

    static func temp(_ c: Double?) -> Color {
        guard let v = c else { return textSecondary }
        if v >= 82 { return thermalRed }
        if v >= 64 { return thermalOrange }
        if v >= 55 { return cpuSuper }
        return gpuGreen
    }
}

struct MonitorEntry: TimelineEntry {
    let date: Date
    let snapshot: TelemetrySnapshot
}

struct MonitorProvider: TimelineProvider {
    func placeholder(in context: Context) -> MonitorEntry {
        MonitorEntry(date: Date(), snapshot: Self.samplePlaceholder())
    }

    func getSnapshot(in context: Context, completion: @escaping (MonitorEntry) -> Void) {
        completion(MonitorEntry(date: Date(), snapshot: Self.loadOrSampleLive()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MonitorEntry>) -> Void) {
        let entry = MonitorEntry(date: Date(), snapshot: Self.loadOrSampleLive())
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 1, to: Date()) ?? Date().addingTimeInterval(60)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private static func loadOrSampleLive() -> TelemetrySnapshot {
        if let shared = SharedTelemetryStore.load(maxAge: 180) {
            return shared
        }
        // Fallback: direct live sampling if main app isn't running
        let cpuMon = CPUMonitor()
        let gpuMon = GPUMonitor()
        let memMon = MemoryMonitor()

        _ = cpuMon.sample()
        Thread.sleep(forTimeInterval: 0.25)
        let cpu = cpuMon.sample()
        let gpu = gpuMon.sample()
        let mem = memMon.sample()

        return TelemetrySnapshot(
            timestamp: Date(),
            chipName: cpu.chipName,
            osVersion: cpu.osVersion,
            cpuTotalPercent: cpu.totalPercent,
            cpuCores: cpu.cores,
            cpuTier0Name: cpu.tier0Name,
            cpuTier1Name: cpu.tier1Name,
            cpuTier0Count: cpu.tier0Count,
            cpuTier1Count: cpu.tier1Count,
            uptimeSeconds: cpu.uptimeSeconds,
            loadAverage1: cpu.loadAverage1,
            loadAverage5: cpu.loadAverage5,
            loadAverage15: cpu.loadAverage15,
            processCount: 0,
            threadCount: 0,
            gpuName: gpu.name,
            gpuCoreCount: gpu.coreCount,
            gpuMetalLabel: gpu.metalLabel,
            gpuDevicePercent: gpu.devicePercent,
            gpuRendererPercent: gpu.rendererPercent,
            gpuTilerPercent: gpu.tilerPercent,
            gpuMemoryUsedBytes: gpu.memoryUsedBytes,
            gpuMemoryAllocBytes: gpu.memoryAllocBytes,
            memoryTotalBytes: mem.totalBytes,
            memoryUsedBytes: mem.usedBytes,
            memoryAppBytes: mem.appBytes,
            memoryWiredBytes: mem.wiredBytes,
            memoryCompressedBytes: mem.compressedBytes,
            memoryCachedBytes: mem.cachedBytes,
            memoryFreeBytes: mem.freeBytes,
            swapUsedBytes: mem.swapUsedBytes,
            swapTotalBytes: mem.swapTotalBytes,
            memoryPressureLevel: mem.pressureLevel,
            cpuTempC: nil,
            cpuPeakTempC: nil,
            gpuTempC: nil,
            gpuPeakTempC: nil,
            socTempC: nil,
            ssdTempC: nil,
            batteryTempC: nil,
            chassisTempC: nil,
            fans: [],
            thermalStateLevel: ProcessInfo.processInfo.thermalState.rawValue,
            diskReadBytesPerSec: 0,
            diskWriteBytesPerSec: 0,
            diskTotalBytes: 0,
            diskFreeBytes: 0,
            netDownBytesPerSec: 0,
            netUpBytesPerSec: 0,
            netInterfaceName: "Wi-Fi"
        )
    }

    private static func samplePlaceholder() -> TelemetrySnapshot {
        let cores: [CoreMetric] = (0..<5).map {
            CoreMetric(rawIndex: 10 + $0, tierIndex: 0, localIndex: $0, label: "Núcleo S\($0)", shortLabel: "S\($0)", usagePercent: Double(35 + ($0 * 9) % 45))
        } + (0..<10).map {
            CoreMetric(rawIndex: $0, tierIndex: 1, localIndex: $0, label: "Núcleo P\($0)", shortLabel: "P\($0)", usagePercent: Double(12 + ($0 * 7) % 35))
        }

        return TelemetrySnapshot(
            timestamp: Date(),
            chipName: "Apple M5 Pro",
            osVersion: "macOS",
            cpuTotalPercent: 34,
            cpuCores: cores,
            cpuTier0Name: "Super",
            cpuTier1Name: "Performance",
            cpuTier0Count: 5,
            cpuTier1Count: 10,
            uptimeSeconds: 12000,
            loadAverage1: 1.8,
            loadAverage5: 1.6,
            loadAverage15: 1.5,
            processCount: 412,
            threadCount: 2840,
            gpuName: "Apple M5 Pro",
            gpuCoreCount: 16,
            gpuMetalLabel: "Metal 4",
            gpuDevicePercent: 48,
            gpuRendererPercent: 44,
            gpuTilerPercent: 12,
            gpuMemoryUsedBytes: 9_600_000_000,
            gpuMemoryAllocBytes: 12_100_000_000,
            memoryTotalBytes: 25_769_803_776,
            memoryUsedBytes: 15_890_000_000,
            memoryAppBytes: 9_800_000_000,
            memoryWiredBytes: 4_100_000_000,
            memoryCompressedBytes: 1_990_000_000,
            memoryCachedBytes: 5_400_000_000,
            memoryFreeBytes: 4_479_803_776,
            swapUsedBytes: 0,
            swapTotalBytes: 0,
            memoryPressureLevel: 1,
            cpuTempC: 62,
            cpuPeakTempC: 68,
            gpuTempC: 59,
            gpuPeakTempC: 61,
            socTempC: 60,
            ssdTempC: 46,
            batteryTempC: 37,
            chassisTempC: 52,
            fans: [
                FanMetric(id: 0, name: "Ventoinha 1", rpm: 2800, minRPM: 2300, maxRPM: 7800),
                FanMetric(id: 1, name: "Ventoinha 2", rpm: 2950, minRPM: 2300, maxRPM: 7800)
            ],
            thermalStateLevel: 0,
            diskReadBytesPerSec: 120_000_000,
            diskWriteBytesPerSec: 80_000_000,
            diskTotalBytes: 1_000_000_000_000,
            diskFreeBytes: 450_000_000_000,
            netDownBytesPerSec: 6_000_000,
            netUpBytesPerSec: 1_500_000,
            netInterfaceName: "Wi-Fi"
        )
    }
}

private func fmtGB(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_073_741_824.0
    return String(format: "%.1f GB", gb).replacingOccurrences(of: ".", with: ",")
}

private func fmtTemp(_ c: Double?) -> String {
    guard let v = c else { return "—" }
    return "\(Int(v.rounded()))°C"
}

struct MonitorMacWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MonitorEntry

    var body: some View {
        let s = entry.snapshot
        Group {
            switch family {
            case .systemSmall:
                smallView(s)
            case .systemMedium:
                mediumView(s)
            default:
                largeView(s)
            }
        }
        .containerBackground(WColor.bg, for: .widget)
    }

    private func smallView(_ s: TelemetrySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(WColor.cpuPerf)
                Text("MonitorMac")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(WColor.textPrimary)
                Spacer()
            }

            compactBar("CPU", "\(Int(s.cpuTotalPercent.rounded()))%", s.cpuTotalPercent / 100.0, WColor.cpuPerf, temp: s.cpuTempC)
            compactBar("GPU", "\(Int(s.gpuDevicePercent.rounded()))%", s.gpuDevicePercent / 100.0, WColor.gpuGreen, temp: s.gpuTempC)
            compactBar("RAM", "\(Int(s.memoryUsedPercent.rounded()))%", s.memoryUsedPercent / 100.0, WColor.memPurple, temp: nil)

            Spacer(minLength: 0)

            HStack {
                Text(s.chipName)
                    .font(.system(size: 9))
                    .foregroundStyle(WColor.textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(s.thermalStateLabel)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(s.thermalStateLevel == 0 ? WColor.gpuGreen : WColor.thermalOrange)
            }
        }
        .padding(2)
    }

    private func mediumView(_ s: TelemetrySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(WColor.cpuPerf)
                    Text("MonitorMac")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(WColor.textPrimary)
                }
                Spacer()
                Text("\(s.chipName) · \(s.cpuCores.count) Núcl.")
                    .font(.system(size: 10))
                    .foregroundStyle(WColor.textSecondary)
            }

            HStack(spacing: 8) {
                tile(
                    label: "CPU",
                    value: "\(Int(s.cpuTotalPercent.rounded()))%",
                    sub: "Temp \(fmtTemp(s.cpuTempC))",
                    progress: s.cpuTotalPercent / 100.0,
                    accent: WColor.cpuPerf
                )
                tile(
                    label: "GPU",
                    value: "\(Int(s.gpuDevicePercent.rounded()))%",
                    sub: "Temp \(fmtTemp(s.gpuTempC))",
                    progress: s.gpuDevicePercent / 100.0,
                    accent: WColor.gpuGreen
                )
                tile(
                    label: "Memória",
                    value: "\(Int(s.memoryUsedPercent.rounded()))%",
                    sub: fmtGB(s.memoryUsedBytes),
                    progress: s.memoryUsedPercent / 100.0,
                    accent: WColor.memPurple
                )
                tile(
                    label: s.fans.isEmpty ? "Térmico" : "Ventoinha",
                    value: s.fans.first.map { "\(Int($0.rpm.rounded()))" } ?? s.thermalStateLabel,
                    sub: s.fans.first != nil ? "RPM · \(s.thermalStateLabel)" : "SSD \(fmtTemp(s.ssdTempC))",
                    progress: s.fans.first.map { $0.percent / 100.0 } ?? 0.25,
                    accent: WColor.cyan
                )
            }
        }
        .padding(2)
    }

    private func largeView(_ s: TelemetrySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(WColor.cpuPerf)
                    Text("MonitorMac")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(WColor.textPrimary)
                }
                Spacer()
                Text("\(s.chipName) · \(s.gpuCoreCount)C GPU")
                    .font(.system(size: 10.5))
                    .foregroundStyle(WColor.textSecondary)
            }

            HStack(spacing: 8) {
                tile(label: "CPU", value: "\(Int(s.cpuTotalPercent.rounded()))%", sub: fmtTemp(s.cpuTempC), progress: s.cpuTotalPercent / 100.0, accent: WColor.cpuPerf)
                tile(label: "GPU", value: "\(Int(s.gpuDevicePercent.rounded()))%", sub: fmtTemp(s.gpuTempC), progress: s.gpuDevicePercent / 100.0, accent: WColor.gpuGreen)
                tile(label: "Memória", value: "\(Int(s.memoryUsedPercent.rounded()))%", sub: fmtGB(s.memoryUsedBytes), progress: s.memoryUsedPercent / 100.0, accent: WColor.memPurple)
            }

            // Per-core mini bar chart
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Uso por Núcleo (\(s.cpuCores.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WColor.textPrimary)
                    Spacer()
                    HStack(spacing: 8) {
                        legendDot(WColor.cpuSuper, s.cpuTier0Name)
                        if s.cpuTier1Count > 0 {
                            legendDot(WColor.cpuPerf, s.cpuTier1Name)
                        }
                    }
                }

                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(s.cpuCores) { core in
                        let barColor = core.tierIndex == 0 ? WColor.cpuSuper : WColor.cpuPerf
                        VStack(spacing: 3) {
                            GeometryReader { geo in
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Color.white.opacity(0.06))
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(barColor)
                                        .frame(height: max(3, geo.size.height * min(max(core.usagePercent / 100.0, 0), 1)))
                                }
                            }
                            Text(core.shortLabel)
                                .font(.system(size: 7.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(WColor.textSecondary)
                        }
                    }
                }
                .frame(height: 82)
            }
            .padding(10)
            .background(WColor.card)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WColor.border, lineWidth: 0.8))

            // Temperatures & Fans row
            HStack(spacing: 8) {
                miniInfo("CPU Die", fmtTemp(s.cpuTempC), WColor.temp(s.cpuTempC))
                miniInfo("GPU Die", fmtTemp(s.gpuTempC), WColor.temp(s.gpuTempC))
                miniInfo("SSD", fmtTemp(s.ssdTempC), WColor.temp(s.ssdTempC))
                miniInfo("Bateria", fmtTemp(s.batteryTempC), WColor.temp(s.batteryTempC))
            }

            if !s.fans.isEmpty || s.systemPowerW != nil {
                HStack(spacing: 10) {
                    if let fan = s.fans.first {
                        HStack(spacing: 4) {
                            Image(systemName: "fanblades")
                                .font(.system(size: 9.5))
                                .foregroundStyle(WColor.cyan)
                            Text("\(Int(fan.rpm.rounded())) RPM")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(WColor.textSecondary)
                        }
                    }
                    if let gclk = s.gpuClockMHz {
                        Text("GPU \(Int(gclk.rounded())) MHz")
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(WColor.gpuGreen)
                    }
                    Spacer()
                    if let pwr = s.systemPowerW {
                        Text(String(format: "%.1f W", pwr).replacingOccurrences(of: ".", with: ","))
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(WColor.cpuSuper)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(2)
    }

    private func compactBar(_ label: String, _ value: String, _ progress: Double, _ accent: Color, temp: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WColor.textSecondary)
                Spacer()
                if let t = temp {
                    Text(fmtTemp(t))
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(WColor.temp(t))
                }
                Text(value)
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(accent)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.5).fill(Color.white.opacity(0.08))
                    RoundedRectangle(cornerRadius: 2.5).fill(accent)
                        .frame(width: max(0, geo.size.width * min(max(progress, 0), 1)))
                }
            }
            .frame(height: 5)
        }
    }

    private func tile(label: String, value: String, sub: String, progress: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(WColor.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 18, weight: .bold).monospacedDigit())
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.5).fill(Color.white.opacity(0.08))
                    RoundedRectangle(cornerRadius: 2.5).fill(accent)
                        .frame(width: max(0, geo.size.width * min(max(progress, 0), 1)))
                }
            }
            .frame(height: 4)
            Text(sub)
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(WColor.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(WColor.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WColor.border, lineWidth: 0.8))
    }

    private func miniInfo(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(WColor.textSecondary)
            Text(value)
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(WColor.card)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(WColor.border, lineWidth: 0.8))
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(WColor.textSecondary)
        }
    }
}

struct MonitorMacWidget: Widget {
    let kind: String = "MonitorMacWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MonitorProvider()) { entry in
            MonitorMacWidgetView(entry: entry)
        }
        .configurationDisplayName("MonitorMac")
        .description("Monitor de CPU, GPU, Memória, Temperatura e Ventoinhas em tempo real.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct MonitorMacWidgetBundle: WidgetBundle {
    var body: some Widget {
        MonitorMacWidget()
    }
}
