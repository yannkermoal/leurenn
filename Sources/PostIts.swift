import AppKit
import SwiftUI

/// Un post-it : un fichier Markdown dans le dossier « Post-it ».
final class PostIt: ObservableObject, Identifiable {
    static let colors: [(name: String, key: String, color: Color)] = [
        ("Jaune", "jaune", Color(red: 1.00, green: 0.92, blue: 0.55)),
        ("Rose", "rose", Color(red: 1.00, green: 0.78, blue: 0.84)),
        ("Bleu", "bleu", Color(red: 0.74, green: 0.87, blue: 1.00)),
        ("Vert", "vert", Color(red: 0.76, green: 0.94, blue: 0.76)),
        ("Violet", "violet", Color(red: 0.86, green: 0.80, blue: 1.00)),
    ]

    let url: URL
    var id: URL { url }
    @Published var text: String { didSet { scheduleSave() } }
    @Published var colorIndex: Int { didSet { scheduleSave() } }
    /// Réduit à sa première ligne.
    @Published var collapsed = false { didSet { scheduleSave() } }
    /// Taille et position du post-it déplié.
    var frame: NSRect { didSet { scheduleSave() } }
    private var saveWork: DispatchWorkItem?

    var color: Color { Self.colors[max(0, min(colorIndex, Self.colors.count - 1))].color }

    /// Première ligne du texte, sans la mise en forme Markdown.
    var headline: String {
        let line = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        let cleaned = line.drop { "#-*>[] ".contains($0) }.replacingOccurrences(of: "**", with: "")
        return cleaned.isEmpty ? "Post-it vide" : cleaned
    }

    init(url: URL, text: String, colorIndex: Int, frame: NSRect) {
        self.url = url
        self.text = text
        self.colorIndex = colorIndex
        self.frame = frame
    }

    static func load(_ url: URL) -> PostIt? {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let (meta, body) = NotesStorage.parse(content)
        let colorIndex = colors.firstIndex { $0.key == meta["couleur"] } ?? 0
        var frame = NSRect(x: 200, y: 400, width: 260, height: 230)
        if let numbers = meta["position"]?.split(separator: ",").compactMap({ Double($0.trimmingCharacters(in: .whitespaces)) }),
           numbers.count == 4 {
            frame = NSRect(x: numbers[0], y: numbers[1], width: max(180, numbers[2]), height: max(140, numbers[3]))
        }
        let note = PostIt(url: url, text: body, colorIndex: colorIndex, frame: frame)
        note.collapsed = meta["réduit"] == "oui"
        note.saveWork?.cancel()
        return note
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func save() {
        saveWork?.cancel()
        let f = frame
        let markdown = """
        ---
        couleur: \(Self.colors[colorIndex].key)
        position: \(Int(f.minX)), \(Int(f.minY)), \(Int(f.width)), \(Int(f.height))
        réduit: \(collapsed ? "oui" : "non")
        ---

        \(text)

        """
        NotesStorage.write(markdown, to: url)
    }
}

/// Gère les fenêtres de post-it.
final class PostItController: NSObject, NSWindowDelegate {
    static let shared = PostItController()

    private(set) var notes: [PostIt] = []
    private var windows: [URL: FloatingPanel] = [:]

    var count: Int { notes.count }
    var areVisible: Bool { windows.values.contains { $0.isVisible } }

    /// Lit les post-it du dossier et les affiche si c'était le cas à la dernière ouverture.
    func loadAll() {
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
        NotesStorage.ensureFolders()
        let files = (try? FileManager.default.contentsOfDirectory(at: NotesStorage.postItFolder,
                                                                 includingPropertiesForKeys: [.creationDateKey])) ?? []
        notes = files.filter { $0.pathExtension.lowercased() == "md" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap(PostIt.load)
        if Settings.shared.postItsVisible { notes.forEach(show) }
        notifyChange()
    }

    func newNote() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = NotesStorage.postItFolder.appendingPathComponent("Post-it \(formatter.string(from: Date())).md")
        let mouse = NSEvent.mouseLocation
        let size = NSSize(width: 260, height: 230)
        let frame = NSRect(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width, height: size.height)
        let note = PostIt(url: url, text: "", colorIndex: notes.count % PostIt.colors.count, frame: frame)
        note.save()
        notes.append(note)
        Settings.shared.postItsVisible = true
        show(note)
        windows[url]?.focusFirstTextView()
        notifyChange()
    }

