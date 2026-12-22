import AppKit
import SwiftUI

/// Langue de l'interface. Les textes sont écrits en français dans le code ; la traduction anglaise est dans
/// `Resources/en.lproj/Localizable.strings` (clé = texte français). Dans SwiftUI, `Text("…")`, `Button("…")`,
/// `Toggle("…")`, `Section("…")`… sont traduits d'eux-mêmes ; ailleurs, `String(localized: "…")`.
enum AppLanguage: String, CaseIterable, Identifiable {
    case auto, french, english

    var id: String { rawValue }

    /// Nom affiché dans le réglage (Français et English restent écrits dans leur langue).
    var title: String {
        switch self {
        case .auto: return String(localized: "Automatique (langue du Mac)")
        case .french: return "Français"
        case .english: return "English"
        }
    }

    static var chosen: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "") ?? .auto
    }

    /// Langue réellement utilisée par cette exécution de l'app.
    /// Vrai seulement si la table anglaise est bien là : sinon les textes restent en français, et les dates aussi.
    static let isEnglish: Bool = Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
        && Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en") != nil

    /// Enregistre le choix. macOS lit la langue d'une app à son lancement : il faut relancer.
    static func choose(_ language: AppLanguage) {
        let defaults = UserDefaults.standard
        defaults.set(language.rawValue, forKey: "appLanguage")
        switch language {
        case .auto: defaults.removeObject(forKey: "AppleLanguages")
        case .french: defaults.set(["fr"], forKey: "AppleLanguages")
        case .english: defaults.set(["en"], forKey: "AppleLanguages")
        }
    }

    /// Relance Touch Present (après un changement de langue).
    static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let path = Bundle.main.bundleURL.path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open \"\(path)\""]
        try? process.run()
        NSApp.terminate(nil)
    }

    /// Notes de version bilingues : la partie anglaise suit une ligne `<!-- en -->`.
    static func notes(_ markdown: String) -> String {
        let parts = markdown.components(separatedBy: "<!-- en -->")
        guard parts.count > 1 else { return markdown }
        return (isEnglish ? parts[1] : parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Réglage « Langue » (Réglages › Général) : les lignes de la section, posée dans la fenêtre des réglages.
struct LanguageSetting: View {
    @ViewState private var chosen = AppLanguage.chosen
    @ViewState private var changed = false

    var body: some View {
        Picker("Langue de Touch Present", selection: $chosen) {
            ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
        }
        .onChange(of: chosen) { value in
            AppLanguage.choose(value)
            changed = true
        }
        if changed {
            HStack {
                Text("La nouvelle langue s'applique au prochain lancement.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Relancer maintenant") { AppLanguage.relaunch() }
                    .buttonStyle(NacreButtonStyle(prominent: true))
            }
        }
    }
}

extension String {
    /// Consigne envoyée à une IA : quand l'app est en anglais, on demande la réponse en anglais.
    /// Les mots-clés de format (CONCLUSION:, ARGUMENT:, oui/partiel/non…) restent ceux de la consigne.
    var inAppLanguage: String {
        guard AppLanguage.isEnglish else { return self }
        let english = "en anglais (write in English, but keep the format keywords of these instructions exactly as written)"
        return replacingOccurrences(of: "en français", with: english).replacingOccurrences(of: "En français", with: "En anglais (in English)")
    }
}
