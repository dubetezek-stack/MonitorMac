import SwiftUI

/// Dados de mentira para conferir as telas no simulador. Não existe na versão instalada.
@MainActor
enum Demo {
    #if DEBUG
    private static let env = ProcessInfo.processInfo.environment
    static var on: Bool { env["DEMO"] != nil }
    static var tab: Tab? { env["DEMO"].flatMap { Tab(rawValue: $0) } ?? (on ? ["mac", "graficos", "energia"].contains(env["DEMO"]!) ? .macs : .chats : nil) }
    static var device: String? { env["DEMO"] == "chatsair" ? "demo-MacBook Air" : nil }
    static var chat: Bool { env["DEMO"]?.hasPrefix("conversa") == true || voice }
    static var voice: Bool { env["DEMO"]?.hasPrefix("voz") == true }
    static var models: Bool { env["DEMO"] == "conversamodelos" }
    static var full: Bool { env["DEMO"] == "conversafull" }
    static var page: TaskPeer? { env["DEMO"] == "mac" ? TaskPeers.shared.list.first { $0.name.contains("Air") } : nil }
    /// Gráficos de um Mac: a leitura vem de um arquivo, com a bateria trocada.
    static var energy: Bool { env["DEMO"] == "energia" }
    static var graph: IOSMacTarget? { ["graficos", "energia"].contains(env["DEMO"] ?? "") ? IOSMacTarget(id: "demo", displayName: "MacBook Air", host: "127.0.0.1", port: 9, chipName: "Apple M5", pinRequired: false) : nil }
    static var snap: TelemetrySnapshot? { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return env["DEMOSNAP"].flatMap { FileManager.default.contents(atPath: $0) }.flatMap { try? d.decode(TelemetrySnapshot.self, from: $0) }?.with(MacBattery(percent: energy ? 17 : 62, plugged: !energy, charging: !energy, minutes: 43)) }
    private static var done = false
    static func fill() {
        guard on, !done else { return }; done = true; let s = ChatStore.shared, now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970 - 40000, forKey: "Conversas.desde")
        s.all.forEach { s.remove($0.id) }; guard env["DEMO"] != "vazio" else { return }
        func conv(_ q: String, _ a: String, _ place: String?, _ ago: Double, _ steps: [ToolStep]? = nil) -> Conversation { let home = place.map { "demo-" + $0 } ?? s.me; return Conversation(date: now, messages: [.init(role: "user", text: q), .init(role: "assistant", text: a, note: "28,4 tokens/s, 312 tokens em 11,0 s", steps: steps)], home: home, place: place ?? "iPhone", rev: 1, changed: now.addingTimeInterval(-ago)) }
        var first = conv("Como está a temperatura dos Macs agora?", "Tudo tranquilo:\n\n- **MacBook Pro:** 58 °C\n- **MacBook Air:** 47 °C\n- **Mac mini:** 44 °C\n\nO Pro está mais quente porque está rodando o modelo.", "MacBook Pro", 60, [ToolStep(name: MacTools.status, args: "{}", output: "ok", state: .done)])
        first.messages += [.init(role: "user", text: "E dá para usar o Air para as fotos?"), .init(role: "assistant", text: "Dá sim. Ele tem 9 GB livres.\n\n```swift\nlet livres = 9.1\nprint(\"\\(livres) GB\")\n```", note: "27,9 tokens/s, 84 tokens em 3,0 s")]
        let writing = conv("Resuma o contrato de locação em cinco pontos", "Vou ler o arquivo e separar o que importa", "MacBook Air", 5)
        for c in [first, writing, conv("Ideias para a fachada do prédio", "Três caminhos: ripado de madeira, concreto aparente com jardineiras ou branco com esquadrias pretas.", "Mac mini", 5400), conv("Lista de compras para sábado", "Separei por corredor: frutas, laticínios, limpeza.", nil, 90000), conv("Por que o céu é azul?", "Porque a luz azul se espalha mais no ar do que a vermelha.", "MacBook Pro", 300000)] { _ = s.take(c) }
        _ = s.take(ChatLive(conv: writing.id, seq: 1, message: writing.messages.last, writing: true, pace: .init(perSecond: 28.4, tokens: 40)))
        var work = conv("Os testes estão falhando. Descubra por quê e corrija.", "O desconto entra como porcentagem, mas a conta trata como fração.", "Antigravity: orcamento", 30, [ToolStep(id: "1", name: "rodar_comando", args: #"{"comando":"npm test"}"#, output: "✖ desconto em porcentagem\n  -8000 !== 900", state: .failed), ToolStep(id: "2", name: "ler_arquivo", args: #"{"caminho":"src/preco.js"}"#, output: "x", state: .done), ToolStep(id: "3", name: "editar_arquivo", args: #"{"caminho":"src/preco.js","mudanca":"  const bruto = area * valor;\n- return bruto - bruto * desconto;\n+ return bruto - bruto * desconto / 100;\n  }"}"#, state: .asking)])
        work.home = "ext-demo"; work.messages[1].note = nil; _ = s.take(work); _ = s.take(ChatLive(conv: work.id, seq: 1, message: work.messages.last, writing: true, asking: "3", far: env["DEMO"] != "conversapreso"))
        ChatSync.shared.demo(near: ["ext-demo", "demo-MacBook Pro", "demo-MacBook Air", "demo-Mac mini"], rights: ["demo-MacBook Pro": .full, "demo-Mac mini": .each, "demo-MacBook Air": .mac]); ChatSeen.shared.mark(s.all.first { $0.id == first.id }!)
        if voice { VoiceChat.shared.demo(env["DEMO"]!) }
        if chat { s.current = env["DEMO"] == "conversanova" ? nil : ["conversaeditor", "conversapreso"].contains(env["DEMO"]) ? work.id : first.id }
        let gb: Int64 = 1_000_000_000, macs: [(String, String, Double, Double, Int64, Int64, Double)] = [("MacBook Pro", "Apple M5 Pro", 34, 71, 24, 19, 58), ("MacBook Air", "Apple M5", 12, 8, 16, 7, 47), ("Mac mini", "Apple M4", 91, 22, 16, 11, 66)]
        for p in TaskPeers.shared.list { TaskPeers.shared.remove(p.id, inbound: false) }
        for (i, m) in macs.enumerated() {
            let id = "demo-" + m.0; TaskPeers.shared.add(id: id, name: m.0 + " de Fulano", secret: Data(repeating: 1, count: 32), inbound: false)
            let job = CenterState.Job(id: "j", name: "Sala, luz da tarde", kind: .blender, phase: "rodando", text: "Trabalhando", done: 14, failed: 0, total: 40, remaining: 1260, cards: [.init(id: "a", name: "Mac mini", status: "Quadro 15", progress: 0.4, temp: 66, route: "Cabo de rede", done: 14, out: false)])
            let ai = i == 0 ? AIShare(model: "Qwen4-35B-A3B-UD-Q4_K_M", context: 32768, macs: ["a", "b", "c"], quick: Data("{}".utf8), engine: "llama.cpp") : nil
            PhoneTasks.shared.demo(id, CenterState(name: m.0, jobs: i == 2 ? [job] : [], ai: ai, load: MacLoad(memTotal: m.4 * gb, memUsed: m.5 * gb, swap: gb, pressure: 40, level: 1, cpu: m.2, gpu: m.3, diskFree: 210 * gb), temp: m.6, chip: m.1, battery: [MacBattery(percent: 100, plugged: true, charging: false), MacBattery(percent: 62, plugged: false, charging: false, minutes: 320), nil][i]))
        }
        func item(_ n: String, _ b: Int64, _ p: String, _ m: [String], _ d: String, _ e: String = "llama.cpp", z: String, quick: Bool = false, why: String? = nil) -> AIMenu.Item { .init(id: n + e, name: n, bytes: b * 100_000_000, engine: e, place: p, macs: m, born: d, size: z, quick: quick, why: why) }
        let pro = "MacBook Pro de Fulano", mini = "Mac mini de Fulano"
        PhoneModels.shared.demo(["demo-MacBook Pro": AIMenu(state: "ligado", model: "Qwen4-35B-A3B-oQ4e-mtpoMLX", items: [item("Qwen4-35B-A3B-oQ4e-mtp", 352, "cluster", [pro, mini], "Lançado em 04/12/2026", "oMLX", z: "oQ4e"), item("Muse-Glimmer-1.5-30B-Uncensored-Q4_K_M", 169, "cluster", [pro, mini], "Na Hugging Face desde 18/12/2026", z: "Q4_K_M"), item("Muse 1.5 30B da Meta", 162, "este", [pro], "Lançado em 18/12/2026", "Meta", z: "4 bits", quick: true), item("Qwen2.5-Coder-14B-Instruct-Q8_0", 157, "este", [pro], "Lançado em 12/11/2024", z: "Q8_0"), item("Qwen2.5-Coder-32B-Instruct-Q6_K", 269, "nao", [], "Lançado em 12/11/2024", z: "Q6_K"), item("Muse-Glimmer-1.5-30B-MLX-4bit", 174, "nao", [], "Lançado em 18/12/2026", "oMLX", z: "4 bits", why: "Não cabe neste Mac, e este formato não divide")]),
            "demo-Mac mini": AIMenu(state: "desligado", items: [item("Qwen3.5-9B-MLX-4bit", 60, "este", [mini], "Lançado em 02/03/2026", "oMLX", z: "4 bits")])], errors: ["demo-MacBook Air": "MacBook Air está fora da rede"])
        PhoneApps.shared.demo(["WhatsApp", "Fotos", "Safari", "Mapas", "Música", "Notas", "Banco", "Câmera", "Spotify", "YouTube"].enumerated().map { PhoneApp(id: "demo.\($0.offset * 7)", name: $0.element, version: "1.\($0.offset)", pid: 99 - $0.offset) })
    }
    #else
    static let on = false, chat = false, voice = false, models = false, full = false
    static let tab: Tab? = nil
    static let page: TaskPeer? = nil
    static let device: String? = nil
    static let energy = false
    static let graph: IOSMacTarget? = nil
    static let snap: TelemetrySnapshot? = nil
    static func fill() {}
    #endif
}
