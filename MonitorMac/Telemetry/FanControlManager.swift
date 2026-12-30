import Foundation
import AppKit
import Darwin

enum FanControlMode: String, Codable, CaseIterable, Identifiable {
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

enum TempSensorSource: String, Codable, CaseIterable, Identifiable {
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

enum PowerSensorSource: String, Codable, CaseIterable, Identifiable {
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

struct PerFanConfig: Codable, Equatable, Identifiable {
    let id: Int
    var mode: FanControlMode
    var tempSensor: TempSensorSource
    var powerSensor: PowerSensorSource
    var tempStartC: Double
    var tempMaxC: Double
    var powerStartW: Double
    var powerMaxW: Double
    var manualPercent: Double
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
        static let independent = "MonitorMac.FanCtrl.Independent"
        static let perFanConfigs = "MonitorMac.FanCtrl.PerFanConfigs"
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
                resetSmoothing()
                computedTargetRPM = nil
                safetyOverrideActive = false
                activeReason = "Controle desativado (macOS gerenciando)"
                sendCommandAsync("AUTO")
            } else {
                refreshHelperStatus()
            }
        }
    }

    @Published var independentControl: Bool {
        didSet {
            UserDefaults.standard.set(independentControl, forKey: Keys.independent)
            resetSmoothing()
            lastAppliedByFan.removeAll()
        }
    }

    @Published var perFanConfigs: [Int: PerFanConfig] {
        didSet {
            savePerFanConfigs()
        }
    }

