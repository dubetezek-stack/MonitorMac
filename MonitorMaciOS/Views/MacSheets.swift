import SwiftUI

struct AddMacSheet: View {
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
                    TextField("IP (ex.: 192.168.0.10)", text: $host)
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
                    isManual: true,
                    deviceKind: info.deviceKind,
                    deviceModel: info.deviceModel
                )
                dismiss()
                onConnected(target)
            case .failure(let err):
                errorMsg = err.localizedDescription
            }
        }
    }
}

struct PINPromptSheet: View {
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

/// O código que precisa ser igual nos dois aparelhos.
struct PairSheet: View {
    @ObservedObject private var tasks = PhoneTasks.shared
    var body: some View {
        VStack(spacing: 18) {
            Text("Autorizar \(tasks.asking ?? "")").font(.system(size: 19, weight: .bold))
            if let c = tasks.code { Text("\(c.prefix(3)) \(c.suffix(3))").font(.system(size: 42, weight: .bold).monospacedDigit()).foregroundStyle(AppTheme.cpuSuper); Text("Confira se o mesmo código aparece na tela do Mac.").multilineTextAlignment(.center) }
            if let m = tasks.message { Text(m).foregroundStyle(AppTheme.textSecondary).multilineTextAlignment(.center) } else if tasks.code == nil { ProgressView() }
            if tasks.code != nil && tasks.message == nil { Button("O código é igual") { tasks.confirm(true) }.buttonStyle(.borderedProminent).controlSize(.large) }
            Button("Fechar") { tasks.close() }
        }.padding(24).preferredColorScheme(.dark)
    }
}
