import QuickLook
import SwiftUI

/// Une réponse de l'IA mise en forme : titres, listes, citations, code, schémas, graphiques et tableaux.
struct AnswerBlocks: View {
    let raw: String
    var streaming = false
    /// Faux dans une création : un document ne s'ouvre pas dans lui-même.
    var opensCreations = true

    var body: some View {
        let blocks = ChatText.blocks(raw, streaming: streaming)
        // Un nombre impair de repères : le dernier bloc est encore en train de s'écrire.
        let writing = streaming && raw.components(separatedBy: "```").count.isMultiple(of: 2) ? blocks.count - 1 : nil
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { place, block in
                switch block {
                case .heading(let level, let text):
                    words(text).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                        .padding(.top, 6).accessibilityAddTraits(.isHeader)
                case .paragraph(let text): words(text)
                case .item(let level, let mark, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(mark).fontWeight(mark == "•" ? .bold : .medium).monospacedDigit().foregroundStyle(Nacre.secondary)
                            .frame(minWidth: 16, alignment: .trailing)
                        words(text)
                    }
                    .padding(.leading, CGFloat(level) * 18)
                    .padding(.bottom, -4)
                case .quote(let text):
                    words(text).foregroundStyle(.white.opacity(0.75)).padding(.leading, 14)
                        .overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.25)).frame(width: 2.5) }
                case .rule: Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.vertical, 4)
                case .code(let language, let code):
                    if place == writing, opensCreations, ["html", "svg", "markdown", "md"].contains(language.lowercased()) {
                        CreationPending(lines: code.split(separator: "\n").count)
                    } else if place != writing, opensCreations, let creation = Creation(language: language, code: code) {
                        CreationCard(creation: creation)
                    } else { CodeCard(language: language, code: code) }
                case .drawn(let drawn): DrawnBlock(block: drawn)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ text: String) -> some View {
        Text(ChatText.inline(text)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    /// Le texte seul, à lire à voix haute : sans code, sans dessin, sans numéros de sources.
    static func spoken(_ raw: String) -> String {
        ChatText.blocks(ClaudeRender.unmarked(raw)).compactMap { block in
            switch block {
            case .heading(_, let text), .paragraph(let text), .item(_, _, let text), .quote(let text): String(ChatText.inline(text).characters)
            default: nil
            }
        }
        .joined(separator: "\n")
    }
}

/// Un schéma, un graphique ou un tableau, à la largeur de l'écran.
struct DrawnBlock: View {
    let block: ClaudeRender.Block

    var body: some View {
        switch block {
        case .visual(let visual, let code): DrawingCard(visual: visual, code: code)
        case .table(let table):
            AnswerTableView(table: table)
                .contextMenu { Button("Copier le tableau", systemImage: "doc.on.doc") { UIPasteboard.general.string = table.plain } }
        case .pending(let text):
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(text).font(.subheadline).foregroundStyle(Nacre.secondary)
            }
        case .prose(let text): Text(text).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        case .code(let code): CodeCard(language: "", code: code)
        }
    }
}

private struct CodeCard: View {
    let language: String
    let code: String
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: language.isEmpty ? "Code" : language).font(.caption.weight(.medium)).foregroundStyle(Nacre.secondary)
                Spacer()
                Button("Copier le code", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = code
                    isCopied = true
                }
                .font(.footnote).foregroundStyle(.white.opacity(0.8)).buttonStyle(IconButton(width: 44, height: 36))
            }
            .padding(.leading, 14)
            .background(.white.opacity(0.05))
            ScrollView(.horizontal, showsIndicators: false) {
                Text(CodePaint.paint(code, language: language)).font(.footnote.monospaced()).lineSpacing(2).textSelection(.enabled).fixedSize().padding(14)
            }
        }
        .card(radius: 16)
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }
}

/// Un schéma ou un graphique : son titre, le dessin, et de quoi l'agrandir ou l'emporter.
private struct DrawingCard: View {
    @Environment(Notebook.self) private var notebook
    let visual: Visual
    let code: String
    @State private var width: CGFloat = 0
    @State private var shown: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: visual.icon).font(.footnote.weight(.semibold)).foregroundStyle(Nacre.secondary)
                Text(visual.title.isEmpty ? visual.kind : visual.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 4)
                Button("Agrandir", systemImage: "arrow.up.left.and.arrow.down.right") { shown = Drawing.file(visual) }
                Menu("Autres actions", systemImage: "ellipsis") {
                    Button("Copier l'image", systemImage: "photo.on.rectangle") {
                        if let image = VisualExport.image(visual) { UIPasteboard.general.image = UIImage(cgImage: image, scale: 2, orientation: .up) }
                    }
                    Button("Garder en post-it", systemImage: "note.text.badge.plus") { _ = notebook.add(text: VisualExport.slide(visual, code)) }
                    Button("Copier le code Mermaid", systemImage: "curlybraces") { UIPasteboard.general.string = code }
                }
            }
            .font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.85)).buttonStyle(IconButton(width: 38, height: 36))
            VisualFigure(visual: visual, width: max(200, width))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width - 28 } action: { width = $0 }
        .card(radius: 18)
        .quickLookPreview($shown)
    }
}

/// Un dessin en fichier image, à montrer en grand ou à partager.
@MainActor enum Drawing {
    static func file(_ visual: Visual) -> URL? {
        guard let image = VisualExport.image(visual), let data = UIImage(cgImage: image).pngData() else { return nil }
        let name = (visual.title.isEmpty ? visual.kind : visual.title).replacing("/", with: "-").replacing(":", with: "-")
        let url = URL.temporaryDirectory.appending(path: name.prefix(60) + ".png")
        do { try data.write(to: url) } catch { return nil }
        return url
    }
}
