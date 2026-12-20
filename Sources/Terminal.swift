import AppKit
import SwiftUI

/// Terminal du lanceur : tapez « > » puis une commande, ↩ l'exécute dans zsh et la sortie
/// s'affiche dans le lanceur. Le dossier courant et l'historique sont gardés d'une fois sur l'autre.
/// Les programmes plein écran (vim, top, ssh…) s'ouvrent dans l'app Terminal.
final class ShellSession: ObservableObject {
    static let shared = ShellSession()

    final class Entry: ObservableObject, Identifiable {
        let id = UUID()
        let command: String
        let directory: String
        let started = Date()
        @Published var output = ""
        @Published var exitCode: Int32?
        @Published var ended: Date?
        /// Ouverte dans l'app Terminal plutôt qu'ici.
        var openedInTerminal = false

        init(command: String, directory: String) {
            self.command = command
            self.directory = directory
        }

        var isRunning: Bool { ended == nil && !openedInTerminal }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var directory: String
    private(set) var history: [String]
    /// Position dans l'historique pendant ↑ ↓ (nil : nouvelle commande).
    private var historyIndex: Int?
    private var process: Process?
    private var running: Entry?

    private static let directoryKey = "terminalDirectory"
    private static let historyKey = "terminalHistory"
    private static let maxOutput = 120_000
    /// Programmes qui ont besoin d'un vrai terminal : envoyés dans l'app Terminal.
    private static let interactive: Set<String> = ["vim", "vi", "nvim", "nano", "emacs", "top", "htop", "btop", "less",
                                                   "more", "man", "ssh", "sudo", "tmux", "screen"]
    /// Interpréteurs : dans l'app Terminal seulement lancés seuls (sinon « python3 script.py » s'exécute ici).
    private static let repls: Set<String> = ["python3", "python", "node", "irb", "mysql", "psql", "sqlite3", "claude"]

