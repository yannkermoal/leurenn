import AppKit
import SwiftUI

/// Un post-it : un fichier Markdown dans le dossier « Post-it ».
final class PostIt: ObservableObject, Identifiable {
    static let colors: [(name: String, key: String, color: Color)] = [
        (String(localized: "Jaune"), "jaune", Color(red: 1.00, green: 0.92, blue: 0.55)),
        (String(localized: "Rose"), "rose", Color(red: 1.00, green: 0.78, blue: 0.84)),
        (String(localized: "Bleu"), "bleu", Color(red: 0.74, green: 0.87, blue: 1.00)),
        (String(localized: "Vert"), "vert", Color(red: 0.76, green: 0.94, blue: 0.76)),
        (String(localized: "Violet"), "violet", Color(red: 0.86, green: 0.80, blue: 1.00)),
    ]

    let url: URL
    var id: URL { url }
    @Published var text: String { didSet { scheduleSave() } }
    @Published var colorIndex: Int { didSet { scheduleSave() } }
    /// Réduit à sa première ligne.
    @Published var collapsed = false { didSet { scheduleSave() } }
    /// Toujours au premier plan, au-dessus des apps et des autres post-it.
    @Published var pinned = false { didSet { scheduleSave() } }
    /// Masqué individuellement (✕) : reste masqué au prochain lancement, jusqu'à « Afficher les post-it ».
    var hidden = false { didSet { if hidden != oldValue { scheduleSave() } } }
    /// Taille et position du post-it déplié.
    var frame: NSRect { didSet { scheduleSave() } }
    private var saveWork: DispatchWorkItem?

    var color: Color { Self.colors[max(0, min(colorIndex, Self.colors.count - 1))].color }

    /// Aucun texte (espaces et retours à la ligne mis à part).
    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Première ligne du texte, sans la mise en forme Markdown.
    var headline: String {
        let cleaned = PostItFile.headline(of: text)
        return cleaned.isEmpty ? String(localized: "Post-it vide") : cleaned
    }

    init(url: URL, text: String, colorIndex: Int, frame: NSRect) {
        self.url = url
        self.text = text
        self.colorIndex = colorIndex
        self.frame = frame
    }

