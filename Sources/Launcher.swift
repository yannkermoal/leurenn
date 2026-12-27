import AppKit
import Combine
import SwiftUI

// MARK: - Éléments

/// Une ligne du lanceur : app, commande, réglage, fichier, calcul…
struct LauncherItem: Identifiable {
    enum Icon {
        case file(String)
        case symbol(String, Color)
        /// Aperçu d'un fichier image.
        case picture(String)
    }

    let id: String
    let title: String
    var subtitle = ""
    let kind: String
    let icon: Icon
    var keywords: [String] = []
    /// Raccourci affiché à droite.
    var accessory: String?
    /// Mention courte qui n'est pas une touche (« dans 12 min », « en cours »).
    var note: String?
    /// Chemin (apps, fichiers) : ⌘↩ l'affiche dans le Finder.
    var path: String?
    var calculation: Calculator.Result?
    /// Ne ferme pas le lanceur (ex. : ouvrir l'historique du presse-papiers).
    var keepsOpen = false
    /// Dernière ouverture d'une app, d'après Spotlight.
    var lastUsed: Date?
    /// Alias donné par l'utilisateur, ou mot-clé d'un lien rapide : le taper met la ligne en tête.
    var alias: String?
    /// Avancement d'un travail (0 à 1), en fin trait sous la ligne.
    var progress: Double?
    let run: () -> Void

    /// Type affiché à droite : `kind` reste l'identifiant français (comparé dans le code), traduit seulement à l'affichage.
    var kindLabel: String { Bundle.main.localizedString(forKey: kind, value: nil, table: nil) }
}

struct LauncherSection: Identifiable {
    let title: String
    let items: [LauncherItem]
    var id: String { title }
}

// MARK: - Sources

enum LauncherSources {
    /// Apps des dossiers Applications, avec leur nom anglais en mot-clé (« Calculator » pour Calculette).
    static func apps() -> [LauncherItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       "\(home)/Applications", "/System/Library/CoreServices/Applications"]
        var seen = Set<String>(), items: [LauncherItem] = []
        func add(_ path: String) {
            let url = URL(fileURLWithPath: path)
            let bundle = Bundle(url: url)
            let id = bundle?.bundleIdentifier ?? path
            guard !seen.contains(id), id != Bundle.main.bundleIdentifier else { return }
            seen.insert(id)
            let name = fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            var keywords: [String] = []
            if let english = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String, english != name { keywords.append(english) }
            let used = MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            items.append(LauncherItem(id: "app:" + id, title: name, kind: "Application", icon: .file(path),
                                      keywords: keywords, path: path, lastUsed: used) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            })
        }
        for folder in folders {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                add("\(folder)/\(name)")
            }
            // Sous-dossiers d'apps (« Adobe Photoshop 2026/… »)
            if folder == "/Applications" {
                for sub in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where !sub.hasSuffix(".app") && !sub.hasPrefix(".") {
                    for name in (try? fm.contentsOfDirectory(atPath: "\(folder)/\(sub)")) ?? [] where name.hasSuffix(".app") {
                        add("\(folder)/\(sub)/\(name)")
                    }
                }
            }
        }
        add("/System/Library/CoreServices/Finder.app")
        return items
    }

    /// Rubriques des Réglages Système.
    static let systemSettings: [LauncherItem] = {
        let panes: [(String, String, String, Color, [String])] = [
            ("Wi-Fi", "com.apple.wifi-settings-extension", "wifi", .blue, ["internet", "réseau sans fil"]),
            ("Bluetooth", "com.apple.BluetoothSettings", "dot.radiowaves.left.and.right", .blue, ["casque", "airpods"]),
            (String(localized: "Réseau"), "com.apple.Network-Settings.extension", "network", .blue, ["vpn", "ethernet", "network"]),
            (String(localized: "Notifications"), "com.apple.Notifications-Settings.extension", "bell.badge.fill", .red, []),
            (String(localized: "Son"), "com.apple.Sound-Settings.extension", "speaker.wave.2.fill", .pink, ["volume", "micro", "sortie audio"]),
            (String(localized: "Concentration"), "com.apple.Focus-Settings.extension", "moon.fill", .indigo, ["ne pas déranger", "focus"]),
            (String(localized: "Temps d'écran"), "com.apple.Screen-Time-Settings.extension", "hourglass", .indigo, []),
            (String(localized: "Général"), "com.apple.systempreferences.GeneralSettings", "gearshape.fill", .gray, ["general"]),
            (String(localized: "Apparence"), "com.apple.Appearance-Settings.extension", "circle.lefthalf.filled", .gray, ["mode sombre", "dark mode", "couleur d'accentuation"]),
            (String(localized: "Accessibilité"), "com.apple.Accessibility-Settings.extension", "accessibility", .blue, ["zoom", "voiceover"]),
            (String(localized: "Centre de contrôle"), "com.apple.ControlCenter-Settings.extension", "switch.2", .gray, ["barre des menus"]),
            (String(localized: "Siri et Spotlight"), "com.apple.Siri-Settings.extension", "magnifyingglass", .purple, ["siri", "apple intelligence"]),
            (String(localized: "Confidentialité et sécurité"), "com.apple.settings.PrivacySecurity.extension", "hand.raised.fill", .blue, ["autorisations", "privacy", "ouvrir quand même"]),
            (String(localized: "Bureau et Dock"), "com.apple.Desktop-Settings.extension", "dock.rectangle", .gray, ["dock", "mission control", "coins actifs"]),
            (String(localized: "Moniteurs"), "com.apple.Displays-Settings.extension", "display", .blue, ["écran", "résolution", "luminosité", "night shift"]),
            (String(localized: "Fond d'écran"), "com.apple.Wallpaper-Settings.extension", "photo.fill", .cyan, ["wallpaper"]),
            (String(localized: "Économiseur d'écran"), "com.apple.ScreenSaver-Settings.extension", "sparkles.tv", .cyan, []),
            (String(localized: "Batterie"), "com.apple.Battery-Settings.extension", "battery.75percent", .green, ["énergie", "économie d'énergie"]),
            (String(localized: "Écran verrouillé"), "com.apple.Lock-Screen-Settings.extension", "lock.fill", .gray, ["veille"]),
            (String(localized: "Touch ID et mot de passe"), "com.apple.Touch-ID-Settings.extension", "touchid", .red, ["empreinte"]),
            (String(localized: "Utilisateurs et groupes"), "com.apple.Users-Groups-Settings.extension", "person.2.fill", .gray, ["compte"]),
            (String(localized: "Mots de passe"), "com.apple.Passwords-Settings.extension", "key.fill", .gray, []),
            (String(localized: "Comptes Internet"), "com.apple.Internet-Accounts-Settings.extension", "at", .blue, ["mail", "google"]),
            (String(localized: "Clavier"), "com.apple.Keyboard-Settings.extension", "keyboard.fill", .gray, ["raccourcis", "dictée", "keyboard"]),
            (String(localized: "Souris"), "com.apple.Mouse-Settings.extension", "computermouse.fill", .gray, []),
            ("Trackpad", "com.apple.Trackpad-Settings.extension", "rectangle.and.hand.point.up.left.fill", .gray, ["gestes"]),
            (String(localized: "Imprimantes et scanners"), "com.apple.Print-Scanner-Settings.extension", "printer.fill", .gray, ["imprimante"]),
            (String(localized: "Mise à jour de logiciels"), "com.apple.Software-Update-Settings.extension", "arrow.triangle.2.circlepath", .gray, ["macos", "update"]),
            (String(localized: "Stockage"), "com.apple.settings.Storage", "internaldrive.fill", .gray, ["disque", "espace"]),
            (String(localized: "Date et heure"), "com.apple.Date-Time-Settings.extension", "clock.fill", .gray, ["fuseau"]),
            (String(localized: "Partage"), "com.apple.Sharing-Settings.extension", "square.and.arrow.up.fill", .gray, ["airdrop", "partage d'écran"]),
            (String(localized: "Ouverture"), "com.apple.LoginItems-Settings.extension", "power", .gray, ["éléments de connexion", "démarrage"]),
            (String(localized: "Autorisations : Accessibilité"), "com.apple.preference.security?Privacy_Accessibility", "hand.raised.fill", .blue, []),
            (String(localized: "Autorisations : Enregistrement de l'écran"), "com.apple.preference.security?Privacy_ScreenCapture", "hand.raised.fill", .blue, ["capture"]),
            (String(localized: "Autorisations : Micro"), "com.apple.preference.security?Privacy_Microphone", "hand.raised.fill", .blue, ["microphone"]),
            (String(localized: "Autorisations : Surveillance de l'entrée"), "com.apple.preference.security?Privacy_ListenEvent", "hand.raised.fill", .blue, ["clavier"]),
        ]
        return panes.map { title, pane, symbol, color, keywords in
            LauncherItem(id: "pref:" + pane, title: title, subtitle: String(localized: "Réglages Système"), kind: "Réglage",
                         icon: .symbol(symbol, color), keywords: keywords + ["réglages", "préférences", "settings", "preferences"]) {
                if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
            }
        }
    }()

    /// Dossiers courants.
    static func folders() -> [LauncherItem] {
        let fm = FileManager.default
        var list: [(String, URL)] = [(String(localized: "Notes de Leurenn"), NotesStorage.folder)]
        for (name, dir) in [(String(localized: "Bureau"), FileManager.SearchPathDirectory.desktopDirectory), ("Documents", .documentDirectory),
                            (String(localized: "Téléchargements"), .downloadsDirectory), (String(localized: "Images"), .picturesDirectory), (String(localized: "Vidéos"), .moviesDirectory),
                            (String(localized: "Musique"), .musicDirectory)] {
            if let url = fm.urls(for: dir, in: .userDomainMask).first { list.append((name, url)) }
        }
        list.append(("Applications", URL(fileURLWithPath: "/Applications")))
        list.append((String(localized: "Dossier de départ"), fm.homeDirectoryForCurrentUser))
        list.append(("iCloud Drive", fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")))
        return list.filter { fm.fileExists(atPath: $0.1.path) }.map { name, url in
            LauncherItem(id: "folder:" + url.path, title: name, subtitle: url.path.replacingOccurrences(of: fm.homeDirectoryForCurrentUser.path, with: "~"),
                         kind: "Dossier", icon: .file(url.path), path: url.path) { NSWorkspace.shared.open(url) }
        }
    }

    /// Les fonctions de Leurenn.
    static func commands(_ model: LauncherModel) -> [LauncherItem] {
        func cmd(_ id: String, _ title: String, _ symbol: String, _ color: Color, _ keys: String? = nil,
                 _ keywords: [String] = [], keepsOpen: Bool = false, _ run: @escaping () -> Void) -> LauncherItem {
            LauncherItem(id: "cmd:" + id, title: title, subtitle: "Leurenn", kind: "Commande", icon: .symbol(symbol, color),
                         keywords: keywords, accessory: keys, keepsOpen: keepsOpen, run: run)
        }
        let s = Settings.shared
        // Agents de code installés : ouverts dans l'app Terminal, dans le dossier courant du terminal du lanceur.
        let agents = CodingAgent.installed.map { agent in
            LauncherItem(id: "agent:" + agent.command, title: agent.title,
                         subtitle: String(localized: "Dans \(ShellSession.abbreviate(ShellSession.shared.directory)) · Terminal"),
                         kind: "Commande", icon: .symbol(agent.symbol, .orange), keywords: agent.keywords) {
                ShellSession.shared.openInTerminal(agent.command)
            }
        }
        // Chaque post-it peut devenir un diaporama plein écran.
        let slideShows = PostItController.shared.notes.filter { !$0.isEmpty }.map { note in
            LauncherItem(id: "slides:" + note.url.path, title: String(localized: "Présenter : \(note.headline)"),
                         subtitle: String(localized: "Diaporama plein écran depuis le post-it"), kind: "Commande",
                         icon: .symbol("play.rectangle.fill", .yellow),
                         keywords: ["présenter", "diaporama", "slides", "présentation", "keynote", "post-it"]) {
                SlideShow.shared.present(note.text)
            }
        }
        let rehearsal = RehearsalCoach.shared.isRecording
        let captions = LiveCaptions.shared.showsCaptions
        let recording = ScreenRecorder.shared.isRecording
        var list = agents + slideShows + [
            cmd("fixError", String(localized: "Corriger l'erreur à l'écran avec un agent de code"), "ant.fill", .orange, nil,
                ["erreur", "bug", "corriger", "fix", "agent", "claude", "codex", "capture", "debug", "terminal"]) {
                ScreenAgent.start()
            },
            cmd("answerSimple", String(localized: "Réponses : mode Simple (rapide)"), "text.bubble", .orange, nil,
                ["mode", "réponse", "simple", "rapide", "ia"]) { DeepConfig.set(.simple) },
            cmd("answerExtended", String(localized: "Réponses : mode Étendu (arguments et extraits contrôlés)"), "text.badge.checkmark", .orange, nil,
                ["mode", "réponse", "étendu", "arguments", "ia"]) { DeepConfig.set(.extended) },
            cmd("answerExpert", String(localized: "Réponses : mode Expert (contradicteur, vérification, rapport)"), "checkmark.seal", .orange, nil,
                ["mode", "réponse", "expert", "contradicteur", "rapport", "vérification", "ia"]) { DeepConfig.set(.expert) },
            cmd("searchBench", String(localized: "Mesurer la recherche des bibliothèques"), "gauge.with.dots.needle.50percent", .teal, nil,
                ["mesure", "évaluer", "rag", "recherche", "qualité", "reranker", "bibliothèque", "test"]) {
                SearchBench.choose()
            },
            cmd("screenMemory", String(localized: "Mémoire de l'écran : retrouver un texte vu"), "brain.head.profile", .indigo, nil,
                ["mémoire", "retrouver", "vu", "écran", "historique", "recherche", "rewind", "souvenir"]) {
                ScreenMemory.shared.showSearch()
            },
            cmd("audience", String(localized: "Questions du public (QR code)"), "person.3.sequence.fill", .cyan, nil,
                ["questions", "public", "audience", "q&a", "sondage", "voter", "salle"]) {
                RemoteControl.shared.start(audience: true)
            },
            cmd("coach", LiveCoach.shared.isOn ? String(localized: "Arrêter le coach en direct") : String(localized: "Coach en direct (débit, « euh », temps)"),
                "gauge.with.needle.fill", .mint, nil, ["coach", "débit", "direct", "présentation", "parler", "euh", "live"]) {
                LiveCoach.shared.toggle()
            },
            cmd("voiceFollow", VoiceFollow.shared.isOn ? String(localized: "Ne plus suivre ma voix") : String(localized: "Diapos qui suivent ma voix"),
                "waveform.and.mic", .purple, nil, ["voix", "diapo", "automatique", "suivre", "mains libres", "diaporama"]) {
                VoiceFollow.shared.toggle()
            },
            cmd("record", recording ? String(localized: "Arrêter l'enregistrement vidéo") : String(localized: "Enregistrer l'écran en vidéo"),
                recording ? "stop.circle.fill" : "record.circle", .red, nil,
                ["vidéo", "enregistrer", "filmer", "screencast", "record", "tuto", "démo", "mp4"]) {
                ScreenRecorder.shared.toggle()
            },
            cmd("recordCamera", String(localized: "Enregistrer l'écran avec ma caméra"), "person.crop.circle.badge.plus", .red, nil,
                ["vidéo", "caméra", "webcam", "bulle", "enregistrer", "filmer", "loom", "screencast"]) {
                ScreenRecorder.shared.toggle(camera: true)
            },
            cmd("remote", RemoteControl.shared.isOn ? String(localized: "Télécommande iPhone (QR code)") : String(localized: "Télécommande sur iPhone"),
                "iphone.radiowaves.left.and.right", .cyan, nil,
                ["télécommande", "remote", "iphone", "téléphone", "android", "qr", "diapo", "keynote", "powerpoint"]) {
                RemoteControl.shared.start()
            },
            cmd("captions", captions ? String(localized: "Arrêter les sous-titres en direct") : String(localized: "Sous-titres en direct"),
                "captions.bubble.fill", .blue, nil,
                ["sous-titres", "captions", "transcription", "direct", "live", "accessibilité", "malentendant"]) {
                LiveCaptions.shared.toggle()
            },
            cmd("rehearsal", rehearsal ? String(localized: "Arrêter la répétition et voir le bilan") : String(localized: "Répéter ma présentation (coach)"),
                rehearsal ? "stop.circle.fill" : "waveform.badge.mic", .mint, nil,
                ["répéter", "répétition", "coach", "entraîner", "débit", "oral", "euh", "rehearse"]) {
                RehearsalCoach.shared.toggle()
            },
            cmd("clipboard", String(localized: "Historique du presse-papiers"), "doc.on.clipboard.fill", .orange, Shortcut.clipboard.keysOrNil, ["copier", "coller", "clipboard"],
                keepsOpen: true) { model.enterClipboard() },
            cmd("tools", String(localized: "Outils : PDF, images, audio et vidéo"), "wrench.and.screwdriver.fill", .teal, "/",
                ["outils", "fichiers", "tools", "files", "pdf", "convertir", "compresser"], keepsOpen: true) { model.enterTools() },
            cmd("awake", Awake.isForced ? String(localized: "Laisser le Mac se mettre en veille") : String(localized: "Garder le Mac éveillé"), "cup.and.saucer.fill", .brown, nil,
                ["veille", "éveillé", "caféine", "awake", "caffeine", "sleep", "amphetamine"]) { Awake.toggle() },
            cmd("servers", String(localized: "Serveurs localhost"), "server.rack", .green, nil,
                ["localhost", "port", "ports", "serveur", "dev", "server", "next", "vite", "docker", "écoute", "lsof"],
                keepsOpen: true) { model.enterServers() },
            cmd("monitor", String(localized: "Moniteur système"), "gauge.with.dots.needle.67percent", .indigo, nil,
                ["mémoire", "ram", "cpu", "processeur", "réseau", "débit", "disque", "stockage", "ip", "stats", "charge"],
                keepsOpen: true) { model.enterMonitor() },
            cmd("processes", String(localized: "Arrêter un processus"), "xmark.octagon.fill", .red, nil,
                ["kill", "process", "processus", "tuer", "forcer", "quitter", "pid", "bloqué", "moniteur"],
                keepsOpen: true) { model.enterProcesses() },
            cmd("diskAccess", String(localized: "Accès complet au disque pour le terminal"), "lock.open.fill", .green, nil,
                ["accès", "disque", "permission", "droits", "operation not permitted", "confidentialité"]) {
                ShellCommands.openFullDiskAccessSettings()
            },
            cmd("terminal", String(localized: "Terminal : exécuter une commande"), "terminal.fill", .green, ">", ["shell", "zsh", "commande", "bash", "console"],
                keepsOpen: true) { model.enterTerminal() },
            cmd("emoji", String(localized: "Emoji et symboles"), "face.smiling", .yellow, ":", ["emoji", "smiley", "émoticône", "symbole", "caractère", "symbol", "character"],
                keepsOpen: true) { model.enterEmoji() },
            cmd("agenda", String(localized: "Mon agenda"), "calendar", .red, nil,
                ["agenda", "calendrier", "calendar", "rendez-vous", "réunion", "visio", "meeting", "schedule", "planning"],
                keepsOpen: true) { model.enterAgenda() },
            cmd("library", String(localized: "Chercher dans mes bibliothèques"), "books.vertical.fill", .green, "?",
                ["bibliothèque", "cours", "documentation", "doc", "rag", "notes"],
                keepsOpen: true) { model.enterLibrary(nil) },
        ] + (ChatConfig.enabled ? [
            cmd("chat", String(localized: "Discuter avec l'IA"), "bubble.left.and.text.bubble.right.fill", .orange, Shortcut.chat.keysOrNil,
                ["chat", "discussion", "conversation", "ia", "claude", "gemini", "historique", "assistant"]) { ChatWindowController.shared.show() },
            cmd("chatNew", String(localized: "Nouvelle discussion avec l'IA"), "square.and.pencil", .orange, nil,
                ["chat", "discussion", "conversation", "ia", "claude", "gemini", "new"]) { ChatWindowController.shared.newTalk() },
        ] : []) + [
            cmd("draw", String(localized: "Dessiner sur l'écran"), "pencil.tip", brandColor, Shortcut.draw.keysOrNil, ["annoter", "draw"]) { OverlayManager.shared.toggleDrawing() },
            cmd("clear", String(localized: "Effacer les dessins"), "eraser.fill", brandColor, Shortcut.clear.keysOrNil) { OverlayManager.shared.clearDrawings() },
            cmd("captureZone", String(localized: "Capturer une zone"), "camera.viewfinder", .teal, Shortcut.captureZone.keysOrNil, ["capture", "screenshot", "copie d'écran"]) {
                OverlayManager.shared.captureSelection()
            },
            cmd("captureScreen", String(localized: "Capturer l'écran"), "camera.fill", .teal, Shortcut.captureScreen.keysOrNil, ["capture", "screenshot"]) { OverlayManager.shared.captureScreen() },
            cmd("spotlight", String(localized: "Projecteur"), "flashlight.on.fill", .orange, Shortcut.spotlight.keysOrNil, ["spotlight"]) { OverlayManager.shared.toggleSpotlight() },
            cmd("magnifier", String(localized: "Loupe"), "plus.magnifyingglass", .orange, Shortcut.magnifier.keysOrNil, ["zoom"]) { OverlayManager.shared.toggleMagnifier() },
            cmd("timer", String(localized: "Minuteur de présentation"), "timer", .orange, Shortcut.timer.keysOrNil, ["chronomètre"]) { OverlayManager.shared.timer.toggle() },
            cmd("prompter", PrompterController.shared.isVisible ? String(localized: "Fermer le prompteur") : String(localized: "Prompteur"), "text.alignleft", .orange, Shortcut.prompter.keysOrNil,
                ["notes", "teleprompter", "texte", "discours"]) { PrompterController.shared.toggle() },
            cmd("prompterQuestions", String(localized: "Prompteur : préparer les questions probables"), "sparkles", .orange, nil,
                ["questions", "réponses", "anticiper", "q&a", "faq", "ia"]) {
                PrompterController.shared.show()
                PrompterModel.shared.prepareQuestions()
            },
            cmd("prompterAnswers", String(localized: "Prompteur : réponses anticipées"), "questionmark.bubble", .orange, nil,
                ["questions", "réponses", "anticiper", "q&a", "faq", "public", "answers"]) {
                PrompterController.shared.showAnswers()
            },
            cmd("listening", MainActor.assumeIsolated({ ListeningPanelController.shared.isVisible }) ? String(localized: "Arrêter le mode écoute") : String(localized: "Mode écoute : une réponse à chaque question entendue"),
                "ear", .orange, nil,
                ["écouter", "questions", "réponses", "réunion", "visio", "micro", "ia", "listen", "answers"]) {
                MainActor.assumeIsolated { ListeningPanelController.shared.toggle() }
            },
            cmd("demo", DemoMode.shared.isOn ? String(localized: "Quitter le mode Démo") : String(localized: "Mode Démo"), "play.rectangle.fill", .orange, Shortcut.demo.keysOrNil,
                ["présentation", "partage d'écran", "démo", "presenter"]) { DemoMode.shared.toggle() },
            cmd("captureAI", String(localized: "Capture → IA : montrer une zone de l'écran"), "camera.viewfinder", .purple, nil,
                ["capture", "image", "vision", "claude", "expliquer", "ocr"]) {
                DispatchQueue.main.async { model.captureForAI() }
            },
            cmd("postit", String(localized: "Nouveau post-it"), "note.text.badge.plus", .yellow, Shortcut.postit.keysOrNil, ["note", "post it"]) { PostItController.shared.newNote() },
            cmd("postits", PostItController.shared.areVisible ? String(localized: "Masquer les post-it") : String(localized: "Afficher les post-it"), "note.text", .yellow, nil,
                ["post it"]) { PostItController.shared.toggleAll() },
            cmd("alignPostits", String(localized: "Aligner les post-it"), "rectangle.grid.1x2.fill", .yellow, nil, ["ranger", "post it"]) {
                PostItController.shared.alignAll()
            },
            cmd("todo", String(localized: "Liste de tâches"), "checklist", .green, Shortcut.todo.keysOrNil, ["todo", "à faire"]) { TodoPanelController.shared.toggle() },
            cmd("tasks", String(localized: "Chercher ou ajouter une tâche"), "checklist.checked", .green, "+", ["tâche", "todo", "à faire", "ajouter", "rappel", "task", "aujourd'hui"],
                keepsOpen: true) { model.enterTasks() },
            cmd("focus", String(localized: "Session de concentration"), "scope", .indigo, Shortcut.focus.keysOrNil, ["pomodoro", "focus", "concentration"]) {
                FocusController.shared.toggleSession()
            },
            cmd("day", String(localized: "Ma journée"), "chart.bar.fill", .blue, Shortcut.day.keysOrNil, ["temps", "rize", "statistiques"]) { DashboardController.shared.show() },
            cmd("projects", String(localized: "Projets et facturation"), "briefcase.fill", .green, nil, ["factures", "clients", "heures"]) {
                DashboardController.shared.show()
                DashboardModel.shared.tab = .projects
            },
            cmd("meeting", MeetingRecorder.shared.isRecording ? String(localized: "Arrêter l'enregistrement de la réunion") : String(localized: "Enregistrer une réunion"),
                "record.circle", .red, Shortcut.meeting.keysOrNil, ["appel", "visio", "zoom", "meet", "transcription"]) { MeetingRecorder.shared.toggle() },
            cmd("dictations", String(localized: "Historique des dictées"), "waveform", .purple, nil, ["dictée", "transcription"]) {
                DictationHistoryController.shared.show(tab: 0)
            },
            cmd("meetings", String(localized: "Comptes rendus de réunion"), "doc.text.fill", .red, nil, ["réunions", "résumés"]) {
                DictationHistoryController.shared.show(tab: 1)
            },
            cmd("keys", s.showKeys ? String(localized: "Masquer les touches") : String(localized: "Afficher les touches"), "keyboard.fill", .indigo, Shortcut.keys.keysOrNil) {
                Settings.shared.showKeys.toggle()
            },
            cmd("cursor", s.highlightCursor ? String(localized: "Ne plus surligner le curseur") : String(localized: "Surligner le curseur"), "cursorarrow.rays", .cyan, Shortcut.cursor.keysOrNil) {
                Settings.shared.highlightCursor.toggle()
            },
            cmd("settings", String(localized: "Réglages de Leurenn"), "gearshape.fill", .gray, "⌘,", ["préférences", "options"]) {
                SettingsWindowController.shared.show()
            },
            cmd("updates", String(localized: "Rechercher les mises à jour"), "arrow.down.circle.fill", .blue, nil, ["update", "version"]) {
                Updater.shared.check(manual: true)
            },
            cmd("quit", String(localized: "Quitter Leurenn"), "power", .gray, nil, ["fermer"]) { NSApp.terminate(nil) },
        ]
        for pane in SettingsPane.allCases {
            list.append(cmd("settings." + pane.rawValue, String(localized: "Réglages : \(pane.title)"), pane.icon, pane.color, nil, ["préférences"]) {
                SettingsWindowController.shared.show(pane)
            })
        }
        return list
    }
}

// MARK: - Recherche

enum Fuzzy {
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .replacingOccurrences(of: "’", with: "'")
    }

    /// Note de correspondance (0 à 100), ou nil.
    static func score(_ q: String, _ text: String) -> Double? {
        let t = fold(text)
        if t == q { return 100 }
        if t.hasPrefix(q) { return 90 - min(10, Double(t.count - q.count) * 0.2) }
        let words = t.split(whereSeparator: { " -_.()/:'".contains($0) }).map(String.init)
        let queryWords = q.split(separator: " ").map(String.init)
        if queryWords.count > 1 {
            return queryWords.allSatisfy { w in words.contains { $0.hasPrefix(w) } } ? 74 : nil
        }
        if words.contains(where: { $0.hasPrefix(q) }) { return 78 }
        if q.count >= 2, String(words.compactMap(\.first)).hasPrefix(q) { return 72 }
        // Majuscules internes : « vsc » pour « VSCode », « ps » pour « PhotoShop ».
        let capitals = String(text.filter(\.isUppercase)).lowercased()
        if q.count >= 2, capitals.count >= q.count, capitals.hasPrefix(q) { return 68 }
        if q.count >= 3, t.contains(q) { return 55 }
        guard q.count >= 2 else { return nil }
        // Lettres dans l'ordre (« ntprs » → « Nouveau post-it »)
        var gaps = 0, qi = q.startIndex, run = 0
        for c in t {
            guard qi < q.endIndex else { break }
            if c == q[qi] { qi = q.index(after: qi); run += 1 } else if run > 0 { gaps += 1 }
        }
        guard qi == q.endIndex, t.first == q.first || words.contains(where: { $0.first == q.first }) else { return nil }
        return max(12, 40 - Double(gaps) * 1.5)
    }
}

