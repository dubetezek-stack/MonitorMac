import AVFoundation
import Combine
#if os(iOS)
import UIKit
#endif

/// Volume da fala, à parte para não redesenhar a conversa inteira.
@MainActor final class VoiceMeter: ObservableObject { @Published var value = 0.0 }

/// Conversa por voz: ouve, manda para o modelo, fala a resposta e volta a ouvir. Tudo também fica escrito na conversa.
@MainActor
final class VoiceChat: ObservableObject {
    enum Stage: Equatable { case off, opening, listening, thinking, speaking, paused }
    enum Patience: Double, CaseIterable, Identifiable { case quick = 0.8, normal = 1.2, calm = 2.2; var id: Double { rawValue }; var name: String { switch self { case .quick: "Responder rápido"; case .normal: "Normal"; case .calm: "Me dar tempo para pensar" } } }
    static let shared = VoiceChat(chat: .shared)
    static let speeds: [(Double, String)] = [(0.8, "Devagar"), (1, "Normal"), (1.25, "Rápida"), (1.5, "Bem rápida")]
    static var supported: Bool { if #available(macOS 26, iOS 26, *) { true } else { false } }

    @Published private(set) var stage = Stage.off
    /// O que a pessoa está dizendo, ou a última pergunta
    @Published private(set) var said = ""
    /// A frase que está sendo falada
    @Published private(set) var caption = ""
    /// O que ele faz enquanto não fala: "Procurando na internet"
    @Published private(set) var doing: String?
    @Published private(set) var problem: String?
    @Published private(set) var voices: [VoiceMouth.Voice] = []
    @Published var voice: String { didSet { keep(voice, "Voice") } }
    @Published var speed: Double { didSet { keep(speed, "VoiceSpeed") } }
    @Published var patience: Patience { didSet { keep(patience.rawValue, "VoicePause") } }
    let meter = VoiceMeter(), mouth = VoiceMouth()
    private let chat: ChatStore
    private var job: Task<Void, Never>?, skip = false, hurry = false, hold = false, conv: UUID?
    var on: Bool { stage != .off }

    /// Para testes: áudios no lugar do microfone, um por vez.
    var tape: [URL]?
    private var saves: Bool { tape == nil }

    init(chat: ChatStore) {
        self.chat = chat; let d = UserDefaults.standard; voice = d.string(forKey: "MonitorMac.Voice") ?? ""; speed = d.object(forKey: "MonitorMac.VoiceSpeed") as? Double ?? 1; patience = (d.object(forKey: "MonitorMac.VoicePause") as? Double).flatMap(Patience.init) ?? .normal
        mouth.began = { [weak self] t in self?.caption = t }
        #if os(iOS)
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in let began = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue; MainActor.assumeIsolated { if began { self?.pause() } } } // ligação chegando
        #endif
    }
    private func keep(_ v: Any, _ k: String) { if saves { UserDefaults.standard.set(v, forKey: "MonitorMac.\(k)") } }
    /// Vazio em `voice`: a melhor que estiver instalada, mesmo que chegue depois.
    func scan() { voices = VoiceMouth.voices(); if !voice.isEmpty, !voices.contains(where: { $0.id == voice }) { voice = "" } }
    private func say(_ t: String) { mouth.say(t, voice: voice.isEmpty ? voices.first?.id ?? "" : voice, speed: speed) }

    // MARK: - Comandos da pessoa

    func start() {
        guard stage == .off else { return }; problem = nil; said = ""; caption = ""; doing = nil; skip = false; hurry = false; hold = false; stage = .opening; conv = chat.current; scan()
        job = Task { await run() }
    }
    func close() {
        guard on else { return }; job?.cancel(); job = nil; mouth.stop(); if let c = conv, c == chat.current, stage == .thinking || stage == .speaking, chat.writing || chat.queued { chat.stop() }
        stage = .off; meter.value = 0; doing = nil; quiet()
    }
    /// O toque no círculo ou o atalho: interrompe a fala, manda o que já foi dito, pausa ou volta a ouvir.
    func tap() {
        switch stage {
        case .off: start()
        case .opening: break
        case .listening: if said.isEmpty { hold = true } else { hurry = true }
        case .thinking, .speaking: skip = true
        case .paused: hold = false; problem = nil
        }
    }
    func pause() { switch stage { case .listening: hold = true; case .thinking, .speaking: skip = true; hold = true; default: break } }

    // MARK: - A conversa

