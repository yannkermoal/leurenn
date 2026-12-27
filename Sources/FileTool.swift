import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// Un outil du lanceur qui travaille sur des fichiers : « /compresser », « /fusionner »… L'original n'est jamais
/// modifié, tout se fait sur ce Mac, avec les fonctions d'Apple.
enum FileTool: String, CaseIterable, Identifiable {
    case compress, merge, split, protect, convert, cutout, clean, trim, gif, transcribe

    enum Kind: CaseIterable { case pdf, image, video, audio }
    enum Family: String, CaseIterable, Identifiable {
        case pdf = "toolsPDF", images = "toolsImages", media = "toolsMedia"
        var id: String { rawValue }
        var isOn: Bool { UserDefaults.standard.object(forKey: rawValue) as? Bool ?? true }
        var kinds: Set<Kind> { self == .pdf ? [.pdf] : self == .images ? [.image] : [.video, .audio] }
    }
    /// Ce que l'on écrit dans le champ du lanceur une fois les fichiers choisis.
    enum Parameter { case none, pages, times, password }

    var id: String { "filetool:" + rawValue }

    /// Outil proposé selon les familles activées dans les Réglages.
    static var offered: [FileTool] {
        let kinds = Family.allCases.filter(\.isOn).reduce(into: Set<Kind>()) { $0.formUnion($1.kinds) }
        return allCases.filter { $0 == .merge ? kinds.contains(.pdf) : !$0.usableKinds.isDisjoint(with: kinds) }
    }