/// Usage : ce qui est ouvert souvent et récemment remonte.
enum LauncherUsage {
    private static let key = "launcherUsage"

    static var all: [String: [Double]] { UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:] }

    static func record(_ id: String) {
        guard !id.hasPrefix("calc"), !id.hasPrefix("web:") else { return }
        var usage = all
        let count = (usage[id]?.first ?? 0) + 1
        usage[id] = [count, Date().timeIntervalSince1970]
        // Garder les 300 plus utiles
        if usage.count > 300 {
            usage = Dictionary(uniqueKeysWithValues: usage.sorted { boost($0.value) > boost($1.value) }.prefix(300).map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(usage, forKey: key)
    }

    static func boost(_ entry: [Double]?) -> Double {
        guard let entry, entry.count == 2 else { return 0 }
        let days = (Date().timeIntervalSince1970 - entry[1]) / 86400
        return min(18, 6 * log2(1 + entry[0])) * (days < 3 ? 1 : days < 14 ? 0.8 : 0.5)
    }
}

/// Lignes du lanceur mises en favoris (apps, commandes, textes…), dans l'ordre où elles ont été ajoutées :
/// elles ouvrent l'écran vide.
enum LauncherFavorites {
    private static let key = "launcherFavorites"

    static var all: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func contains(_ id: String) -> Bool { all.contains(id) }

    /// Ajoute ou retire ; renvoie vrai si la ligne est maintenant un favori.
    @discardableResult
    static func toggle(_ id: String) -> Bool {
        let added = !contains(id)
        UserDefaults.standard.set(added ? all + [id] : all.filter { $0 != id }, forKey: key)
        return added
    }
}

// MARK: - Modèle

final class LauncherModel: ObservableObject {
    enum Mode { case search, clipboard, terminal, library, vision, processes, monitor, servers, emoji, agenda, tasks, project, attach, prep, tool, alias, hotkey }
    /// Modes où ⎋ et ⌫ (champ vide) ramènent au niveau d'avant.
    static let lists: Set<Mode> = [.clipboard, .processes, .monitor, .servers, .emoji, .agenda, .tasks, .project, .attach, .prep, .tool]

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            actionsShown = false
            refusal = nil
            // Une réponse est affichée : ce que l'on tape est la question de suivi. Un alias : on l'écrit.
            if answering || mode == .alias || mode == .hotkey { return }
            // « > » en tête : passer au terminal, avec ce qui suit comme commande.
            if mode == .search, query.hasPrefix(">") {
                mode = .terminal
                query = String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
                return
            }
            // « ? » : chercher dans toutes les bibliothèques ; « motclé » + espace : dans une seule.
            if mode == .search, query.hasPrefix("?") {
                enterLibrary(nil, query: String(query.dropFirst()).trimmingCharacters(in: .whitespaces), prefix: true)
                return
            }
            // « : » en tête : les emoji (« :coeur »).
            if mode == .search, query.hasPrefix(":") {
                let text = String(query.dropFirst())
                openEmoji()
                query = text
                return
            }
            // « + » : une nouvelle tâche (« +appeler Paul demain »).
            if mode == .search, query.hasPrefix("+") {
                let text = String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
                openTasks(adding: true)
                query = text
                return
            }
            // « /compresser » + espace : l'outil s'ouvre, la suite cherche le fichier.
            if mode == .search, let asked = slashTool(query) {
                enterTool(asked.tool, typed: asked.rest)
                return
            }
            if mode == .tool { toolTyped() }
            if mode == .search, query.hasSuffix(" "), !query.dropLast().contains(" "),
               let lib = LibraryStore.shared.enabled.first(where: { $0.keyword == query.dropLast().lowercased() }) {
                enterLibrary(lib.id, query: "", prefix: true)
                return
            }
            selection = 0
            update()
        }
    }
    @Published private(set) var sections: [LauncherSection] = []
    @Published private(set) var clips: [ClipItem] = []
    /// Mode « Arrêter un processus » : dernière lecture, relue toutes les 3 s tant que le mode est ouvert.
    private var processes: [ProcessList.Entry] = []
    /// Mode « Serveurs localhost » : même principe, relu toutes les 3 s.
    private var servers: [LocalServers.Server] = []
    private var processTimer: Timer?
    @Published var selection = 0 { didSet { if mode == .library { refreshLinked() }; if selection != oldValue { announce() } } }
    /// Menu des actions annexes (⌥ seule, ou ⌘K) et action en surbrillance.
    @Published var actionsShown = false
    @Published var actionIndex = 0
    @Published private(set) var mode: Mode = .search {
        didSet {
            actionsShown = false
            // Pendant qu'on tape un raccourci, ceux de l'app sont relâchés : ils arrivent ici au lieu d'agir.
            if mode == .hotkey, oldValue != .hotkey { ShortcutStore.shared.suspend() }
            if mode != .hotkey, oldValue == .hotkey { ShortcutStore.shared.resume() }
        }
    }
    /// Ligne à qui l'on donne un alias ou un raccourci, et pourquoi le dernier essai a été refusé.
    @Published private(set) var target: LauncherItem?
    @Published private(set) var refusal: String?
    /// Mode « Emoji » : les rangées de la grille.
    @Published private(set) var emojis: [EmojiEntry] = []
    private(set) var emojiRows: [EmojiRow] = []
    /// Mode « Tâches » ouvert par « + » : la ligne qui ajoute passe devant celles qui existent déjà.
    private var addsTask = false
    /// Modes « Projet » et « Rattacher » : le projet ouvert, et l'élément derrière chaque ligne affichée.
    @Published private(set) var page: ProjectPage?
    private var projectRows: [String: ProjectItem] = [:]
    private var reading: UUID?
    /// Mode « Préparer » : le rendez-vous et ce qui s'y rapporte (sans contenu tant que ce n'est pas lu).
    @Published private(set) var prep: MeetingPrep?
    @Published private(set) var prepLoaded = false
    /// Question sur un projet qui attend que ses éléments soient lus.
    private var briefing: UUID?
    /// Bibliothèque choisie par son mot-clé (nil : toutes).
    @Published private(set) var libraryFilter: UUID?
    @Published private(set) var hits: [PassageHit] = [] { didSet { refreshLinked() } }
    /// Passages d'autres documents liés par le sens au passage choisi (trois au plus).
    @Published private(set) var linked: [PassageHit] = []
    private var linkedFor: Int64?
    private var linkedTask: Task<Void, Never>?
    /// Réponse de Claude affichée à la place des passages.
    @Published private(set) var answering = false
    private var weatherTask: Task<Void, Never>?
    let answer = ClaudeAnswer()
    /// Texte du champ au moment de la question : il revient quand on quitte la réponse.
    private var asked: String?
    private var answerState: AnyCancellable?
    /// Capture à montrer à l'IA (mode « Capture »).
    @Published private(set) var shot: CGImage?
    /// Question proposée quand on valide sans rien écrire.
    static let defaultVisionQuestion = String(localized: "Explique ce que montre cette capture.")
    static let visionSuggestions = [String(localized: "Explique ce que montre cette capture."), String(localized: "Retranscris le texte de la capture."),
                                    String(localized: "Trouve l'erreur et propose une correction."), String(localized: "Résume en trois points.")]
    /// Mode « Outil » : celui qui est ouvert (nil : la liste des outils), les fichiers arrivés avant d'en choisir un,
    /// ceux que l'on propose, et la sélection du Finder à l'ouverture du lanceur.
    @Published private(set) var session: ToolSession?
    var offered: [URL] = []
    var picks: [URL] = []
    private var pickedFor: String?
    private(set) var finderFiles: [URL] = []
    /// Recherche par le sens : en attente du vecteur de la question, ou mêlée aux mots.
    enum Semantic { case off, pending, merged, failed }
    @Published private(set) var semantic: Semantic = .off
    private var semanticTask: Task<Void, Never>?

    weak var field: NSTextField?
    var close: () -> Void = {}

    private var index: [LauncherItem] = []
    private var apps: [LauncherItem] = []
    private var appsLoaded: Date?
    private var files: [LauncherItem] = []
    private var fileQuery: NSMetadataQuery?
    private var fileWork: DispatchWorkItem?
    private var observers: [Any] = []

    var flat: [LauncherItem] { sections.flatMap(\.items) }

    init() {
        for name in [Rates.didLoad, Notification.Name.clipboardChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.update()
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: .librariesChanged, object: nil, queue: .main) { [weak self] _ in
            // L'index se met à jour tout seul : les résultats qu'on est en train de lire ne bougent pas.
            guard let self, self.mode != .library || self.hits.isEmpty else { return }
            self.update()
        })
        observers.append(NotificationCenter.default.addObserver(forName: .launcherChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.index.isEmpty else { return }
            self.rebuildIndex()
        })
        // Le champ et le pied du lanceur changent quand la réponse est prête (question de suivi).
        answerState = answer.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// À chaque ouverture : index à jour (apps relues au plus une fois par minute).
    func prepare(mode: Mode) {
        stopAnswer()
        if mode != .vision { shot = nil }
        trail = []
        session = nil
        offered = []
        readFinder()
        self.mode = mode
        query = ""
        selection = 0
        // Première ouverture : lit l'environnement du terminal (agents installés via nvm compris).
        ShellCommands.prepare { [weak self] in self?.rebuildIndex() }
        if appsLoaded.map({ Date().timeIntervalSince($0) > 60 }) ?? true {
            appsLoaded = Date()
            DispatchQueue.global(qos: .userInitiated).async {
                let found = LauncherSources.apps()
                DispatchQueue.main.async {
                    self.apps = found
                    self.rebuildIndex()
                }
            }
        }
        rebuildIndex()
        if mode == .emoji { openEmoji() }
        if mode == .tasks { openTasks(adding: false) }
        if mode == .agenda { openAgenda() }
        // Le prochain rendez-vous s'affiche sur l'écran vide, si l'accès au calendrier a déjà été donné.
        else if Agenda.access == .granted { Agenda.shared.refresh { [weak self] in self?.update() } }
    }

    private func rebuildIndex() {
        index = (everything() + apps).map(Self.decorate)
        update()
    }

    /// Tout ce que le lanceur propose, sauf les apps.
    func everything() -> [LauncherItem] {
        LauncherSources.commands(self) + toolItems() + SystemCommands.items + WindowManager.launcherItems + VideoStudio.launcherItems
            + ProjectStore.shared.active.map(projectItem) + SnippetStore.shared.launcherItems + QuicklinkStore.shared.launcherItems(self) + LauncherSources.systemSettings + LauncherSources.folders()
    }

    /// Ajoute à une ligne son alias et son raccourci du moment.
    private static func decorate(_ item: LauncherItem) -> LauncherItem {
        var item = item
        if let alias = LauncherCustom.shared.alias(item.id) { item.alias = alias }
        if item.accessory == nil { item.accessory = LauncherCustom.shared.hotkey(item.id)?.display }
        return item
    }

    /// Une ligne par son identifiant, pour un raccourci global (le lanceur n'a peut-être jamais été ouvert).
    func item(_ id: String) -> LauncherItem? { (everything() + apps).first { $0.id == id } }

    /// Remplace le texte du champ, le curseur à la fin.
    func fill(_ text: String) {
        query = text
        DispatchQueue.main.async { [weak self] in
            guard let field = self?.field else { return }
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
    }

    func enterClipboard() { push(); openClipboard() }

    private func openClipboard() {
        mode = .clipboard
        query = ""
        selection = 0
        update()
    }

    // MARK: Outils

    /// La liste des outils (ou ceux qui conviennent aux fichiers reçus).
    func enterTools() { push(); openTool(nil) }

    /// `typed` : la suite d'une commande « /outil … » ; elle ne revient pas au retour.
    func enter(_ session: ToolSession, typed: String? = nil) {
        if case .done = session.phase { FileJobs.forget(session) }
        if typed == nil || mode == .tool { push() }
        openTool(session, typed: typed ?? "")
    }

    private func openTool(_ session: ToolSession?, typed: String = "") {
        self.session = session
        mode = .tool
        picks = []
        pickedFor = nil
        query = typed
        selection = 0
        if let session { readDetails(session) }
        update()
    }

    /// Le Finder est devant : ce qui y est choisi est proposé, si macOS l'a déjà permis.
    private func readFinder() {
        finderFiles = []
        guard FinderSelection.isFront else { return }
        FinderSelection.read(ask: false) { [weak self] urls, _ in
            guard let self, !urls.isEmpty else { return }
            self.finderFiles = urls
            if self.mode == .tool, let session = self.session, session.isPicking, session.files.isEmpty, self.query.isEmpty {
                let files = session.tool.usable(urls)
                guard !files.isEmpty else { return }
                self.add(files, to: session)
                session.automatic = true
            } else if self.mode == .search, self.query.isEmpty { self.update() }
        }
    }

    /// Fichiers que l'outil accepte : ceux dont le nom contient la saisie, sinon ceux des deux dernières semaines.
    private func schedulePicks(_ session: ToolSession) {
        let text = query.trimmingCharacters(in: .whitespaces), key = session.id.uuidString + text
        guard pickedFor != key else { return }
        pickedFor = key
        fileWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.findFiles(text, for: session.tool) { urls in
                guard let self, self.mode == .tool, self.session === session, self.query.trimmingCharacters(in: .whitespaces) == text, self.picks != urls else { return }
                self.picks = urls
                self.update()
            }
        }
        fileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (text.isEmpty ? 0 : 0.15), execute: work)
    }

    private func findFiles(_ text: String, for tool: FileTool, _ done: @escaping ([URL]) -> Void) {
        fileQuery?.stop()
        let trees: [FileTool.Kind: String] = [.pdf: "com.adobe.pdf", .image: "public.image", .video: "public.movie", .audio: "public.audio"]
        let kinds = tool.accepted.compactMap { trees[$0] }.map { "kMDItemContentTypeTree == \"\($0)\"" }.joined(separator: " || ")
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "*", with: "\\*")
        let name = text.isEmpty ? "kMDItemFSContentChangeDate >= $time.now(-1209600)" : "kMDItemFSName == \"*\(escaped)*\"cd"
        guard !kinds.isEmpty, let predicate = NSPredicate(fromMetadataQueryString: "(\(kinds)) && \(name)") else { return }
        let query = NSMetadataQuery()
        query.predicate = predicate
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemFSContentChangeDate", ascending: false)]
        var token: Any?
        token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in
            query.stop()
            if let token { NotificationCenter.default.removeObserver(token) }
            var found: [URL] = []
            for i in 0..<min(query.resultCount, 400) where found.count < 12 {
                guard let path = (query.result(at: i) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String,
                      !path.contains("/Library/"), !path.contains("/."), !path.contains(".app/"), !path.contains("/node_modules/") else { continue }
                let url = URL(fileURLWithPath: path)
                if tool.accepts(url) { found.append(url) }
            }
            done(found)
        }
        fileQuery = query
        query.start()
    }

    func enterEmoji() { push(); openEmoji() }

    private func openEmoji() {
        mode = .emoji
        query = ""
        selection = 0
        update()
    }

    func enterAgenda() { push(); openAgenda() }

    private func openAgenda() {
        mode = .agenda
        query = ""
        selection = 0
        update()
        Agenda.shared.refresh { [weak self] in if self?.mode == .agenda { self?.update() } }
    }

    /// Le curseur reste dans le champ : VoiceOver ne verrait pas la ligne choisie changer avec ↑↓, elle lui est donc dite.
    private func announce() {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let text: String
        switch mode {
        case .library where hits.indices.contains(selection): text = [hits[selection].fullTitle, hits[selection].fileName].joined(separator: ", ")
        case .clipboard where clips.indices.contains(selection): text = clips[selection].title
        case .emoji: text = selectedEmoji?.name ?? ""
        default: text = flat.indices.contains(selection) ? [flat[selection].title, flat[selection].subtitle].filter { !$0.isEmpty }.joined(separator: ", ") : ""
        }
        guard !text.isEmpty else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: Préparer un rendez-vous

    func enterPrep(_ event: Agenda.Event) { push(); openPrep(event) }

    private func openPrep(_ event: Agenda.Event?) {
        guard let event else { mode = .search; return }
        if prep.map({ MeetingPrepWatcher.key($0.event) != MeetingPrepWatcher.key(event) }) ?? true { prep = MeetingPrep(event: event); prepLoaded = false }
        mode = .prep
        query = ""
        selection = 0
        update()
        let input = ProjectPage.Input(), token = UUID()
        reading = token
        DispatchQueue.global(qos: .userInitiated).async {
            let read = MeetingPrep.read(event, input)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.reading == token else { return }
                self.prep = read
                self.prepLoaded = true
                if self.mode == .prep { self.update() }
            }
        }
    }

    private func prepSections(_ q: String) -> [LauncherSection] {
        guard let prep else { return [] }
        projectRows = [:]
        var result: [LauncherSection] = []
        func add(_ title: String, _ items: [LauncherItem]) {
            let shown = items.filter { q.isEmpty || Fuzzy.fold($0.title + " " + $0.subtitle).contains(q) }
            if !shown.isEmpty { result.append(LauncherSection(title: title, items: shown)) }
        }
        add(Agenda.day(prep.event.start), [Agenda.item(prep.event)])
        guard prepLoaded else { return result }
        if let last = prep.last {
            let points = prep.points.enumerated().map { i, text in
                LauncherItem(id: "preppoint:\(i)", title: text, kind: "Compte rendu", icon: .symbol("checkmark.seal", .purple), path: last.path) {
                    if let path = last.path { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                }
            }
            add(String(localized: "La dernière fois"), [projectRow(last, reason: nil)] + points)
        }
        add(String(localized: "Tâches ouvertes"), prep.tasks.prefix(8).map { projectRow($0, reason: nil) })
        add(String(localized: "Documents récents"), prep.documents.map { projectRow($0, reason: nil) })
        add(String(localized: "Post-it"), prep.notes.map { projectRow($0, reason: nil) })
        if ClaudeConfig.enabled, ProjectBrief.enabled, prep.brief != nil {
            let typed = query.trimmingCharacters(in: .whitespaces)
            result.append(LauncherSection(title: String(localized: "IA"), items: [LauncherItem(
                id: "prepask", title: typed.isEmpty ? String(localized: "Me préparer à ce rendez-vous") : String(localized: "Demander « \(typed) » à \(ClaudeConfig.providerTitle)"),
                subtitle: String(localized: "Ce qui a été décidé, ce qui reste ouvert, les questions à poser"),
                kind: "IA", icon: .symbol("sparkles", .orange), accessory: "⌥↩", keepsOpen: true) { [weak self] in self?.askHere() }]))
        }
        if let project = prep.project, q.isEmpty { result.append(LauncherSection(title: String(localized: "Projet"), items: [projectItem(project)])) }
        return result
    }

    // MARK: Tâches

    func enterTasks() { push(); openTasks(adding: false) }

    private func openTasks(adding: Bool) {
        TodoStore.shared.refresh()
        addsTask = adding
        mode = .tasks
        query = ""
        selection = 0
        update()
    }

    /// Sans saisie, la liste par échéance ; en tapant, ce qui correspond, et de quoi ajouter la tâche.
    private func taskSections(_ q: String) -> [LauncherSection] {
        func row(_ item: TodoItem) -> LauncherItem { LauncherTasks.row(item, keepsOpen: true) { [weak self] in self?.finish(item) } }
        guard !q.isEmpty else {
            return TodoStore.shared.sections().filter { $0.group != .done }.map { LauncherSection(title: $0.group.title, items: $0.items.map(row)) }
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        let new = LauncherSection(title: String(localized: "Nouvelle tâche"), items: [LauncherTasks.addRow(text) { [weak self] in self?.addTask(text, stay: false) }])
        let found = LauncherTasks.matching(q).prefix(30).map(row)
        let known = found.isEmpty ? [] : [LauncherSection(title: String(localized: "Tâches"), items: found)]
        return addsTask ? [new] + known : known + [new]
    }

    /// La tâche de la ligne choisie.
    var selectedTask: TodoItem? {
        guard flat.indices.contains(selection), let id = LauncherTasks.id(of: flat[selection]) else { return nil }
        return TodoStore.shared.item(id)
    }

    /// `stay` : le lanceur reste ouvert pour en écrire une autre.
    func addTask(_ text: String, stay: Bool) {
        let info = TaskEntry(text).info
        TodoStore.shared.add(info)
        if stay { fill("") } else { close() }
        TodoStore.shared.announce([info])
    }

    private func finish(_ item: TodoItem) {
        let next = item.info.repeats == nil ? nil : String(localized: "La prochaine est prévue")
        change { $0.toggle(item.id) }
        Toast.show(icon: "checkmark.circle.fill", title: String(localized: "Tâche faite"), message: [item.info.title, next].compactMap { $0 }.joined(separator: " · "),
                   primary: (String(localized: "Annuler"), { [weak self] in TodoStore.shared.undoLast(); self?.update() }), autoHide: 5)
    }

    private func plan(_ item: TodoItem, inDays days: Int?) {
        change { $0.plan(item.id, on: days.flatMap { TaskInfo.calendar.date(byAdding: .day, value: $0, to: Date()) }) }
    }

    private func delete(_ item: TodoItem) {
        change { $0.remove(item.id) }
        Toast.show(icon: "trash", title: String(localized: "Tâche supprimée"), message: item.info.title,
                   primary: (String(localized: "Annuler"), { [weak self] in TodoStore.shared.undoLast(); self?.update() }), autoHide: 5)
    }

    /// La ligne suivante prend la place de celle qui s'en va.
    private func change(_ edit: (TodoStore) -> Void) {
        let position = selection
        edit(TodoStore.shared)
        update()
        selection = max(0, min(flat.count - 1, position))
    }

    private func taskActions(_ add: (String, String, String, String?, @escaping () -> Void) -> Void) {
        guard let item = selectedTask else { return }
        let list = mode == .tasks, info = item.info
        if !list { add("open", String(localized: "Voir dans la liste"), "checklist", "↩") { [weak self] in self?.perform(.primary) } }
        add("done", String(localized: "Marquer comme faite"), "checkmark.circle", list ? "↩" : nil) { [weak self] in self?.finish(item) }
        if info.day.map(TaskInfo.calendar.isDateInToday) != true {
            add("today", String(localized: "Faire aujourd'hui"), "sun.max", nil) { [weak self] in self?.plan(item, inDays: 0) }
        }
        add("tomorrow", String(localized: "Reporter à demain"), "sunrise", list ? "⌘↩" : nil) { [weak self] in self?.plan(item, inDays: 1) }
        if info.day != nil { add("undated", String(localized: "Sans échéance"), "calendar.badge.minus", nil) { [weak self] in self?.plan(item, inDays: nil) } }
        add("focus", String(localized: "Me concentrer dessus"), "scope", nil) { [weak self] in
            self?.close()
            FocusController.shared.startSession(task: info.title)
        }
        if list { add("open", String(localized: "Voir dans la liste"), "checklist", nil) { [weak self] in self?.close(); TodoPanelController.shared.show(.all) } }
        add("delete", String(localized: "Supprimer la tâche"), "trash", list ? "⌘⌫" : nil) { [weak self] in self?.delete(item) }
    }

    // MARK: Projets

    /// Ligne d'un projet dans la recherche : son nom, son client et ses mots-clés l'ouvrent.
    private func projectItem(_ project: Project) -> LauncherItem {
        LauncherItem(id: "project:" + project.id, title: project.name, subtitle: project.client, kind: "Projet",
                     icon: .symbol("folder.fill", project.color), keywords: ([project.client] + project.rules).filter { !$0.isEmpty }, keepsOpen: true) {
            [weak self] in self?.enterProject(project.id)
        }
    }

    func enterProject(_ id: String) { push(); openProject(id) }

    /// Montre tout de suite ce qui a déjà été lu de ce projet, puis le relit.
    private func openProject(_ id: String?) {
        guard let project = ProjectStore.shared.project(id: id) else { mode = .search; return }
        mode = .project
        query = ""
        selection = 0
        if page?.project.id != project.id { page = ProjectPage(project: project) }
        update()
        let input = ProjectPage.Input(), token = UUID()
        reading = token
        DispatchQueue.global(qos: .userInitiated).async {
            let read = ProjectPage.read(project, input)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.reading == token else { return }
                self.show(read)
            }
        }
    }

    /// Remplace la page ; la ligne choisie le reste.
    private func show(_ page: ProjectPage) {
        self.page = page
        guard mode == .project || mode == .attach else { return }
        let chosen = flat.indices.contains(selection) && selection > 0 ? flat[selection].id : nil
        update()
        if let chosen, let i = flat.firstIndex(where: { $0.id == chosen }) { selection = i }
    }

    /// Le projet, par sections. Sans saisie, l'essentiel ; en tapant, on cherche dans tout ce qui lui est rattaché.
    private func projectSections(_ q: String) -> [LauncherSection] {
        guard let page else { return [] }
        projectRows = [:]
        var result: [LauncherSection] = []
        for kind in ProjectItem.Kind.allCases {
            let all = page.linked.filter { $0.kind == kind && (q.isEmpty || Fuzzy.fold($0.title).contains(q)) }.sorted(by: Self.projectOrder(kind))
            let shown = all.prefix(q.isEmpty ? Self.projectShown[kind] ?? 5 : 40)
            let title = Self.projectTitle(kind)
            guard !shown.isEmpty else { continue }
            result.append(LauncherSection(title: shown.count < all.count ? String(localized: "\(title) · \(shown.count) sur \(all.count)") : title,
                                          items: shown.map { projectRow($0, reason: page.reasons[$0.key]?.label) }))
        }
        if page.loaded, ClaudeConfig.enabled, ProjectBrief.enabled {
            let typed = query.trimmingCharacters(in: .whitespaces)
            let ask = LauncherSection(title: String(localized: "IA"), items: [LauncherItem(
                id: "projectask", title: typed.isEmpty ? String(localized: "Faire le point sur le projet") : String(localized: "Demander « \(typed) » à \(ClaudeConfig.providerTitle)"),
                subtitle: String(localized: "D'après ses réunions, tâches, documents et rendez-vous"),
                kind: "IA", icon: .symbol("sparkles", .orange), accessory: "⌥↩", keepsOpen: true) { [weak self] in self?.askHere() }])
            // Une question passe devant ; un mot cherche d'abord dans le projet.
            if !typed.isEmpty, HeardQuestions.isQuestion(typed) { result.insert(ask, at: 0) } else { result.append(ask) }
        }
        if q.isEmpty, page.loaded {
            result.append(LauncherSection(title: String(localized: "Temps passé"), items: [LauncherItem(
                id: "projecttime", title: String(localized: "\(DayStats.format(page.month)) sur 30 jours"),
                subtitle: String(localized: "\(DayStats.format(page.week)) sur les 7 derniers jours"), kind: "Ma journée",
                icon: .symbol("clock.fill", .indigo)) { [weak self] in self?.editProject() }]))
        }
        let folders = page.project.folders.filter { q.isEmpty || Fuzzy.fold($0).contains(q) }.map { path in
            LauncherItem(id: "projectfolder:" + path, title: (path as NSString).lastPathComponent,
                         subtitle: (path as NSString).deletingLastPathComponent.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"),
                         kind: "Dossier", icon: .file(path), path: path) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
        let tools = !q.isEmpty || !page.loaded ? [] : [
            LauncherItem(id: "projectattach", title: String(localized: "Rattacher un élément…"), subtitle: String(localized: "Ce que les mots du projet n'ont pas trouvé"),
                         kind: "Projet", icon: .symbol("link", .teal), keepsOpen: true) { [weak self] in self?.enterAttach() },
            LauncherItem(id: "projectaddfolder", title: String(localized: "Ajouter un dossier…"), subtitle: String(localized: "Tous ses documents iront dans le projet"),
                         kind: "Projet", icon: .symbol("folder.badge.plus", .teal)) { [weak self] in self?.addProjectFolder() },
        ]
        if !folders.isEmpty { result.append(LauncherSection(title: String(localized: "Dossiers"), items: folders)) }
        if !tools.isEmpty { result.append(LauncherSection(title: String(localized: "Compléter le projet"), items: tools)) }
        return result
    }

    /// Ce qui n'est pas dans le projet, à y mettre d'un ↩.
    private func attachSections(_ q: String) -> [LauncherSection] {
        guard let page else { return [] }
        projectRows = [:]
        return ProjectItem.Kind.allCases.compactMap { kind in
            let all = page.others.filter { $0.kind == kind && (q.isEmpty || Fuzzy.fold($0.title).contains(q)) }.sorted(by: Self.projectOrder(kind))
            let items = all.prefix(q.isEmpty ? 8 : 40).map { projectRow($0, reason: page.project.links[$0.key] == false ? String(localized: "retiré à la main") : nil) }
            let title = Self.projectTitle(kind)
            return items.isEmpty ? nil : LauncherSection(title: items.count < all.count ? String(localized: "\(title) · \(items.count) sur \(all.count)") : title, items: items)
        }
    }

    /// Lignes montrées avant de taper quoi que ce soit.
    private static let projectShown: [ProjectItem.Kind: Int] = [.event: 3, .task: 6, .meeting: 3, .document: 6, .note: 4]

    private static func projectTitle(_ kind: ProjectItem.Kind) -> String {
        switch kind {
        case .event: return String(localized: "Prochains rendez-vous")
        case .task: return String(localized: "Tâches ouvertes")
        case .meeting: return String(localized: "Réunions")
        case .document: return String(localized: "Documents")
        case .note: return String(localized: "Post-it")
        }
    }

    /// Les rendez-vous du plus proche au plus lointain, les tâches dans l'ordre de la liste, le reste du plus récent au plus ancien.
    private static func projectOrder(_ kind: ProjectItem.Kind) -> (ProjectItem, ProjectItem) -> Bool {
        switch kind {
        case .event: return { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        case .task: return { _, _ in false }
        default: return { ($0.date ?? .distantPast, $1.title) > ($1.date ?? .distantPast, $0.title) }
        }
    }

    private func projectRow(_ item: ProjectItem, reason: String?) -> LauncherItem {
        let day = item.date.map(Self.projectDay)
        func row(_ subtitle: [String?], _ kind: String, _ icon: LauncherItem.Icon, _ run: @escaping () -> Void) -> LauncherItem {
            LauncherItem(id: "in:" + item.key, title: item.title, subtitle: subtitle.compactMap { $0 }.joined(separator: " · "), kind: kind, icon: icon,
                         path: item.path, keepsOpen: mode == .attach, run: run)
        }
        let line: LauncherItem
        let url = item.path.map { URL(fileURLWithPath: $0) }
        switch item.kind {
        case .event:
            guard let event = item.event else { return row([reason], "Rendez-vous", .symbol("calendar", .red)) {} }
            let known = Agenda.item(event)
            line = LauncherItem(id: known.id, title: known.title, subtitle: [day, Agenda.hours(event), reason].compactMap { $0 }.joined(separator: " · "),
                                kind: known.kind, icon: known.icon, note: known.note, keepsOpen: mode == .attach, run: known.run)
        case .task: line = row([day, reason], "Tâche", .symbol("circle", .orange)) { TodoPanelController.shared.show(.all) }
        case .meeting: line = row([day, reason], "Réunion", .symbol("person.2.wave.2.fill", .purple)) { if let url { NSWorkspace.shared.open(url) } }
        case .note: line = row([reason], "Post-it", .symbol("note.text", .yellow)) { if let url { PostItController.shared.reveal(url) } }
        case .document: line = row([day, reason], "Document", item.path.map { .file($0) } ?? .symbol("doc", .gray)) { if let url { NSWorkspace.shared.open(url) } }
        }
        projectRows[line.id] = item
        return line
    }

    /// « Aujourd'hui », « Demain », « Hier », puis le jour (avec l'année si ce n'est pas celle-ci).
    static func projectDay(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Aujourd'hui") }
        if calendar.isDateInTomorrow(date) { return String(localized: "Demain") }
        if calendar.isDateInYesterday(date) { return String(localized: "Hier") }
        let style = Date.FormatStyle.dateTime.day().month(.wide).locale(Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR"))
        return date.formatted(calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? style : style.year())
    }

    /// L'élément du projet derrière la ligne choisie.
    var selectedProjectItem: ProjectItem? {
        guard mode == .project || mode == .attach || mode == .prep, flat.indices.contains(selection) else { return nil }
        return projectRows[flat[selection].id]
    }

    func enterAttach() {
        guard page != nil else { return }
        push()
        openAttach()
    }

    private func openAttach() {
        mode = .attach
        query = ""
        selection = 0
        update()
    }

    /// Rattache ou retire à la main ; ce choix l'emporte ensuite sur les mots du projet.
    func correct(_ item: ProjectItem, linked: Bool) {
        guard let page else { return }
        let position = selection
        let corrected = tagged(page, item, linked: linked)
        // Une lecture commencée avant la correction ne doit pas l'effacer.
        reading = nil
        ProjectStore.shared.setLinks(corrected.project.links, of: page.project.id)
        self.page = corrected
        update()
        selection = max(0, min(flat.count - 1, position))
        Toast.show(icon: linked ? "link" : "minus.circle", title: linked ? String(localized: "Rattaché à « \(page.project.name) »")
                   : String(localized: "Retiré de « \(page.project.name) »"), message: item.title, autoHide: 2)
    }

    /// Une tâche porte elle-même son projet (« #refonte-site ») : la liste de tâches le montre aussi.
    private func tagged(_ page: ProjectPage, _ item: ProjectItem, linked: Bool) -> ProjectPage {
        let tag = page.project.tag
        guard item.kind == .task, !tag.isEmpty, let task = TodoStore.shared.open(titled: item.title),
              linked ? task.info.tag == nil : TaskInfo.sameTag(task.info.tag, tag) else { return page.corrected(item, linked: linked) }
        TodoStore.shared.edit(task.id) { $0.tag = linked ? tag : nil }
        guard let changed = TodoStore.shared.item(task.id) else { return page.corrected(item, linked: linked) }
        let new = ProjectLinks.item(task: changed.text, done: false)
        var page = page
        page.items = page.items.map { $0.key == item.key ? new : $0 }
        return page.corrected(new, linked: linked)
    }

    /// Coche la tâche dans la liste de tâches.
    func finishTask(_ item: ProjectItem) {
        TodoStore.shared.refresh()
        guard let task = TodoStore.shared.open(titled: item.title) else { return }
        TodoStore.shared.toggle(task.id)
        reading = nil
        page?.items.removeAll { $0.key == item.key }
        prep?.tasks.removeAll { $0.key == item.key }
        update()
        Toast.show(icon: "checkmark.circle.fill", title: String(localized: "Tâche faite"), message: item.title, autoHide: 2)
    }

    private func editProject() {
        guard let project = page.flatMap({ ProjectStore.shared.project(id: $0.project.id) }) else { return }
        DashboardController.shared.show()
        DashboardModel.shared.edit(project)
    }

    /// Le lanceur s'efface le temps de choisir, puis revient sur le projet.
    private func addProjectFolder() {
        guard let project = page?.project else { return }
        close()
        let folders = ProjectLinks.chooseFolders(for: project.name)
        ProjectStore.shared.addFolders(folders, to: project.id)
        LauncherController.shared.show()
        enterProject(project.id)
    }

    /// Ligne « Autoriser l'accès au calendrier » : macOS pose la question, puis l'agenda s'ouvre.
    private func askAgenda() {
        guard Agenda.access == .unknown else {
            close()
            Agenda.openPrivacySettings()
            return
        }
        Agenda.shared.ask { granted in
            if granted { LauncherController.shared.show(mode: .agenda) }
        }
    }

    // MARK: Alias et raccourci d'une ligne

    /// La ligne choisie peut recevoir un alias et un raccourci : elle doit revenir à chaque ouverture.
    private var customizable: LauncherItem? {
        guard mode == .search, flat.indices.contains(selection) else { return nil }
        let id = flat[selection].id
        return index.first { $0.id == id }
    }

    func editAlias() {
        guard let item = customizable else { return }
        push()
        target = item
        mode = .alias
        fill(item.alias ?? "")
    }

    func editHotkey() {
        guard let item = customizable else { return }
        push()
        target = item
        mode = .hotkey
        query = ""
    }

    private func saveAlias() {
        guard let target else { return }
        let alias = query.trimmingCharacters(in: .whitespaces)
        if let owner = LauncherCustom.shared.setAlias(alias, for: target.id, title: target.title) {
            refusal = String(localized: "« \(alias) » est déjà l'alias de « \(owner) ».")
            return
        }
        leave()
        Toast.show(icon: "character.cursor.ibeam", title: alias.isEmpty ? String(localized: "Alias retiré") : String(localized: "Alias « \(alias) »"),
                   message: target.title, autoHide: 2)
    }

    /// Combinaison tapée en mode raccourci (nil : ⌫, retirer).
    func saveHotkey(_ combo: KeyCombo?) {
        guard mode == .hotkey, let target else { return }
        if let owner = LauncherCustom.shared.setHotkey(combo, for: target.id, title: target.title) {
            let keys = combo?.display ?? ""
            refusal = String(localized: "\(keys) sert déjà à « \(owner) ».")
            return
        }
        leave()
        if CommandHotkeys.shared.unavailable.contains(target.id), let combo {
            Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Raccourci déjà pris"),
                       message: String(localized: "\(combo.display) est réservé par macOS ou déjà pris : choisissez-en un autre."), autoHide: 4)
            return
        }
        Toast.show(icon: "keyboard", title: combo.map { String(localized: "Raccourci \($0.display)") } ?? String(localized: "Raccourci retiré"),
                   message: target.title, autoHide: 2)
    }

    /// Combinaison refusée avant même d'être essayée (sans ⌘, ⌃ ni ⌥).
    func rejectHotkey() { refusal = String(localized: "Ajoutez ⌘, ⌃ ou ⌥ à la touche.") }

    func enterProcesses() { push(); openProcesses() }

    private func openProcesses() {
        mode = .processes
        query = ""
        selection = 0
        sections = []
        refreshProcesses()
        processTimer?.invalidate()
        processTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            guard let self, self.mode == .processes else { timer.invalidate(); return }
            self.refreshProcesses()
        }
    }

    func refreshProcesses() {
        DispatchQueue.global(qos: .userInitiated).async {
            let list = ProcessList.snapshot()
            DispatchQueue.main.async {
                guard self.mode == .processes else { return }
                self.processes = list
                self.update()
            }
        }
    }

    func enterServers() { push(); openServers() }

    private func openServers() {
        mode = .servers
        query = ""
        selection = 0
        sections = []
        refreshServers()
        processTimer?.invalidate()
        processTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            guard let self, self.mode == .servers else { timer.invalidate(); return }
            self.refreshServers()
        }
    }

    func refreshServers() {
        DispatchQueue.global(qos: .userInitiated).async {
            let list = LocalServers.snapshot()
            DispatchQueue.main.async {
                guard self.mode == .servers else { return }
                self.servers = list
                self.update()
            }
        }
    }

    private func selectedServer() -> LocalServers.Server? {
        guard flat.indices.contains(selection) else { return nil }
        let id = flat[selection].id
        return servers.first { "srv:\($0.pid):\($0.port)" == id }
    }

    func enterMonitor() { push(); openMonitor() }

    private func openMonitor() {
        processTimer?.invalidate()
        processTimer = nil
        mode = .monitor
        query = ""
        selection = 0
        sections = []
        SystemMonitor.shared.start("launcher")
    }

    /// Lanceur fermé : on arrête de relire les processus et les mesures.
    func didHide() {
        processTimer?.invalidate()
        processTimer = nil
        SystemMonitor.shared.stop("launcher")
        // Fermé pendant qu'on tapait un raccourci : ceux de l'app reprennent.
        if mode == .hotkey { mode = .search }
    }

    /// Un niveau du lanceur : ce qui était affiché avant d'entrer dans un autre mode.
    private struct Level {
        let mode: Mode
        let query: String
        let itemID: String?
        let library: UUID?
        let project: String?
        let session: ToolSession?
    }
    /// Niveaux traversés depuis l'ouverture du lanceur ; vide : on revient à la recherche, champ vide.
    private var trail: [Level] = []

    private func push() {
        trail.append(Level(mode: mode, query: query, itemID: flat.indices.contains(selection) ? flat[selection].id : nil,
                           library: libraryFilter, project: page?.project.id, session: session))
    }

    /// Retour d'un seul niveau (flèche de l'en-tête, Échap, ⌫ sur un champ vide), avec le texte tapé et la ligne
    /// choisie avant d'entrer : Moniteur → Processus → retour ramène au Moniteur. La réponse en cours s'arrête,
    /// le filtre de bibliothèque et la capture sont oubliés.
    func leave() {
        // On choisissait un fichier de plus : retour à l'outil, pas à l'écran d'avant.
        if mode == .tool, let session, session.isPicking, !session.files.isEmpty {
            session.phase = .ready
            query = ""
            selection = 0
            update()
            return
        }
        stopAnswer()
        shot = nil
        libraryFilter = nil
        hits = []
        processTimer?.invalidate()
        processTimer = nil
        processes = []
        servers = []
        SystemMonitor.shared.stop("launcher")
        let level = trail.popLast()
        switch level?.mode {
        case .clipboard: openClipboard()
        case .processes: openProcesses()
        case .servers: openServers()
        case .monitor: openMonitor()
        case .terminal: openTerminal()
        case .library: openLibrary(level?.library)
        case .emoji: openEmoji()
        case .agenda: openAgenda()
        case .tasks: openTasks(adding: addsTask)
        case .project: openProject(level?.project)
        case .attach: openAttach()
        case .prep: openPrep(prep?.event)
        case .tool: openTool(level?.session)
        case .search, .vision, .alias, .hotkey, nil: mode = .search
        }
        target = nil
        if mode != .tool { session = nil; offered = [] }
        query = level?.query ?? ""
        selection = 0
        update()
        if let id = level?.itemID, let i = flat.firstIndex(where: { $0.id == id }) { selection = i }
    }

    func enterTerminal() { push(); openTerminal() }

    private func openTerminal() {
        mode = .terminal
        query = ""
        ShellSession.shared.resetHistoryBrowsing()
    }

    /// Depuis la recherche : passe au terminal et y exécute le texte tapé.
    func runInTerminal(_ command: String) {
        enterTerminal()
        ShellSession.shared.run(command)
    }

    /// `prefix` : entrée par « ? » ou par un mot-clé ; ce texte ne revient pas au retour (il rouvrirait la bibliothèque).
    func enterLibrary(_ library: UUID?, query text: String = "", prefix: Bool = false) {
        if !prefix { push() }
        openLibrary(library, query: text)
    }

    private func openLibrary(_ library: UUID?, query text: String = "") {
        mode = .library
        libraryFilter = library
        query = text
        selection = 0
        update()
    }

    /// Bouton « Capture » : le lanceur s'efface, on choisit une zone de l'écran, puis le lanceur revient
    /// avec l'image, prêt à recevoir la question.
    func captureForAI() {
        guard Self.visionReady() else { close(); return }
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            OverlayManager.shared.captureRegion { image, _ in
                guard let image else { return }
                LauncherController.shared.show(mode: .vision)
                self.shot = image
            }
        }
    }

    /// Vrai si une clé permet d'envoyer une image à l'IA ; sinon ouvre Réglages › IA et dit quoi ajouter.
    static func visionReady() -> Bool {
        guard ClaudeConfig.visionProvider == nil else { return true }
        SettingsWindowController.shared.show(.ai)
        Toast.show(icon: "key.fill", title: String(localized: "Capture → IA"),
                   message: String(localized: "Ajoutez une clé API (Claude ou Gemini) dans Capture d'écran."), autoHide: 4)
        return false
    }

    /// Passe en mode Capture avec une image déjà prise (bouton « Demander à l'IA » d'une capture épinglée).
    func present(shot image: CGImage) {
        prepare(mode: .vision)
        shot = image
    }

    /// ↩ en mode Capture : la question (ou celle proposée par défaut) part avec l'image.
    func askVision(_ text: String? = nil) {
        guard let shot else { return }
        let question = (text ?? query).trimmingCharacters(in: .whitespaces)
        startAnswer()
        answer.askImage(question.isEmpty ? Self.defaultVisionQuestion : question, image: shot)
    }

    /// Depuis la recherche (ligne « Demander à l'IA », ⌥↩) : la question part à l'IA, avec les meilleurs
    /// passages des bibliothèques activées quand il y en a. La réponse s'affiche comme dans une bibliothèque.
    func askAI(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespaces)
        guard !question.isEmpty else { return }
        guard ClaudeConfig.ready else {
            close()
            SettingsWindowController.shared.show(.ai)
            return
        }
        // « Où en est le projet Durand ? » : la réponse vient de ce que l'app sait de ce projet.
        if let project = ProjectBrief.project(in: question) { ask(question, about: project); return }
        enterLibrary(nil, query: question)
        startAnswer()
        // Seuls les passages qui ont un rapport avec la question partent : sans eux, c'est une demande classique.
        let related = LibraryStore.shared.relevant(hits, for: question)
        let filter = DateFilter.parse(question)
        let passages = PassageLinks.extended(Array(related.prefix(ClaudeConfig.passageCount)), in: searchedLibraries, filter: filter)
        answer.ask(filter.text, passages: passages, open: true)
    }

    /// Depuis la page d'un projet ou la fiche d'un rendez-vous : la question tapée, sinon un point général.
    func askHere() {
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard ClaudeConfig.enabled, ProjectBrief.enabled else { return }
        guard ClaudeConfig.ready else {
            close()
            SettingsWindowController.shared.show(.ai)
            return
        }
        if mode == .project, let project = page?.project {
            ask(typed.isEmpty ? String(localized: "Où en est ce projet ? Ce qui a avancé, ce qui bloque et les prochaines étapes.") : typed, about: project)
        } else if mode == .prep, let prep, let brief = prep.brief {
            let question = typed.isEmpty
                ? String(localized: "Prépare-moi au rendez-vous « \(prep.event.title) » (\(Agenda.hours(prep.event))) : ce qui a été décidé la dernière fois, ce qui reste ouvert, les questions à poser.")
                : typed
            enterLibrary(nil, query: question)
            startAnswer()
            answer.ask(question, passages: brief.passages(for: typed), open: true, project: brief)
        }
    }

    /// La question part avec les éléments du projet, une fois lus. Elle est abandonnée si la réponse a été fermée entre-temps.
    private func ask(_ question: String, about project: Project) {
        enterLibrary(nil, query: question)
        startAnswer()
        answer.prepare(question, about: project.name)
        let input = ProjectPage.Input(), token = UUID()
        briefing = token
        DispatchQueue.global(qos: .userInitiated).async {
            let brief = ProjectBrief.read(ProjectPage.read(project, input))
            let passages = brief.passages(for: question)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.briefing == token, self.answering else { return }
                self.answer.ask(question, passages: passages, open: true, project: brief)
            }
        }
    }

    /// « météo Lyon » : la carte s'ouvre comme une réponse, sans passer par l'IA.
    func openWeather(_ asked: WeatherQuery) {
        let text = query.trimmingCharacters(in: .whitespaces)
        enterLibrary(nil, query: text)
        startAnswer()
        answer.showWeather(text, asked)
    }

    /// Prévision en direct dans la ligne « Météo », une fois la frappe posée.
    private func scheduleWeather(_ asked: WeatherQuery) {
        weatherTask?.cancel()
        guard !WeatherStore.key(asked.city).isEmpty, WeatherStore.known(asked.city, fresh: true) == nil else { return }
        let typed = query
        weatherTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            await WeatherStore.shared.load(asked.city, remember: false)
            guard let self, !Task.isCancelled, self.mode == .search, self.query == typed,
                  WeatherStore.known(asked.city, fresh: true) != nil else { return }
            self.update()
        }
    }

    private func weatherSection(_ asked: WeatherQuery) -> LauncherSection {
        scheduleWeather(asked)
        let city = asked.city.isEmpty ? WeatherStore.defaultCity : asked.city
        let report = WeatherStore.known(city, fresh: true)
        return LauncherSection(title: String(localized: "Météo"), items: [LauncherItem(
            id: "weather", title: city.isEmpty ? String(localized: "Météo : tapez une ville") : String(localized: "Météo · \(report?.place.name ?? city)"),
            subtitle: report.map { $0.summary(day: min(asked.day, $0.days.count - 1)) } ?? (city.isEmpty ? String(localized: "Par exemple « météo Lyon demain »") : String(localized: "Prévisions sur sept jours")),
            kind: "Météo", icon: .symbol(report?.now.sky.symbol(day: report?.now.day ?? true) ?? "cloud.sun.fill", .blue), keepsOpen: true) { [weak self] in
            guard !city.isEmpty else { return }
            self?.openWeather(asked)
        }])
    }

    /// La réponse prend la place des résultats ; le champ se vide pour la question suivante.
    private func startAnswer() {
        asked = query
        answering = true
        query = ""
    }

    /// Ce qui a été cherché, même quand le champ sert à la question de suivi.
    var searched: String { answering ? asked ?? "" : query }

    /// ↩ avec du texte sous une réponse : la question part avec toute la conversation, et les passages des
    /// bibliothèques qui la concernent et n'ont pas déjà été envoyés.
    func followUp() {
        let question = query.trimmingCharacters(in: .whitespaces)
        guard answering, !question.isEmpty, answer.canFollowUp else { return }
        var found: [PassageHit] = []
        if let brief = answer.project {
            found = brief.passages(for: question, sent: Set(answer.passages.map(\.id)), limit: 12_000)
        } else if mode == .library {
            let store = LibraryStore.shared
            found = Array(store.relevant(store.search(question, in: libraryFilter), for: question).prefix(4))
        }
        query = ""
        answer.followUp(question, passages: found)
    }

    /// Échap pendant une réponse : l'arrête. Si la question venait de la recherche, on y revient avec la saisie.
    func dismissAnswer() {
        guard answering else { return }
        let fromSearch = answer.open && mode == .library
        // `stopAnswer` rend au champ le texte de la question.
        stopAnswer()
        guard fromSearch else { return }
        let text = query
        leave()
        // Sur la page d'un projet ou une fiche, ce qui était tapé avant la question est déjà revenu.
        if mode == .search { query = text }
    }

    /// Bibliothèques où l'on cherche : celle du mot-clé, sinon toutes celles qui sont activées.
    var searchedLibraries: Set<UUID> { Set(libraryFilter.map { [$0] } ?? LibraryStore.shared.enabled.map(\.id)) }

    /// Documents liés au passage choisi, calculés hors du fil principal quand la sélection se pose.
    private func refreshLinked() {
        let id = mode == .library && hits.indices.contains(selection) ? hits[selection].id : nil
        guard id != linkedFor else { return }
        linkedFor = id
        linkedTask?.cancel()
        if !linked.isEmpty { linked = [] }
        guard let id, VectorStore.shared.hasVectors else { return }
        let libraries = searchedLibraries, filter = DateFilter.parse(query)
        linkedTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) {
                LibraryStore.shared.keep(LibraryStore.shared.hits(for: VectorStore.shared.linked(to: id, in: libraries)), filter)
            }.value
            await MainActor.run {
                guard let self, !Task.isCancelled, self.linkedFor == id else { return }
                self.linked = found
            }
        }
    }

    func openLinked(_ hit: PassageHit) {
        let query = query
        close()
        SourceOpener.open(hit, query: query)
    }

    /// ⌥↩ (ou ⇥) : Claude rédige une réponse à partir des meilleurs passages, en les citant.
    func askClaude(mode chosen: AnswerMode? = nil) {
        guard mode == .library, !query.trimmingCharacters(in: .whitespaces).isEmpty, !hits.isEmpty else { return }
        guard ClaudeConfig.ready else {
            close()
            SettingsWindowController.shared.show(.ai)
            return
        }
        let typed = query
        startAnswer()
        // La question part sans « depuis:… » : le filtre a déjà choisi les passages.
        let question = DateFilter.parse(typed).text
        let mode = chosen ?? DeepConfig.mode
        // Suivis de ce qui leur est lié dans d'autres documents (réglage « Ajouter les documents liés »).
        let passages = PassageLinks.extended(Array(hits.prefix(mode == .simple ? ClaudeConfig.passageCount : DeepConfig.passageCount)),
                                             in: searchedLibraries, filter: DateFilter.parse(typed))
        if mode == .simple { answer.ask(question, passages: passages) } else { answer.askDeep(question, passages: passages, mode: mode) }
    }

    /// Les mots répondent tout de suite ; le sens arrive un instant après (vecteur de la question
    /// demandé à Voyage AI quand la frappe s'arrête), puis les deux classements sont mêlés.
    private func mergeSemantic(words: [PassageHit]) {
        semanticTask?.cancel()
        let filter = DateFilter.parse(query)
        let text = filter.text
        let bySense = EmbeddingConfig.ready && VectorStore.shared.hasVectors
        guard mode == .library, text.count >= 3, bySense || RerankConfig.ready else {
            semantic = .off
            return
        }
        semantic = .pending
        let libraries = Set(libraryFilter.map { [$0] } ?? LibraryStore.shared.enabled.map(\.id))
        semanticTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            do {
                var fused = words
                if bySense {
                    let vector = try await VectorStore.shared.queryVector(text)
                    guard !Task.isCancelled else { return }
                    fused = LibraryStore.shared.keep(
                        VectorStore.fuse(words: words, semantic: VectorStore.shared.nearest(vector, in: libraries)), filter)
                }
                // Le reranker relit les meilleurs passages avec la question ; s'il échoue, le classement mêlé reste.
                if RerankConfig.ready, !Task.isCancelled, let reranked = try? await Reranker.rerank(text, fused) {
                    fused = reranked
                }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.mode == .library, !self.answering,
                          DateFilter.parse(self.query).text == text else { return }
                    self.hits = fused
                    self.selection = min(self.selection, max(0, fused.count - 1))
                    self.semantic = .merged
                }
            } catch {
                await MainActor.run { self?.semantic = .failed }
            }
        }
    }

    func stopAnswer() {
        guard answering else { return }
        briefing = nil
        answer.cancel()
        let text = asked ?? ""
        asked = nil
        // Le texte revient sans relancer la recherche : les passages trouvés sont toujours là.
        query = text
        answering = false
    }

    /// Source numéro `number` (0 = la première citée) de la réponse.
    func openSource(_ number: Int) {
        let cited = answer.cited
        // Après les passages cités viennent les pages Web : elles s'ouvrent dans le navigateur.
        if let page = answer.webSource(number) {
            close()
            NSWorkspace.shared.open(page.url)
            return
        }
        guard cited.indices.contains(number) else { return }
        close()
        SourceOpener.open(answer.passages[cited[number]], query: answer.question)
    }

    func update() {
        if [.terminal, .monitor, .vision, .alias, .hotkey].contains(mode) { return }
        if mode == .library {
            if answering { return }
            hits = LibraryStore.shared.search(query, in: libraryFilter)
            selection = min(selection, max(0, hits.count - 1))
            mergeSemantic(words: hits)
            return
        }
        let q = Fuzzy.fold(query.trimmingCharacters(in: .whitespaces))
        if mode == .emoji {
            let found = EmojiStore.shared.sections(query)
            emojiRows = EmojiRow.rows(found)
            emojis = found.flatMap(\.items)
            selection = min(selection, max(0, emojis.count - 1))
            return
        }
        if mode == .tool {
            sections = toolSections(q)
            selection = min(selection, max(0, flat.count - 1))
            if let session, session.isPicking { schedulePicks(session) }
            return
        }
        if mode == .tasks {
            sections = taskSections(q)
            selection = min(selection, max(0, flat.count - 1))
            return
        }
        if mode == .agenda {
            sections = agendaSections(q)
            selection = min(selection, max(0, flat.count - 1))
            return
        }
        if mode == .prep {
            sections = prepSections(q)
            selection = min(selection, max(0, flat.count - 1))
            return
        }
        if mode == .project || mode == .attach {
            sections = mode == .project ? projectSections(q) : attachSections(q)
            selection = min(selection, max(0, flat.count - 1))
            return
        }
        if mode == .servers {
            let selected = flat.indices.contains(selection) ? flat[selection].id : nil
            let shown = servers.filter {
                q.isEmpty || Fuzzy.fold("\($0.port) \($0.label) \($0.program) \($0.folder ?? "")").contains(q)
            }
            func row(_ server: LocalServers.Server) -> LauncherItem {
                let app = NSRunningApplication(processIdentifier: server.pid)?.bundleURL?.path
                return LauncherItem(id: "srv:\(server.pid):\(server.port)", title: "localhost:\(server.port)",
                                    subtitle: LocalServers.describe(server), kind: server.isWeb ? "Serveur" : "Service",
                                    icon: app.map { .file($0) } ?? .symbol(server.isWeb ? "globe" : "cylinder.split.1x2.fill",
                                                                           server.isDev ? .green : .gray),
                                    keepsOpen: true) { LocalServers.open(server) }
            }
            sections = [LauncherSection(title: String(localized: "Projets et serveurs de dev"), items: shown.filter(\.isDev).map(row)),
                        LauncherSection(title: String(localized: "Apps à l'écoute"), items: shown.filter { !$0.isDev }.map(row))]
                .filter { !$0.items.isEmpty }
            let items = flat
            selection = selected.flatMap { id in items.firstIndex { $0.id == id } } ?? min(selection, max(0, items.count - 1))
            return
        }
        if mode == .processes {
            // Garde la ligne choisie quand l'ordre change (tri par CPU).
            let selected = flat.indices.contains(selection) ? flat[selection].id : nil
            let shown = processes.filter { q.isEmpty || Fuzzy.fold($0.name + " \($0.pid)").contains(q) }
            func row(_ p: ProcessList.Entry) -> LauncherItem {
                LauncherItem(id: "proc:\(p.pid)", title: p.name, subtitle: ProcessList.describe(p),
                             kind: p.isApp ? "Application" : "Processus",
                             icon: p.appPath.map { .file($0) } ?? .symbol("gearshape.fill", .gray),
                             keepsOpen: true) { [weak self] in
                    ProcessList.stop(p, force: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.refreshProcesses() }
                }
            }
            let apps = shown.filter(\.isApp).map(row)
            let others = shown.filter { !$0.isApp }.prefix(120).map(row)
            sections = [LauncherSection(title: String(localized: "Applications"), items: apps),
                        LauncherSection(title: String(localized: "Processus"), items: Array(others))].filter { !$0.items.isEmpty }
            let items = flat
            selection = selected.flatMap { id in items.firstIndex { $0.id == id } } ?? min(selection, max(0, items.count - 1))
            return
        }
        if mode == .clipboard {
            let all = ClipboardHistory.shared.items
            let pinned = all.filter(\.pinned), others = all.filter { !$0.pinned }
            let ordered = pinned + others
            clips = q.isEmpty ? ordered : ordered.filter { Fuzzy.fold($0.text + " " + $0.title).contains(q) }
            selection = min(selection, max(0, clips.count - 1))
            return
        }
        var result: [LauncherSection] = []
        let usage = LauncherUsage.all
        if q.isEmpty {
            files = []
            fileQuery?.stop()
            // Écran vide : vos favoris, ce que vous lancez le plus d'ici, les apps ouvertes récemment, les commandes.
            if let event = Agenda.shared.next() {
                result.append(LauncherSection(title: String(localized: "Prochain rendez-vous"), items: [Agenda.item(event)]))
            }
            let pressing = LauncherTasks.pressing()
            if !pressing.isEmpty {
                result.append(LauncherSection(title: pressing.count > 3 ? String(localized: "À faire aujourd'hui · 3 sur \(pressing.count)") : String(localized: "À faire aujourd'hui"),
                                              items: pressing.prefix(3).map { LauncherTasks.row($0) { TodoPanelController.shared.show(.today) } }))
            }
            result += toolSuggestions()
            var shown = Set<String>()
            func add(_ title: String, _ items: [LauncherItem]) {
                guard !items.isEmpty else { return }
                result.append(LauncherSection(title: title, items: items))
                shown.formUnion(items.map(\.id))
            }
            add(String(localized: "Favoris"), LauncherFavorites.all.compactMap { id in index.first { $0.id == id } })
            let suggested = index.filter { usage[$0.id] != nil && !shown.contains($0.id) }
                .sorted { LauncherUsage.boost(usage[$0.id]) > LauncherUsage.boost(usage[$1.id]) }.prefix(6)
            let defaults = ["cmd:clipboard", "cmd:postit", "cmd:captureZone", "cmd:draw", "cmd:day", "cmd:focus"]
            let fallback = defaults.compactMap { id in index.first { $0.id == id } }.filter { !shown.contains($0.id) }
            add(String(localized: "Suggestions"), suggested.isEmpty ? fallback : Array(suggested))
            add(String(localized: "Apps récentes"), Array(apps.filter { $0.lastUsed != nil && !shown.contains($0.id) }
                .sorted { $0.lastUsed! > $1.lastUsed! }.prefix(6)))
            add(String(localized: "Commandes"), index.filter {
                $0.kind == "Commande" && !$0.id.hasPrefix("cmd:settings.") && !shown.contains($0.id)
            })
        } else if let commands = slashSections(query) {
            files = []
            result = commands
        } else {
            if let calc = Calculator.evaluate(query) {
                result.append(LauncherSection(title: String(localized: "Calcul"), items: [LauncherItem(
                    id: "calc", title: calc.value, kind: "Calcul", icon: .symbol("function", .orange), calculation: calc) {
                    guard !calc.copy.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(calc.copy, forType: .string)
                    Toast.show(icon: "doc.on.doc", title: String(localized: "Copié"), message: calc.copy, autoHide: 2.5)
                }]))
            }
            let kindBonus: [String: Double] = ["Projet": 4, "Application": 3, "Commande": 2, "Dossier": 1, "Outil": 2, "Réglage": 0]
            let scored = index.compactMap { item -> (LauncherItem, Double, Bool)? in
                // L'alias tapé en entier passe devant tout le reste.
                let alias = item.alias.map(Fuzzy.fold)
                if alias == q { return (item, 200, true) }
                let title = Fuzzy.score(q, item.title)
                let keyword = item.keywords.compactMap { Fuzzy.score(q, $0).map { $0 * 0.85 } }.max()
                guard let best = [title, keyword, alias?.hasPrefix(q) == true ? 88 : nil].compactMap({ $0 }).max() else { return nil }
                return (item, best + LauncherUsage.boost(usage[item.id]) + (kindBonus[item.kind] ?? 0), (title ?? 0) >= 74)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(14)
            let ranked = scored.map(\.0)
            // Le meilleur résultat porte tous les mots tapés (ou c'est son alias) : il garde la tête, et ↩ l'ouvre.
            // La ligne de l'IA ou du terminal vient alors juste après les résultats.
            let named = scored.first?.2 == true
            let text = query.trimmingCharacters(in: .whitespaces)
            // Toute saisie peut s'exécuter dans le terminal, sans « > » : en tête si elle ressemble à une commande.
            let shell = LauncherSection(title: String(localized: "Terminal"), items: [LauncherItem(
                id: "terminal:run", title: String(localized: "Exécuter « \(text) » dans le terminal"), subtitle: ShellSession.abbreviate(ShellSession.shared.directory),
                kind: "Terminal", icon: .symbol("terminal.fill", .green), accessory: "⇥", keepsOpen: true) { [weak self] in
                self?.runInTerminal(text)
            }])
            // Passages des bibliothèques qui ont un rapport avec la saisie : eux seuls accompagnent une question à l'IA.
            let related = text.count >= 3 ? LibraryStore.shared.relevant(LibraryStore.shared.search(text, limit: 8), for: text) : []
            // Toute saisie peut aussi être posée à l'IA : en tête si c'est une question.
            let ask = LauncherItem(
                id: "ai:ask", title: String(localized: "Demander « \(text) » à \(ClaudeConfig.providerTitle)"),
                subtitle: related.isEmpty ? (ClaudeConfig.usesWeb(open: true, passages: 0) ? String(localized: "Réponse de l'IA, avec le Web au besoin")
                                             : String(localized: "Réponse de l'IA"))
                    : String(localized: "Réponse de l'IA, avec vos bibliothèques"),
                kind: "IA", icon: .symbol("sparkles", .orange), accessory: "⌥↩", keepsOpen: true) { [weak self] in
                self?.askAI(text)
            }
            let asksAI = ClaudeConfig.enabled
            let chats = ChatConfig.enabled && ChatEngine.preferred != nil
            let questionFirst = (asksAI || chats) && (HeardQuestions.isQuestion(text) || RequestPhrase.isRequest(text))
            // La même question, dans la fenêtre des discussions : elle y reste, et l'échange peut durer.
            let chat = LauncherItem(id: "ai:chat", title: String(localized: "Ouvrir une discussion : « \(text) »"), subtitle: ChatEngine.preferred?.name ?? "",
                                    kind: "IA", icon: .symbol("bubble.left.and.text.bubble.right.fill", .orange)) { ChatWindowController.shared.ask(text) }
            let ai = LauncherSection(title: String(localized: "IA"), items: (asksAI ? [ask] : []) + (chats && questionFirst ? [chat] : []))
            // Dès deux mots à chercher, les meilleurs passages des bibliothèques (une image s'y reconnaît à son aperçu).
            let passages = LibraryStore.terms(of: text).count >= 2 ? Array(related.prefix(3)) : []
            let documents = passages.map { hit in
                LauncherItem(id: "lib:\(hit.id)", title: hit.title,
                             subtitle: [hit.fileName, hit.page > 0 ? "p. \(hit.page)" : nil,
                                        LibraryStore.shared.library(hit.libraryID)?.name].compactMap { $0 }.joined(separator: " · "),
                             kind: hit.isImage ? "Image" : "Passage", icon: hit.isImage ? .picture(hit.path) : .file(hit.path),
                             path: hit.path) {
                    SourceOpener.open(hit, query: text)
                }
            }
            // « déjeuner avec Paul jeudi 12 h 30 » : la ligne montre le jour et l'heure compris, ↩ crée le rendez-vous.
            let question = HeardQuestions.isQuestion(text)
            let draft = AgendaDraft.enabled && !question ? AgendaDraft.parse(text) : nil
            // Un mot seul (« cal », « open ») reste derrière les apps trouvées : on tape peut-être « Calendrier ».
            let commandFirst = !questionFirst && ShellCommands.looksLikeCommand(text) && (text.contains(" ") || ranked.isEmpty)
            // « yt lofi » : le lien rapide, avec le texte à chercher.
            let links = QuicklinkStore.shared.usable
            let direct = links.compactMap { link in link.argument(in: text).map { QuicklinkStore.searchItem(link, text: $0) } }
            let results = ranked.isEmpty ? [] : [LauncherSection(title: String(localized: "Résultats"), items: ranked)]
            // Avec une ville, la météo passe devant ; « météo » seul laisse la première place à l'app Météo.
            let weather = WeatherStore.enabled ? WeatherQuery(typed: text) : nil
            // « je veux compresser une vidéo » : l'outil demandé en toutes lettres.
            if let tool = FileTool.asked(in: text) { result.append(LauncherSection(title: String(localized: "Outils"), items: [toolItem(tool)])) }
            if let draft, weather == nil { result.append(draftSection(draft)) }
            if let weather, !weather.city.isEmpty { result.append(weatherSection(weather)) }
            if named { result += results }
            if let weather, weather.city.isEmpty { result.append(weatherSection(weather)) }
            if !direct.isEmpty { result.append(LauncherSection(title: String(localized: "Liens rapides"), items: direct)) }
            if commandFirst { result.append(shell) }
            if questionFirst { result.append(ai) }
            if !named { result += results }
            let tasks = q.count >= 3 ? LauncherTasks.matching(q).prefix(3).map { LauncherTasks.row($0) { TodoPanelController.shared.show(.all) } } : []
            if !tasks.isEmpty { result.append(LauncherSection(title: String(localized: "Tâches"), items: tasks)) }
            let talks = ChatConfig.enabled && q.count >= 3 ? ChatStore.shared.titled(q).prefix(3).map { talk in
                LauncherItem(id: "chat:" + talk.id.uuidString, title: talk.shownTitle, subtitle: String(localized: "Discussion du \(talk.updated.formatted(date: .long, time: .omitted))"),
                             kind: "Discussion", icon: .symbol("bubble.left.and.text.bubble.right.fill", .orange)) { ChatWindowController.shared.show(talk.id) }
            } : []
            if !talks.isEmpty { result.append(LauncherSection(title: String(localized: "Discussions"), items: Array(talks))) }
            if !files.isEmpty { result.append(LauncherSection(title: String(localized: "Fichiers"), items: files)) }
            if !documents.isEmpty { result.append(LauncherSection(title: String(localized: "Bibliothèques"), items: documents)) }
            if !commandFirst { result.append(shell) }
            if !ai.items.isEmpty, !questionFirst { result.append(ai) }
            let elsewhere = links.filter { link in link.everywhere && link.needsText && !direct.contains { $0.id == "linkgo:" + link.id.uuidString } }
            result.append(LauncherSection(title: String(localized: "Sur le Web"), items: [LauncherItem(
                id: "web:google", title: String(localized: "Rechercher « \(text) » sur Google"), kind: "Web", icon: .symbol("globe", .blue)) {
                var c = URLComponents(string: "https://www.google.com/search")!
                c.queryItems = [URLQueryItem(name: "q", value: text)]
                if let url = c.url { NSWorkspace.shared.open(url) }
            }] + elsewhere.map { QuicklinkStore.searchItem($0, text: text) }))
            scheduleFileSearch(text)
        }
        sections = result
        selection = min(selection, max(0, flat.count - 1))
    }

    // MARK: Agenda

    /// Un jour par section ; sans accès au calendrier, une seule ligne pour le donner.
    private func agendaSections(_ q: String) -> [LauncherSection] {
        guard Agenda.access == .granted else {
            let denied = Agenda.access == .denied
            return [LauncherSection(title: String(localized: "Mon agenda"), items: [LauncherItem(
                id: "agenda:access", title: denied ? String(localized: "Ouvrir les réglages de confidentialité") : String(localized: "Autoriser l'accès au calendrier"),
                subtitle: denied ? String(localized: "Leurenn n'a pas accès à vos calendriers") : String(localized: "Lu sur ce Mac, transmis seulement si vous interrogez l'IA"),
                kind: "Réglage", icon: .symbol("calendar.badge.exclamationmark", .red), keepsOpen: true) { [weak self] in self?.askAgenda() }])]
        }
        let typed = q.isEmpty || !AgendaDraft.enabled ? nil : AgendaDraft.parse(query)
        let shown = Agenda.shared.events.filter { q.isEmpty || Fuzzy.fold($0.title + " " + $0.calendar + " " + $0.place).contains(q) }
        var result: [LauncherSection] = []
        for event in shown {
            let title = Agenda.day(event.start), item = Agenda.item(event)
            if let last = result.last, last.title == title { result[result.count - 1] = LauncherSection(title: title, items: last.items + [item]) }
            else { result.append(LauncherSection(title: title, items: [item])) }
        }
        if let typed { result.insert(draftSection(typed), at: 0) }
        return result
    }

    private func draftSection(_ draft: AgendaDraft) -> LauncherSection {
        LauncherSection(title: String(localized: "Nouveau rendez-vous"), items: [LauncherItem(
            id: "agenda:create", title: draft.title, subtitle: draft.when(), kind: "Ajouter à l'agenda", icon: .symbol("calendar.badge.plus", .red)) {
                Agenda.shared.create(draft)
            }])
    }

    /// Le rendez-vous de la ligne choisie, dans l'agenda ou sur l'écran vide.
    var selectedEvent: Agenda.Event? {
        guard flat.indices.contains(selection), flat[selection].id.hasPrefix("event:") else { return nil }
        if mode == .prep { return prep?.event }
        let id = flat[selection].id
        return selectedProjectItem?.event ?? Agenda.shared.events.first { Agenda.item($0).id == id }
    }

    // MARK: Emoji

    var selectedEmoji: EmojiEntry? { mode == .emoji && emojis.indices.contains(selection) ? emojis[selection] : nil }

    /// Colle l'emoji dans l'app d'avant ; `copyOnly` : le met seulement dans le presse-papiers.
    func insertEmoji(_ text: String, copyOnly: Bool) {
        EmojiStore.record(text)
        close()
        if copyOnly {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            Toast.show(icon: "doc.on.doc", title: String(localized: "Copié"), message: text, autoHide: 2)
            return
        }
        // Le lanceur se ferme d'abord : le texte va dans l'app d'avant.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if !Paster.paste(text) {
                Toast.show(icon: "doc.on.clipboard", title: String(localized: "Texte copié"), message: String(localized: "Collez-le avec ⌘V."), autoHide: 2.5)
            }
        }
    }

    /// ← → dans la grille.
    func moveSideways(_ delta: Int) {
        guard mode == .emoji, !emojis.isEmpty else { return }
        selection = max(0, min(emojis.count - 1, selection + delta))
    }

    // MARK: Fichiers (Spotlight)

    private func scheduleFileSearch(_ text: String) {
        fileWork?.cancel()
        guard Settings.shared.launcherFiles, text.count >= 2, Calculator.evaluate(text) == nil else {
            if !files.isEmpty { files = [] }
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.searchFiles(text) }
        fileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func searchFiles(_ text: String) {
        fileQuery?.stop()
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
        guard let predicate = NSPredicate(fromMetadataQueryString: "kMDItemFSName == \"*\(escaped)*\"cd") else { return }
        let query = NSMetadataQuery()
        query.predicate = predicate
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        var token: Any?
        token = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) {
            [weak self] _ in
            query.stop()
            if let token { NotificationCenter.default.removeObserver(token) }
            guard let self, self.query.trimmingCharacters(in: .whitespaces) == text else { return }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            var found: [LauncherItem] = []
            for i in 0..<min(query.resultCount, 60) {
                guard found.count < 8, let item = query.result(at: i) as? NSMetadataItem,
                      let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                      !path.hasSuffix(".app"), !path.contains("/Library/"), !path.contains("/."),
                      !path.contains(".app/") else { continue }
                let url = URL(fileURLWithPath: path)
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
                found.append(LauncherItem(id: "file:" + path, title: url.lastPathComponent,
                                          subtitle: url.deletingLastPathComponent().path.replacingOccurrences(of: home, with: "~"),
                                          kind: isDir.boolValue ? "Dossier" : "Fichier", icon: .file(path), path: path) {
                    NSWorkspace.shared.open(url)
                })
            }
            self.files = found
            self.update()
        }
        fileQuery = query
        query.start()
    }

    // MARK: Actions

    func move(_ delta: Int) {
        if mode == .emoji {
            selection = EmojiRow.move(selection, by: delta, in: emojiRows)
            return
        }
        if mode == .library {
            guard !hits.isEmpty, !answering else { return }
            selection = max(0, min(hits.count - 1, selection + delta))
            return
        }
        if mode == .terminal {
            if let line = ShellSession.shared.browseHistory(delta) {
                query = line
                if let editor = field?.currentEditor() { editor.selectedRange = NSRange(location: (line as NSString).length, length: 0) }
            }
            return
        }
        let count = mode == .clipboard ? clips.count : flat.count
        guard count > 0 else { return }
        selection = max(0, min(count - 1, selection + delta))
    }

    enum Action { case primary, secondary, alternate }

    func perform(_ action: Action) {
        if mode == .tool { performTool(action); return }
        if mode == .alias { saveAlias(); return }
        if mode == .hotkey { return }
        if mode == .emoji {
            if let entry = selectedEmoji { insertEmoji(entry.text, copyOnly: action != .primary) }
            return
        }
        // Une réponse est affichée et une question est tapée : elle part à la suite.
        if answering, action == .primary, !query.trimmingCharacters(in: .whitespaces).isEmpty { followUp(); return }
        if mode == .attach {
            if let item = selectedProjectItem { correct(item, linked: true) }
            return
        }
        if let event = selectedEvent, [.agenda, .search, .project, .prep].contains(mode), action != .primary {
            if action == .alternate, let call = event.call {
                LauncherAction.copy(call.absoluteString, title: String(localized: "Lien de la visio copié"))
            } else {
                close()
                Agenda.show(event)
            }
            return
        }
        if mode == .tasks, action != .primary {
            if let task = selectedTask {
                if action == .secondary { plan(task, inDays: 1) }
            } else if flat.indices.contains(selection) {
                addTask(query, stay: true)
            }
            return
        }
        if mode == .vision {
            if answering {
                if action == .alternate || action == .primary {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer.copyText, forType: .string)
                    Toast.show(icon: "doc.on.doc", title: String(localized: "Réponse copiée"), message: answer.question, autoHide: 2.5)
                }
            } else {
                askVision()
            }
            return
        }
        if mode == .library, answering {
            switch action {
            case .primary, .secondary:
                openSource(0)
            case .alternate:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(answer.copyText, forType: .string)
                Toast.show(icon: "doc.on.doc", title: String(localized: "Réponse copiée"), message: answer.question, autoHide: 2.5)
            }
            return
        }
        if mode == .library {
            guard hits.indices.contains(selection) else { return }
            let hit = hits[selection]
            switch action {
            case .primary:
                close()
                SourceOpener.open(hit, query: query)
            case .secondary:
                close()
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: hit.path)])
            case .alternate:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(LibraryStore.shared.body(of: hit), forType: .string)
                Toast.show(icon: "doc.on.doc", title: String(localized: "Passage copié"), message: hit.title, autoHide: 2.5)
            }
            return
        }
        if mode == .terminal {
            let shell = ShellSession.shared
            if action == .secondary {
                close()
                shell.openInTerminal(query.trimmingCharacters(in: .whitespaces))
            } else {
                shell.run(query)
            }
            query = ""
            return
        }
        if mode == .servers {
            guard let server = selectedServer() else { return }
            switch action {
            case .primary:
                close()
                LocalServers.open(server)
            case .alternate:
                LocalServers.copy(server)
            case .secondary:
                LocalServers.stop(server)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.refreshServers() }
            }
            return
        }
        if mode == .monitor {
            if action == .secondary {
                close()
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            } else {
                enterProcesses()
            }
            return
        }
        if mode == .processes {
            guard flat.indices.contains(selection), let pid = pid_t(flat[selection].id.dropFirst(5)),
                  let entry = processes.first(where: { $0.pid == pid }) else { return }
            ProcessList.stop(entry, force: action == .secondary)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refreshProcesses() }
            return
        }
        if mode == .clipboard {
            guard clips.indices.contains(selection) else { return }
            let clip = clips[selection]
            close()
            if action == .secondary {
                ClipboardHistory.shared.copy(clip)
                Toast.show(icon: "doc.on.doc", title: String(localized: "Copié"), message: clip.title, autoHide: 2.5)
            } else {
                ClipboardHistory.shared.paste(clip)
            }
            return
        }
        let list = flat
        guard list.indices.contains(selection) else { return }
        let item = list[selection]
        // Une tâche ou un travail passe : il n'a pas à remonter dans les suggestions.
        if item.kind != "Tâche", !item.id.hasPrefix("tooljob:") { LauncherUsage.record(item.id) }
        if let calc = item.calculation, action == .alternate, !calc.copy.isEmpty {
            close()
            _ = Paster.paste(calc.copy)
            return
        }
        if action == .secondary, let path = item.path {
            close()
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        if !item.keepsOpen { close() }
        DispatchQueue.main.async { item.run() }
    }

    var selectedIsTool: Bool { flat.indices.contains(selection) && flat[selection].id.hasPrefix("filetool:") }

    /// La ligne choisie est un lien rapide qui attend un texte : ↩ et ⇥ écrivent son mot-clé.
    var completesLink: Bool {
        mode == .search && flat.indices.contains(selection) && flat[selection].id.hasPrefix("link:") && flat[selection].keepsOpen
    }

    /// ⌘P dans la recherche : la ligne choisie entre dans les favoris de l'écran vide, ou en sort. Seulement ce que
    /// le lanceur retrouve à chaque ouverture (apps, commandes, textes… ; pas un fichier ni un calcul).
    func toggleFavorite() {
        guard mode == .search, flat.indices.contains(selection) else { return }
        let item = flat[selection]
        guard index.contains(where: { $0.id == item.id }) else { return }
        let added = LauncherFavorites.toggle(item.id)
        update()
        if let i = flat.firstIndex(where: { $0.id == item.id }) { selection = i }
        selection = min(selection, max(0, flat.count - 1))
        Toast.show(icon: added ? "star.fill" : "star.slash", title: added ? String(localized: "Ajouté aux favoris") : String(localized: "Retiré des favoris"),
                   message: item.title, autoHide: 2)
    }

    func togglePin() {
        if mode == .search { toggleFavorite(); return }
        guard mode == .clipboard, clips.indices.contains(selection) else { return }
        ClipboardHistory.shared.togglePin(clips[selection])
    }

    func deleteSelectedClip() {
        if mode == .tool { removeSelectedToolFile(); return }
        if mode == .tasks { if let task = selectedTask { delete(task) }; return }
        guard mode == .clipboard, clips.indices.contains(selection) else { return }
        ClipboardHistory.shared.delete(clips[selection])
    }

    // MARK: Actions annexes (⌥)

    /// Les actions possibles sur ce qui est sélectionné.
    func actions() -> [LauncherAction] {
        var list: [LauncherAction] = []
        func add(_ id: String, _ title: String, _ icon: String, _ key: String? = nil, _ run: @escaping () -> Void) {
            list.append(LauncherAction(id: id, title: title, icon: icon, key: key, run: run))
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        switch mode {
        case .library:
            if answering {
                add("copy", String(localized: "Copier la réponse"), "doc.on.doc", "⇧↩") { [weak self] in self?.perform(.alternate) }
                if ChatConfig.enabled, answer.state == .done, !answer.direct {
                    add("chat", String(localized: "Continuer dans une discussion"), "bubble.left.and.text.bubble.right") { [weak self] in
                        if let self { ChatWindowController.shared.continueTalk(self.answer) }
                    }
                }
                if let url = answer.reportURL {
                    add("report", String(localized: "Ouvrir le rapport"), "doc.richtext") { [weak self] in self?.close(); NSWorkspace.shared.open(url) }
                }
                if answer.sourceCount > 0 {
                    add("source", String(localized: "Ouvrir la 1re source"), "doc.text.magnifyingglass", "↩") { [weak self] in self?.openSource(0) }
                }
                if ClaudeConfig.enabled, !hits.isEmpty {
                    for m in AnswerMode.allCases where m != answer.mode {
                        add("again-\(m.rawValue)", String(localized: "Reposer la question en mode \(m.title)"), "arrow.clockwise") { [weak self] in
                            self?.stopAnswer(); self?.askClaude(mode: m)
                        }
                    }
                }
            } else if hits.indices.contains(selection) {
                if ClaudeConfig.enabled {
                    let current = DeepConfig.mode
                    add("ask", String(localized: "Demander à \(ClaudeConfig.providerTitle) · \(current.title)"), "sparkles", "⌥↩") { [weak self] in self?.askClaude() }
                    for m in AnswerMode.allCases where m != current {
                        add("ask-\(m.rawValue)", String(localized: "Demander en mode \(m.title)"), "sparkles") { [weak self] in self?.askClaude(mode: m) }
                    }
                }
                let hit = hits[selection]
                add("open", hit.page > 0 ? String(localized: "Ouvrir à la page \(hit.page)") : String(localized: "Ouvrir"), "doc.text", "↩") { [weak self] in self?.perform(.primary) }
                add("finder", String(localized: "Afficher dans le Finder"), "folder", "⌘↩") { [weak self] in self?.perform(.secondary) }
                add("copy", String(localized: "Copier le passage"), "doc.on.doc", "⇧↩") { [weak self] in self?.perform(.alternate) }
                add("path", String(localized: "Copier le chemin du fichier"), "link") { LauncherAction.copy(hit.path, title: String(localized: "Chemin copié")) }
                for (i, other) in linked.enumerated() {
                    add("linked-\(i)", String(localized: "Document lié : \(other.shortPlace)"), "arrow.triangle.branch") { [weak self] in self?.openLinked(other) }
                }
            }
        case .clipboard:
            guard clips.indices.contains(selection) else { break }
            add("paste", String(localized: "Coller"), "doc.on.clipboard", "↩") { [weak self] in self?.perform(.primary) }
            add("copy", String(localized: "Copier"), "doc.on.doc", "⌘↩") { [weak self] in self?.perform(.secondary) }
            add("pin", clips[selection].pinned ? String(localized: "Désépingler") : String(localized: "Épingler"), "pin", "⌘P") { [weak self] in self?.togglePin() }
            add("delete", String(localized: "Supprimer de l'historique"), "trash", "⌘⌫") { [weak self] in self?.deleteSelectedClip() }
        case .servers:
            guard selectedServer() != nil else { break }
            add("open", String(localized: "Ouvrir dans le navigateur"), "safari", "↩") { [weak self] in self?.perform(.primary) }
            add("copy", String(localized: "Copier l'adresse"), "doc.on.doc", "⇧↩") { [weak self] in self?.perform(.alternate) }
            add("stop", String(localized: "Arrêter le serveur"), "stop.circle", "⌘↩") { [weak self] in self?.perform(.secondary) }
        case .processes:
            guard flat.indices.contains(selection) else { break }
            add("quit", String(localized: "Quitter"), "xmark.circle", "↩") { [weak self] in self?.perform(.primary) }
            add("force", String(localized: "Forcer l'arrêt"), "bolt.circle", "⌘↩") { [weak self] in self?.perform(.secondary) }
        case .vision:
            if answering {
                add("copy", String(localized: "Copier la réponse"), "doc.on.doc", "↩") { [weak self] in self?.perform(.primary) }
                if ChatConfig.enabled, answer.state == .done, !answer.direct {
                    add("chat", String(localized: "Continuer dans une discussion"), "bubble.left.and.text.bubble.right") { [weak self] in
                        if let self { ChatWindowController.shared.continueTalk(self.answer) }
                    }
                }
            }
            add("capture", String(localized: "Capturer une autre zone"), "camera.viewfinder") { [weak self] in self?.captureForAI() }
        case .terminal, .monitor, .alias, .hotkey:
            break
        case .tool:
            toolActions(add)
        case .emoji:
            guard let entry = selectedEmoji else { break }
            add("paste", String(localized: "Coller"), "doc.on.clipboard", "↩") { [weak self] in self?.perform(.primary) }
            add("copy", String(localized: "Copier"), "doc.on.doc", "⌘↩") { [weak self] in self?.perform(.secondary) }
            add("name", String(localized: "Copier le nom"), "textformat") { LauncherAction.copy(entry.name, title: String(localized: "Copié")) }
            for tone in EmojiStore.toned(entry.text) where tone != entry.text {
                add("tone-\(tone)", String(localized: "Coller \(tone)"), "hand.raised") { [weak self] in self?.insertEmoji(tone, copyOnly: false) }
            }
        case .agenda:
            eventActions(add)
        case .prep:
            guard flat.indices.contains(selection) else { break }
            let row = flat[selection]
            if row.id.hasPrefix("event:") { eventActions(add) }
            else { add("open", String(localized: "Ouvrir « \(row.title) »"), "arrow.up.forward.app", "↩") { [weak self] in self?.perform(.primary) } }
            if let item = selectedProjectItem, item.kind == .task {
                add("done", String(localized: "Marquer comme faite"), "checkmark.circle") { [weak self] in self?.finishTask(item) }
            }
            if row.path != nil { add("finder", String(localized: "Afficher dans le Finder"), "folder", "⌘↩") { [weak self] in self?.perform(.secondary) } }
        case .tasks:
            if selectedTask != nil { taskActions(add); break }
            guard !text.isEmpty else { break }
            add("add", String(localized: "Ajouter la tâche"), "plus.circle", "↩") { [weak self] in self?.addTask(text, stay: false) }
            add("addmore", String(localized: "Ajouter et en écrire une autre"), "plus.rectangle.on.rectangle", "⌘↩") { [weak self] in self?.addTask(text, stay: true) }
        case .attach:
            guard let item = selectedProjectItem else { break }
            add("attach", String(localized: "Rattacher au projet"), "link", "↩") { [weak self] in self?.perform(.primary) }
            if let path = item.path {
                add("open", String(localized: "Ouvrir"), "arrow.up.forward.app") { [weak self] in self?.close(); NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
        case .project:
            guard flat.indices.contains(selection) else { break }
            let row = flat[selection]
            if row.id.hasPrefix("event:") { eventActions(add) }
            else { add("open", String(localized: "Ouvrir « \(row.title) »"), "arrow.up.forward.app", "↩") { [weak self] in self?.perform(.primary) } }
            if let item = selectedProjectItem, let project = page?.project {
                if item.kind == .task { add("done", String(localized: "Marquer comme faite"), "checkmark.circle") { [weak self] in self?.finishTask(item) } }
                add("detach", String(localized: "Retirer de « \(project.name) »"), "minus.circle") { [weak self] in self?.correct(item, linked: false) }
            }
            if let path = row.path {
                add("finder", String(localized: "Afficher dans le Finder"), "folder", "⌘↩") { [weak self] in self?.perform(.secondary) }
                add("path", String(localized: "Copier le chemin"), "link") { LauncherAction.copy(path, title: String(localized: "Chemin copié")) }
            }
            if row.id != "projectattach" { add("attach", String(localized: "Rattacher un élément…"), "link") { [weak self] in self?.enterAttach() } }
            add("edit", String(localized: "Modifier le projet"), "slider.horizontal.3") { [weak self] in self?.close(); self?.editProject() }
        case .search:
            if !text.isEmpty {
                add("terminal", String(localized: "Exécuter « \(text) » dans le terminal"), "terminal", "⇥") { [weak self] in self?.runInTerminal(text) }
            }
            if !text.isEmpty, ClaudeConfig.enabled {
                add("ai", String(localized: "Demander « \(text) » à \(ClaudeConfig.providerTitle)"), "sparkles", "⌥↩") { [weak self] in self?.askAI(text) }
            }
            if !text.isEmpty, ChatConfig.enabled, ChatEngine.preferred != nil {
                add("chat", String(localized: "Ouvrir une discussion : « \(text) »"), "bubble.left.and.text.bubble.right") { [weak self] in
                    self?.close()
                    ChatWindowController.shared.ask(text)
                }
            }
            // Les lignes « Exécuter dans le terminal » et « Demander à l'IA » sont déjà dans les actions.
            if flat.indices.contains(selection), !["terminal:run", "ai:ask", "ai:chat"].contains(flat[selection].id) {
                let item = flat[selection]
                if let calc = item.calculation {
                    add("open", String(localized: "Copier le résultat"), "doc.on.doc", "↩") { [weak self] in self?.perform(.primary) }
                    if !calc.copy.isEmpty { add("paste", String(localized: "Coller le résultat"), "doc.on.clipboard", "⇧↩") { [weak self] in self?.perform(.alternate) } }
                } else {
                    if item.id.hasPrefix("event:") { eventActions(add) }
                    else if selectedTask != nil { taskActions(add) }
                    else { add("open", item.kind == "Commande" ? String(localized: "Lancer « \(item.title) »") : String(localized: "Ouvrir « \(item.title) »"), "arrow.up.forward.app", "↩") {
                        [weak self] in self?.perform(.primary)
                    } }
                }
                if index.contains(where: { $0.id == item.id }) {
                    let favorite = LauncherFavorites.contains(item.id)
                    add("favorite", favorite ? String(localized: "Retirer des favoris") : String(localized: "Ajouter aux favoris"),
                        favorite ? "star.slash" : "star", "⌘P") { [weak self] in self?.toggleFavorite() }
                    add("alias", item.alias.map { String(localized: "Changer l'alias « \($0) »…") } ?? String(localized: "Donner un alias…"),
                        "character.cursor.ibeam") { [weak self] in self?.editAlias() }
                    add("hotkey", LauncherCustom.shared.hotkey(item.id).map { String(localized: "Changer le raccourci \($0.display)…") }
                        ?? String(localized: "Donner un raccourci…"), "keyboard") { [weak self] in self?.editHotkey() }
                }
                if let path = item.path {
                    add("finder", String(localized: "Afficher dans le Finder"), "folder", "⌘↩") { [weak self] in self?.perform(.secondary) }
                    add("path", String(localized: "Copier le chemin"), "link") { LauncherAction.copy(path, title: String(localized: "Chemin copié")) }
                    add("terminal-here", String(localized: "Ouvrir un terminal ici"), "apple.terminal") {
                        [weak self] in self?.close(); LauncherAction.openTerminal(at: path)
                    }
                    for tool in Self.tools(for: [URL(fileURLWithPath: path)]) {
                        add("tool-" + tool.rawValue, tool.title, tool.symbol) { [weak self] in self?.enterTool(tool, files: [URL(fileURLWithPath: path)]) }
                    }
                }
            }
            if !text.isEmpty {
                add("task", String(localized: "Nouvelle tâche « \(text) »"), "checklist") { [weak self] in self?.addTask(text, stay: false) }
            }
            if !text.isEmpty, !LibraryStore.shared.enabled.isEmpty {
                add("library", String(localized: "Chercher « \(text) » dans les bibliothèques"), "books.vertical") { [weak self] in
                    self?.enterLibrary(nil, query: text)
                }
            }
        }
        return list
    }

    private func eventActions(_ add: (String, String, String, String?, @escaping () -> Void) -> Void) {
        guard let event = selectedEvent else { return }
        if let call = event.call {
            add("open", String(localized: "Rejoindre la visio"), "video", "↩") { [weak self] in self?.perform(.primary) }
            add("copy", String(localized: "Copier le lien de la visio"), "link", "⇧↩") {
                LauncherAction.copy(call.absoluteString, title: String(localized: "Lien de la visio copié"))
            }
        }
        add("calendar", String(localized: "Ouvrir dans Calendrier"), "calendar", event.call == nil ? "↩" : "⌘↩") { [weak self] in self?.perform(.secondary) }
        if mode != .prep { add("prep", String(localized: "Préparer ce rendez-vous"), "list.bullet.clipboard", nil) { [weak self] in self?.enterPrep(event) } }
    }

    /// ⌥ seule (ou ⌘K) : ouvre le menu des actions, ou le referme.
    func toggleActions() {
        if actionsShown { actionsShown = false; return }
        guard !actions().isEmpty else { return }
        actionIndex = 0
        actionsShown = true
    }

    func moveAction(_ delta: Int) {
        let count = actions().count
        guard count > 0 else { return }
        actionIndex = (actionIndex + delta + count) % count
    }

    func runAction(_ index: Int? = nil) {
        let list = actions()
        let i = index ?? actionIndex
        actionsShown = false
        guard list.indices.contains(i) else { return }
        list[i].run()
    }
}

/// Un appui bref sur ⌥ seule : enfoncée puis relâchée, sans autre touche entre les deux.
struct OptionTap {
    /// Au-delà, ⌥ était tenue pour autre chose (un caractère spécial, la dictée).
    static let maxDuration = 0.5
    private var down: Date?
    private var previous: NSEvent.ModifierFlags = []

    /// Moment où ⌥ seule a été enfoncée, tant que rien ne l'a annulé.
    var startedAt: Date? { down }

    /// Touches ⌥ gauche et droite.
    static let optionKeys: Set<UInt16> = [58, 61]

    /// À chaque changement des touches de modification (`keyCode` : la touche qui vient de bouger) ; vrai
    /// quand ⌥ seule vient d'être relâchée à temps. Relâcher ⌘ en gardant ⌥ (fin de ⌥⌘Espace, le raccourci
    /// du lanceur) ne compte pas comme un appui sur ⌥.
    mutating func flagsChanged(_ raw: NSEvent.ModifierFlags, keyCode: UInt16, at time: Date = Date()) -> Bool {
        let flags = raw.intersection([.command, .shift, .option, .control])
        defer { previous = flags }
        let isOption = Self.optionKeys.contains(keyCode)
        if isOption, flags == .option, previous.isEmpty { down = time; return false }
        let start = down
        down = nil
        guard isOption, flags.isEmpty, previous == .option, let start else { return false }
        return time.timeIntervalSince(start) <= Self.maxDuration
    }

    /// Une touche, un clic : ce n'est plus un appui sur ⌥ seule.
    mutating func cancel() { down = nil }
}

/// Une action du menu ⌥.
struct LauncherAction: Identifiable {
    let id: String
    let title: String
    let icon: String
    var key: String?
    let run: () -> Void

    static func copy(_ text: String, title: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Toast.show(icon: "doc.on.doc", title: title, message: text, autoHide: 2.5)
    }

    /// Terminal dans le dossier (ou le dossier qui contient le fichier).
    static func openTerminal(at path: String) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        let folder = isDir.boolValue && !path.hasSuffix(".app") ? path : (path as NSString).deletingLastPathComponent
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([URL(fileURLWithPath: folder)], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - Fenêtre

final class LauncherPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Au-dessus de tout ce que l'app affiche (prompteur, diaporama, sous-titres) et de la barre des menus :
        // le lanceur est appelé par l'utilisateur, il doit toujours apparaître devant.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Le lanceur, façon Raycast : ⌘Espace (réglable), taper, ↑↓, ↩.
final class LauncherController: NSObject, NSWindowDelegate {
    static let shared = LauncherController()

    let model = LauncherModel()
    private var panel: LauncherPanel?
    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    private var dropMonitor: Any?
    private var optionTap = OptionTap()
    private var hotkey: UInt32?
    private var installedShortcut = ""

    var isVisible: Bool { panel?.isVisible == true }

    /// Enregistre le raccourci du lanceur (celui du presse-papiers est dans `ShortcutStore`).
    func installShortcut() {
        if Settings.shared.launcherShortcut.isEmpty { pickDefaultShortcut() }
        let value = Settings.shared.launcherShortcut
        guard value != installedShortcut else { return }
        installedShortcut = value
        HotKeyCenter.shared.unregister(hotkey)
        hotkey = nil
        guard let combo = KeyCombo(string: value) else { return }
        hotkey = HotKeyCenter.shared.register(keyCode: combo.keyCode, modifiers: combo.modifiers,
                                              onPress: { [weak self] in self?.toggle(mode: .search) })
        if hotkey == nil {
            Toast.show(icon: "keyboard", title: String(localized: "Raccourci du lanceur déjà pris"),
                       message: String(localized: "\(combo.display) est utilisé par une autre app. Choisissez-en un autre dans les réglages."),
                       primary: (String(localized: "Réglages"), { SettingsWindowController.shared.show(.launcher) }), autoHide: 10)
        }
    }

    /// Premier raccourci libre : ⌥⌘Espace si macOS ne l'utilise pas (recherche du Finder), sinon ⇧⌘Espace…
    private func pickDefaultShortcut() {
        let symbolic = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        let spotlightOn = ((symbolic?["64"] as? [String: Any])?["enabled"] as? Bool) ?? true
        let finderSearchOn = ((symbolic?["65"] as? [String: Any])?["enabled"] as? Bool) ?? true
        var candidates: [KeyCombo] = []
        // ⌘Espace en priorité, comme Raycast, quand Spotlight ne l'utilise pas.
        if !spotlightOn { candidates.append(KeyCombo(keyCode: 49, modifiers: 256, display: "⌘Espace")) }
        if !finderSearchOn { candidates.append(KeyCombo(keyCode: 49, modifiers: 2304, display: "⌥⌘Espace")) }
        candidates += [KeyCombo(keyCode: 49, modifiers: 768, display: "⇧⌘Espace"),
                       KeyCombo(keyCode: 49, modifiers: 6400, display: "⌃⌥⌘Espace")]
        for combo in candidates {
            if let id = HotKeyCenter.shared.register(keyCode: combo.keyCode, modifiers: combo.modifiers, onPress: {}) {
                HotKeyCenter.shared.unregister(id)
                Settings.shared.launcherShortcut = combo.string
                return
            }
        }
    }

    var shortcutTitle: String { KeyCombo(string: Settings.shared.launcherShortcut)?.display ?? String(localized: "aucun") }

    /// Ouvre directement la liste « Arrêter un processus ».
    func showProcesses() {
        show()
        model.enterProcesses()
    }

    /// Raccourci global donné à une ligne : la lance, en ouvrant le lanceur si elle s'y affiche.
    func run(_ id: String) {
        guard let item = model.item(id) else {
            Toast.show(icon: "questionmark.circle", title: String(localized: "Commande introuvable"),
                       message: String(localized: "Retirez ce raccourci dans Réglages › Lanceur."), autoHide: 4)
            return
        }
        LauncherUsage.record(id)
        if item.keepsOpen { show() } else if isVisible { hide() }
        DispatchQueue.main.async { item.run() }
    }

    func toggle(mode: LauncherModel.Mode = .search) {
        if isVisible, model.mode == mode { hide() } else { show(mode: mode) }
    }

    /// Ouvre le lanceur avec cette image, prêt à recevoir la question : ↩ envoie la question tapée, ou celle
    /// proposée par défaut.
    func ask(about image: CGImage) {
        guard LauncherModel.visionReady() else { return }
        show(mode: .vision)
        model.present(shot: image)
    }

    /// La fiche d'un rendez-vous (notification « Voir la fiche »).
    func show(prep event: Agenda.Event) {
        show()
        model.enterPrep(event)
    }

    func show(mode: LauncherModel.Mode = .search) {
        if panel == nil { build() }
        guard let panel else { return }
        model.prepare(mode: mode)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2,
                                         y: visible.maxY - size.height - visible.height * 0.16))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        DispatchQueue.main.async { [weak self] in
            if let field = self?.model.field {
                panel.makeFirstResponder(field)
                (field.currentEditor() as? NSTextView)?.insertionPointColor = Nacre.spectrum[0]
            }
        }
        installKeyMonitor()
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        removeKeyMonitor()
        stopWaiting()
        panel.orderOut(nil)
        model.didHide()
    }

    /// Un clic ailleurs ferme le lanceur. Pendant qu'il attend des fichiers, ce clic peut commencer un glisser depuis
    /// le Finder : il reste alors jusqu'au dépôt.
    func windowDidResignKey(_ notification: Notification) {
        guard model.mode == .tool, model.session?.isPicking ?? true, NSEvent.pressedMouseButtons != 0 else { hide(); return }
        let before = NSPasteboard(name: .drag).changeCount
        stopWaiting()
        dropMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            self?.stopWaiting()
            let dragged = NSPasteboard(name: .drag).changeCount != before
            DispatchQueue.main.asyncAfter(deadline: .now() + (dragged ? 0.6 : 0)) {
                guard let self, let panel = self.panel, !panel.isKeyWindow else { return }
                self.hide()
            }
        }
    }

    private func stopWaiting() {
        if let dropMonitor { NSEvent.removeMonitor(dropMonitor) }
        dropMonitor = nil
    }

    /// Fichiers déposés sur le lanceur : il reprend le clavier.
    func drop(_ urls: [URL]) {
        guard !urls.isEmpty, let panel else { return }
        panel.makeKey()
        if let field = model.field { panel.makeFirstResponder(field) }
        model.receive(urls)
    }

    private func build() {
        let panel = LauncherPanel()
        // Style Nacre noire : la recherche, la liste et le pied sont des gouttes de verre séparées.
        let hosting = NSHostingView(rootView: LauncherView(model: model).environment(\.colorScheme, .dark))
        hosting.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = hosting
        panel.delegate = self
        model.close = { [weak self] in self?.hide() }
        self.panel = panel
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        optionTap = OptionTap()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            self.optionTap.cancel()
            return self.handle(event) ? nil : event
        }
        // ⌥ seule, enfoncée puis relâchée sans autre touche : le menu des actions. Un caractère tapé avec ⌥
        // (|, {, ~…), un clic ou un raccourci global (⌥ Espace pour la dictée) ne l'ouvrent pas.
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            guard event.type == .flagsChanged else { self.optionTap.cancel(); return event }
            let started = self.optionTap.startedAt
            if self.optionTap.flagsChanged(event.modifierFlags, keyCode: event.keyCode), let started, HotKeyCenter.shared.lastFired < started,
               self.model.mode != .terminal, self.model.mode != .monitor {
                self.model.toggleActions()
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        keyMonitor = nil
        flagsMonitor = nil
        optionTap.cancel()
    }

    private static let digits: [Int: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]

    private static func programKey(_ code: Int, _ flags: NSEvent.ModifierFlags) -> ShellSession.Key? {
        if code == 48 { return flags.isEmpty ? .tab : flags == .shift ? .backTab : nil }
        guard flags.isEmpty else { return nil }
        switch code {
        case 126: return .up
        case 125: return .down
        case 123: return .left
        case 124: return .right
        case 53: return .escape
        case 49: return .space
        default: return nil
        }
    }

    /// ↑↓ ↩ ⌘↩ ⇧↩ Échap ⌘P ⌘⌫ ⌘, ⌘1-9
    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // On tape un raccourci pour une ligne : toutes les combinaisons arrivent ici.
        if model.mode == .hotkey {
            switch Int(event.keyCode) {
            case 53: model.leave()
            case 51 where flags.isEmpty, 117 where flags.isEmpty: model.saveHotkey(nil)
            default: if let combo = KeyCombo.from(event) { model.saveHotkey(combo) } else { model.rejectHotkey() }
            }
            return true
        }
        // ⌘, : d'après le caractère tapé, pas la position de la touche (la virgule n'est pas au même
        // endroit en AZERTY et en QWERTY). Marche dans tous les modes.
        if flags == .command, event.charactersIgnoringModifiers == "," {
            hide()
            SettingsWindowController.shared.show(.launcher)
            return true
        }
        // ⌘K : ouvre ou referme le menu des actions, comme ⌥ seule (dans le terminal, ⌘K efface).
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "k", ![.terminal, .monitor, .alias].contains(model.mode) {
            model.toggleActions()
            return true
        }
        // Menu des actions annexes : ↑↓ pour choisir, ↩ pour lancer, ⎋ pour fermer.
        if model.actionsShown {
            switch Int(event.keyCode) {
            case 125: model.moveAction(1); return true
            case 126: model.moveAction(-1); return true
            case 36, 76: model.runAction(); return true
            case 53: model.actionsShown = false; return true
            case let code where flags == .command && Self.digits[code] != nil:
                model.runAction(Self.digits[code]!); return true
            default: model.actionsShown = false
            }
        }
        // ⌥↩ : demander à l'IA, dans la recherche comme dans une bibliothèque ; sous une réponse, la question de suivi.
        if [36, 76].contains(Int(event.keyCode)), flags == .option {
            if model.answering { model.followUp(); return true }
            if model.mode == .library { model.askClaude(); return true }
            if model.mode == .project || model.mode == .prep { model.askHere(); return true }
        }
        // ⇥ : sur un lien rapide, écrire son mot-clé ; dans la recherche, exécuter la saisie dans le terminal ; dans une
        // bibliothèque, comme ⌥↩ ; dans les listes, le menu des actions. Dans le terminal, il reste au shell.
        if Int(event.keyCode) == 48, flags.isEmpty, model.mode != .terminal {
            let text = model.query.trimmingCharacters(in: .whitespaces)
            switch model.mode {
            case .search:
                if model.completesLink || model.query.hasPrefix("/") && model.selectedIsTool { model.perform(.primary) } else if !text.isEmpty { model.runInTerminal(text) }
            case .library: if model.answering { model.followUp() } else { model.askClaude() }
            case .clipboard, .servers, .processes, .emoji, .agenda, .tasks, .project, .attach, .prep, .tool: model.toggleActions()
            default: break
            }
            return true
        }
        // ← → : sur un réglage d'outil, la valeur d'avant ou d'après.
        if model.onToolOption, flags.isEmpty, [123, 124].contains(Int(event.keyCode)) {
            model.turnSelected(by: event.keyCode == 123 ? -1 : 1)
            return true
        }
        // ← → : dans la grille des emoji, d'une case à l'autre.
        if model.mode == .emoji, flags.isEmpty, [123, 124].contains(Int(event.keyCode)) {
            model.moveSideways(event.keyCode == 123 ? -1 : 1)
            return true
        }
        if model.mode == .library {
            switch Int(event.keyCode) {
            case 53:
                // Échap efface d'abord la question de suivi, puis quitte la réponse.
                if model.answering { if model.query.isEmpty { model.dismissAnswer() } else { model.query = "" } }
                else if !model.query.isEmpty { model.query = "" } else { model.leave() }
                return true
            case 51 where model.query.isEmpty && flags.isEmpty:
                if !model.answering { model.leave() }
                return true
            case let code where flags == .command && Self.digits[code] != nil:
                if model.answering { model.openSource(Self.digits[code]!); return true }
                model.selection = Self.digits[code]!
                model.perform(.primary)
                return true
            default:
                break
            }
        }
        if model.mode == .vision {
            switch Int(event.keyCode) {
            case 53:
                if !model.query.isEmpty { model.query = "" } else if model.answering { model.stopAnswer() } else { model.leave() }
                return true
            case 51 where model.query.isEmpty && flags.isEmpty && !model.answering:
                model.leave(); return true
            case let code where flags == .command && Self.digits[code] != nil && !model.answering:
                let i = Self.digits[code]!
                if LauncherModel.visionSuggestions.indices.contains(i) { model.askVision(LauncherModel.visionSuggestions[i]) }
                return true
            default:
                break
            }
        }
        if model.mode == .terminal {
            let shell = ShellSession.shared
            // Le programme dessine son écran (menu de Claude Code…) et rien n'est tapé : ces touches sont pour lui.
            if shell.isRunning, shell.takesKeys, model.query.isEmpty, let key = Self.programKey(Int(event.keyCode), flags) {
                shell.press(key)
                return true
            }
            switch Int(event.keyCode) {
            case 53 where shell.takesKeys && !model.query.isEmpty:
                model.query = ""; return true
            case 53:
                if shell.isRunning { shell.stop() } else if !model.query.isEmpty { model.query = "" } else { model.leave() }
                return true
            case 8 where flags == .control:
                shell.stop(); return true
            case 2 where flags == .control && shell.isRunning:
                shell.sendEndOfInput(); return true
            case 40 where flags == .command:
                shell.clear(); return true
            case 51 where model.query.isEmpty && flags.isEmpty:
                model.leave(); return true
            default:
                break
            }
        }
        switch Int(event.keyCode) {
        case 125: model.move(1); return true
        case 126: model.move(-1); return true
        // ⌥↩ dans la recherche : poser la saisie à l'IA.
        case 36 where flags == .option && model.mode == .search && ClaudeConfig.enabled
            && !model.query.trimmingCharacters(in: .whitespaces).isEmpty:
            model.askAI(model.query); return true
        case 36, 76:
            model.perform(flags.contains(.command) ? .secondary : flags.contains(.shift) ? .alternate : .primary)
            return true
        case 53:
            if model.mode == .alias { model.leave() }
            else if !model.query.isEmpty { model.query = "" }
            else if LauncherModel.lists.contains(model.mode) { model.leave() } else { hide() }
            return true
        case 51 where flags == .command:
            model.deleteSelectedClip(); return true
        case 51 where model.query.isEmpty && LauncherModel.lists.contains(model.mode):
            model.leave(); return true
        case 35 where flags == .command:
            model.togglePin(); return true
        case let code where flags == .command && Self.digits[code] != nil && ![.processes, .servers, .alias].contains(model.mode):
            model.selection = Self.digits[code]!
            model.perform(.primary)
            return true
        default:
            return false
        }
    }
}