    @Published var mode: FanControlMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode)
            if mode == .auto && !independentControl {
                resetSmoothing()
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
    @Published private(set) var helperDiagnostic: String?
    @Published private(set) var isInstalling = false
    @Published private(set) var awaitingInstaller = false
    @Published private(set) var macsFanControlConflict = false
    @Published private(set) var safetyOverrideActive = false
    @Published private(set) var computedTargetRPM: Double?
    @Published private(set) var perFanTargetRPM: [Int: Double] = [:]
    @Published private(set) var perFanReasons: [Int: String] = [:]
    @Published private(set) var activeReason = "Controle desativado (macOS gerenciando)"
    @Published private(set) var lastError: String?

    private var smoothedNormByFan: [Int: Double] = [:]
    private var lastAppliedByFan: [Int: Double] = [:]
    private var lastAutoByFan: [Int: Bool] = [:]
    private var lastCommandSentAt: Date = .distantPast
    private var lastConflictCheckAt: Date = .distantPast
    private var installerPollTask: Task<Void, Never>?
    private let socketQueue = DispatchQueue(label: "com.monitormac.fancontrol.ipc", qos: .userInitiated)

    private init() {
        let d = UserDefaults.standard
        self.isEnabled = d.bool(forKey: Keys.enabled)
        self.independentControl = d.bool(forKey: Keys.independent)
        self.mode = FanControlMode(rawValue: d.string(forKey: Keys.mode) ?? "") ?? .smartHybrid
        self.tempSensor = TempSensorSource(rawValue: d.string(forKey: Keys.tempSensor) ?? "") ?? .maxCpuGpu
        self.powerSensor = PowerSensorSource(rawValue: d.string(forKey: Keys.powerSensor) ?? "") ?? .system
        self.tempStartC = d.object(forKey: Keys.tempStart) != nil ? d.double(forKey: Keys.tempStart) : 55.0
        self.tempMaxC = d.object(forKey: Keys.tempMax) != nil ? d.double(forKey: Keys.tempMax) : 82.0
        self.powerStartW = d.object(forKey: Keys.powerStart) != nil ? d.double(forKey: Keys.powerStart) : 18.0
        self.powerMaxW = d.object(forKey: Keys.powerMax) != nil ? d.double(forKey: Keys.powerMax) : 45.0
        self.manualPercent = d.object(forKey: Keys.manualPct) != nil ? d.double(forKey: Keys.manualPct) : 55.0
        self.safetyOverrideTempC = d.object(forKey: Keys.safetyTemp) != nil ? d.double(forKey: Keys.safetyTemp) : 94.0

        if let raw = d.data(forKey: Keys.perFanConfigs),
           let decoded = try? JSONDecoder().decode([Int: PerFanConfig].self, from: raw) {
            self.perFanConfigs = decoded
        } else {
            self.perFanConfigs = [:]
        }
        checkMacsFanControlConflict()
    }

    private func savePerFanConfigs() {
        if let data = try? JSONEncoder().encode(perFanConfigs) {
            UserDefaults.standard.set(data, forKey: Keys.perFanConfigs)
        }
    }

    private func resetSmoothing() {
        smoothedNormByFan.removeAll()
        lastAppliedByFan.removeAll()
        lastAutoByFan.removeAll()
    }

    func config(for fanIndex: Int, fanCount: Int) -> PerFanConfig {
        if let existing = perFanConfigs[fanIndex] {
            return existing
        }
        let defaultSensor: TempSensorSource = {
            if fanCount <= 1 { return .maxCpuGpu }
            if fanIndex == 0 { return .cpu }
            if fanIndex == 1 { return .gpu }
            return .maxCpuGpu
        }()
        let defaultPower: PowerSensorSource = {
            if fanCount <= 1 { return .system }
            if fanIndex == 0 { return .cpu }
            if fanIndex == 1 { return .gpu }
            return .system
        }()
        return PerFanConfig(
            id: fanIndex,
            mode: .tempTarget,
            tempSensor: defaultSensor,
            powerSensor: defaultPower,
            tempStartC: 55.0,
            tempMaxC: 82.0,
            powerStartW: 18.0,
            powerMaxW: 45.0,
            manualPercent: 55.0
        )
    }

    func updateConfig(_ cfg: PerFanConfig) {
        perFanConfigs[cfg.id] = cfg
        lastAutoByFan[cfg.id] = false
    }

    func applySplitCPUGPU(fans: [FanMetric]) {
        independentControl = true
        for fan in fans {
            var cfg = config(for: fan.id, fanCount: fans.count)
            cfg.mode = .tempTarget
            if fans.count == 1 {
                cfg.tempSensor = .maxCpuGpu
            } else if fan.id == 0 {
                cfg.tempSensor = .cpu
            } else if fan.id == 1 {
                cfg.tempSensor = .gpu
            } else {
                cfg.tempSensor = .maxCpuGpu
            }
            cfg.tempStartC = 55
            cfg.tempMaxC = 82
            perFanConfigs[fan.id] = cfg
        }
        resetSmoothing()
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
            var diag: String?
            if ok, let d = Self.sendCommandSync("DIAG"), d.hasPrefix("OK ") {
                diag = String(d.dropFirst(3))
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.helperConnected = ok
                if ok {
                    self.helperDiagnostic = diag
                    self.awaitingInstaller = false
                    self.installerPollTask?.cancel()
                    self.installerPollTask = nil
                    self.lastError = nil
                } else {
                    self.helperDiagnostic = nil
                }
            }
        }
    }

    func applyPreset(_ preset: FanPreset) {
        independentControl = false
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
        independentControl = false
        resetSmoothing()
        computedTargetRPM = nil
        perFanTargetRPM.removeAll()
        perFanReasons.removeAll()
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
        guard isEnabled, helperConnected, !snapshot.fans.isEmpty else {
            if !isEnabled {
                activeReason = "Controle desativado (macOS gerenciando)"
            } else if !helperConnected && isEnabled {
                activeReason = "Aguardando autorização do helper"
            }
            return
        }

        if Date().timeIntervalSince(lastConflictCheckAt) >= 10.0 {
            lastConflictCheckAt = Date()
            checkMacsFanControlConflict()
        }

        if !independentControl && mode == .auto {
            activeReason = "Automático do macOS"
            return
        }

        let hotPeak = [snapshot.cpuTempC, snapshot.gpuTempC].compactMap { $0 }.max() ?? 0
        let triggerSafety = hotPeak >= safetyOverrideTempC
        safetyOverrideActive = triggerSafety

        let now = Date()
        let forceKeepAlive = now.timeIntervalSince(lastCommandSentAt) >= 2.0
        var commandsToSend: [String] = []
        var summaryParts: [String] = []

        for fan in snapshot.fans {
            let cfg: PerFanConfig
            if independentControl && snapshot.fans.count > 1 {
                cfg = config(for: fan.id, fanCount: snapshot.fans.count)
            } else {
                cfg = PerFanConfig(
                    id: fan.id,
                    mode: mode,
                    tempSensor: tempSensor,
                    powerSensor: powerSensor,
                    tempStartC: tempStartC,
                    tempMaxC: tempMaxC,
                    powerStartW: powerStartW,
                    powerMaxW: powerMaxW,
                    manualPercent: manualPercent
                )
            }

            if !triggerSafety && cfg.mode == .auto {
                perFanTargetRPM.removeValue(forKey: fan.id)
                perFanReasons[fan.id] = "Automático (macOS)"
                summaryParts.append("F\(fan.id + 1): Auto")
                if lastAutoByFan[fan.id] != true {
                    lastAutoByFan[fan.id] = true
                    lastAppliedByFan.removeValue(forKey: fan.id)
                    smoothedNormByFan.removeValue(forKey: fan.id)
                    commandsToSend.append("AUTO_FAN \(fan.id)")
                }
                continue
            }

            lastAutoByFan[fan.id] = false

            let (rawNorm, reasonLabel) = computeTarget(snapshot: snapshot, config: cfg, safetyHit: triggerSafety, hotPeak: hotPeak)
            let effectiveNorm: Double
            if cfg.mode == .manual || triggerSafety {
                effectiveNorm = rawNorm
                smoothedNormByFan[fan.id] = rawNorm
            } else if let prev = smoothedNormByFan[fan.id] {
                effectiveNorm = prev * 0.75 + rawNorm * 0.25
                smoothedNormByFan[fan.id] = effectiveNorm
            } else {
                effectiveNorm = rawNorm
                smoothedNormByFan[fan.id] = rawNorm
            }

            let rpm = fan.minRPM + effectiveNorm * (fan.maxRPM - fan.minRPM)
            perFanTargetRPM[fan.id] = rpm
            perFanReasons[fan.id] = "\(reasonLabel) → \(Formatters.formatRPM(rpm))"
            summaryParts.append("F\(fan.id + 1): \(Int(rpm.rounded())) RPM")

            let delta = abs(effectiveNorm - (lastAppliedByFan[fan.id] ?? -1))
            if delta >= 0.02 || forceKeepAlive {
                lastAppliedByFan[fan.id] = effectiveNorm
                commandsToSend.append("SET \(fan.id) \(Int(rpm.rounded()))")
            }
        }

        computedTargetRPM = perFanTargetRPM[0] ?? perFanTargetRPM.values.first
        if independentControl && snapshot.fans.count > 1 {
            activeReason = triggerSafety
                ? "Segurança Térmica (\(Int(hotPeak.rounded()))°C) → 100%"
                : summaryParts.joined(separator: " · ")
        } else if let firstReason = perFanReasons[snapshot.fans[0].id] {
            activeReason = firstReason
        }

        guard !commandsToSend.isEmpty else { return }
        lastCommandSentAt = now

        socketQueue.async { [weak self] in
            var anyErr: String?
            for cmd in commandsToSend {
                if let resp = Self.sendCommandSync(cmd) {
                    if resp.hasPrefix("ERR") { anyErr = resp }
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

    private func computeTarget(
        snapshot: TelemetrySnapshot,
        config cfg: PerFanConfig,
        safetyHit: Bool,
        hotPeak: Double
    ) -> (Double, String) {
        if safetyHit {
            return (1.0, "Segurança (\(Int(hotPeak.rounded()))°C)")
        }

        let selectedTemp: Double? = {
            switch cfg.tempSensor {
            case .maxCpuGpu:
                return [snapshot.cpuTempC, snapshot.gpuTempC].compactMap { $0 }.max()
            case .cpu: return snapshot.cpuTempC
            case .gpu: return snapshot.gpuTempC
            case .soc: return snapshot.socTempC
            case .ssd: return snapshot.ssdTempC
            }
        }()

        let selectedPower: Double? = {
            switch cfg.powerSensor {
            case .system: return snapshot.systemPowerW
            case .cpu: return snapshot.cpuPowerW
            case .gpu: return snapshot.gpuPowerW
            }
        }()

        switch cfg.mode {
        case .auto:
            return (0, "Automático")
        case .tempTarget:
            let t = selectedTemp ?? 55.0
            let norm = min(max((t - cfg.tempStartC) / max(cfg.tempMaxC - cfg.tempStartC, 5.0), 0), 1)
            return (norm, "\(cfg.tempSensor.title) \(Int(t.rounded()))°C")
        case .powerTarget:
            let p = selectedPower ?? 15.0
            let norm = min(max((p - cfg.powerStartW) / max(cfg.powerMaxW - cfg.powerStartW, 5.0), 0), 1)
            return (norm, "\(cfg.powerSensor.title.replacingOccurrences(of: " (W)", with: "")) \(Formatters.formatWatts(p))")
        case .smartHybrid:
            let t = selectedTemp ?? 55.0
            let p = selectedPower ?? 15.0
            let tNorm = min(max((t - cfg.tempStartC) / max(cfg.tempMaxC - cfg.tempStartC, 5.0), 0), 1)
            let pNorm = min(max((p - cfg.powerStartW) / max(cfg.powerMaxW - cfg.powerStartW, 5.0), 0), 1)
            if tNorm >= pNorm {
                return (tNorm, "Temp. \(Int(t.rounded()))°C")
            } else {
                return (pNorm, "Power \(Formatters.formatWatts(p))")
            }
        case .manual:
            return (min(max(cfg.manualPercent / 100.0, 0), 1), "Manual \(Int(cfg.manualPercent.rounded()))%")
        }
    }

    // MARK: - Privileged Helper Install / Uninstall
    func installHelperWithTouchIDInstaller() {
        let pkgSource = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/MonitorMacFanHelper.pkgdata")
        guard FileManager.default.fileExists(atPath: pkgSource.path) else {
            // Fallback for Xcode debug builds without scripts/build_installer.sh
            installHelper()
            return
        }

        do {
            let cacheDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/MonitorMacUpdates", isDirectory: true)
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            let destURL = cacheDir.appendingPathComponent("MonitorMacFanHelper.pkg")
            try? FileManager.default.removeItem(at: destURL)
            try FileManager.default.copyItem(at: pkgSource, to: destURL)
            _ = removexattr(destURL.path, "com.apple.quarantine", 0)

            awaitingInstaller = true
            lastError = nil
            NSWorkspace.shared.open(destURL)

            installerPollTask?.cancel()
            installerPollTask = Task { [weak self] in
                for _ in 0..<120 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                    let ok = await withCheckedContinuation { cont in
                        DispatchQueue.global(qos: .utility).async {
                            let res = Self.sendCommandSync("PING")
                            cont.resume(returning: res?.hasPrefix("OK") == true)
                        }
                    }
                    if ok {
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.helperConnected = true
                            self.awaitingInstaller = false
                            self.lastError = nil
                            self.installerPollTask = nil
                        }
                        return
                    }
                }
                await MainActor.run { [weak self] in
                    self?.awaitingInstaller = false
                    self?.installerPollTask = nil
                }
            }
        } catch {
            awaitingInstaller = false
            lastError = "Falha ao abrir instalador: \(error.localizedDescription)"
        }
    }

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
        /usr/bin/xattr -dr com.apple.quarantine '\(Self.helperInstallPath)' 2>/dev/null || true; \
        chown root:wheel '\(Self.helperInstallPath)' && \
        chmod 755 '\(Self.helperInstallPath)' && \
        cp -f '\(tempPlist)' '\(Self.plistInstallPath)' && \
        chown root:wheel '\(Self.plistInstallPath)' && \
        chmod 644 '\(Self.plistInstallPath)' && \
        launchctl bootout system '\(Self.plistInstallPath)' 2>/dev/null || true; \
        sleep 0.5; \
        launchctl enable system/\(Self.daemonLabel) 2>/dev/null || true; \
        launchctl bootstrap system '\(Self.plistInstallPath)' && \
        launchctl kickstart -kp system/\(Self.daemonLabel) 2>/dev/null || true; \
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

        var recvTV = timeval(tv_sec: 5, tv_usec: 0)
        var sendTV = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &recvTV, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &sendTV, socklen_t(MemoryLayout<timeval>.size))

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
