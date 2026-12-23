import PDFKit
import SwiftUI

/// Un document ouvert : note, PDF ou image.
struct DocumentView: View {
    @Environment(Documents.self) private var documents
    @Environment(Stage.self) private var stage
    let file: VaultFile
    @State private var data: Data?
    @State private var text = ""
    @State private var blocks: [MarkdownBlock] = []
    @State private var problem: String?
    @State private var isOld = false
    /// Seul le texte est là : le Mac est loin, et l'original n'a jamais été ouvert ici.
    @State private var isBare = false
    @State private var linked: VaultFile?
    @State private var linkProblem: String?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Nacre.ink)
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $linked) { DocumentView(file: $0) }
            .toolbar(.hidden, for: .tabBar)
            .toolbar { ToolbarItemGroup(placement: .topBarTrailing) { actions } }
            .alert("Lien", isPresented: Binding { linkProblem != nil } set: { if !$0 { linkProblem = nil } }) { Button("OK") {} } message: { Text(linkProblem ?? "") }
            .task { if data == nil { await load() } }
            .environment(\.openURL, OpenURLAction { url in
                guard let target = MarkdownBlock.target(of: url) else { return .systemAction }
                follow(target)
                return .handled
            })
    }

    @ViewBuilder private var content: some View {
        if let data {
            switch isBare ? .text : file.kind {
            case .pdf: PDFReader(data: data, page: file.page).ignoresSafeArea(edges: .bottom)
            case .image: ZoomableImage(data: data)
            case .text: reader
            }
        } else if let problem {
            ContentUnavailableView {
                Label("Document indisponible", systemImage: "wifi.exclamationmark")
            } description: { Text(problem) } actions: {
                Button("Réessayer") { Task { await load() } }.buttonStyle(.glass)
            }
        } else {
            ProgressView()
        }
    }

    private var reader: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if isBare {
                    Label("Texte gardé sur l'iPhone, sans la mise en page ni les images : le Mac ne répond pas.", systemImage: "text.alignleft").font(.footnote).foregroundStyle(Nacre.amber)
                } else if isOld {
                    Label("Copie de l'iPhone : le Mac ne répond pas.", systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(Nacre.amber)
                }
                if file.isMarkdown || isBare {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in BlockView(block: block, file: file) }
                } else {
                    Text(text).font(.subheadline.monospaced()).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .refreshable { await load() }
    }

    @ViewBuilder private var actions: some View {
        if file.isMarkdown, SlideParser.parse(text).count > 1 {
            Button("Présenter depuis l'iPhone", systemImage: "play.fill") { stage.present(text) }
        }
        if data != nil {
            switch isBare ? .text : file.kind {
            case .text: ShareLink(item: text)
            case .image, .pdf: if let shared { ShareLink(item: shared) }
            }
        }
    }

    /// Une copie à son vrai nom, à partager.
    private var shared: URL? {
        let url = URL.temporaryDirectory.appending(path: file.fileName)
        guard let data, (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    /// La copie de l'iPhone d'abord, puis la version du Mac si elle a changé.
    private func load() async {
        problem = nil
        if data == nil, let kept = documents.kept(file) { await show(kept) }
        do {
            let fresh = try await documents.fetch(file)
            if fresh != data || isBare { await show(fresh) }
            isOld = false
        } catch {
            guard !Task.isCancelled else { return }
            if data == nil, error as? MacClient.Failure != .missing, let text = await documents.text(of: file) {
                return await show(Data(text.utf8), bare: true)
            }
            if isBare, error as? MacClient.Failure != .missing { return }
            if data == nil || error as? MacClient.Failure == .missing {
                data = nil
                problem = error.localizedDescription
            } else {
                isOld = true
                documents.touch(file)
            }
        }
    }

    private func show(_ data: Data, bare: Bool = false) async {
        if file.kind == .text || bare {
            let isMarkdown = file.isMarkdown || bare
            (text, blocks) = await Task.detached {
                let text = String(decoding: data, as: UTF8.self)
                return (text, isMarkdown ? MarkdownBlock.parse(text) : [])
            }.value
        }
        isBare = bare
        self.data = data
    }

    private func follow(_ target: String) {
        // Un titre de la même note : rien à ouvrir.
        guard !target.hasPrefix("#") else { return }
        Task {
            do { linked = try await documents.linked(target, from: file) } catch MacClient.Failure.missing {
                linkProblem = String(localized: "« \(target) » n'est pas dans cette bibliothèque.")
            } catch { linkProblem = error.localizedDescription }
        }
    }
}

/// Un bloc de Markdown, au style de l'app.
private struct BlockView: View {
    let block: MarkdownBlock
    let file: VaultFile

    var body: some View {
        switch block {
        case .heading(let level, let title):
            rich(title).font(level == 1 ? .title.weight(.bold) : level == 2 ? .title2.weight(.bold) : level == 3 ? .title3.weight(.semibold) : .headline)
                .padding(.top, level < 3 ? 10 : 4).accessibilityAddTraits(.isHeader)
        case .paragraph(let text): rich(text).lineSpacing(4)
        case .item(let level, let mark, let done, let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let done {
                    Image(systemName: done ? "checkmark.square.fill" : "square").foregroundStyle(done ? Nacre.glow : Nacre.secondary)
                } else {
                    Text(mark).foregroundStyle(Nacre.secondary).monospacedDigit()
                }
                rich(text).lineSpacing(3).foregroundStyle(done == true ? Nacre.secondary : .white)
            }
            .padding(.leading, CGFloat(level) * 18)
        case .quote(let text):
            rich(text).lineSpacing(3).foregroundStyle(.white.opacity(0.85)).padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(Nacre.glow.opacity(0.7)).frame(width: 3) }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) { Text(code).font(.footnote.monospaced()).textSelection(.enabled).padding(14) }
                .card(radius: 16)
        case .table(let rows): table(rows)
        case .image(let target, let title): NoteImage(target: target, title: title, file: file)
        case .rule: Rectangle().fill(Nacre.edge).frame(height: 1).padding(.vertical, 6)
        }
    }

    private func rich(_ text: String) -> some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            rich(cell).font(.subheadline.weight(index == 0 ? .semibold : .regular)).frame(maxWidth: 220, alignment: .leading)
                        }
                    }
                    if index == 0 { Rectangle().fill(Nacre.edge).frame(height: 1) }
                }
            }
            .padding(14)
        }
        .card(radius: 16)
    }
}