    /// Détourer demande macOS 14.
    private var usableKinds: Set<Kind> {
        if self == .cutout { if #available(macOS 14.0, *) { return [.image] } else { return [] } }
        return kinds
    }

    /// Types de fichiers acceptés, dans les familles activées.
    var accepted: Set<Kind> {
        let on = Family.allCases.filter(\.isOn).reduce(into: Set<Kind>()) { $0.formUnion($1.kinds) }
        // Des images peuvent entrer dans un PDF même si leurs outils sont coupés.
        return self == .merge ? kinds : usableKinds.intersection(on)
    }

    private var kinds: Set<Kind> {
        switch self {
        case .compress: return [.pdf, .image, .video]
        case .merge: return [.pdf, .image]
        case .split, .protect: return [.pdf]
        case .convert: return [.image, .video, .audio]
        case .cutout, .clean: return [.image]
        case .trim, .transcribe: return [.video, .audio]
        case .gif: return [.video]
        }
    }

    var title: String {
        switch self {
        case .compress: return String(localized: "Compresser")
        case .merge: return String(localized: "Fusionner en un PDF")
        case .split: return String(localized: "Diviser un PDF")
        case .protect: return String(localized: "Protéger un PDF")
        case .convert: return String(localized: "Convertir")
        case .cutout: return String(localized: "Détourer une image")
        case .clean: return String(localized: "Effacer les données des photos")
        case .trim: return String(localized: "Couper un extrait")
        case .gif: return String(localized: "Créer un GIF")
        case .transcribe: return String(localized: "Transcrire")
        }
    }

    var detail: String {
        switch self {
        case .compress: return String(localized: "PDF, images, vidéos")
        case .merge: return String(localized: "PDF et images, dans l'ordre")
        case .split: return String(localized: "Une page par fichier, ou des plages")
        case .protect: return String(localized: "Un mot de passe pour l'ouvrir")
        case .convert: return String(localized: "Images, vidéos, sons")
        case .cutout: return String(localized: "Le sujet, sans son fond")
        case .clean: return String(localized: "Position, appareil et date")
        case .trim: return String(localized: "Vidéo ou son, de … à …")
        case .gif: return String(localized: "Depuis une vidéo")
        case .transcribe: return String(localized: "Audio ou vidéo, en texte ou en sous-titres")
        }
    }

    var symbol: String {
        switch self {
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .merge: return "doc.on.doc.fill"
        case .split: return "scissors"
        case .protect: return "lock.doc.fill"
        case .convert: return "arrow.triangle.2.circlepath"
        case .cutout: return "person.crop.rectangle"
        case .clean: return "eye.slash.fill"
        case .trim: return "timeline.selection"
        case .gif: return "photo.stack.fill"
        case .transcribe: return "text.quote"
        }
    }

    /// Mot à taper après « / », dans la langue de l'app.
    var command: String { AppLanguage.isEnglish ? names[1] : names[0] }

    /// Français, anglais, puis d'autres façons de le dire : toutes marchent après « / ».
    var names: [String] {
        switch self {
        case .compress: return ["compresser", "compress", "compresse", "alléger", "réduire", "shrink"]
        case .merge: return ["fusionner", "merge", "fusionne", "combiner", "assembler", "combine", "join"]
        case .split: return ["diviser", "split", "divise", "séparer"]
        case .protect: return ["protéger", "protect", "protège", "chiffrer", "encrypt", "verrouiller"]
        case .convert: return ["convertir", "convert", "convertis"]
        case .cutout: return ["détourer", "cutout", "détoure", "fond", "background"]
        case .clean: return ["nettoyer", "clean", "nettoie", "anonymiser", "métadonnées", "metadata", "exif"]
        case .trim: return ["couper", "trim", "extrait", "cut", "rogner"]
        case .gif: return ["gif", "gif"]
        case .transcribe: return ["transcrire", "transcribe", "transcris", "transcription"]
        }
    }

    /// Mots qui font retrouver l'outil dans la recherche ordinaire.
    var keywords: [String] {
        switch self {
        case .compress: return names + ["pdf", "vidéo", "image", "taille", "poids", "video", "size"]
        case .merge: return names + ["pdf", "images en pdf", "jpg to pdf"]
        case .split: return names + ["pdf", "pages", "extraire des pages", "extract pages"]
        case .protect: return names + ["pdf", "mot de passe", "password"]
        case .convert: return names + ["heic", "jpg", "jpeg", "png", "mp4", "mov", "m4a", "format"]
        case .cutout: return names + ["arrière-plan", "retirer le fond", "transparent", "remove background"]
        case .clean: return names + ["gps", "position", "localisation", "photos", "location"]
        case .trim: return names + ["vidéo", "audio", "clip", "video"]
        case .gif: return names + ["vidéo en gif", "animation", "video to gif"]
        case .transcribe: return names + ["sous-titres", "srt", "texte", "audio", "subtitles", "speech"]
        }
    }

    var parameter: Parameter {
        switch self {
        case .split: return .pages
        case .protect: return .password
        case .trim, .gif: return .times
        default: return .none
        }
    }

    /// Un seul fichier à la fois : la plage ou le mot de passe s'écrit pour lui.
    var takesOne: Bool { [.split, .trim, .gif].contains(self) }

    // MARK: Retrouver l'outil

    /// « compr » → Compresser ; vide → tous.
    static func matching(_ typed: String) -> [FileTool] {
        let word = Fuzzy.fold(typed.trimmingCharacters(in: .whitespaces))
        guard !word.isEmpty else { return offered }
        let starts = offered.filter { $0.names.contains { Fuzzy.fold($0).hasPrefix(word) } }
        return starts.sorted { a, b in (a.names.firstIndex { Fuzzy.fold($0).hasPrefix(word) } ?? 9) < (b.names.firstIndex { Fuzzy.fold($0).hasPrefix(word) } ?? 9) }
    }

    static func named(_ word: String) -> FileTool? {
        let word = Fuzzy.fold(word)
        return offered.first { $0.names.contains { Fuzzy.fold($0) == word } }
    }

    private static let leadIn = try? NSRegularExpression(
        pattern: #"^(?:s'il te plait|stp|please)?[\s,]*(?:je (?:veux|voudrais|souhaite|dois|vais)|j'aimerais|il faut|peux[- ]tu|pourrais[- ]tu|pouvez[- ]vous|tu peux|i (?:want|need) to|i'd like to|can you|could you|let's)?\s*(?:me |m')?"#)

    /// L'outil demandé en toutes lettres : « je veux compresser une vidéo », « fusionne ces PDF ».
    static func asked(in text: String) -> FileTool? {
        let folded = Fuzzy.fold(text.trimmingCharacters(in: .whitespaces)), ns = folded as NSString
        guard !HeardQuestions.isQuestion(text) || folded.hasPrefix("peux") || folded.hasPrefix("pourr") || folded.hasPrefix("can ") || folded.hasPrefix("could ") else { return nil }
        let cut = leadIn?.firstMatch(in: folded, range: NSRange(location: 0, length: ns.length))?.range.length ?? 0
        let rest = ns.substring(from: cut)
        let words = rest.split { !$0.isLetter }.map(String.init)
        guard let verb = words.first else { return nil }
        // Un verbe seul, sans « je veux » devant, se retrouve déjà par son nom.
        guard words.count > 1 || cut > 0 else { return nil }
        if ["creer", "cree", "faire", "fais", "make", "create"].contains(verb), words.prefix(4).contains("gif") { return offered.first { $0 == .gif } }
        if ["retirer", "retire", "enlever", "enleve", "remove"].contains(verb), words.contains("fond") || words.contains("background") { return offered.first { $0 == .cutout } }
        guard let tool = named(verb) else { return nil }
        // Verbes courants : seulement s'il est question d'un fichier (« réduire la dette » n'en est pas un).
        let plain: Set<String> = ["reduire", "couper", "cut", "convertir", "convert", "convertis", "extrait", "combiner", "combine", "join", "separer", "split", "diviser", "divise", "proteger", "protect", "protege", "verrouiller", "assembler", "fond", "background", "nettoyer", "clean", "nettoie"]
        let things: Set<String> = ["pdf", "pdfs", "fichier", "fichiers", "file", "files", "image", "images", "photo", "photos", "capture", "captures", "video", "videos", "film", "clip", "son", "audio", "enregistrement", "recording", "document", "documents", "heic", "jpg", "jpeg", "png", "mp4", "mov"]
        if plain.contains(verb), words.count > 1, things.isDisjoint(with: words) { return nil }
        return tool
    }

    // MARK: Fichiers

    static func kind(of url: URL) -> Kind? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image), !type.conforms(to: .svg) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio), !type.conforms(to: .midi) { return .audio }
        return nil
    }

    func accepts(_ url: URL) -> Bool { FileTool.kind(of: url).map(accepted.contains) ?? false }

    /// Les fichiers utilisables par l'outil ; un dossier apporte ce qu'il contient (sans ses sous-dossiers).
    func usable(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        let all = urls.flatMap { url -> [URL] in
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) else { return [] }
            guard folder.boolValue else { return [url] }
            let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            return inside.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        return all.filter { accepts($0) && seen.insert($0.path).inserted }.prefix(500).map { $0 }
    }

    // MARK: Réglages

    struct Option {
        let id: String
        let title: String
        let values: [(id: String, title: String)]
    }

    func options(for kinds: Set<Kind>) -> [Option] {
        switch self {
        case .compress:
            guard kinds.contains(.image) || kinds.contains(.video) || kinds.contains(.pdf) else { return [] }
            return [Option(id: "level", title: String(localized: "Résultat"), values: [
                ("balanced", String(localized: "Équilibré")), ("small", String(localized: "Le plus petit"))])]
        case .convert:
            var list: [Option] = []
            if kinds.contains(.image) {
                list.append(Option(id: "image", title: String(localized: "Format des images"), values: [("jpeg", "JPEG"), ("png", "PNG"), ("heic", "HEIC"), ("pdf", "PDF")]))
            }
            if kinds.contains(.video) {
                list.append(Option(id: "video", title: String(localized: "Format des vidéos"), values: [("mp4", "MP4"), ("m4a", String(localized: "Le son seul (M4A)"))]))
            }
            return list
        case .cutout:
            return [Option(id: "back", title: String(localized: "Fond"), values: [("clear", String(localized: "Transparent")), ("white", String(localized: "Blanc"))]),
                    Option(id: "crop", title: String(localized: "Cadrage"), values: [("subject", String(localized: "Autour du sujet")), ("full", String(localized: "Comme la photo"))])]
        case .gif:
            return [Option(id: "width", title: String(localized: "Largeur"), values: [("640", "640 px"), ("480", "480 px"), ("960", "960 px")]),
                    Option(id: "fps", title: String(localized: "Fluidité"), values: [("10", String(localized: "10 images/s")), ("15", String(localized: "15 images/s"))])]
        case .transcribe:
            return [Option(id: "format", title: String(localized: "Format"), values: [
                ("text", String(localized: "Texte")), ("timed", String(localized: "Texte avec les heures")), ("srt", String(localized: "Sous-titres (SRT)"))])]
        case .merge, .split, .protect, .clean, .trim: return []
        }
    }

    // MARK: Plages

    /// « 1-3, 5, 8- » → 1…3, 5…5, 8…dernière. Vide : une plage par page. nil : illisible ou hors du document.
    static func pages(_ text: String, count: Int) -> [ClosedRange<Int>]? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard count > 0 else { return nil }
        if text.isEmpty { return (1...count).map { $0...$0 } }
        var result: [ClosedRange<Int>] = []
        for part in text.split(whereSeparator: { ",;".contains($0) }) {
            let part = part.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: " ", with: "")
            guard !part.isEmpty else { continue }
            let ends = part.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            guard ends.count <= 2 else { return nil }
            let first = ends[0].isEmpty ? 1 : Int(ends[0])
            let last = ends.count == 1 ? first : ends[1].isEmpty ? count : Int(ends[1])
            guard part != "-", let first, let last, first >= 1, last <= count, first <= last else { return nil }
            result.append(first...last)
        }
        return result.isEmpty ? nil : result
    }

    /// « 0:05-1:20 », « 5 80 », « 0:30- », « 1:20 » (du début à 1:20). Vide ou illisible : nil.
    static func times(_ text: String, duration: Double) -> ClosedRange<Double>? {
        var text = Fuzzy.fold(text).replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: ",", with: ".")
        for word in [" a ", " to ", "->", "→"] { text = text.replacingOccurrences(of: word, with: "-") }
        text = text.trimmingCharacters(in: .whitespaces)
        func seconds(_ part: String) -> Double? {
            let pieces = part.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
            guard (1...3).contains(pieces.count), !pieces.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
            return pieces.reduce(0) { $0 * 60 + $1! }
        }
        let parts: [String]
        if text.contains("-") {
            parts = text.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            let words = text.split(separator: " ").map(String.init)
            parts = words.count == 1 ? ["", words[0]] : words
        }
        guard parts.count == 2, !(parts[0].isEmpty && parts[1].isEmpty) else { return nil }
        guard let start = parts[0].isEmpty ? 0 : seconds(parts[0]), let end = parts[1].isEmpty ? duration : seconds(parts[1]) else { return nil }
        // Une fin un peu au-delà de la durée affichée (arrondie) reste acceptée.
        guard start < end, start < duration, end <= duration + 1 else { return nil }
        return start...min(end, duration)
    }

    /// PDFKit n'accepte que l'ASCII, 32 caractères au plus. Au-delà il écrit un PDF non protégé, sans le dire.
    static func isValid(password: String) -> Bool {
        !password.isEmpty && password.count <= 32 && password.unicodeScalars.allSatisfy { (32...126).contains($0.value) }
    }

    static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")))
    }
}