    static func load(_ url: URL) -> PostIt? {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let meta = PostItFile(content: content)
        let colorIndex = colors.firstIndex { $0.key == meta["couleur"] } ?? 0
        var frame = NSRect(x: 200, y: 400, width: 260, height: 230)
        if let numbers = meta["position"]?.split(separator: ",").compactMap({ Double($0.trimmingCharacters(in: .whitespaces)) }),
           numbers.count == 4 {
            frame = NSRect(x: numbers[0], y: numbers[1], width: max(180, numbers[2]), height: max(140, numbers[3]))
        }
        let note = PostIt(url: url, text: meta.text, colorIndex: colorIndex, frame: frame)
        note.collapsed = meta["réduit"] == "oui"
        note.pinned = meta["premier plan"] == "oui"
        note.hidden = meta["masqué"] == "oui"
        note.saveWork?.cancel()
        note.saveWork = nil
        return note
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    var copy: NoteCopy { NoteCopy(text: text, color: Self.colors[colorIndex].key) }

    /// Une modification attend d'être écrite.
    var isWaiting: Bool { saveWork != nil }

    /// Prend le texte et la couleur du fichier, changé par une autre app ou un autre appareil, sans le réécrire.
    func adopt(_ other: PostIt) {
        guard text != other.text || colorIndex != other.colorIndex else { return }
        text = other.text
        colorIndex = other.colorIndex
        saveWork?.cancel()
        saveWork = nil
    }

    /// Enregistre tout de suite une modification en attente (avant de quitter ou de relire le dossier).
    func saveIfNeeded() {
        guard let work = saveWork, !work.isCancelled else { return }
        save()
    }

    func save() {
        saveWork?.cancel()
        saveWork = nil
        let f = frame
        let file = PostItFile(color: Self.colors[colorIndex].key,
                              position: "\(Int(f.minX)), \(Int(f.minY)), \(Int(f.width)), \(Int(f.height))",
                              collapsed: collapsed, pinned: pinned, hidden: hidden, text: text)
        NotesStorage.write(file.content, to: url)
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
        // Les modifications pas encore écrites (position, réduit…) ne doivent pas être perdues.
        saveAll()
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
        NotesStorage.ensureFolders()
        let files = (try? FileManager.default.contentsOfDirectory(at: NotesStorage.postItFolder,
                                                                 includingPropertiesForKeys: [.creationDateKey])) ?? []
        let loaded = files.filter { $0.pathExtension.lowercased() == "md" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap(PostIt.load)
        // Les post-it restés vides ne servent à rien : ils partent à la Corbeille (récupérables).
        for note in loaded where note.isEmpty {
            try? FileManager.default.trashItem(at: note.url, resultingItemURL: nil)
        }
        notes = loaded.filter { !$0.isEmpty }
        notes.filter(opens).forEach(show)
        watcher.watch([NotesStorage.folder.path])
        notifyChange()
    }

    /// Avec le dock, les post-it y sont rangés : seuls ceux épinglés au premier plan restent ouverts.
    private func opens(_ note: PostIt) -> Bool {
        Settings.shared.postItsVisible && !note.hidden && (!Settings.shared.dockEnabled || note.pinned)
    }

    // MARK: Autres appareils

    /// Le dossier synchronisé change (autre Mac, iPhone, éditeur de texte) : post-it et tâches suivent.
    private lazy var watcher = FolderWatcher { [weak self] _ in
        self?.refresh()
        TodoStore.shared.refresh()
    }
    /// Fichiers disparus au dernier passage : certaines apps effacent un fichier avant de le réécrire.
    private var missing: Set<URL> = []

    /// Reprend le dossier sans fermer les post-it ouverts ni toucher à ceux en cours de frappe.
    func refresh() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: NotesStorage.postItFolder, includingPropertiesForKeys: nil) else { return }
        let names = Set(files.filter { $0.pathExtension.lowercased() == "md" }.map(\.lastPathComponent))
        let gone = notes.filter { !names.contains($0.url.lastPathComponent) && !$0.isWaiting }
        for note in gone where missing.contains(note.url) { forget(note) }
        missing = Set(gone.map(\.url)).subtracting(gone.filter { missing.contains($0.url) }.map(\.url))
        if !missing.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refresh() } }
        let known = Dictionary(notes.map { ($0.url.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
        for name in names.sorted() {
            guard let disk = PostIt.load(NotesStorage.postItFolder.appendingPathComponent(name)) else { continue }
            if let note = known[name] {
                if !note.isWaiting { note.adopt(disk) }
            } else if !disk.isEmpty {
                welcome(disk)
            }
        }
        notifyChange()
    }

    /// Un post-it venu d'ailleurs. Pendant une présentation, il attend dans la liste : l'écran appartient au public.
    private func welcome(_ note: PostIt) {
        notes.append(note)
        if opens(note), !SlideShow.shared.isOn, !DemoMode.shared.isOn { show(note) }
    }

    /// Changement fait sur l'iPhone. nil : supprimé, à retrouver dans la Corbeille.
    func receive(_ copy: NoteCopy?, named name: String) {
        let url = NotesStorage.postItFolder.appendingPathComponent(name)
        let note = notes.first { $0.url.lastPathComponent == name }
        guard let copy else {
            if let note { delete(note) }
            return
        }
        let color = PostIt.colors.firstIndex { $0.key == copy.color } ?? 0
        if let note {
            note.text = copy.text
            note.colorIndex = color
            note.save()
        } else {
            // Déjà sur le disque mais pas encore relu : on le relit, l'iPhone recommencera.
            guard !FileManager.default.fileExists(atPath: url.path) else { return refresh() }
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
            let step = CGFloat(notes.count % 8) * 28
            let note = PostIt(url: url, text: copy.text, colorIndex: color,
                              frame: NSRect(x: screen.maxX - 380 - step, y: screen.maxY - 300 - step, width: 280, height: 240))
            note.save()
            welcome(note)
        }
        notifyChange()
    }

    /// Écrit tout de suite les modifications en attente (à la fermeture de l'app).
    func saveAll() { notes.forEach { $0.saveIfNeeded() } }

    /// Nouveau post-it déjà rempli (actions d'une réunion…), affiché sans prendre le clavier.
    @discardableResult
    func addNote(text: String) -> PostIt {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "Post-it \(formatter.string(from: Date()))"
        var url = NotesStorage.postItFolder.appendingPathComponent("\(base).md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) || notes.contains(where: { $0.url == url }) {
            url = NotesStorage.postItFolder.appendingPathComponent("\(base) \(n).md")
            n += 1
        }
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let size = NSSize(width: 300, height: 260)
        let frame = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let note = PostIt(url: url, text: text, colorIndex: notes.count % PostIt.colors.count, frame: frame)
        note.save()
        notes.append(note)
        Settings.shared.postItsVisible = true
        if Settings.shared.dockEnabled {
            openDocked(note, top: visible.maxY - 90)
        } else {
            show(note)
        }
        notifyChange()
        return note
    }

    func newNote() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "Post-it \(formatter.string(from: Date()))"
        var url = NotesStorage.postItFolder.appendingPathComponent("\(base).md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) || notes.contains(where: { $0.url == url }) {
            url = NotesStorage.postItFolder.appendingPathComponent("\(base) \(n).md")
            n += 1
        }
        let mouse = NSEvent.mouseLocation
        let size = NSSize(width: 260, height: 230)
        let frame = NSRect(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width, height: size.height)
        let note = PostIt(url: url, text: "", colorIndex: notes.count % PostIt.colors.count, frame: frame)
        note.save()
        notes.append(note)
        Settings.shared.postItsVisible = true
        if Settings.shared.dockEnabled {
            openDocked(note, top: (NSScreen.main?.visibleFrame.maxY ?? mouse.y) - 90) // il sort du dock
        } else {
            show(note)
        }
        windows[url]?.focusFirstTextView()
        notifyChange()
    }

    func toggleAll() { areVisible ? hideAll() : showAll() }

    func isShown(_ note: PostIt) -> Bool { windows[note.url]?.isVisible ?? false }

    /// Le dock vient d'apparaître : les post-it ouverts (sauf ceux épinglés au premier plan) y sont rangés.
    func tuckIntoDock() {
        for note in notes where !note.pinned { windows[note.url]?.orderOut(nil) }
        notifyChange()
    }

    /// Un post-it ne reste jamais sous le rail du dock : il glisse vers la gauche, avec ceux collés en dessous.
    func avoidDock(_ note: PostIt) {
        let reserved = DockController.shared.reservedWidth
        guard reserved > 0, let window = windows[note.url], window.isVisible,
              let main = NSScreen.main, main.frame.intersects(window.frame) else { return }
        let limit = main.visibleFrame.maxX - reserved
        let overlap = window.frame.maxX - limit
        guard overlap > 0 else { return }
        let frames = currentFrames()
        var changes = [note.url: window.frame.offsetBy(dx: -overlap, dy: 0)]
        for url in Magnet.hangingBelow(note.url, in: frames) where frames[url]!.maxX > limit {
            changes[url] = frames[url]!.offsetBy(dx: -(frames[url]!.maxX - limit), dy: 0)
        }
        move(changes, animate: true)
    }

    /// Clic sur sa pastille dans le dock : il s'ouvre contre le rail, à la hauteur de la pastille
    /// (comme un tiroir), ou se range s'il est déjà ouvert.
    func toggleFromDock(_ note: PostIt, top: CGFloat? = nil) {
        if isShown(note) {
            hide(note)
        } else {
            openDocked(note, top: top ?? NSEvent.mouseLocation.y + 22)
        }
    }

    /// Montre ce post-it, à droite de l'écran.
    func reveal(_ url: URL) {
        guard let note = notes.first(where: { $0.url == url }) else { return }
        openDocked(note, top: (NSScreen.main?.visibleFrame.maxY ?? 800) - 90)
    }

    /// Le post-it ouvert depuis le dock : un seul à la fois, les autres (non épinglés) se rangent.
    private var dockedOpen: URL?

    func openDocked(_ note: PostIt, top: CGFloat) {
        if let previous = dockedOpen, previous != note.url,
           let other = notes.first(where: { $0.url == previous }), !other.pinned, isShown(other) {
            hide(other)
        }
        note.hidden = false
        Settings.shared.postItsVisible = true
        show(note)
        guard let window = windows[note.url], let main = NSScreen.main else { return }
        let visible = main.visibleFrame
        let right = visible.maxX - DockController.shared.reservedWidth
        let size = window.frame.size
        let y = min(max(top - size.height, visible.minY + 8), visible.maxY - size.height)
        window.setFrame(NSRect(x: right - size.width, y: y, width: size.width, height: size.height), display: true)
        window.orderFrontRegardless()
        dockedOpen = note.url
        notifyChange()
    }

    static let collapsedHeight: CGFloat = 46

    var visibleCount: Int { windows.values.filter(\.isVisible).count }

    /// Réduit un post-it à sa première ligne, ou le déplie (le haut reste en place).
    func setCollapsed(_ note: PostIt, _ collapsed: Bool, animate: Bool = true) {
        note.collapsed = collapsed
        guard let window = windows[note.url] else { return }
        apply(note, to: window, animate: animate)
    }

    /// Le haut reste en place ; les post-it collés en dessous remontent ou descendent avec le bas.
    private func apply(_ note: PostIt, to window: NSWindow, animate: Bool) {
        let frames = currentFrames()
        let old = frames[note.url] ?? window.frame
        let height = note.collapsed ? Self.collapsedHeight : note.frame.height
        window.minSize = NSSize(width: 180, height: note.collapsed ? Self.collapsedHeight : 140)
        window.maxSize = note.collapsed ? NSSize(width: 2000, height: Self.collapsedHeight)
                                        : NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let new = NSRect(x: old.minX, y: old.maxY - height, width: old.width, height: height)
        var changes = [note.url: new]
        for url in Magnet.hangingBelow(note.url, in: frames) {
            changes[url] = frames[url]!.offsetBy(dx: 0, dy: new.minY - old.minY)
        }
        move(changes, animate: animate)
    }

    /// Réduit tous les post-it affichés, ou les déplie tous s'ils sont déjà réduits (de haut en bas,
    /// pour que les piles restent collées).
    func toggleCollapseAll() {
        let frames = currentFrames()
        let shown = notes.filter { frames[$0.url] != nil }.sorted { frames[$0.url]!.maxY > frames[$1.url]!.maxY }
        let collapse = shown.contains { !$0.collapsed }
        shown.forEach { setCollapsed($0, collapse) }
    }

    /// Épingle un post-it au premier plan, ou le laisse passer derrière les autres apps.
    func setPinned(_ note: PostIt, _ pinned: Bool) {
        note.pinned = pinned
        guard let window = windows[note.url] else { return }
        window.level = Self.level(pinned)
        window.orderFrontRegardless()
    }

    static func level(_ pinned: Bool) -> NSWindow.Level {
        pinned ? NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) : .normal
    }

    /// Aligne les post-it affichés en colonnes, en haut à droite de l'écran (dans leur ordre actuel).
    func alignAll() {
        let shown = notes.compactMap { note -> (PostIt, NSWindow)? in
            guard let w = windows[note.url], w.isVisible else { return nil }
            return (note, w)
        }
        guard !shown.isEmpty, var screen = NSScreen.main?.visibleFrame else { return }
        screen.size.width -= DockController.shared.reservedWidth // le dock reste dégagé
        let ordered = shown.sorted {
            abs($0.1.frame.minX - $1.1.frame.minX) > 40 ? $0.1.frame.minX > $1.1.frame.minX
                                                         : $0.1.frame.maxY > $1.1.frame.maxY
        }
        let margin: CGFloat = 16, gap = Magnet.gap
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
            window.orderFrontRegardless()
            note.frame = NSRect(x: x, y: y - note.frame.height, width: width,
                                height: note.collapsed ? note.frame.height : height)
            y -= height + gap
        }
    }

    func showAll() {
        loadAll()
        notes.forEach { $0.hidden = false; show($0) }
        Settings.shared.postItsVisible = true
        notifyChange()
    }

    func hideAll() {
        windows.values.forEach { $0.orderOut(nil) }
        Settings.shared.postItsVisible = false
        notifyChange()
    }

    func hide(_ note: PostIt) {
        if note.isEmpty { delete(note); return } // rien à garder
        closeGap(leftBy: note.url)
        note.hidden = true
        windows[note.url]?.orderOut(nil)
        notifyChange()
    }

    /// Le fichier part dans la Corbeille (récupérable).
    func delete(_ note: PostIt) {
        forget(note)
        try? FileManager.default.trashItem(at: note.url, resultingItemURL: nil)
        notifyChange()
    }

    private func forget(_ note: PostIt) {
        closeGap(leftBy: note.url)
        windows[note.url]?.orderOut(nil)
        windows[note.url] = nil
        notes.removeAll { $0 === note }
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
        panel.level = Self.level(note.pinned)
        // Le déplacement passe par l'aimant (barre du haut), pas par le fond de la fenêtre.
        panel.isMovableByWindowBackground = false
        let hosting = NSHostingView(rootView: PostItView(
            note: note,
            onHide: { [weak self, weak note] in if let note { self?.hide(note) } },
            onDelete: { [weak self, weak note] in if let note { self?.delete(note) } },
            onCollapse: { [weak self, weak note] in if let note { self?.setCollapsed(note, !note.collapsed) } },
            onPin: { [weak self, weak note] in if let note { self?.setPinned(note, !note.pinned) } },
            onAlign: { [weak self] in self?.alignAll() },
            onPresent: { [weak note] in if let note { SlideShow.shared.present(note.text) } },
            onSlidesAI: { [weak note] in if let note { SlideAI.generate(from: note) } }))
        // La fenêtre décide de la taille (réduit ou déplié), pas le contenu SwiftUI.
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(frame, display: false)
        // Enregistrée avant d'appliquer l'état réduit : sinon le redimensionnement est ignoré
        // et le post-it réduit rouvre à sa taille dépliée.
        windows[note.url] = panel
        if note.collapsed { apply(note, to: panel, animate: false) }
        panel.delegate = self
        panel.orderFrontRegardless()
        avoidDock(note)
    }

    private func note(for window: NSWindow) -> PostIt? {
        guard let url = windows.first(where: { $0.value === window })?.key else { return nil }
        return notes.first { $0.url == url }
    }

    func windowDidMove(_ notification: Notification) { remember(notification) }

    func windowDidResize(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window.inLiveResize, let start = liveResize,
           let url = windows.first(where: { $0.value === window })?.key, let old = start[url] {
            let new = window.frame
            for below in Magnet.hangingBelow(url, in: start) {
                windows[below]?.setFrameOrigin(start[below]!.offsetBy(dx: 0, dy: new.minY - old.minY).origin)
            }
            for side in Magnet.besideRight(url, in: start) {
                windows[side]?.setFrameOrigin(start[side]!.offsetBy(dx: new.maxX - old.maxX, dy: new.maxY - old.maxY).origin)
            }
        }
        remember(notification)
    }

    private var liveResize: [URL: NSRect]?
    func windowWillStartLiveResize(_ notification: Notification) { liveResize = currentFrames() }
    func windowDidEndLiveResize(_ notification: Notification) { liveResize = nil }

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

    // MARK: Aimant

    /// Cadres des post-it affichés (ou leur destination s'ils sont en train de glisser).
    private var targets: [URL: NSRect] = [:]

    private func currentFrames() -> [URL: NSRect] {
        var frames: [URL: NSRect] = [:]
        for (url, window) in windows where window.isVisible { frames[url] = targets[url] ?? window.frame }
        return frames
    }

    private func move(_ changes: [URL: NSRect], animate: Bool) {
        let changes = changes.filter { windows[$0.key] != nil }
        guard !changes.isEmpty else { return }
        guard animate else {
            changes.forEach { windows[$0.key]?.setFrame($0.value, display: true) }
            return
        }
        changes.forEach { targets[$0.key] = $0.value }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            changes.forEach { windows[$0.key]?.animator().setFrame($0.value, display: true) }
        }, completionHandler: { [weak self] in
            for (url, frame) in changes where self?.targets[url] == frame { self?.targets[url] = nil }
        })
    }

    /// Un post-it quitte sa pile : ceux qui pendaient en dessous remontent à sa place.
    private func closeGap(leftBy url: URL) {
        let frames = currentFrames()
        guard let old = frames[url] else { return }
        var changes: [URL: NSRect] = [:]
        for below in Magnet.hangingBelow(url, in: frames) {
            changes[below] = frames[below]!.offsetBy(dx: 0, dy: old.height + Magnet.gap)
        }
        move(changes, animate: true)
    }

    private struct Drag {
        let url: URL
        let start: NSRect
        /// Post-it collés qui suivent (en dessous et à droite), avec leur cadre de départ.
        var followers: [URL: NSRect]
        let alone: Bool
        var moved = false
        var snap: Magnet.Snap?
    }
    private var drag: Drag?

    /// Début d'un glissement par la barre du haut. ⌥ : détacher ce post-it seul de sa pile.
    func beginDrag(_ window: NSWindow, alone: Bool) {
        guard let url = windows.first(where: { $0.value === window })?.key else { return }
        let frames = currentFrames()
        var followers: [URL: NSRect] = [:]
        if !alone { for f in Magnet.attached(to: url, in: frames) { followers[f] = frames[f] } }
        drag = Drag(url: url, start: frames[url] ?? window.frame, followers: followers, alone: alone)
        followers.keys.forEach { windows[$0]?.orderFrontRegardless() }
        window.orderFrontRegardless()
    }

    /// Glissement : le post-it (et sa pile) suit la souris et s'aimante près d'un autre post-it
    /// ou d'un bord de l'écran. ⌘ : déplacer librement.
    func drag(_ window: NSWindow, by delta: NSPoint, free: Bool) {
        guard var d = drag, windows[d.url] === window else { return }
        if !d.moved {
            guard abs(delta.x) + abs(delta.y) > 3 else { return }
            d.moved = true
            if d.alone { closeGap(leftBy: d.url) }
        }
        var origin = NSPoint(x: d.start.minX + delta.x, y: d.start.minY + delta.y)
        var snap: Magnet.Snap?
        if !free {
            var others = currentFrames()
            others[d.url] = nil
            d.followers.keys.forEach { others[$0] = nil }
            let mouseScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            var screen = mouseScreen?.visibleFrame
            // Bord droit de l'écran principal : l'aimant s'arrête avant le dock.
            if mouseScreen == NSScreen.main { screen?.size.width -= DockController.shared.reservedWidth }
            if let found = Magnet.snap(NSRect(origin: origin, size: d.start.size), to: others, screen: screen) {
                snap = found
                origin = found.origin
            }
        }
        if snap != nil, snap != d.snap {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        d.snap = snap
        drag = d
        let offset = NSPoint(x: origin.x - d.start.minX, y: origin.y - d.start.minY)
        window.setFrameOrigin(origin)
        for (url, frame) in d.followers {
            windows[url]?.setFrameOrigin(NSPoint(x: frame.minX + offset.x, y: frame.minY + offset.y))
        }
    }

    /// Fin du glissement : collé sous un post-it, il prend sa largeur et pousse vers le bas ceux qui y pendaient.
    func endDrag(_ window: NSWindow) {
        guard let d = drag, windows[d.url] === window else { return }
        drag = nil
        if d.moved, d.snap?.target == nil, let note = notes.first(where: { $0.url == d.url }) {
            avoidDock(note)
        }
        guard d.moved, let snap = d.snap, let target = snap.target else { return }
        var frames = currentFrames()
        guard let anchor = frames[target], var mine = frames[d.url] else { return }
        let group = Set(d.followers.keys).union([d.url])
        var changes: [URL: NSRect] = [:]
        if snap.kind == .below || snap.kind == .above {
            // Largeur de la pile ; les post-it de dessous de ma propre pile suivent.
            if abs(mine.width - anchor.width) > 1 {
                let dx = anchor.width - mine.width
                mine = NSRect(x: mine.minX, y: mine.minY, width: anchor.width, height: mine.height)
                changes[d.url] = mine
                for side in Magnet.besideRight(d.url, in: frames) { changes[side] = frames[side]!.offsetBy(dx: dx, dy: 0) }
                frames.merge(changes) { $1 }
            }
        }
        if snap.kind == .below {
            // Ceux qui pendaient sous la cible descendent sous ma pile.
            let bottom = group.compactMap { frames[$0] }.filter { abs($0.minX - mine.minX) <= Magnet.tolerance }
                .map(\.minY).min() ?? mine.minY
            let hanging = Magnet.hangingBelow(target, in: frames).filter { !group.contains($0) }
            if let top = hanging.compactMap({ frames[$0]?.maxY }).max() {
                let dy = (bottom - Magnet.gap) - top
                for url in hanging { changes[url] = frames[url]!.offsetBy(dx: 0, dy: dy) }
            }
        }
        move(changes, animate: true)
    }
}

