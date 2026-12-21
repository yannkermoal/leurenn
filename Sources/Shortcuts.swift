import AppKit
import SwiftUI

/// Fenêtre « Raccourcis » dans le style Nacre noire : cartes par contexte, touches en pastilles,
/// recherche par mot ou par touche.
final class ShortcutsWindowController: NSObject, NSWindowDelegate {
    static let shared = ShortcutsWindowController()
    private var window: NSWindow?
    private let model = ShortcutsModel()

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 680),
                             styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Raccourcis de Touch Present"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 560, height: 420)
            w.appearance = NSAppearance(named: .darkAqua)
            let backdrop = NSVisualEffectView()
            backdrop.material = .underWindowBackground
            backdrop.blendingMode = .behindWindow
            backdrop.state = .active
            let hosting = NSHostingView(rootView: ShortcutsView(model: model))
            hosting.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: backdrop.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
            ])
            w.contentView = backdrop
            w.setFrameAutosaveName("TouchPresentShortcuts")
            if !w.setFrameUsingName("TouchPresentShortcuts") { w.center() }
            w.delegate = self
            window = w
        }
        model.query = ""
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window?.makeKeyAndOrderFront(nil)
    }
}

final class ShortcutsModel: ObservableObject {
    @Published var query = ""
}

struct ShortcutGroup: Identifiable {
    let title: String
    let icon: String
    let color: Color
    let rows: [(keys: String, text: String)]
    var note: String? = nil
    var id: String { title }

    /// Tous les raccourcis de l'app, par contexte.
    static var all: [ShortcutGroup] {
        [
            ShortcutGroup(title: "Partout", icon: "globe", color: brandColor, rows: [
                (LauncherController.shared.shortcutTitle, "Lanceur : apps, commandes, calculs, fichiers"),
                ("⌃⌥V", "Historique du presse-papiers"),
                ("⌃⌥B", "Afficher ou masquer le dock"),
                ("⌃⌥D", "Dessiner sur l'écran"),
                ("⌃⌥X", "Effacer les dessins"),
                ("⌃⌥K", "Afficher les touches"),
                ("⌃⌥C", "Mettre en valeur le curseur"),
                ("⌃⌥S", "Projecteur"),
                ("⌃⌥L", "Loupe"),
                ("⌃⌥R", "Capturer une zone"),
                ("⌃⌥P", "Capturer l'écran"),
                ("⌃⌥T", "Minuteur"),
                ("⌃⌥E", "Prompteur (invisible au partage d'écran)"),
                ("⌃⌥G", "Mode Démo : préparer l'écran, puis revenir"),
                ("⌃⌥← → ↑ ↓", "Ranger la fenêtre active sur une moitié de l'écran"),
                ("⌃⌥↩ · ⌃⌥⌫", "Fenêtre en plein écran · taille d'avant"),
                ("⌃⌥N", "Nouveau post-it"),
                ("⌃⌥O", "Tâches"),
                ("⌃⌥F", "Session de concentration"),
                ("⌃⌥J", "Ma journée : temps et score"),
                ("⌃⌥M", "Enregistrer une réunion"),
            ], note: "Les touches ne s'affichent jamais dans les champs de mot de passe ni dans les apps ignorées."),
            ShortcutGroup(title: "Dictée", icon: "waveform", color: .purple, rows: [
                (DictationShortcut.current.title, "Maintenir et parler, relâcher : le texte est collé"),
                (DictationShortcut.current.title, "Appui bref : mains libres, nouvel appui pour coller"),
                ("Échap", "Annuler"),
            ], note: "Le raccourci se change dans Réglages › Dictée."),
            ShortcutGroup(title: "Lanceur", icon: "magnifyingglass", color: .pink, rows: [
                ("↑ ↓", "Choisir"),
                ("↩", "Ouvrir, lancer ou copier le calcul"),
                ("⌘↩", "Afficher dans le Finder"),
                ("⇧↩", "Coller le résultat d'un calcul"),
                ("⌘1–9", "Ouvrir directement"),
                ("⌘,", "Réglages du lanceur"),
                ("Échap", "Effacer, puis fermer"),
                (">", "Terminal : exécuter une commande"),
                ("?", "Chercher dans mes bibliothèques"),
                ("Capture", "Bouton du lanceur : montrer une zone de l'écran à l'IA (↩ ou ⌘1–4)"),
            ]),
            ShortcutGroup(title: "Bibliothèques", icon: "books.vertical", color: .green, rows: [
                ("?", "Chercher dans toutes les bibliothèques"),
                ("mot-clé ␣", "Chercher dans une seule"),
                ("⇥", "Réponse avec sources, par Claude ou un modèle local (si activé)"),
                ("↩", "Ouvrir la source à la page"),
                ("⇧↩", "Copier le passage"),
                ("⌘↩", "Afficher dans le Finder"),
                ("⌘1–9", "Ouvrir directement"),
            ], note: "Ajoutez vos dossiers dans Réglages › Bibliothèques. Réponses rédigées et recherche par le sens, en local ou en ligne : Réglages › IA."),
            ShortcutGroup(title: "Terminal du lanceur", icon: "terminal", color: .green, rows: [
                ("↩", "Exécuter dans zsh"),
                ("↑ ↓", "Commandes précédentes"),
                ("⌘↩", "Ouvrir dans l'app Terminal"),
                ("⌃C", "Arrêter la commande"),
                ("⌘K", "Effacer la sortie"),
                ("⌫", "Revenir au lanceur (ligne vide)"),
            ], note: "Le dossier courant (cd) et l'historique sont gardés. vim, top, ssh, sudo… s'ouvrent dans l'app Terminal."),
            ShortcutGroup(title: "Presse-papiers", icon: "doc.on.clipboard", color: .orange, rows: [
                ("↩", "Coller"),
                ("⌘↩", "Copier"),
                ("⌘P", "Épingler"),
                ("⌘⌫", "Supprimer"),
                ("⌫", "Revenir au lanceur (recherche vide)"),
            ]),
            ShortcutGroup(title: "Pendant le dessin", icon: "pencil", color: .indigo, rows: [
                ("P", "Crayon"), ("S", "Surligneur"), ("A", "Laser"), ("T", "Texte"),
                ("H", "Flouter"), ("X", "Gomme"), ("M", "Déplacer"),
                ("1–5", "Couleurs"),
                ("V", "Remplir les formes"),
                ("W", "Tableau blanc"), ("K", "Tableau noir"),
                ("⇧", "Forme régulière, trait à 45°"),
                ("⌘Z", "Annuler"), ("⌫", "Tout effacer"),
                ("⌘⇧S", "Capturer une zone"), ("⌘S", "Capturer l'écran"),
                ("Échap", "Terminer"),
            ], note: "Molette ou deux doigts : faire défiler la page sous le dessin."),
            ShortcutGroup(title: "Formes", icon: "square.on.circle", color: .teal, rows: [
                ("F", "Flèche"), ("D", "Double flèche"), ("L", "Ligne"), ("R", "Rectangle"),
                ("C", "Cercle"), ("G", "Triangle"), ("E", "Étoile"), ("B", "Bulle"), ("N", "Pastille numérotée"),
            ]),
            ShortcutGroup(title: "Capture d'une zone", icon: "viewfinder", color: .blue, rows: [
                ("Glisser", "Choisir la zone"),
                ("⇧", "Zone carrée"),
                ("Double-clic", "Annoter (ou E)"),
                ("↩", "Terminer l'annotation et copier"),
                ("⌘C", "Copier"),
                ("⌘S", "Enregistrer"),
                ("Clic droit", "Copier le texte de l'image"),
                ("Échap", "Fermer"),
            ], note: "La capture est copiée et reste épinglée à l'écran ; glissez-la pour la déplacer."),
            ShortcutGroup(title: "Post-it", icon: "note.text", color: .yellow, rows: [
                ("Double-clic", "Réduire ou déplier (sur la barre du haut)"),
                ("⌥ glisser", "Détacher de sa pile"),
                ("⌘ glisser", "Déplacer sans aimant"),
            ], note: "Fichiers Markdown sauvegardés dans \(NotesStorage.displayPath)."),
        ]
    }
}

