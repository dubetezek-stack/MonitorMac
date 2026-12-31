import SwiftUI
import UserNotifications
import UIKit
import Network

/// Acompanha as tarefas dos Macs que autorizaram este iPhone.
@MainActor
final class PhoneTasks: ObservableObject {
    static let shared = PhoneTasks()
    @Published private(set) var states: [String: CenterState] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published var asking: String?
    @Published var code: String?
    @Published var message: String?
    let peers = TaskPeers.shared
    private var loop: Task<Void, Never>?
    private var answer: CheckedContinuation<Bool, Never>?
    private var link: TaskLink?
    private var phases: [String: String] = [:]
    private var bg = UIBackgroundTaskIdentifier.invalid

    func active() {
        endBackground()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: states.values.flatMap(\.jobs).map { "previsao-" + $0.id })
        TaskBrowser.shared.start(); ChatSync.shared.start()
        guard loop == nil else { return }
        loop = Task { [weak self] in while !Task.isCancelled { await self?.poll(); try? await Task.sleep(for: .seconds(2)) } }
    }

    /// O iPhone congela o app logo depois de sair dele. Deixa marcado um aviso para a hora em que a conta diz que termina.
    func background() {
        for s in states.values { for j in s.jobs where j.phase == "rodando" {
            guard let r = j.remaining, r > 20 else { continue }
            let c = UNMutableNotificationContent(); c.title = "\(j.name): deve estar pronto"; c.body = "Previsão de quando você saiu do app. Abra para conferir em \(s.name)."; c.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "previsao-" + j.id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: r + 5, repeats: false)))
        } }
        guard bg == .invalid else { return }
        bg = UIApplication.shared.beginBackgroundTask { [weak self] in Task { @MainActor in self?.suspend() } }
        if bg == .invalid { suspend() }
    }
    private func suspend() { loop?.cancel(); loop = nil; ChatSync.shared.stop(); TaskBrowser.shared.stop(); endBackground() }
    private func endBackground() { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }

    #if DEBUG
    /// Só no teste do simulador: autoriza o primeiro Mac e manda pausar.
    private var auto = ProcessInfo.processInfo.environment["TAREFAS_AUTO"] == "1"
    private func rehearse() {
        guard auto else { return }
        if code != nil, message == nil { confirm(true) }
        if peers.list.isEmpty, asking == nil, let m = TaskBrowser.shared.macs.first(where: { $0.phone && $0.name == "Mac de teste" && $0.pairEndpoint != nil }) { ask(m) }
        for (id, s) in states { if let j = s.jobs.first(where: { $0.phase == "rodando" && $0.kind == .blender && $0.cards.contains { $0.progress > 0 } }) { auto = false; send("pausar", job: j.id, to: id) } }
    }
    #endif

    private func poll() async {
        #if DEBUG
        rehearse()
        #endif
        for p in peers.list where p.outboundSecret != nil { await call(p, .init("estado", from: peers.myID)) } }

    func send(_ command: String, job: String, to id: String) {
        guard let p = peers.list.first(where: { $0.id == id }) else { return }
        var q = TaskWire.Request("comando", from: peers.myID); q.job = job; q.command = command
        Task { await call(p, q) }
    }

    private func call(_ p: TaskPeer, _ request: TaskWire.Request) async {
        guard let secret = p.outboundSecret else { return }
        var q = request; q.sign(secret); var last = "Fora do ar ou com o controle pelo iPhone desligado"
        for w in TaskBrowser.shared.routes(p.id) {
            let l = TaskLink(NWConnection(to: w.endpoint, using: TaskLink.secure([(peers.myID, secret)]))); defer { l.close() }
            do {
                try await l.open(timeout: 3); try await l.send(json: q); let r = try await l.receive(TaskWire.Reply.self, timeout: 8)
                guard r.ok, let s = r.state else { throw TaskError(.refused, r.error ?? "Sem resposta") }
                note(s); states[p.id] = s; errors[p.id] = nil; RemoteAI.shared.set(p.id, s.ai); return
            } catch { last = error.localizedDescription }
        }
        states[p.id] = nil; errors[p.id] = last; RemoteAI.shared.set(p.id, nil)
    }

    private func note(_ s: CenterState) {
        for j in s.jobs {
            if phases[j.id] == "rodando", j.phase == "pronto" || j.phase == "parado" {
                let c = UNMutableNotificationContent(); c.title = j.phase == "pronto" ? "\(j.name) pronto" : "\(j.name) parou"; c.body = "\(j.done) de \(j.total) \(j.kind.units(j.total)) em \(s.name)"; c.sound = .default
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["previsao-" + j.id])
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: j.id, content: c, trigger: nil))
            }
            phases[j.id] = j.phase
        }
    }

    // MARK: - Autorizar

    func ask(_ mac: FoundMac) {
        guard asking == nil, let e = mac.pairEndpoint else { return }
        asking = mac.name; code = nil; message = nil
        Task {
            let l = TaskLink(.init(to: e, using: TaskLink.plain())); link = l; defer { l.close(); link = nil }
            do {
                try await l.open(); let r = try await TaskPairing.ask(l, id: peers.myID, name: UIDevice.current.name, role: "fone")
                guard r.id == mac.id else { throw TaskError(.refused, "Quem respondeu não foi esse Mac") }
                code = r.code
                async let verdict = l.receive(TaskPairing.Verdict.self, timeout: 130)
                guard await withCheckedContinuation({ answer = $0 }) else { l.close(); _ = try? await verdict; return }
                message = "Agora autorize na tela de \(mac.name)…"
                guard try await verdict.ok else { throw TaskError(.refused, "\(mac.name) recusou") }
                peers.add(id: r.id, name: r.name, secret: r.secret, inbound: false); try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(400))
                close()
                #if DEBUG
                if ProcessInfo.processInfo.environment["TAREFAS_AUTO"] == "1" { return }
                #endif
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch { answer = nil; if asking != nil { code = nil; message = error.localizedDescription } }
        }
    }
    func confirm(_ ok: Bool) { answer?.resume(returning: ok); answer = nil }
    func close() { confirm(false); link?.close(); asking = nil; code = nil; message = nil }
    func forget(_ id: String) { peers.remove(id, inbound: false); states[id] = nil; errors[id] = nil; RemoteAI.shared.set(id, nil) }
}

