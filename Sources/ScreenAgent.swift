import AppKit

/// « Corriger l'erreur à l'écran » : on entoure l'erreur, Touch Present lit son texte et ouvre un agent de code
/// (Claude Code, Codex ou Gemini CLI) dans le dossier du projet, avec la capture et la consigne.
/// L'agent montre sa piste et son correctif ; rien n'est modifié sans que vous le validiez dans le Terminal.
enum ScreenAgent {
    /// Agents qui savent partir d'une consigne en ligne de commande, dans cet ordre de préférence.
    static let preferred = ["claude", "codex", "gemini"]

    static var agent: CodingAgent? {
        let installed = CodingAgent.installed
        return preferred.lazy.compactMap { name in installed.first { $0.command == name } }.first
    }

    static var projectFolder: String? {
        get { UserDefaults.standard.string(forKey: "agentProjectFolder") }
        set { UserDefaults.standard.set(newValue, forKey: "agentProjectFolder") }
    }

    static var capturesFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Touch Present/Captures pour agents", isDirectory: true)
    }

    static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func prompt(image: String, text: String) -> String {
        var prompt = "La capture d'écran \(image) montre une erreur. "
        let seen = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !seen.isEmpty { prompt += "Texte lu sur la capture :\n\(String(seen.prefix(1500)))\n\n" }
        prompt += "Trouve la cause dans ce projet, explique-la en deux phrases, puis propose le correctif. Montre-le-moi avant de modifier un fichier."
        return prompt
    }

    /// Commande Terminal pour chaque agent (image jointe quand l'agent le permet).
    static func command(agent: String, image: String, prompt: String) -> String {
        switch agent {
        case "codex": return "codex -i \(quote(image)) \(quote(prompt))"
        case "gemini": return "gemini -i \(quote(prompt + "\n@" + image))"
        default: return "claude \(quote(prompt))"
        }
    }

    static func chooseFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = String(localized: "Choisir")
        panel.message = String(localized: "Dossier du projet où chercher l'erreur")
        if let current = projectFolder { panel.directoryURL = URL(fileURLWithPath: current) }
        AppFront.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        projectFolder = url.path
        return url.path
    }

    static func start() {
        guard let agent else {
            Toast.show(icon: "terminal", title: String(localized: "Corriger l'erreur à l'écran"),
                       message: String(localized: "Installez Claude Code, Codex ou Gemini CLI : la commande doit marcher dans le Terminal."), autoHide: 6)
            return
        }
        guard let folder = projectFolder ?? chooseFolder() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            OverlayManager.shared.captureRegion { image, _ in
                guard let image else { return }
                launch(agent: agent, folder: folder, image: image)
            }
        }
    }

    static func launch(agent: CodingAgent, folder: String, image: CGImage) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HH.mm.ss"
        let file = capturesFolder.appendingPathComponent("erreur-\(f.string(from: Date())).png")
        do {
            try FileManager.default.createDirectory(at: capturesFolder, withIntermediateDirectories: true)
            guard let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return }
        } catch { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let text = ScreenMemory.recognize(image)
            let line = command(agent: agent.command, image: file.path, prompt: prompt(image: file.path, text: text))
            DispatchQueue.main.async {
                openTerminal(in: folder, command: line)
                Toast.show(icon: "sparkle", title: String(localized: "\(agent.title) cherche l'erreur"),
                           message: String(localized: "Dans \((folder as NSString).lastPathComponent), dans le Terminal."),
                           primary: (String(localized: "Changer de dossier"), { _ = chooseFolder() }), autoHide: 6)
            }
        }
    }

    static func openTerminal(in folder: String, command: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("touchpresent-\(UUID().uuidString).command")
        let body = "#!/bin/zsh -l\ncd \(quote(folder))\nrm -f \"$0\"\n\(command)\nexec /bin/zsh -l\n"
        do {
            try body.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch { return }
        let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }
}