    func toggleAll() { areVisible ? hideAll() : showAll() }

    static let collapsedHeight: CGFloat = 46

    var visibleCount: Int { windows.values.filter(\.isVisible).count }

    /// Réduit un post-it à sa première ligne, ou le déplie (le haut reste en place).
    func setCollapsed(_ note: PostIt, _ collapsed: Bool, animate: Bool = true) {
        note.collapsed = collapsed
        guard let window = windows[note.url] else { return }
        apply(note, to: window, animate: animate)
    }

    private func apply(_ note: PostIt, to window: NSWindow, animate: Bool) {
        let top = window.frame.maxY
        let height = note.collapsed ? Self.collapsedHeight : note.frame.height
        window.minSize = NSSize(width: 180, height: note.collapsed ? Self.collapsedHeight : 140)
        window.maxSize = note.collapsed ? NSSize(width: 2000, height: Self.collapsedHeight)
                                        : NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        window.setFrame(NSRect(x: window.frame.minX, y: top - height, width: window.frame.width, height: height),
                        display: true, animate: animate)
    }

    /// Réduit tous les post-it affichés, ou les déplie tous s'ils sont déjà réduits.
    func toggleCollapseAll() {
        let shown = notes.filter { windows[$0.url]?.isVisible == true }
        let collapse = shown.contains { !$0.collapsed }
        shown.forEach { setCollapsed($0, collapse) }
    }

    /// Aligne les post-it affichés en colonnes, en haut à droite de l'écran (dans leur ordre actuel).
    func alignAll() {
        let shown = notes.compactMap { note -> (PostIt, NSWindow)? in
            guard let w = windows[note.url], w.isVisible else { return nil }
            return (note, w)
        }
        guard !shown.isEmpty, let screen = NSScreen.main?.visibleFrame else { return }
        let ordered = shown.sorted {
            abs($0.1.frame.minX - $1.1.frame.minX) > 40 ? $0.1.frame.minX > $1.1.frame.minX
                                                         : $0.1.frame.maxY > $1.1.frame.maxY
        }
        let margin: CGFloat = 16, gap: CGFloat = 10
        let width = min(300, max(220, ordered.map { $0.1.frame.width }.max() ?? 260))
        var x = screen.maxX - margin - width
        var y = screen.maxY - margin
        for (note, window) in ordered {
            let height = window.frame.height
            if y - height < screen.minY + margin, y < screen.maxY - margin {
                x -= width + gap
                y = screen.maxY - margin
            }
            let frame = NSRect(x: x, y: y - height, width: width, height: height)
            window.setFrame(frame, display: true, animate: true)
            note.frame = NSRect(x: x, y: y - note.frame.height, width: width,
                                height: note.collapsed ? note.frame.height : height)
            y -= height + gap
        }
    }

    func showAll() {
        loadAll()
        notes.forEach(show)
        Settings.shared.postItsVisible = true
        notifyChange()
    }

    func hideAll() {
        windows.values.forEach { $0.orderOut(nil) }
        Settings.shared.postItsVisible = false
        notifyChange()
    }

    func hide(_ note: PostIt) {
        windows[note.url]?.orderOut(nil)
        notifyChange()
    }

    /// Le fichier part dans la Corbeille (récupérable).
    func delete(_ note: PostIt) {
        windows[note.url]?.orderOut(nil)
        windows[note.url] = nil
        notes.removeAll { $0 === note }
        try? FileManager.default.trashItem(at: note.url, resultingItemURL: nil)
        notifyChange()
    }

