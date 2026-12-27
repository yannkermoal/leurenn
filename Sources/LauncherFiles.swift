import AppKit
import UniformTypeIdentifiers

/// Un outil ouvert dans le lanceur : ses fichiers, ses réglages, puis son travail et son résultat.
/// Le travail continue si le lanceur se ferme.
final class ToolSession {
    enum Phase { case picking, ready, running, done(FileWork.Report), failed(String) }

    let id = UUID()
    let tool: FileTool
    var files: [URL]
    /// Fichiers pris d'office dans le Finder : ce que l'on tape ensuite les remplace.
    var automatic: Bool
    var choices: [String: String] = [:]
    var details: [String: FileWork.Details] = [:]
    var phase: Phase
    var progress = 0.0
    /// Mot de passe tapé une première fois, en attente de confirmation.
    var password: String?
    /// Ce qui empêche de lancer, dit à la place de la description.
    var note: String?
    var task: Task<Void, Never>?

    init(_ tool: FileTool, files: [URL], automatic: Bool = false) {
        self.tool = tool
        self.files = files
        self.automatic = automatic
        phase = files.isEmpty ? .picking : .ready
    }

    var kinds: Set<FileTool.Kind> { Set(files.compactMap(FileTool.kind)) }
    var options: [FileTool.Option] { tool.options(for: kinds) }
    func value(_ option: FileTool.Option) -> (id: String, title: String) { option.values.first { $0.id == choices[option.id] } ?? option.values[0] }
    var isRunning: Bool { if case .running = phase { return true }; return false }
    var isPicking: Bool { if case .picking = phase { return true }; return false }
    var isReady: Bool { if case .ready = phase { return true }; return false }
    var isOver: Bool { switch phase { case .done, .failed: return true; default: return false } }
}

/// Les travaux en cours, et ceux qui se sont finis lanceur fermé.
enum FileJobs {
    private(set) static var all: [ToolSession] = []

    static func start(_ session: ToolSession, text: String) {
        let request = FileWork.Request(tool: session.tool, files: session.files,
                                       choices: Dictionary(uniqueKeysWithValues: session.options.map { ($0.id, session.value($0).id) }), text: text)
        session.phase = .running
        session.progress = 0
        session.password = nil
        all.append(session)
        Awake.hold("job:" + session.id.uuidString, display: false)
        session.task = Task.detached(priority: .userInitiated) {
            let phase: ToolSession.Phase?
            do {
                let report = try await FileWork.run(request) { value in
                    DispatchQueue.main.async {
                        guard session.isRunning, Int(value * 100) > Int(session.progress * 100) else { return }
                        session.progress = value
                        LauncherController.shared.model.refresh(session)
                    }
                }
                phase = .done(report)
            } catch is CancellationError {
                phase = nil
            } catch {
                phase = .failed(error.localizedDescription)
            }
            await MainActor.run { finish(session, phase) }
        }
    }

    private static func finish(_ session: ToolSession, _ phase: ToolSession.Phase?) {
        Awake.release("job:" + session.id.uuidString)
        session.task = nil
        session.phase = phase ?? .ready
        let controller = LauncherController.shared, shown = controller.isVisible && controller.model.session === session
        if shown || phase == nil { forget(session) }
        controller.model.refresh(session)
        guard !shown, let phase else { return }
        switch phase {
        case .done(let report):
            let outputs = report.outputs
            Toast.show(icon: session.tool.symbol, title: outputs.isEmpty ? String(localized: "\(session.tool.title) : rien n'a été créé") : String(localized: "\(session.tool.title) : terminé"),
                       message: outputs.isEmpty ? report.problems.first?.reason ?? "" : LauncherModel.summary(report),
                       primary: (String(localized: "Voir"), { LauncherController.shared.show(); LauncherController.shared.model.enter(session) }),
                       secondary: outputs.isEmpty ? nil : (String(localized: "Afficher dans le Finder"), { forget(session); NSWorkspace.shared.activateFileViewerSelecting(outputs) }), autoHide: 12)
        case .failed(let reason):
            Toast.show(icon: "exclamationmark.triangle", title: session.tool.title, message: reason, autoHide: 8)
            forget(session)
        default: break
        }
    }

    static func forget(_ session: ToolSession) { all.removeAll { $0 === session } }
}

/// Fichiers choisis dans le Finder. macOS demande une fois l'autorisation, et seulement quand l'utilisateur le demande.
enum FinderSelection {
    private static let queue = DispatchQueue(label: "leurenn.finder")
    private static let finder = "com.apple.finder"

