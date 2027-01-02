import AVFoundation
import Speech

/// Transforma a resposta escrita, que chega aos poucos, em frases para falar. Código e tabelas ficam só na tela.
struct SpeechFeed {
    private var used = 0, toldCode = false, toldTable = false
    static let code = "Deixei o código escrito na conversa.", table = "Deixei a tabela escrita na conversa."
    private static let short: Set<String> = ["sr", "sra", "dr", "dra", "prof", "profa", "ex", "av", "etc", "p.ex", "art", "min", "máx", "aprox", "tel", "vs"]

    /// As frases novas e completas de `full`. Com `done`, entrega também o que sobrou.
    mutating func take(_ full: String, done: Bool) -> [String] {
        let all = Array(full); if used > all.count { used = all.count }; var out: [String] = []
        while used < all.count {
            let fresh = used == 0 || all[used - 1] == "\n"
            if fresh { // linhas que não são fala
                let end = all[used...].firstIndex(of: "\n"), line = String(all[used..<(end ?? all.count)]).trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("```") {
                    var i = end.map { $0 + 1 }, close: Int?
                    while let a = i, a <= all.count { let e = all[min(a, all.count)...].firstIndex(of: "\n"); if String(all[a..<(e ?? all.count)]).trimmingCharacters(in: .whitespaces).hasPrefix("```") { close = e.map { $0 + 1 } ?? all.count; break }; i = e.map { $0 + 1 } }
                    guard let to = close ?? (done ? all.count : nil) else { return out }
                    used = to; if !toldCode { toldCode = true; out.append(Self.code) }; continue
                }
                if line.hasPrefix("|") { guard end != nil || done else { return out }; used = end.map { $0 + 1 } ?? all.count; if !toldTable { toldTable = true; out.append(Self.table) }; continue }
                if !done, end == nil, line.count < 3, line.allSatisfy({ "`|".contains($0) }) { return out } // pode virar código ou tabela
            }
            guard let cut = Self.cut(all, used, done) else { return out }
            let s = Self.clean(String(all[used..<cut])); used = cut; if s.contains(where: { $0.isLetter || $0.isNumber }) { out.append(s) }
        }
        return out
    }
    /// Onde termina a frase que começa em `from`.
    private static func cut(_ a: [Character], _ from: Int, _ done: Bool) -> Int? {
        var comma: Int?
        for i in from..<a.count {
            if a[i] == "\n" { return i + 1 }
            guard i + 1 < a.count else { break }
            if a[i + 1] == " " || a[i + 1] == "\n" || "*_\"”)".contains(a[i + 1]) {
                if "!?…".contains(a[i]) { return i + 1 }
                if a[i] == "." { let w = String(a[from..<i].reversed().prefix { $0 != " " && $0 != "(" && $0 != "\n" }.reversed()).lowercased(); if !short.contains(w), !(w.count <= 2 && w.allSatisfy(\.isNumber) && String(a[from..<i]).trimmingCharacters(in: .whitespaces) == w) { return i + 1 } }
                if ",;:".contains(a[i]) { comma = i + 1 }
            }
            if i - from > 220, let c = comma { return c }
        }
        return done ? a.count : nil
    }
    static func clean(_ t: String) -> String {
        var s = t; func r(_ p: String, _ w: String) { s = s.replacingOccurrences(of: p, with: w, options: .regularExpression) }
        r(#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"); r(#"https?://(www\.)?([^\s/)]+)\S*"#, "$2"); r(#"^\s*(#{1,6}|[-*•+>])\s+"#, ""); r(#"[*`]|__|~~"#, ""); r(#"(?<=^|\s)_|_(?=\s|$|[.,!?])"#, "")
        r(#"\s*°\s*C\b"#, " graus"); r(#"(?<=\d)\s?GB\b"#, " gigabytes"); r(#"(?<=\d)\s?MB\b"#, " megabytes"); r(#"\btokens?/s\b"#, "tokens por segundo"); r(#"\s[–—]\s"#, ", "); r(#"\s*(→|=>|->)\s*"#, ", ")
        s.unicodeScalars.removeAll { $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x200D }
        r(#"\s+"#, " "); return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Decide quando a pessoa parou de falar, pelo volume, sem confundir com o barulho do lugar.
struct VoiceGate {
    private(set) var floor = -55.0, last: Date?, first: Date?
    mutating func hear(_ db: Double, at t: Date = Date(), for span: Double) {
        floor = db < floor ? max(-75, floor + (db - floor) * 0.5) : min(-28, floor + 2 * span)
        if db > max(floor + 9, -52) { if first == nil { first = t }; last = t }
    }
    func quiet(at t: Date = Date()) -> Double? { last.map { t.timeIntervalSince($0) } }
}

/// Ouve e escreve o que foi dito. Tudo no aparelho: o áudio não é gravado nem sai dele.
@available(macOS 26, iOS 26, *)
@MainActor
final class VoiceEar {
    private(set) var text = ""
    private(set) var moved = Date()
    private(set) var broken = false
    private let box = Box(), engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?, reader: Task<Void, Never>?, feeder: Task<Void, Never>?, watch: NSObjectProtocol?
    private var done = "", now = "", tapped = false
    var level: Double { box.level }
    var gate: VoiceGate { box.gate }

    /// O que chega do microfone, em outra linha de execução.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock(); private var g = VoiceGate(), l = 0.0; private var conv: AVAudioConverter?, out: AVAudioFormat?, k: AsyncStream<AnalyzerInput>.Continuation?
        var level: Double { lock.withLock { l } }
        var gate: VoiceGate { lock.withLock { g } }
        func open(_ f: AVAudioFormat, _ c: AsyncStream<AnalyzerInput>.Continuation) { lock.withLock { out = f; k = c; conv = nil } }
        func close() { lock.withLock { k?.finish(); k = nil; l = 0 } }
        func take(_ b: AVAudioPCMBuffer) {
            lock.withLock {
                guard let k, let out, b.frameLength > 0, let src = b.floatChannelData?[0], let mono = AVAudioFormat(standardFormatWithSampleRate: b.format.sampleRate, channels: 1), let m = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: b.frameLength), let dst = m.floatChannelData?[0] else { return }
                let n = Int(b.frameLength), step = b.format.isInterleaved ? Int(b.format.channelCount) : 1; var sum: Float = 0
                for i in 0..<n { let v = src[i * step]; dst[i] = v; sum += v * v }; m.frameLength = b.frameLength
                let db = 20 * log10(Double(max((sum / Float(n)).squareRoot(), 1e-6))); g.hear(db, for: Double(n) / b.format.sampleRate); l = min(1, max(0, (db + 50) / 38))
                if conv == nil || conv?.inputFormat != mono { conv = AVAudioConverter(from: mono, to: out) }
                guard let conv, let o = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: AVAudioFrameCount(Double(n) * out.sampleRate / mono.sampleRate) + 64) else { return }
                var given = false; conv.convert(to: o, error: nil) { _, st in if given { st.pointee = .noDataNow; return nil }; given = true; st.pointee = .haveData; return m }
                if o.frameLength > 0 { k.yield(AnalyzerInput(buffer: o)) }
            }
        }
    }

    private static func module() async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable, let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "pt-BR")) else { return nil }
        return SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }
    /// Baixa o português da Apple, se faltar.
    static func prepare(_ loading: () -> Void) async throws {
        guard let t = await module() else { throw TaskError(.worker, "Este aparelho não reconhece fala em português") }
        if await AssetInventory.status(forModules: [t]) != .installed, let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { loading(); try await r.downloadAndInstall() }
    }

    /// `file`: em vez do microfone, para testes.
    func start(file: URL? = nil) async throws {
        guard let t = await Self.module(), let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else { throw TaskError(.worker, "O reconhecimento de fala não está disponível") }
        let a = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .lingering)); analyzer = a; try await a.prepareToAnalyze(in: f)
        let (s, k) = AsyncStream<AnalyzerInput>.makeStream(); box.open(f, k); try await a.start(inputSequence: s)
        reader = Task { [weak self] in
            do { for try await r in t.results { guard let self else { return }; let x = String(r.text.characters); if r.isFinal { self.done += x; self.now = "" } else { self.now = x }; let all = (self.done + self.now).trimmingCharacters(in: .whitespacesAndNewlines); if all != self.text { self.text = all; self.moved = Date() } } }
            catch { self?.broken = true }
        }
        if let file { let b = box; feeder = Task.detached { await Self.play(file, b) }; return }
        #if os(macOS)
        guard AVCaptureDevice.default(for: .audio) != nil else { throw TaskError(.lost, "Este Mac está sem microfone. Ligue um fone ou uma webcam.") }
        #endif
        let i = engine.inputNode.outputFormat(forBus: 0); guard i.sampleRate > 0, i.channelCount > 0 else { throw TaskError(.lost, "Não achei um microfone") }
        Self.tap(engine.inputNode, i, box); tapped = true
        watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.broken = true } } // trocou de microfone
        engine.prepare(); try engine.start()
    }
    private nonisolated static func tap(_ n: AVAudioInputNode, _ f: AVAudioFormat, _ b: Box) { n.installTap(onBus: 0, bufferSize: 2048, format: f) { x, _ in b.take(x) } }
    /// Um arquivo no ritmo de quem fala, e depois silêncio.
    private nonisolated static func play(_ u: URL, _ b: Box) async {
        guard let f = try? AVAudioFile(forReading: u) else { return }; let n = AVAudioFrameCount(f.processingFormat.sampleRate / 20)
        while !Task.isCancelled { guard let x = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n) else { return }; if f.framePosition < f.length { try? f.read(into: x, frameCount: n) } else { x.frameLength = n; for c in 0..<Int(x.format.channelCount) { x.floatChannelData?[c].update(repeating: 0, count: Int(n)) } }; b.take(x); try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func close() { feeder?.cancel(); feeder = nil; if let w = watch { NotificationCenter.default.removeObserver(w); watch = nil }; if tapped { engine.stop(); engine.inputNode.removeTap(onBus: 0); tapped = false }; box.close() }
    /// Fecha o microfone e espera as últimas palavras.
    func finish() async -> String { close(); try? await analyzer?.finalizeAndFinishThroughEndOfInput(); await reader?.value; analyzer = nil; return text }
    func cancel() { close(); let a = analyzer; analyzer = nil; reader?.cancel(); Task { await a?.cancelAndFinishNow() } }
}

