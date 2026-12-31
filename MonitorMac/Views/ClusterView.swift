import SwiftUI

/// Os Macs do cluster, com botão em cada um e o passo a passo. Usado em Tarefas e em IA.
struct ClusterCard: View {
    @Binding var chosen: Set<String>
    var forAI = false
    @ObservedObject private var peers = TaskPeers.shared
    @ObservedObject private var browser = TaskBrowser.shared
    @ObservedObject private var worker = TaskWorker.shared
    @ObservedObject private var asker = PairAsker.shared
    @ObservedObject private var ai = AICluster.shared
    @State private var speeds: [String: String] = [:]
    @State private var tick = 0

    private var members: [TaskPeer] { peers.list.filter { $0.outboundSecret != nil && !$0.isPhone } }
    private var others: [FoundMac] { browser.macs.filter { m in m.joins && m.pairEndpoint != nil && !members.contains { $0.id == m.id } } }
    private func online(_ id: String) -> Bool { browser.macs.contains { $0.id == id && $0.taskEndpoint != nil && $0.helps } }

    var body: some View {
        TaskCard(members.isEmpty ? "Meu cluster" : "Meu cluster: \(members.count + 1) Macs") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 215), spacing: 10)], spacing: 10) {
                tile(name: peers.myName, detail: "Este Mac" + (forAI ? ", até \(Formatters.gb(ai.most(TaskQueue.localID) ?? 0)) para IA" : ""), on: forAI || chosen.contains(TaskQueue.localID), locked: forAI) { toggle(TaskQueue.localID) }
                ForEach(members) { p in
                    let up = online(p.id)
                    tile(name: p.name, detail: detail(p, up), route: up ? browser.best(p.id) : nil, on: chosen.contains(p.id)) { toggle(p.id) }
                        .contextMenu { if up { Button("Testar rede") { test(p.id) } }; Button("Tirar do cluster", role: .destructive) { worker.revoke(p.id) } }
                }
                ForEach(others) { m in
                    Button { asker.ask(m) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack { Image(systemName: "desktopcomputer"); Text(m.name).fontWeight(.semibold).lineLimit(1) }
                            if let v = via(m.id) { Text("Já está no cluster de \(v)").font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary).lineLimit(2) }
                            Label(via(m.id) == nil ? "Adicionar ao cluster" : "Adicionar aqui também", systemImage: "plus.circle.fill").foregroundStyle(AppTheme.cpuPerf).fontWeight(.medium)
                        }.frame(maxWidth: .infinity, minHeight: 62, alignment: .leading).padding(11).background(AppTheme.cpuPerf.opacity(0.08))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(AppTheme.cpuPerf.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if members.isEmpty || !others.isEmpty { steps }
            else { TaskNote("Clique em um Mac para usar ou não usar. Clique com o botão direito para testar a rede ou tirar do cluster. O app escolhe sozinho o caminho mais rápido: Thunderbolt, cabo ou Wi-Fi.", AppTheme.textSecondary) }
            if let e = worker.lastError { TaskNote(e, AppTheme.thermalHot) }
        }
        .onAppear { browser.start(); ai.refresh() }
        .onChange(of: browser.macs) { ai.refresh() }
        .task(id: members.map(\.id)) { try? await Task.sleep(for: .seconds(31)); tick += 1 } // tira o "Conectando" de quem não respondeu
        .sheet(isPresented: Binding(get: { asker.name != nil }, set: { if !$0 { asker.close() } })) { AskSheet() }
    }

    /// O Mac deste cluster que já tem o outro no dele.
    private func via(_ id: String) -> String? { members.first { ai.rosters[$0.id]?[id] != nil }?.name }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Como conectar outro Mac").fontWeight(.semibold)
            step(1, "Abra o MonitorMac no outro Mac, na mesma rede ou ligado por cabo Thunderbolt.")
            step(2, others.isEmpty ? "Ele aparece aqui sozinho em alguns segundos." : "Clique nele aqui em cima, em \"Adicionar ao cluster\".")
            step(3, "Confira se o código de 6 números é igual nas duas telas e confirme nas duas. É uma vez só.")
            if others.isEmpty { TaskNote("Não apareceu? Veja se a versão do MonitorMac é a mesma nos dois e se Rede Local está permitida em Ajustes do Sistema → Privacidade e Segurança.", AppTheme.textSecondary) }
        }.padding(.top, 2)
    }
    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 8) { Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(AppTheme.cpuPerf).frame(width: 18, height: 18).background(AppTheme.cpuPerf.opacity(0.15)).clipShape(Circle()); Text(t).fixedSize(horizontal: false, vertical: true) }
    }

    private func detail(_ p: TaskPeer, _ up: Bool) -> String {
        if let s = speeds[p.id] { return s }
        if !up, let j = peers.joined[p.id], Date().timeIntervalSince(j) < 30 { return "Conectando" }
        if !up { return p.macs != nil ? "Fora do ar, tento acordar" : "Fora do ar" }
        if forAI { return ai.problems[p.id] ?? ai.most(p.id).map { "Até \(Formatters.gb($0)) para IA" } ?? "Conferindo" }
        return "Pronto"
    }
    private func toggle(_ id: String) { if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) } }
    private func test(_ id: String) {
        speeds[id] = "Medindo a rede"
        Task { do { speeds[id] = String(format: "%.1f Gb/s", locale: Locale(identifier: "pt_BR"), try await TaskCenter.shared.measure(id).0 / 1e9) } catch { speeds[id] = error.localizedDescription }; try? await Task.sleep(for: .seconds(12)); speeds[id] = nil }
    }

    private func tile(name: String, detail: String, route: TaskRoute.Kind? = nil, on: Bool, locked: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 7) {
                HStack { Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? AppTheme.gpuDevice : AppTheme.textMuted); Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle) }
                HStack(spacing: 6) { if let route { RouteTag(kind: route) }; Text(detail).font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary).lineLimit(2) }
            }.frame(maxWidth: .infinity, minHeight: 62, alignment: .leading).padding(11).background(on ? AppTheme.gpuDevice.opacity(0.08) : AppTheme.bgChart)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? AppTheme.gpuDevice.opacity(0.5) : AppTheme.borderHairline, lineWidth: 1)).clipShape(RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(locked).accessibilityLabel("\(name), \(detail)").accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AskSheet: View {
    @ObservedObject private var asker = PairAsker.shared
    @ObservedObject private var peers = TaskPeers.shared
    @ObservedObject private var browser = TaskBrowser.shared
    private var members: [TaskPeer] { peers.list.filter { $0.outboundSecret != nil && !$0.isPhone } }
    private var others: [FoundMac] { browser.macs.filter { m in m.joins && m.pairEndpoint != nil && !members.contains { $0.id == m.id } } }

    var body: some View { if let a = asker.added { done(a) } else { asking } }

    /// Depois de adicionar: quem está no cluster agora e quem ainda pode entrar.
    private func done(_ new: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("\(members.first { $0.id == new }?.name ?? "O Mac") entrou no cluster", systemImage: "checkmark.circle.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(AppTheme.gpuDevice).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 0) {
                Text("No cluster agora: \(members.count + 1) Macs").font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.textSecondary).padding(.bottom, 6)
                row(peers.myName) { Text("Este Mac").foregroundStyle(AppTheme.textSecondary) }
                ForEach(members) { p in
                    row(p.name) { if browser.macs.contains(where: { $0.id == p.id && $0.taskEndpoint != nil }) { if let k = browser.best(p.id) { RouteTag(kind: k) }; Text("Pronto").foregroundStyle(AppTheme.gpuDevice) } else { Text(p.id == new ? "Conectando" : "Fora do ar").foregroundStyle(AppTheme.textSecondary) } }
                }
            }
            if !others.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Também estão na rede").font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.textSecondary).padding(.bottom, 6)
                    ForEach(others) { m in row(m.name) { Button("Adicionar") { asker.close(); asker.ask(m) } } }
                }
            }
            HStack { Spacer(); Button("Pronto") { asker.close() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }.font(.system(size: 12.5)).padding(24).frame(width: 420).preferredColorScheme(.dark)
    }
    private func row<V: View>(_ name: String, @ViewBuilder _ end: () -> V) -> some View {
        HStack(spacing: 8) { Image(systemName: "desktopcomputer").foregroundStyle(AppTheme.cpuPerf); Text(name).lineLimit(1).truncationMode(.middle); Spacer(); end() }.frame(minHeight: 32)
    }

    private var asking: some View {
        VStack(spacing: 14) {
            Text("Adicionar \(asker.name ?? "")").font(.system(size: 17, weight: .bold))
            if let c = asker.code {
                Text(TasksView.spaced(c)).font(.system(size: 38, weight: .bold).monospacedDigit()).foregroundStyle(AppTheme.cpuSuper)
                Text("Olhe a tela do outro Mac. Se o código for o mesmo, confirme aqui e lá.").multilineTextAlignment(.center)
            }
            if let m = asker.message { Text(m).foregroundStyle(AppTheme.textSecondary).multilineTextAlignment(.center) } else if asker.code == nil { ProgressView() }
            HStack { Button("Fechar") { asker.close() }; if asker.code != nil && asker.message == nil { Button("O código é igual") { asker.confirm(true) }.buttonStyle(.borderedProminent) } }
        }.padding(26).frame(width: 380).preferredColorScheme(.dark)
    }
}

struct PromptCard: View {
    let p: PairPrompt
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(p.phone ? "\(p.name) quer acompanhar e controlar as tarefas deste Mac." : "\(p.name) quer formar um cluster com este Mac.").fontWeight(.semibold)
            Text(TasksView.spaced(p.code)).font(.system(size: 30, weight: .bold).monospacedDigit()).foregroundStyle(AppTheme.cpuSuper)
            Text("Só aceite se este código for igual ao que aparece \(p.phone ? "no iPhone" : "no outro Mac")." + (p.phone ? "" : " Os dois poderão mandar trabalhos um para o outro.")).foregroundStyle(AppTheme.textSecondary)
            HStack { Button("O código é igual, aceitar") { TaskWorker.shared.answer(true) }.buttonStyle(.borderedProminent); Button("Recusar") { TaskWorker.shared.answer(false) } }
        }.font(.system(size: 12.5)).foregroundStyle(AppTheme.textPrimary).frame(maxWidth: .infinity, alignment: .leading).padding(16).background(AppTheme.cpuSuper.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
