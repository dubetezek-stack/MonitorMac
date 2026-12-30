import SwiftUI

struct FanControlCardView: View {
    @ObservedObject var fanControl = FanControlManager.shared
    let fans: [FanMetric]
    let isRemote: Bool
    let remoteModeLabel: String?
    let remoteTargetRPM: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header + master opt-in toggle
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(fanControl.isEnabled ? AppTheme.gpuRenderer : AppTheme.textSecondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Controle Inteligente de Ventoinhas")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(isRemote
                         ? (remoteModeLabel.map { "Remoto: \($0)" + (remoteTargetRPM.map { " · Alvo \(Formatters.formatRPM($0))" } ?? "") } ?? "Gerenciado pelo macOS remoto")
                         : fanControl.activeReason)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(fanControl.safetyOverrideActive ? AppTheme.thermalHot : AppTheme.textMuted)
                }

                Spacer()

                if !isRemote {
                    Toggle(isOn: $fanControl.isEnabled) {
                        Text(fanControl.isEnabled ? "Ativado" : "Desativado")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(fanControl.isEnabled ? AppTheme.gpuDevice : AppTheme.textSecondary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .hoverHelp(
                        id: "fanctrl-master-toggle",
                        title: "Controle Inteligente de Ventoinhas",
                        detail: "Opcional (desativado por padrão). Quando ativado e autorizado, controla as ventoinhas por Temperatura, Potência (W), Híbrido ou Manual — com proteção térmica automática.",
                        accent: AppTheme.gpuRenderer
                    )
                }
            }

            if isRemote {
                Text("O controle de ventoinhas só pode ser alterado diretamente no Mac local por segurança.")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textMuted)
            } else if fanControl.isEnabled {
                if fanControl.macsFanControlConflict {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppTheme.cpuSuper)
                        Text("O app **Macs Fan Control** está aberto em segundo plano. Feche-o para evitar conflito ao gravar no SMC.")
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                    }
                    .padding(9)
                    .background(AppTheme.cpuSuper.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(AppTheme.cpuSuper.opacity(0.35), lineWidth: 0.8)
                    )
                }

                if !fanControl.helperConnected {
                    helperAuthBanner
                } else {
                    controlsBody
                }

                if let err = fanControl.lastError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.thermalHot)
                }
            }
        }
        .padding(13)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(fanControl.isEnabled ? AppTheme.gpuRenderer.opacity(0.32) : AppTheme.borderHairline, lineWidth: 1)
        )
    }

    private var helperAuthBanner: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Para alterar a velocidade das ventoinhas no AppleSMC, o macOS exige um pequeno helper privilegiado (`MonitorMacFanHelper`).")
                .font(.system(size: 11.5))
                .foregroundStyle(AppTheme.textSecondary)

            HStack(spacing: 12) {
                Label("Watchdog 15s (volta para Automático se o app fechar)", systemImage: "shield.checkmark")
                Label("Proteção térmica a \(Int(fanControl.safetyOverrideTempC))°C (força 100%)", systemImage: "flame")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(AppTheme.textMuted)

            HStack(spacing: 8) {
                Button {
                    fanControl.installHelper()
                } label: {
                    HStack(spacing: 6) {
                        if fanControl.isInstalling {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "lock.open")
                        }
                        Text(fanControl.isInstalling ? "Autorizando..." : "Autorizar Controle (Senha do macOS)")
                    }
                    .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(fanControl.isInstalling)

                Button("Verificar") {
                    fanControl.refreshHelperStatus()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(11)
        .background(AppTheme.bgChart)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var controlsBody: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Presets row
            HStack(spacing: 6) {
                Text("Perfil:")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                ForEach(FanPreset.allCases) { preset in
                    Button {
                        fanControl.applyPreset(preset)
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color(hex: 0x252A34))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(AppTheme.borderHairline, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            // Mode segmented bar
            HStack(spacing: 3) {
                ForEach(FanControlMode.allCases) { m in
                    Button {
                        fanControl.mode = m
                    } label: {
                        Text(m.title)
                            .font(.system(size: 11.5, weight: fanControl.mode == m ? .semibold : .medium))
                            .foregroundStyle(fanControl.mode == m ? AppTheme.textPrimary : AppTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(fanControl.mode == m ? Color(hex: 0x2E3442) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(AppTheme.bgChart)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppTheme.borderHairline, lineWidth: 0.8)
            )

            // Mode-specific controls
            switch fanControl.mode {
            case .auto:
                Text("As ventoinhas estão sob controle automático nativo do macOS.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.vertical, 4)

            case .tempTarget:
                tempControls

            case .powerTarget:
                powerControls

            case .smartHybrid:
                HStack(alignment: .top, spacing: 14) {
                    tempControls
                    Rectangle().fill(AppTheme.borderHairline).frame(width: 1)
                    powerControls
                }

            case .manual:
                manualControls
            }

            // Safety footer row
            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Image(systemName: "shield.checkmark.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.gpuDevice)
                    Text("Watchdog 15s ativo · Segurança térmica: ≥ \(Int(fanControl.safetyOverrideTempC))°C força 100%")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
                Spacer()
                Button("Restaurar Automático") {
                    fanControl.restoreAutoNow()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button("Remover Helper") {
                    fanControl.uninstallHelper()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(AppTheme.textMuted)
            }
            .padding(.top, 2)
        }
    }

    private var tempControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Alvo de Temperatura")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppTheme.thermalOrange)
                Spacer()
                Picker("", selection: $fanControl.tempSensor) {
                    ForEach(TempSensorSource.allCases) { s in
                        Text(s.title).tag(s)
                    }
                }
                .labelsHidden()
                .frame(width: 138)
            }

            sliderRow(
                label: "Início da rampa",
                valueText: "\(Int(fanControl.tempStartC.rounded())) °C",
                value: $fanControl.tempStartC,
                range: 35...80,
                step: 1,
                accent: AppTheme.cpuSuper
            )
            sliderRow(
                label: "Máximo (100% RPM)",
                valueText: "\(Int(fanControl.tempMaxC.rounded())) °C",
                value: $fanControl.tempMaxC,
                range: 55...95,
                step: 1,
                accent: AppTheme.thermalOrange
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var powerControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Alvo de Potência (W)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppTheme.powerGold)
                Spacer()
                Picker("", selection: $fanControl.powerSensor) {
                    ForEach(PowerSensorSource.allCases) { s in
                        Text(s.title).tag(s)
                    }
                }
                .labelsHidden()
                .frame(width: 148)
            }

            sliderRow(
                label: "Início da rampa",
                valueText: "\(Int(fanControl.powerStartW.rounded())) W",
                value: $fanControl.powerStartW,
                range: 5...60,
                step: 1,
                accent: AppTheme.powerGold
            )
            sliderRow(
                label: "Máximo (100% RPM)",
                valueText: "\(Int(fanControl.powerMaxW.rounded())) W",
                value: $fanControl.powerMaxW,
                range: 20...120,
                step: 1,
                accent: AppTheme.thermalOrange
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var manualControls: some View {
        let previewRPM: String = {
            guard let f = fans.first else { return "\(Int(fanControl.manualPercent.rounded()))%" }
            let rpm = f.minRPM + (fanControl.manualPercent / 100.0) * (f.maxRPM - f.minRPM)
            return "\(Int(fanControl.manualPercent.rounded()))% (~\(Formatters.formatRPM(rpm)))"
        }()
        return VStack(alignment: .leading, spacing: 6) {
            sliderRow(
                label: "Velocidade fixa das ventoinhas",
                valueText: previewRPM,
                value: $fanControl.manualPercent,
                range: 0...100,
                step: 1,
                accent: AppTheme.gpuRenderer
            )
        }
    }

    private func sliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
            }
            Slider(value: value, in: range, step: step)
                .tint(accent)
                .controlSize(.small)
        }
    }
}
