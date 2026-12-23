import CryptoKit
import Foundation
import Observation

/// Les documents de vos bibliothèques, lus sur l'iPhone. Loin du Mac, restent ceux déjà ouverts, tels quels, et le texte
/// de tous les autres, dans la copie des bibliothèques.
@MainActor
@Observable
final class Documents {
    static let shared = Documents(folder: .applicationSupportDirectory.appending(path: "Documents"), shelf: .shared) {
        PairingStore.load().map(MacClient.init(link:))
    }

    /// Un document gardé sur l'iPhone, le dernier ouvert en tête.
    struct Kept: Codable, Equatable, Identifiable {
        var file: VaultFile
        var size: Int
        var id: String { file.id }
    }

    private(set) var recents: [Kept] = []

    private let folder: URL
    private let client: () -> MacClient?
    private let room: Int
    private let shelf: Shelf?
    private static let most = 60
    private var index: URL { folder.appending(path: "index.json") }

    /// `room` : octets gardés au plus ; les documents ouverts il y a le plus longtemps laissent leur place.
    init(folder: URL, room: Int = 200_000_000, shelf: Shelf? = nil, client: @escaping () -> MacClient?) {
        self.folder = folder
        self.client = client
        self.room = room
        self.shelf = shelf
        if let data = try? Data(contentsOf: index) { recents = (try? JSONDecoder().decode([Kept].self, from: data)) ?? [] }
    }

    /// Loin du Mac, la copie de l'iPhone répond à sa place.
    private func far<T>(_ near: () async throws -> T, _ copy: (ShelfIndex) async -> T?) async throws -> T {
        do { return try await near() } catch {
            guard [.unreachable, .expired].contains(error as? MacClient.Failure), let shelf, let found = await copy(shelf.index) else { throw error }
            return found
        }
    }

    func folder(_ path: String, in library: UUID) async throws -> VaultFolder {
        try await far { try await mac().folder(path, in: library) } _: {
            let paths = await $0.paths(library)
            return paths.isEmpty ? nil : VaultFolder.at(path, of: paths, in: library)
        }
    }

    func search(_ text: String, in library: UUID?) async throws -> [VaultFile] {
        try await far { try await mac().search(text, in: library) } _: { index in
            let held = await index.held().map(\.library.id).filter { library == nil || $0 == library }
            guard !held.isEmpty else { return nil }
            return await index.files(about: text, in: held)
        }
    }

    func linked(_ target: String, from file: VaultFile) async throws -> VaultFile {
        try await far { try await mac().linked(target, from: file) } _: { await $0.linked(target, from: file) }
    }

    /// Le texte du document, sans sa mise en page : quand le Mac est loin et que l'original n'est pas sur l'iPhone.
    func text(of file: VaultFile) async -> String? { await shelf?.index.text(of: file) }

    func image(_ target: String, in file: VaultFile) async throws -> Data { try await mac().document(file, image: target) }

    private func mac() throws -> MacClient {
        guard let client = client() else { throw MacClient.Failure.unreachable }
        return client
    }

    /// La copie de l'iPhone, tout de suite.
    func kept(_ file: VaultFile) -> Data? { try? Data(contentsOf: url(file)) }

    /// La version du Mac, gardée ensuite sur l'iPhone.
    func fetch(_ file: VaultFile) async throws -> Data {
        do {
            let data = try await mac().document(file)
            keep(data, for: file)
            return data
        } catch MacClient.Failure.missing {
            // Effacé sur le Mac, ou bibliothèque retirée : la copie part aussi.
            forget(file)
            throw MacClient.Failure.missing
        }
    }

    private func keep(_ data: Data, for file: VaultFile) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? data.write(to: url(file), options: Self.protection)) != nil else { return }
        var plain = file
        plain.excerpt = nil
        plain.page = nil
        recents.removeAll { $0.id == file.id }
        recents.insert(Kept(file: plain, size: data.count), at: 0)
        var used = 0
        let cut = recents.firstIndex { used += $0.size; return used > room } ?? recents.count
        for old in recents.dropFirst(max(1, min(cut, Self.most))) { try? FileManager.default.removeItem(at: url(old.file)) }
        recents = Array(recents.prefix(max(1, min(cut, Self.most))))
        save()
    }

    /// Le document vient d'être rouvert depuis sa copie.
    func touch(_ file: VaultFile) {
        guard let place = recents.firstIndex(where: { $0.id == file.id }), place > 0 else { return }
        recents.insert(recents.remove(at: place), at: 0)
        save()
    }

    func forget(_ file: VaultFile) {
        try? FileManager.default.removeItem(at: url(file))
        recents.removeAll { $0.id == file.id }
        save()
    }

    func forgetAll() {
        recents.forEach { try? FileManager.default.removeItem(at: url($0.file)) }
        recents = []
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(recents).write(to: index, options: Self.protection)
        // Des copies : elles n'ont pas à remplir la sauvegarde iCloud.
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// Un nom sans rapport avec le document.
    private func url(_ file: VaultFile) -> URL {
        folder.appending(path: SHA256.hash(data: Data(file.id.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    #if os(iOS)
    private static let protection: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    #else
    private static let protection: Data.WritingOptions = .atomic
    #endif
}

extension MacClient.Failure: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "Votre Mac ne répond pas. Est-il allumé, sur le même Wi-Fi ou sur Tailscale, avec Leurenn ouvert ?")
        case .expired: String(localized: "La télécommande a été relancée sur le Mac : son QR code a changé.")
        case .missing: String(localized: "Ce document n'est plus dans vos bibliothèques.")
        case .tooLarge: String(localized: "Ce document est trop lourd pour l'iPhone. Ouvrez-le sur le Mac.")
        }
    }
}
