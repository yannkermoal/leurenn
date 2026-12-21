import AppKit
import Darwin

/// Serveurs localhost de l'utilisateur (mode « Serveurs localhost » du lanceur) : ports TCP à l'écoute,
/// programme, framework reconnu et dossier du projet. Lu seulement pendant que le mode est ouvert.
enum LocalServers {
    struct Server {
        let port: Int
        let pid: pid_t
        let program: String
        /// « Next.js », « Vite », « PostgreSQL »… ou le nom du programme.
        let label: String
        /// Dossier où le serveur a été lancé (nil pour les apps, lancées depuis « / »).
        let folder: String?
        /// Accessible depuis le réseau local (écoute sur toutes les adresses), pas seulement depuis ce Mac.
        let exposed: Bool
        let isDev: Bool
        /// Base de données ou autre service qui ne parle pas HTTP : ↩ copie l'adresse au lieu d'ouvrir.
        let isWeb: Bool

        var url: String { isWeb ? "http://localhost:\(port)" : "localhost:\(port)" }
    }

    private static let runtimes: Set<String> = [
        "node", "python", "python3", "ruby", "php", "java", "deno", "bun", "go", "dotnet", "beam.smp", "uvicorn",
        "gunicorn", "nginx", "httpd", "caddy", "postgres", "redis-server", "mysqld", "mongod", "ollama",
        "com.docker.backend", "docker-proxy", "vite", "hugo", "jekyll", "rails", "puma", "esbuild", "air",
    ]
    private static let notWeb: [String: String] = ["postgres": "PostgreSQL", "redis-server": "Redis", "mysqld": "MySQL",
                                                   "mongod": "MongoDB"]
    /// Mots de la ligne de commande → framework affiché (le premier trouvé l'emporte).
    private static let frameworks: [(String, String)] = [
        ("next", "Next.js"), ("nuxt", "Nuxt"), ("astro", "Astro"), ("remix", "Remix"), ("svelte-kit", "SvelteKit"),
        ("vite", "Vite"), ("webpack", "Webpack"), ("storybook", "Storybook"), ("expo", "Expo"), ("angular", "Angular"),
        ("react-scripts", "Create React App"), ("uvicorn", "Uvicorn"), ("gunicorn", "Gunicorn"), ("flask", "Flask"),
        ("manage.py", "Django"), ("streamlit", "Streamlit"), ("jupyter", "Jupyter"), ("http.server", "Python http.server"),
        ("rails", "Rails"), ("puma", "Puma"), ("hugo", "Hugo"), ("jekyll", "Jekyll"), ("ollama", "Ollama"),
        ("com.docker", "Docker"), ("deno", "Deno"), ("bun", "Bun"), ("php", "PHP"),
    ]

    /// Lit la liste (à appeler hors du fil principal).
    static func snapshot() -> [Server] {
        let raw = run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"])
        var found: [pid_t: (program: String, ports: [Int: Bool])] = [:]
        var pid: pid_t = 0, program = ""
        for line in raw.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = pid_t(value) ?? 0
            case "c": program = value.replacingOccurrences(of: "\\x20", with: " ")
            case "n":
                guard let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) else { continue }
                let host = String(value[..<colon])
                let exposed = host == "*" || host == "0.0.0.0" || host == "[::]"
                var entry = found[pid] ?? (program, [:])
                entry.ports[port] = (entry.ports[port] ?? false) || exposed
                found[pid] = entry
            default: break
            }
        }
        guard !found.isEmpty else { return [] }
        let commands = commandLines(Array(found.keys))
        let me = ProcessInfo.processInfo.processIdentifier
        var servers: [Server] = []
        for (pid, entry) in found where pid != me {
            let command = commands[pid] ?? entry.program
            let executable = ((command.split(separator: " ").first.map(String.init) ?? entry.program) as NSString).lastPathComponent
            let names = [entry.program.lowercased(), executable.lowercased()]
            let isRuntime = names.contains { runtimes.contains($0) || $0.hasPrefix("python") }
            // Une app (programme dans un .app) n'est pas un projet, même lancée depuis un autre dossier.
            let inApp = command.contains(".app/Contents/") && !isRuntime
            let folder = workingDirectory(pid).flatMap { isProjectFolder($0) ? $0 : nil }
            let isDev = isRuntime || (folder != nil && !inApp)
            let lower = command.lowercased()
            let dbName = names.compactMap { notWeb[$0] }.first
            let framework = isRuntime ? frameworks.first { lower.contains($0.0) }?.1 : nil
            let label = dbName ?? framework ?? entry.program
            for (port, exposed) in entry.ports {
                servers.append(Server(port: port, pid: pid, program: entry.program, label: label, folder: folder,
                                      exposed: exposed, isDev: isDev, isWeb: dbName == nil))
            }
        }
        return servers.sorted { ($0.isDev ? 0 : 1, $0.port) < ($1.isDev ? 0 : 1, $1.port) }
    }

    static func describe(_ server: Server) -> String {
        var parts = [server.label]
        if let folder = server.folder { parts.append(ShellSession.abbreviate(folder)) }
        parts.append("PID \(server.pid)")
        if server.exposed { parts.append(String(localized: "visible sur le réseau")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    static func open(_ server: Server) {
        guard server.isWeb, let url = URL(string: server.url) else { copy(server); return }
        NSWorkspace.shared.open(url)
    }

    static func copy(_ server: Server) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(server.url, forType: .string)
        Toast.show(icon: "doc.on.doc", title: String(localized: "Adresse copiée"), message: server.url, autoHide: 2)
    }

    static func stop(_ server: Server) {
        let ok = kill(server.pid, SIGTERM) == 0
        Toast.show(icon: ok ? "stop.circle.fill" : "exclamationmark.triangle.fill",
                   title: ok ? String(localized: "Serveur arrêté") : String(localized: "Impossible d'arrêter"),
                   message: "\(server.label) · port \(server.port)", autoHide: 2.5)
    }

    static func revealFolder(_ server: Server) {
        guard let folder = server.folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
    }

    // MARK: Outils

    /// Un vrai dossier de travail : ni la racine, ni le dossier personnel, ni ~/Library, ni l'intérieur d'une app.
    private static func isProjectFolder(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        return path != "/" && path != home && !path.hasPrefix(home + "/Library") && !path.contains(".app")
            && !path.hasPrefix("/Applications") && !path.hasPrefix("/System") && !path.hasPrefix("/Library")
    }

    private static func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty ? nil : path
    }

    private static func commandLines(_ pids: [pid_t]) -> [pid_t: String] {
        let raw = run("/bin/ps", ["-o", "pid=,command=", "-p", pids.map(String.init).joined(separator: ",")])
        var result: [pid_t: String] = [:]
        for line in raw.split(separator: "\n") {
            let trimmed = line.drop { $0 == " " }
            guard let space = trimmed.firstIndex(of: " "), let pid = pid_t(trimmed[..<space]) else { continue }
            result[pid] = String(trimmed[trimmed.index(after: space)...])
        }
        return result
    }

    private static func run(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
