import Foundation

/// Découpe une réponse qui s'écrit en phrases à dire, sans attendre la fin.
enum Phrases {
    /// Les phrases complètes après les `said` premiers caractères, et la nouvelle position. `isDone` : la fin du texte part aussi.
    static func ready(_ text: String, after said: Int, isDone: Bool) -> (phrases: [String], said: Int) {
        let all = Array(text)
        guard said < all.count else { return ([], said) }
        var phrases: [String] = [], start = said, place = said
        func take(to end: Int) {
            let phrase = String(all[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if phrase.contains(where: { $0.isLetter || $0.isNumber }) { phrases.append(phrase) }
            start = end
        }
        while place < all.count {
            let c = all[place], next = place + 1 < all.count ? all[place + 1] : nil
            if c.isNewline { take(to: place + 1) } else if ".!?…:".contains(c), next?.isWhitespace == true, place - start >= 12, !isShort(all, at: place) { take(to: place + 1) }
            place += 1
        }
        if isDone, start < all.count { take(to: all.count) }
        return (phrases, start)
    }

    /// « M. », « p. », « 3. » : le point d'une abréviation, pas celui d'une phrase.
    private static func isShort(_ all: [Character], at place: Int) -> Bool {
        guard all[place] == "." else { return false }
        var from = place
        while from > 0, !all[from - 1].isWhitespace { from -= 1 }
        let word = String(all[from..<place]).lowercased()
        return word.count == 1 || word.allSatisfy(\.isNumber) || ["mme", "mr", "dr", "me", "etc", "cf", "env", "ex", "no", "vs", "st", "mrs"].contains(word)
    }
}