// MARK: - Vues

struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    /// Le bas de la fenêtre suit le programme en cours dans le terminal.
    @ObservedObject private var shell = ShellSession.shared

    var body: some View {
        // Les gouttes ne se fondent que lorsqu'elles se touchent presque (écart réel : 10 points).
        GlassGroup(spacing: 4) {
            VStack(spacing: 10) {
                searchBar
                Group {
                    if model.mode == .clipboard {
                        ClipboardBrowser(model: model)
                    } else if model.mode == .terminal {
                        TerminalBrowser(session: ShellSession.shared)
                    } else if model.mode == .library {
                        LibraryBrowser(model: model)
                    } else if model.mode == .vision {
                        VisionBrowser(model: model)
                    } else if model.mode == .emoji {
                        EmojiBrowser(model: model)
                    } else if model.mode == .alias || model.mode == .hotkey {
                        CustomizeView(model: model)
                    } else if model.mode == .agenda, model.flat.isEmpty {
                        Text(model.query.isEmpty ? "Aucun rendez-vous dans les 7 prochains jours." : "Aucun rendez-vous ne correspond.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.mode == .tasks, model.flat.isEmpty {
                        VStack(spacing: 6) {
                            Text("Rien à faire pour l'instant.").font(.system(size: 14, weight: .semibold))
                            Text("Écrivez comme vous parlez : « Appeler Paul demain à 14h »").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.mode == .project || model.mode == .attach, model.flat.isEmpty {
                        Text(model.page?.loaded != true ? "Lecture du projet…" : !model.query.isEmpty ? "Rien ne correspond." : "Tout est déjà dans le projet.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.mode == .prep, model.flat.isEmpty {
                        Text("Rien ne correspond.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if model.mode == .monitor {
                        SystemMonitorView(monitor: SystemMonitor.shared)
                    } else {
                        resultsList
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .nacreGlass(RoundedRectangle(cornerRadius: 30, style: .continuous))
                footer
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.actionsShown {
                LauncherActionsMenu(model: model)
                    .padding(.trailing, 26).padding(.bottom, 66)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottomTrailing)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: model.actionsShown)
        .padding(10)
        // Fond quasi invisible, mais assez opaque pour que macOS ne laisse pas passer le clic :
        // un clic entre deux gouttes reste dans le lanceur au lieu de traverser vers l'app
        // de derrière (et de fermer le lanceur).
        .background(Color.black.opacity(0.012))
        .ignoresSafeArea()
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for provider in providers { if let url = await Self.file(provider) { urls.append(url) } }
                LauncherController.shared.drop(urls)
            }
            return true
        }
    }

    private static func file(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url?.isFileURL == true ? url : nil) }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            if model.mode != .search {
                Button { model.leave() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .named("Revenir (⌫ ou Échap)")
            } else {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold)).foregroundStyle(.secondary)
            }
            LauncherInput(model: model,
                          placeholder: model.answering ? (model.answer.canFollowUp ? String(localized: "Question de suivi…") : model.answer.direct ? String(localized: "Échap pour revenir à la recherche") : String(localized: "Réponse en cours…"))
                                     : model.mode == .emoji ? String(localized: "Cœur, fusée, flèche, euro…")
                                     : model.mode == .agenda ? String(localized: "Rechercher un rendez-vous…")
                                     : model.mode == .tasks ? String(localized: "Chercher ou ajouter : « Appeler Paul demain à 14h »")
                                     : model.mode == .project ? String(localized: "Chercher dans le projet…")
                                     : model.mode == .attach ? String(localized: "Élément à rattacher…")
                                     : model.mode == .prep ? String(localized: "Chercher dans la fiche…")
                                     : model.mode == .tool ? model.toolPlaceholder
                                     : model.mode == .alias ? String(localized: "Alias, par exemple « saf »")
                                     : model.mode == .hotkey ? String(localized: "Tapez le raccourci…")
                                     : model.mode == .clipboard ? String(localized: "Rechercher dans le presse-papiers…")
                                     : model.mode == .terminal ? String(localized: "Commande à exécuter…")
                                     : model.mode == .library ? String(localized: "Votre question, un mot, une notion…")
                                     : model.mode == .vision ? String(localized: "Question sur la capture…")
                                     : model.mode == .processes ? String(localized: "Nom ou PID du processus…")
                                     : model.mode == .monitor ? String(localized: "Moniteur système")
                                     : model.mode == .servers ? String(localized: "Port, projet ou framework…")
                                     : String(localized: "Apps, commandes, calculs… (/ outils, > terminal, + tâche, : emoji)"))
            if model.mode == .library {
                // Question posée à l'IA sans passage à l'appui : ce n'est pas une recherche dans les bibliothèques.
                let plain = model.answering && model.answer.open && model.answer.passages.isEmpty, weather = model.answering && model.answer.direct
                HStack(spacing: 6) {
                    Image(systemName: weather ? "cloud.sun.fill" : model.answering && model.answer.about != nil ? "folder.fill" : plain ? "sparkles" : "books.vertical.fill").font(.system(size: 11, weight: .semibold))
                    Text(model.answering ? model.answer.about ?? (plain ? model.answer.providerTitle : libraryTitle) : libraryTitle)
                        .lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .atMost(200)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill((weather ? Color.blue : plain ? .orange : .green).opacity(0.28)))
            } else if model.mode == .terminal {
                Text(ShellSession.shared.shortDirectory).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .lineLimit(1).truncationMode(.head).atMost(180)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.green.opacity(0.28)))
            } else if model.mode == .vision {
                Text("Capture").font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.purple.opacity(0.32)))
            } else if model.mode == .servers {
                Text("localhost").font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.green.opacity(0.3)))
            } else if model.mode == .monitor {
                Text("Système").font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.indigo.opacity(0.4)))
            } else if model.mode == .processes {
                Text("Processus").font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.red.opacity(0.32)))
            } else if let (title, color) = badge {
                Text(title).font(.system(size: 11.5, weight: .semibold, design: .rounded)).lineLimit(1).atMost(200)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(color.opacity(0.32)))
            } else if model.mode == .clipboard {
                Text("Presse-papiers").font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.orange.opacity(0.3)))
            } else {
                KeyCap(text: LauncherController.shared.shortcutTitle)
            }
        }
        .padding(.leading, 22).padding(.trailing, 14)
        .frame(height: 60)
        .nacreGlass(Capsule())
    }

    private var libraryTitle: String {
        model.libraryFilter.flatMap { LibraryStore.shared.library($0)?.name } ?? String(localized: "Bibliothèques")
    }

    private var badge: (String, Color)? {
        switch model.mode {
        case .emoji: return (String(localized: "Emoji"), .yellow)
        case .agenda: return (String(localized: "Agenda"), .red)
        case .tasks: return (String(localized: "Tâches"), .green)
        case .project, .attach: return model.page.map { ($0.project.name, $0.project.color) }
        case .prep: return (String(localized: "Fiche"), .red)
        case .tool: return (model.session.map { "/" + $0.tool.command } ?? String(localized: "Outils"), .teal)
        case .alias: return (String(localized: "Alias"), .indigo)
        case .hotkey: return (String(localized: "Raccourci"), .indigo)
        default: return nil
        }
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let flat = model.flat
                    ForEach(model.sections) { section in
                        Text(section.title.uppercased())
                            .font(.system(size: 10.5, weight: .semibold)).tracking(0.6)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                        ForEach(section.items) { item in
                            let index = flat.firstIndex { $0.id == item.id } ?? 0
                            Group {
                                if let calc = item.calculation {
                                    CalculationCard(result: calc, selected: index == model.selection)
                                } else {
                                    LauncherRow(item: item, selected: index == model.selection,
                                                shortcut: index < 9 && index != model.selection && model.mode != .processes && model.mode != .servers ? "⌘\(index + 1)" : nil)
                                }
                            }
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                model.selection = index
                                model.perform(.primary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(index == model.selection ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { model.selection = index; model.perform(.primary) }
                            .onHover { if $0 { model.selection = index } }
                        }
                    }
                }
                .nacreChoice(model.selection)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .onChange(of: model.selection) { value in
                let flat = model.flat
                if flat.indices.contains(value) { proxy.scrollTo(flat[value].id) }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Circle().fill(Nacre.glow).frame(width: 7, height: 7).shadow(color: Nacre.glow, radius: 5)
            Text(footerText)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer()
            ForEach(hints, id: \.0) { title, key in
                HStack(spacing: 6) {
                    KeyCap(text: key)
                    Text(title).foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 20)
        .frame(height: 42)
        .nacreGlass(Capsule())
    }

    private var footerText: String {
        switch model.mode {
        case .clipboard:
            let n = model.clips.count
            return n > 1 ? String(localized: "\(n) éléments") : String(localized: "\(n) élément")
        case .terminal:
            return "zsh"
        case .processes:
            return String(localized: "\(model.flat.count) processus · mis à jour toutes les 3 s")
        case .monitor:
            return String(localized: "Mis à jour toutes les 1,5 s")
        case .servers:
            let n = model.flat.count
            return n > 1 ? String(localized: "\(n) ports à l'écoute") : String(localized: "\(n) port à l'écoute")
        case .vision:
            return model.answering ? "\(model.answer.providerTitle) · \(model.answer.modelName)" : String(localized: "Capture prête")
        case .library:
            if model.answering { return "\(model.answer.providerTitle) · \(model.answer.modelName)" }
            let n = model.hits.count
            let count = n > 1 ? String(localized: "\(n) passages") : String(localized: "\(n) passage")
            return count + (model.semantic == .merged ? String(localized: " · mots et sens")
                            : model.semantic == .pending ? String(localized: " · sens…") : "")
        case .emoji:
            return model.selectedEmoji?.name ?? String(localized: "Emoji et symboles")
        case .agenda:
            let n = Agenda.access == .granted ? model.flat.count : 0
            return n > 1 ? String(localized: "\(n) rendez-vous") : n == 1 ? String(localized: "1 rendez-vous") : String(localized: "Agenda")
        case .tasks:
            return TodoStore.shared.headline
        case .project, .attach:
            guard let page = model.page, page.loaded else { return String(localized: "Lecture du projet…") }
            let n = page.linked.count
            return (n > 1 ? String(localized: "\(n) éléments rattachés") : String(localized: "\(n) élément rattaché"))
                + (page.partial ? String(localized: " · dossier trop grand, liste partielle") : "")
        case .prep:
            guard model.prepLoaded else { return String(localized: "Lecture de vos réunions, tâches et documents…") }
            return model.prep?.isUseful == true ? model.prep?.project?.name ?? String(localized: "Fiche du rendez-vous") : String(localized: "Rien de lié à ce rendez-vous pour l'instant")
        case .tool: return model.toolFooter
        case .search, .alias, .hotkey:
            return "Leurenn"
        }
    }

    private var hints: [(String, String)] {
        let typed = !model.query.trimmingCharacters(in: .whitespaces).isEmpty
        if model.answering, typed {
            return [(model.answer.canFollowUp ? String(localized: "Envoyer") : String(localized: "Réponse en cours…"), "↩"), (String(localized: "Effacer"), "⎋")]
        }
        switch model.mode {
        case .emoji:
            return [(String(localized: "Coller"), "↩"), (String(localized: "Copier"), "⌘↩"), (String(localized: "Actions"), "⌥"), (String(localized: "Revenir"), "⎋")]
        case .agenda:
            guard let event = model.selectedEvent else {
                return (model.flat.isEmpty ? [] : [(String(localized: "Autoriser"), "↩")]) + [(String(localized: "Revenir"), "⎋")]
            }
            return (event.call == nil ? [(String(localized: "Ouvrir dans Calendrier"), "↩")]
                    : [(String(localized: "Rejoindre"), "↩"), (String(localized: "Copier le lien"), "⇧↩"), (String(localized: "Calendrier"), "⌘↩")])
                + [(String(localized: "Revenir"), "⎋")]
        case .tasks:
            let back = (String(localized: "Revenir"), "⎋")
            if model.selectedTask != nil { return [(String(localized: "Cocher"), "↩"), (String(localized: "Demain"), "⌘↩"), (String(localized: "Actions"), "⌥"), back] }
            return typed ? [(String(localized: "Ajouter"), "↩"), (String(localized: "Ajouter et continuer"), "⌘↩"), back] : [back]
        case .attach:
            return (model.flat.isEmpty ? [] : [(String(localized: "Rattacher"), "↩")]) + [(String(localized: "Revenir"), "⎋")]
        case .project, .prep:
            guard model.flat.indices.contains(model.selection) else { return [(String(localized: "Revenir"), "⎋")] }
            return [(model.selectedEvent?.call != nil ? String(localized: "Rejoindre") : String(localized: "Ouvrir"), "↩")]
                + (model.flat[model.selection].path == nil ? [] : [(String(localized: "Afficher dans le Finder"), "⌘↩")])
                + [(String(localized: "Actions"), "⌥"), (String(localized: "Revenir"), "⎋")]
        case .tool: return model.toolHints
        case .alias:
            return [(typed ? String(localized: "Enregistrer") : String(localized: "Retirer l'alias"), "↩"), (String(localized: "Annuler"), "⎋")]
        case .hotkey:
            return [(String(localized: "Retirer le raccourci"), "⌫"), (String(localized: "Annuler"), "⎋")]
        default: break
        }
        if model.mode == .clipboard {
            return [(String(localized: "Coller"), "↩"), (String(localized: "Copier"), "⌘↩"), (String(localized: "Épingler"), "⌘P"), (String(localized: "Supprimer"), "⌘⌫")]
        }
        if model.mode == .library {
            if model.answering {
                // Question posée depuis la recherche, sans passage à l'appui : pas de source à ouvrir.
                if model.answer.open, model.answer.passages.isEmpty, model.answer.webSources.isEmpty {
                    return [(String(localized: "Copier la réponse"), "⇧↩"), (String(localized: "Actions"), "⌥"), (String(localized: "Revenir"), "⎋")]
                }
                return [(String(localized: "Ouvrir la 1re source"), "↩"), (String(localized: "Source"), "⌘1–9"), (String(localized: "Actions"), "⌥"), (String(localized: "Revenir"), "⎋")]
            }
            if model.hits.isEmpty { return [(String(localized: "Revenir"), "⌫")] }
            let mode = DeepConfig.mode == .simple ? "" : " · \(DeepConfig.mode.title)"
            return (ClaudeConfig.enabled ? [(ClaudeConfig.providerTitle + mode, "⌥↩")] : [])
                + [(model.hits.indices.contains(model.selection) && model.hits[model.selection].page == 0
                    ? (model.hits[model.selection].isImage ? String(localized: "Ouvrir l'image") : String(localized: "Ouvrir"))
                    : String(localized: "Ouvrir à la page"), "↩"), (String(localized: "Actions"), "⌥")]
        }
        if model.mode == .vision {
            if model.answering { return [(String(localized: "Copier la réponse"), "↩"), (String(localized: "Nouvelle question"), "⎋")] }
            return [(String(localized: "Envoyer"), "↩"), (String(localized: "Suggestion"), "⌘1–4"), (String(localized: "Revenir"), "⎋")]
        }
        if model.mode == .servers {
            return model.flat.isEmpty ? [(String(localized: "Revenir"), "⌫")]
                : [(String(localized: "Ouvrir"), "↩"), (String(localized: "Copier l'adresse"), "⇧↩"), (String(localized: "Arrêter"), "⌘↩"), (String(localized: "Revenir"), "⎋")]
        }
        if model.mode == .monitor {
            return [(String(localized: "Processus"), "↩"), (String(localized: "Moniteur d'activité"), "⌘↩"), (String(localized: "Revenir"), "⎋")]
        }
        if model.mode == .processes {
            return model.flat.isEmpty ? [(String(localized: "Revenir"), "⌫")] : [(String(localized: "Quitter"), "↩"), (String(localized: "Forcer l'arrêt"), "⌘↩"), (String(localized: "Revenir"), "⎋")]
        }
        if model.mode == .terminal {
            if ShellSession.shared.isRunning, ShellSession.shared.takesKeys {
                return [(String(localized: "Choisir"), "↑↓"), (String(localized: "Envoyer"), "↩"), (String(localized: "Annuler"), "⎋"), (String(localized: "Interrompre"), "⌃C")]
            }
            return ShellSession.shared.isRunning
                ? [(String(localized: "Envoyer"), "↩"), (String(localized: "Interrompre"), "⌃C"), (String(localized: "Fin de saisie"), "⌃D")]
                : [(String(localized: "Exécuter"), "↩"), (String(localized: "Dans Terminal"), "⌘↩"), (String(localized: "Historique"), "↑"), (String(localized: "Effacer"), "⌘K")]
        }
        let flat = model.flat
        guard flat.indices.contains(model.selection) else { return [(String(localized: "Réglages"), "⌘,")] }
        let item = flat[model.selection]
        if item.calculation != nil { return [(String(localized: "Copier"), "↩"), (String(localized: "Coller"), "⇧↩")] }
        if let event = model.selectedEvent {
            return [(event.call == nil ? String(localized: "Ouvrir dans Calendrier") : String(localized: "Rejoindre"), "↩"),
                    (String(localized: "Actions"), "⌥"), (String(localized: "Réglages"), "⌘,")]
        }
        var list = [(item.id == "ai:ask" ? String(localized: "Demander") : item.id == "agenda:create" ? String(localized: "Ajouter") : item.kind == "Commande" || item.kind == "Outil" ? String(localized: "Lancer") : String(localized: "Ouvrir"), "↩")]
        if model.selectedIsTool, model.query.hasPrefix("/") {
            // ⇥ et ↩ ouvrent l'outil : la ligne « Lancer » suffit.
        } else if item.id != "terminal:run", typed, !model.completesLink { list.append((String(localized: "Terminal"), "⇥")) }
        else if item.path != nil { list.append((String(localized: "Afficher dans le Finder"), "⌘↩")) }
        if item.id != "ai:ask", typed, ClaudeConfig.enabled { list.append((ClaudeConfig.providerTitle, "⌥↩")) }
        list.append((String(localized: "Actions"), "⌥"))
        list.append((String(localized: "Réglages"), "⌘,"))
        return list
    }
}

struct LauncherIcon: View {
    let icon: LauncherItem.Icon
    var size: CGFloat = 24
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        switch icon {
        case .file(let path):
            Image(nsImage: Self.image(path)).resizable().interpolation(.high).frame(width: size, height: size)
        case .symbol(let name, let color):
            GlassIcon(symbol: name, color: color, size: size)
        case .picture(let path):
            AsyncThumbnail(url: URL(fileURLWithPath: path), side: 160)
                .frame(width: size * 1.5, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.15)))
        }
    }

    static func image(_ path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}