    var isRunning: Bool { running != nil }

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.directoryKey)
        var isDir: ObjCBool = false
        if let saved, FileManager.default.fileExists(atPath: saved, isDirectory: &isDir), isDir.boolValue {
            directory = saved
        } else {
            directory = NSHomeDirectory()
        }
        history = UserDefaults.standard.stringArray(forKey: Self.historyKey) ?? []
    }

    /// Dossier courant raccourci : ~/Dev/projet.
    var shortDirectory: String { Self.abbreviate(directory) }

    static func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: Exécution

    func run(_ raw: String) {
        let command = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !isRunning else { return }
        remember(command)
        if command == "clear" { clear(); return }
        let first = command.split(separator: " ").first.map(String.init) ?? ""
        if (Self.interactive.contains(first) && !command.contains("|") && !command.contains("--version"))
            || (Self.repls.contains(first) && command == first) {
            let entry = Entry(command: command, directory: directory)
            entry.openedInTerminal = true
            entries.append(entry)
            openInTerminal(command)
            return
        }

        let entry = Entry(command: command, directory: directory)
        entries.append(entry)
        if entries.count > 60 { entries.removeFirst(entries.count - 60) }

        let cwdFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("touchpresent-cwd-\(entry.id.uuidString)")
        // La commande telle quelle, puis le dossier où elle a fini (pour que « cd » soit retenu).
        let script = """
        trap 'print -r -- "$PWD" > "$TP_CWD_FILE" 2>/dev/null; exit 130' INT TERM
        cd -- "$TP_CWD" 2>/dev/null
        \(command)
        __tp_status=$?
        print -r -- "$PWD" > "$TP_CWD_FILE" 2>/dev/null
        exit $__tp_status
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", script]
        var env = ProcessInfo.processInfo.environment
        env["TP_CWD"] = directory
        env["TP_CWD_FILE"] = cwdFile.path
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        env["CLICOLOR"] = "0"
        env["PAGER"] = "cat"
        env["GIT_PAGER"] = "cat"
        env["LANG"] = env["LANG"] ?? "fr_FR.UTF-8"
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak entry] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
            else { return }
            DispatchQueue.main.async {
                guard let entry else { return }
                self?.append(text, to: entry)
            }
        }
        process.terminationHandler = { [weak self, weak entry] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = pipe.fileHandleForReading.readDataToEndOfFile()
            let newDirectory = (try? String(contentsOf: cwdFile, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try? FileManager.default.removeItem(at: cwdFile)
            DispatchQueue.main.async {
                guard let self, let entry else { return }
                if !rest.isEmpty, let text = String(data: rest, encoding: .utf8) { self.append(text, to: entry) }
                entry.exitCode = proc.terminationStatus
                entry.ended = Date()
                if let newDirectory, !newDirectory.isEmpty, newDirectory != self.directory {
                    self.directory = newDirectory
                    UserDefaults.standard.set(newDirectory, forKey: Self.directoryKey)
                }
                self.running = nil
                self.process = nil
                self.objectWillChange.send()
            }
        }
        do {
            try process.run()
            self.process = process
            running = entry
        } catch {
            entry.output = "Impossible de lancer zsh : \(error.localizedDescription)"
            entry.exitCode = -1
            entry.ended = Date()
        }
        objectWillChange.send()
    }

    /// ⌃C ou Échap : interrompt la commande en cours (et ce qu'elle a lancé).
    func stop() {
        guard let process, process.isRunning else { return }
        let pid = process.processIdentifier
        // zsh d'abord (son piège arrête la suite du script), puis ce qu'il a lancé.
        process.interrupt()
        Self.signalChildren(of: pid, "-INT")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak process] in
            guard let process, process.isRunning else { return }
            Self.signalChildren(of: pid, "-TERM")
            process.terminate()
        }
    }

    private static func signalChildren(of pid: Int32, _ signal: String) {
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = [signal, "-P", String(pid)]
        try? pkill.run()
        pkill.waitUntilExit()
    }

    func clear() {
        entries.removeAll { !$0.isRunning }
    }

    /// ⌘↩ : la commande (ou rien) dans l'app Terminal, dans le même dossier.
    func openInTerminal(_ command: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("touchpresent-\(UUID().uuidString).command")
        let quoted = "'" + directory.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let body = "#!/bin/zsh -l\ncd \(quoted)\nrm -f \"$0\"\n" + (command.isEmpty ? "" : command + "\n") + "exec /bin/zsh -l\n"
        do {
            try body.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch { return }
        let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    private func append(_ raw: String, to entry: Entry) {
        var text = entry.output + Self.clean(raw)
        if text.count > Self.maxOutput {
            text = "… (début coupé)\n" + String(text.suffix(Self.maxOutput))
        }
        entry.output = text
    }

    /// Retire les codes de couleur et applique les retours chariot (barres de progression).
    static func clean(_ text: String) -> String {
        let noAnsi = text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}]*\u{07}",
                                               with: "", options: .regularExpression)
        return noAnsi.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { line in line.components(separatedBy: "\r").last(where: { !$0.isEmpty }) ?? "" }
            .joined(separator: "\n")
    }

    // MARK: Historique

    private func remember(_ command: String) {
        history.removeAll { $0 == command }
        history.append(command)
        if history.count > 200 { history.removeFirst(history.count - 200) }
        UserDefaults.standard.set(history, forKey: Self.historyKey)
        historyIndex = nil
    }

    /// ↑ (delta -1) et ↓ (+1) : commande précédente ou suivante ; nil revient à une ligne vide.
    func browseHistory(_ delta: Int) -> String? {
        guard !history.isEmpty else { return nil }
        var i = (historyIndex ?? history.count) + delta
        i = max(0, min(history.count, i))
        historyIndex = i == history.count ? nil : i
        return historyIndex.map { history[$0] } ?? ""
    }

    func resetHistoryBrowsing() { historyIndex = nil }
}

// MARK: - Vue

/// La sortie des commandes, dans la grande goutte du lanceur.
struct TerminalBrowser: View {
    @ObservedObject var session: ShellSession

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if session.entries.isEmpty {
                        emptyState
                    }
                    ForEach(session.entries) { entry in
                        TerminalEntryView(entry: entry)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { proxy.scrollTo("bottom") }
            .onChange(of: session.entries.count) { _ in withAnimation { proxy.scrollTo("bottom") } }
            .onReceive(Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()) { _ in
                if session.isRunning { proxy.scrollTo("bottom") }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "terminal.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(Circle().fill(Color.green.opacity(0.55).gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Terminal").font(Nacre.display(16))
                    Text("Les commandes s'exécutent dans zsh, dans \(session.shortDirectory).")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                hint("↩", "Exécuter la commande")
                hint("↑ ↓", "Commandes précédentes")
                hint("⌘↩", "Ouvrir dans l'app Terminal")
                hint("⌃C", "Arrêter la commande en cours")
                hint("⌘K", "Effacer")
                hint("⌫", "Revenir au lanceur (ligne vide)")
            }
            Text("vim, top, ssh, sudo… ont besoin d'un vrai terminal : ils s'ouvrent dans l'app Terminal.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            KeyCap(text: key, strong: true).frame(minWidth: 44, alignment: .leading)
            Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
}

private struct TerminalEntryView: View {
    @ObservedObject var entry: ShellSession.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ShellSession.abbreviate(entry.directory)).foregroundStyle(Nacre.cyan)
                Text("❯").foregroundStyle(Nacre.glow)
                Text(entry.command).foregroundStyle(.white).textSelection(.enabled)
                Spacer(minLength: 8)
                status
            }
            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
            if !entry.output.isEmpty {
                Text(entry.output.hasSuffix("\n") ? String(entry.output.dropLast()) : entry.output)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.28)))
            }
        }
    }

    @ViewBuilder private var status: some View {
        if entry.openedInTerminal {
            badge("Ouvert dans Terminal", .secondary)
        } else if entry.isRunning {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("⌃C pour arrêter").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            }
        } else if let code = entry.exitCode {
            HStack(spacing: 6) {
                if let ended = entry.ended {
                    Text(Self.duration(ended.timeIntervalSince(entry.started)))
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                }
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(entry.output, forType: .string) } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Copier la sortie")
                code == 0 ? badge("OK", Color.green) : badge("Code \(code)", Color.red)
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .bold, design: .rounded))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.22)))
            .foregroundStyle(color == .secondary ? Color.secondary : color)
    }

    private static func duration(_ t: TimeInterval) -> String {
        t < 1 ? String(format: "%.0f ms", t * 1000) : t < 60 ? String(format: "%.1f s", t) : PresentationTimer.format(Int(t))
    }
}
