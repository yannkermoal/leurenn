import AppKit
import SwiftUI

/// Un emoji ou un symbole, avec ce qui permet de le retrouver.
struct EmojiEntry: Identifiable, Equatable {
    let text: String
    let name: String
    let group: EmojiStore.Group
    /// Nom et mots de recherche, en minuscules sans accent, français et anglais.
    let search: String
    var id: String { text }
}

struct EmojiSection: Identifiable {
    let title: String
    let items: [EmojiEntry]
    var id: String { title }
}

/// Les emoji que ce Mac sait afficher, avec les noms que macOS leur donne (français et anglais), et des
/// symboles courants. Rien n'est embarqué ni téléchargé ; si macOS ne donne plus ces noms, ceux d'Unicode
/// (en anglais) prennent le relais.
final class EmojiStore {
    static let shared = EmojiStore()

    enum Group: CaseIterable {
        case faces, people, nature, food, places, objects, signs, flags, symbols

        var title: String {
            switch self {
            case .faces: return String(localized: "Visages")
            case .people: return String(localized: "Gestes et personnes")
            case .nature: return String(localized: "Animaux et nature")
            case .food: return String(localized: "Nourriture et boissons")
            case .places: return String(localized: "Voyages et activités")
            case .objects: return String(localized: "Objets")
            case .signs: return String(localized: "Pictogrammes")
            case .flags: return String(localized: "Drapeaux")
            case .symbols: return String(localized: "Symboles et caractères")
            }
        }
    }

    private static let recentsKey = "emojiRecents"
    static let common = ["👍", "🙏", "🎉", "❤️", "😂", "😊", "🔥", "🚀", "✅", "⚠️", "👀", "💡", "👏", "😉", "🤔", "📌", "💪", "✨"]

    private(set) lazy var all: [EmojiEntry] = Self.load()

    static func recents() -> [String] { UserDefaults.standard.stringArray(forKey: recentsKey) ?? [] }
    static func record(_ text: String) {
        UserDefaults.standard.set(Array(([text] + recents().filter { $0 != text }).prefix(20)), forKey: recentsKey)
    }

    /// Sans saisie : les derniers utilisés, les plus courants, puis tout par famille. Sinon les meilleurs d'abord.
    func sections(_ query: String) -> [EmojiSection] {
        let q = Fuzzy.fold(query.trimmingCharacters(in: .whitespaces)).replacingOccurrences(of: "œ", with: "oe")
        guard !q.isEmpty else {
            let byText = Dictionary(all.map { (Self.base($0.text), $0) }, uniquingKeysWith: { a, _ in a })
            // Un emoji teinté retrouve le nom de sa version sans teinte.
            let recent = Self.recents().compactMap { text in
                byText[Self.base(text)].map { EmojiEntry(text: text, name: $0.name, group: $0.group, search: $0.search) }
            }
            let common = Self.common.compactMap { byText[Self.base($0)] }.filter { entry in !recent.contains { $0.text == entry.text } }
            let groups = Dictionary(grouping: all, by: \.group)
            return ([EmojiSection(title: String(localized: "Récents"), items: recent),
                     EmojiSection(title: String(localized: "Courants"), items: common)]
                + Group.allCases.map { EmojiSection(title: $0.title, items: groups[$0] ?? []) }).filter { !$0.items.isEmpty }
        }
        let words = q.split(separator: " ").map(String.init)
        let found = all.enumerated().compactMap { offset, entry -> (EmojiEntry, Int, Int)? in
            if entry.text == query { return (entry, 0, offset) }
            var score = 0
            for word in words {
                if entry.search.hasPrefix(word + " ") { score += 1 }
                else if entry.search.contains(" " + word + " ") { score += 2 }
                else if entry.search.contains(" " + word) || entry.search.hasPrefix(word) { score += 5 }
                else { return nil }
            }
            return (entry, score * 100 + (Self.common.contains(entry.text) ? 0 : 50), offset)
        }
        .sorted { ($0.1, $0.2) < ($1.1, $1.2) }
        .prefix(200).map(\.0)
        return found.isEmpty ? [] : [EmojiSection(title: String(localized: "Résultats"), items: Array(found))]
    }

