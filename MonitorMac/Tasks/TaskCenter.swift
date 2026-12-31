import Foundation
import AppKit
import UserNotifications

/// Todos os trabalhos. Um por parte do Mac de cada vez: Blender, vídeos, fotos e transcrição andam juntos.
@MainActor
final class TaskCenter: ObservableObject {
    static let shared = TaskCenter(peers: .shared, gate: .shared)
    let peers: TaskPeers
    let gate: LaneGate
    @Published private(set) var jobs: [TaskQueue] = []
    var notify = false
    var routes: ((String) -> [TaskRoute])?
    private var base: URL { peers.folder.appendingPathComponent("trabalhos", isDirectory: true) }

    init(peers: TaskPeers, gate: LaneGate) { self.peers = peers; self.gate = gate }

    func restore() {
        for f in (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: f.lastPathComponent) != nil {
            if let q = TaskQueue(saved: f, peers: peers, gate: gate) { attach(q) } else { try? FileManager.default.removeItem(at: f) }
        }
    }

    private func attach(_ q: TaskQueue) {
        if let routes { q.routes = routes }
        q.ended = { [weak self, weak q] in if let q { self?.announce(q) }; self?.advance() }
        jobs.append(q)
    }

    @discardableResult
    func add(_ job: TaskJob) -> TaskQueue? {
        guard !job.items.isEmpty, !job.workers.isEmpty else { return nil }
        let q = TaskQueue(job: job, peers: peers, gate: gate, base: base); attach(q); advance()
        if notify { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        return q
    }

    private func advance() {
        var busy = Set(jobs.filter(\.isActive).map(\.job.spec.kind.lane))
        for q in jobs where q.phase == .waiting && !busy.contains(q.job.spec.kind.lane) { busy.insert(q.job.spec.kind.lane); q.start() }
        objectWillChange.send()
    }

    func retry(_ q: TaskQueue) { q.resume(); advance() }
    func remove(_ q: TaskQueue) { guard !q.isActive else { return }; q.clearFiles(); jobs.removeAll { $0.id == q.id } }
    func stopAll() { jobs.filter(\.isActive).forEach { $0.cancel() } }

    private func announce(_ q: TaskQueue) {
        guard notify, NSApp?.isActive != true else { return }
        let c = UNMutableNotificationContent(); c.title = q.phase == .finished ? "\(q.job.name) pronto" : "\(q.job.name) parou"
        c.body = "\(q.count(.done)) de \(q.job.items.count) \(q.job.spec.kind.units(q.job.items.count))"; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: q.id, content: c, trigger: nil))
    }

    func apply(_ q: TaskQueue) { if let routes { q.routes = routes } }

    /// Mede a velocidade de verdade até outro Mac.
    func measure(_ id: String) async throws -> (Double, TaskRoute.Kind?) {
        let q = TaskQueue(job: TaskJob(name: "Rede", spec: TaskSpec(), output: "", workers: [], items: []), peers: peers, gate: gate, base: base)
        if let routes { q.routes = routes }
        return try await q.speed(id)
    }

    // MARK: - iPhone

    var state: CenterState {
        CenterState(name: peers.myName, jobs: jobs.map { q in
            let (p, t): (String, String) = { switch q.phase { case .waiting: return ("esperando", "Na fila"); case .preparing(let s): return ("rodando", s); case .running: return ("rodando", "Trabalhando"); case .paused: return ("pausado", "Pausado"); case .finished: return ("pronto", "Pronto"); case .stopped(let s): return ("parado", s) } }()
            return .init(id: q.id, name: q.job.name, kind: q.job.spec.kind, phase: p, text: t, done: q.count(.done), failed: q.count(.failed), total: q.job.items.count, remaining: q.remaining,
                         cards: q.cards.map { .init(id: $0.id, name: $0.name, status: $0.status, progress: $0.progress, temp: $0.temp, route: $0.route?.name, done: $0.done, out: $0.out) })
        })
    }

    func command(_ id: String, _ what: String) {
        guard let q = jobs.first(where: { $0.id == id }) else { return }
        switch what { case "pausar": q.setPaused(true); case "continuar": q.phase == .paused ? q.setPaused(false) : (q.isOver && q.phase != .finished ? retry(q) : ()); case "cancelar": q.cancel(); case "remover": remove(q); default: break }
        objectWillChange.send()
    }
}
