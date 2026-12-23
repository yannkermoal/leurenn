import Foundation

/// Idées dictées à Siri ou envoyées par le menu Partager, en attendant leur place dans le carnet.
/// Chacune est un fichier texte, effacé seulement une fois le post-it écrit : rien ne se perd si le dossier du
/// carnet ne répond pas.
struct IdeaInbox: Sendable {
    struct Idea: Equatable, Sendable {
        let url: URL
        let date: Date
        let text: String
    }

    let directory: URL

    /// Boîte commune à l'app et au menu Partager. Nil si l'app a été compilée sans son groupe (`Support/Group.entitlements`).
    static var group: IdeaInbox? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { return nil }
        return IdeaInbox(directory: container.appending(path: "Idées", directoryHint: .isDirectory))
    }

    /// Celle de l'app : Siri marche même sans le groupe.
    static var app: IdeaInbox {
        group ?? IdeaInbox(directory: .applicationSupportDirectory.appending(path: "Idées", directoryHint: .isDirectory))
    }

    func add(_ raw: String, date: Date = .now) throws {
        let text = Self.clean(raw)
        guard !text.isEmpty else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Le nom porte la date, en millisecondes : les idées se rangent dans l'ordre où elles sont venues.
        let name = "\(Int((date.timeIntervalSince1970 * 1000).rounded())) \(UUID().uuidString).txt"
        try Data(text.utf8).write(to: directory.appending(path: name, directoryHint: .notDirectory), options: .atomic)
    }

    /// Idées en attente, de la plus ancienne à la plus récente.
    func waiting() -> [Idea] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            guard url.pathExtension == "txt", let stamp = Double(url.lastPathComponent.prefix { $0.isNumber }),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return Idea(url: url, date: Date(timeIntervalSince1970: stamp / 1000), text: text)
        }
        .sorted { ($0.date, $0.url.lastPathComponent) < ($1.date, $1.url.lastPathComponent) }
    }

    func remove(_ idea: Idea) { try? FileManager.default.removeItem(at: idea.url) }

    /// Assemble ce qu'une app partage (titre, extrait, adresse), sans répéter ce qui est déjà dit.
    static func compose(_ parts: [String]) -> String {
        var kept: [String] = []
        for part in parts.map(clean) where !part.isEmpty && !kept.contains(where: { $0.contains(part) }) { kept.append(part) }
        return kept.joined(separator: "\n")
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
