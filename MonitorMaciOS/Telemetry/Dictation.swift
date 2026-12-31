import Speech
import AVFoundation

/// Fala vira texto na caixa de mensagem. Só usa o reconhecimento feito no próprio iPhone: o áudio não sai dele.
@MainActor
final class Dictation: ObservableObject {
    @Published private(set) var text = ""
    @Published private(set) var on = false
    @Published private(set) var problem: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start() async {
        guard !on else { return }; problem = nil; text = ""
        guard await withCheckedContinuation({ k in SFSpeechRecognizer.requestAuthorization { k.resume(returning: $0 == .authorized) } }), await AVAudioApplication.requestRecordPermission() else { problem = "Para falar, permita o microfone e o reconhecimento de fala nos Ajustes do iPhone."; return }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR")), r.isAvailable, r.supportsOnDeviceRecognition else { problem = "Este iPhone ainda não tem o ditado em português baixado. Ligue o Ditado em Ajustes, Geral, Teclado."; return }
        do {
            let s = AVAudioSession.sharedInstance(); try s.setCategory(.record, mode: .measurement, options: .duckOthers); try s.setActive(true, options: .notifyOthersOnDeactivation)
            let q = SFSpeechAudioBufferRecognitionRequest(); q.requiresOnDeviceRecognition = true; q.shouldReportPartialResults = true; q.addsPunctuation = true; request = q
            let f = engine.inputNode.outputFormat(forBus: 0); guard f.sampleRate > 0, f.channelCount > 0 else { throw TaskError(.lost, "sem microfone") }
            Self.tap(engine.inputNode, f, q)
            engine.prepare(); try engine.start(); on = true
            task = r.recognitionTask(with: q) { [weak self] res, err in
                let t = res?.bestTranscription.formattedString, over = err != nil || res?.isFinal == true
                Task { @MainActor [weak self] in guard let self, self.request === q else { return }; if let t, !t.isEmpty { self.text = t }; if over { self.stop() } }
            }
        } catch { problem = "Não consegui abrir o microfone."; stop() }
    }
    /// Fora do ator principal: o áudio chega em outra linha de execução.
    private nonisolated static func tap(_ n: AVAudioInputNode, _ f: AVAudioFormat, _ q: SFSpeechAudioBufferRecognitionRequest) { n.installTap(onBus: 0, bufferSize: 1024, format: f) { b, _ in q.append(b) } }
    func stop() {
        guard on || request != nil else { return }; engine.stop(); engine.inputNode.removeTap(onBus: 0); request?.endAudio(); task?.finish(); request = nil; task = nil; on = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation); try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }
}