    static var isFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == finder }

    /// `ask` : laisse macOS poser la question ; sinon ne lit que si c'est déjà permis.
    static func read(ask: Bool, _ done: @escaping ([URL], _ refused: Bool) -> Void) {
        queue.async {
            let target = NSAppleEventDescriptor(bundleIdentifier: finder)
            let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
            guard status == noErr else {
                DispatchQueue.main.async { done([], status == OSStatus(errAEEventNotPermitted)) }
                return
            }
            var error: NSDictionary?
            let source = """
            with timeout of 3 seconds
            tell application "Finder" to set picked to selection as alias list
            set lines_ to ""
            repeat with one in picked
            set lines_ to lines_ & POSIX path of one & linefeed
            end repeat
            return lines_
            end timeout
            """
            let text = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue ?? ""
            let urls = text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            DispatchQueue.main.async { done(urls, false) }
        }
    }
}

// MARK: - Dans le lanceur

extension LauncherModel {
    /// Une ligne par outil, dans la recherche, les favoris, les alias et les raccourcis.
    func toolItems() -> [LauncherItem] { FileTool.offered.map { toolItem($0) } }

    func toolItem(_ tool: FileTool, files: [URL] = []) -> LauncherItem {
        LauncherItem(id: tool.id, title: tool.title, subtitle: files.isEmpty ? tool.detail : Self.count(files.count), kind: "Outil",
                     icon: .symbol(tool.symbol, .teal), keywords: tool.keywords, note: "/" + tool.command, keepsOpen: true) { [weak self] in
            self?.enterTool(tool, files: files)
        }
    }

    static func count(_ n: Int) -> String { n > 1 ? String(localized: "\(n) fichiers") : String(localized: "1 fichier") }

    /// Les outils qui conviennent à tous ces fichiers.
    static func tools(for files: [URL]) -> [FileTool] {
        guard !files.isEmpty else { return [] }
        let list = FileTool.offered.filter { tool in
            files.allSatisfy(tool.accepts) && !(tool.takesOne && files.count > 1) && !(tool == .merge && files.count < 2)
        }
        // Plusieurs PDF : les réunir est ce que l'on veut le plus souvent.
        return files.count > 1 && files.contains { FileTool.kind(of: $0) == .pdf } ? list.filter { $0 == .merge } + list.filter { $0 != .merge } : list
    }

    // MARK: « / »

    /// « /comp » : les outils et les commandes de Leurenn dont le nom commence ainsi. nil : ce n'est pas une commande
    /// (« /usr/bin/… »), la recherche ordinaire s'en occupe.
    func slashSections(_ typed: String) -> [LauncherSection]? {
        guard typed.hasPrefix("/") else { return nil }
        let word = String(typed.dropFirst())
        guard !word.contains("/") else { return nil }
        let tools = FileTool.matching(word).map { toolItem($0) }, q = Fuzzy.fold(word.trimmingCharacters(in: .whitespaces))
        let all = LauncherSources.commands(self).filter { $0.kind == "Commande" && $0.id != "cmd:tools" && !$0.id.hasPrefix("cmd:settings.") && !$0.id.hasPrefix("slides:") }
        // « / » seul : tout ; sinon les commandes dont un mot commence ainsi, le nom avant les mots-clés.
        let commands = q.isEmpty ? all : Array((all.filter { Self.starts($0.title, q) } + all.filter { !Self.starts($0.title, q) && $0.keywords.contains { Self.starts($0, q) } }).prefix(8))
        guard q.isEmpty || !tools.isEmpty || !commands.isEmpty else { return nil }
        return [LauncherSection(title: String(localized: "Outils"), items: tools), LauncherSection(title: String(localized: "Commandes de Leurenn"), items: Array(commands))]
            .filter { !$0.items.isEmpty }
    }

    private static func starts(_ text: String, _ q: String) -> Bool {
        let text = Fuzzy.fold(text)
        return text.hasPrefix(q) || text.contains(" " + q) || text.contains("'" + q) || text.contains("’" + q)
    }

    /// « /compresser rapport » : dès l'espace, l'outil s'ouvre et la suite cherche le fichier.
    func slashTool(_ typed: String) -> (tool: FileTool, rest: String)? {
        guard typed.hasPrefix("/"), let space = typed.firstIndex(of: " "), let tool = FileTool.named(String(typed[typed.index(after: typed.startIndex)..<space])) else { return nil }
        return (tool, String(typed[typed.index(after: space)...]).trimmingCharacters(in: .whitespaces))
    }