private struct LauncherRow: View {
    let item: LauncherItem
    let selected: Bool
    let shortcut: String?

    var body: some View {
        HStack(spacing: 12) {
            LauncherIcon(icon: item.icon, size: 30)
            Text(item.title).font(.system(size: 14, weight: selected ? .semibold : .medium)).lineLimit(1)
            if !item.subtitle.isEmpty {
                Text(item.subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if let alias = item.alias {
                WordTag(text: alias).fixedSize()
            }
            Spacer(minLength: 8)
            if let note = item.note { WordTag(text: note).fixedSize() }
            if !item.kind.isEmpty { Text(item.kindLabel).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            // Un seul raccourci par ligne : le sien, sinon ⌘1 à ⌘9 (qui marchent aussi pour les autres).
            if let keys = item.accessory ?? shortcut { KeyCap(text: keys) }
        }
        .padding(.leading, 8).padding(.trailing, 14)
        .frame(height: 46)
        .overlay(alignment: .bottomLeading) {
            if let progress = item.progress {
                GeometryReader { box in
                    Capsule().fill(Nacre.glow).frame(width: max(4, (box.size.width - 100) * progress), height: 2).padding(.leading, 50)
                        .animation(.easeOut(duration: 0.2), value: progress)
                }
                .frame(height: 2).padding(.bottom, 5)
            }
        }
        .nacreSelection(selected)
    }
}

private struct CalculationCard: View {
    let result: Calculator.Result
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Text(result.input).font(.system(size: 17, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                Image(systemName: "arrow.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                Text(result.value).font(Nacre.display(30)).lineLimit(2)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                    .textSelection(.enabled)
            }
            if !result.detail.isEmpty {
                Text(result.detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(selected ? 0 : 0.05)))
        .nacreSelection(selected, radius: 24)
    }
}

/// Historique du presse-papiers : liste à gauche, aperçu à droite.
private struct ClipboardBrowser: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if model.clips.isEmpty {
                            Text(Settings.shared.clipboardHistory ? String(localized: "Rien pour le moment. Copiez du texte, un lien ou une image.")
                                                                  : String(localized: "L'historique est désactivé dans les réglages."))
                                .font(.system(size: 12)).foregroundStyle(.secondary).padding(14)
                        }
                        ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                            ClipRow(clip: clip, selected: index == model.selection)
                                .id(clip.id)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { model.selection = index; model.perform(.primary) }
                                .onTapGesture { model.selection = index }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(index == model.selection ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { model.selection = index; model.perform(.primary) }
                        }
                    }
                    .nacreChoice(model.selection)
                    .padding(10)
                }
                .onChange(of: model.selection) { value in
                    if model.clips.indices.contains(value) { proxy.scrollTo(model.clips[value].id) }
                }
            }
            .frame(width: 300)

