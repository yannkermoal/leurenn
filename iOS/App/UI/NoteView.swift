import SwiftUI

/// Un post-it, sur son papier.
struct NoteView: View {
    @Environment(Stage.self) private var stage
    @Environment(Notebook.self) private var notebook
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isWriting: Bool
    @State private var asksDelete = false
    let id: String

    private var note: Note? { notebook.note(id) }

    var body: some View {
        let paper = PostItColor.paper(note?.file["couleur"])
        TextEditor(text: Binding { note?.file.text ?? "" } set: { notebook.edit(id, text: $0) })
            .font(.body)
            .foregroundStyle(.black.opacity(0.85))
            .tint(.black)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 16)
            .focused($isWriting)
            .background(paper.ignoresSafeArea())
            .environment(\.colorScheme, .light)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.light, for: .navigationBar)
            .safeAreaInset(edge: .bottom, spacing: 0) { tasks }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        ForEach(PostItFile.colorKeys, id: \.self) { key in
                            Toggle(PostItColor.name(key), isOn: Binding { (note?.file["couleur"] ?? "jaune") == key } set: { _ in notebook.paint(id, color: key) })
                        }
                    } label: {
                        Label("Couleur", systemImage: "paintpalette")
                    }
                    Button("Supprimer", systemImage: "trash") { asksDelete = true }
                        .confirmationDialog("Supprimer ce post-it ?", isPresented: $asksDelete, titleVisibility: .visible) {
                            Button("Supprimer", role: .destructive) {
                                dismiss()
                                Task { await notebook.delete(id) }
                            }
                        } message: {
                            Text("Il disparaît aussi des autres appareils qui partagent ce dossier.")
                        }
                    if (note?.slideCount ?? 0) > 1 {
                        Button("Présenter", systemImage: "play.fill") {
                            isWriting = false
                            stage.present(note?.file.text ?? "")
                        }
                    }
                }
                ToolbarItem(placement: .keyboard) {
                    HStack {
                        Spacer()
                        Button("Terminé") { isWriting = false }.fontWeight(.semibold)
                    }
                }
            }
            .onAppear {
                notebook.openNote = id
                if note?.file.text.isEmpty == true { isWriting = true }
            }
            .onDisappear {
                if notebook.openNote == id { notebook.openNote = nil }
                Task { await notebook.close(id) }
            }
    }

    /// Les cases à cocher du post-it qui manquent à la liste de tâches.
    @ViewBuilder private var tasks: some View {
        let missing = notebook.missing(from: note?.file.text ?? "")
        if !missing.isEmpty {
            Button { Task { await notebook.addTask(missing.joined(separator: "\n")) } } label: {
                Label(missing.count == 1 ? "Ajouter 1 case à mes tâches" : "Ajouter \(missing.count) cases à mes tâches", systemImage: "checklist")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.black.opacity(0.8))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(.black.opacity(0.08), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16).padding(.bottom, 10)
        }
    }
}
