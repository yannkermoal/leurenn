import Foundation
import Observation

/// La copie des bibliothèques du Mac gardée dans l'iPhone. Elle suit le Mac dès qu'il est à portée ; loin de lui, ou
/// Mac éteint, l'iPhone cherche et répond avec elle. Les originaux, eux, restent où ils sont (Google Drive, par exemple).
@MainActor
@Observable
final class Shelf {
    static let shared = Shelf(file: .applicationSupportDirectory.appending(path: "Bibliotheques/index.sqlite"), meaning: AppleMeaning()) {
        PairingStore.load().map(MacClient.init(link:))
    }

    static let key = "keepsLibraries"
    static var isAllowed: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private(set) var held: [ShelfIndex.Held] = []
    /// Réponses préparées dans le prompteur du Mac.
    private(set) var cards: [PrompterCard] = []
    private(set) var size: Int64 = 0
    /// Part déjà reçue, pendant une copie.
    private(set) var progress: Double?
    private(set) var updated: Date?

    var isEmpty: Bool { !held.contains { $0.passages > 0 } }
    var libraries: [VaultLibrary] { held.map(\.library) }

    @ObservationIgnored nonisolated let index: ShelfIndex
    private let client: () -> MacClient?
    private let notes: URL
    private var isWorking = false
    private var again = false
    private var learning: Task<Void, Never>?
    /// Passages demandés à la fois : la liaison reste libre pour la télécommande.
    private static let bite = 300

    private struct Notes: Codable {
        var cards: [PrompterCard]
        var updated: Date?
    }

    init(file: URL, meaning: (any Meaning)?, client: @escaping () -> MacClient?) {
        index = ShelfIndex(file: file, meaning: meaning)
        notes = file.deletingLastPathComponent().appending(path: "notes.json")
        self.client = client
        if let data = try? Data(contentsOf: notes), let saved = try? JSONDecoder().decode(Notes.self, from: data) {
            cards = saved.cards
            updated = saved.updated
        }
    }

    /// Relit ce que l'iPhone a déjà.
    func load() async {
        let held = await index.held(), size = await index.size
        if held != self.held { self.held = held }
        if size != self.size { self.size = size }
    }

    /// Met la copie à jour. Un appel pendant un passage en demande un autre juste après.
    func sync() async {
        await load()
        guard Self.isAllowed, let client = client() else { return }
        guard !isWorking else { again = true; return }
        isWorking = true
        defer {
            isWorking = false
            progress = nil
        }
        repeat {
            again = false
            // Le Mac s'éloigne en cours de route : ce qui est reçu reste, la suite viendra au prochain passage.
            guard let catalog = try? await client.catalog(), (try? await copy(catalog, client)) != nil else { break }
            cards = catalog.cards
            updated = .now
            save()
        } while again
        await load()
        learn()
    }

    private func copy(_ catalog: ShelfCatalog, _ client: MacClient) async throws {
        let missing = await index.missing(from: catalog)
        let total = missing.reduce(0) { $0 + $1.documents.reduce(0) { $0 + $1.passages + 1 } }
        var done = 0
        for (library, documents) in missing {
            for part in Self.parts(documents) {
                if total > Self.bite { progress = Double(done) / Double(total) }
                let passages = try await client.passages(ShelfOrder(library: library, paths: part.map(\.path)))
                guard Self.isAllowed else { throw CancellationError() }
                await index.replace(part, in: library, with: passages)
                done += part.reduce(0) { $0 + $1.passages + 1 }
            }
        }
    }

    /// Range les documents en demandes de taille raisonnable ; un gros document part seul.
    static func parts(_ documents: [ShelfCatalog.Document]) -> [[ShelfCatalog.Document]] {
        var parts: [[ShelfCatalog.Document]] = [], weight = 0
        for document in documents {
            if let last = parts.last, weight + document.passages <= bite, last.count < ShelfOrder.most {
                parts[parts.count - 1].append(document)
                weight += document.passages
            } else {
                parts.append([document])
                weight = document.passages
            }
        }
        return parts
    }

    /// Prépare la recherche par le sens, petit à petit, sans gêner l'écran.
    func learn() {
        guard learning == nil else { return }
        learning = Task(priority: .utility) { [index] in
            while !Task.isCancelled, !ProcessInfo.processInfo.isLowPowerModeEnabled, await index.learn() > 0 { await Task.yield() }
            learning = nil
            await load()
        }
    }

    /// Attend que la recherche par le sens soit prête, pour les essais.
    func learned() async { await learning?.value }

    /// Efface la copie de l'iPhone. Rien ne change sur le Mac.
    func forget() async {
        learning?.cancel()
        await index.forget()
        cards = []
        updated = nil
        save()
        await load()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Notes(cards: cards, updated: updated)) else { return }
        #if os(iOS)
        try? data.write(to: notes, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: notes, options: .atomic)
        #endif
    }
}