struct ShortcutsView: View {
    @ObservedObject var model: ShortcutsModel

    private var groups: [ShortcutGroup] {
        let q = Fuzzy.fold(model.query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return ShortcutGroup.all }
        return ShortcutGroup.all.compactMap { g in
            if Fuzzy.fold(g.title).contains(q) { return g }
            let rows = g.rows.filter { Fuzzy.fold($0.text).contains(q) || $0.keys.lowercased().contains(q) }
            return rows.isEmpty ? nil : ShortcutGroup(title: g.title, icon: g.icon, color: g.color, rows: rows, note: g.note)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Raccourcis").font(Nacre.display(28))
                    Text("Tout Touch Present au clavier. ⌃⌥ = Contrôle + Option.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("Rechercher une action ou une touche", text: $model.query)
                        .textFieldStyle(.plain).font(.system(size: 13))
                }
                .padding(.horizontal, 14)
                .frame(width: 280, height: 36)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .overlay(IridescentRim(shape: Capsule(), strength: model.query.isEmpty ? 0 : Nacre.full))
            }
            ScrollView {
                if groups.isEmpty {
                    Text("Aucun raccourci ne correspond.").foregroundStyle(.secondary).padding(.top, 40)
                        .frame(maxWidth: .infinity)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: 16, alignment: .top)],
                          alignment: .leading, spacing: 16) {
                    ForEach(groups) { group in ShortcutCard(group: group) }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 28)
        .padding(.top, 44)
        .background(Nacre.smokeFillColor)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

private struct ShortcutCard: View {
    let group: ShortcutGroup

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: group.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(group.color.gradient))
                    .shadow(color: group.color.opacity(0.5), radius: 8)
                Text(group.title).font(Nacre.display(16))
            }
            .padding(.bottom, 2)
            ForEach(Array(group.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    Text(row.text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    KeyCap(text: row.keys, strong: true)
                }
            }
            if let note = group.note {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Color.white.opacity(0.055)))
        .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.03)],
                                                            startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}
