import SwiftUI

struct MacListView: View {
    @ObservedObject private var browser = IOSMacBrowser.shared
    @ObservedObject private var localPhone = LocaliPhoneStore.shared
    @State private var showAddSheet = false
    @State private var selectedTarget: IOSMacTarget?
    @State private var pinPromptTarget: IOSMacTarget?
    @State private var pinInput = ""

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.0"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header card
                HStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(AppTheme.cpuPerf)
                        .frame(width: 40, height: 40)
                        .background(AppTheme.cpuPerf.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("MonitorMac")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("v\(appVersion)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.cpuPerf)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.cpuPerf.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        Text("Monitoramento ao vivo pela rede local")
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                }
                .padding(.top, 4)

                // Live discovery indicator
                HStack(spacing: 9) {
                    if browser.isBrowsing {
                        ProgressView()
                            .controlSize(.small)
                            .tint(AppTheme.netTeal)
                    } else {
                        Circle()
                            .fill(AppTheme.textMuted)
                            .frame(width: 8, height: 8)
                    }
                    Text(browser.isBrowsing
                         ? "Procurando Macs na rede Wi-Fi…"
                         : "Busca na rede pausada")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Button {
                        browser.restart()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppTheme.netTeal)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(AppTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )

                // Local iPhone monitoring section
                VStack(alignment: .leading, spacing: 10) {
                    Text("ESTE IPHONE")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted)
                        .tracking(0.8)

                    NavigationLink {
                        LocaliPhoneDashboardView()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(AppTheme.cpuPerf.opacity(0.14))
                                    .frame(width: 44, height: 44)
                                Image(systemName: "iphone")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(AppTheme.cpuPerf)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Circle().fill(AppTheme.gpuDevice).frame(width: 7, height: 7)
                                    Text(localPhone.snapshot?.deviceName ?? UIDevice.current.name)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                }
                                if let s = localPhone.snapshot {
                                    Text("CPU \(Int(s.cpuTotalPercent.rounded()))% · RAM \(Int(s.memoryUsedPercent.rounded()))% · \(s.batteryPercent.map { "\(Int($0.rounded()))%" } ?? "—") · \(s.thermalStateLabel)")
                                        .font(.system(size: 11.5).monospacedDigit())
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                } else {
                                    Text("Lendo sensores locais do iPhone…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.textMuted)
                        }
                        .padding(13)
                        .background(AppTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(AppTheme.cpuPerf.opacity(0.32), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                // Discovered Macs on LAN
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("MACS NA REDE LOCAL")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted)
                            .tracking(0.8)
                        Spacer()
                        Text("\(browser.discoveredMacs.count)")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.netTeal)
                    }

                    if browser.discoveredMacs.isEmpty {
                        emptyStateCard
                    } else {
                        ForEach(browser.discoveredMacs) { mac in
                            macRowCard(mac, isSaved: false)
                        }
                    }
                }

                // Saved / manual Macs
                if !browser.savedMacs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("MACS SALVOS")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted)
                            .tracking(0.8)

