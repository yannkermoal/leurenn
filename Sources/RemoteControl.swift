import AppKit
import CoreImage.CIFilterBuiltins
import Network
import SwiftUI
import SystemConfiguration

/// Télécommande sur iPhone (ou tout téléphone) : une page web servie par le Mac, sur le réseau local.
/// Scannez le QR code, rien à installer. Diapo suivante / précédente (dans le diaporama de Leurenn,
/// ou Keynote, PowerPoint, un PDF… par les flèches du clavier), notes de l'orateur, minuteur, dessin.
/// Chaque ouverture crée un code secret dans l'adresse : sans lui, le Mac ne répond pas.
/// L'app iPhone lit le même QR code et passe par une liaison chiffrée (`RemoteLink`).
final class RemoteControl: ObservableObject {
    static let shared = RemoteControl()

    @Published private(set) var isOn = false
    @Published private(set) var address: String?
    @Published private(set) var clients = 0
    /// Ce Mac est aussi joignable par Tailscale, hors de son Wi-Fi.
    @Published private(set) var onTailscale = false
    /// L'iPhone peut joindre ce Mac par Tailscale. Éteint, le Mac n'y répond plus du tout.
    @Published private(set) var usesTailscale = UserDefaults.standard.object(forKey: "remoteUsesTailscale") as? Bool ?? true
    /// Dernière demande de l'app iPhone : par quel réseau, et quand.
    @Published private(set) var lastCall: (tailscale: Bool, time: Date)?
    /// Adresse de la page publique des questions (sans les commandes de la télécommande).
    @Published private(set) var publicAddress: String?
    @Published private(set) var questions: [Question] = []
    private var listener: NWListener?
    /// Entrée chiffrée, réservée à l'app iPhone : la clé est dans le QR code.
    private var secureListener: NWListener?
    private var secret = ""
    private var secureAttempts = 0
    /// L'iPhone retrouve ce Mac sans nouveau QR code, même télécommande fermée : la liaison chiffrée s'ouvre avec
    /// Leurenn et garde sa clé. Éteint par défaut.
    @Published private(set) var staysLinked = UserDefaults.standard.bool(forKey: "remoteStaysLinked")
    var keyStore = LinkKeyStore.keychain
    private(set) var token = ""
    private(set) var publicToken = ""
    private var lastAsk: [String: Date] = [:]
    private var nextQuestionID = 1

    struct Question: Identifiable, Equatable {
        let id: Int
        let text: String
        var votes = 0
        var voters: Set<String> = []
        var answered = false
        let time = Date()
    }
    private var window: NSPanel?
    private var lastSeen: [String: Date] = [:]
    private let queue = DispatchQueue(label: "TouchPresent.remote")

    func toggle() { isOn ? stop() : start() }

    /// Onglet ouvert dans la fenêtre : la télécommande, ou le QR code des questions du public.
    let tab = RemoteTab()

    private var showsWindowWhenReady = true

