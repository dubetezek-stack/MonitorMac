import SwiftUI

struct HoverHelpItem: Equatable {
    let id: String
    let title: String
    let detail: String
    var formula: String? = nil
    var accent: Color = AppTheme.cpuPerf
}

@MainActor
final class HoverHelpStore: ObservableObject {
    @Published var current: HoverHelpItem?

    func show(_ item: HoverHelpItem) {
        if current != item {
            current = item
        }
    }

    func clear(id: String) {
        if current?.id == id {
            current = nil
        }
    }
}

private struct HoverHelpModifier: ViewModifier {
    @EnvironmentObject private var helpStore: HoverHelpStore
    let item: HoverHelpItem

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering {
                    helpStore.show(item)
                } else {
                    helpStore.clear(id: item.id)
                }
            }
            .help("\(item.title) — \(item.detail)")
    }
}

extension View {
    func hoverHelp(
        id: String,
        title: String,
        detail: String,
        formula: String? = nil,
        accent: Color = AppTheme.cpuPerf
    ) -> some View {
        modifier(
            HoverHelpModifier(
                item: HoverHelpItem(
                    id: id,
                    title: title,
                    detail: detail,
                    formula: formula,
                    accent: accent
                )
            )
        )
    }
}

struct HoverHelpBarView: View {
    @EnvironmentObject private var helpStore: HoverHelpStore
    var versionLabel: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let item = helpStore.current {
                HStack(spacing: 6) {
                    Circle()
                        .fill(item.accent)
                        .frame(width: 7, height: 7)
                    Text(item.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(item.accent.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(item.accent.opacity(0.32), lineWidth: 0.8)
                )

                Text(item.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                if let formula = item.formula, !formula.isEmpty {
                    Text(formula)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color(hex: 0x222630))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(AppTheme.borderHairline, lineWidth: 0.8)
                        )
                        .lineLimit(1)
                }
            } else {
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textMuted)
                Text("Passe o mouse sobre qualquer gráfico, núcleo ou métrica para ver o que significa e como é calculado.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
                Spacer()
                let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.6"
                Text(versionLabel ?? "MonitorMac v\(ver)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .frame(minHeight: 40, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0x161920))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppTheme.borderHairline)
                .frame(height: 1)
        }
        .animation(.easeInOut(duration: 0.14), value: helpStore.current?.id)
    }
}
