import Foundation
import AppKit
import IOKit

/// Decide o que cabe neste Mac agora: uma fila por parte do computador, temperatura e se tem gente usando.
@MainActor
final class LaneGate: ObservableObject {
    struct Settings: Codable, Equatable { var gpu = true; var cpu = true; var media = true; var neural = true; var idleOnly = false; var maxTemp = 95.0 }
    static let shared = LaneGate(key: "MonitorMac.LaneSettings")

    @Published var settings: Settings { didSet { if let key, let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: key) } } }
    @Published private(set) var used: [TaskLane: Int] = [:]
    @Published private(set) var hot = false
    var temperature: () -> Double? = { nil }
    var critical: () -> Bool = { ProcessInfo.processInfo.thermalState == .critical }
    var idleSeconds: () -> Double = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }
    private let key: String?
    private var runners: [ObjectIdentifier: TaskRunner] = [:]
    private var watch: Task<Void, Never>?

    /// Mac sem ventoinha faz uma coisa por vez, para não esquentar.
    static let fanless: Bool = {
        let node = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product"); guard node != 0 else { return false }; defer { IOObjectRelease(node) }
        guard let d = IORegistryEntryCreateCFProperty(node, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return false }
        return String(decoding: d, as: UTF8.self).contains("MacBook Air")
    }()
    var oneAtATime = LaneGate.fanless

    init(key: String? = nil) {
        self.key = key
        settings = key.flatMap { UserDefaults.standard.data(forKey: $0) }.flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }

    func capacity(_ lane: TaskLane) -> Int { lane == .cpu ? max(2, ProcessInfo.processInfo.activeProcessorCount / 3) : 1 }
    var slots: [String: Int] { Dictionary(uniqueKeysWithValues: TaskLane.allCases.map { ($0.rawValue, allowed($0) ? capacity($0) : 0) }) }
    private func allowed(_ l: TaskLane) -> Bool { switch l { case .gpu: return settings.gpu; case .cpu: return settings.cpu; case .media: return settings.media; case .neural: return settings.neural } }

    /// Motivo para não aceitar agora. O dono do Mac pode usar o próprio Mac mesmo mexendo nele.
    func refusal(_ lane: TaskLane, remote: Bool) -> String? {
        check()
        if hot { return "esfriando" }
        if remote && !allowed(lane) { return "\(lane.name) reservada para o dono" }
        if remote && settings.idleOnly && idleSeconds() < 300 { return "em uso pelo dono" }
        if used[lane, default: 0] >= capacity(lane) { return "\(lane.name) ocupada" }
        if oneAtATime && used.contains(where: { $0.key != lane && $0.value > 0 }) { return "terminando outra tarefa" }
        return nil
    }

    func enter(_ lane: TaskLane, _ r: TaskRunner) {
        used[lane, default: 0] += 1; runners[ObjectIdentifier(r)] = r
        if hot { r.setSuspended(true) }
        guard watch == nil else { return }
        watch = Task { [weak self] in while !Task.isCancelled { self?.check(); try? await Task.sleep(for: .seconds(2)) } }
    }

    func leave(_ lane: TaskLane, _ r: TaskRunner) {
        used[lane, default: 1] -= 1; runners[ObjectIdentifier(r)] = nil
        if runners.isEmpty { watch?.cancel(); watch = nil }
    }

    /// Para no limite e só volta 12 graus abaixo.
    private func check() {
        let t = temperature() ?? 0
        let now = hot ? (critical() || t > settings.maxTemp - 12) : (critical() || t >= settings.maxTemp)
        if now != hot { hot = now; runners.values.forEach { $0.setSuspended(now) } }
    }
}
