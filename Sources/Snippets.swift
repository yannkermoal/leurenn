import AppKit
import SwiftUI

/// Un raccourci de texte : tapez le mot-clé n'importe où, il est remplacé par le texte.
struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var keyword: String
    var text: String
}

/// Raccourcis de texte (« ;mail » devient votre adresse). Rangés sur ce Mac, dans les réglages de l'app.
/// Variables : {date}, {heure}, {presse-papiers}.
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()
    private static let key = "snippets"

    @Published var snippets: [Snippet] {
        didSet {
            if let data = try? JSONEncoder().encode(snippets) { UserDefaults.standard.set(data, forKey: Self.key) }
            SnippetExpander.shared.refresh()
        }
    }

    init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        snippets = data.flatMap { try? JSONDecoder().decode([Snippet].self, from: $0) } ?? []
    }

    /// Raccourcis utilisables (mot-clé d'au moins 2 caractères, texte non vide).
    var active: [Snippet] {
        snippets.filter { $0.keyword.trimmingCharacters(in: .whitespaces).count >= 2 && !$0.text.isEmpty }
    }

    func add() { snippets.append(Snippet(keyword: ";", text: "")) }

    /// Le raccourci dont le mot-clé termine ce qui vient d'être tapé (le plus long gagne).
    static func match(_ typed: String, in snippets: [Snippet]) -> Snippet? {
        snippets.filter { typed.hasSuffix($0.keyword.trimmingCharacters(in: .whitespaces)) }
            .max { $0.keyword.count < $1.keyword.count }
    }

    /// Remplace {date}, {heure} et {presse-papiers}.
    static func expand(_ text: String, now: Date = Date(), clipboard: String? = NSPasteboard.general.string(forType: .string)) -> String {
        let fr = Locale(identifier: "fr_FR")
        return text
            .replacingOccurrences(of: "{date}", with: now.formatted(.dateTime.day().month(.wide).year().locale(fr)))
            .replacingOccurrences(of: "{heure}", with: now.formatted(.dateTime.hour().minute().locale(fr)))
            .replacingOccurrences(of: "{presse-papiers}", with: clipboard ?? "")
    }

    var launcherItems: [LauncherItem] {
        active.map { snippet in
            LauncherItem(id: "snippet:" + snippet.id.uuidString, title: snippet.keyword,
                         subtitle: snippet.text.replacingOccurrences(of: "\n", with: " ⏎ "), kind: "Texte",
                         icon: .symbol("text.badge.plus", .orange), keywords: ["texte", "snippet", "insérer", snippet.text]) {
                // Le lanceur se ferme d'abord : le texte va dans l'app d'avant.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    if !Paster.paste(Self.expand(snippet.text)) {
                        Toast.show(icon: "doc.on.clipboard", title: "Texte copié", message: "Collez-le avec ⌘V.", autoHide: 2.5)
                    }
                }
            }
        }
    }
}

/// Surveille la frappe (lecture seule, autorisation « Surveillance de l'entrée ») et remplace les mots-clés.
/// Ne tourne que s'il existe au moins un raccourci ; les champs de mot de passe ne sont jamais lus par macOS.
final class SnippetExpander {
    static let shared = SnippetExpander()

    private let monitor = KeyMonitor()
    private var typed = ""
    private var expanding = false

    func start() {
        monitor.onEvent = { [weak self] event in self?.handle(event) }
        refresh()
    }

    func refresh() {
        if Settings.shared.snippetsEnabled, !SnippetStore.shared.active.isEmpty { monitor.start() } else { monitor.stop() }
    }

    private func handle(_ event: NSEvent) {
        guard !expanding else { return }
        let flags = event.modifierFlags.intersection([.command, .control])
        // Raccourcis, flèches, ↩, ⇥, Échap : on repart de zéro.
        if !flags.isEmpty || [36, 48, 53, 76, 115, 116, 119, 121, 123, 124, 125, 126].contains(event.keyCode) {
            typed = ""
            return
        }
        if event.keyCode == 51 { typed = String(typed.dropLast()); return }
        guard let chars = event.characters, !chars.isEmpty,
              chars.unicodeScalars.allSatisfy({ $0.value >= 0x20 && !(0xF700...0xF8FF).contains($0.value) }) else { return }
        typed = String((typed + chars).suffix(40))
        guard let snippet = SnippetStore.match(typed, in: SnippetStore.shared.active) else { return }
        typed = ""
        replace(count: snippet.keyword.trimmingCharacters(in: .whitespaces).count, with: SnippetStore.expand(snippet.text))
    }

    /// Efface le mot-clé (⌫ simulés) puis colle le texte.
    private func replace(count: Int, with text: String) {
        guard AXIsProcessTrusted() else { Paster.askAccessibilityOnce(); return }
        expanding = true
        // La touche du dernier caractère n'est pas encore arrivée dans l'app : on laisse passer un instant.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            let source = CGEventSource(stateID: .combinedSessionState)
            for _ in 0..<count {
                CGEvent(keyboardEventSource: source, virtualKey: 51, keyDown: true)?.post(tap: .cghidEventTap)
                CGEvent(keyboardEventSource: source, virtualKey: 51, keyDown: false)?.post(tap: .cghidEventTap)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                _ = Paster.paste(text)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.expanding = false }
            }
        }
    }
}

/// Réglages › Presse-papiers : la liste des raccourcis de texte.
struct SnippetSettings: View {
    @ObservedObject var store = SnippetStore.shared

    var body: some View {
        ForEach($store.snippets) { $snippet in
            HStack(alignment: .top, spacing: 8) {
                TextField("Mot-clé", text: $snippet.keyword)
                    .font(.system(size: 12.5, design: .monospaced))
                    .frame(width: 96)
                TextField("Texte (variables : {date}, {heure}, {presse-papiers})", text: $snippet.text, axis: .vertical)
                    .lineLimit(1...4)
                Button { store.snippets.removeAll { $0.id == snippet.id } } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.top, 3)
            }
        }
        Button("Ajouter un raccourci de texte") { store.add() }
    }
}
