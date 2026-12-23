import AppKit
import SwiftUI

struct ChatTextView: View {
    let raw: String
    var streaming = false
    /// Largeur disponible, pour les schémas.
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(ChatText.blocks(raw, streaming: streaming).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let text):
                    words(text).font(Nacre.display(level == 1 ? 20 : level == 2 ? 17 : 14.5, .semibold)).padding(.top, 5)
                        .accessibilityAddTraits(.isHeader)
                case .paragraph(let text): words(text).font(.system(size: 14))
                case .item(let level, let mark, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(mark).font(.system(size: 14, weight: mark == "•" ? .bold : .medium)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55)).frame(minWidth: 16, alignment: .trailing)
                        words(text).font(.system(size: 14))
                    }
                    .padding(.leading, CGFloat(level) * 20)
                    .padding(.bottom, -4)
                case .quote(let text):
                    words(text).font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.72)).padding(.leading, 14)
                        .overlay(alignment: .leading) { Capsule().fill(Color.white.opacity(0.25)).frame(width: 2.5) }
                case .rule: Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.vertical, 4)
                case .code(let language, let code): ChatCode(language: language, code: code).padding(.top, 4)
                case .drawn(let drawn): self.drawn(drawn).padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ text: String) -> some View {
        Text(ChatText.inline(text)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func drawn(_ block: ClaudeRender.Block) -> some View {
        switch block {
        case .visual(let visual, let code): VisualCard(visual: visual, code: code, width: width - 28)
        case .table(let table): AnswerTableView(table: table)
        case .weather(let query): WeatherCard(query: query)
        case .pending(let text):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        case .prose(let text): Text(text).font(.system(size: 14)).textSelection(.enabled)
        case .code(let code): ChatCode(language: "", code: code)
        }
    }
}

private struct ChatCode: View {
    let language: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: language.isEmpty ? "Code" : language).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                ChatTool(icon: "doc.on.doc", help: String(localized: "Copier le code")) { LauncherAction.copy(code, title: String(localized: "Code copié")) }
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 4)
            .background(Color.white.opacity(0.05))
            ScrollView(.horizontal) {
                Text(verbatim: code).font(.system(size: 12.5, design: .monospaced)).lineSpacing(2).textSelection(.enabled)
                    .fixedSize().padding(14)
            }
        }
        .background(Color.black.opacity(0.38))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
    }
}

/// Petit bouton rond : copier, refaire, épingler…
struct ChatTool: View {
    let icon: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white.opacity(0.72))
                .frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.plain).nacreHover(Circle()).named(help)
    }
}