                        ForEach(browser.savedMacs) { mac in
                            macRowCard(mac, isSaved: true)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(AppTheme.bgCanvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(AppTheme.cpuPerf)
                }
            }
        }
        .onAppear {
            localPhone.start()
        }
        .refreshable {
            browser.restart()
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        .navigationDestination(item: $selectedTarget) { target in
            MacDashboardView(target: target)
        }
        .sheet(isPresented: $showAddSheet) {
            AddMacSheet { newTarget in
                browser.addOrUpdateSaved(newTarget)
                selectedTarget = newTarget
            }
        }
        .sheet(item: $pinPromptTarget) { mac in
            PINPromptSheet(mac: mac, pinInput: $pinInput) { entered in
                var updated = mac
                updated.pin = entered
                browser.savePIN(entered, forHostKey: mac.hostPortKey)
                pinPromptTarget = nil
                pinInput = ""
                selectedTarget = updated
            }
        }
    }

    private func macRowCard(_ mac: IOSMacTarget, isSaved: Bool) -> some View {
        Button {
            if mac.pinRequired && (mac.pin == nil || mac.pin?.isEmpty == true) && browser.savedPIN(forHostKey: mac.hostPortKey) == nil {
                pinInput = ""
                pinPromptTarget = mac
            } else {
                var target = mac
                if target.pin == nil {
                    target.pin = browser.savedPIN(forHostKey: mac.hostPortKey)
                }
                selectedTarget = target
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(AppTheme.netTeal.opacity(0.14))
                        .frame(width: 44, height: 44)
                    Image(systemName: mac.displayName.lowercased().contains("mini") ? "macmini.fill" : "laptopcomputer")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(AppTheme.netTeal)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(isSaved ? AppTheme.cpuPerf : AppTheme.gpuDevice)
                            .frame(width: 7, height: 7)
                        Text(mac.displayName)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        if mac.pinRequired {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(AppTheme.cpuSuper)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(mac.chipName)
                            .lineLimit(1)
                        Text("·")
                        Text("\(mac.host):\(String(mac.port))")
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 4) {
                    if let ver = mac.appVersion, !ver.isEmpty {
                        Text("v\(ver)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.netTeal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppTheme.netTeal.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted)
                }
            }
            .padding(13)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(AppTheme.borderHairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if isSaved {
                Button(role: .destructive) {
                    browser.removeSaved(id: mac.id)
                } label: {
                    Label("Remover", systemImage: "trash")
                }
            } else {
                Button {
                    browser.addOrUpdateSaved(mac)
                } label: {
                    Label("Salvar em Favoritos", systemImage: "star")
                }
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "desktopcomputer.and.arrow.down")
                .font(.system(size: 32))
                .foregroundStyle(AppTheme.textMuted)
            Text("Nenhum Mac encontrado ainda")
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("Abra o MonitorMac no seu Mac, ative **Remoto** no rodapé da barra lateral e mantenha o iPhone na mesma rede Wi-Fi.")
                .font(.system(size: 12.5))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                showAddSheet = true
            } label: {
                Label("Adicionar por IP", systemImage: "plus")
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 18)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }
}

private struct AddMacSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var portText = "48721"
    @State private var pin = ""
    @State private var isTesting = false
    @State private var errorMsg: String?

    let onConnected: (IOSMacTarget) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Endereço do Mac") {
                    TextField("IP (ex.: 192.168.2.158)", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Porta", text: $portText)
                        .keyboardType(.numberPad)
                }

                Section("Segurança (opcional)") {
                    TextField("PIN de 6 dígitos (se ativado no Mac)", text: $pin)
                        .keyboardType(.numberPad)
                }

                if let errorMsg {
                    Section {
                        Text(errorMsg)
                            .font(.system(size: 13))
                            .foregroundStyle(AppTheme.thermalHot)
                    }
                }

                Section {
                    Button {
                        testAndAdd()
                    } label: {
                        HStack {
                            Spacer()
                            if isTesting {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Text(isTesting ? "Testando conexão…" : "Conectar e Salvar")
                                .font(.system(size: 15, weight: .semibold))
                            Spacer()
                        }
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || isTesting)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.bgCanvas)
            .navigationTitle("Adicionar Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func testAndAdd() {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(portText) ?? IOSMacBrowser.defaultPort
        let cleanPIN = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        isTesting = true
        errorMsg = nil

        Task {
            let res = await IOSMacBrowser.testConnection(
                host: cleanHost,
                port: port,
                pin: cleanPIN.isEmpty ? nil : cleanPIN
            )
            isTesting = false
            switch res {
            case .success(let info):
                let target = IOSMacTarget(
                    id: "\(cleanHost):\(port)",
                    displayName: info.hostName,
                    host: cleanHost,
                    port: port,
                    chipName: info.chipName,
                    pinRequired: info.pinRequired,
                    pin: cleanPIN.isEmpty ? nil : cleanPIN,
                    appVersion: info.appVersion,
                    isManual: true
                )
                dismiss()
                onConnected(target)
            case .failure(let err):
                errorMsg = err.localizedDescription
            }
        }
    }
}

private struct PINPromptSheet: View {
    let mac: IOSMacTarget
    @Binding var pinInput: String
    let onSubmit: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(AppTheme.cpuSuper)
                Text("PIN necessário para \(mac.displayName)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .multilineTextAlignment(.center)
                TextField("PIN de 6 dígitos", text: $pinInput)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 24, weight: .bold).monospacedDigit())
                    .padding(12)
                    .background(AppTheme.bgChart)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 36)
                Button("Conectar") {
                    onSubmit(pinInput.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .buttonStyle(.borderedProminent)
                .disabled(pinInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }
            .padding(.top, 36)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.bgCanvas)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium])
    }
}