            Divider().opacity(0.3)

            Group {
                if model.clips.indices.contains(model.selection) {
                    ClipPreview(clip: model.clips[model.selection])
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ClipRow: View {
    let clip: ClipItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if clip.kind == .image, let image = ClipboardHistory.shared.image(for: clip) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 4))
                } else if let app = clip.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                } else {
                    Image(systemName: clip.symbol).frame(width: 20)
                }
            }
            .frame(width: 22)
            Text(clip.title).font(.system(size: 12.5)).lineLimit(1)
            Spacer(minLength: 4)
            if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.orange) }
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        .nacreSelection(selected)
        .nacreHover(Capsule(), enabled: !selected)
    }
}

private struct ClipPreview: View {
    let clip: ClipItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch clip.kind {
                case .image:
                    if let image = ClipboardHistory.shared.image(for: clip) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(16)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                case .files:
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(clip.text.split(separator: "\n").prefix(12).map(String.init), id: \.self) { path in
                            HStack(spacing: 8) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(URL(fileURLWithPath: path).lastPathComponent).font(.system(size: 12.5, weight: .medium))
                                    Text(path).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                default:
                    ScrollView {
                        Text(clip.text.prefix(20_000))
                            .font(.system(size: 12.5, design: clip.text.contains("{") || clip.text.contains("    ") ? .monospaced : .default))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(16)
                    }
                }
            }
            Divider().opacity(0.3)
            VStack(spacing: 5) {
                info(String(localized: "Type"), ["text": String(localized: "Texte"), "link": String(localized: "Lien"), "image": String(localized: "Image"), "files": String(localized: "Fichiers")][clip.kind.rawValue] ?? "")
                if let app = clip.app { info(String(localized: "Copié depuis"), AppNames.name(app)) }
                info(String(localized: "Copié"), Self.relative(clip.date))
                if clip.kind == .text || clip.kind == .link {
                    info(String(localized: "Caractères"), Calculator.format(Double(clip.text.count)))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).lineLimit(1)
        }
        .font(.system(size: 11.5))
    }

    static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        return f.localizedString(for: date, relativeTo: Date())
    }
}

