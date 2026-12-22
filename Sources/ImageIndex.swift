import AppKit
import ImageIO
import SwiftUI
import Vision

/// Images des bibliothèques : le texte qu'on y lit (reconnu sur ce Mac), leur nom et leur dossier les rendent
/// cherchables ; une note Markdown qui affiche une image la fait apparaître avec le passage trouvé.
enum ImageText {
    /// Texte de l'image, en français et en anglais, ligne par ligne.
    static func recognize(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["fr-FR", "en-US"]
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.map(latinized).joined(separator: "\n")
    }

    /// Lettres cyrilliques et grecques que la reconnaissance met parfois à la place de leurs sosies latins.
    private static let lookalikes: [Character: Character] = [
        "А": "A", "В": "B", "Е": "E", "К": "K", "М": "M", "Н": "H", "О": "O", "Р": "P", "С": "C", "Т": "T", "Х": "X", "У": "Y",
        "І": "I", "Ј": "J", "Ѕ": "S", "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "і": "i", "ј": "j", "ѕ": "s",
        "Α": "A", "Β": "B", "Ε": "E", "Ζ": "Z", "Η": "H", "Ι": "I", "Κ": "K", "Μ": "M", "Ν": "N", "Ο": "O", "Ρ": "P", "Τ": "T",
        "Υ": "Y", "Χ": "X", "ο": "o",
    ]

    /// « АРІ » lu en cyrillique redevient « API ». Un mot n'est corrigé que si toutes ses lettres sont latines
    /// après remplacement : un vrai mot russe ou grec, qui a d'autres lettres, reste tel quel.
    static func latinized(_ line: String) -> String {
        guard line.unicodeScalars.contains(where: { (0x0370...0x03FF).contains($0.value) || (0x0400...0x04FF).contains($0.value) }) else { return line }
        return line.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let mapped = String(word.map { lookalikes[$0] ?? $0 })
            let stillForeign = mapped.unicodeScalars.contains { (0x0370...0x03FF).contains($0.value) || (0x0400...0x04FF).contains($0.value) }
            return stillForeign ? String(word) : mapped
        }.joined(separator: " ")
    }

    /// L'image, réduite à `side` pixels au plus (une photo de 40 Mpx n'a pas à être lue en entier).
    static func load(_ url: URL, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func pixelSize(_ url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: width, height: height)
    }

    /// Pictogrammes et bandeaux : trop petits pour être un schéma ou une capture.
    static func worthIndexing(_ size: CGSize) -> Bool {
        min(size.width, size.height) >= 120 && max(size.width, size.height) >= 300
    }

    /// « archi-crm_v2 » → « Archi crm v2 », « archiCRM » → « Archi CRM » : les mots du nom deviennent cherchables.
    static func prettyName(_ name: String) -> String {
        var t = name.replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1 $2", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[-_.]+"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    /// Dossiers entre la racine de la bibliothèque et le fichier (« CRM › Architecture »).
    static func folderTrail(_ url: URL, root: URL?) -> String {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        guard let root = root?.standardizedFileURL else { return folder.lastPathComponent }
        let base = root.pathComponents, parts = folder.pathComponents
        guard parts.count > base.count, Array(parts.prefix(base.count)) == base else { return root.lastPathComponent }
        return parts.dropFirst(base.count).joined(separator: " › ")
    }
}

/// Images qu'une note affiche : `![texte](chemin.png)`, `![[fichier.png]]` ou `<img src="…">`.
enum NoteImages {
    private static let patterns = [
        #"!\[[^\]]*\]\(\s*<?([^)>"]+?)>?\s*(?:"[^"]*")?\s*\)"#,
        #"!\[\[([^\]|#]+)(?:[|#][^\]]*)?\]\]"#,
        #"<img[^>]+src=["']([^"']+)["']"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// Cibles des images du texte, dans l'ordre (les adresses Web sont ignorées).
    static func references(in text: String) -> [String] {
        let ns = text as NSString
        var found: [(Int, String)] = []
        for pattern in patterns {
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
                let target = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let lower = target.lowercased()
                guard !lower.hasPrefix("http:"), !lower.hasPrefix("https:"), !lower.hasPrefix("data:") else { continue }
                let bare = target.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? target
                guard DocLibrary.imageExtensions.contains((bare as NSString).pathExtension.lowercased()) else { continue }
                found.append((match.range.location, bare))
            }
        }
        var seen = Set<String>()
        return found.sorted { $0.0 < $1.0 }.map(\.1).filter { seen.insert($0).inserted }
    }

