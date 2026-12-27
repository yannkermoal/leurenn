import AppKit
import AVFoundation
import PDFKit
import Quartz
import UniformTypeIdentifiers
import Vision

/// Le travail des outils de fichiers. Chaque fonction écrit dans un dossier provisoire ; le résultat n'est rangé
/// à sa place, sous un nom libre, qu'une fois terminé et contrôlé.
enum FileWork {
    enum Failure: LocalizedError {
        case message(String)
        /// Rien à gagner : l'original est déjà aussi léger.
        case already
        var errorDescription: String? {
            switch self {
            case .message(let text): return text
            case .already: return String(localized: "Déjà léger : rien à gagner.")
            }
        }
    }

    struct Request {
        var tool: FileTool
        var files: [URL]
        var choices: [String: String] = [:]
        /// Plage, pages ou mot de passe.
        var text = ""
    }

    struct Report {
        var outputs: [URL] = []
        var problems: [(file: String, reason: String)] = []
        /// Tailles des fichiers traités, avant et après (compression).
        var before: Int64 = 0
        var after: Int64 = 0
    }

    typealias Progress = @Sendable (Double) -> Void

    static func run(_ request: Request, progress: @escaping Progress) async throws -> Report {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("leurenn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        var report = Report()
        if request.tool == .merge {
            let made = try merge(request.files, in: temporary, progress: progress)
            report.outputs = [try store(made, beside: request.files[0], name: String(localized: "\(stem(request.files[0])) (fusionné)"))]
            return report
        }
        let count = Double(request.files.count)
        for (i, file) in request.files.enumerated() {
            try Task.checkCancellation()
            let part: Progress = { progress((Double(i) + min(1, max(0, $0))) / count) }
            part(0)
            do {
                let made = try await one(request, file, in: temporary, progress: part)
                if request.tool == .compress, let made = made.first {
                    let old = bytes(file), new = bytes(made.url)
                    guard new > 0, Double(new) < Double(old) * 0.95 else { throw Failure.already }
                    report.before += old
                    report.after += new
                }
                if made.count > 1 {
                    report.outputs.append(try store(folder: made, beside: file, name: String(localized: "\(stem(file)) (pages)")))
                } else {
                    for item in made { report.outputs.append(try store(item.url, beside: file, name: item.name)) }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                report.problems.append((file.lastPathComponent, error.localizedDescription))
            }
        }
        progress(1)
        return report
    }

    private typealias Made = (url: URL, name: String)

    private static func one(_ request: Request, _ file: URL, in folder: URL, progress: @escaping Progress) async throws -> [Made] {
        let base = stem(file), kind = FileTool.kind(of: file)
        func target(_ ext: String) -> URL { folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext) }
        let small = request.choices["level"] == "small"
        switch request.tool {
        case .merge: return []
        case .compress:
            let name = String(localized: "\(base) (compressé)")
            switch kind {
            case .pdf:
                let to = target("pdf")
                try compress(pdf: file, to: to, small: small)
                return [(to, name)]
            case .image:
                return [(try compress(image: file, small: small, target: target), name)]
            default:
                let to = target("mp4")
                try await compress(video: file, to: to, small: small, progress: progress)
                return [(to, name)]
            }
        case .split:
            return try split(file, request.text, target: target)
        case .protect:
            let to = target("pdf")
            try protect(file, password: request.text, to: to)
            return [(to, String(localized: "\(base) (protégé)"))]
        case .convert:
            if kind == .image { return [(try convert(image: file, to: request.choices["image"] ?? "jpeg", target: target), base)] }
            let sound = kind == .audio || request.choices["video"] == "m4a"
            let to = target(sound ? "m4a" : "mp4")
            try await export(file, range: nil, sound: sound, to: to, progress: progress)
            return [(to, base)]
        case .cutout:
            let to = target("png")
            guard #available(macOS 14.0, *) else { throw Failure.message(String(localized: "Détourer une image demande macOS 14.")) }
            try cutout(file, white: request.choices["back"] == "white", whole: request.choices["crop"] == "full", to: to)
            return [(to, String(localized: "\(base) (détouré)"))]
        case .clean:
            return [(try clean(file, target: target), String(localized: "\(base) (sans données)"))]
        case .trim:
            let length = try await AVURLAsset(url: file).load(.duration).seconds
            guard let range = FileTool.times(request.text, duration: length) else { throw Failure.message(String(localized: "Plage illisible.")) }
            let sound = kind == .audio
            let to = target(sound ? "m4a" : ["mov", "mp4", "m4v"].contains(file.pathExtension.lowercased()) ? file.pathExtension.lowercased() : "mov")
            try await export(file, range: range, sound: sound, to: to, progress: progress)
            return [(to, String(localized: "\(base) (extrait)"))]
        case .gif:
            let to = target("gif")
            try await gif(file, request.text, width: Int(request.choices["width"] ?? "") ?? 640, fps: Int(request.choices["fps"] ?? "") ?? 10, to: to, progress: progress)
            return [(to, base)]
        case .transcribe:
            let format = request.choices["format"] ?? "text"
            let to = target(format == "srt" ? "srt" : "txt")
            try await transcribe(file, format: format, to: to, progress: progress)
            return [(to, base)]
        }
    }

    // MARK: Rangement

    static func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
    static func bytes(_ url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }

    /// « À côté de l'original », sinon (réglage, ou dossier en lecture seule) Téléchargements › Leurenn.
    static var besideOriginal: Bool { UserDefaults.standard.object(forKey: "toolsBeside") as? Bool ?? true }
    static var fallback: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("Leurenn", isDirectory: true)
    }