/// Parte "Tarefas" da tela inicial.
struct PhoneTasksView: View {
    @ObservedObject private var tasks = PhoneTasks.shared
    @ObservedObject private var peers = TaskPeers.shared
    @ObservedObject private var browser = TaskBrowser.shared

    var body: some View {
        let known = peers.list.filter { $0.outboundSecret != nil }, new = browser.macs.filter { m in m.phone && m.pairEndpoint != nil && !known.contains { $0.id == m.id } }
        VStack(alignment: .leading, spacing: 12) {
            Text("Cluster MAC").font(.system(size: 17, weight: .bold)).foregroundStyle(AppTheme.textPrimary)
            if known.isEmpty && new.isEmpty { small("No Mac, abra Cluster MAC e ligue \"Acompanhar e controlar pelo iPhone\".") }
            ForEach(known) { p in
                HStack {
                    Image(systemName: "desktopcomputer").foregroundStyle(AppTheme.cpuPerf); Text(p.name).font(.system(size: 15, weight: .semibold)); Spacer()
                    Menu { Button("Esquecer este Mac", role: .destructive) { tasks.forget(p.id) } } label: { Image(systemName: "ellipsis").frame(width: 44, height: 30) }.accessibilityLabel("Opções de \(p.name)")
                }
                if let s = tasks.states[p.id] { if s.jobs.isEmpty { small("Nenhuma tarefa agora") }; ForEach(s.jobs) { job($0, p.id) } } else { small(tasks.errors[p.id] ?? "Procurando…") }
            }
            ForEach(new) { m in HStack { Text(m.name).font(.system(size: 15, weight: .medium)); Spacer(); Button("Autorizar") { tasks.ask(m) }.buttonStyle(.borderedProminent) } }
        }
        .foregroundStyle(AppTheme.textPrimary).frame(maxWidth: .infinity, alignment: .leading).padding(16).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .sheet(isPresented: Binding(get: { tasks.asking != nil }, set: { if !$0 { tasks.close() } })) { sheet.presentationDetents([.medium]) }
    }

