import SwiftUI
#if os(macOS)
import Carbon.HIToolbox
#endif

extension VoiceChat.Stage {
    var title: String { switch self { case .off: ""; case .opening: "Abrindo o microfone"; case .listening: "Pode falar"; case .thinking: "Pensando"; case .speaking: "Falando"; case .paused: "Em pausa" } }
    var hint: String { switch self { case .listening: "Toque para pausar ou enviar já"; case .thinking, .speaking: "Toque para interromper"; case .paused: "Toque para voltar a falar"; default: "" } }
    var colors: [Color] {
        switch self {
        case .listening: [AppTheme.cpuPerf, AppTheme.gpuRenderer]; case .thinking, .opening: [AppTheme.gpuTiler, AppTheme.cpuPerf]
        case .speaking: [AppTheme.gpuDevice, AppTheme.netTeal]; case .off, .paused: [AppTheme.textMuted, AppTheme.memoryFree]
        }
    }
}

/// O círculo vivo: cresce com a voz de quem fala e ondula enquanto ele responde.
struct VoiceOrb: View {
    let stage: VoiceChat.Stage
    @ObservedObject var meter: VoiceMeter
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still
    private var idle: Bool { stage == .paused || stage == .off }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || idle)) { t in
            let s = t.date.timeIntervalSinceReferenceDate, push = stage == .listening ? meter.value : stage == .speaking && !still ? 0.35 + 0.3 * abs(sin(s * 4.1)) * abs(sin(s * 1.7)) : 0.12
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Blob(phase: s * (0.9 + Double(i) * 0.35) * (i == 1 ? -1 : 1), wave: idle ? 0 : 0.03 + push * 0.09)
                        .fill(LinearGradient(colors: stage.colors, startPoint: .topLeading, endPoint: .bottomTrailing)).opacity(i == 2 ? 0.95 : 0.25)
                        .scaleEffect(i == 2 ? 0.62 + push * 0.12 : 0.76 + Double(1 - i) * 0.08 + push * 0.16)
                }
                Image(systemName: stage == .off ? "mic.slash.fill" : stage == .paused ? "play.fill" : stage == .listening ? "mic.fill" : stage == .speaking ? "waveform" : "ellipsis").font(.system(size: size * 0.17, weight: .semibold)).foregroundStyle(.white).contentTransition(.symbolEffect(.replace))
            }.animation(.easeOut(duration: 0.12), value: meter.value)
        }.frame(width: size, height: size).animation(.easeInOut(duration: 0.35), value: stage).contentShape(Circle())
    }
    private struct Blob: Shape {
        var phase, wave: Double
        func path(in r: CGRect) -> Path {
            var p = Path(); let n = 72, c = CGPoint(x: r.midX, y: r.midY), base = min(r.width, r.height) / 2
            for i in 0...n { let a = Double(i) / Double(n) * 2 * .pi, d = base * (1 + wave * (sin(a * 3 + phase) + 0.6 * sin(a * 2 - phase * 1.4)) - wave); let q = CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d); i == 0 ? p.move(to: q) : p.addLine(to: q) }
            p.closeSubpath(); return p
        }
    }
}

/// Voz, velocidade e quanto ele espera antes de responder.
struct VoiceOptions: View {
    @ObservedObject var voice: VoiceChat
    var body: some View {
        Picker("Voz", selection: $voice.voice) { Text("Automática: \(voice.voices.first?.name ?? "a do sistema")").tag(""); ForEach(voice.voices) { v in Text(v.name + (v.quality > 1 ? " (melhor qualidade)" : "")).tag(v.id) } }
        Picker("Velocidade", selection: $voice.speed) { ForEach(VoiceChat.speeds, id: \.0) { Text($0.1).tag($0.0) } }
        Picker("Quando eu parar de falar", selection: $voice.patience) { ForEach(VoiceChat.Patience.allCases) { Text($0.name).tag($0) } }
    }
}

#if os(macOS)
/// No lugar da caixa de escrever, durante a conversa por voz.
struct VoiceBar: View {
    @ObservedObject var voice: VoiceChat
    var small = false
    private var line: String { if let p = voice.problem { return p }; switch voice.stage { case .listening: return voice.said; case .speaking: return voice.caption; case .thinking: return voice.said; default: return "" } }
    var body: some View {
        HStack(spacing: small ? 10 : 16) {
            Button { voice.tap() } label: { VoiceOrb(stage: voice.stage, meter: voice.meter, size: small ? 64 : 84) }.buttonStyle(.plain).help(voice.stage.hint).accessibilityLabel("\(voice.stage.title). \(voice.stage.hint)")
            VStack(alignment: .leading, spacing: 4) {
                Text(voice.doing ?? voice.stage.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(voice.stage.colors[0])
                Text(line.isEmpty ? voice.stage.hint : line).font(.system(size: small ? 13 : 14.5)).foregroundStyle(voice.problem != nil ? AppTheme.thermalOrange : line.isEmpty ? AppTheme.textMuted : AppTheme.textPrimary).lineLimit(3).truncationMode(.head).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Menu { VoiceOptions(voice: voice); Divider(); Button("Baixar vozes melhores") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent")!) } } label: { Image(systemName: "slider.horizontal.3").frame(width: 30, height: 30) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(AppTheme.textSecondary).help("Voz e velocidade").accessibilityLabel("Voz e velocidade")
            Button { voice.close() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).frame(width: 30, height: 30).background(AppTheme.thermalHot).clipShape(Circle()) }.buttonStyle(.plain).help("Encerrar a conversa por voz").accessibilityLabel("Encerrar a conversa por voz")
        }
        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: small ? 84 : 100).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(voice.stage.colors[0].opacity(0.5), lineWidth: 1))
        .padding(.horizontal, small ? 10 : 24).padding(.bottom, small ? 10 : 18).padding(.top, 6).frame(maxWidth: 848)
    }
}

/// Control + Option + V, em qualquer programa. Não precisa de permissão especial.
@MainActor
enum VoiceKey {
    private static var ref: EventHotKeyRef?
    static let name = "⌃⌥V"
    static func register() {
        guard ref == nil, VoiceChat.supported else { return }; var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, _, _ in Task { @MainActor in VoiceKey.press() }; return noErr }, 1, &kind, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4D4D_564F, id: 1), GetEventDispatcherTarget(), 0, &ref)
    }
    private static func press() { if VoiceChat.shared.on { VoiceChat.shared.tap() } else { ChatPanel.shared.show(); VoiceChat.shared.start() } }
}
#endif
