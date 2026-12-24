import AppIntents
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    @Environment(Stage.self) private var stage
    @Environment(Notebook.self) private var notebook
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Haptics.key) private var haptics = true
    @AppStorage("stageMinutes") private var minutes = 0
    @AppStorage(MacSync.key) private var syncs = true
    @AppStorage(TaskAlarms.key) private var reminds = true
    /// Notifications refusées dans les réglages d'iOS : l'interrupteur de l'app n'y peut rien.
    @State private var isMuted = false
    @Environment(\.openURL) private var openURL
    @Environment(Documents.self) private var documents
    @State private var picksFolder = false

    var body: some View {
        NavigationStack {
            Form {
                if stage.pairing != nil {
                    Section {
                        LabeledContent("Relié à", value: stage.macName ?? String(localized: "Mon Mac"))
                        if stage.link == .live, let host = stage.pairing?.host {
                            LabeledContent("Réseau", value: RemoteLink.isTailscale(host) ? "Tailscale" : String(localized: "Réseau local"))
                        }
                        Toggle("Carnet partagé en direct", isOn: $syncs).disabled(notebook.folder.isExternal)
                        Button("Oublier ce Mac", role: .destructive) { stage.forgetMac() }
                    } header: {
                        Text("Mac")
                    } footer: {
                        Text(notebook.folder.isExternal ? "Le dossier choisi se synchronise déjà tout seul."
                             : "Un post-it ou une tâche change d'un côté : l'autre suit aussitôt, par la liaison chiffrée. Un post-it supprimé ici part dans la Corbeille du Mac.")
                    }
                }
                AISettings()
                ListeningSettings(memory: .shared)
                ChatSettings()
                ShelfSettings()
                Section {
                    LabeledContent("Dossier") {
                        Text(notebook.folder.isExternal ? notebook.folder.root.lastPathComponent : String(localized: "Sur cet iPhone"))
                    }
                    Button("Choisir un dossier…") { picksFolder = true }
                    if notebook.folder.isExternal {
                        Button("Revenir au carnet de l'iPhone") { Task { await notebook.use(nil) } }
                    }
                } header: {
                    Text("Carnet")
                } footer: {
                    Text("Sans dossier choisi, le carnet reste sur l'iPhone et suit celui du Mac relié. Un dossier dans iCloud Drive se synchronise aussi loin du Mac.")
                }
                Section {
                    Label("« Dis Siri, note une idée dans Leurenn »", systemImage: "lightbulb")
                    ShortcutsLink().shortcutsLinkStyle(.darkOutline)
                } header: {
                    Text("Idées à la voix")
                } footer: {
                    Text("Siri demande votre idée et en fait un post-it, sans ouvrir l'app. Sur le bouton Action : app Réglages de l'iPhone › Bouton Action › Raccourci › Noter une idée. Leurenn est aussi dans le menu Partager des autres apps.")
                }
                Section {
                    Toggle("Rappeler une tâche à son heure", isOn: $reminds)
                    if reminds, isMuted {
                        Button("Autoriser les notifications…") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
                    }
                    Label("« Dis Siri, ajoute une tâche dans Leurenn »", systemImage: "checklist")
                } header: {
                    Text("Tâches")
                } footer: {
                    Text("Écrivez ou dites « Appeler Paul demain à 14h » : la date et l'heure sont comprises. Les rappels arrivent même loin du Mac. En scène et pendant une écoute, ils se rangent sans rien afficher.")
                }
                Section("Scène") {
                    Toggle("Vibrations", isOn: $haptics)
                    Picker("Minuteur de l'iPhone", selection: $minutes) {
                        Text("Chronomètre").tag(0)
                        ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                }
                if !documents.recents.isEmpty {
                    Section {
                        LabeledContent("Documents gardés", value: Int64(documents.recents.map(\.size).reduce(0, +)).formatted(.byteCount(style: .file)))
                        Button("Les retirer de l'iPhone", role: .destructive) { documents.forgetAll() }
                    } footer: {
                        Text("Les documents ouverts restent lisibles loin du Mac. Les originaux ne bougent pas.")
                    }
                }
                Section {
                    if let url = URL(string: "https://github.com/yannkermoal/leurenn") { Link("Leurenn pour Mac", destination: url) }
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Nacre.ink)
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: reminds) { Task { await TaskAlarms.shared.refresh(notebook, asks: true) } }
            .task { isMuted = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied }
            .onChange(of: syncs) { if syncs { Task { await MacSync.shared.run(notebook) } } }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
            .fileImporter(isPresented: $picksFolder, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { Task { await notebook.use(url) } }
            }
        }
    }
}

/// La clé Claude de l'iPhone, et qui répond.
private struct AISettings: View {
    @Environment(PhoneAI.self) private var ai
    @Environment(Stage.self) private var stage
    @State private var key = ""
    @State private var problem: String?
    @State private var isChecking = false
    @FocusState private var isTyping: Bool

