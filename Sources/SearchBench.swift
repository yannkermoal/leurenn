import AppKit
import Foundation

/// Mesure la recherche des bibliothèques sur vos propres questions, dont vous connaissez la bonne source.
/// Fichier texte, une question par ligne : `question | fichier` ou `question | fichier#page`
/// (séparateur « | », « ; » ou tabulation ; lignes vides et « # … » ignorées).
/// Chaque réglage disponible est mesuré : mots seuls, mots + sens, puis avec le reranker.
enum SearchBench {
    struct Case: Equatable { let question: String; let file: String; let page: Int? }

    struct Score {
        let name: String
        var ranks: [Int?] = []
        var seconds = 0.0
        func share(_ k: Int) -> Double {
            ranks.isEmpty ? 0 : Double(ranks.filter { ($0 ?? .max) <= k }.count) / Double(ranks.count)
        }
        var mrr: Double { ranks.isEmpty ? 0 : ranks.reduce(0) { $0 + ($1.map { 1 / Double($0) } ?? 0) } / Double(ranks.count) }
    }

    static func parse(_ text: String) -> [Case] {
        text.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            let separator = ["\t", "|", ";"].first { line.contains($0) }
            guard let separator, let cut = line.range(of: separator, options: .backwards) else { return nil }
            let question = line[..<cut.lowerBound].trimmingCharacters(in: .whitespaces)
            var source = line[cut.upperBound...].trimmingCharacters(in: .whitespaces)
            var page: Int?
            if let hash = source.range(of: "#", options: .backwards), let n = Int(source[hash.upperBound...]) {
                page = n
                source = String(source[..<hash.lowerBound])
            }
            guard question.count >= 3, !source.isEmpty else { return nil }
            return Case(question: question, file: source, page: page)
        }
    }

    static func fold(_ s: String) -> String {
        (s as NSString).deletingPathExtension.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Rang de la bonne source parmi les pages distinctes trouvées (1 = première), nil au-delà de 10.
    static func rank(_ hits: [PassageHit], _ c: Case) -> Int? {
        let file = fold(c.file)
        var seen = Set<String>(), rank = 0
        for hit in hits where seen.insert("\(hit.path)#\(hit.page)").inserted {
            rank += 1
            if fold(hit.fileName).contains(file), c.page == nil || c.page == hit.page { return rank }
            if rank >= 10 { return nil }
        }
        return nil
    }

    /// Les réglages qu'on peut comparer avec ce qui est configuré.
    static func run(_ cases: [Case], progress: @escaping (Int) -> Void = { _ in }) async -> [Score] {
        let libraries = Set(LibraryStore.shared.enabled.map(\.id))
        let bySense = EmbeddingConfig.ready && VectorStore.shared.hasVectors
        var words = Score(name: String(localized: "Mots seuls")), sense = Score(name: String(localized: "Mots + sens (\(EmbeddingConfig.modelName))"))
        var reranked = Score(name: String(localized: "Avec le reranker (\(RerankConfig.title))"))
        for (n, c) in cases.enumerated() {
            progress(n)
            var start = Date()
            var hits = LibraryStore.shared.search(c.question)
            words.seconds += Date().timeIntervalSince(start)
            words.ranks.append(rank(hits, c))
            if bySense {
                start = Date()
                if let vector = try? await VectorStore.shared.queryVector(c.question) {
                    hits = VectorStore.fuse(words: hits, semantic: VectorStore.shared.nearest(vector, in: libraries))
                }
                sense.seconds += Date().timeIntervalSince(start)
                sense.ranks.append(rank(hits, c))
            }
            if RerankConfig.ready {
                start = Date()
                if let better = try? await Reranker.rerank(c.question, hits) { hits = better }
                reranked.seconds += Date().timeIntervalSince(start)
                reranked.ranks.append(rank(hits, c))
            }
        }
        return [words] + (bySense ? [sense] : []) + (RerankConfig.ready ? [reranked] : [])
    }

    static func percent(_ x: Double) -> String { "\(Int((x * 100).rounded())) %" }

    static func report(_ cases: [Case], _ scores: [Score], file: String, date: Date = Date()) -> String {
        let when = DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
        var out = "# " + String(localized: "Mesure de la recherche") + "\n\n"
        out += String(localized: "\(cases.count) questions de « \(file) », le \(when).") + "\n\n"
        out += String(localized: "Part des questions dont la bonne source arrive en 1re position, dans les 3 premières, dans les 8 envoyées à l'IA ; MRR : 1 si toujours première, 0,5 si toujours deuxième.") + "\n\n"
        out += String(localized: "| Réglage | 1re | Top 3 | Top 8 | MRR | Temps par question |") + "\n|---|---|---|---|---|---|\n"
        for s in scores {
            let ms = Int((s.seconds / Double(max(1, s.ranks.count)) * 1000).rounded())
            out += "| \(s.name) | \(percent(s.share(1))) | \(percent(s.share(3))) | \(percent(s.share(8))) | "
            out += String(format: "%.2f", s.mrr).replacingOccurrences(of: ".", with: ",") + " | \(ms) ms |\n"
        }
        if let best = scores.last {
            let missed = cases.indices.filter { (best.ranks[$0] ?? .max) > 8 }
            if !missed.isEmpty {
                out += "\n## " + String(localized: "Bonne source hors des 8 premiers (\(best.name))") + "\n\n"
                for i in missed { out += "- \(cases[i].question) → \(cases[i].file)\(cases[i].page.map { "#\($0)" } ?? "")\n" }
            }
        }
        return out
    }

    /// Choisit le fichier de questions, mesure, écrit le rapport à côté et l'ouvre.
    static func choose() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Questions pour mesurer la recherche")
        panel.message = String(localized: "Un fichier texte : une question par ligne, puis « | » et le nom du fichier qui y répond (#page facultatif).")
        panel.allowedContentTypes = [.plainText, .commaSeparatedText, .tabSeparatedText]
        AppFront.activate()
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let cases = parse(text)
        guard !cases.isEmpty else {
            Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Mesure de la recherche"),
                       message: String(localized: "Aucune question lisible : écrivez « question | fichier » sur chaque ligne."), autoHide: 6)
            return
        }
        Toast.show(icon: "gauge.with.dots.needle.50percent", title: String(localized: "Mesure de la recherche"),
                   message: String(localized: "\(cases.count) questions en cours…"), autoHide: 4)
        Task {
            let scores = await run(cases)
            let out = url.deletingPathExtension().appendingPathExtension("mesure.md")
            let written = (try? report(cases, scores, file: url.lastPathComponent).write(to: out, atomically: true, encoding: .utf8)) != nil
            await MainActor.run {
                let summary = scores.map { "\($0.name) : \(percent($0.share(1)))" }.joined(separator: " · ")
                var open: (String, () -> Void)?
                if written { open = (String(localized: "Ouvrir le rapport"), { NSWorkspace.shared.open(out) }) }
                Toast.show(icon: "gauge.with.dots.needle.50percent", title: String(localized: "Mesure terminée"), message: summary,
                           primary: open, autoHide: 15)
            }
        }
    }
}