/// Géométrie de l'aimant : quels post-it sont collés, et où s'aimanter.
enum Magnet {
    static let gap: CGFloat = 8
    static let tolerance: CGFloat = 3
    static let reach: CGFloat = 26

    enum Kind { case below, above, right, left, edge }

    struct Snap: Equatable {
        let origin: NSPoint
        let kind: Kind
        let target: URL?
    }

    private static func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= tolerance }

    /// Post-it collés directement sous `url` (même bord gauche).
    static func directlyBelow(_ url: URL, in frames: [URL: NSRect]) -> [URL] {
        guard let a = frames[url] else { return [] }
        return frames.filter { $0.key != url && near($0.value.maxY, a.minY - gap) && near($0.value.minX, a.minX) }.map(\.key)
    }

    /// Post-it collés directement à droite de `url` (même haut).
    static func besideRight(_ url: URL, in frames: [URL: NSRect]) -> [URL] {
        guard let a = frames[url] else { return [] }
        return frames.filter { $0.key != url && near($0.value.minX, a.maxX + gap) && near($0.value.maxY, a.maxY) }.map(\.key)
    }

    /// Tout ce qui est collé à `url`, en dessous et à droite, de proche en proche.
    static func attached(to url: URL, in frames: [URL: NSRect]) -> Set<URL> {
        var found: Set<URL> = [], queue = [url]
        while let next = queue.popLast() {
            for u in directlyBelow(next, in: frames) + besideRight(next, in: frames) where u != url && !found.contains(u) {
                found.insert(u)
                queue.append(u)
            }
        }
        return found
    }

    /// Ce qui pend sous `url` (et ce qui y est collé) : bouge quand son bas bouge.
    static func hangingBelow(_ url: URL, in frames: [URL: NSRect]) -> Set<URL> {
        var result: Set<URL> = []
        for root in directlyBelow(url, in: frames) {
            result.insert(root)
            result.formUnion(attached(to: root, in: frames))
        }
        result.remove(url)
        return result
    }

    /// Position aimantée la plus proche pour un post-it de cadre `f`, ou nil s'il n'y a rien à portée.
    static func snap(_ f: NSRect, to others: [URL: NSRect], screen: NSRect?) -> Snap? {
        var best: (distance: CGFloat, snap: Snap)?
        func consider(_ origin: NSPoint, _ kind: Kind, _ target: URL?) {
            let distance = hypot(origin.x - f.minX, origin.y - f.minY)
            guard distance <= reach, distance < (best?.distance ?? .infinity) else { return }
            best = (distance, Snap(origin: origin, kind: kind, target: target))
        }
        for (url, o) in others {
            // Dessous : mon haut contre son bas. Une cible qui a déjà quelqu'un au-dessus reste valable :
            // je m'insère et la suite descend.
            consider(NSPoint(x: o.minX, y: o.minY - gap - f.height), .below, url)
            // Dessus, seulement si personne n'y est déjà (sinon c'est « sous » celui du dessus).
            if !others.contains(where: { near($0.value.minY - gap, o.maxY) && near($0.value.minX, o.minX) }) {
                consider(NSPoint(x: o.minX, y: o.maxY + gap), .above, url)
            }
            consider(NSPoint(x: o.maxX + gap, y: o.maxY - f.height), .right, url)
            consider(NSPoint(x: o.minX - gap - f.width, y: o.maxY - f.height), .left, url)
        }
        if let best { return best.snap }
        guard let screen else { return nil }
        let margin: CGFloat = 12
        var origin = f.origin, snapped = false
        for x in [screen.minX + margin, screen.maxX - margin - f.width] where abs(f.minX - x) <= reach {
            origin.x = x; snapped = true
        }
        for y in [screen.minY + margin, screen.maxY - margin - f.height] where abs(f.minY - y) <= reach {
            origin.y = y; snapped = true
        }
        return snapped ? Snap(origin: origin, kind: .edge, target: nil) : nil
    }
}