    private func run() async {
        guard #available(macOS 26, iOS 26, *) else { return fail("A conversa por voz precisa do macOS 26 ou do iOS 26.") }
        do {
            if tape == nil { guard await AVAudioApplication.requestRecordPermission() else { return fail(Self.denied) } }
            try await VoiceEar.prepare { doing = "Baixando o português da Apple, só na primeira vez" }; doing = nil
            #if os(iOS)
            let s = AVAudioSession.sharedInstance(); try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .duckOthers]); try s.setActive(true); UIApplication.shared.isIdleTimerDisabled = true
            #endif
        } catch { return fail(error.localizedDescription) }
        while !Task.isCancelled {
            if hold { await wait(); continue }
            do {
                guard let q = try await listen() else { continue }
                if Self.leaving(q) { say("Até mais."); stage = .speaking; while mouth.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(60)) }; if !Task.isCancelled { close() }; return }
                try await answer(q)
            } catch { if Task.isCancelled { return }; mouth.stop(); problem = error.localizedDescription; hold = true }
        }
    }
    /// Parado até a pessoa tocar.
    private func wait() async { stage = .paused; meter.value = 0; doing = nil; while hold, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) } }

    @available(macOS 26, iOS 26, *)
    private func listen() async throws -> String? {
        said = ""; hurry = false; skip = false; var file: URL?; if tape != nil { guard tape?.isEmpty == false else { hold = true; return nil }; file = tape?.removeFirst() }
        let ear = VoiceEar(), began = Date(); var ended = false; defer { if !ended { ear.cancel() }; meter.value = 0 }
        try await ear.start(file: file); try Task.checkCancellation(); stage = .listening
        while true {
            try await Task.sleep(for: .milliseconds(50)); if said != ear.text { said = ear.text }; meter.value = ear.level
            if hold { return nil }; if ear.broken { return nil } // trocou de microfone: ouve de novo
            let still = ear.gate.quiet() ?? 0, heard = ear.gate.last != nil
            if hurry || (heard && still > patience.rawValue) || (!ear.text.isEmpty && Date().timeIntervalSince(ear.moved) > patience.rawValue + 2.5) { break }
            if ear.text.isEmpty, Date().timeIntervalSince(began) > 40 { hold = true; return nil } // ninguém falou: fecha o microfone
        }
        ended = true; let t = await ear.finish(); try Task.checkCancellation(); guard t.contains(where: { $0.isLetter || $0.isNumber }) else { return nil } // foi só barulho
        said = t; return t
    }

    private func answer(_ q: String) async throws {
        stage = .thinking; caption = ""; doing = nil; skip = false
        if chat.writing || chat.queued { chat.stop(); try await Task.sleep(for: .milliseconds(300)) }
        let seen = Set(chat.conversation?.messages.map(\.id) ?? [])
        #if os(iOS)
        guard chat.canAsk else { throw TaskError(.refused, "Nenhum modelo ligado. Ligue um no Mac, em IA Config.") }
        #endif
        chat.send(q, voice: true); guard let id = chat.current else { return }; conv = id; if chat.queued, chat.farPlace == nil { chat.wake() }
        var feed = SpeechFeed(), told = Set<String>(), text = "", moved = Date(), out: Date?
        while true {
            try await Task.sleep(for: .milliseconds(50))
            if skip || chat.current != id { mouth.stop(); if chat.current == id, chat.writing || chat.queued { chat.stop() }; doing = nil; return }
            if let n = chat.notice { throw TaskError(.lost, n) }
            guard let c = chat.all.first(where: { $0.id == id }) else { return }
            let m = c.messages.last { $0.role == "assistant" && !seen.contains($0.id) }, busy = chat.isWriting(id) || chat.isQueued(id)
            if let m, m.text != text { text = m.text; moved = Date() }
            // A resposta de outro aparelho chega em pedaços: só acaba quando para de mudar.
            let over = !busy && m.map { !($0.text.isEmpty && $0.note == nil) } == true && (chat.isMine(c) || Date().timeIntervalSince(moved) > 0.7)
            for s in feed.take(text, done: over) { say(s) }
            #if os(macOS)
            if chat.isQueued(id), chat.isMine(c), case .failed(let e) = chat.cluster.state { chat.unqueue(); throw TaskError(.worker, e) }
            #endif
            if !chat.isMine(c), !chat.reachable { if out == nil { out = Date() }; if Date().timeIntervalSince(out!) > 6 { throw TaskError(.lost, "\(c.place ?? "O outro aparelho") saiu da rede") } } else { out = nil }
            let step = m?.steps?.last, asking = chat.isAsking(id)
            if asking, let s = step, told.insert(s.id).inserted { say("Preciso da sua autorização para rodar um comando. Veja na tela.") }
            else if let s = step, s.state == .running, s.name == WebTools.search, text.isEmpty, told.isEmpty { told.insert(s.id); say("Vou procurar.") }
            let d = chat.isQueued(id) ? chat.farStatus ?? "Ligando o modelo" : asking ? "Esperando a sua autorização" : step.flatMap { $0.state != .running ? nil : $0.name == WebTools.search ? "Procurando na internet" : $0.name == WebTools.page ? "Lendo uma página" : $0.name == MacTools.status ? "Vendo os Macs" : "Rodando o comando" }; if doing != d { doing = d }
            let now: Stage = mouth.busy ? .speaking : .thinking; if stage != now { stage = now }
            if over, !mouth.busy {
                if text.isEmpty { throw TaskError(.render, m?.note ?? "Ele não respondeu") }
                doing = nil; if tape == nil { try await Task.sleep(for: .milliseconds(200)) }; return // o eco da fala some antes de abrir o microfone
            }
        }
    }

    #if DEBUG
    /// Só para fotografar a tela.
    func demo(_ n: String) { said = "Como está a temperatura dos Macs agora?"; switch n { case "vozouve": stage = .listening; meter.value = 0.6; case "vozpensa": stage = .thinking; doing = "Vendo os Macs"; case "vozpausa": stage = .paused; said = ""; case "vozerro": stage = .off; problem = Self.denied; default: stage = .speaking; caption = "Está tudo tranquilo. O Pro está com 58 graus, o Air com 47 e o mini com 44." } }
    #endif

    private func fail(_ t: String) { problem = t; stage = .off; doing = nil; quiet() }
    private func quiet() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false; try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
    func forgive() { problem = nil }
    #if os(macOS)
    static let denied = "Para conversar por voz, permita o microfone em Ajustes do Sistema, Privacidade e Segurança, Microfone."
    #else
    static let denied = "Para conversar por voz, permita o microfone nos Ajustes do iPhone, em iPhone Monitor."
    #endif
    /// A pessoa pediu para encerrar.
    static func leaving(_ t: String) -> Bool {
        let w = t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")).filter { $0.isLetter || $0 == " " }.trimmingCharacters(in: .whitespaces)
        return ["tchau", "encerrar", "encerrar conversa", "encerrar a conversa", "encerra a conversa", "pode encerrar", "fechar conversa", "fechar a conversa", "ate mais", "ate logo"].contains(w)
    }
}
