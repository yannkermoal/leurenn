import AppKit
import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// Sous-titres traduits : la traduction d'Apple, faite sur le Mac (macOS 26 ou plus récent). Une langue se télécharge une fois dans
/// les réglages du Mac. Une seule traduction à la fois : si la phrase a changé entre-temps, la suivante part de sa dernière version.
final class CaptionTranslation {
    static let targetKey = "captionsTranslation", originalKey = "captionsOriginal"

    /// Langue lue par le public (« en ») ; vide : pas de traduction.
    static var target: String { UserDefaults.standard.string(forKey: targetKey) ?? "" }
    /// Garder aussi les mots prononcés, en plus petit.
    static var showsOriginal: Bool { UserDefaults.standard.bool(forKey: originalKey) }

    static var available: Bool { if #available(macOS 26, *) { return true } else { return false } }

    /// La langue parlée, celle de la dictée.
    static var source: String { Transcriber.locale.language.languageCode?.identifier ?? "fr" }

    /// Traduire a un sens : une langue choisie, différente de celle qu'on parle.
    static var isOn: Bool { available && !target.isEmpty && Locale.Language(identifier: target).languageCode?.identifier != source }

    enum Readiness { case ready, toDownload, impossible }

    static func readiness(of target: String) async -> Readiness {
        guard #available(macOS 26, *) else { return .impossible }
        switch await LanguageAvailability().status(from: .init(identifier: source), to: .init(identifier: target)) {
        case .installed: return .ready
        case .supported: return .toDownload
        default: return .impossible
        }
    }

    /// Langues proposées, dans l'ordre de leur nom : une seule par langue, sauf quand l'écriture change vraiment.
    static func languages() async -> [(id: String, name: String)] {
        guard #available(macOS 26, *) else { return [] }
        let locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        let known = await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
        return Set(known.map { ["zh-TW", "pt-PT"].contains($0) ? $0 : $0.components(separatedBy: "-")[0] })
            .filter { $0 != source }
            .map { ($0, locale.localizedString(forIdentifier: $0)?.localizedCapitalized ?? $0) }
            .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    static func openDownloads() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    // MARK: Traduction en direct

    /// Phrase prononcée → sa traduction. Les phrases closes y restent le temps d'être affichées.
    private var known: [String: String] = [:]
    private var last = ""
    private var waiting: [String] = []
    private var working = false
    private let translate: (String) async -> String?
    private let changed: () -> Void

    /// `translate` : remplacé dans les essais.
    init(translate: ((String) async -> String?)? = nil, changed: @escaping () -> Void) {
        self.changed = changed
        if let translate { self.translate = translate; return }
        guard #available(macOS 26, *) else { self.translate = { _ in nil }; return }
        let session = TranslationSession(installedSource: .init(identifier: Self.source), target: .init(identifier: Self.target))
        // La première traduction charge le modèle (deux secondes) : autant que ce ne soit pas la première phrase.
        Task { _ = try? await session.translate("Bonjour") }
        self.translate = { try? await session.translate($0).targetText }
    }

    /// Ce que le public lit. La phrase en cours garde sa dernière traduction en attendant la suivante.
    func shown(done: [String], current: String) -> (done: [String], current: String) {
        (done.map { known[$0] ?? "" }, current.isEmpty ? "" : known[current] ?? last)
    }

    /// À chaque mot nouveau. `closed` : phrases terminées ; la phrase en cours passe après elles.
    func update(done: [String], current: String) {
        known = known.filter { done.contains($0.key) || $0.key == current }
        // Une phrase qui vient de se clore garde sa traduction partielle jusqu'à la définitive.
        if current.isEmpty { last = "" }
        waiting = (done + [current]).filter { !$0.isEmpty && known[$0] == nil }
        next()
    }

    private func next() {
        guard !working, let text = waiting.first else { return }
        working = true
        Task { @MainActor in
            let result = await self.translate(text)
            self.working = false
            let stillShown = self.waiting.contains(text)
            self.waiting.removeAll { $0 == text }
            if let result {
                if stillShown { self.known[text] = result }
                self.last = result
                self.changed()
            }
            self.next()
        }
    }
}

/// Réglages › Projecteur, loupe, minuteur › Sous-titres en direct.
struct CaptionTranslationSetting: View {
    @AppStorage(CaptionTranslation.targetKey) private var target = ""
    @AppStorage(CaptionTranslation.originalKey) private var original = false
    @ViewState private var languages: [(id: String, name: String)] = []
    @ViewState private var readiness: CaptionTranslation.Readiness?

    var body: some View {
        if CaptionTranslation.available {
            Picker("Traduire les sous-titres en", selection: $target) {
                Text("Ne pas traduire").tag("")
                ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
                // La langue choisie reste affichée le temps de lire la liste.
                if !target.isEmpty, !languages.contains(where: { $0.id == target }) { Text(target).tag(target) }
            }
            .task(id: target) {
                if languages.isEmpty { languages = await CaptionTranslation.languages() }
                readiness = target.isEmpty ? nil : await CaptionTranslation.readiness(of: target)
                LiveCaptions.shared.translationChanged()
            }
            if !target.isEmpty {
                if readiness == .toDownload {
                    HStack(spacing: 10) {
                        Label("Cette langue se télécharge une fois : Langue et région › Langues de traduction.", systemImage: "arrow.down.circle")
                            .font(.system(size: 12)).foregroundStyle(.orange)
                        Spacer(minLength: 8)
                        Button("Ouvrir les réglages du Mac") { CaptionTranslation.openDownloads() }.fixedSize()
                    }
                }
                Toggle("Garder aussi les mots prononcés", isOn: $original)
            }
        } else {
            Text("La traduction des sous-titres demande macOS 26 ou plus récent.").foregroundStyle(.secondary)
        }
    }
}