    // MARK: Entrer

    func enterTool(_ tool: FileTool, files: [URL] = [], typed: String? = nil) {
        let given = tool.usable(files), found = files.isEmpty && (typed ?? "").isEmpty ? tool.usable(finderFiles) : []
        let start = given.isEmpty ? found : given
        enter(ToolSession(tool, files: tool.takesOne ? Array(start.prefix(1)) : start, automatic: given.isEmpty && !start.isEmpty), typed: typed)
    }

    /// Fichiers arrivés d'un coup (glissés sur le lanceur).
    func receive(_ urls: [URL]) {
        if let session, mode == .tool, session.isPicking || session.isReady {
            add(session.tool.usable(urls), to: session)
        } else {
            let tools = Self.tools(for: urls)
            if tools.count == 1 { enterTool(tools[0], files: urls) } else { offered = urls; enterTools() }
        }
    }

    func add(_ urls: [URL], to session: ToolSession, stay: Bool = false) {
        guard !urls.isEmpty else {
            session.note = String(localized: "Aucun fichier utilisable par cet outil.")
            update()
            return
        }
        session.note = nil
        session.automatic = false
        if session.tool.takesOne { session.files = [urls[0]] } else { session.files += urls.filter { !session.files.contains($0) } }
        if !stay { session.phase = .ready; query = ""; selection = 0 }
        readDetails(session)
        update()
    }

    func readDetails(_ session: ToolSession) {
        let missing = session.files.filter { session.details[$0.path] == nil }.prefix(40)
        guard !missing.isEmpty else { return }
        Task { [weak self] in
            for url in missing {
                let details = await Task.detached { await FileWork.details(url) }.value
                await MainActor.run { session.details[url.path] = details; self?.refresh(session) }
            }
        }
    }

    func refresh(_ session: ToolSession) {
        if mode == .tool, self.session === session { update() } else if mode == .search, query.isEmpty { update() }
    }

    /// La sélection du Finder, demandée par l'utilisateur : macOS peut alors poser sa question.
    func takeFinderSelection() {
        guard let session else { return }
        FinderSelection.read(ask: true) { [weak self] urls, refused in
            guard let self, self.session === session else { return }
            if refused {
                session.note = String(localized: "Autorisez Leurenn à lire le Finder : Réglages Système › Confidentialité › Automatisation.")
            } else if session.tool.usable(urls).isEmpty {
                session.note = String(localized: "Rien d'utilisable n'est sélectionné dans le Finder.")
            } else {
                self.add(session.tool.usable(urls), to: session)
                return
            }
            self.update()
        }
    }

    private func choose() {
        guard let session else { return }
        let tool = session.tool, before = session.files, choices = session.choices
        close()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = !tool.takesOne
        panel.canChooseDirectories = !tool.takesOne
        let types: [FileTool.Kind: [UTType]] = [.pdf: [.pdf], .image: [.image], .video: [.movie, .video], .audio: [.audio]]
        panel.allowedContentTypes = tool.accepted.flatMap { types[$0] ?? [] }
        panel.prompt = String(localized: "Choisir")
        panel.message = tool.title
        AppFront.activate()
        let picked = panel.runModal() == .OK ? panel.urls : []
        guard !picked.isEmpty || !before.isEmpty else { return }
        LauncherController.shared.show()
        enterTool(tool, files: tool.takesOne && !picked.isEmpty ? picked : before + picked)
        self.session?.choices = choices
        update()
    }

    // MARK: Lancer