/// Une image citée par une note.
private struct NoteImage: View {
    @Environment(Documents.self) private var documents
    let target: String
    let title: String
    let file: VaultFile
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                // Fond clair : beaucoup de schémas sont dessinés en noir sur transparent.
                Image(uiImage: image).resizable().scaledToFit().background(.white).clipShape(.rect(cornerRadius: 12))
                    .frame(maxWidth: min(image.size.width, 700))
                    .accessibilityLabel(title.isEmpty ? target : title)
            } else if failed {
                Label(title.isEmpty ? (target as NSString).lastPathComponent : title, systemImage: "photo").font(.footnote).foregroundStyle(Nacre.secondary)
            } else {
                RoundedRectangle(cornerRadius: 12).fill(Nacre.card).frame(height: 160).overlay { ProgressView() }
            }
        }
        .task {
            guard image == nil else { return }
            if target.hasPrefix("http") {
                // Une image du Web dirait à son site que la note est lue : on ne la charge pas.
                failed = true
            } else if let data = try? await documents.image(target, in: file) {
                image = UIImage(data: data)
                failed = image == nil
            } else if !Task.isCancelled { failed = true }
        }
    }
}

private struct PDFReader: UIViewRepresentable {
    let data: Data
    let page: Int?

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(Nacre.ink)
        view.document = PDFDocument(data: data)
        if let page, let target = view.document?.page(at: page - 1) { DispatchQueue.main.async { view.go(to: target) } }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct ZoomableImage: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> ImageScrollView { ImageScrollView(UIImage(data: data)) }
    func updateUIView(_ view: ImageScrollView, context: Context) {}
}

private final class ImageScrollView: UIScrollView, UIScrollViewDelegate {
    private let picture: UIImageView

    init(_ image: UIImage?) {
        picture = UIImageView(image: image)
        super.init(frame: .zero)
        picture.backgroundColor = .white
        picture.isAccessibilityElement = true
        delegate = self
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        addSubview(picture)
    }

    required init?(coder: NSCoder) { fatalError() }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    private var fitted = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = picture.image?.size, size.width > 0, size.height > 0, bounds.size != fitted, bounds.width > 0 else { return }
        fitted = bounds.size
        zoomScale = 1
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        picture.frame = CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
        contentSize = picture.frame.size
        maximumZoomScale = max(4, 2 / scale)
        center()
    }

    private func center() {
        contentInset = UIEdgeInsets(top: max(0, (bounds.height - picture.frame.height) / 2), left: max(0, (bounds.width - picture.frame.width) / 2), bottom: 0, right: 0)
    }
}
