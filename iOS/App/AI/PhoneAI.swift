import Foundation
import Observation
import Security

/// L'IA de l'iPhone : votre clé API Claude, et qui répond, cet iPhone ou le Mac.
@MainActor
@Observable
final class PhoneAI {
    static let shared = PhoneAI(store: .current)

    private(set) var hasKey = false
    var model: String { didSet { settings.set(model, forKey: "claudeModel") } }
    /// Avec une clé, l'iPhone répond lui-même. Éteint : le Mac répond, et l'iPhone prend le relais s'il ne répond pas.
    var answersHere: Bool { didSet { settings.set(answersHere, forKey: "answersHere") } }

    private let store: KeyStore
    private let settings: UserDefaults
    private let session: URLSession

    init(store: KeyStore, settings: UserDefaults = .standard, session: URLSession = .shared) {
        self.store = store
        self.settings = settings
        self.session = session
        model = ClaudeWire.offered(settings.string(forKey: "claudeModel"))
        answersHere = settings.object(forKey: "answersHere") as? Bool ?? true
        hasKey = store.read() != nil
    }

    /// nil : aucune clé.
    var client: ClaudeClient? { client(model) }
    /// Celui qui rédige pendant l'écoute, s'il a été choisi à part.
    var listener: ClaudeClient? { client(settings.string(forKey: ListeningModel.key).flatMap { $0.isEmpty ? nil : ClaudeWire.offered($0) } ?? model) }

    func client(_ model: String) -> ClaudeClient? { hasKey ? store.read().map { ClaudeClient(key: $0, model: model, session: session) } : nil }

    /// Vérifie la clé auprès d'Anthropic, puis la range dans le trousseau. Une clé refusée n'est pas gardée.
    func use(_ raw: String) async throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-ant-"), !key.contains(where: \.isWhitespace) else {
            throw ClaudeClient.Failure(message: String(localized: "Ce n'est pas une clé API Claude : elle commence par « sk-ant- »."))
        }
        try await ClaudeClient(key: key, model: model, session: session).check()
        guard store.save(key) else { throw ClaudeClient.Failure(message: String(localized: "La clé n'a pas pu être enregistrée dans le trousseau.")) }
        hasKey = true
    }

    func forgetKey() {
        _ = store.save(nil)
        hasKey = false
    }

    /// La clé dans le trousseau de cet iPhone : elle n'est ni sauvegardée dans iCloud, ni envoyée au Mac. Lisible écran
    /// verrouillé après un premier déverrouillage : Siri et la montre s'en servent.
    struct KeyStore {
        var read: () -> String?
        /// nil : l'efface.
        var save: (String?) -> Bool

        static let current: KeyStore = {
            #if DEBUG
            // Essais face à la fausse IA : une fausse clé, en mémoire. Le trousseau n'est ni lu ni touché.
            if ClaudeClient.home.host() == "127.0.0.1", let fake = ProcessInfo.processInfo.environment["FAUSSE_CLE"] {
                var key: String? = fake
                return KeyStore { key } save: { key = $0; return true }
            }
            #endif
            return keychain
        }()

        static let keychain: KeyStore = {
            let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "TouchPresent.claude", kSecAttrAccount: "api-key"]
            return KeyStore {
                var out: CFTypeRef?
                let search = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
                guard SecItemCopyMatching(search as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
                return String(data: data, encoding: .utf8)
            } save: { key in
                SecItemDelete(item as CFDictionary)
                guard let key else { return true }
                let new = item.merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
                return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
            }
        }()
    }
}

extension String {
    /// Consigne pour l'IA dans la langue de l'app (écrites en français dans le code).
    var inAppLanguage: String {
        guard Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true else { return self }
        let english = "en anglais (write in English, but keep the format keywords of these instructions exactly as written)"
        return replacingOccurrences(of: "en français", with: english).replacingOccurrences(of: "En français", with: "En anglais (in English)")
    }
}