    /// Un nom libre dans ce dossier : rien n'est jamais remplacé.
    static func free(_ folder: URL, _ name: String, _ ext: String) -> URL {
        func url(_ n: Int) -> URL {
            let url = folder.appendingPathComponent(n == 1 ? name : "\(name) \(n)")
            return ext.isEmpty ? url : url.appendingPathExtension(ext)
        }
        var n = 1
        while FileManager.default.fileExists(atPath: url(n).path) { n += 1 }
        return url(n)
    }

    private static func place(beside original: URL, _ move: (URL) throws -> URL) throws -> URL {
        if besideOriginal, let done = try? move(original.deletingLastPathComponent()) { return done }
        try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return try move(fallback)
    }

    private static func store(_ made: URL, beside original: URL, name: String) throws -> URL {
        try place(beside: original) { folder in
            let to = free(folder, name, made.pathExtension)
            try FileManager.default.moveItem(at: made, to: to)
            return to
        }
    }

    private static func store(folder made: [Made], beside original: URL, name: String) throws -> URL {
        try place(beside: original) { parent in
            let folder = free(parent, name, "")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            for item in made { try FileManager.default.moveItem(at: item.url, to: free(folder, item.name, item.url.pathExtension)) }
            return folder
        }
    }

    // MARK: PDF

