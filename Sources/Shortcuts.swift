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
            w.title = String(localized: "Raccourcis de Touch Present")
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
        AppFront.show(window)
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
            ShortcutGroup(title: String(localized: "Partout"), icon: "globe", color: brandColor, rows: [
                (LauncherController.shared.shortcutTitle, String(localized: "Lanceur : apps, commandes, calculs, fichiers")),
                ("⌃⌥V", String(localized: "Historique du presse-papiers")),
                ("⌃⌥B", String(localized: "Afficher ou masquer le dock")),
                ("⌃⌥D", String(localized: "Dessiner sur l'écran")),
                ("⌃⌥X", String(localized: "Effacer les dessins")),
                ("⌃⌥K", String(localized: "Afficher les touches")),
                ("⌃⌥C", String(localized: "Mettre en valeur le curseur")),
                ("⌃⌥S", String(localized: "Projecteur")),
                ("⌃⌥L", String(localized: "Loupe")),
                ("⌃⌥R", String(localized: "Capturer une zone")),
                ("⌃⌥P", String(localized: "Capturer l'écran")),
                ("⌃⌥T", String(localized: "Minuteur")),
                ("⌃⌥E", String(localized: "Prompteur (invisible au partage d'écran)")),
                ("⌃⌥G", String(localized: "Mode Démo : préparer l'écran, puis revenir")),
                ("⌃⌥← → ↑ ↓", String(localized: "Ranger la fenêtre active sur une moitié de l'écran")),
                ("⌃⌥↩ · ⌃⌥⌫", String(localized: "Fenêtre en plein écran · taille d'avant")),
                ("⌃⌥N", String(localized: "Nouveau post-it")),
                ("⌃⌥O", String(localized: "Tâches")),
                ("⌃⌥F", String(localized: "Session de concentration")),
                ("⌃⌥J", String(localized: "Ma journée : temps et score")),
                ("⌃⌥M", String(localized: "Enregistrer une réunion")),
            ], note: String(localized: "Les touches ne s'affichent jamais dans les champs de mot de passe ni dans les apps ignorées.")),
            ShortcutGroup(title: String(localized: "Dictée"), icon: "waveform", color: .purple, rows: [
                (DictationShortcut.current.title, String(localized: "Maintenir et parler, relâcher : le texte est collé")),
                (DictationShortcut.current.title, String(localized: "Appui bref : mains libres, nouvel appui pour coller")),
                (String(localized: "Échap"), String(localized: "Annuler")),
            ], note: String(localized: "Le raccourci se change dans Réglages › Dictée.")),
            ShortcutGroup(title: String(localized: "Lanceur"), icon: "magnifyingglass", color: .pink, rows: [
                ("↑ ↓", String(localized: "Choisir")),
                ("↩", String(localized: "Ouvrir, lancer ou copier le calcul")),
                ("⌘↩", String(localized: "Afficher dans le Finder")),
                ("⇧↩", String(localized: "Coller le résultat d'un calcul")),
                ("⌘1–9", String(localized: "Ouvrir directement")),
                ("⌘,", String(localized: "Réglages du lanceur")),
                (String(localized: "Échap"), String(localized: "Effacer, puis fermer")),
                (">", String(localized: "Terminal : exécuter une commande")),
                ("?", String(localized: "Chercher dans mes bibliothèques")),
                (String(localized: "Capture"), String(localized: "Bouton du lanceur : montrer une zone de l'écran à l'IA (↩ ou ⌘1–4)")),
            ]),
            ShortcutGroup(title: String(localized: "Bibliothèques"), icon: "books.vertical", color: .green, rows: [
                ("?", String(localized: "Chercher dans toutes les bibliothèques")),
                (String(localized: "mot-clé ␣"), String(localized: "Chercher dans une seule")),
                ("⇥", String(localized: "Réponse avec sources, par Claude ou un modèle local (si activé)")),
                ("↩", String(localized: "Ouvrir la source à la page")),
                ("⇧↩", String(localized: "Copier le passage")),
                ("⌘↩", String(localized: "Afficher dans le Finder")),
                ("⌘1–9", String(localized: "Ouvrir directement")),
            ], note: String(localized: "Ajoutez vos dossiers dans Réglages › Bibliothèques. Réponses rédigées et recherche par le sens, en local ou en ligne : Réglages › IA.")),
            ShortcutGroup(title: String(localized: "Terminal du lanceur"), icon: "terminal", color: .green, rows: [
                ("↩", String(localized: "Exécuter dans zsh")),
                ("↑ ↓", String(localized: "Commandes précédentes")),
                ("⌘↩", String(localized: "Ouvrir dans l'app Terminal")),
                ("⌃C", String(localized: "Arrêter la commande")),
                ("⌘K", String(localized: "Effacer la sortie")),
                ("⌫", String(localized: "Revenir au lanceur (ligne vide)")),
            ], note: String(localized: "Le dossier courant (cd) et l'historique sont gardés. vim, top, ssh, sudo… s'ouvrent dans l'app Terminal.")),
            ShortcutGroup(title: String(localized: "Presse-papiers"), icon: "doc.on.clipboard", color: .orange, rows: [
                ("↩", String(localized: "Coller")),
                ("⌘↩", String(localized: "Copier")),
                ("⌘P", String(localized: "Épingler")),
                ("⌘⌫", String(localized: "Supprimer")),
                ("⌫", String(localized: "Revenir au lanceur (recherche vide)")),
            ]),
            ShortcutGroup(title: String(localized: "Pendant le dessin"), icon: "pencil", color: .indigo, rows: [
                ("P", String(localized: "Crayon")), ("S", String(localized: "Surligneur")), ("A", String(localized: "Laser")), ("T", String(localized: "Texte")),
                ("H", String(localized: "Flouter")), ("X", String(localized: "Gomme")), ("M", String(localized: "Déplacer")),
                ("1–5", String(localized: "Couleurs")),
                ("V", String(localized: "Remplir les formes")),
                ("W", String(localized: "Tableau blanc")), ("K", String(localized: "Tableau noir")),
                ("⇧", String(localized: "Forme régulière, trait à 45°")),
                ("⌘Z", String(localized: "Annuler le dernier trait", defaultValue: "Annuler")), ("⌫", String(localized: "Tout effacer")),
                ("⌘⇧S", String(localized: "Capturer une zone")), ("⌘S", String(localized: "Capturer l'écran")),
                (String(localized: "Échap"), String(localized: "Terminer")),
            ], note: String(localized: "Molette ou deux doigts : faire défiler la page sous le dessin.")),
            ShortcutGroup(title: String(localized: "Formes"), icon: "square.on.circle", color: .teal, rows: [
                ("F", String(localized: "Flèche")), ("D", String(localized: "Double flèche")), ("L", String(localized: "Ligne")), ("R", String(localized: "Rectangle")),
                ("C", String(localized: "Cercle")), ("G", String(localized: "Triangle")), ("E", String(localized: "Étoile")), ("B", String(localized: "Bulle")), ("N", String(localized: "Pastille numérotée")),
            ]),
            ShortcutGroup(title: String(localized: "Capture d'une zone"), icon: "viewfinder", color: .blue, rows: [
                (String(localized: "Glisser"), String(localized: "Choisir la zone")),
                ("⇧", String(localized: "Zone carrée")),
                (String(localized: "Double-clic"), String(localized: "Annoter (ou E)")),
                ("↩", String(localized: "Terminer l'annotation et copier")),
                ("⌘C", String(localized: "Copier")),
                ("⌘S", String(localized: "Enregistrer")),
                (String(localized: "Clic droit"), String(localized: "Copier le texte de l'image")),
                (String(localized: "Échap"), String(localized: "Fermer")),
            ], note: String(localized: "La capture est copiée et reste épinglée à l'écran ; glissez-la pour la déplacer.")),
            ShortcutGroup(title: String(localized: "Post-it"), icon: "note.text", color: .yellow, rows: [
                (String(localized: "Double-clic"), String(localized: "Réduire ou déplier (sur la barre du haut)")),
                (String(localized: "⌥ glisser"), String(localized: "Détacher de sa pile")),
                (String(localized: "⌘ glisser"), String(localized: "Déplacer sans aimant")),
            ], note: String(localized: "Fichiers Markdown sauvegardés dans \(NotesStorage.displayPath).")),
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
