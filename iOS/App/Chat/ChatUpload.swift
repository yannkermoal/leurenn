import Compression
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Pièce jointe pas encore envoyée : une image réduite, ou le texte lu dans un document.
struct ChatUpload: Identifiable, Equatable, Sendable {
    struct Refusal: Error, Equatable { var message: String }

    let id = UUID()
    var kind: ChatAttachment.Kind
    var name: String
    var data: Data
    var fileExtension: String
    /// Le PDF entier, quand il est assez court pour que l'IA en voie aussi les images.
    var whole: Data?

    static func == (a: ChatUpload, b: ChatUpload) -> Bool { a.id == b.id }

    static let documentLimit = 60_000
    /// Au-delà, seul le texte d'un PDF part : chaque page montrée coûte autant qu'une photo.
    static let paperPages = 20, paperBytes = 6_000_000
    /// Côté long d'une image : au-delà, l'API la réduit de toute façon.
    static let side = 1568

    /// Droite, réduite, sans ses métadonnées (lieu, appareil). Une photo part en JPEG ; une capture reste en PNG, plus nette.
    static func image(_ data: Data, name: String) -> Result<ChatUpload, Refusal> {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return .failure(Refusal(message: String(localized: "« \(name) » n'est pas une image lisible.")))
        }
        let isPhoto = CGImageSourceGetType(source).flatMap { UTType($0 as String) }.map { $0 == .jpeg || $0 == .heic || $0 == .heif } ?? false
        if !isPhoto, let png = encode(image, .png), png.count < 3_500_000 {
            return .success(ChatUpload(kind: .image, name: name, data: png, fileExtension: "png"))
        }
        guard let jpeg = encode(image, .jpeg) else { return .failure(Refusal(message: String(localized: "« \(name) » n'est pas une image lisible."))) }
        return .success(ChatUpload(kind: .image, name: name, data: jpeg, fileExtension: "jpg"))
    }

    private static func encode(_ image: CGImage, _ type: UTType) -> Data? {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(output) ? data as Data : nil
    }

    /// Une image, un PDF, un document Word ou un fichier texte ; le refus dit pourquoi.
    static func file(_ url: URL) -> Result<ChatUpload, Refusal> {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent, type = UTType(filenameExtension: url.pathExtension)
        let other = Refusal(message: String(localized: "« \(name) » ne peut pas être joint : images, PDF, Word (.docx) et fichiers texte seulement."))
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count < 60_000_000 else {
            return .failure(Refusal(message: String(localized: "« \(name) » est illisible ou trop lourd.")))
        }
        if type?.conforms(to: .image) == true { return image(data, name: name) }
        var text: String?, whole: Data?
        switch url.pathExtension.lowercased() {
        case "pdf":
            let paper = PDFDocument(data: data)
            text = paper?.string
            if let paper, !paper.isEncrypted, paper.pageCount <= paperPages, data.count <= paperBytes { whole = data }
            if whole != nil, text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { text = String(localized: "(PDF scanné)") }
            if text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                return .failure(Refusal(message: String(localized: "« \(name) » ne contient pas de texte : c'est un long PDF scanné. Joignez-en quelques pages en photo.")))
            }
        case "docx": text = WordText.read(data)
        case "rtf": text = (try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil))?.string
        default: if !data.prefix(4000).contains(0) { text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) }
        }
        guard var text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(other) }
        if text.count > documentLimit { text = String(text.prefix(documentLimit)) + "\n[… la suite du document n'est pas jointe]" }
        return .success(ChatUpload(kind: .document, name: name, data: Data(text.utf8), fileExtension: "txt", whole: whole))
    }
}

/// Le texte d'un document Word : iOS ne sait pas le lire. Un .docx est une archive zip, son texte est dans « word/document.xml ».
enum WordText {
    static func read(_ data: Data) -> String? {
        guard let xml = entry("word/document.xml", in: data) else { return nil }
        let reader = Reader(), parser = XMLParser(data: xml)
        parser.delegate = reader
        return parser.parse() ? reader.text : nil
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var text = ""
        private var isText = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            switch name {
            case "w:t": isText = true
            case "w:tab": text += "\t"
            case "w:br": text += "\n"
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if isText { text += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "w:t": isText = false
            case "w:p": text += "\n"
            case "w:tc": text += "\t"
            default: break
            }
        }
    }

    /// Un fichier de l'archive, d'après sa table des matières.
    private static func entry(_ name: String, in data: Data) -> Data? {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ count: Int) -> Int? {
            guard at >= 0, at + count <= bytes.count else { return nil }
            return (0..<count).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        guard bytes.count > 22, let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 66_000), by: -1).first(where: { number($0, 4) == 0x06054b50 }),
              let count = number(end + 10, 2), var at = number(end + 16, 4) else { return nil }
        for _ in 0..<count {
            guard number(at, 4) == 0x02014b50, let method = number(at + 10, 2), let packed = number(at + 20, 4), let full = number(at + 24, 4),
                  let named = number(at + 28, 2), let extra = number(at + 30, 2), let comment = number(at + 32, 2), let start = number(at + 42, 4),
                  at + 46 + named <= bytes.count else { return nil }
            if String(decoding: bytes[(at + 46)..<(at + 46 + named)], as: UTF8.self) == name {
                guard let a = number(start + 26, 2), let b = number(start + 28, 2), full < 100_000_000 else { return nil }
                let from = start + 30 + a + b
                guard from + packed <= bytes.count else { return nil }
                let part = Array(bytes[from..<(from + packed)])
                if method == 0 { return Data(part) }
                guard method == 8, full > 0 else { return nil }
                var out = [UInt8](repeating: 0, count: full)
                let written = compression_decode_buffer(&out, full, part, packed, nil, COMPRESSION_ZLIB)
                return written == full ? Data(out) : nil
            }
            at += 46 + named + extra + comment
        }
        return nil
    }
}
