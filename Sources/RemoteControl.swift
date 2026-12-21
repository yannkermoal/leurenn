import AppKit
import CoreImage.CIFilterBuiltins
import Network
import SwiftUI

/// Télécommande sur iPhone (ou tout téléphone) : une page web servie par le Mac, sur le réseau local.
/// Scannez le QR code, rien à installer. Diapo suivante / précédente (dans le diaporama de Touch Present,
/// ou Keynote, PowerPoint, un PDF… par les flèches du clavier), notes de l'orateur, minuteur, dessin.
/// Chaque ouverture crée un code secret dans l'adresse : sans lui, le Mac ne répond pas.
final class RemoteControl: ObservableObject {
    static let shared = RemoteControl()

    @Published private(set) var isOn = false
    @Published private(set) var address: String?
    @Published private(set) var clients = 0
    private var listener: NWListener?
    private(set) var token = ""
    private var window: NSPanel?
    private var lastSeen: [String: Date] = [:]
    private let queue = DispatchQueue(label: "TouchPresent.remote")

    func toggle() { isOn ? stop() : start() }

    func start() {
        guard !isOn else { showWindow(); return }
        token = Self.makeToken()
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: 47_231) ?? .any)
        } catch {
            guard let any = try? NWListener(using: parameters) else {
                Toast.show(icon: "iphone.slash", title: "Télécommande", message: error.localizedDescription, autoHide: 5)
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
                    if let port = listener.port?.rawValue, let ip = Self.localIPv4() {
                        self.address = "http://\(ip):\(port)/?t=\(self.token)"
                    } else {
                        self.address = nil
                    }
                    self.showWindow()
                case .failed(let error):
                    Toast.show(icon: "iphone.slash", title: "Télécommande", message: error.localizedDescription, autoHide: 5)
                    self.stop()
                default: break
                }
            }
        }
        listener.start(queue: queue)
        self.listener = listener
        isOn = true
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isOn = false
        address = nil
        clients = 0
        window?.orderOut(nil)
        window = nil
    }

    static func makeToken() -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return String((0..<12).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    // MARK: HTTP minimal

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let peer = (connection.endpoint.debugDescription.components(separatedBy: ":").first) ?? "?"
                DispatchQueue.main.async {
                    let response = self.respond(to: head, peer: peer)
                    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                }
            } else if complete || error != nil || buffer.count > 16_384 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    /// Réponse à une requête « GET /chemin?t=…&c=… ».
    func respond(to head: String, peer: String) -> Data {
        let requestLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "POST",
              let components = URLComponents(string: String(parts[1])) else { return Self.http(400, "text/plain", "Requête invalide") }
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard query["t"] == token, !token.isEmpty else { return Self.http(403, "text/plain", "Code de la télécommande manquant ou périmé.") }
        lastSeen[peer] = Date()
        clients = lastSeen.values.filter { Date().timeIntervalSince($0) < 6 }.count
        switch components.path {
        case "/":
            return Self.http(200, "text/html; charset=utf-8", Self.page)
        case "/state":
            return Self.http(200, "application/json", stateJSON())
        case "/cmd":
            perform(query["c"] ?? "")
            return Self.http(200, "application/json", stateJSON())
        default:
            return Self.http(404, "text/plain", "Introuvable")
        }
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
        default: break
        }
    }

    func stateJSON() -> String {
        let show = SlideShow.shared
        let timer = OverlayManager.shared.timer
        var state: [String: Any] = [
            "slideshow": show.isOn,
            "elapsed": Int(timer.elapsed),
            "timerRunning": timer.isRunning,
            "drawing": OverlayManager.shared.isDrawing,
            "captions": LiveCaptions.shared.isOn,
        ]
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
        let source = CGEventSource(stateID: .combinedSessionState)
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
    }

    private static func http(_ status: Int, _ type: String, _ body: String) -> Data {
        let reason = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found"][status] ?? "OK"
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(bytes.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + bytes
    }

    /// Adresse IPv4 du Mac sur le réseau local (Wi-Fi ou Ethernet).
    static func localIPv4() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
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
        return (candidates.first { $0.name.hasPrefix("en") } ?? candidates.first)?.ip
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
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 470),
                            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Télécommande"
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
    <!doctype html><html lang="fr"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <meta name="apple-mobile-web-app-capable" content="yes"><title>Touch Present</title>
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
    <header><span class="brand">Touch Present</span><span class="timer" id="timer">00:00</span></header>
    <div class="card"><div class="count" id="count">Keynote, PowerPoint, PDF… : les flèches du Mac</div>
    <div class="title" id="title"></div><div class="next" id="next"></div></div>
    <div class="card notes" id="notes"></div>
    <div class="nav"><button onclick="cmd('prev')">◀︎</button><button class="go" onclick="cmd('next')">Suivante ▶︎</button></div>
    <div class="tools"><button id="draw" onclick="cmd('draw')">✏️<br>Dessin</button>
    <button onclick="cmd('clear')">🧽<br>Effacer</button>
    <button id="timerBtn" onclick="cmd('timer')">⏱<br>Minuteur</button>
    <button id="captions" onclick="cmd('captions')">💬<br>Sous-titres</button></div>
    <div class="muted" id="status"></div>
    <script>
    const t=new URLSearchParams(location.search).get('t');
    const $=id=>document.getElementById(id);
    function fmt(s){const m=Math.floor(s/60),r=s%60;return String(m).padStart(2,'0')+':'+String(r).padStart(2,'0')}
    function show(s){$('timer').textContent=fmt(s.elapsed||0);
    if(s.slideshow){$('count').textContent='Diapo '+s.index+' / '+s.count;$('title').textContent=s.title||'';
    $('next').textContent=s.next!==undefined?'Ensuite : '+(s.next||'—'):'Dernière diapo';$('notes').textContent=s.notes||'Pas de note pour cette diapo.';}
    else{$('count').textContent='Keynote, PowerPoint, PDF… : les flèches du Mac';$('title').textContent='';$('next').textContent='';
    $('notes').textContent='Lancez un diaporama depuis un post-it pour voir vos notes ici.';}
    $('draw').classList.toggle('on',!!s.drawing);$('timerBtn').classList.toggle('on',!!s.timerRunning);
    $('captions').classList.toggle('on',!!s.captions);$('status').textContent='Connecté au Mac';}
    async function get(path){try{const r=await fetch(path+(path.includes('?')?'&':'?')+'t='+t,{cache:'no-store'});
    if(!r.ok)throw 0;show(await r.json())}catch(e){$('status').textContent='Mac injoignable : même Wi-Fi ?'}}
    function cmd(c){if(navigator.vibrate)navigator.vibrate(10);get('/cmd?c='+c)}
    get('/state');setInterval(()=>get('/state'),1000);
    </script></body></html>
    """
}

struct RemoteControlView: View {
    @ObservedObject var remote: RemoteControl

    var body: some View {
        VStack(spacing: 14) {
            Text("Scannez avec l'appareil photo du téléphone")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.top, 30)
            if let address = remote.address, let image = RemoteControl.qrImage(address) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 230, height: 230)
                    .padding(10).background(RoundedRectangle(cornerRadius: 18).fill(.white))
                Text(address).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(2).multilineTextAlignment(.center)
            } else {
                Text("Pas de réseau local : connectez le Mac en Wi-Fi ou en Ethernet.")
                    .font(.system(size: 13)).multilineTextAlignment(.center).frame(height: 250)
            }
            Text(remote.clients > 0 ? "Téléphone connecté" : "Le téléphone doit être sur le même réseau Wi-Fi.")
                .font(.system(size: 12)).foregroundStyle(remote.clients > 0 ? .green : .secondary)
            HStack {
                Button("Masquer") { remote.hideWindow() }
                Spacer()
                Button("Arrêter la télécommande") { remote.stop() }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20).padding(.bottom, 16)
        .frame(width: 340, height: 470)
    }
}