// MARK: - Vue d'un post-it

struct PostItView: View {
    @ObservedObject var note: PostIt
    let onHide: () -> Void
    let onDelete: () -> Void
    var onCollapse: () -> Void = {}
    var onPin: () -> Void = {}
    var onAlign: () -> Void = {}
    var onPresent: () -> Void = {}
    var onSlidesAI: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                if note.collapsed {
                    Circle().fill(note.color).frame(width: 10, height: 10)
                        .shadow(color: note.color, radius: 5)
                    Text(note.headline)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                } else {
                    colorDots
                }
                Spacer(minLength: 4)
                if !note.collapsed {
                    Button(action: onSlidesAI) { Image(systemName: "sparkles") }
                        .buttonStyle(.plain)
                        .named("Transformer en diaporama avec l'IA (Claude ou Gemini) : un nouveau post-it, prêt à présenter")
                    Button(action: onPresent) { Image(systemName: "play.rectangle") }
                        .buttonStyle(.plain)
                        .named("Présenter en diaporama plein écran (une diapo par titre # ou ##, ou par ligne ---)")
                }
                Button(action: onPin) {
                    Image(systemName: note.pinned ? "pin.fill" : "pin")
                        .foregroundStyle(note.pinned ? Color.white.opacity(0.75) : Color.white.opacity(0.45))
                }
                .buttonStyle(.plain)
                .named(note.pinned ? String(localized: "Au premier plan : cliquez pour le laisser passer derrière les apps")
                                  : String(localized: "Garder au premier plan, au-dessus des apps"))
                Button(action: onAlign) { Image(systemName: "rectangle.grid.1x2") }
                    .buttonStyle(.plain)
                    .named("Aligner les post-it en haut à droite de l'écran")
                Button(action: onCollapse) { Image(systemName: note.collapsed ? "chevron.down" : "chevron.up") }
                    .buttonStyle(.plain)
                    .named(note.collapsed ? String(localized: "Déplier (ou double-clic)") : String(localized: "Réduire à la première ligne (ou double-clic)"))
                if !note.collapsed {
                    Button(action: onDelete) { Image(systemName: "trash") }
                        .buttonStyle(.plain)
                        .named("Supprimer (le fichier va dans la Corbeille)")
                }
                Button(action: onHide) { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .named("Masquer (le post-it reste sauvegardé)")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.55))
            .padding(.horizontal, note.collapsed ? 16 : 14)
            .padding(.top, note.collapsed ? 0 : 10)
            .padding(.bottom, note.collapsed ? 0 : 6)
            .frame(maxWidth: .infinity, maxHeight: note.collapsed ? .infinity : nil)
            .background(PostItDragArea(onDoubleClick: onCollapse))

            if !note.collapsed {
                editor
                PostItTasks(note: note)
            }
        }
        // Style Nacre noire : verre fumé teinté de la couleur du post-it. Le voile coloré garde
        // la couleur reconnaissable même quand la fenêtre n'est pas active.
        // Une bande de couleur franche en haut garde chaque post-it reconnaissable d'un coup d'œil.
        .overlay(alignment: .top) {
            if !note.collapsed {
                Rectangle().fill(note.color).frame(height: 4)
                    .shadow(color: note.color.opacity(0.8), radius: 6)
                    .allowsHitTesting(false)
            }
        }
        .background(shape.fill(LinearGradient(colors: [note.color.opacity(0.52), note.color.opacity(0.30)],
                                              startPoint: .top, endPoint: .bottom)))
        .background(shape.fill(Nacre.smokeFillColor))
        .modifier(GlassCard(cornerRadius: radius, tint: note.color.opacity(0.35)))
        .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [Color.white.opacity(0.22), .clear],
                                                            startPoint: .top, endPoint: .center), lineWidth: 1)
            .allowsHitTesting(false))
        .clipShape(shape)
        .padding(1)
        // La barre de titre (invisible) du panneau ne doit pas décaler le contenu.
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    /// Réduit : une capsule ; déplié : un galet très arrondi.
    private var radius: CGFloat { note.collapsed ? (PostItController.collapsedHeight - 2) / 2 : 26 }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    private var colorDots: some View {
        HStack(spacing: 7) {
                ForEach(PostIt.colors.indices, id: \.self) { i in
                    Button { note.colorIndex = i } label: {
                        Circle()
                            .fill(PostIt.colors[i].color)
                            .overlay(Circle().stroke(Color.white.opacity(note.colorIndex == i ? 0.55 : 0.15),
                                                     lineWidth: note.colorIndex == i ? 1.5 : 0.5))
                            .frame(width: 12, height: 12)
                    }
                    .buttonStyle(.plain)
                    .named(PostIt.colors[i].name)
                }
        }
    }

    private var editor: some View {
            ZStack(alignment: .topLeading) {
                if note.text.isEmpty {
                    Text("Écrivez ici… (Markdown)")
                        .foregroundStyle(Color.white.opacity(0.3))
                        .padding(.horizontal, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $note.text)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .foregroundStyle(Color.white.opacity(0.92))
            }
            .font(.system(size: 14, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
    }
}

/// Les cases à cocher d'un post-it qui manquent à la liste de tâches, à y mettre d'un clic.
private struct PostItTasks: View {
    @ObservedObject var note: PostIt
    @ObservedObject private var store = TodoStore.shared

    var body: some View {
        let missing = store.missing(from: note.text)
        if !missing.isEmpty {
            Button { store.announce(store.add(lines: missing, tag: ProjectLinks.project(citedBy: note.headline)?.tag)) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "checklist")
                    Text(missing.count == 1 ? String(localized: "Ajouter 1 case à mes tâches") : String(localized: "Ajouter \(missing.count) cases à mes tâches"))
                    Spacer(minLength: 0)
                    Image(systemName: "plus")
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.8))
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12).padding(.bottom, 12)
        }
    }
}

