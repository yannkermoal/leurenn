import CryptoKit
import Foundation
import Network
import Security

/// Liaison chiffrée entre le Mac et l'app iPhone. Fichier commun aux deux apps.
/// Le QR code porte un secret tiré au sort à chaque ouverture de la télécommande (ou gardé, si le Mac reste relié à
/// l'iPhone) : il sert de clé partagée à TLS. Seul un téléphone qui a vu ce QR code peut se connecter, et personne sur le Wi-Fi ne lit les notes.
struct RemoteLink: Codable, Equatable {
    var host: String
    var port: UInt16
    var secret: String
    /// Nom du Mac sur le réseau (« mon-mac.local ») : son adresse change d'un Wi-Fi à l'autre, pas son nom.
    var name: String?
    /// Ses autres adresses. Celle de Tailscale ne change jamais et marche de partout, si l'iPhone y est aussi.
    var others: [String]?

    init(host: String, port: UInt16, secret: String, name: String? = nil, others: [String]? = nil) {
        self.host = host
        self.port = port
        self.secret = secret
        self.name = name
        self.others = others
    }

    /// Où chercher le Mac, la dernière adresse qui a marché en tête.
    var routes: [String] {
        var seen = Set<String>()
        return ([host] + (others ?? []) + [name].compactMap { $0 }).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Adresse lue dans le QR code : « http://ip:port/?t=…#s=port chiffré&k=secret&a=autre adresse ».
    /// Le secret suit le « # » : un navigateur garde cette partie pour lui et ne l'envoie jamais sur le réseau.
    init?(address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: trimmed), url.scheme == "http" || url.scheme == "https",
              let host = url.host, !host.isEmpty, let fragment = url.fragment else { return nil }
        var parts = URLComponents()
        parts.query = fragment
        let values = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard let port = values["s"].flatMap(UInt16.init), port > 0,
              let secret = values["k"], secret.count >= Self.secretLength else { return nil }
        let others = (values["a"] ?? "").split(separator: ",").map(String.init).prefix(4)
        self.init(host: host, port: port, secret: secret, others: others.isEmpty ? nil : Array(others))
    }

    /// Fin de l'adresse du QR code, après l'adresse de la page du téléphone.
    var fragment: String { "#s=\(port)&k=\(secret)" + (others.map { "&a=" + $0.joined(separator: ",") } ?? "") }

    /// Une adresse du réseau privé Tailscale : 100.64.0.0/10.
    static func isTailscale(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
    }

    static let secretLength = 24
    static let defaultPort: UInt16 = 47_232

    /// Réglages réseau des deux côtés : TLS 1.2 avec clé partagée (la seule version où Apple la propose).
    static func parameters(secret: String) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(secret.utf8)),
                                         salt: Data("Touch Present".utf8), info: Data("remote v1".utf8), outputByteCount: 32)
        let keyData = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("touch-present-remote".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, keyData as __DispatchData, identity as __DispatchData)
        if let suite = tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256)) {
            sec_protocol_options_append_tls_ciphersuite(options, suite)
        }
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        // La clé est exigée à chaque connexion. Sinon, TLS reprend la session précédente sans la redemander, et un
        // téléphone relié avant une relance de la télécommande garderait l'accès.
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 4
        return NWParameters(tls: tls, tcp: tcp)
    }
}
