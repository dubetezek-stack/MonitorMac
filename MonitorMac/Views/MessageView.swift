import SwiftUI

/// Uma mensagem da conversa, igual no Mac e no iPhone.
struct MessageView: View {
    let m: ChatMessage
    let writing: Bool
    var redo: (() -> Void)?
    var asking: String?
    var decide: (Bool) -> Void = { _ in }
    /// Aparelho onde a conversa mora, se não for este
    var place: String?
    var mayAllow = true
    /// No iPhone: abre a tela que libera o Mac
    var unlock: (() -> Void)?
    @State private var open = false
    @State private var copied: String?

    /// Separa texto e blocos de código.
    static func blocks(_ s: String) -> [(code: Bool, text: String, lang: String)] {
        var out: [(Bool, String, String)] = [], now: [String] = [], code = false, lang = ""
        func push() { let t = now.joined(separator: "\n"); if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append((code, code ? t : t.trimmingCharacters(in: .newlines), lang)) }; now = [] }
        for l in s.components(separatedBy: "\n") { let t = l.trimmingCharacters(in: .whitespaces); if t.hasPrefix("```") { push(); code.toggle(); lang = code ? String(t.dropFirst(3)) : "" } else { now.append(l) } }
        push(); return out
    }
    static func rich(_ s: String) -> AttributedString {
        let t = s.components(separatedBy: "\n").map { l -> String in let h = l.drop { $0 == "#" }; return h.count < l.count && h.first == " " ? "**\(h.dropFirst())**" : l.hasPrefix("* ") || l.hasPrefix("- ") ? "• " + l.dropFirst(2) : l }.joined(separator: "\n")
        return (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    var body: some View { if m.role == "user" { mine } else { theirs } }

    #if os(iOS)
    private static let size: CGFloat = 16.5, small: CGFloat = 12.5
    #else
    private static let size: CGFloat = 14, small: CGFloat = 11
    #endif

    private var mine: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let f = m.file { Label(f, systemImage: "doc.text").font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary) }
            Text(m.text).font(.system(size: Self.size)).lineSpacing(3).textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 10)
            #if os(iOS)
                .foregroundStyle(.white).background(LinearGradient(colors: [Color(hex: 0x2F86F6), Color(hex: 0x1D63D8)], startPoint: .top, endPoint: .bottom)).clipShape(UnevenRoundedRectangle(topLeadingRadius: 19, bottomLeadingRadius: 19, bottomTrailingRadius: 5, topTrailingRadius: 19, style: .continuous))
            #else
                .background(AppTheme.cpuPerf.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            #endif
        }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 70)
    }

    #if os(iOS)
    private var theirs: some View {
        said.padding(.horizontal, 14).padding(.vertical, 11).background(Color(hex: 0x22262F)).clipShape(UnevenRoundedRectangle(topLeadingRadius: 19, bottomLeadingRadius: 5, bottomTrailingRadius: 19, topTrailingRadius: 19, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 26)
    }
    #else
    private var theirs: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).frame(width: 27, height: 27).background(LinearGradient(colors: [AppTheme.cpuPerf, AppTheme.gpuTiler], startPoint: .topLeading, endPoint: .bottomTrailing)).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            said.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 3)
        }
    }
    #endif

    private var said: some View {
            VStack(alignment: .leading, spacing: 10) {
                if let t = m.thinking { DisclosureGroup(writing && m.text.isEmpty ? "Pensando" : "Ver o que pensou", isExpanded: $open) { Text(t).font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary) }
                ForEach(m.steps ?? []) { step($0) }
                ForEach(Array(Self.blocks(m.text).enumerated()), id: \.offset) { _, b in
                    if b.code { code(b.text, b.lang) } else { Text(Self.rich(b.text)).font(.system(size: Self.size)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                }
                if writing && asking == nil && m.text.isEmpty && (m.thinking == nil || m.steps != nil) { ProgressView().controlSize(.small).frame(height: 24) }
                if !writing && !m.text.isEmpty {
                    HStack(spacing: 14) {
                        Button { copy(m.text) } label: { Label(copied == m.text ? "Copiado" : "Copiar", systemImage: copied == m.text ? "checkmark" : "doc.on.doc") }
                        if let redo { Button(action: redo) { Label("Refazer", systemImage: "arrow.clockwise") } }
                        if let n = m.note { Text(n.replacingOccurrences(of: #"^(.+? tokens/s), .+$"#, with: Self.size > 15 ? "$1" : "$0", options: .regularExpression)).foregroundStyle(AppTheme.textMuted).lineLimit(1) }
                    }.buttonStyle(.plain).font(.system(size: Self.small)).foregroundStyle(AppTheme.textSecondary)
                } else if writing, let n = m.note { Text(n).font(.system(size: 11)).monospacedDigit().foregroundStyle(AppTheme.textSecondary)
                } else if !writing, let n = m.note { TaskNote(n, AppTheme.thermalOrange) }
            }
    }

    /// Consulta ou comando. O botão só aparece no pedido que está esperando de verdade.
    @ViewBuilder private func step(_ s: ToolStep) -> some View {
        let waiting = s.id == asking
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: s.label.icon).foregroundStyle(waiting ? AppTheme.cpuSuper : AppTheme.cpuPerf)
                Text(waiting ? s.isTerminal ? "A IA quer rodar este comando \(place.map { "em \($0)" } ?? "neste Mac")" : "A IA quer \(s.name == "criar_arquivo" ? "criar" : "mudar") este arquivo" : s.label.text).fontWeight(.semibold).layoutPriority(1)
                if !s.isTerminal, case let t = ["caminho", "padrao", "texto", "nome"].lazy.map(s.value).first(where: { !$0.isEmpty }) ?? "", !t.isEmpty { Text(t).foregroundStyle(AppTheme.textSecondary).lineLimit(1).truncationMode(.middle) }
                if s.name == WebTools.search { Text(s.value("busca")).foregroundStyle(AppTheme.textSecondary).lineLimit(1).truncationMode(.tail) }
                if s.name == WebTools.page { let a = s.value("endereco"); if let u = URL(string: a), u.scheme?.hasPrefix("http") == true { Link(u.host() ?? a, destination: u).foregroundStyle(AppTheme.cpuPerf).lineLimit(1) } else { Text(a).lineLimit(1) } }
                Spacer()
                switch s.state {
                case .running: if writing { ProgressView().controlSize(.mini) }
                case .done: Image(systemName: "checkmark").foregroundStyle(AppTheme.gpuDevice).accessibilityLabel("Feito")
                case .denied: Text(s.change == nil ? "Não rodou" : "Não aceita").foregroundStyle(AppTheme.textMuted)
                case .failed: Text("Deu erro").foregroundStyle(AppTheme.thermalOrange)
                case .asking: if !waiting { Text("Não rodou").foregroundStyle(AppTheme.textMuted) }
                }
            }
            if s.isTerminal { Text(s.command).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color(hex: 0x0D0F13)).clipShape(RoundedRectangle(cornerRadius: 7)) }
            if let d = s.change, waiting { ScrollView { Text(Self.diff(d)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }.frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true).background(Color(hex: 0x0D0F13)).clipShape(RoundedRectangle(cornerRadius: 7)) }
            if waiting, !mayAllow { HStack { Text("Autorize no \(place ?? "outro Mac")\(unlock == nil ? "." : " ou libere daqui.")").foregroundStyle(AppTheme.textSecondary).fixedSize(horizontal: false, vertical: true); Spacer(); if let unlock { Button("Liberar") { unlock() }.buttonStyle(.borderedProminent).tint(AppTheme.cpuPerf) }; Button(s.isTerminal ? "Não rodar" : "Não aceitar") { decide(false) }.buttonStyle(.bordered) } }
            else if waiting { HStack { Button(s.isTerminal ? "Rodar" : "Aceitar") { decide(true) }.buttonStyle(.borderedProminent).tint(AppTheme.cpuPerf); Button(s.isTerminal ? "Não rodar" : "Não aceitar") { decide(false) }; if s.isTerminal { Text(MacTools.wipes(s.command) ? "Cuidado: este comando pode apagar o disco ou a sua pasta pessoal inteira." : "Confira antes: ele pode mudar ou apagar arquivos.").foregroundStyle(MacTools.wipes(s.command) ? AppTheme.thermalHot : AppTheme.textSecondary) } } }
            else if let d = s.change { DisclosureGroup("Ver a mudança") { ScrollView { Text(Self.diff(d)).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 260) }.foregroundStyle(AppTheme.textSecondary) }
            else if let o = s.output, s.state != .denied { DisclosureGroup("Ver o resultado") { ScrollView { Text(o).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220) }.foregroundStyle(AppTheme.textSecondary) }
        }.font(.system(size: Self.small + 1)).padding(12).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(waiting ? AppTheme.cpuSuper.opacity(0.7) : AppTheme.borderHairline))
    }

    /// Linhas que entram em verde, as que saem em vermelho.
    private static func diff(_ t: String) -> AttributedString {
        t.components(separatedBy: "\n").enumerated().reduce(into: AttributedString()) { out, l in var x = AttributedString((l.offset > 0 ? "\n" : "") + l.element); x.foregroundColor = l.element.hasPrefix("+") ? AppTheme.gpuDevice : l.element.hasPrefix("-") ? AppTheme.thermalHot : AppTheme.textSecondary; out += x }
    }

    private func code(_ t: String, _ lang: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(lang.isEmpty ? "código" : lang).font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.textMuted); Spacer(); Button(copied == t ? "Copiado" : "Copiar") { copy(t) }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(AppTheme.cpuPerf) }.padding(.horizontal, 13).frame(height: 31).background(Color.white.opacity(0.045))
            ScrollView(.horizontal) { Text(t).font(.system(size: 12.5, design: .monospaced)).lineSpacing(2.5).textSelection(.enabled).padding(13) }
        }.background(Color(hex: 0x0D0F13)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline))
    }
    private func copy(_ t: String) { 
        #if os(macOS)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string);
        #else
        UIPasteboard.general.string = t
        #endif
        copied = t; Task { try? await Task.sleep(for: .seconds(1.6)); copied = nil } }
}

struct TaskNote: View {
    let text: String, color: Color
    init(_ t: String, _ c: Color) { text = t; color = c }
    var body: some View { Text(text).font(.system(size: 11.5)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}