/// Le champ du lanceur. Dans le terminal, il suit le programme en cours : réponse à lui envoyer,
/// ou mot de passe, alors saisi dans un champ masqué.
private struct LauncherInput: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject private var shell = ShellSession.shared
    let placeholder: String

    var body: some View {
        let running = model.mode == .terminal && shell.isRunning
        let hidden = model.typesPassword
        let secret = running && shell.awaitsSecret || hidden
        LauncherField(model: model,
                      placeholder: secret && !hidden ? String(localized: "Mot de passe (masqué), puis ↩")
                                 : running && shell.takesKeys ? String(localized: "↑ ↓ pour choisir, ou tapez une réponse…")
                                 : running ? String(localized: "Réponse à envoyer au programme…")
                                 : placeholder,
                      secret: secret)
            .id(secret)
    }
}

/// Champ de recherche AppKit : focus fiable dans un panneau qui n'active pas l'app.
private struct LauncherField: NSViewRepresentable {
    @ObservedObject var model: LauncherModel
    let placeholder: String
    var secret = false

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField = secret ? NSSecureTextField() : NSTextField()
        // Le champ est remplacé quand un mot de passe est demandé : il reprend le clavier aussitôt.
        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window, window.isVisible else { return }
            window.makeFirstResponder(field)
        }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20, weight: .regular)
        field.textColor = .white
        field.delegate = context.coordinator
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        model.field = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != model.query { field.stringValue = model.query }
        let font: NSFont = model.mode == .terminal ? .monospacedSystemFont(ofSize: 17, weight: .regular)
                                                   : .systemFont(ofSize: 20, weight: .regular)
        if field.font != font { field.font = font }
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.white.withAlphaComponent(0.35)])
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: LauncherModel
        init(model: LauncherModel) { self.model = model }
        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSTextField { model.query = field.stringValue }
        }
    }
}

