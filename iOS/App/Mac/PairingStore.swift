import Foundation
import Security

/// Le secret du QR code reste dans le trousseau. Lisible écran verrouillé, pour les boutons de l'écran verrouillé.
enum PairingStore {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "TouchPresent.remote", kSecAttrAccount: "mac",
    ]

    static func load() -> RemoteLink? {
        var item: CFTypeRef?
        let search = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(RemoteLink.self, from: data)
    }

    static func save(_ link: RemoteLink?) {
        SecItemDelete(query as CFDictionary)
        guard let link, let data = try? JSONEncoder().encode(link) else { return }
        let item = query.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }
}
