import SwiftUI

/// Tudo o que se mexe de vez em quando: compartilhar este iPhone, conversas, versão.
struct SettingsView: View {
    @ObservedObject private var server = IOSRemoteServer.shared
    @ObservedObject private var updates = IOSUpdateManager.shared
    @ObservedObject private var chat = ChatStore.shared
    @ObservedObject private var peers = TaskPeers.shared
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        NavigationStack {
            Form {
                Section { Toggle(isOn: $chat.useWeb) { mark("Buscar na internet", "globe", AppTheme.cpuPerf) }; Toggle(isOn: $chat.useMac) { mark("Ver o estado dos Macs", "memorychip", AppTheme.memoryPurple) } } header: { Text("Conversas") } footer: { Text("O modelo roda nos seus Macs. Com a internet ligada, só o que ele procurar sai da sua rede.") }
                Section {
                    Toggle(isOn: $server.isEnabled.animation()) { mark("Mostrar este iPhone no Mac", "antenna.radiowaves.left.and.right", AppTheme.netTeal) }
                    if server.isEnabled {
                        Toggle("Exigir PIN", isOn: $server.requirePIN.animation())
                        if server.requirePIN { HStack { Text("PIN"); Spacer(); Text(server.pinCode).font(.system(.body, design: .monospaced)).foregroundStyle(AppTheme.textSecondary).textSelection(.enabled); Button { server.regeneratePIN() } label: { Image(systemName: "arrow.triangle.2.circlepath") }.buttonStyle(.borderless).accessibilityLabel("Gerar outro PIN") } }
                        LabeledContent("Endereço", value: "\(server.localIPAddress):\(String(server.port))")
                    }
                    if let e = server.lastError { Text(e).foregroundStyle(AppTheme.thermalHot) }
                } header: { Text("Compartilhar") } footer: { if server.isEnabled { Text("Funciona com o app aberto. Enquanto estiver ligado, a tela não apaga sozinha.") } }
                Section { LabeledContent("Macs autorizados", value: "\(peers.list.filter { $0.outboundSecret != nil }.count)"); LabeledContent("Conversas guardadas", value: "\(chat.all.count)") }
                Section { LabeledContent { Text(version) } label: { mark("Versão", "info.circle", AppTheme.textMuted) }; update } footer: { Text("O iOS não deixa o app se instalar sozinho: a versão nova é instalada pelo Mac.") }
            }.scrollContentBackground(.hidden).background(AppTheme.bgCanvas).navigationTitle("Ajustes")
        }.onAppear { server.refreshIP() }
    }
    private func mark(_ t: String, _ icon: String, _ c: Color) -> some View { Label { Text(t) } icon: { Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 29, height: 29).background(c).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous)) } }
    @ViewBuilder private var update: some View {
        switch updates.status {
        case .idle: Button("Procurar atualização") { updates.checkForUpdates(silent: false) }
        case .checking: HStack { Text("Procurando"); Spacer(); ProgressView() }
        case .upToDate: HStack { Text("Em dia"); Spacer(); Image(systemName: "checkmark").foregroundStyle(AppTheme.gpuDevice) }
        case .available(let r): VStack(alignment: .leading, spacing: 10) { Text("Saiu a versão \(r.version)").fontWeight(.semibold); HStack(spacing: 14) { Button("Baixar") { updates.downloadIPA(r) }.buttonStyle(.borderedProminent); Link("Ver o que mudou", destination: r.htmlURL) } }.padding(.vertical, 4)
        case .downloading(let p): ProgressView(value: p) { Text("Baixando") }
        case .readyToShare(_, let f): ShareLink(item: f) { Label("Compartilhar o arquivo", systemImage: "square.and.arrow.up") }
        case .error(let e): VStack(alignment: .leading, spacing: 8) { Text(e).foregroundStyle(AppTheme.thermalOrange); Button("Tentar de novo") { updates.checkForUpdates(silent: false) } }
        }
    }
}
