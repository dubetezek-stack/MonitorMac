import SwiftUI
import AppKit

struct RemoteSettingsView: View {
    @ObservedObject var server = RemoteTelemetryServer.shared
    @ObservedObject var browser = RemoteMacBrowser.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    @State private var manualHost = ""
    @State private var manualPort = "48721"
    @State private var manualPIN = ""
    @State private var manualError: String?
    @State private var isTesting = false
    @State private var copiedEndpoint = false
    @State private var copiedPIN = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AppTheme.netTeal)
                    Text("Acesso Remoto & Rede Local")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .buttonStyle(.plain)
            }

            // Host Server Section (Mac A)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Compartilhar este Mac na rede local")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("Permite que outro Mac ou o app de iPhone veja todas as métricas ao vivo.")
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: $server.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                if server.isEnabled {
                    Divider().background(AppTheme.borderHairline)

                    HStack(spacing: 10) {
                        Circle()
                            .fill(server.isRunning ? AppTheme.gpuDevice : AppTheme.thermalOrange)
                            .frame(width: 8, height: 8)
                        Text(server.isRunning ? "Ativo via Bonjour (_monitormac._tcp)" : (server.lastError ?? "Iniciando servidor..."))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        if server.recentClientsCount > 0 {
                            Text("\(server.recentClientsCount) cliente\(server.recentClientsCount == 1 ? "" : "s")")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(AppTheme.gpuDevice)
                        }
                    }

                    let endpoint = "http://\(server.localIPAddress):\(String(server.port))/api/v1/telemetry"
                    HStack(spacing: 8) {
                        Text(endpoint)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AppTheme.netTeal)
                            .lineLimit(1)
                            .textSelection(.enabled)
                        Spacer()
                        Button(copiedEndpoint ? "Copiado!" : "Copiar") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(endpoint, forType: .string)
                            copiedEndpoint = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedEndpoint = false }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(8)
                    .background(AppTheme.bgChart)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                    HStack(spacing: 12) {
                        Toggle("Exigir PIN de 6 dígitos", isOn: $server.requirePIN)
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.textSecondary)

                        Spacer()

                        if server.requirePIN {
                            HStack(spacing: 6) {
                                Text(server.pinCode)
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(AppTheme.cpuSuper)
                                Button(copiedPIN ? "✓" : "Copiar") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(server.pinCode, forType: .string)
                                    copiedPIN = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedPIN = false }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Button("Novo") {
                                    server.regeneratePIN()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))

            // Discovered Macs Section (Mac B)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Macs encontrados na rede local")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    if browser.isBrowsing {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("Procurando...")
                                .font(.system(size: 10.5))
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }
                }

                if browser.discoveredMacs.isEmpty {
                    Text("Nenhum outro Mac com acesso remoto ativo encontrado nesta rede ainda.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textMuted)
                        .padding(.vertical, 6)
                } else {
                    ForEach(browser.discoveredMacs) { mac in
                        HStack(spacing: 10) {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 16))
                                .foregroundStyle(AppTheme.cpuPerf)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(mac.displayName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("\(mac.chipName) · \(mac.host):\(String(mac.port))\(mac.pinRequired ? " · PIN" : "")")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            Spacer()
                            Button("Abrir Janela") {
                                openRemote(target: mac)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(9)
                        .background(AppTheme.bgChart)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
            .padding(14)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))

            // Manual IP Connect
            VStack(alignment: .leading, spacing: 8) {
                Text("Conectar manualmente por IP")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)

                HStack(spacing: 8) {
                    TextField("Ex.: 192.168.1.42", text: $manualHost)
                        .textFieldStyle(.roundedBorder)
                    TextField("Porta", text: $manualPort)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                    TextField("PIN (opcional)", text: $manualPIN)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 100)
                    Button(isTesting ? "..." : "Conectar") {
                        connectManually()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(manualHost.trimmingCharacters(in: .whitespaces).isEmpty || isTesting)
                }

                if let err = manualError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.thermalHot)
                }
            }
            .padding(14)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
        }
        .padding(20)
        .frame(width: 520)
        .background(AppTheme.bgCanvas)
        .preferredColorScheme(.dark)
        .onAppear {
            server.refreshIP()
            browser.start()
        }
    }

    private func openRemote(target: RemoteHostTarget) {
        var resolved = target
        if target.pinRequired && (resolved.pin == nil || resolved.pin?.isEmpty == true) {
            manualHost = target.host
            manualPort = "\(target.port)"
            manualError = "Este Mac exige PIN. Digite o PIN abaixo e clique em Conectar."
            return
        }
        openWindow(id: "remote-monitor", value: resolved)
        dismiss()
    }

    private func connectManually() {
        let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(manualPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? Int(RemoteTelemetryServer.defaultPort)
        let pin = manualPIN.trimmingCharacters(in: .whitespacesAndNewlines)

        manualError = nil
        isTesting = true

        Task {
            let result = await RemoteMacBrowser.testConnection(host: host, port: port, pin: pin.isEmpty ? nil : pin)
            await MainActor.run {
                isTesting = false
                switch result {
                case .success(let info):
                    let target = RemoteHostTarget(
                        id: "\(host):\(port)",
                        displayName: info.hostName,
                        host: host,
                        port: port,
                        chipName: info.chipName,
                        pinRequired: info.pinRequired,
                        pin: pin.isEmpty ? nil : pin
                    )
                    openWindow(id: "remote-monitor", value: target)
                    dismiss()
                case .failure(let error):
                    manualError = error.localizedDescription
                }
            }
        }
    }
}
