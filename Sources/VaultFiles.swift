import Foundation

// Ce que l'iPhone et le Mac s'échangent sur vos bibliothèques. Fichier commun aux deux apps.

/// Une question envoyée au Mac, avec celles qui la précèdent dans la même conversation.
struct VaultRequest: Codable {
    struct Turn: Codable, Equatable {
        var question: String
        var answer: String
    }

    /// Le Mac ne rédige qu'une réponse par numéro : redemander suit son avancée.
    var id: UUID
    var text: String
    /// nil : toutes les bibliothèques.
    var library: UUID?
    var history: [Turn] = []
}

/// Un document d'une bibliothèque.
struct VaultFile: Codable, Hashable, Identifiable {
    enum Kind { case text, pdf, image }

    var library: UUID
    /// Depuis la racine de la bibliothèque : « Clients/Contrat.pdf ».
    var path: String
    var size = 0
    var date: Date?
    /// Extrait qui répond à une recherche, et sa page dans un PDF.
    var excerpt: String?
    var page: Int?

    var id: String { "\(library.uuidString)/\(path)" }
    var fileName: String { (path as NSString).lastPathComponent }
    var name: String { (fileName as NSString).deletingPathExtension }
    /// Dossier du document, vide à la racine.
    var folder: String { (path as NSString).deletingLastPathComponent }
    var isMarkdown: Bool { ["md", "markdown", "mdx"].contains((path as NSString).pathExtension.lowercased()) }

    private static let images: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "gif", "tiff", "tif", "bmp"]
    var kind: Kind {
        let type = (path as NSString).pathExtension.lowercased()
        return type == "pdf" ? .pdf : Self.images.contains(type) ? .image : .text
    }
}

/// Un dossier ouvert : ses sous-dossiers, puis ses documents.
struct VaultFolder: Codable, Equatable {
    struct Child: Codable, Equatable, Identifiable {
        var name: String
        /// Documents qu'il contient, sous-dossiers compris.
        var count: Int
        var id: String { name }
    }

    var folders: [Child] = []
    var files: [VaultFile] = []

    var isEmpty: Bool { folders.isEmpty && files.isEmpty }

    /// Range des chemins relatifs dans le dossier `path` (vide : la racine).
    static func at(_ path: String, of paths: [String], in library: UUID) -> VaultFolder {
        let prefix = path.isEmpty ? "" : path + "/"
        var counts: [String: Int] = [:], result = VaultFolder()
        for file in paths where file.hasPrefix(prefix) {
            let rest = file.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") {
                counts[String(rest[..<slash]), default: 0] += 1
            } else if !rest.isEmpty {
                result.files.append(VaultFile(library: library, path: file))
            }
        }
        result.folders = counts.map { Child(name: $0.key, count: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        result.files.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return result
    }
}

/// Les bibliothèques du Mac, vues de loin : l'iPhone compare avec sa copie et ne demande que ce qui a changé.
struct ShelfCatalog: Codable, Equatable {
    struct Document: Codable, Equatable {
        /// Depuis la racine de la bibliothèque.
        var path: String
        /// Change avec le document.
        var stamp: String
        var passages: Int
    }

    struct Library: Codable, Equatable {
        var id: UUID
        var name: String
        var documents: [Document]
    }

    var libraries: [Library]
    /// Les réponses préparées dans le prompteur.
    var cards: [PrompterCard]
}

/// Les documents dont l'iPhone veut le texte.
struct ShelfOrder: Codable {
    var library: UUID
    var paths: [String]
    /// Au-delà, le Mac refuse : la suite part dans une autre demande.
    static let most = 200
}

/// Un morceau de document, tel que le Mac l'a découpé.
struct ShelfPassage: Codable, Equatable {
    var path: String
    var title: String
    var body: String
    var page: Int
    /// Dossiers, document et titres au-dessus.
    var context: String
}

enum PassageText {
    /// Garde environ 400 caractères de chaque voisin, coupés à une ligne ou à un mot.
    static func join(before: String?, body: String, after: String?, keep: Int = 400) -> String {
        var out = body
        if let before, !before.isEmpty {
            var tail = String(before.suffix(keep))
            if before.count > keep, let cut = tail.firstIndex(where: { $0 == "\n" || $0 == " " }) { tail = "…" + tail[tail.index(after: cut)...] }
            out = tail + "\n\n" + out
        }
        if let after, !after.isEmpty {
            var head = String(after.prefix(keep))
            if after.count > keep, let cut = head.lastIndex(where: { $0 == "\n" || $0 == " " }) { head = head[..<cut] + "…" }
            out += "\n\n" + head
        }
        return out
    }
}