/// Fala as frases, uma depois da outra.
@MainActor
final class VoiceMouth: NSObject, AVSpeechSynthesizerDelegate {
    struct Voice: Identifiable, Hashable { let id, name: String; let quality: Int }
    private let synth = AVSpeechSynthesizer()
    private var left = 0, moved = Date()
    var volume: Float = 1
    private(set) var spoken: [String] = []
    var began: (String) -> Void = { _ in }
    /// Ainda há o que falar. Se a voz travar, não prende a conversa.
    var busy: Bool { if left > 0, !synth.isSpeaking, Date().timeIntervalSince(moved) > 4 { left = 0 }; return left > 0 }
    override init() { super.init(); synth.delegate = self }

    /// As vozes em português, a melhor primeiro. As de brincadeira ficam de fora.
    static func voices() -> [Voice] {
        var seen = Set<String>()
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "pt-BR" && !$0.identifier.contains("eloquence") && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $1.identifier.contains("super-compact") ? 1 : 0, $1.name) > ($1.quality.rawValue, $0.identifier.contains("super-compact") ? 1 : 0, $0.name) }
            .map { Voice(id: $0.identifier, name: $0.name, quality: $0.quality.rawValue) }.filter { seen.insert("\($0.name) \($0.quality)").inserted }
    }
    func say(_ t: String, voice: String, speed: Double) {
        let u = AVSpeechUtterance(string: t); u.voice = AVSpeechSynthesisVoice(identifier: voice) ?? AVSpeechSynthesisVoice(language: "pt-BR"); u.rate = Float(min(0.68, max(0.35, 0.5 + (speed - 1) * 0.28))); u.volume = volume; u.postUtteranceDelay = 0.06
        left += 1; moved = Date(); spoken.append(t); synth.speak(u)
    }
    func stop() { left = 0; synth.stopSpeaking(at: .immediate) }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) { let t = u.speechString; Task { @MainActor in self.moved = Date(); self.began(t) } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in self.moved = Date(); self.left = max(0, self.left - 1) } }
}
