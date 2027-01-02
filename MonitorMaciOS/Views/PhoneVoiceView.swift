import SwiftUI

/// Conversa por voz em tela cheia. O que for dito também fica escrito na conversa.
struct PhoneVoiceView: View {
    @ObservedObject var voice = VoiceChat.shared
    @ObservedObject var chat = ChatStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private var command: ToolStep? { guard let id = chat.asking else { return nil }; return chat.conversation?.messages.last?.steps?.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu { VoiceOptions(voice: voice) } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 18, weight: .medium)).frame(width: 46, height: 46).glass(Circle()) }.accessibilityLabel("Voz e velocidade")
                Spacer()
                Text(chat.conversation?.title ?? "Conversa nova").font(.system(size: 15, weight: .medium)).foregroundStyle(AppTheme.textSecondary).lineLimit(1)
                Spacer()
                Button { leave() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 46, height: 46).glass(Circle()) }.accessibilityLabel("Encerrar a conversa por voz")
            }.foregroundStyle(AppTheme.textPrimary).padding(.horizontal, 16).padding(.top, 8)
            Spacer(minLength: 12)
            Button { voice.tap() } label: { VoiceOrb(stage: voice.stage, meter: voice.meter, size: 250) }.buttonStyle(.plain).disabled(voice.stage == .off).accessibilityLabel("\(voice.stage.title). \(voice.stage.hint)")
            VStack(spacing: 6) { Text(voice.doing ?? voice.stage.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(voice.stage.colors[0]); Text(voice.stage.hint).font(.system(size: 14)).foregroundStyle(AppTheme.textMuted) }.padding(.top, 18).multilineTextAlignment(.center)
            Spacer(minLength: 12)
            words.frame(maxWidth: .infinity).frame(height: 230, alignment: .top)
        }
        .padding(.bottom, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Color(hex: 0x0B0D11); RadialGradient(colors: [voice.stage.colors[0].opacity(0.22), .clear], center: .center, startRadius: 30, endRadius: 420) }.ignoresSafeArea().animation(.easeInOut(duration: 0.6), value: voice.stage) }
        .onAppear { if !Demo.on { voice.start() } }
        .onDisappear { voice.close() }
        .onChange(of: phase) { _, p in if p == .background { leave() } } // com o app fechado o microfone não fica aberto
        .onChange(of: voice.stage) { _, s in if s == .off, voice.problem == nil { dismiss() } }
        .sensoryFeedback(.impact(weight: .light), trigger: voice.stage) { _, n in n == .listening || n == .thinking }
    }
    @ViewBuilder private var words: some View {
        if let p = voice.problem {
            VStack(spacing: 14) {
                Text(p).font(.system(size: 16)).foregroundStyle(AppTheme.cpuSuper).multilineTextAlignment(.center)
                if p == VoiceChat.denied { Button("Abrir Ajustes") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.buttonStyle(.borderedProminent) } else if voice.stage == .off { Button("Tentar de novo") { voice.start() }.buttonStyle(.borderedProminent) }
            }.padding(.horizontal, 28)
        } else if let c = command {
            VStack(spacing: 12) {
                Text(c.command).font(.system(size: 14, design: .monospaced)).lineLimit(5).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 14))
                if chat.mayAllow { HStack(spacing: 12) { Button("Não") { chat.decide(false) }.buttonStyle(.bordered); Button("Permitir") { chat.decide(true) }.buttonStyle(.borderedProminent) }.controlSize(.large) } else { Text("Autorize no \(chat.farPlace ?? "outro aparelho").").foregroundStyle(AppTheme.textSecondary); Button("Não permitir") { chat.decide(false) }.buttonStyle(.bordered) }
            }.padding(.horizontal, 24)
        } else {
            VStack(spacing: 14) {
                if !voice.said.isEmpty { Text(voice.said).font(.system(size: voice.stage == .listening ? 21 : 15, weight: .medium)).foregroundStyle(voice.stage == .listening ? AppTheme.textPrimary : AppTheme.textMuted).lineLimit(voice.stage == .listening ? 6 : 2).truncationMode(.head) }
                if voice.stage != .listening, !voice.caption.isEmpty { Text(voice.caption).font(.system(size: 21, weight: .medium)).foregroundStyle(AppTheme.textPrimary).lineLimit(5).minimumScaleFactor(0.7) }
            }.multilineTextAlignment(.center).padding(.horizontal, 28).animation(.easeOut(duration: 0.2), value: voice.stage)
        }
    }
    private func leave() { voice.close(); voice.forgive(); dismiss() }
}