    // MARK: Teintes de peau

    static let tones = ["\u{1F3FB}", "\u{1F3FC}", "\u{1F3FD}", "\u{1F3FE}", "\u{1F3FF}"]

    /// Les cinq teintes d'un geste ou d'une personne seule ; vide quand l'emoji n'en a pas.
    static func toned(_ text: String) -> [String] {
        let plain = text.unicodeScalars.filter { !(0x1F3FB...0x1F3FF).contains($0.value) }
        guard let first = plain.first, first.properties.isEmojiModifierBase,
              plain.dropFirst().allSatisfy({ !$0.properties.isEmojiModifierBase }) else { return [] }
        // La teinte prend la place du sélecteur de présentation qui suit la première figure (✌️ → ✌🏽).
        var rest = plain.dropFirst()
        if rest.first?.value == 0xFE0F { rest = rest.dropFirst() }
        return tones.map { tone in
            var view = String.UnicodeScalarView()
            view.append(first)
            view.append(contentsOf: tone.unicodeScalars)
            view.append(contentsOf: rest)
            return String(view)
        }
    }

    /// Sans teinte ni sélecteur de présentation : la même clé pour toutes les écritures d'un emoji.
    static func base(_ text: String) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: text.unicodeScalars.filter { !(0x1F3FB...0x1F3FF).contains($0.value) && $0.value != 0xFE0F })
        return String(view)
    }

    // MARK: Lecture

    private static func names(_ language: String) -> [String: String] {
        let path = "/System/Library/PrivateFrameworks/CoreEmoji.framework/Resources/\(language).lproj/AppleName.strings"
        return NSDictionary(contentsOfFile: path) as? [String: String] ?? [:]
    }

    static func load(french: [String: String] = names("fr"), english: [String: String] = names("en")) -> [EmojiEntry] {
        var entries: [EmojiEntry] = []
        let keys = Set(french.keys).union(english.keys)
        for text in keys where text.unicodeScalars.contains(where: { $0.properties.isEmoji }) {
            // Les emoji déjà teintés n'ont pas leur propre case : la teinte se choisit dans les actions.
            if text.unicodeScalars.contains(where: { (0x1F3FB...0x1F3FF).contains($0.value) }) { continue }
            entries.append(entry(text, french[text], english[text]))
        }
        if entries.isEmpty {
            for range in [0x203C...0x3299, 0x1F000...0x1FAFF] {
                for value in range {
                    guard let scalar = Unicode.Scalar(value), scalar.properties.isEmojiPresentation, let name = scalar.properties.name else { continue }
                    entries.append(entry(String(Character(scalar)), nil, name.lowercased()))
                }
            }
        }
        // `keys` n'a pas d'ordre : celui d'Unicode range les visages, les animaux… côte à côte.
        entries.sort { $0.text.unicodeScalars.lexicographicallyPrecedes($1.text.unicodeScalars) }
        return entries + EmojiData.symbols.map { text, fr, en in
            let name = AppLanguage.isEnglish ? en : fr
            return EmojiEntry(text: text, name: name.components(separatedBy: ",").first ?? name, group: .symbols,
                              search: searchable([fr, en].map { $0.replacingOccurrences(of: ",", with: " ") }))
        }
    }

    /// Les mêmes mots, quelle que soit l'écriture de l'emoji (avec ou sans sélecteur de présentation).
    private static let words = Dictionary(EmojiData.words.map { (base($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })

    private static func entry(_ text: String, _ french: String?, _ english: String?) -> EmojiEntry {
        let name = (AppLanguage.isEnglish ? english ?? french : french ?? english) ?? text
        let extra = words[base(text)] ?? ""
        return EmojiEntry(text: text, name: name, group: group(text), search: searchable([name, french ?? "", english ?? "", extra]))
    }

    /// Mots séparés par une espace, et une espace à la fin : « commence par » et « mot entier » se testent simplement.
    private static func searchable(_ parts: [String]) -> String {
        Fuzzy.fold(parts.joined(separator: " ")).replacingOccurrences(of: "œ", with: "oe")
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }

    static func group(_ text: String) -> Group {
        guard let first = text.unicodeScalars.first?.value else { return .signs }
        switch first {
        case 0x1F1E6...0x1F1FF, 0x1F3F3, 0x1F3F4, 0x1F3C1, 0x1F6A9, 0x1F38C: return .flags
        case 0x1F600...0x1F644, 0x1F910...0x1F917, 0x1F920...0x1F925, 0x1F927...0x1F92F, 0x1F970...0x1F97A, 0x1F9D0,
             0x1FAE0...0x1FAE9, 0x2639, 0x263A, 0x1F479...0x1F47F, 0x1F4A9, 0x1F648...0x1F64A: return .faces
        case 0x1F442...0x1F478, 0x1F481...0x1F487, 0x1F48F, 0x1F491, 0x1F4AA, 0x1F574, 0x1F575, 0x1F57A, 0x1F590, 0x1F595, 0x1F596,
             0x1F645...0x1F647, 0x1F64B...0x1F64F, 0x1F6A3, 0x1F6B4...0x1F6B6, 0x1F6C0, 0x1F6CC, 0x1F90C, 0x1F90F, 0x1F918...0x1F91F,
             0x1F926, 0x1F930...0x1F93E, 0x1F977, 0x1F9B5...0x1F9B9, 0x1F9BB, 0x1F9CD...0x1F9CF, 0x1F9D1...0x1F9DF,
             0x1FAC2...0x1FAC5, 0x1FAF0...0x1FAF8, 0x261D, 0x270A...0x270D, 0x1F3C2...0x1F3C4, 0x1F3C7, 0x1F3CA...0x1F3CC, 0x1F440, 0x1F441: return .people
        case 0x1F345...0x1F37F, 0x1F32D...0x1F32F, 0x1F950...0x1F96F, 0x1F9C0...0x1F9CB, 0x1FAD0...0x1FADB, 0x2615: return .food
        case 0x1F300...0x1F344, 0x1F400...0x1F43F, 0x1F980...0x1F9AE, 0x1F54A, 0x1F577, 0x1F578, 0x1FAB0...0x1FABF, 0x1FACE, 0x1FACF,
             0x2600...0x2604, 0x26C4, 0x26C5, 0x26C8, 0x2744, 0x1F490, 0x1F4A7, 0x1F525, 0x2B50: return .nature
        case 0x1F3A0...0x1F3C6, 0x1F3C8...0x1F3F0, 0x1F680...0x1F6A8, 0x1F6B2, 0x1F6D5, 0x1F6D6, 0x1F6DD...0x1F6EC, 0x1F6F0...0x1F6FC, 0x1F54B...0x1F54D,
             0x1F5FA...0x1F5FF, 0x1F93F...0x1F94F, 0x26BD, 0x26BE, 0x26EA, 0x26F0...0x26F5, 0x26F7...0x26FD, 0x2708, 0x1F945...0x1F94C: return .places
        case 0x1F380...0x1F39F, 0x1F451...0x1F462, 0x1F4A1, 0x1F4B0...0x1F4F4, 0x1F4F7...0x1F4FF, 0x1F50B...0x1F52E, 0x1F56F, 0x1F570, 0x1F576, 0x1F579,
             0x1F587...0x1F58D, 0x1F5A5...0x1F5E3, 0x1F6CB...0x1F6CF, 0x1F6D2, 0x1F6E0...0x1F6E9, 0x1F9AF, 0x1F9BA, 0x1F9E0...0x1F9FF,
             0x1FA70...0x1FAAF, 0x231A, 0x231B, 0x2328, 0x260E, 0x2692...0x2697, 0x2702, 0x2709, 0x270F...0x2712, 0x1F48A...0x1F48E: return .objects
        default: return .signs
        }
    }
}

/// Mots que l'on tape sans qu'ils soient dans le nom officiel, et symboles qui ne sont pas des emoji.
enum EmojiData {
    static let words: [String: String] = [
        "👍": "ok bien oui super accord pouce like yes good", "👎": "non pas bien contre no bad", "👌": "ok parfait perfect",
        "🙏": "merci priere svp thanks please", "👏": "bravo applaudir clap congrats", "🎉": "fete bravo celebration anniversaire party",
        "🥳": "fete anniversaire party birthday", "🎂": "anniversaire birthday gateau", "🎁": "cadeau anniversaire noel gift",
        "❤️": "amour coeur love", "😍": "amour love coeur", "🥰": "amour love coeur", "😘": "bisou kiss", "😂": "rire mdr lol drole laugh",
        "🤣": "rire mdr lol drole laugh", "😊": "sourire content heureux smile happy", "😀": "sourire content heureux smile happy",
        "😁": "sourire content smile", "😉": "clin oeil wink", "😢": "triste pleurer sad cry", "😭": "triste pleurer sad cry",
        "😞": "triste decu sad", "😡": "colere fache angry", "😠": "colere fache angry", "😱": "peur choc scared", "😴": "dormir fatigue sleep",
        "🤔": "reflechir question hmm think", "🤷": "je ne sais pas aucune idee shrug", "🤦": "facepalm honte", "😎": "cool lunettes",
        "🤯": "choc incroyable mind blown", "🤗": "calin hug", "👋": "bonjour salut au revoir hello bye", "🤝": "accord contrat deal poignee",
        "💪": "force courage muscle strong", "👀": "regarder voir yeux look", "👉": "la fleche droite right", "👈": "gauche left", "👇": "bas dessous down",
        "👆": "haut dessus up", "🔥": "super chaud top hot", "🚀": "lancement fusee launch ship", "✅": "fait valide ok termine done check",
        "❌": "non erreur faux annule no error", "⚠️": "attention danger alerte warning", "⛔": "interdit stop", "🛑": "stop arret",
        "💡": "idee astuce idea tip", "📌": "epingle important pin", "📎": "piece jointe attachment", "📅": "date agenda calendrier calendar",
        "⏰": "reveil heure rappel alarm", "⏳": "attendre temps wait", "🐛": "bug insecte", "🔧": "reparer outil fix tool", "🔒": "securite prive lock",
        "🔑": "cle mot de passe key", "💻": "ordinateur portable mac laptop", "🖥️": "ordinateur ecran mac desktop", "📱": "telephone iphone phone",
        "📧": "mail courriel", "✉️": "mail courriel lettre", "📈": "hausse graphique croissance growth", "📉": "baisse graphique",
        "📊": "graphique statistiques stats chart", "💰": "argent sous money", "💶": "argent euro money", "🏆": "victoire gagner win", "🥇": "premier or first",
        "⭐": "etoile favori star", "✨": "brillant nouveau ia new", "🎯": "objectif cible goal target", "🎤": "micro presentation parler speak",
        "📝": "note ecrire write", "📚": "livres cours bibliotheque books", "🎓": "diplome etudes formation", "☕": "cafe pause coffee break",
        "🍕": "pizza repas", "🍺": "biere apero beer", "🍷": "vin apero wine", "🥂": "sante trinquer cheers", "🌍": "monde terre world", "☀️": "soleil beau temps sun",
        "🌧️": "pluie rain", "❄️": "neige froid snow", "🎄": "noel sapin christmas", "🐶": "chien dog", "🐱": "chat cat", "🏠": "maison home",
        "✈️": "avion voyage vol flight", "🚗": "voiture car", "🏖️": "vacances plage holiday beach", "💯": "cent parfait top", "🙌": "bravo victoire yes",
        "🤞": "bonne chance croiser luck", "🍀": "chance trefle luck", "💔": "rupture triste coeur", "🔗": "lien url link", "🗑️": "poubelle supprimer delete",
        "♻️": "recycler", "➡️": "suivant droite next right", "⬅️": "precedent gauche back left", "❓": "question", "❗": "important exclamation",
    ]

    static let symbols: [(String, String, String)] = [
        ("→", "flèche droite,suivant", "right arrow,next"), ("←", "flèche gauche,précédent", "left arrow,back"), ("↑", "flèche haut", "up arrow"),
        ("↓", "flèche bas", "down arrow"), ("↔", "flèche double horizontale", "left right arrow"), ("⇒", "double flèche droite,implique,donc", "double right arrow,implies"),
        ("⇔", "équivaut,double flèche", "if and only if,double arrow"), ("↗", "flèche en haut à droite,hausse", "up right arrow"), ("↘", "flèche en bas à droite,baisse", "down right arrow"),
        ("⌘", "commande,touche cmd", "command key,cmd"), ("⌥", "option,touche alt", "option key,alt"), ("⌃", "contrôle,touche ctrl", "control key,ctrl"),
        ("⇧", "majuscule,touche shift", "shift key"), ("↩", "entrée,retour,touche", "return key,enter"), ("⎋", "échap,touche esc", "escape key,esc"),
        ("⇥", "tabulation,touche tab", "tab key"), ("⌫", "effacer,touche suppr", "delete key,backspace"), ("⏏", "éjecter", "eject"),
        ("€", "euro,monnaie", "euro,currency"), ("$", "dollar,monnaie", "dollar,currency"), ("£", "livre sterling,monnaie", "pound sterling,currency"),
        ("¥", "yen,yuan,monnaie", "yen,yuan,currency"), ("₿", "bitcoin,monnaie", "bitcoin,currency"), ("¢", "centime", "cent"),
        ("≠", "différent de,maths", "not equal,math"), ("≈", "environ égal,à peu près,maths", "almost equal,approximately,math"), ("≤", "inférieur ou égal,maths", "less than or equal,math"),
        ("≥", "supérieur ou égal,maths", "greater than or equal,math"), ("±", "plus ou moins,maths", "plus minus,math"), ("×", "multiplié,fois,maths", "times,multiply,math"),
        ("÷", "divisé,division,maths", "divide,division,math"), ("−", "moins,soustraction,maths", "minus,math"), ("∞", "infini,maths", "infinity,math"),
        ("√", "racine carrée,maths", "square root,math"), ("∑", "somme,sigma,maths", "sum,sigma,math"), ("∫", "intégrale,maths", "integral,math"),
        ("∂", "dérivée partielle,maths", "partial derivative,math"), ("∆", "delta,différence,maths", "delta,difference,math"), ("∈", "appartient à,maths", "element of,math"),
        ("∅", "ensemble vide,maths", "empty set,math"), ("∀", "pour tout,maths", "for all,math"), ("∃", "il existe,maths", "there exists,math"),
        ("²", "au carré,exposant 2", "squared,superscript 2"), ("³", "au cube,exposant 3", "cubed,superscript 3"), ("½", "un demi,fraction", "one half,fraction"),
        ("¼", "un quart,fraction", "one quarter,fraction"), ("¾", "trois quarts,fraction", "three quarters,fraction"), ("‰", "pour mille", "per mille"),
        ("°", "degré,température", "degree,temperature"), ("µ", "micro,mu", "micro,mu"), ("π", "pi,grec", "pi,greek"), ("α", "alpha,grec", "alpha,greek"),
        ("β", "bêta,grec", "beta,greek"), ("γ", "gamma,grec", "gamma,greek"), ("δ", "delta minuscule,grec", "small delta,greek"), ("ε", "epsilon,grec", "epsilon,greek"),
        ("θ", "thêta,grec", "theta,greek"), ("λ", "lambda,grec", "lambda,greek"), ("σ", "sigma minuscule,grec", "small sigma,greek"), ("φ", "phi,grec", "phi,greek"),
        ("ω", "oméga,grec", "omega,greek"), ("Ω", "oméga majuscule,ohm,grec", "capital omega,ohm,greek"), ("©", "copyright,droits réservés", "copyright"),
        ("®", "marque déposée", "registered trademark"), ("™", "marque commerciale,trademark", "trademark"), ("§", "paragraphe,section,article", "section sign"),
        ("¶", "pied de mouche,paragraphe", "pilcrow,paragraph"), ("•", "puce,point,liste", "bullet,dot,list"), ("·", "point médian,inclusif", "middle dot"),
        ("…", "points de suspension", "ellipsis"), ("–", "tiret demi-cadratin,tiret moyen", "en dash"), ("—", "tiret cadratin,tiret long", "em dash"),
        ("«", "guillemet ouvrant,français", "left angle quote,french"), ("»", "guillemet fermant,français", "right angle quote,french"), ("“", "guillemet anglais ouvrant", "left double quote"),
        ("”", "guillemet anglais fermant", "right double quote"), ("’", "apostrophe typographique", "curly apostrophe"), ("\u{00A0}", "espace insécable", "non-breaking space"),
        ("É", "e majuscule accent aigu", "capital e acute"), ("È", "e majuscule accent grave", "capital e grave"), ("Ê", "e majuscule accent circonflexe", "capital e circumflex"),
        ("À", "a majuscule accent grave", "capital a grave"), ("Ç", "c majuscule cédille", "capital c cedilla"), ("Œ", "e dans l'o majuscule", "capital oe ligature"),
        ("œ", "e dans l'o", "oe ligature"), ("æ", "e dans l'a", "ae ligature"), ("ß", "eszett,allemand", "sharp s,eszett,german"), ("ñ", "n tilde,espagnol", "n tilde,spanish"),
        ("✓", "coche,validé", "check mark"), ("✗", "croix,faux", "ballot x,cross"), ("★", "étoile pleine", "black star"), ("☆", "étoile vide", "white star"),
        ("●", "rond plein", "black circle"), ("○", "rond vide", "white circle"), ("■", "carré plein", "black square"), ("□", "carré vide,case", "white square,box"),
        ("▶", "triangle droit,lecture", "right triangle,play"), ("♪", "note de musique", "music note"), ("№", "numéro", "numero sign"), ("†", "obèle,croix", "dagger"),
    ]
}

// MARK: - Vue

struct EmojiBrowser: View {
    @ObservedObject var model: LauncherModel
    static let columns = 12

    var body: some View {
        if model.emojis.isEmpty {
            Text(model.query.isEmpty ? "Chargement…" : "Aucun emoji ne correspond.").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.emojiRows) { row in
                            if let title = row.title {
                                Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6)
                                    .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 12).padding(.bottom, 4)
                            }
                            HStack(spacing: 2) {
                                ForEach(Array(row.items.enumerated()), id: \.offset) { column, entry in cell(entry, row.start + column) }
                                Spacer(minLength: 0)
                            }
                            .id(row.id)
                        }
                    }
                    .nacreChoice(model.selection)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                }
                .onChange(of: model.selection) { value in
                    if let row = model.emojiRows.last(where: { $0.start <= value }) { proxy.scrollTo(row.id) }
                }
            }
        }
    }

    private func cell(_ entry: EmojiEntry, _ index: Int) -> some View {
        let selected = index == model.selection
        return Text(entry.text == "\u{00A0}" ? "␣" : entry.text).font(.system(size: 27))
            .frame(width: 57, height: 48)
            .nacreSelection(selected, radius: 14)
            .contentShape(Rectangle())
            .onTapGesture { model.selection = index; model.perform(.primary) }
            .onHover { if $0 { model.selection = index } }
            .accessibilityLabel(entry.name)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.selection = index; model.perform(.primary) }
    }
}

/// Une rangée de la grille ; la première de chaque famille porte son titre.
struct EmojiRow: Identifiable {
    let title: String?
    /// Rang de sa première case dans la liste entière.
    let start: Int
    let items: [EmojiEntry]
    var id: Int { start }

    static func rows(_ sections: [EmojiSection], columns: Int = EmojiBrowser.columns) -> [EmojiRow] {
        var rows: [EmojiRow] = [], start = 0
        for section in sections {
            var i = 0
            while i < section.items.count {
                let items = Array(section.items[i..<min(i + columns, section.items.count)])
                rows.append(EmojiRow(title: i == 0 ? section.title : nil, start: start, items: items))
                i += items.count
                start += items.count
            }
        }
        return rows
    }

    /// ↑ ↓ dans une grille aux rangées inégales : même colonne, ou la dernière case si la rangée est plus courte.
    static func move(_ index: Int, by delta: Int, in rows: [EmojiRow]) -> Int {
        guard let at = rows.lastIndex(where: { $0.start <= index }) else { return 0 }
        let to = max(0, min(rows.count - 1, at + delta))
        guard to != at else { return index }
        return rows[to].start + min(index - rows[at].start, rows[to].items.count - 1)
    }
}
