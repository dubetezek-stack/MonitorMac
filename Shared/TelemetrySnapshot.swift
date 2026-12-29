import Foundation

struct CoreMetric: Codable, Identifiable, Sendable, Equatable {
    var id: String { "\(tierIndex)-\(localIndex)" }
    let rawIndex: Int
    let tierIndex: Int        // 0 = highest tier (e.g. Super), 1 = second tier (e.g. Performance)
    let localIndex: Int
    let label: String         // e.g. "Núcleo S0", "Núcleo P0"
    let shortLabel: String    // e.g. "S0", "P0"
    let usagePercent: Double
}

struct FanMetric: Codable, Identifiable, Sendable, Equatable {
    let id: Int
    let name: String
    let rpm: Double
    let minRPM: Double
    let maxRPM: Double

    var percent: Double {
        let range = max(maxRPM - minRPM, 1.0)
        return min(max((rpm - minRPM) / range * 100.0, 0.0), 100.0)
    }
}

struct ThermalSnapshot: Codable, Sendable, Equatable {
    var cpuTempC: Double?
    var cpuPeakTempC: Double?
    var gpuTempC: Double?
    var gpuPeakTempC: Double?
    var socTempC: Double?
    var ssdTempC: Double?
    var batteryTempC: Double?
    var chassisTempC: Double?
    var fans: [FanMetric] = []
    var thermalStateLevel: Int = 0 // ProcessInfo.ThermalState rawValue
    var source: String = "Nenhum"

    var thermalStateLabel: String {
        switch thermalStateLevel {
        case 0: return "Normal"
        case 1: return "Moderado"
        case 2: return "Alto"
        case 3: return "Crítico"
        default: return "Desconhecido"
        }
    }
}

struct TelemetrySnapshot: Codable, Sendable, Equatable {
    let timestamp: Date
    let chipName: String
    let osVersion: String

    // CPU
    let cpuTotalPercent: Double
    let cpuCores: [CoreMetric]
    let cpuTier0Name: String
    let cpuTier1Name: String
    let cpuTier0Count: Int
    let cpuTier1Count: Int
    let uptimeSeconds: TimeInterval
    let loadAverage1: Double
    let loadAverage5: Double
    let loadAverage15: Double
    let processCount: Int
    let threadCount: Int

    // GPU
    let gpuName: String
    let gpuCoreCount: Int
    let gpuMetalLabel: String
    let gpuDevicePercent: Double
    let gpuRendererPercent: Double
    let gpuTilerPercent: Double
    let gpuMemoryUsedBytes: UInt64
    let gpuMemoryAllocBytes: UInt64

    // Memory
    let memoryTotalBytes: UInt64
    let memoryUsedBytes: UInt64
    let memoryAppBytes: UInt64
    let memoryWiredBytes: UInt64
    let memoryCompressedBytes: UInt64
    let memoryCachedBytes: UInt64
    let memoryFreeBytes: UInt64
    let swapUsedBytes: UInt64
    let swapTotalBytes: UInt64
    let memoryPressureLevel: Int // 1 = normal, 2 = warn, 4 = critical

    // Thermal & Fans
    let cpuTempC: Double?
    let cpuPeakTempC: Double?
    let gpuTempC: Double?
    let gpuPeakTempC: Double?
    let socTempC: Double?
    let ssdTempC: Double?
    let batteryTempC: Double?
    let chassisTempC: Double?
    let fans: [FanMetric]
    let thermalStateLevel: Int

    // Disk
    let diskReadBytesPerSec: Double
    let diskWriteBytesPerSec: Double
    let diskTotalBytes: UInt64
    let diskFreeBytes: UInt64

    // Network
    let netDownBytesPerSec: Double
    let netUpBytesPerSec: Double
    let netInterfaceName: String

    var memoryUsedPercent: Double {
        guard memoryTotalBytes > 0 else { return 0 }
        return min(max(Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100.0, 0), 100)
    }

    var memoryAvailableBytes: UInt64 {
        memoryTotalBytes > memoryUsedBytes ? memoryTotalBytes - memoryUsedBytes : 0
    }

    var memoryPressureLabel: String {
        switch memoryPressureLevel {
        case 2: return "Atenção (Amarelo)"
        case 4: return "Crítica (Vermelho)"
        default: return "Normal (Verde)"
        }
    }

    var thermalStateLabel: String {
        switch thermalStateLevel {
        case 0: return "Normal"
        case 1: return "Moderado"
        case 2: return "Alto"
        case 3: return "Crítico"
        default: return "Desconhecido"
        }
    }

    var diskUsedBytes: UInt64 {
        diskTotalBytes > diskFreeBytes ? diskTotalBytes - diskFreeBytes : 0
    }
}

enum SharedTelemetryStore {
    static let fileName = "com.monitormac.telemetry.json"

    static var fileURL: URL {
        // Resolve the real user home directory even from inside a sandboxed WidgetKit extension
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            let realHome = String(cString: dir)
            return URL(fileURLWithPath: realHome, isDirectory: true)
                .appendingPathComponent("Library/Caches/\(fileName)")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/\(fileName)")
    }

    static func save(_ snapshot: TelemetrySnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        let url = fileURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static func load(maxAge: TimeInterval = 180) -> TelemetrySnapshot? {
        let url = fileURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(TelemetrySnapshot.self, from: data) else { return nil }
        if maxAge > 0 && abs(Date().timeIntervalSince(snapshot.timestamp)) > maxAge {
            return nil
        }
        return snapshot
    }
}
