import SwiftUI

/// Un projet : ses discussions, et de quoi en commencer une avec ses consignes et ses documents.
struct ProjectView: View {
    @Environment(Talks.self) private var talks
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    let open: (UUID) -> Void
    @State private var edited: ChatProject?
    @State private var renaming: ChatTalk?
    @State private var talksAloud = false

    var body: some View {
        let project = talks.project(id), list = talks.talks(in: id)
        List {
            if let project, !project.instructions.isEmpty {
                Button { edited = project } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Consignes").font(.footnote.weight(.semibold)).foregroundStyle(Nacre.secondary)
                        Text(project.instructions).font(.subheadline).lineLimit(4).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16).card(radius: 20).contentShape(.rect(cornerRadius: 20))
                }
                .buttonStyle(.plain).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(list) { talk in TalkButton(talk: talk, renaming: $renaming) { open(talk.id) } }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Nacre.ink)
        .overlay {
            if list.isEmpty, project?.instructions.isEmpty != false {
                ContentUnavailableView("Aucune discussion dans ce projet", systemImage: "folder", description: Text("Écrivez ci-dessous : la discussion suivra les consignes du projet et consultera ses documents."))
            }
        }
        .navigationTitle(project?.name ?? "").navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Modifier le projet", systemImage: "slider.horizontal.3") { edited = project } } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatComposer(draft: talks.draft(for: id), send: send, talk: { talksAloud = true })
        }
        .fullScreenCover(isPresented: $talksAloud) { VoiceView(id: nil, options: talks.draft(for: id).options, project: id) { if let made = $0 { open(made) } } }
        .sheet(item: $edited) { ProjectEditor(project: $0) }
        .renaming($renaming)
        .onChange(of: project == nil) { if project == nil { dismiss() } }
    }

    private func send() {
        let draft = talks.draft(for: id)
        guard let made = talks.send(draft.text, uploads: draft.uploads, options: draft.options, project: id) else { return }
        draft.clear()
        open(made)
    }
}

struct ProjectEditor: View {
    @Environment(Talks.self) private var talks
    @Environment(Shelf.self) private var shelf
    @Environment(\.dismiss) private var dismiss
    @State var project: ChatProject
    @State private var asks = false
    @FocusState private var isNaming: Bool

    var body: some View {
        let isNew = talks.project(project.id) == nil
        NavigationStack {
            Form {
                Section { TextField("Nom du projet", text: $project.name).focused($isNaming) }
                Section {
                    TextField("« Le client s'appelle Durand. Réponds avec des phrases courtes. »", text: $project.instructions, axis: .vertical).lineLimit(4...12)
                } header: { Text("Consignes") } footer: { Text("L'IA les suit dans toutes les discussions du projet.") }
                if !shelf.isEmpty {
                    Section {
                        Picker("Documents", selection: $project.library) {
                            Text("Aucun document").tag(String?.none)
                            Text("Toutes les bibliothèques").tag(String?.some("all"))
                            ForEach(shelf.libraries) { Text($0.name).tag(String?.some($0.id.uuidString)) }
                        }
                    } footer: { Text("À chaque message, les passages utiles de ces documents partent avec la question.") }
                }
                if !isNew {
                    Section {
                        Button("Supprimer le projet…", role: .destructive) { asks = true }
                            .confirmationDialog("Supprimer ce projet ?", isPresented: $asks, titleVisibility: .visible) {
                                Button("Supprimer le projet", role: .destructive) {
                                    talks.delete(project)
                                    dismiss()
                                }
                            } message: { Text("Ses discussions restent dans l'historique.") }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Nacre.ink)
            .navigationTitle(isNew ? "Nouveau projet" : "Modifier le projet").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Créer" : "Enregistrer") {
                        project.name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        project.instructions = project.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
                        talks.save(project)
                        dismiss()
                    }
                    .disabled(project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { if isNew { isNaming = true } }
        }
    }
}

/// Range une discussion dans un projet.
struct ProjectPicker: View {
    @Environment(Talks.self) private var talks
    let talk: ChatTalk

    var body: some View {
        if !talks.projects.isEmpty {
            Picker("Projet", systemImage: "folder", selection: Binding { talks.talk(talk.id)?.project } set: { talks.move(talk.id, to: $0) }) {
                Text("Aucun projet").tag(UUID?.none)
                ForEach(talks.projects) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            .pickerStyle(.menu)
        }
    }
}

/// Une discussion dans une liste, avec ses gestes.
struct TalkButton: View {
    @Environment(Talks.self) private var talks
    let talk: ChatTalk
    @Binding var renaming: ChatTalk?
    let open: () -> Void

    var body: some View {
        Button(action: open) { TalkRow(talk: talk) }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(.white.opacity(0.08))
            .swipeActions(edge: .leading) { pin.tint(Nacre.glow) }
            .swipeActions { Button("Supprimer", systemImage: "trash", role: .destructive) { talks.delete(talk.id) }.tint(.red) }
            .contextMenu {
                pin
                Button("Renommer", systemImage: "pencil") { renaming = talk }
                ProjectPicker(talk: talk)
                ShareLink(item: TalkFile(talk: talk), preview: TalkFile.preview(talk))
                Button("Supprimer", systemImage: "trash", role: .destructive) { talks.delete(talk.id) }.tint(.red)
            }
    }

    private var pin: some View {
        Button(talk.pinned ? "Désépingler" : "Épingler", systemImage: talk.pinned ? "pin.slash" : "pin") { talks.togglePin(talk.id) }
    }
}
