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
    /// Adresse de la page publique des questions (sans les commandes de la télécommande).
    @Published private(set) var publicAddress: String?
    @Published private(set) var questions: [Question] = []
    private var listener: NWListener?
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
                    if let port = listener.port?.rawValue, let ip = Self.localIPv4() {
                        self.address = "http://\(ip):\(port)/?t=\(self.token)"
                        self.publicAddress = "http://\(ip):\(port)/q?p=\(self.publicToken)"
                    } else {
                        self.address = nil
                        self.publicAddress = nil
                    }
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
        isOn = true
    }

    func stop() {
        if SlideShow.shared.showsAudienceQR { SlideShow.shared.toggleAudienceQR() }
        listener?.cancel()
        listener = nil
        isOn = false
        address = nil
        publicAddress = nil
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
              let components = URLComponents(string: String(parts[1])) else { return Self.http(400, "text/plain", String(localized: "Requête invalide")) }
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let presenter = !token.isEmpty && query["t"] == token
        let audience = !publicToken.isEmpty && query["p"] == publicToken
        // Page publique : poser une question, voter. Jamais les commandes de la télécommande.
        switch components.path {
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
        switch components.path {
        case "/":
            return Self.http(200, "text/html; charset=utf-8", Self.page)
        case "/state":
            return Self.http(200, "application/json", stateJSON())
        case "/cmd":
            perform(query["c"] ?? "")
            return Self.http(200, "application/json", stateJSON())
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

    func stateJSON() -> String {
        let show = SlideShow.shared
        let timer = OverlayManager.shared.timer
        var state: [String: Any] = [
            "slideshow": show.isOn,
            "elapsed": Int(timer.elapsed),
            "timerRunning": timer.isRunning,
            "drawing": OverlayManager.shared.isDrawing,
            "captions": LiveCaptions.shared.showsCaptions,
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
        SyntheticKey.post(code)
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
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 500),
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
                    .textSelection(.enabled).lineLimit(2).multilineTextAlignment(.center)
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
            Text(remote.clients > 0 ? String(localized: "Téléphone connecté") : String(localized: "Le téléphone doit être sur le même réseau Wi-Fi."))
                .font(.system(size: 12)).foregroundStyle(remote.clients > 0 ? .green : .secondary)
            HStack {
                Button("Masquer") { remote.hideWindow() }
                Spacer()
                Button("Arrêter la télécommande") { remote.stop() }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20).padding(.bottom, 16)
        .frame(width: 340, height: 500)
    }
}

final class RemoteTab: ObservableObject {
    @Published var audience = false
}