/// Barre du haut d'un post-it : glisser pour déplacer (avec l'aimant), double-clic pour réduire.
/// ⌥ en glissant : détacher ce post-it de sa pile ; ⌘ : sans aimant.
struct PostItDragArea: NSViewRepresentable {
    var onDoubleClick: () -> Void

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? DragView)?.onDoubleClick = onDoubleClick }

    private final class DragView: NSView {
        var onDoubleClick: (() -> Void)?
        private var start: NSPoint?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            guard let window else { return }
            start = NSEvent.mouseLocation
            PostItController.shared.beginDrag(window, alone: event.modifierFlags.contains(.option))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let window else { return }
            let p = NSEvent.mouseLocation
            PostItController.shared.drag(window, by: NSPoint(x: p.x - start.x, y: p.y - start.y),
                                         free: event.modifierFlags.contains(.command))
        }

        override func mouseUp(with event: NSEvent) {
            if start != nil, let window { PostItController.shared.endDrag(window) }
            start = nil
        }
    }
}

// MARK: - Mode Démo

extension PostItController {
    /// Range les post-it visibles sans toucher à leur état enregistré ; rend la liste pour les remettre.
    func suspendForDemo() -> [URL] {
        let shown = windows.filter { $0.value.isVisible }.map(\.key)
        shown.forEach { windows[$0]?.orderOut(nil) }
        return shown
    }

    func resumeAfterDemo(_ shown: [URL]) {
        shown.forEach { windows[$0]?.orderFront(nil) }
    }
}