// MARK: - Capture → IA

/// La capture prise depuis le lanceur, des questions toutes prêtes, puis la réponse.
private struct VisionBrowser: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        if model.answering {
            ClaudeAnswerView(answer: model.answer) { _ in }
        } else if let shot = model.shot {
            VStack(alignment: .leading, spacing: 14) {
                Image(decorative: shot, scale: 2)
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                Text("Écrivez votre question, ou choisissez :")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(LauncherModel.visionSuggestions.enumerated()), id: \.offset) { i, suggestion in
                        Button { model.askVision(suggestion) } label: {
                            HStack(spacing: 10) {
                                KeyCap(text: "⌘\(i + 1)")
                                Text(suggestion).font(.system(size: 13))
                                Spacer()
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .nacreHover(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                Spacer(minLength: 0)
                Text(ClaudeConfig.visionProvider == .gemini
                     ? String(localized: "L'image part vers Google AI Studio (Gemini). En offre gratuite, Google peut s'en servir pour améliorer ses produits : évitez d'y envoyer des données confidentielles.")
                     : String(localized: "L'image part vers l'API d'Anthropic (Claude) ; elle n'est pas enregistrée sur le disque."))
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(18)
        }
    }
}


/// Le menu des actions annexes (⌥), en bas à droite du lanceur.
struct LauncherActionsMenu: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        let actions = model.actions()
        VStack(alignment: .leading, spacing: 2) {
            Text("ACTIONS").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 2)
            ForEach(Array(actions.enumerated()), id: \.element.id) { i, action in
                Button { model.runAction(i) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: action.icon).font(.system(size: 12, weight: .medium))
                            .frame(width: 18).foregroundStyle(i == model.actionIndex ? .white : .secondary)
                        Text(action.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        if let key = action.key { KeyCap(text: key) }
                        else if i < 9 { KeyCap(text: "⌘\(i + 1)") }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .contentShape(Rectangle())
                    .nacreSelection(i == model.actionIndex, radius: 12)
                }
                .buttonStyle(.plain)
                .onHover { if $0 { model.actionIndex = i } }
            }
        }
        .nacreChoice(model.actionIndex)
        .padding(6)
        .frame(width: 360)
        // Fond sombre sous le verre : la liste de résultats derrière ne doit pas se lire à travers le menu.
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.08).opacity(0.92)))
        .nacreGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }
}

/// La largeur du contenu, coupée à `width` : `frame(maxWidth:)` prendrait toute la place offerte.
private struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(.unspecified).width
        return view.sizeThatFits(ProposedViewSize(width: min(ideal, width), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private extension View {
    func atMost(_ width: CGFloat) -> some View { AtMost(width: width) { self } }
}
