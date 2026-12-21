import AppKit
import SwiftUI

/// Où sont rangés les post-it et les tâches (fichiers Markdown dans un dossier synchronisé).
enum NotesStorage {
    /// Dossier choisi dans les réglages, sinon un dossier cloud trouvé automatiquement.
    static var folder: URL {
        let custom = Settings.shared.notesFolder
        return custom.isEmpty ? defaultFolder : URL(fileURLWithPath: custom)
    }

    static var postItFolder: URL { folder.appendingPathComponent("Post-it", isDirectory: true) }
    static var todoFile: URL { folder.appendingPathComponent("Tâches.md") }

    /// Google Drive (« Mon Drive »), sinon iCloud Drive, sinon Dropbox, sinon Documents.
    static var defaultFolder: URL {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let cloudStorage = home.appendingPathComponent("Library/CloudStorage")
        let entries = ((try? fm.contentsOfDirectory(at: cloudStorage, includingPropertiesForKeys: nil)) ?? [])
            .sorted { !$0.lastPathComponent.contains("%") && $1.lastPathComponent.contains("%") }

        for entry in entries where entry.lastPathComponent.hasPrefix("GoogleDrive") {
            for drive in ["Mon Drive", "My Drive"] {
                let d = entry.appendingPathComponent(drive)
                if fm.fileExists(atPath: d.path) { return d.appendingPathComponent("Touch Present") }
            }
        }
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if fm.fileExists(atPath: iCloud.path) { return iCloud.appendingPathComponent("Touch Present") }
        if let dropbox = entries.first(where: { $0.lastPathComponent.hasPrefix("Dropbox") }) {
            return dropbox.appendingPathComponent("Touch Present")
        }
        return home.appendingPathComponent("Documents/Touch Present")
    }

    /// Nom lisible du service de synchronisation.
    static var cloudName: String {
        let path = folder.path
        if path.contains("/GoogleDrive") { return "Google Drive" }
        if path.contains("com~apple~CloudDocs") { return "iCloud Drive" }
        if path.contains("/Dropbox") { return "Dropbox" }
        if path.contains("/OneDrive") { return "OneDrive" }
        return String(localized: "ce Mac")
    }

    /// Chemin court pour l'affichage (ex. « Google Drive › Touch Present »).
    static var displayPath: String {
        let path = folder.path
        for marker in ["/Mon Drive/", "/My Drive/", "/com~apple~CloudDocs/"] {
            if let range = path.range(of: marker) {
                return cloudName + " › " + path[range.upperBound...].replacingOccurrences(of: "/", with: " › ")
            }
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    /// L'ancienne version rangeait tout dans un dossier « PrésenTouche » : on le renomme.
    static func migrateLegacyFolder() {
        guard Settings.shared.notesFolder.isEmpty else { return }
        let fm = FileManager.default
        let new = defaultFolder
        let old = new.deletingLastPathComponent().appendingPathComponent("Pr\u{00E9}senTouche")
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) {
            try? fm.moveItem(at: old, to: new)
        }
    }

    static func ensureFolders() {
        try? FileManager.default.createDirectory(at: postItFolder, withIntermediateDirectories: true)
    }

    // MARK: Markdown avec en-tête

    /// Sépare l'en-tête (`---` clé: valeur `---`) du texte Markdown.
    static func parse(_ content: String) -> (meta: [String: String], body: String) {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n"),
              let end = normalized.range(of: "\n---", range: normalized.index(normalized.startIndex, offsetBy: 4)..<normalized.endIndex)
        else { return ([:], normalized) }
        let header = normalized[normalized.index(normalized.startIndex, offsetBy: 4)..<end.lowerBound]
        var meta: [String: String] = [:]
        for line in header.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                meta[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        var body = String(normalized[end.upperBound...])
        while body.hasPrefix("\n") { body.removeFirst() }
        while body.hasSuffix("\n") { body.removeLast() }
        return (meta, body)
    }

    static func write(_ text: String, to url: URL) {
        ensureFolders()
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Panneau flottant (post-it, tâches) : reste au-dessus des fenêtres, sur tous les bureaux,
/// et reçoit le clavier sans faire passer Touch Present au premier plan.
final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Place le curseur dans le premier champ de texte du panneau.
    func focusFirstTextView() {
        func find(_ view: NSView) -> NSView? {
            if view is NSTextView || (view is NSTextField && (view as! NSTextField).isEditable) { return view }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        if let content = contentView, let target = find(content) { makeFirstResponder(target) }
    }
}

/// Zone qui permet de déplacer la fenêtre en la faisant glisser (en-tête des post-it et des tâches).
struct WindowDragArea: NSViewRepresentable {
    /// Double-clic sur la zone (réduire un post-it, par exemple).
    var onDoubleClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? DragView)?.onDoubleClick = onDoubleClick }

    private final class DragView: NSView {
        var onDoubleClick: (() -> Void)?
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2, let onDoubleClick {
                onDoubleClick()
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}