    private func launch() {
        guard let session, session.isReady, !session.files.isEmpty else { return }
        let text = query.trimmingCharacters(in: .whitespaces), details = session.details[session.files[0].path]
        switch session.tool.parameter {
        case .none: break
        case .pages:
            guard let details else { return }
            guard details.pages == 0 || FileTool.pages(text, count: details.pages) != nil else { session.note = Self.pagesHint(details.pages); update(); return }
        case .times:
            guard let details else { return }
            if details.duration > 0 {
                let range = session.tool == .gif ? FileWork.gifRange(text, duration: details.duration) : FileTool.times(text, duration: details.duration)
                guard let range else { session.note = Self.timesHint(details.duration); update(); return }
                if session.tool == .gif, range.upperBound - range.lowerBound > FileWork.gifLongest { session.note = String(localized: "Un GIF dure 30 secondes au plus."); update(); return }
            }
        case .password:
            // Tel que tapé : une espace peut faire partie du mot de passe.
            guard FileTool.isValid(password: query) else {
                session.note = String(localized: "Lettres sans accent, chiffres et signes, 32 au plus.")
                update()
                return
            }
            guard let first = session.password else {
                session.password = query
                query = ""
                update()
                return
            }
            let typed = query
            query = ""
            guard first == typed else {
                session.password = nil
                session.note = String(localized: "Les deux mots de passe diffèrent. Recommencez.")
                update()
                return
            }
            FileJobs.start(session, text: typed)
            selection = 0
            update()
            return
        }
        query = ""
        FileJobs.start(session, text: text)
        selection = 0
        update()
    }

    private static func pagesHint(_ pages: Int) -> String { String(localized: "Écrivez par exemple « 1-3, 5, 8- » (\(pages) pages).") }
    private static func timesHint(_ duration: Double) -> String {
        String(localized: "Écrivez par exemple « 0:05-0:20 » (durée : \(VideoStudio.timestamp(duration, srt: false))).")
    }

    /// Ce que ferait ↩ maintenant, en une phrase.
    private func plan(_ session: ToolSession) -> String {
        if let note = session.note { return note }
        let text = query.trimmingCharacters(in: .whitespaces), details = session.details[session.files[0].path]
        func clock(_ t: Double) -> String { VideoStudio.timestamp(t, srt: false) }
        switch session.tool.parameter {
        case .none:
            let total = session.files.reduce(Int64(0)) { $0 + FileWork.bytes($1) }
            return "\(Self.count(session.files.count)) · \(FileTool.size(total))"
        case .pages:
            guard let details else { return String(localized: "Lecture du fichier…") }
            guard let ranges = FileTool.pages(text, count: details.pages) else { return Self.pagesHint(details.pages) }
            return text.isEmpty ? String(localized: "\(Self.count(ranges.count)), un par page") : Self.count(ranges.count)
        case .times:
            guard let details else { return String(localized: "Lecture du fichier…") }
            let range = session.tool == .gif ? FileWork.gifRange(text, duration: details.duration) : FileTool.times(text, duration: details.duration)
            guard let range else { return Self.timesHint(details.duration) }
            return String(localized: "De \(clock(range.lowerBound)) à \(clock(range.upperBound))")
        case .password:
            if session.password != nil { return String(localized: "Retapez le même mot de passe, puis ↩") }
            return query.isEmpty ? String(localized: "Écrivez un mot de passe en haut, puis ↩") : String(localized: "↩ : il faudra le taper une seconde fois")
        }
    }

    /// Le champ attend un mot de passe : il le masque.
    var typesPassword: Bool { mode == .tool && session?.isReady == true && session?.tool.parameter == .password }

    var toolPlaceholder: String {
        guard let session else { return String(localized: "Quel outil ?") }
        switch session.phase {
        case .picking: return String(localized: "Nom du fichier…")
        case .ready:
            switch session.tool.parameter {
            case .none: return String(localized: "Ajouter un fichier par son nom…")
            case .pages: return String(localized: "Pages : 1-3, 5, 8- (vide : une par fichier)")
            case .times: return session.tool == .gif ? String(localized: "De… à… : 0:05-0:12 (vide : le début)") : String(localized: "De… à… : 0:05-1:20")
            case .password: return session.password == nil ? String(localized: "Mot de passe…") : String(localized: "Le même mot de passe…")
            }
        case .running: return String(localized: "En cours…")
        case .done, .failed: return String(localized: "Terminé")
        }
    }

    // MARK: Ce que l'on tape

    /// Avant de redessiner : taper peut faire passer du réglage au choix d'un fichier.
    func toolTyped() {
        guard let session else { return }
        if !query.isEmpty { session.note = nil }
        guard session.isReady, !query.isEmpty else { return }
        switch session.tool.parameter {
        case .none:
            if session.automatic { session.files = []; session.automatic = false }
            session.phase = .picking
        case .pages, .times:
            // « /couper réunion » alors qu'un fichier était pris d'office : c'est un nom, pas une plage.
            guard session.automatic, query.filter(\.isLetter).count >= 2 else { return }
            session.files = []
            session.automatic = false
            session.phase = .picking
        case .password: break
        }
    }