    private func small(_ s: String) -> some View { Text(s).font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary) }

    private func job(_ j: CenterState.Job, _ mac: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Image(systemName: j.kind.icon).foregroundStyle(AppTheme.cpuPerf); Text(j.name).font(.system(size: 15, weight: .semibold)).lineLimit(1); Spacer(); Text("\(j.done)/\(j.total)").monospacedDigit() }
            ProgressView(value: Double(min(j.done, j.total)), total: Double(max(1, j.total))).tint(j.phase == "parado" ? AppTheme.thermalOrange : AppTheme.gpuDevice)
            small(j.text + (j.remaining.map { $0 > 0 ? ", faltam cerca de \(Self.time($0))" : "" } ?? "") + (j.failed > 0 ? ", \(j.failed) com erro" : ""))
            if ["rodando", "pausado"].contains(j.phase) {
                ForEach(j.cards) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(c.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1); Spacer(); Text([c.route, c.temp.map { "\(Int($0)) °C" }, "\(c.done)"].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary) }
                        ProgressView(value: min(1, max(0, c.progress))).tint(AppTheme.cpuPerf); Text(c.status).font(.system(size: 11)).foregroundStyle(c.out ? AppTheme.thermalHot : AppTheme.textSecondary).lineLimit(2)
                    }
                }
            }
            HStack(spacing: 10) {
                if j.phase == "rodando" { act("Pausar", "pausar", j, mac) }
                if j.phase == "pausado" { act("Continuar", "continuar", j, mac) }
                if j.phase == "parado", j.done < j.total { act("Fazer o que falta", "continuar", j, mac) }
                if ["rodando", "pausado", "esperando"].contains(j.phase) { act("Cancelar", "cancelar", j, mac).tint(AppTheme.thermalHot) }
                if ["pronto", "parado"].contains(j.phase) { act("Tirar da lista", "remover", j, mac) }
            }
        }
        .padding(12).background(AppTheme.bgChart).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private func act(_ t: String, _ c: String, _ j: CenterState.Job, _ mac: String) -> some View { Button(t) { tasks.send(c, job: j.id, to: mac) }.buttonStyle(.bordered) }

    private var sheet: some View {
        VStack(spacing: 18) {
            Text("Autorizar \(tasks.asking ?? "")").font(.system(size: 19, weight: .bold))
            if let c = tasks.code { Text("\(c.prefix(3)) \(c.suffix(3))").font(.system(size: 42, weight: .bold).monospacedDigit()).foregroundStyle(AppTheme.cpuSuper); Text("Confira se o mesmo código aparece na tela do Mac.").multilineTextAlignment(.center) }
            if let m = tasks.message { Text(m).foregroundStyle(AppTheme.textSecondary).multilineTextAlignment(.center) } else if tasks.code == nil { ProgressView() }
            if tasks.code != nil && tasks.message == nil { Button("O código é igual") { tasks.confirm(true) }.buttonStyle(.borderedProminent).controlSize(.large) }
            Button("Fechar") { tasks.close() }
        }.padding(24).preferredColorScheme(.dark)
    }

    static func time(_ s: Double) -> String { let n = Int(s); return n < 60 ? "\(n) s" : n < 3600 ? "\(n / 60) min" : "\(n / 3600) h \(n % 3600 / 60) min" }
}