    /// `window: false` : sans fenêtre (le QR code est déjà sur les diapos).
    func start(audience: Bool = false, window: Bool = true) {
        tab.audience = audience
        showsWindowWhenReady = window
        guard !isOn else { if window { showWindow() }; return }
        token = Self.makeToken()
        publicToken = Self.makeToken()
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: 47_231) ?? .any)
        } catch {
            guard let any = try? NWListener(using: parameters) else {
                Toast.show(icon: "iphone.slash", title: String(localized: "Télécommande"), message: error.localizedDescription, autoHide: 5)
                return
            }
            listener = any
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self else { return }
                switch state {
                case .ready:
                    self.updateAddresses()
                    if self.showsWindowWhenReady { self.showWindow() }
                case .failed(let error):
                    Toast.show(icon: "iphone.slash", title: String(localized: "Télécommande"), message: error.localizedDescription, autoHide: 5)
                    self.stop()
                default: break
                }
            }
        }
        listener.start(queue: queue)
        self.listener = listener
        if secureListener == nil {
            let kept = staysLinked ? keyStore.read() : nil
            secret = kept ?? Self.makeToken(length: RemoteLink.secretLength)
            if staysLinked, kept == nil { _ = keyStore.save(secret) }
            startSecure()
        }
        isOn = true
    }

    /// Même service, chiffré. S'il ne démarre pas, la page du navigateur marche quand même.
    private func startSecure() {
        let parameters = RemoteLink.parameters(secret: secret)
        parameters.allowLocalEndpointReuse = true
        // En IPv4 : l'écoute par défaut (IPv6 et IPv4 ensemble) ne répond pas sur l'adresse Tailscale du Mac.
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        // Port pris (l'app vient de redémarrer, par exemple) : quelques essais, puis un autre port, que le QR code indique.
        let port = secureAttempts < 4 ? NWEndpoint.Port(rawValue: RemoteLink.defaultPort) ?? .any : .any
        guard let listener = try? NWListener(using: parameters, on: port) else { return }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection, secure: true) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            DispatchQueue.main.async {
                guard let self, let listener, self.secureListener === listener else { return }
                switch state {
                case .ready: self.secureAttempts = 0
                case .failed:
                    listener.cancel()
                    self.secureListener = nil
                    self.secureAttempts += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + (self.secureAttempts < 6 ? 0.7 : 30)) { [weak self] in
                        guard let self, self.secureListener == nil, self.isOn || self.staysLinked else { return }
                        self.startSecure()
                    }
                default: break
                }
                self.updateAddresses()
            }
        }
        listener.start(queue: queue)
        secureListener = listener
    }

    /// Au lancement de Leurenn, si l'iPhone doit rester relié.
    func openLinkAtLaunch() {
        guard staysLinked, secureListener == nil, let kept = keyStore.read() else { return }
        secret = kept
        startSecure()
    }

    /// Allumé : l'iPhone déjà relié le reste. Éteint : la clé change tout de suite, et il faut un nouveau QR code.
    func setStaysLinked(_ on: Bool) {
        guard on != staysLinked else { return }
        if on {
            // Demandé depuis les réglages, télécommande jamais ouverte : la clé n'existe pas encore.
            if secret.isEmpty { secret = Self.makeToken(length: RemoteLink.secretLength) }
            guard keyStore.save(secret) else {
                Toast.show(icon: "key.slash", title: String(localized: "Télécommande"),
                           message: String(localized: "La clé n'a pas pu être enregistrée dans le trousseau."), autoHide: 5)
                return
            }
        } else {
            _ = keyStore.save(nil)
            secureListener?.cancel()
            secureListener = nil
            secret = Self.makeToken(length: RemoteLink.secretLength)
            if isOn { startSecure() }
        }
        staysLinked = on
        UserDefaults.standard.set(on, forKey: "remoteStaysLinked")
        if on, secureListener == nil { startSecure() }
        updateAddresses()
    }

    func setUsesTailscale(_ on: Bool) {
        usesTailscale = on
        UserDefaults.standard.set(on, forKey: "remoteUsesTailscale")
        updateAddresses()
    }

    /// Tailscale s'allume et s'éteint hors de l'app : à relire quand un écran l'affiche.
    func refreshTailscale() {
        let now = Self.tailscaleIPv4() != nil
        if now != onTailscale { updateAddresses() }
    }

    /// Les adresses que ce Mac donne à l'iPhone : réseau local, puis Tailscale s'il est permis.
    private var routes: [String] {
        [Self.localIPv4(), Self.tailscaleIPv4()].compactMap { $0 }.reduce(into: []) { list, ip in
            if !list.contains(ip), usesTailscale || ip != Self.tailscaleIPv4() { list.append(ip) }
        }
    }

    private func updateAddresses() {
        onTailscale = Self.tailscaleIPv4() != nil
        let routes = self.routes
        guard let port = listener?.port?.rawValue, port > 0, let ip = routes.first else {
            address = nil
            publicAddress = nil
            return
        }
        let elsewhere = Array(routes.dropFirst())
        let link = secureListener?.port.map { RemoteLink(host: ip, port: $0.rawValue, secret: secret, others: elsewhere.isEmpty ? nil : elsewhere) }
        address = "http://\(ip):\(port)/?t=\(token)" + (link.map { $0.port > 0 ? $0.fragment : "" } ?? "")
        publicAddress = "http://\(ip):\(port)/q?p=\(publicToken)"
    }

    func stop() {
        if SlideShow.shared.showsAudienceQR { SlideShow.shared.toggleAudienceQR() }
        listener?.cancel()
        listener = nil
        if !staysLinked {
            secureListener?.cancel()
            secureListener = nil
        }
        isOn = false
        address = nil
        publicAddress = nil
        clients = 0
        window?.orderOut(nil)
        window = nil
    }

    static func makeToken(length: Int = 12) -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    // MARK: HTTP minimal

    private func accept(_ connection: NWConnection, secure: Bool = false) {
        // Refusé avant tout échange : l'iPhone passe aussitôt à l'adresse suivante. Le réglage est relu à la source,
        // cette file n'est pas celle de l'écran.
        if case .hostPort(.ipv4(let ip), _) = connection.endpoint, RemoteLink.isTailscale("\(ip)".components(separatedBy: "%")[0]),
           UserDefaults.standard.object(forKey: "remoteUsesTailscale") as? Bool == false {
            connection.cancel()
            return
        }
        connection.start(queue: queue)
        receive(connection, buffer: Data(), secure: secure)
    }

    private func receive(_ connection: NWConnection, buffer: Data, secure: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                // Seule l'app iPhone envoie un contenu (questions, post-it) : on attend qu'il soit complet.
                let body = Data(buffer[end.upperBound...]), length = secure ? Self.contentLength(head) : 0
                guard length <= Self.maxBody else { connection.cancel(); return }
                if body.count < length {
                    if complete || error != nil { connection.cancel() } else { self.receive(connection, buffer: buffer, secure: secure) }
                    return
                }
                let peer = (connection.endpoint.debugDescription.components(separatedBy: ":").first) ?? "?"
                // L'adresse du Mac par laquelle ce téléphone est passé : c'est elle qu'il retiendra.
                var via: String?
                if case .hostPort(.ipv4(let ip), _)? = connection.currentPath?.localEndpoint { via = "\(ip)".components(separatedBy: "%")[0] }
                DispatchQueue.main.async {
                    let send = { (response: Data) in
                        connection.send(content: response, contentContext: .finalMessage, isComplete: true,
                                        completion: .contentProcessed { _ in connection.cancel() })
                    }
                    if secure, let via { self.noteCall(tailscale: RemoteLink.isTailscale(via)) }
                    if secure, let request = Self.request(head, body), PhoneRoutes.handle(request, { send(Self.http($0)) }) { return }
                    send(self.respond(to: head, peer: peer, secure: secure, via: via))
                }
            } else if complete || error != nil || buffer.count > 16_384 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer, secure: secure)
            }
        }
    }

    private static let maxBody = 8_000_000

    /// L'iPhone demande chaque seconde : l'écran n'est prévenu que si le réseau change, ou de temps en temps.
    private func noteCall(tailscale: Bool) {
        if let last = lastCall, last.tailscale == tailscale, -last.time.timeIntervalSinceNow < 30 { return }
        lastCall = (tailscale, Date())
    }

    private static func contentLength(_ head: String) -> Int {
        head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }.map { max(0, $0) } ?? 0
    }

    /// Chemin et paramètres de la première ligne : « GET /chemin?a=b HTTP/1.1 ».
    private static func request(_ head: String, _ body: Data = Data()) -> PhoneRequest? {
        let parts = (head.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "POST", let components = URLComponents(string: String(parts[1])) else { return nil }
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        return PhoneRequest(path: components.path, query: query, body: body)
    }

    /// Réponse à une requête « GET /chemin?t=…&c=… ». `secure` : arrivée par la liaison chiffrée, donc déjà
    /// authentifiée par la clé du QR code (pas de code dans l'adresse).
    func respond(to head: String, peer: String, secure: Bool = false, via: String? = nil) -> Data {
        guard let request = Self.request(head) else { return Self.http(400, "text/plain", String(localized: "Requête invalide")) }
        let query = request.query
        let presenter = secure || (!token.isEmpty && query["t"] == token)
        let audience = !publicToken.isEmpty && query["p"] == publicToken
        // Page publique : poser une question, voter. Jamais les commandes de la télécommande.
        switch request.path {
        case "/q" where audience:
            return Self.http(200, "text/html; charset=utf-8", Self.publicPage)
        case "/questions" where audience || presenter:
            return Self.http(200, "application/json", questionsJSON(for: peer))
        case "/ask" where audience:
            ask(query["text"] ?? "", from: peer)
            return Self.http(200, "application/json", questionsJSON(for: peer))
        case "/vote" where audience:
            vote(Int(query["id"] ?? "") ?? -1, from: peer)
            return Self.http(200, "application/json", questionsJSON(for: peer))
        case "/answer" where presenter:
            if let i = questions.firstIndex(where: { $0.id == Int(query["id"] ?? "") }) { questions[i].answered.toggle() }
            return Self.http(200, "application/json", questionsJSON(for: peer))
        default: break
        }
        guard presenter else { return Self.http(403, "text/plain", String(localized: "Code de la télécommande manquant ou périmé.")) }
        lastSeen[peer] = Date()
        clients = lastSeen.values.filter { Date().timeIntervalSince($0) < 6 }.count
        switch request.path {
        case "/":
            return Self.http(200, "text/html; charset=utf-8", Self.page)
        case "/state":
            return Self.http(200, "application/json", stateJSON(secure: secure, via: via))
        case "/cmd":
            perform(query["c"] ?? "")
            return Self.http(200, "application/json", stateJSON(secure: secure))
        default:
            return Self.http(404, "text/plain", String(localized: "Introuvable"))
        }
    }

    // MARK: Questions du public

    func ask(_ raw: String, from peer: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard (3...280).contains(text.count), questions.count < 300 else { return }
        // Une question toutes les 15 s par appareil, pas de doublon.
        if let last = lastAsk[peer], Date().timeIntervalSince(last) < 15 { return }
        guard !questions.contains(where: { $0.text.lowercased() == text.lowercased() }) else { return }
        lastAsk[peer] = Date()
        questions.append(Question(id: nextQuestionID, text: text, votes: 1, voters: [peer]))
        nextQuestionID += 1
    }

    func toggleAnswered(_ id: Int) {
        if let i = questions.firstIndex(where: { $0.id == id }) { questions[i].answered.toggle() }
    }

    func vote(_ id: Int, from peer: String) {
        guard let i = questions.firstIndex(where: { $0.id == id }), !questions[i].voters.contains(peer) else { return }
        questions[i].voters.insert(peer)
        questions[i].votes += 1
    }

    /// Questions sans réponse d'abord, les plus votées en tête.
    var ranked: [Question] {
        questions.sorted { a, b in
            if a.answered != b.answered { return !a.answered }
            if a.votes != b.votes { return a.votes > b.votes }
            return a.time < b.time
        }
    }

    func questionsJSON(for peer: String) -> String {
        let list: [[String: Any]] = ranked.map {
            ["id": $0.id, "text": $0.text, "votes": $0.votes, "answered": $0.answered, "mine": $0.voters.contains(peer)]
        }
        let data = (try? JSONSerialization.data(withJSONObject: ["questions": list])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    func perform(_ command: String) {
        let show = SlideShow.shared
        switch command {
        case "next": show.isOn ? show.next() : Self.sendKey(124)
        case "prev": show.isOn ? show.previous() : Self.sendKey(123)
        case "first": show.isOn ? show.go(to: 0) : Self.sendKey(115)
        case "draw": OverlayManager.shared.toggleDrawing()
        case "clear": OverlayManager.shared.clearDrawings()
        case "timer": OverlayManager.shared.timer.toggle()
        case "captions": LiveCaptions.shared.toggle()
        case "spotlight": OverlayManager.shared.toggleSpotlight()
        case "qr": SlideShow.shared.toggleAudienceQR()
        default: break
        }
    }

    func stateJSON(secure: Bool = false, via: String? = nil) -> String {
        let show = SlideShow.shared
        let timer = OverlayManager.shared.timer
        var state: [String: Any] = [
            "slideshow": show.isOn,
            "elapsed": Int(timer.elapsed),
            "timerRunning": timer.isRunning,
            "drawing": OverlayManager.shared.isDrawing,
            "captions": LiveCaptions.shared.showsCaptions,
            "questions": questions.filter { !$0.answered }.count,
            "audienceQR": show.showsAudienceQR,
        ]
        // Compte à rebours : secondes restantes, négatives une fois le temps dépassé.
        if let remaining = timer.remaining { state["remaining"] = Int(remaining.rounded(.up)) }
        if secure {
            state["mac"] = Host.current().localizedName ?? "Mac"
            state["linked"] = staysLinked
            state["notebook"] = MainActor.assumeIsolated { PhoneNotebook.revision }
            state["shelf"] = MainActor.assumeIsolated { PhoneFiles.revision }
            state["listening"] = MainActor.assumeIsolated { ListeningMode.shared.isOn }
            // Où retrouver ce Mac la prochaine fois : son adresse du moment, et son nom, qui ne change pas.
            state["host"] = via ?? Self.localIPv4()
            state["routes"] = routes
            state["name"] = (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" }
        }
        if show.isOn, let slide = show.current {
            state["index"] = show.index + 1
            state["count"] = show.slides.count
            state["title"] = slide.title ?? ""
            state["notes"] = slide.notes.joined(separator: "\n")
            if show.slides.indices.contains(show.index + 1) { state["next"] = show.slides[show.index + 1].title ?? "" }
        }
        let data = (try? JSONSerialization.data(withJSONObject: state)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func sendKey(_ code: CGKeyCode) {
        guard AXIsProcessTrusted() else { Paster.askAccessibilityOnce(); return }
        SyntheticKey.post(code)
    }

    private static func http(_ reply: PhoneReply) -> Data {
        switch reply {
        case .json(let value): return http(200, "application/json", (try? JSONEncoder().encode(value)) ?? Data("{}".utf8))
        case .file(let data, let type): return http(200, type, data)
        case .invalid: return http(400, "text/plain", String(localized: "Requête invalide"))
        case .missing: return http(404, "text/plain", String(localized: "Introuvable"))
        case .tooLarge: return http(413, "text/plain", String(localized: "Trop lourd"))
        }
    }

    private static func http(_ status: Int, _ type: String, _ body: String) -> Data { http(status, type, Data(body.utf8)) }

    private static func http(_ status: Int, _ type: String, _ bytes: Data) -> Data {
        let reason = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 413: "Content Too Large"][status] ?? "OK"
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(bytes.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + bytes
    }

    /// Adresse IPv4 du Mac sur le réseau local (Wi-Fi ou Ethernet).
    static func localIPv4() -> String? {
        let all = addresses()
        return (all.first { $0.name.hasPrefix("en") } ?? all.first)?.ip
    }

    /// Adresse du Mac sur Tailscale, s'il y est connecté : toujours la même, d'un réseau à l'autre.
    static func tailscaleIPv4() -> String? { addresses().first { $0.name.hasPrefix("utun") && RemoteLink.isTailscale($0.ip) }?.ip }

    /// Les adresses IPv4 du Mac, et l'interface de chacune.
    private static func addresses() -> [(name: String, ip: String)] {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }
        var candidates: [(name: String, ip: String)] = []
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(item.pointee.ifa_flags)
            guard let addr = item.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let name = String(cString: item.pointee.ifa_name)
                let ip = String(cString: host)
                if !ip.hasPrefix("169.254") { candidates.append((name, ip)) }
            }
        }
        return candidates
    }

    // MARK: Fenêtre du QR code

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    private func showWindow() {
        if let window { window.orderFrontRegardless(); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 540),
                            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = String(localized: "Télécommande")
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: RemoteControlView(remote: self).environment(\.colorScheme, .dark))
        panel.center()
        panel.orderFrontRegardless()
        window = panel
    }

    func hideWindow() { window?.orderOut(nil); window = nil }

    // MARK: Page du téléphone

    static let page = """
    <!doctype html><html lang="\(AppLanguage.isEnglish ? "en" : "fr")"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <meta name="apple-mobile-web-app-capable" content="yes"><title>Leurenn</title>
    <style>
    :root{color-scheme:dark}*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
    body{margin:0;font:16px -apple-system,system-ui,sans-serif;background:#09090f;color:#f2f2f7;
    min-height:100vh;display:flex;flex-direction:column;padding:env(safe-area-inset-top) 16px calc(16px + env(safe-area-inset-bottom))}
    header{display:flex;justify-content:space-between;align-items:center;padding:14px 2px}
    .brand{font-weight:700;letter-spacing:.2px}.timer{font:600 20px ui-rounded,-apple-system;font-variant-numeric:tabular-nums}
    .card{background:#15151f;border:1px solid #ffffff14;border-radius:22px;padding:16px;margin-bottom:12px}
    .count{color:#9b9bb0;font-size:13px}.title{font-size:22px;font-weight:700;margin:4px 0 2px}
    .next{color:#9b9bb0;font-size:14px}.notes{white-space:pre-wrap;font-size:17px;line-height:1.4;color:#d9d9e6;min-height:40px}
    .nav{display:grid;grid-template-columns:1fr 2fr;gap:12px;flex:1;min-height:220px;margin-bottom:12px}
    button{border:0;border-radius:24px;color:#fff;font:600 18px -apple-system;background:#1d1d2a}
    button:active{transform:scale(.97);background:#2a2a3c}
    .go{background:linear-gradient(135deg,#7cf9ff33,#b08cff55,#ff8ad933);border:1px solid #ffffff22;font-size:22px}
    .tools{display:grid;grid-template-columns:repeat(4,1fr);gap:10px}.tools button{height:62px;font-size:13px}
    .on{background:#b08cff55}.muted{color:#9b9bb0;font-size:13px;text-align:center;margin-top:10px}
    </style></head><body>
    <header><span class="brand">Leurenn</span><span class="timer" id="timer">00:00</span></header>
    <div class="card"><div class="count" id="count">\(String(localized: "Keynote, PowerPoint, PDF… : les flèches du Mac"))</div>
    <div class="title" id="title"></div><div class="next" id="next"></div></div>
    <div class="card notes" id="notes"></div>
    <div class="nav"><button onclick="cmd('prev')">◀︎</button><button class="go" onclick="cmd('next')">\(String(localized: "Suivante")) ▶︎</button></div>
    <div class="tools"><button id="draw" onclick="cmd('draw')">✏️<br>\(String(localized: "Dessin (bouton)", defaultValue: "Dessin"))</button>
    <button onclick="cmd('clear')">🧽<br>\(String(localized: "Effacer"))</button>
    <button id="timerBtn" onclick="cmd('timer')">⏱<br>\(String(localized: "Minuteur"))</button>
    <button id="captions" onclick="cmd('captions')">💬<br>\(String(localized: "Sous-titres"))</button></div>
    <div class="card" id="qcard" style="display:none;margin-top:12px"><div class="count">\(String(localized: "Questions du public"))
    <button style="float:right;height:28px;font-size:12px;padding:0 10px" onclick="cmd('qr')">\(String(localized: "QR à l'écran"))</button></div>
    <div id="qlist"></div></div>
    <div class="muted" id="status"></div>
    <script>
    async function questions(){try{const r=await fetch('/questions?t='+t,{cache:'no-store'});const d=await r.json();
    const q=d.questions||[];$('qcard').style.display='block';const l=$('qlist');l.innerHTML='';
    if(!q.length){l.textContent='\(String(localized: "Aucune question pour l’instant."))';l.className='next';return}l.className='';
    q.slice(0,8).forEach(x=>{const row=document.createElement('div');row.style.cssText='display:flex;gap:10px;align-items:center;padding:8px 0;border-top:1px solid #ffffff10'+(x.answered?';opacity:.45':'');
    const v=document.createElement('b');v.textContent='▲ '+x.votes;v.style.minWidth='44px';const tx=document.createElement('span');tx.textContent=x.text;tx.style.flex='1';
    const b=document.createElement('button');b.textContent=x.answered?'↺':'✓';b.style.cssText='height:34px;width:40px;font-size:15px';
    b.onclick=()=>fetch('/answer?t='+t+'&id='+x.id).then(questions);row.append(v,tx,b);l.append(row)})}catch(e){}}
    const t=new URLSearchParams(location.search).get('t');
    const $=id=>document.getElementById(id);
    function fmt(s){const m=Math.floor(s/60),r=s%60;return String(m).padStart(2,'0')+':'+String(r).padStart(2,'0')}
    function show(s){$('timer').textContent=fmt(s.elapsed||0);
    if(s.slideshow){$('count').textContent='\(String(localized: "Diapo")) '+s.index+' / '+s.count;$('title').textContent=s.title||'';
    $('next').textContent=s.next!==undefined?'\(String(localized: "Ensuite :")) '+(s.next||'—'):'\(String(localized: "Dernière diapo"))';$('notes').textContent=s.notes||'\(String(localized: "Pas de note pour cette diapo."))';}
    else{$('count').textContent='\(String(localized: "Keynote, PowerPoint, PDF… : les flèches du Mac"))';$('title').textContent='';$('next').textContent='';
    $('notes').textContent='\(String(localized: "Lancez un diaporama depuis un post-it pour voir vos notes ici."))';}
    $('draw').classList.toggle('on',!!s.drawing);$('timerBtn').classList.toggle('on',!!s.timerRunning);
    $('captions').classList.toggle('on',!!s.captions);$('status').textContent='\(String(localized: "Connecté au Mac"))';}
    async function get(path){try{const r=await fetch(path+(path.includes('?')?'&':'?')+'t='+t,{cache:'no-store'});
    if(!r.ok)throw 0;show(await r.json())}catch(e){$('status').textContent='\(String(localized: "Mac injoignable : même Wi-Fi ?"))'}}
    function cmd(c){if(navigator.vibrate)navigator.vibrate(10);get('/cmd?c='+c)}
    get('/state');setInterval(()=>get('/state'),1000);questions();setInterval(questions,2500);
    </script></body></html>
    """
}

extension RemoteControl {
    static let publicPage = """
    <!doctype html><html lang="\(AppLanguage.isEnglish ? "en" : "fr")"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1"><title>\(String(localized: "Questions"))</title>
    <style>:root{color-scheme:dark}*{box-sizing:border-box}body{margin:0;font:16px -apple-system,system-ui,sans-serif;
    background:#09090f;color:#f2f2f7;padding:18px 16px calc(18px + env(safe-area-inset-bottom))}
    h1{font-size:22px;margin:6px 0 14px}textarea{width:100%;min-height:86px;border-radius:16px;border:1px solid #ffffff22;
    background:#15151f;color:#fff;font:16px -apple-system;padding:12px}button{border:0;border-radius:14px;color:#fff;
    font:600 16px -apple-system;background:linear-gradient(135deg,#7cf9ff44,#b08cff77,#ff8ad944);padding:12px 18px;margin:10px 0 18px;width:100%}
    .q{display:flex;gap:12px;align-items:center;background:#15151f;border:1px solid #ffffff14;border-radius:16px;padding:12px;margin-bottom:10px}
    .q span{flex:1}.v{width:64px;margin:0;padding:8px 0;background:#1d1d2a}.v.mine{background:#b08cff66}.done{opacity:.45}
    .muted{color:#9b9bb0;font-size:13px}</style></head><body>
    <h1>\(String(localized: "Posez votre question"))</h1>
    <textarea id="text" maxlength="280" placeholder="\(String(localized: "Votre question, anonyme"))"></textarea>
    <button onclick="ask()">\(String(localized: "Envoyer"))</button><div class="muted" id="msg"></div>
    <h1 style="font-size:17px">\(String(localized: "Questions (votez pour celles qui vous intéressent)"))</h1><div id="list"></div>
    <script>
    const p=new URLSearchParams(location.search).get('p');const $=id=>document.getElementById(id);
    function render(d){const l=$('list');l.innerHTML='';(d.questions||[]).forEach(x=>{const row=document.createElement('div');
    row.className='q'+(x.answered?' done':'');const s=document.createElement('span');s.textContent=x.text;
    const b=document.createElement('button');b.className='v'+(x.mine?' mine':'');b.textContent='▲ '+x.votes;
    b.onclick=()=>call('/vote?id='+x.id);row.append(s,b);l.append(row)});if(!(d.questions||[]).length)l.innerHTML='<div class="muted">\(String(localized: "Aucune question pour l’instant."))</div>'}
    async function call(path){try{const r=await fetch(path+(path.includes('?')?'&':'?')+'p='+p,{cache:'no-store'});render(await r.json())}catch(e){}}
    function ask(){const t=$('text').value.trim();if(t.length<3)return;call('/ask?text='+encodeURIComponent(t));$('text').value='';
    $('msg').textContent='\(String(localized: "Merci, votre question est envoyée."))';setTimeout(()=>$('msg').textContent='',4000)}
    call('/questions');setInterval(()=>call('/questions'),3000);
    </script></body></html>
    """
}

struct RemoteControlView: View {
    @ObservedObject var remote: RemoteControl
    @ObservedObject private var tab: RemoteTab

    init(remote: RemoteControl) {
        self.remote = remote
        tab = remote.tab
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: $tab.audience) {
                Text("Ma télécommande").tag(false)
                Text("Questions du public").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.top, 30)
            Text(tab.audience ? String(localized: "À montrer au public (Q dans le diaporama)") : String(localized: "Scannez avec l'appareil photo du téléphone"))
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            if let address = tab.audience ? remote.publicAddress : remote.address, let image = RemoteControl.qrImage(address) {
                // Avec des questions, le QR code rétrécit pour laisser la place à la liste.
                let side: CGFloat = tab.audience && !remote.questions.isEmpty ? 130 : 230
                Image(nsImage: image).interpolation(.none).resizable().frame(width: side, height: side)
                    .padding(10).background(RoundedRectangle(cornerRadius: 18).fill(.white))
                Text(address).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(3).multilineTextAlignment(.center)
            } else {
                Text("Pas de réseau local : connectez le Mac en Wi-Fi ou en Ethernet.")
                    .font(.system(size: 13)).multilineTextAlignment(.center).frame(height: 250)
            }
            if tab.audience, !remote.questions.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(remote.ranked) { q in
                            HStack(alignment: .top, spacing: 8) {
                                Text("▲ \(q.votes)").font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                    .frame(width: 38, alignment: .leading)
                                Text(q.text).font(.system(size: 12.5)).lineLimit(3)
                                Spacer(minLength: 0)
                                Button { remote.toggleAnswered(q.id) } label: {
                                    Image(systemName: q.answered ? "arrow.uturn.backward.circle" : "checkmark.circle")
                                }
                                .buttonStyle(.plain)
                                .named(q.answered ? String(localized: "Remettre dans la liste") : String(localized: "Répondu"))
                            }
                            .opacity(q.answered ? 0.45 : 1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                Spacer(minLength: 0)
            }
            if !tab.audience {
                Toggle(isOn: Binding { remote.staysLinked } set: { remote.setStaysLinked($0) }) {
                    Text("Rester relié à mon iPhone").font(.system(size: 12.5, weight: .medium))
                }
                .toggleStyle(.switch).controlSize(.small)
                .help("L'app iPhone retrouve ce Mac sans nouveau QR code, même télécommande fermée : piloter les diapos, interroger vos bibliothèques. Éteindre coupe aussitôt l'iPhone. Ne montrez pas ce QR code au public.")
            }
            Text(remote.clients > 0 ? String(localized: "Téléphone connecté")
                 : remote.onTailscale && remote.usesTailscale && !tab.audience ? String(localized: "Même Wi-Fi ou, avec l'app iPhone, Tailscale sur les deux appareils.")
                 : String(localized: "Le téléphone doit être sur le même réseau Wi-Fi."))
                .font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(remote.clients > 0 ? .green : .secondary)
            HStack {
                Button("Masquer") { remote.hideWindow() }
                Spacer()
                Button("Arrêter la télécommande") { remote.stop() }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20).padding(.bottom, 16)
        .frame(width: 340, height: 540)
    }
}

/// Clé de la liaison durable avec l'iPhone, dans le trousseau de ce Mac seulement.
struct LinkKeyStore {
    var read: () -> String?
    /// nil : l'efface. Renvoie faux en cas d'échec.
    var save: (String?) -> Bool

    static let keychain: LinkKeyStore = {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Touch Present · iPhone", kSecAttrAccount: "link-key"]
        return LinkKeyStore {
            var out: CFTypeRef?
            let search = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
            guard SecItemCopyMatching(search as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        } save: { key in
            SecItemDelete(item as CFDictionary)
            guard let key else { return true }
            let new = item.merging([kSecValueData: Data(key.utf8), kSecAttrLabel: "Touch Present · iPhone"]) { $1 }
            return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
        }
    }()
}

final class RemoteTab: ObservableObject {
    @Published var audience = false
}