    // MARK: Lignes

    func toolSections(_ q: String) -> [LauncherSection] {
        guard let session else {
            let tools = offered.isEmpty ? FileTool.offered : Self.tools(for: offered)
            let shown = q.isEmpty ? tools : tools.filter { tool in ([tool.title] + tool.keywords).contains { (Fuzzy.score(q, $0) ?? 0) >= 55 } }
            return [LauncherSection(title: offered.isEmpty ? String(localized: "Outils") : String(localized: "Que faire de ces fichiers ?"), items: shown.map { toolItem($0, files: offered) })].filter { !$0.items.isEmpty }
        }
        switch session.phase {
        case .picking: return pickSections(session)
        case .ready: return readySections(session)
        case .running:
            return [LauncherSection(title: String(localized: "En cours"), items: [LauncherItem(
                id: "tool:running", title: session.tool.title, subtitle: "\(Self.count(session.files.count)) · \(Int(session.progress * 100)) %", kind: "",
                icon: .symbol(session.tool.symbol, .teal), keepsOpen: true, progress: session.progress) {}])]
        case .failed(let reason):
            return [LauncherSection(title: String(localized: "Rien n'a été créé"), items: [problem(0, session.tool.title, reason)] + [again(session)])]
        case .done(let report):
            return doneSections(session, report)
        }
    }

    private func problem(_ i: Int, _ file: String, _ reason: String) -> LauncherItem {
        LauncherItem(id: "toolproblem:\(i)", title: file, subtitle: reason, kind: "", icon: .symbol("exclamationmark.triangle.fill", .orange), keepsOpen: true) {}
    }

    private func again(_ session: ToolSession) -> LauncherItem {
        LauncherItem(id: "tool:again", title: String(localized: "Revenir aux réglages"), kind: "", icon: .symbol("arrow.uturn.backward", .gray), keepsOpen: true) { [weak self] in
            session.phase = .ready
            session.note = nil
            self?.selection = 0
            self?.update()
        }
    }

    private static func folder(_ url: URL) -> String {
        url.deletingLastPathComponent().path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }

    private static func label(_ url: URL) -> String {
        switch FileTool.kind(of: url) {
        case .pdf: return "PDF"
        case .image: return "Image"
        case .video: return "Vidéo"
        case .audio: return "Son"
        case nil: return "Fichier"
        }
    }

    private static func icon(_ url: URL) -> LauncherItem.Icon { FileTool.kind(of: url) == .image ? .picture(url.path) : .file(url.path) }

    private func pickSections(_ session: ToolSession) -> [LauncherSection] {
        let tool = session.tool, text = query.trimmingCharacters(in: .whitespaces)
        var result: [LauncherSection] = []
        func row(_ url: URL) -> LauncherItem {
            LauncherItem(id: "toolpick:" + url.path, title: url.lastPathComponent, subtitle: Self.folder(url), kind: Self.label(url), icon: Self.icon(url),
                         note: session.files.contains(url) ? String(localized: "choisi") : nil, path: url.path, keepsOpen: true) { [weak self] in
                self?.add([url], to: session)
            }
        }
        // Un chemin collé ou tapé en entier.
        let typed = URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
        if text.hasPrefix("/") || text.hasPrefix("~"), tool.usable([typed]).count > 0 {
            result.append(LauncherSection(title: String(localized: "Ce chemin"), items: [row(typed)]))
        }
        var quick: [LauncherItem] = []
        if text.isEmpty {
            let selected = tool.usable(finderFiles), copied = tool.usable(Self.copiedFiles())
            if !selected.isEmpty {
                quick.append(LauncherItem(id: "tool:finder", title: String(localized: "Sélection du Finder"), subtitle: Self.names(selected), kind: "", icon: .file("/System/Library/CoreServices/Finder.app"), keepsOpen: true) {
                    [weak self] in self?.add(selected, to: session)
                })
            }
            if !copied.isEmpty {
                quick.append(LauncherItem(id: "tool:copied", title: String(localized: "Fichiers copiés"), subtitle: Self.names(copied), kind: "", icon: .symbol("doc.on.clipboard.fill", .orange), keepsOpen: true) {
                    [weak self] in self?.add(copied, to: session)
                })
            }
        }
        if !quick.isEmpty { result.append(LauncherSection(title: String(localized: "Tout de suite"), items: quick)) }
        let found = picks.filter { tool.accepts($0) }
        if !found.isEmpty {
            result.append(LauncherSection(title: text.isEmpty ? String(localized: "Récents") : String(localized: "Fichiers"), items: found.prefix(12).map(row)))
        }
        var others: [LauncherItem] = []
        if text.isEmpty, !quick.contains(where: { $0.id == "tool:finder" }) {
            others.append(LauncherItem(id: "tool:askfinder", title: String(localized: "Prendre la sélection du Finder"), kind: "", icon: .file("/System/Library/CoreServices/Finder.app"), keepsOpen: true) {
                [weak self] in self?.takeFinderSelection()
            })
        }
        others.append(LauncherItem(id: "tool:choose", title: String(localized: "Choisir des fichiers…"), subtitle: session.note ?? String(localized: "ou déposez-les sur le lanceur"), kind: "", icon: .symbol("folder.fill", .blue), keepsOpen: true) {
            [weak self] in self?.choose()
        })
        result.append(LauncherSection(title: String(localized: "Ailleurs"), items: others))
        return result
    }

