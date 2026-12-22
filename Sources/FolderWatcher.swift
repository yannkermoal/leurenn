import CoreServices
import Foundation

/// Prévient quand quelque chose bouge dans des dossiers (FSEvents) : rien n'est lu tant que rien ne change.
final class FolderWatcher {
    struct Change {
        let path: String
        let flags: Int
    }

    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "io.github.touchpresent.folders", qos: .utility)
    private let onChange: ([Change]) -> Void
    private(set) var paths: [String] = []

    /// `onChange` est appelé sur le fil principal.
    init(onChange: @escaping ([Change]) -> Void) { self.onChange = onChange }

    deinit { stop() }

    /// Remplace les dossiers surveillés.
    func watch(_ new: [String], restart: Bool = false) {
        let new = Array(Set(new)).sorted()
        guard new != paths || restart else { return }
        stop()
        paths = new
        guard !new.isEmpty else { return }
        // La boîte vit aussi longtemps que le flux : un appel déjà parti ne trouve jamais un objet détruit.
        let box = Unmanaged.passRetained(Box(self))
        var context = FSEventStreamContext(version: 0, info: box.toOpaque(), retain: nil,
                                           release: { info in info.map { Unmanaged<Box>.fromOpaque($0).release() } }, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(nil, { _, info, _, paths, flags, _ in
            guard let info, let list = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            let changes = list.enumerated().map { Change(path: $0.element, flags: Int(flags[$0.offset])) }
            let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { box.watcher?.onChange(changes) }
        }, &context, new as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, FSEventStreamCreateFlags(flags)) else {
            box.release()
            return
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        paths = []
    }

    private final class Box {
        weak var watcher: FolderWatcher?
        init(_ watcher: FolderWatcher) { self.watcher = watcher }
    }

    // MARK: Tri

    /// Ce changement peut-il modifier l'index d'une bibliothèque rangée dans `root` ? Un fichier d'un autre type, un
    /// dossier ignoré ou une simple étiquette du Finder ne comptent pas.
    static func concerns(_ change: Change, root: String, extensions: Set<String>, skipped: Set<String>) -> Bool {
        // Trop de changements à la fois, ou dossier déplacé : on relit la liste des fichiers.
        let whole = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
            | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount
        let path = change.path.lowercased(), base = resolved(root).lowercased()
        let inside = path == base || path.hasPrefix(base == "/" ? base : base + "/")
        if change.flags & whole != 0 { return inside || base.hasPrefix(path) }
        guard inside else { return false }
        let content = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
            | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified
        guard change.flags & content != 0 else { return false }
        let parts = change.path.dropFirst(base.count).split(separator: "/").map(String.init)
        guard !parts.contains(where: { $0.hasPrefix(".") || skipped.contains($0) }) else { return false }
        if change.flags & kFSEventStreamEventFlagItemIsDir != 0 {
            return change.flags & (kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed) != 0
        }
        return extensions.contains((change.path as NSString).pathExtension.lowercased())
    }

    /// Le vrai chemin, celui que donne FSEvents (`/tmp` est un raccourci vers `/private/tmp`).
    static func resolved(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }
}