    var body: some View {
        @Bindable var ai = ai
        Section {
            if ai.hasKey {
                LabeledContent("Clé API Claude") { Text("Enregistrée").foregroundStyle(.green) }
                Picker("Modèle", selection: $ai.model) {
                    ForEach(ClaudeWire.models) { model in
                        VStack(alignment: .leading) {
                            Text(model.name)
                            Text(model.note).font(.footnote).foregroundStyle(Nacre.secondary)
                        }
                        .tag(model.id)
                    }
                }
                .pickerStyle(.navigationLink)
                if stage.pairing != nil { Toggle("Répondre depuis l'iPhone", isOn: $ai.answersHere) }
                Button("Retirer la clé", role: .destructive) { ai.forgetKey() }
            } else {
                SecureField("Clé API Claude (sk-ant-…)", text: $key)
                    .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done).onSubmit(check).focused($isTyping)
                    .onChange(of: key) { problem = nil }
                Button(action: check) {
                    HStack {
                        Text("Vérifier et enregistrer")
                        if isChecking { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(key.isEmpty || isChecking)
                if let problem { Text(problem).font(.footnote).foregroundStyle(Nacre.amber) }
                if let url = URL(string: "https://platform.claude.com/settings/keys") { Link("Créer une clé dans la Console Claude", destination: url) }
            }
        } header: {
            Text("IA")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        guard ai.hasKey else {
            return String(localized: "Avec votre clé, l'iPhone répond sans le Mac, aux questions comme en écoute. Elle reste dans le trousseau de cet iPhone. Les réponses sont facturées par Anthropic sur votre compte API.")
        }
        return ai.answersHere || stage.pairing == nil
            ? String(localized: "L'iPhone cherche dans sa copie des bibliothèques, puis envoie à Claude la question et les passages utiles.")
            : String(localized: "Le Mac répond, avec l'IA réglée chez lui. S'il ne répond pas, l'iPhone prend le relais.")
    }

    private func check() {
        guard !key.isEmpty, !isChecking else { return }
        isChecking = true
        isTyping = false
        problem = nil
        Task {
            do {
                try await ai.use(key)
                key = ""
            } catch { problem = error.localizedDescription }
            isChecking = false
        }
    }
}

/// Ce que coûte une écoute, quand l'iPhone répond lui-même.
private struct ListeningSettings: View {
    @Environment(PhoneAI.self) private var ai
    @ObservedObject var memory: AnswerMemory

    var body: some View {
        if ai.hasKey {
            Section {
                ThriftChoices().pickerStyle(.navigationLink)
                if !memory.answers.isEmpty || memory.spared > 0 {
                    LabeledContent("Réponses en mémoire", value: memory.answers.count.formatted())
                    LabeledContent("Rédactions évitées", value: memory.spared.formatted())
                    Button("Vider la mémoire", role: .destructive) { memory.clear() }.disabled(memory.answers.isEmpty)
                }
            } header: {
                Text("Écoute")
            } footer: {
                Text("Mémoire : une question déjà posée retrouve sa réponse, même dite autrement. Au besoin, Haiku vérifie que c'est bien la même. Elle est oubliée si vos documents ont changé. Extraits : le passage s'affiche tel quel, l'IA ne rédige que si vous le demandez. La mémoire reste sur cet iPhone. Haiku suffit souvent pour l'écoute : c'est le plus rapide et de loin le moins cher.")
            }
        }
    }
}

/// Les discussions avec l'IA.
private struct ChatSettings: View {
    @Environment(Talks.self) private var talks
    @AppStorage(Talks.enabledKey) private var isOn = true
    @AppStorage(Talks.instructionsKey) private var instructions = ""
    @State private var asks = false

    var body: some View {
        Section {
            Toggle("Discuter avec l'IA", isOn: $isOn)
            if isOn {
                TextField("Vos consignes : « Je suis architecte, réponds court »", text: $instructions, axis: .vertical).lineLimit(1...6)
                if !talks.kept.isEmpty {
                    Button("Supprimer toutes les discussions…", role: .destructive) { asks = true }
                        .confirmationDialog("Supprimer toutes les discussions ?", isPresented: $asks, titleVisibility: .visible) {
                            Button("Tout supprimer", role: .destructive) { talks.deleteAll() }
                        } message: {
                            Text("Leurs images et leurs documents joints partent avec elles. C'est définitif.")
                        }
                }
            }
        } header: {
            Text("Discussions")
        } footer: {
            Text("Les discussions restent sur cet iPhone. À chaque message, la discussion et ses pièces jointes partent chez Anthropic, avec votre clé. Une recherche sur le Web coûte environ 1 centime de plus. Avec « Fichiers », Claude travaille sur une machine d'Anthropic, qui en garde le contenu jusqu'à 30 jours.")
        }
        .task { await talks.load() }
    }
}

/// La copie des bibliothèques du Mac.
private struct ShelfSettings: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Stage.self) private var stage
    @AppStorage(Shelf.key) private var keeps = true

    var body: some View {
        if stage.pairing != nil || !shelf.isEmpty {
            Section {
                Toggle("Les garder sur l'iPhone", isOn: $keeps)
                if let progress = shelf.progress {
                    ProgressView(value: progress) { Text("Copie en cours…").font(.subheadline) }
                }
                ForEach(shelf.held, id: \.library.id) { held in
                    LabeledContent(held.library.name) { Text("\(held.documents) documents") }
                }
                if !shelf.isEmpty { LabeledContent("Place occupée", value: shelf.size.formatted(.byteCount(style: .file))) }
            } header: {
                Text("Bibliothèques")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Le texte de vos documents est copié depuis le Mac, puis cherché ici, même hors ligne. Les originaux restent où ils sont, sur Google Drive par exemple.")
                    if let updated = shelf.updated, !shelf.isEmpty {
                        Text("Copie à jour \(updated.formatted(.relative(presentation: .named))).")
                    }
                }
            }
            .onChange(of: keeps) { Task { if keeps { await shelf.sync() } else { await shelf.forget() } } }
            .task { await shelf.load() }
        }
    }
}
