import Foundation

// Bilan d'une répétition. Fichier commun au Mac et à l'iPhone.

/// Un morceau de transcription avec son horodatage (en secondes depuis le début).
struct TranscriptPiece {
    var start: Double
    var end: Double
    var text: String
}

/// Bilan d'une répétition : débit, mots de remplissage, silences, temps par diapo.
struct RehearsalStats: Equatable {
    struct Filler: Equatable { var word: String; var count: Int }
    struct SlideTime: Equatable { var index: Int; var title: String; var seconds: Double }

    var duration: Double
    var words: Int
    var wordsPerMinute: Int
    var fillers: [Filler]
    var pauses: Int
    var longestPause: Double
    var slides: [SlideTime]
    var transcript: String

    var fillerTotal: Int { fillers.reduce(0) { $0 + $1.count } }

    /// Mots de remplissage repérés (français et anglais), du plus long au plus court pour ne pas compter deux fois.
    static let fillerWords = ["du coup", "en fait", "tu vois", "vous voyez", "you know", "voilà", "genre", "enfin",
                              "basically", "euhm", "euh", "heu", "hum", "hmm", "bah", "ben", "uh", "um"]
    /// Un silence plus long que ça compte comme une pause.
    static let pauseThreshold = 2.5

    /// `marks` : instants (secondes depuis le début) où chaque diapo a été affichée.
    static func compute(pieces: [TranscriptPiece], duration: Double, marks: [(time: Double, index: Int)],
                        slideTitles: [String]) -> RehearsalStats {
        let text = pieces.map(\.text).joined(separator: " ")
        let words = text.split { $0.isWhitespace || $0 == "’" || $0 == "'" }.filter { $0.contains { $0.isLetter || $0.isNumber } }.count
        let minutes = max(duration, 1) / 60

        // Remplissage : mots entiers, insensibles à la casse et aux accents de ponctuation.
        var remaining = " " + text.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined() + " "
        remaining = remaining.replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
        var fillers: [Filler] = []
        for word in fillerWords {
            let needle = " " + word + " "
            var count = 0
            while let range = remaining.range(of: needle) {
                count += 1
                remaining.replaceSubrange(range, with: " ")
            }
            if count > 0 { fillers.append(Filler(word: word, count: count)) }
        }
        fillers.sort { $0.count > $1.count }

        // Silences entre deux morceaux de transcription (et avant le premier).
        let sorted = pieces.sorted { $0.start < $1.start }
        var gaps: [Double] = []
        var cursor = 0.0
        for piece in sorted {
            gaps.append(piece.start - cursor)
            cursor = max(cursor, piece.end)
        }
        let pauses = gaps.filter { $0 >= pauseThreshold }

        // Temps par diapo : d'un affichage au suivant (la dernière jusqu'à la fin).
        var slides: [SlideTime] = []
        for (i, mark) in marks.enumerated() {
            let end = i + 1 < marks.count ? marks[i + 1].time : duration
            let seconds = max(0, end - mark.time)
            let title = slideTitles.indices.contains(mark.index) ? slideTitles[mark.index] : String(localized: "Diapo \(mark.index + 1)")
            if let existing = slides.firstIndex(where: { $0.index == mark.index }) {
                slides[existing].seconds += seconds
            } else {
                slides.append(SlideTime(index: mark.index, title: title, seconds: seconds))
            }
        }
        slides.sort { $0.index < $1.index }

        return RehearsalStats(duration: duration, words: words, wordsPerMinute: Int((Double(words) / minutes).rounded()),
                              fillers: fillers, pauses: pauses.count, longestPause: pauses.max() ?? 0,
                              slides: slides, transcript: text)
    }

    /// « 1:05 »
    static func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    enum Pace { case slow, good, fast }
    var pace: Pace { wordsPerMinute < 110 ? .slow : wordsPerMinute > 170 ? .fast : .good }

    /// Conseils courts, tirés des chiffres.
    var advice: [String] {
        var tips: [String] = []
        switch pace {
        case .slow: tips.append(String(localized: "Débit posé (\(wordsPerMinute) mots/min) : vous pouvez accélérer un peu, entre 120 et 160 c'est l'idéal."))
        case .fast: tips.append(String(localized: "Débit rapide (\(wordsPerMinute) mots/min) : ralentissez et marquez des pauses après les idées importantes."))
        case .good: tips.append(String(localized: "Bon débit (\(wordsPerMinute) mots/min) : facile à suivre."))
        }
        let perMinute = Double(fillerTotal) / max(duration / 60, 1)
        if let top = fillers.first, perMinute >= 2 {
            tips.append(String(localized: "« \(top.word) » revient \(top.count) fois : remplacez-le par un court silence."))
        } else if fillerTotal == 0 {
            #if os(macOS)
            tips.append(String(localized: "Aucun mot de remplissage repéré. Certains modèles de transcription effacent les « euh » : Whisper les garde mieux."))
            #endif
        }
        if longestPause >= 8 { tips.append(String(localized: "Un silence de \(Int(longestPause)) s : un passage à mieux préparer ?")) }
        if slides.count >= 3 {
            let average = slides.map(\.seconds).reduce(0, +) / Double(slides.count)
            if let longest = slides.max(by: { $0.seconds < $1.seconds }), longest.seconds > average * 2, longest.seconds > 60 {
                tips.append(String(localized: "« \(longest.title) » prend \(Self.clock(longest.seconds)) : à raccourcir ou à découper."))
            }
        }
        return tips
    }

    /// Le bilan à garder, en Markdown.
    func markdown(_ started: Date, locale: Locale = .current) -> String {
        let when = started.formatted(.dateTime.day().month(.wide).hour().minute().locale(locale))
        let fillerList = fillers.isEmpty ? "" : " (" + fillers.map { String(localized: "« \($0.word) » × \($0.count)") }.joined(separator: ", ") + ")"
        let longest = longestPause > 0 ? String(localized: ", la plus longue \(Int(longestPause)) s") : ""
        var md = "# " + String(localized: "Répétition du \(when)") + "\n\n"
        md += "- " + String(localized: "Durée : \(Self.clock(duration))") + "\n"
        md += "- " + String(localized: "Débit : \(wordsPerMinute) mots/min (\(words) mots)") + "\n"
        md += "- " + String(localized: "Mots de remplissage : \(fillerTotal)") + fillerList + "\n"
        md += "- " + String(localized: "Pauses de plus de \(Int(Self.pauseThreshold)) s : \(pauses)") + longest + "\n"
        if !slides.isEmpty {
            md += "\n## " + String(localized: "Temps par diapo") + "\n\n"
                + slides.map { "- \($0.index + 1). \($0.title) : \(Self.clock($0.seconds))" }.joined(separator: "\n") + "\n"
        }
        md += "\n## " + String(localized: "Conseils") + "\n\n" + advice.map { "- " + $0 }.joined(separator: "\n") + "\n"
        return md + "\n## Transcription\n\n\(transcript)\n"
    }
}