    static func open(pdf url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw Failure.message(String(localized: "PDF illisible.")) }
        guard !document.isLocked else { throw Failure.message(String(localized: "Ce PDF est protégé par un mot de passe.")) }
        return document
    }

    private static func check(_ url: URL, pages: Int) throws {
        guard let written = PDFDocument(url: url), written.pageCount == pages else { throw Failure.message(String(localized: "Le PDF n'a pas pu être écrit.")) }
    }

    private static func merge(_ files: [URL], in folder: URL, progress: Progress) throws -> URL {
        let result = PDFDocument()
        for (i, file) in files.enumerated() {
            try Task.checkCancellation()
            do {
                let source: PDFDocument
                if FileTool.kind(of: file) == .pdf {
                    source = try open(pdf: file)
                    guard source.allowsDocumentAssembly else { throw Failure.message(String(localized: "Son auteur interdit d'en assembler les pages.")) }
                } else {
                    let page = folder.appendingPathComponent("\(UUID().uuidString).pdf")
                    try convert(image: file, pdf: page)
                    source = try open(pdf: page)
                }
                for n in 0..<source.pageCount {
                    // Une copie : la page garde ses annotations et ses champs.
                    if let page = source.page(at: n)?.copy() as? PDFPage { result.insert(page, at: result.pageCount) }
                }
            } catch let error as Failure {
                // Un fichier manquant au milieu d'un document fusionné passerait inaperçu : on s'arrête.
                throw Failure.message("\(file.lastPathComponent) : \(error.localizedDescription)")
            }
            progress(Double(i + 1) / Double(files.count + 1))
        }
        guard result.pageCount > 0 else { throw Failure.message(String(localized: "Aucune page à fusionner.")) }
        let to = folder.appendingPathComponent("\(UUID().uuidString).pdf")
        guard result.write(to: to) else { throw Failure.message(String(localized: "Le PDF n'a pas pu être écrit.")) }
        try check(to, pages: result.pageCount)
        return to
    }

    private static func split(_ file: URL, _ text: String, target: (String) -> URL) throws -> [Made] {
        let source = try open(pdf: file)
        guard source.allowsDocumentAssembly else { throw Failure.message(String(localized: "Son auteur interdit d'en assembler les pages.")) }
        guard let ranges = FileTool.pages(text, count: source.pageCount) else { throw Failure.message(String(localized: "Pages illisibles.")) }
        let digits = String(source.pageCount).count
        return try ranges.map { range in
            try Task.checkCancellation()
            let part = PDFDocument()
            for n in range { if let page = source.page(at: n - 1)?.copy() as? PDFPage { part.insert(page, at: part.pageCount) } }
            let to = target("pdf")
            guard part.write(to: to) else { throw Failure.message(String(localized: "Le PDF n'a pas pu être écrit.")) }
            try check(to, pages: range.count)
            let first = String(format: "%0\(digits)d", range.lowerBound)
            return (to, range.count == 1 ? String(localized: "\(stem(file)) p. \(first)") : String(localized: "\(stem(file)) p. \(first) à \(range.upperBound)"))
        }
    }

    /// Les images du PDF sont ramenées à une définition d'écran et réécrites en JPEG ; le texte reste du texte.
    /// (Les options équivalentes de PDFKit ne changent rien aux images déjà présentes.)
    private static func compress(pdf file: URL, to: URL, small: Bool) throws {
        let source = try open(pdf: file)
        let images: [String: Any] = [
            "Compression Quality": small ? 0.4 : 0.65, "ImageCompression": "ImageJPEGCompress",
            "ImageScaleSettings": ["ImageScaleFactor": 0, "ImageScaleInterpolate": 3, "ImageSizeMax": small ? 1400 : 2200,
                                   "ImageSizeMin": 128, "ImageResolution": small ? 110 : 170],
        ]
        guard let filter = QuartzFilter(properties: ["Domains": ["Applications": true], "FilterType": 1, "Name": "Leurenn",
                                                     "FilterData": ["ColorSettings": ["ImageSettings": images]]]),
              source.write(to: to, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])
        else { throw Failure.message(String(localized: "Le PDF n'a pas pu être écrit.")) }
        try check(to, pages: source.pageCount)
    }

    private static func protect(_ file: URL, password: String, to: URL) throws {
        guard FileTool.isValid(password: password) else { throw Failure.message(String(localized: "Mot de passe : lettres sans accent, chiffres et signes, 32 au plus.")) }
        let source = try open(pdf: file)
        // 128 bits : au-delà, macOS retombe en silence sur une clé de 40 bits.
        guard source.write(to: to, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password,
                                                 PDFDocumentWriteOption(rawValue: kCGPDFContextEncryptionKeyLength as String): 128])
        else { throw Failure.message(String(localized: "Le PDF n'a pas pu être écrit.")) }
        // Contrôle : verrouillé, fermé à un autre mot de passe, ouvert avec le bon.
        guard let written = PDFDocument(url: to), written.isLocked, !written.unlock(withPassword: password + "x"),
              written.unlock(withPassword: password), written.pageCount == source.pageCount
        else { throw Failure.message(String(localized: "La protection n'a pas pu être vérifiée : aucun fichier n'a été gardé.")) }
    }

    // MARK: Images

    /// L'image redressée (l'orientation de l'appareil photo appliquée), réduite si demandé.
    static func load(image file: URL, max side: Int? = nil) throws -> (image: CGImage, properties: [CFString: Any], type: UTType) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0 else { throw Failure.message(String(localized: "Image illisible.")) }
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) } ?? .png
        if type == .gif, CGImageSourceGetCount(source) > 1 { throw Failure.message(String(localized: "Les images animées ne sont pas prises en charge.")) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0, height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let full = max(width, height)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(side ?? .max, full > 0 ? full : 16_384)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Failure.message(String(localized: "Image illisible.")) }
        return (image, properties, type)
    }

    /// Les données de la photo (date, position, appareil), remises sur l'image redressée.
    private static func carried(_ properties: [CFString: Any]) -> [CFString: Any] {
        var kept: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            if let value = properties[key] { kept[key] = value }
        }
        if var exif = kept[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            kept[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            kept[kCGImagePropertyTIFFDictionary] = tiff
        }
        kept[kCGImagePropertyOrientation] = 1
        return kept
    }

    private static func write(_ image: CGImage, _ properties: [CFString: Any], as type: UTType, quality: Double, to: URL) throws {
        var options = properties
        options[kCGImageDestinationLossyCompressionQuality] = quality
        // Le JPEG n'a pas de transparence : du blanc dessous, pas du noir.
        let shown = type == .jpeg && image.alphaInfo.hasAlpha ? flattened(image) ?? image : image
        guard let destination = CGImageDestinationCreateWithURL(to as CFURL, type.identifier as CFString, 1, nil) else { throw Failure.message(String(localized: "Format d'image indisponible.")) }
        CGImageDestinationAddImage(destination, shown, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.message(String(localized: "L'image n'a pas pu être écrite.")) }
    }

    private static func flattened(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        context.draw(image, in: box)
        return context.makeImage()
    }

    /// Vrai si des points sont réellement transparents : une capture du Mac a une couche alpha, souvent toute opaque.
    static func isTransparent(_ image: CGImage) -> Bool {
        guard image.alphaInfo.hasAlpha else { return false }
        let width = min(image.width, 1024), height = max(1, image.height * width / max(1, image.width))
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return !drawn || alpha.contains { $0 < 250 }
    }

    /// Garde le format, sauf un PNG sans transparence : c'est en JPEG qu'il s'allège vraiment.
    private static func compress(image file: URL, small: Bool, target: (String) -> URL) throws -> URL {
        let (image, properties, type) = try load(image: file, max: small ? 1600 : 2560)
        let out: UTType = [.jpeg, .heic].contains(type) ? type : isTransparent(image) ? .png : .jpeg
        let to = target(out == .jpeg ? "jpg" : out == .heic ? "heic" : "png")
        try write(image, carried(properties), as: out, quality: small ? 0.55 : 0.75, to: to)
        return to
    }

    private static func convert(image file: URL, to format: String, target: (String) -> URL) throws -> URL {
        if format == "pdf" {
            let to = target("pdf")
            try convert(image: file, pdf: to)
            return to
        }
        let (image, properties, _) = try load(image: file)
        let type: UTType = format == "png" ? .png : format == "heic" ? .heic : .jpeg
        let to = target(type == .jpeg ? "jpg" : type == .png ? "png" : "heic")
        try write(image, carried(properties), as: type, quality: 0.92, to: to)
        return to
    }

    /// L'image sur une page dont le grand côté est celui d'une feuille A4.
    private static func convert(image file: URL, pdf to: URL) throws {
        let image = try load(image: file, max: 3500).image
        // Passée par le JPEG, l'image est gardée compressée dans le PDF au lieu d'y peser son poids brut.
        let flat = (image.alphaInfo.hasAlpha ? flattened(image) : nil) ?? image, data = NSMutableData()
        var drawn = flat
        if let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            if CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: data),
               let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) { drawn = jpeg }
        }
        let scale = 842 / CGFloat(max(image.width, image.height))
        var box = CGRect(x: 0, y: 0, width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        guard let context = CGContext(to as CFURL, mediaBox: &box, nil) else { throw Failure.message(String(localized: "Le PDF n'a pas pu être écrit.")) }
        context.beginPDFPage(nil)
        context.draw(drawn, in: box)
        context.endPDFPage()
        context.closePDF()
    }

    @available(macOS 14.0, *)
    private static func cutout(_ file: URL, white: Bool, whole: Bool, to: URL) throws {
        let image = try load(image: file).image
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let found = request.results?.first, !found.allInstances.isEmpty else { throw Failure.message(String(localized: "Aucun sujet trouvé dans l'image.")) }
        let buffer = try found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: !whole)
        let shown = CIImage(cvPixelBuffer: buffer)
        guard let cut = CIContext().createCGImage(shown, from: shown.extent, format: .RGBA8, colorSpace: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        else { throw Failure.message(String(localized: "L'image n'a pas pu être écrite.")) }
        try write(white ? flattened(cut) ?? cut : cut, [:], as: .png, quality: 1, to: to)
    }

    /// Données personnelles d'une photo : position, appareil, date, auteur.
    static func personal(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return true }
        let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let tiff = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:], exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let traces: [CFString] = [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFSoftware, kCGImagePropertyTIFFDateTime, kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFHostComputer]
        let details: [CFString] = [kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized, kCGImagePropertyExifLensModel, kCGImagePropertyExifMakerNote, kCGImagePropertyExifUserComment, kCGImagePropertyExifCameraOwnerName, kCGImagePropertyExifBodySerialNumber]
        return all[kCGImagePropertyGPSDictionary] != nil || all[kCGImagePropertyIPTCDictionary] != nil || all[kCGImagePropertyMakerAppleDictionary] != nil
            || traces.contains { tiff[$0] != nil } || details.contains { exif[$0] != nil }
    }

    /// L'image est réécrite sans rien de l'ancien fichier que ses points et ses couleurs, puis relue pour le vérifier.
    private static func clean(_ file: URL, target: (String) -> URL) throws -> URL {
        let (image, _, type) = try load(image: file)
        let out: UTType = [.jpeg, .heic, .png, .tiff].contains(type) ? type : isTransparent(image) ? .png : .jpeg
        let to = target(out.preferredFilenameExtension == "jpeg" ? "jpg" : out.preferredFilenameExtension ?? "png")
        try write(image, [:], as: out, quality: 0.95, to: to)
        guard !personal(to) else { throw Failure.message(String(localized: "Des données sont restées dans l'image : aucun fichier n'a été gardé.")) }
        return to
    }

    // MARK: Audio et vidéo

    /// Coupe ou change de format, sans recompresser l'image quand c'est possible.
    private static func export(_ file: URL, range: ClosedRange<Double>?, sound: Bool, to: URL, progress: @escaping Progress) async throws {
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard try await !asset.loadTracks(withMediaType: sound ? .audio : .video).isEmpty else {
            throw Failure.message(sound ? String(localized: "Aucun son dans ce fichier.") : String(localized: "Pas d'image dans la vidéo."))
        }
        let type: AVFileType = sound ? .m4a : to.pathExtension == "mov" ? .mov : to.pathExtension == "m4v" ? .m4v : .mp4
        var last: Error?
        for preset in sound ? [AVAssetExportPresetAppleM4A] : [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality] {
            guard let session = AVAssetExportSession(asset: asset, presetName: preset), session.supportedFileTypes.contains(type) else { continue }
            try? FileManager.default.removeItem(at: to)
            session.outputURL = to
            session.outputFileType = type
            if let range {
                session.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600), end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
            }
            let watch = Task { while !Task.isCancelled { progress(Double(session.progress)); try? await Task.sleep(nanoseconds: 200_000_000) } }
            await withTaskCancellationHandler { await session.export() } onCancel: { session.cancelExport() }
            watch.cancel()
            try Task.checkCancellation()
            if session.status == .completed { return }
            last = session.error
        }
        throw last ?? Failure.message(String(localized: "L'export de la vidéo a échoué."))
    }

    /// H.264 à débit choisi, lisible partout : 1080p au plus (720p pour « le plus petit »), jamais plus que l'original.
    private static func compress(video file: URL, to: URL, small: Bool, progress: @escaping Progress) async throws {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.message(String(localized: "Pas d'image dans la vidéo.")) }
        let (natural, turn, rate, data, duration, metadata) = try await (track.load(.naturalSize), track.load(.preferredTransform), track.load(.nominalFrameRate),
                                                                       track.load(.estimatedDataRate), asset.load(.duration), asset.load(.metadata))
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        let box = CGRect(origin: .zero, size: natural).applying(turn)
        let scale = min(1, (small ? 720 : 1080) / min(box.width, box.height))
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2).rounded() * 2) }
        let size = CGSize(width: even(box.width), height: even(box.height))
        let fps = min(rate > 1 ? Double(rate) : 30, small ? 30 : 60)
        var target = Double(size.width * size.height) * fps * 0.075
        if data > 0 { target = min(target, Double(data) * (small ? 0.5 : 0.7)) }
        target = max(target, 250_000)

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(turn.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
            .concatenating(CGAffineTransform(scaleX: size.width / box.width, y: size.height / box.height)), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
        composition.instructions = [instruction]
        // Une vidéo HDR est ramenée aux couleurs ordinaires, sinon elle paraît délavée ailleurs.
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: to, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        writer.metadata = metadata
        let picture = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        picture.videoComposition = composition
        reader.add(picture)
        let pictureIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(target), AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                              AVVideoMaxKeyFrameIntervalDurationKey: 4, AVVideoExpectedSourceFrameRateKey: Int(fps.rounded())],
        ])
        pictureIn.expectsMediaDataInRealTime = false
        writer.add(pictureIn)
        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(picture, pictureIn)]
        if !sounds.isEmpty {
            let mix = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            reader.add(mix)
            let mixIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: small ? 96_000 : 128_000])
            mixIn.expectsMediaDataInRealTime = false
            writer.add(mixIn)
            pairs.append((mix, mixIn))
        }
        guard reader.startReading() else { throw reader.error ?? Failure.message(String(localized: "Lecture de la vidéo impossible.")) }
        guard writer.startWriting() else { throw writer.error ?? Failure.message(String(localized: "L'export de la vidéo a échoué.")) }
        writer.startSession(atSourceTime: .zero)
        let total = max(0.1, duration.seconds)
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for (i, (output, input)) in pairs.enumerated() {
                    group.addTask {
                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            var finished = false
                            input.requestMediaDataWhenReady(on: DispatchQueue(label: "leurenn.video.\(i)")) {
                                while !finished, input.isReadyForMoreMediaData {
                                    guard let sample = output.copyNextSampleBuffer() else {
                                        finished = true
                                        input.markAsFinished()
                                        done.resume()
                                        return
                                    }
                                    if i == 0 { progress(CMSampleBufferGetPresentationTimeStamp(sample).seconds / total) }
                                    if !input.append(sample) {
                                        finished = true
                                        reader.cancelReading()
                                        input.markAsFinished()
                                        done.resume()
                                        return
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } onCancel: { reader.cancelReading() }
        if Task.isCancelled { writer.cancelWriting(); throw CancellationError() }
        guard reader.status == .completed else { writer.cancelWriting(); throw reader.error ?? writer.error ?? Failure.message(String(localized: "Lecture de la vidéo impossible.")) }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.message(String(localized: "L'export de la vidéo a échoué.")) }
    }

    static let gifDefault = 10.0, gifLongest = 30.0

    /// Ce que le GIF montrera : la plage écrite (30 s au plus), sinon les dix premières secondes.
    static func gifRange(_ text: String, duration: Double) -> ClosedRange<Double>? {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return 0...min(duration, gifDefault) }
        return FileTool.times(text, duration: duration)
    }

    private static func gif(_ file: URL, _ text: String, width: Int, fps: Int, to: URL, progress: Progress) async throws {
        let asset = AVURLAsset(url: file)
        let length = try await asset.load(.duration).seconds
        guard let range = gifRange(text, duration: length) else { throw Failure.message(String(localized: "Plage illisible.")) }
        guard range.upperBound - range.lowerBound <= gifLongest else { throw Failure.message(String(localized: "Un GIF dure 30 secondes au plus.")) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: width, height: 0)
        let half = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = half
        generator.requestedTimeToleranceAfter = half
        let count = max(1, Int((range.upperBound - range.lowerBound) * Double(fps)))
        guard let destination = CGImageDestinationCreateWithURL(to as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw Failure.message(String(localized: "Format d'image indisponible.")) }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 1 / Double(fps), kCGImagePropertyGIFDelayTime: 1 / Double(fps)]] as CFDictionary
        var previous: CGImage?
        for i in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(seconds: range.lowerBound + Double(i) / Double(fps), preferredTimescale: 600)
            // La toute dernière image peut manquer : la précédente est tenue un instant de plus.
            guard let frame = (try? await generator.image(at: time).image) ?? previous else { throw Failure.message(String(localized: "Lecture de la vidéo impossible.")) }
            previous = frame
            CGImageDestinationAddImage(destination, frame, delay)
            progress(Double(i + 1) / Double(count) * 0.8)
        }
        guard CGImageDestinationFinalize(destination) else { throw Failure.message(String(localized: "L'image n'a pas pu être écrite.")) }
    }

    private static func transcribe(_ file: URL, format: String, to: URL, progress: Progress) async throws {
        let wav = to.deletingPathExtension().appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await VideoStudio.extractAudio(file, to: wav)
        progress(0.15)
        try Task.checkCancellation()
        let pieces = try await Transcriber.transcribe(wav, timestamps: true)
        guard !pieces.isEmpty else { throw Transcriber.Failure.empty }
        let text = format == "srt" ? VideoStudio.srt(pieces) : format == "timed" ? VideoStudio.timedTranscript(pieces) : pieces.map(\.text).joined(separator: "\n")
        try text.write(to: to, atomically: true, encoding: .utf8)
    }

    // MARK: Ce que l'on sait d'un fichier

    struct Details {
        var text = ""
        var pages = 0
        var duration = 0.0
    }

    /// « 12 pages · 3,4 Mo », « 1:32 · 1920 × 1080 · 45 Mo ».
    static func details(_ url: URL) async -> Details {
        var details = Details(), parts: [String] = []
        switch FileTool.kind(of: url) {
        case .pdf:
            guard let document = PDFDocument(url: url) else { break }
            details.pages = document.pageCount
            parts.append(document.isLocked ? String(localized: "protégé") : details.pages > 1 ? String(localized: "\(details.pages) pages") : String(localized: "1 page"))
        case .image:
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = all[kCGImagePropertyPixelWidth] as? Int, let height = all[kCGImagePropertyPixelHeight] as? Int else { break }
            let turned = (all[kCGImagePropertyOrientation] as? Int ?? 1) > 4
            parts.append(turned ? "\(height) × \(width)" : "\(width) × \(height)")
        case .video, .audio:
            let asset = AVURLAsset(url: url)
            details.duration = (try? await asset.load(.duration).seconds) ?? 0
            if details.duration.isFinite, details.duration > 0 { parts.append(VideoStudio.timestamp(details.duration, srt: false)) } else { details.duration = 0 }
            if let track = try? await asset.loadTracks(withMediaType: .video).first, let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) {
                let box = CGRect(origin: .zero, size: size).applying(turn)
                parts.append("\(Int(box.width)) × \(Int(box.height))")
            }
        case nil: break
        }
        details.text = (parts + [FileTool.size(bytes(url))]).joined(separator: " · ")
        return details
    }
}

private extension CGImageAlphaInfo {
    var hasAlpha: Bool { [.first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly].contains(self) }
}
