import Foundation
import AppKit
import Darwin

enum FanControlMode: String, CaseIterable, Identifiable {
    case auto
    case tempTarget
    case powerTarget
    case smartHybrid
    case manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Automático"
        case .tempTarget: return "Temp. Target"
        case .powerTarget: return "Power Target"
        case .smartHybrid: return "Inteligente"
        case .manual: return "Manual"
        }
    }
}

enum TempSensorSource: String, CaseIterable, Identifiable {
    case maxCpuGpu
    case cpu
    case gpu
    case soc
    case ssd

    var id: String { rawValue }

    var title: String {
        switch self {
        case .maxCpuGpu: return "Máx. CPU / GPU"
        case .cpu: return "CPU Die"
        case .gpu: return "GPU Die"
        case .soc: return "SoC / Memória"
        case .ssd: return "SSD (NAND)"
        }
    }
}

enum PowerSensorSource: String, CaseIterable, Identifiable {
    case system
    case cpu
    case gpu

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Sistema Total (W)"
        case .cpu: return "CPU Power (W)"
        case .gpu: return "GPU Power (W)"
        }
    }
}

enum FanPreset: String, CaseIterable, Identifiable {
    case auto
    case quiet
    case balanced
    case performance
    case maxCooling

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Automático"
        case .quiet: return "Silencioso"
        case .balanced: return "Equilibrado"
        case .performance: return "Performance"
        case .maxCooling: return "Máximo 100%"
        }
    }
}

@MainActor
final class FanControlManager: ObservableObject {
    static let shared = FanControlManager()
    static let socketPath = "/var/run/com.monitormac.fanhelper.sock"
    static let helperInstallPath = "/Library/PrivilegedHelperTools/com.monitormac.fanhelper"
    static let plistInstallPath = "/Library/LaunchDaemons/com.monitormac.fanhelper.plist"
    static let daemonLabel = "com.monitormac.fanhelper"

