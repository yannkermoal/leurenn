import SwiftUI

/// Vos bibliothèques, à parcourir et à lire.
struct DocumentsView: View {
    @Environment(Stage.self) private var stage
    @Environment(Vault.self) private var vault
    @Environment(Documents.self) private var documents
    @State private var search = ""
    @State private var showsScanner = false

    /// Un dossier d'une bibliothèque.
    struct Place: Hashable {
        var library: VaultLibrary
        var path = ""
        var name: String { path.isEmpty ? library.name : (path as NSString).lastPathComponent }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if search.isEmpty {
                        ForEach(vault.libraries) { library in
                            NavigationLink(value: Place(library: library)) { row("books.vertical", library.name) }
                        }
                        if !documents.recents.isEmpty {
                            Text("Récents").font(.title3.weight(.semibold)).padding(.top, 18).accessibilityAddTraits(.isHeader)
                            ForEach(documents.recents.prefix(20)) { kept in
                                NavigationLink(value: kept.file) { FileRow(file: kept.file, showsFolder: true) }
                                    .contextMenu {
                                        Button("Retirer de l'iPhone", systemImage: "trash", role: .destructive) { documents.forget(kept.file) }.tint(.red)
                                    }
                            }
                            Text("Lisibles même loin du Mac, avec leur mise en page.").font(.footnote).foregroundStyle(Nacre.secondary)
                        }
                    } else {
                        SearchResults(text: search, library: nil)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20).padding(.vertical, 12)
                if search.isEmpty, vault.libraries.isEmpty { empty }
            }
            .background(Nacre.ink)
            .navigationTitle("Documents")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Chercher dans vos documents")
            .navigationDestination(for: Place.self) { FolderView(place: $0) }
            .navigationDestination(for: VaultFile.self) { DocumentView(file: $0) }
            .refreshable { await vault.loadLibraries() }
        }
        .fullScreenCover(isPresented: $showsScanner) { PairView() }
        .task(id: stage.link) { if stage.link == .live { await vault.loadLibraries() } }
    }

    private func row(_ icon: String, _ name: String) -> some View { FolderRow(icon: icon, name: name) }

    private var empty: some View {
        ContentUnavailableView {
            Label("Vos bibliothèques, dans la poche", systemImage: "books.vertical")
        } description: {
            Text(stage.pairing == nil ? "Reliez votre Mac pour lire ici les notes et les documents de ses bibliothèques."
                 : "Sur le Mac, ajoutez un dossier dans Réglages › Bibliothèques : il apparaîtra ici.")
        } actions: {
            if stage.pairing == nil { Button("Relier votre Mac") { showsScanner = true }.buttonStyle(.glass) }
        }
        .padding(.top, 40)
    }
}

private struct FolderRow: View {
    let icon: String
    let name: String
    var count: Int?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Nacre.glow).frame(width: 30)
            Text(name).font(.body.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let count { Text("\(count)").font(.subheadline).monospacedDigit().foregroundStyle(Nacre.secondary) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Nacre.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 60).card(radius: 20).contentShape(.rect(cornerRadius: 20))
    }
}

private struct FileRow: View {
    let file: VaultFile
    var showsFolder = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Nacre.secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name).font(.body.weight(.medium)).lineLimit(2)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Nacre.secondary).lineLimit(1) }
                if let excerpt = file.excerpt { Text(MarkdownText.plain(excerpt)).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(3) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 60).card(radius: 20).contentShape(.rect(cornerRadius: 20))
    }

    private var icon: String {
        switch file.kind {
        case .pdf: "doc.richtext"
        case .image: "photo"
        case .text: "doc.text"
        }
    }

    private var detail: String {
        [showsFolder && !file.folder.isEmpty ? file.folder.replacingOccurrences(of: "/", with: " › ") : nil,
         file.page.map { String(localized: "page \($0)") },
         showsFolder ? nil : file.date?.formatted(date: .abbreviated, time: .omitted)]
            .compactMap(\.self).joined(separator: " · ")
    }
}

/// Un dossier : ses sous-dossiers, puis ses documents.
private struct FolderView: View {
    @Environment(Documents.self) private var documents
    let place: DocumentsView.Place
    @State private var folder: VaultFolder?
    @State private var problem: String?
    @State private var search = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !search.isEmpty {
                    SearchResults(text: search, library: place.library.id)
                } else if let folder {
                    ForEach(folder.folders) { child in
                        NavigationLink(value: DocumentsView.Place(library: place.library, path: place.path.isEmpty ? child.name : place.path + "/" + child.name)) {
                            FolderRow(icon: "folder", name: child.name, count: child.count)
                        }
                    }
                    ForEach(folder.files) { file in NavigationLink(value: file) { FileRow(file: file) } }
                    if folder.isEmpty { Text("Aucun document ici.").foregroundStyle(Nacre.secondary).padding(.top, 20) }
                } else if let problem {
                    ContentUnavailableView {
                        Label("Dossier indisponible", systemImage: "wifi.exclamationmark")
                    } description: { Text(problem) } actions: {
                        Button("Réessayer") { Task { await load() } }.buttonStyle(.glass)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Nacre.ink)
        .navigationTitle(place.name)
        .navigationBarTitleDisplayMode(place.path.isEmpty ? .large : .inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Chercher dans \(place.library.name)"))
        .task { if folder == nil { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        problem = nil
        do { folder = try await documents.folder(place.path, in: place.library.id) } catch {
            if folder == nil, !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

/// Les documents qui parlent de `text`.
private struct SearchResults: View {
    @Environment(Documents.self) private var documents
    let text: String
    let library: UUID?
    @State private var found: [VaultFile]?
    @State private var problem: String?

    var body: some View {
        Group {
            if let found {
                ForEach(found) { file in NavigationLink(value: file) { FileRow(file: file, showsFolder: true) } }
                if found.isEmpty { ContentUnavailableView.search(text: text) }
            } else if let problem {
                Text(problem).font(.subheadline).foregroundStyle(Nacre.amber)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .task(id: text) {
            // Le temps de finir le mot.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                found = try await documents.search(text, in: library)
                problem = nil
            } catch { if !Task.isCancelled { found = nil; problem = error.localizedDescription } }
        }
    }
}