    /// Le fichier désigné : à côté de la note, dans la bibliothèque, ou retrouvé par son nom parmi les fichiers indexés.
    static func resolve(_ target: String, note: URL, root: URL?, byName: (String) -> String?) -> URL? {
        let plain = target.removingPercentEncoding ?? target
        var candidates: [URL] = []
        if plain.hasPrefix("/") {
            candidates.append(URL(fileURLWithPath: plain))
            if let root { candidates.append(root.appendingPathComponent(String(plain.dropFirst()))) }
        } else {
            candidates.append(note.deletingLastPathComponent().appendingPathComponent(plain))
            if let root { candidates.append(root.appendingPathComponent(plain)) }
        }
        if let hit = candidates.map(\.standardizedFileURL).first(where: { FileManager.default.fileExists(atPath: $0.path) }) { return hit }
        return byName((plain as NSString).lastPathComponent).map { URL(fileURLWithPath: $0) }
    }
}

/// Demandes à l'impératif (« rappelle-moi l'archi du CRM », « show me… ») : ce sont des questions pour l'IA,
/// et leur verbe ne fait pas partie des mots à chercher.
enum RequestPhrase {
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
    private static let verbs = "rappell?e[zr]?|montre[zr]?|affiche[zr]?|donne[zr]?|retrouve[zr]?|trouve[zr]?|ressors|sors|dis|dites|explique[zr]?|r[ée]sume[zr]?"
    private static let patterns: [NSRegularExpression] = [
        #"^\s*(?:\#(verbs))[- ](?:moi|nous)\b[\s,:]*"#,
        #"^\s*(?:peux|pourrais|pouvez|pourriez)[- ](?:tu|vous)\s+(?:me|nous)\s+(?:rappeler|montrer|afficher|donner|retrouver|trouver|dire|expliquer|r[ée]sumer|ressortir|sortir)\b[\s,:]*"#,
        #"^\s*(?:explique[zr]?|r[ée]sume[zr]?)\b[\s,:]*"#,
        #"^\s*(?:please\s+)?(?:remind me(?: of| about)?|show me|give me|find me|tell me(?: about)?|pull up|explain|summari[sz]e)\b[\s,:]*"#,
    ].compactMap(regex)

    /// La demande sans son verbe (« rappelle-moi l'archi du CRM » → « l'archi du CRM »).
    static func strip(_ text: String) -> String {
        let ns = text as NSString
        for pattern in patterns {
            if let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.range.length < ns.length {
                return ns.substring(from: match.range.length)
            }
        }
        return text
    }

    /// Vrai si la saisie est une demande, avec quelque chose à chercher derrière le verbe.
    static func isRequest(_ text: String) -> Bool {
        let rest = strip(text)
        return rest.count < text.count && !LibraryStore.terms(of: rest).isEmpty
    }
}

/// Vignette d'un fichier image, chargée hors du fil principal (le fichier peut être dans un dossier synchronisé).
struct AsyncThumbnail: View {
    let url: URL
    /// Plus grand côté, en pixels.
    let side: Int
    @ViewState private var image: NSImage?
    @ViewState private var failed = false

    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06))
                    .overlay(Image(systemName: failed ? "photo.badge.exclamationmark" : "photo").foregroundStyle(.secondary))
            }
        }
        .task(id: url) {
            let key = "\(url.path)#\(side)" as NSString
            if let cached = Self.cache.object(forKey: key) { image = cached; return }
            let (url, side) = (url, side)
            let loaded = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                ImageText.load(url, side: side).map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            }.value
            if let loaded { Self.cache.setObject(loaded, forKey: key) }
            image = loaded
            failed = loaded == nil
        }
    }
}

/// Image montrée sous une réponse de l'IA : celle d'une source citée, ou à défaut l'image arrivée en tête de la recherche.
struct AnswerPicture: Identifiable, Equatable {
    let url: URL
    /// Rang du passage dans la réponse.
    let passage: Int
    let cited: Bool
    var id: String { url.path }

    static func pictures(passages: [PassageHit], cited: [Int], done: Bool,
                         image: (PassageHit) -> URL? = { LibraryStore.shared.image(for: $0) }) -> [AnswerPicture] {
        var out: [AnswerPicture] = []
        for index in cited where passages.indices.contains(index) {
            if let url = image(passages[index]), !out.contains(where: { $0.url == url }) {
                out.append(AnswerPicture(url: url, passage: index, cited: true))
            }
        }
        if out.isEmpty, done, let first = passages.first, first.isImage {
            out.append(AnswerPicture(url: URL(fileURLWithPath: first.path), passage: 0, cited: false))
        }
        return Array(out.prefix(2))
    }
}