    private enum Keys {
        static let enabled = "MonitorMac.FanCtrl.Enabled"
        static let mode = "MonitorMac.FanCtrl.Mode"
        static let tempSensor = "MonitorMac.FanCtrl.TempSensor"
        static let powerSensor = "MonitorMac.FanCtrl.PowerSensor"
        static let tempStart = "MonitorMac.FanCtrl.TempStart"
        static let tempMax = "MonitorMac.FanCtrl.TempMax"
        static let powerStart = "MonitorMac.FanCtrl.PowerStart"
        static let powerMax = "MonitorMac.FanCtrl.PowerMax"
        static let manualPct = "MonitorMac.FanCtrl.ManualPct"
        static let safetyTemp = "MonitorMac.FanCtrl.SafetyTemp"
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Keys.enabled)
            if !isEnabled {
                smoothedNorm = nil
                computedTargetRPM = nil
                safetyOverrideActive = false
                activeReason = "Controle desativado (macOS gerenciando)"
                sendCommandAsync("AUTO")
            } else {
                refreshHelperStatus()
            }
        }
    }

    @Published var mode: FanControlMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode)
            if mode == .auto {
                smoothedNorm = nil
                computedTargetRPM = nil
                safetyOverrideActive = false
                activeReason = "Automático do macOS"
                sendCommandAsync("AUTO")
            }
        }
    }

    @Published var tempSensor: TempSensorSource {
        didSet { UserDefaults.standard.set(tempSensor.rawValue, forKey: Keys.tempSensor) }
    }
    @Published var powerSensor: PowerSensorSource {
        didSet { UserDefaults.standard.set(powerSensor.rawValue, forKey: Keys.powerSensor) }
    }
    @Published var tempStartC: Double {
        didSet { UserDefaults.standard.set(tempStartC, forKey: Keys.tempStart) }
    }
    @Published var tempMaxC: Double {
        didSet { UserDefaults.standard.set(tempMaxC, forKey: Keys.tempMax) }
    }
    @Published var powerStartW: Double {
        didSet { UserDefaults.standard.set(powerStartW, forKey: Keys.powerStart) }
    }
    @Published var powerMaxW: Double {
        didSet { UserDefaults.standard.set(powerMaxW, forKey: Keys.powerMax) }
    }
    @Published var manualPercent: Double {
        didSet { UserDefaults.standard.set(manualPercent, forKey: Keys.manualPct) }
    }
    @Published var safetyOverrideTempC: Double {
        didSet { UserDefaults.standard.set(safetyOverrideTempC, forKey: Keys.safetyTemp) }
    }

    @Published private(set) var helperConnected = false
    @Published private(set) var isInstalling = false
    @Published private(set) var macsFanControlConflict = false
    @Published private(set) var safetyOverrideActive = false
    @Published private(set) var computedTargetRPM: Double?
    @Published private(set) var activeReason = "Controle desativado (macOS gerenciando)"
    @Published private(set) var lastError: String?

    private var smoothedNorm: Double?
    private var lastAppliedNorm: Double?
    private var lastCommandSentAt: Date = .distantPast
    private let socketQueue = DispatchQueue(label: "com.monitormac.fancontrol.ipc", qos: .userInitiated)

    private init() {
        let d = UserDefaults.standard
        self.isEnabled = d.bool(forKey: Keys.enabled)
        self.mode = FanControlMode(rawValue: d.string(forKey: Keys.mode) ?? "") ?? .smartHybrid
        self.tempSensor = TempSensorSource(rawValue: d.string(forKey: Keys.tempSensor) ?? "") ?? .maxCpuGpu
        self.powerSensor = PowerSensorSource(rawValue: d.string(forKey: Keys.powerSensor) ?? "") ?? .system
        self.tempStartC = d.object(forKey: Keys.tempStart) != nil ? d.double(forKey: Keys.tempStart) : 55.0
        self.tempMaxC = d.object(forKey: Keys.tempMax) != nil ? d.double(forKey: Keys.tempMax) : 82.0
        self.powerStartW = d.object(forKey: Keys.powerStart) != nil ? d.double(forKey: Keys.powerStart) : 18.0
        self.powerMaxW = d.object(forKey: Keys.powerMax) != nil ? d.double(forKey: Keys.powerMax) : 45.0
        self.manualPercent = d.object(forKey: Keys.manualPct) != nil ? d.double(forKey: Keys.manualPct) : 55.0
        self.safetyOverrideTempC = d.object(forKey: Keys.safetyTemp) != nil ? d.double(forKey: Keys.safetyTemp) : 94.0
        checkMacsFanControlConflict()
    }

    func checkMacsFanControlConflict() {
        let apps = NSWorkspace.shared.runningApplications
        macsFanControlConflict = apps.contains { app in
            let name = (app.localizedName ?? "").lowercased()
            let bid = (app.bundleIdentifier ?? "").lowercased()
            return name.contains("macs fan control") || bid.contains("macsfancontrol")
        }
    }

    func refreshHelperStatus() {
        checkMacsFanControlConflict()
        socketQueue.async { [weak self] in
            let res = Self.sendCommandSync("PING")
            let ok = res?.hasPrefix("OK") == true
            Task { @MainActor [weak self] in
                self?.helperConnected = ok
            }
        }
    }

    func applyPreset(_ preset: FanPreset) {
        switch preset {
        case .auto:
            mode = .auto
        case .quiet:
            mode = .tempTarget
            tempSensor = .maxCpuGpu
            tempStartC = 62
            tempMaxC = 90
        case .balanced:
            mode = .smartHybrid
            tempSensor = .maxCpuGpu
            tempStartC = 55
            tempMaxC = 82
            powerSensor = .system
            powerStartW = 20
            powerMaxW = 45
        case .performance:
            mode = .smartHybrid
            tempSensor = .maxCpuGpu
            tempStartC = 48
            tempMaxC = 72
            powerSensor = .system
            powerStartW = 15
            powerMaxW = 35
        case .maxCooling:
            mode = .manual
            manualPercent = 100
        }
    }

    func restoreAutoNow() {
        mode = .auto
        smoothedNorm = nil
        computedTargetRPM = nil
        safetyOverrideActive = false
        activeReason = "Automático do macOS"
        sendCommandAsync("AUTO")
    }

    func restoreAutoSynchronously() {
        guard helperConnected else { return }
        _ = Self.sendCommandSync("AUTO")
    }

    // MARK: - Control Loop (called every 1s from SystemMonitorStore)
    func evaluate(snapshot: TelemetrySnapshot) {
        checkMacsFanControlConflict()
        guard isEnabled, mode != .auto, helperConnected, !snapshot.fans.isEmpty else {
            if !isEnabled {
                activeReason = "Controle desativado (macOS gerenciando)"
            } else if mode == .auto {
                activeReason = "Automático do macOS"
            } else if !helperConnected && isEnabled {
                activeReason = "Aguardando autorização do helper"
            }
            return
        }

        // Read chosen temperature
        let selectedTemp: Double? = {
            switch tempSensor {
            case .maxCpuGpu:
                let vals = [snapshot.cpuTempC, snapshot.gpuTempC].compactMap { $0 }
                return vals.max()
            case .cpu: return snapshot.cpuTempC
            case .gpu: return snapshot.gpuTempC
            case .soc: return snapshot.socTempC
            case .ssd: return snapshot.ssdTempC
            }
        }()

        // Read chosen power
        let selectedPower: Double? = {
            switch powerSensor {
            case .system: return snapshot.systemPowerW
            case .cpu: return snapshot.cpuPowerW
            case .gpu: return snapshot.gpuPowerW
            }
        }()

        // Compute raw target normalized speed 0.0 ... 1.0
        var targetNorm: Double = 0
        var reasonText = ""

        let hotPeak = [snapshot.cpuTempC, snapshot.gpuTempC].compactMap { $0 }.max() ?? 0
        if hotPeak >= safetyOverrideTempC {
            safetyOverrideActive = true
            targetNorm = 1.0
            reasonText = "Segurança Térmica (\(Int(hotPeak.rounded()))°C ≥ \(Int(safetyOverrideTempC))°C) → 100%"
        } else {
            safetyOverrideActive = false
            switch mode {
            case .auto:
                return
            case .tempTarget:
                let t = selectedTemp ?? 55.0
                let span = max(tempMaxC - tempStartC, 5.0)
                targetNorm = min(max((t - tempStartC) / span, 0), 1)
                reasonText = "\(tempSensor.title) \(Int(t.rounded()))°C"
            case .powerTarget:
                let p = selectedPower ?? 15.0
                let span = max(powerMaxW - powerStartW, 5.0)
                targetNorm = min(max((p - powerStartW) / span, 0), 1)
                reasonText = "\(powerSensor.title.replacingOccurrences(of: " (W)", with: "")) \(Formatters.formatWatts(p))"
            case .smartHybrid:
                let t = selectedTemp ?? 55.0
                let p = selectedPower ?? 15.0
                let tNorm = min(max((t - tempStartC) / max(tempMaxC - tempStartC, 5.0), 0), 1)
                let pNorm = min(max((p - powerStartW) / max(powerMaxW - powerStartW, 5.0), 0), 1)
                if tNorm >= pNorm {
                    targetNorm = tNorm
                    reasonText = "Temp. \(Int(t.rounded()))°C (dominante)"
                } else {
                    targetNorm = pNorm
                    reasonText = "Power \(Formatters.formatWatts(p)) (dominante)"
                }
            case .manual:
                targetNorm = min(max(manualPercent / 100.0, 0), 1)
                reasonText = "Manual fixo \(Int(manualPercent.rounded()))%"
            }
        }

        // Smooth transitions with EMA (alpha 0.25), skip smoothing on manual or safety override
        let effectiveNorm: Double
        if mode == .manual || safetyOverrideActive {
            effectiveNorm = targetNorm
            smoothedNorm = targetNorm
        } else if let prev = smoothedNorm {
            effectiveNorm = prev * 0.75 + targetNorm * 0.25
            smoothedNorm = effectiveNorm
        } else {
            effectiveNorm = targetNorm
            smoothedNorm = targetNorm
        }

        let primaryFan = snapshot.fans[0]
        let previewRPM = primaryFan.minRPM + effectiveNorm * (primaryFan.maxRPM - primaryFan.minRPM)
        computedTargetRPM = previewRPM
        activeReason = "\(reasonText) → \(Formatters.formatRPM(previewRPM))"

        // Send commands when delta >= 2% OR every 5s as keep-alive for the 15s watchdog
        let now = Date()
        let delta = abs(effectiveNorm - (lastAppliedNorm ?? -1))
        guard delta >= 0.02 || now.timeIntervalSince(lastCommandSentAt) >= 5.0 else { return }

        lastAppliedNorm = effectiveNorm
        lastCommandSentAt = now

        let commands = snapshot.fans.map { fan -> String in
            let rpm = fan.minRPM + effectiveNorm * (fan.maxRPM - fan.minRPM)
            return "SET \(fan.id) \(Int(rpm.rounded()))"
        }

        socketQueue.async { [weak self] in
            var anyErr: String?
            for cmd in commands {
                if let resp = Self.sendCommandSync(cmd) {
                    if resp.hasPrefix("ERR") {
                        anyErr = resp
                    }
                } else {
                    anyErr = "Helper desconectado"
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let anyErr {
                    self.lastError = anyErr
                    if anyErr == "Helper desconectado" {
                        self.helperConnected = false
                    }
                } else {
                    self.lastError = nil
                }
            }
        }
    }

    // MARK: - Privileged Helper Install / Uninstall
    func installHelper() {
        let helperSource = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/MonitorMacFanHelper").path
        guard FileManager.default.fileExists(atPath: helperSource) else {
            lastError = "MonitorMacFanHelper não encontrado no app bundle."
            return
        }

        isInstalling = true
        lastError = nil

        let plistContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(Self.daemonLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(Self.helperInstallPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
        </dict>
        </plist>
        """

        let tempPlist = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Self.daemonLabel).plist").path
        do {
            try plistContent.write(toFile: tempPlist, atomically: true, encoding: .utf8)
        } catch {
            isInstalling = false
            lastError = error.localizedDescription
            return
        }

        let shellCmd = """
        mkdir -p /Library/PrivilegedHelperTools && \
        cp -f '\(helperSource)' '\(Self.helperInstallPath)' && \
        chown root:wheel '\(Self.helperInstallPath)' && \
        chmod 755 '\(Self.helperInstallPath)' && \
        cp -f '\(tempPlist)' '\(Self.plistInstallPath)' && \
        chown root:wheel '\(Self.plistInstallPath)' && \
        chmod 644 '\(Self.plistInstallPath)' && \
        launchctl bootout system '\(Self.plistInstallPath)' 2>/dev/null || true; \
        launchctl bootstrap system '\(Self.plistInstallPath)' && \
        rm -f '\(tempPlist)'
        """

        runAdminShellScript(shellCmd) { [weak self] success, errMsg in
            guard let self else { return }
            self.isInstalling = false
            if success {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    self.refreshHelperStatus()
                }
            } else {
                self.lastError = errMsg ?? "Autorização cancelada."
            }
        }
    }

    func uninstallHelper() {
        restoreAutoSynchronously()
        isEnabled = false
        let shellCmd = """
        launchctl bootout system '\(Self.plistInstallPath)' 2>/dev/null || true; \
        rm -f '\(Self.plistInstallPath)' '\(Self.helperInstallPath)' '/var/run/com.monitormac.fanhelper.sock'
        """
        runAdminShellScript(shellCmd) { [weak self] success, errMsg in
            guard let self else { return }
            if success {
                self.helperConnected = false
                self.lastError = nil
            } else {
                self.lastError = errMsg ?? "Falha ao remover helper."
            }
        }
    }

    private func runAdminShellScript(_ script: String, completion: @escaping (Bool, String?) -> Void) {
        let escaped = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScriptSrc = "do shell script \"\(escaped)\" with administrator privileges"
        DispatchQueue.global(qos: .userInitiated).async {
            var errorDict: NSDictionary?
            let asObj = NSAppleScript(source: appleScriptSrc)
            let result = asObj?.executeAndReturnError(&errorDict)
            let ok = (result != nil)
            let msg = errorDict?[NSAppleScript.errorMessage] as? String
            Task { @MainActor in
                completion(ok, msg)
            }
        }
    }

    // MARK: - Unix Domain Socket Client
    private func sendCommandAsync(_ cmd: String) {
        socketQueue.async {
            _ = Self.sendCommandSync(cmd)
        }
    }

    nonisolated private static func sendCommandSync(_ command: String) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() where i < raw.count - 1 {
                raw[i] = b
            }
        }

        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                connect(fd, sptr, socklen_t(MemoryLayout<sockaddr_un>.stride))
            }
        }
        guard rc == 0 else { return nil }

        let payload = command + "\n"
        _ = payload.withCString { cstr in
            write(fd, cstr, strlen(cstr))
        }

        var buf = [UInt8](repeating: 0, count: 1024)
        let n = read(fd, &buf, buf.count - 1)
        guard n > 0 else { return nil }
        return String(bytes: buf.prefix(n), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