    private static func names(_ urls: [URL]) -> String {
        urls.count == 1 ? urls[0].lastPathComponent : "\(count(urls.count)) · " + urls.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
    }

    private static func copiedFiles() -> [URL] {
        (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    private func readySections(_ session: ToolSession) -> [LauncherSection] {
        var result = [LauncherSection(title: String(localized: "Prêt"), items: [LauncherItem(
            id: "tool:run", title: session.tool.title, subtitle: plan(session), kind: "", icon: .symbol(session.tool.symbol, .teal), accessory: "↩", keepsOpen: true) { [weak self] in self?.launch() }])]
        let options = session.options.map { option in
            LauncherItem(id: "toolopt:" + option.id, title: option.title, subtitle: option.values.map(\.title).joined(separator: " · "), kind: "",
                         icon: .symbol("slider.horizontal.3", .gray), accessory: "← →", note: session.value(option).title, keepsOpen: true) { [weak self] in self?.turn(option.id, by: 1) }
        }
        if !options.isEmpty { result.append(LauncherSection(title: String(localized: "Réglages"), items: options)) }
        var files = session.files.prefix(60).map { url in
            LauncherItem(id: "toolfile:" + url.path, title: url.lastPathComponent, subtitle: session.details[url.path]?.text ?? "", kind: Self.label(url), icon: Self.icon(url), path: url.path, keepsOpen: true) {}
        }
        files.append(LauncherItem(id: "tool:add", title: session.tool.takesOne ? String(localized: "Prendre un autre fichier…") : String(localized: "Ajouter un fichier…"), kind: "", icon: .symbol("plus", .gray), keepsOpen: true) { [weak self] in
            session.phase = .picking
            self?.query = ""
            self?.selection = 0
            self?.update()
        })
        result.append(LauncherSection(title: session.files.count > 60 ? String(localized: "60 premiers fichiers sur \(session.files.count)") : Self.count(session.files.count), items: files))
        return result
    }

    static func summary(_ report: FileWork.Report) -> String {
        if report.before > 0, report.after > 0 {
            return "\(FileTool.size(report.before)) → \(FileTool.size(report.after)) (\((Double(report.after) / Double(report.before) - 1).formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")))))"
        }
        return names(report.outputs)
    }

    private func doneSections(_ session: ToolSession, _ report: FileWork.Report) -> [LauncherSection] {
        var result: [LauncherSection] = []
        if !report.outputs.isEmpty {
            let title = report.before > 0 ? String(localized: "Terminé · \(Self.summary(report))") : String(localized: "Terminé")
            result.append(LauncherSection(title: title, items: report.outputs.prefix(60).map { url in
                var folder: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &folder)
                return LauncherItem(id: "toolout:" + url.path, title: url.lastPathComponent, subtitle: Self.folder(url), kind: folder.boolValue ? "Dossier" : Self.label(url), icon: folder.boolValue ? .file(url.path) : Self.icon(url), path: url.path) {
                    NSWorkspace.shared.open(url)
                }
            }))
        }
        if !report.problems.isEmpty {
            result.append(LauncherSection(title: report.outputs.isEmpty ? String(localized: "Rien n'a été créé") : String(localized: "Laissés de côté"),
                                          items: report.problems.prefix(20).enumerated().map { problem($0.offset, $0.element.file, $0.element.reason) }))
        }
        let next = Self.tools(for: report.outputs).filter { $0 != session.tool }.prefix(3)
        result.append(LauncherSection(title: String(localized: "Continuer avec le résultat"), items: next.map { toolItem($0, files: report.outputs) }))
        if report.outputs.isEmpty { result.append(LauncherSection(title: "", items: [again(session)])) }
        return result.filter { !$0.items.isEmpty }
    }

    // MARK: Écran vide

    /// Ce que l'on peut faire de la sélection du Finder, et les travaux en cours.
    func toolSuggestions() -> [LauncherSection] {
        var result: [LauncherSection] = []
        if !FileJobs.all.isEmpty {
            result.append(LauncherSection(title: String(localized: "Outils en cours"), items: FileJobs.all.map { session in
                LauncherItem(id: "tooljob:" + session.id.uuidString, title: session.tool.title,
                             subtitle: session.isRunning ? "\(Int(session.progress * 100)) %" : String(localized: "Terminé"), kind: "Outil", icon: .symbol(session.tool.symbol, .teal), keepsOpen: true,
                             progress: session.isRunning ? session.progress : nil) { [weak self] in self?.enter(session) }
            }))
        }
        let tools = Self.tools(for: finderFiles).prefix(3)
        if !tools.isEmpty {
            result.append(LauncherSection(title: String(localized: "Sélection du Finder · \(Self.names(finderFiles))"), items: tools.map { tool in
                var item = toolItem(tool, files: finderFiles)
                item.subtitle = tool.detail
                return item
            }))
        }
        return result
    }

    // MARK: Clavier

    var selectedToolRow: LauncherItem? { mode == .tool && flat.indices.contains(selection) ? flat[selection] : nil }

    /// Vrai si la ligne choisie est un réglage : ← → en changent la valeur au lieu de déplacer le curseur.
    var onToolOption: Bool { selectedToolRow?.id.hasPrefix("toolopt:") == true }

    func turnSelected(by delta: Int) { if let id = selectedToolRow?.id, id.hasPrefix("toolopt:") { turn(String(id.dropFirst(8)), by: delta) } }

    private func turn(_ id: String, by delta: Int) {
        guard let session, let option = session.options.first(where: { $0.id == id }) else { return }
        let now = option.values.firstIndex { $0.id == session.value(option).id } ?? 0
        session.choices[id] = option.values[(now + delta + option.values.count) % option.values.count].id
        update()
    }

    func performTool(_ action: Action) {
        guard let row = selectedToolRow else { return }
        guard let session else { row.run(); return }
        switch session.phase {
        case .picking:
            if action == .secondary, row.id.hasPrefix("toolpick:"), !session.tool.takesOne {
                let url = URL(fileURLWithPath: String(row.id.dropFirst(9)))
                if let i = session.files.firstIndex(of: url) { session.files.remove(at: i); update() } else { add([url], to: session, stay: true) }
            } else { row.run() }
        case .ready:
            if action == .secondary || row.id.hasPrefix("toolfile:") { launch() } else { row.run() }
        case .running: break
        case .done(let report):
            guard row.id.hasPrefix("toolout:"), let path = row.path else { row.run(); return }
            let url = URL(fileURLWithPath: path)
            switch action {
            case .primary: close(); NSWorkspace.shared.open(url)
            case .secondary: close(); NSWorkspace.shared.activateFileViewerSelecting(report.outputs)
            case .alternate: copyOutput(url, session.tool)
            }
        case .failed: row.run()
        }
    }

    private func copyOutput(_ url: URL, _ tool: FileTool) {
        if tool == .transcribe, let text = try? String(contentsOf: url, encoding: .utf8) {
            LauncherAction.copy(text, title: String(localized: "Texte copié"))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
        Toast.show(icon: "doc.on.doc", title: String(localized: "Fichier copié"), message: url.lastPathComponent, autoHide: 2.5)
    }

    /// ⌘⌫ : retire le fichier choisi, ou arrête le travail.
    func removeSelectedToolFile() {
        guard let session, let row = selectedToolRow else { return }
        if session.isRunning { session.task?.cancel(); return }
        guard session.isReady, row.id.hasPrefix("toolfile:") else { return }
        session.files.removeAll { $0.path == row.path }
        session.automatic = false
        if session.files.isEmpty { session.phase = .picking; query = ""; selection = 0 }
        update()
    }

    private func moveFile(_ path: String, by delta: Int) {
        guard let session, let i = session.files.firstIndex(where: { $0.path == path }), session.files.indices.contains(i + delta) else { return }
        session.files.swapAt(i, i + delta)
        session.automatic = false
        update()
        if let row = flat.firstIndex(where: { $0.id == "toolfile:" + path }) { selection = row }
    }

    func toolActions(_ add: (String, String, String, String?, @escaping () -> Void) -> Void) {
        guard let row = selectedToolRow else { return }
        guard let session else { add("open", String(localized: "Ouvrir « \(row.title) »"), "arrow.up.forward.app", "↩") { [weak self] in self?.performTool(.primary) }; return }
        switch session.phase {
        case .picking:
            add("take", String(localized: "Choisir « \(row.title) »"), "checkmark.circle", "↩") { [weak self] in self?.performTool(.primary) }
            if row.id.hasPrefix("toolpick:"), !session.tool.takesOne { add("more", String(localized: "Choisir et en prendre d'autres"), "plus.circle", "⌘↩") { [weak self] in self?.performTool(.secondary) } }
        case .ready:
            add("run", String(localized: "Lancer « \(session.tool.title) »"), "play.fill", "⌘↩") { [weak self] in self?.performTool(.secondary) }
            if row.id.hasPrefix("toolfile:"), let path = row.path, let i = session.files.firstIndex(where: { $0.path == path }) {
                if i > 0 { add("up", String(localized: "Monter dans la liste"), "arrow.up", nil) { [weak self] in self?.moveFile(path, by: -1) } }
                if i < session.files.count - 1 { add("down", String(localized: "Descendre dans la liste"), "arrow.down", nil) { [weak self] in self?.moveFile(path, by: 1) } }
                add("remove", String(localized: "Retirer de la liste"), "minus.circle", "⌘⌫") { [weak self] in self?.removeSelectedToolFile() }
            }
        case .running:
            add("stop", String(localized: "Arrêter"), "stop.fill", "⌘⌫") { [weak self] in self?.removeSelectedToolFile() }
        case .done:
            guard row.id.hasPrefix("toolout:") else { return }
            add("open", String(localized: "Ouvrir « \(row.title) »"), "arrow.up.forward.app", "↩") { [weak self] in self?.performTool(.primary) }
            add("finder", String(localized: "Afficher dans le Finder"), "folder", "⌘↩") { [weak self] in self?.performTool(.secondary) }
            add("copy", session.tool == .transcribe ? String(localized: "Copier le texte") : String(localized: "Copier le fichier"), "doc.on.doc", "⇧↩") { [weak self] in self?.performTool(.alternate) }
        case .failed: break
        }
    }

    // MARK: Pied

    var toolFooter: String {
        guard let session else { return String(localized: "Tout se fait sur ce Mac") }
        switch session.phase {
        case .picking: return session.files.isEmpty ? session.tool.title : String(localized: "Déjà choisi : \(Self.count(session.files.count))")
        case .ready: return String(localized: "L'original reste intact")
        case .running: return String(localized: "Continue même si vous fermez")
        case .done, .failed: return session.tool.title
        }
    }

    var toolHints: [(String, String)] {
        let back = (String(localized: "Revenir"), "⎋")
        guard let row = selectedToolRow else { return [back] }
        guard let session else { return [(String(localized: "Choisir"), "↩"), back] }
        switch session.phase {
        case .picking:
            return [(String(localized: "Choisir"), "↩")] + (row.id.hasPrefix("toolpick:") && !session.tool.takesOne ? [(String(localized: "En prendre plusieurs"), "⌘↩")] : []) + [back]
        case .ready:
            if row.id.hasPrefix("toolopt:") { return [(String(localized: "Changer"), "← →"), (String(localized: "Lancer"), "⌘↩"), back] }
            if row.id.hasPrefix("toolfile:") { return [(String(localized: "Lancer"), "↩"), (String(localized: "Retirer"), "⌘⌫"), (String(localized: "Actions"), "⌥"), back] }
            return [(row.id == "tool:run" ? String(localized: "Lancer") : String(localized: "Choisir"), "↩"), back]
        case .running: return [(String(localized: "Arrêter"), "⌘⌫"), back]
        case .done:
            guard row.id.hasPrefix("toolout:") else { return [(String(localized: "Choisir"), "↩"), back] }
            return [(String(localized: "Ouvrir"), "↩"), (String(localized: "Dans le Finder"), "⌘↩"), (String(localized: "Copier"), "⇧↩"), back]
        case .failed: return [back]
        }
    }
}