    private func show(_ note: PostIt) {
        if let window = windows[note.url] {
            window.orderFrontRegardless()
            return
        }
        var frame = note.frame
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }), let main = NSScreen.main {
            frame.origin = NSPoint(x: main.visibleFrame.midX - frame.width / 2, y: main.visibleFrame.midY - frame.height / 2)
        }
        let panel = FloatingPanel(contentRect: frame)
        panel.minSize = NSSize(width: 180, height: 140)
        let hosting = NSHostingView(rootView: PostItView(
            note: note,
            onHide: { [weak self, weak note] in if let note { self?.hide(note) } },
            onDelete: { [weak self, weak note] in if let note { self?.delete(note) } },
            onCollapse: { [weak self, weak note] in if let note { self?.setCollapsed(note, !note.collapsed) } },
            onAlign: { [weak self] in self?.alignAll() }))
        // La fenêtre décide de la taille (réduit ou déplié), pas le contenu SwiftUI.
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(frame, display: false)
        if note.collapsed { apply(note, to: panel, animate: false) }
        panel.delegate = self
        windows[note.url] = panel
        panel.orderFrontRegardless()
    }

    private func note(for window: NSWindow) -> PostIt? {
        guard let url = windows.first(where: { $0.value === window })?.key else { return nil }
        return notes.first { $0.url == url }
    }

    func windowDidMove(_ notification: Notification) { remember(notification) }

    func windowDidResize(_ notification: Notification) { remember(notification) }

    /// Réduit, le post-it garde sa hauteur dépliée ; seul le haut et la largeur suivent la fenêtre.
    private func remember(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let note = note(for: window) else { return }
        if note.collapsed {
            let h = note.frame.height
            note.frame = NSRect(x: window.frame.minX, y: window.frame.maxY - h, width: window.frame.width, height: h)
        } else {
            note.frame = window.frame
        }
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: .drawingStateChanged, object: nil)
    }
}

// MARK: - Vue d'un post-it

struct PostItView: View {
    @ObservedObject var note: PostIt
    let onHide: () -> Void
    let onDelete: () -> Void
    var onCollapse: () -> Void = {}
    var onAlign: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                if note.collapsed {
                    Circle().fill(note.color).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.black.opacity(0.25), lineWidth: 0.5))
                    Text(note.headline)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.black.opacity(0.78))
                        .lineLimit(1)
                } else {
                    colorDots
                }
                Spacer(minLength: 4)
                Button(action: onAlign) { Image(systemName: "rectangle.grid.1x2") }
                    .buttonStyle(.plain)
                    .help("Aligner les post-it en haut à droite de l'écran")
                Button(action: onCollapse) { Image(systemName: note.collapsed ? "chevron.down" : "chevron.up") }
                    .buttonStyle(.plain)
                    .help(note.collapsed ? "Déplier (ou double-clic)" : "Réduire à la première ligne (ou double-clic)")
                if !note.collapsed {
                    Button(action: onDelete) { Image(systemName: "trash") }
                        .buttonStyle(.plain)
                        .help("Supprimer (le fichier va dans la Corbeille)")
                }
                Button(action: onHide) { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .help("Masquer (le post-it reste sauvegardé)")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.45))
            .padding(.horizontal, 12)
            .padding(.top, note.collapsed ? 0 : 10)
            .padding(.bottom, note.collapsed ? 0 : 6)
            .frame(maxWidth: .infinity, maxHeight: note.collapsed ? .infinity : nil)
            .background(WindowDragArea(onDoubleClick: onCollapse))

            if !note.collapsed { editor }
        }
        // Verre teinté de la couleur du post-it ; un voile coloré garde le texte lisible
        // même quand la fenêtre n'est pas active.
        .background(
            RoundedRectangle(cornerRadius: note.collapsed ? 14 : 18, style: .continuous)
                .fill(LinearGradient(colors: [note.color.opacity(0.62), note.color.opacity(0.42)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .modifier(GlassCard(cornerRadius: note.collapsed ? 14 : 18, tint: note.color.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: note.collapsed ? 14 : 18, style: .continuous)
            .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.7), Color.white.opacity(0.15)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: note.collapsed ? 14 : 18, style: .continuous))
        .padding(1)
        // La barre de titre (invisible) du panneau ne doit pas décaler le contenu.
        .ignoresSafeArea()
        .environment(\.colorScheme, .light)
    }

    private var colorDots: some View {
        HStack(spacing: 7) {
                ForEach(PostIt.colors.indices, id: \.self) { i in
                    Button { note.colorIndex = i } label: {
                        Circle()
                            .fill(PostIt.colors[i].color)
                            .overlay(Circle().stroke(Color.black.opacity(note.colorIndex == i ? 0.55 : 0.15),
                                                     lineWidth: note.colorIndex == i ? 1.5 : 0.5))
                            .frame(width: 12, height: 12)
                    }
                    .buttonStyle(.plain)
                    .help(PostIt.colors[i].name)
                }
        }
    }

    private var editor: some View {
            ZStack(alignment: .topLeading) {
                if note.text.isEmpty {
                    Text("Écrivez ici… (Markdown)")
                        .foregroundStyle(Color.black.opacity(0.3))
                        .padding(.horizontal, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $note.text)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .foregroundStyle(Color.black.opacity(0.82))
            }
            .font(.system(size: 14, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
    }
}
