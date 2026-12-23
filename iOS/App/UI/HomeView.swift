import SwiftUI

/// Accueil : le Mac à piloter, puis les post-it.
struct HomeView: View {
    @Environment(Stage.self) private var stage
    @Environment(Notebook.self) private var notebook
    @State private var path: [String] = []
    @State private var showsSettings = false
    @State private var showsScanner = false
    @State private var search = ""

    private var notes: [Note] {
        search.isEmpty ? notebook.notes : notebook.notes.filter { $0.file.text.localizedStandardContains(search) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if search.isEmpty {
                        MacCard(scan: { showsScanner = true })
                        TodayCard().padding(.bottom, 16)
                    }
                    if !notebook.notes.isEmpty {
                        Text("Post-it").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(notes) { note in
                        NoteRow(note: note) { path.append(note.id) }
                    }
                    if notebook.pending > 0 {
                        Label("En cours de téléchargement : \(notebook.pending)", systemImage: "icloud.and.arrow.down")
                            .font(.footnote).foregroundStyle(Nacre.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                if notebook.notes.isEmpty { empty }
                if !search.isEmpty, notes.isEmpty { ContentUnavailableView.search(text: search) }
            }
            .background(Nacre.ink)
            .navigationTitle("Leurenn")
            .searchable(text: $search, prompt: "Chercher dans les post-it")
            .refreshable { await notebook.load() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Réglages", systemImage: "gearshape") { showsSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Nouveau post-it", systemImage: "square.and.pencil", action: add)
                }
            }
            .navigationDestination(for: String.self) { NoteView(id: $0) }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .fullScreenCover(isPresented: $showsScanner) { PairView() }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Aucun post-it", systemImage: "note.text")
        } description: {
            Text("Écrivez une idée, ou les diapos d'une présentation : une ligne « # Titre » ouvre chaque diapo.")
        } actions: {
            Button("Nouveau post-it", action: add).buttonStyle(.glass)
            Button("Essayer avec un exemple") { path.append(notebook.add(text: Example.deck).id) }
        }
        .padding(.top, 20)
    }

    private func add() { path.append(notebook.add().id) }
}

private struct NoteRow: View {
    @Environment(Stage.self) private var stage
    let note: Note
    let open: () -> Void

    var body: some View {
        let slides = note.slideCount
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 3).fill(PostItColor.paper(note.file["couleur"])).frame(width: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(note.headline).font(.body.weight(.semibold)).lineLimit(1)
                if !note.excerpt.isEmpty {
                    Text(note.excerpt).font(.subheadline).foregroundStyle(Nacre.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if slides > 1 {
                Button { stage.present(note.file.text) } label: {
                    Label("\(slides) diapos", systemImage: "play.fill")
                        .font(.footnote.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 12).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .background(Color.white.opacity(0.07), in: .capsule)
                .accessibilityLabel("Présenter « \(note.headline) » depuis l'iPhone")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 72)
        .card(radius: 20)
        .contentShape(.rect(cornerRadius: 20))
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Ouvrir", open)
    }
}

/// Le Mac : à relier, prêt, ou en pleine présentation.
struct MacCard: View {
    @Environment(Stage.self) private var stage
    let scan: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(stage.link == .live ? .white : Nacre.secondary).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(Nacre.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            action
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(active: stage.link == .live && stage.mac?.slideshow == true)
        .animation(.easeOut(duration: 0.2), value: stage.link)
    }

    private var icon: String {
        switch stage.link {
        case .none, .expired: "qrcode.viewfinder"
        case .lost: "wifi.exclamationmark"
        case .connecting, .live: "laptopcomputer"
        }
    }

    private var title: String { stage.link == .none ? String(localized: "Relier votre Mac") : stage.macName ?? String(localized: "Mon Mac") }

    private var detail: String {
        switch stage.link {
        case .none: String(localized: "Sur le Mac, ouvrez Leurenn et choisissez « Télécommande sur iPhone », puis scannez le QR code.")
        case .connecting: String(localized: "Connexion…")
        case .live:
            if let page = stage.page, stage.source != .phone {
                String(localized: "Diapo \(page.index) sur \(page.count) · \(page.title)")
            } else {
                String(localized: "Prêt. Keynote, PowerPoint et PDF se pilotent aussi.")
            }
        case .lost: String(localized: "Pas de réponse. Le Mac est-il allumé, sur le même Wi-Fi ou sur Tailscale, avec la télécommande ouverte ?")
        case .expired: String(localized: "La télécommande a été relancée sur le Mac : son QR code a changé.")
        }
    }

    @ViewBuilder private var action: some View {
        switch stage.link {
        case .none, .expired:
            wide("Scanner le QR code", action: scan)
        case .connecting:
            EmptyView()
        case .live:
            wide("Prendre la main") { stage.takeMac() }
        case .lost:
            HStack(spacing: 10) {
                Button { stage.retry() } label: { Text("Réessayer").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.glass)
                Button(action: scan) { Text("Scanner de nouveau").frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.glass)
            }
        }
    }

    private func wide(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.plain)
        .background(.white, in: .capsule)
    }
}

/// Un premier diaporama pour essayer l'app sans rien préparer.
enum Example {
    static var deck: String {
        String(localized: "example.deck", defaultValue: """
        # Ma première présentation
        Note : cette ligne n'apparaît que sur votre iPhone.

        ## Une idée par diapo
        - Une ligne « ## Titre » ouvre une diapo
        - Chaque tiret devient une puce
        Note : regardez la salle, pas l'écran.

        ## Sur grand écran
        - AirPlay ou un câble suffisent
        - Vos notes restent dans la main

        ## Merci
        Note : gardez cinq minutes pour les questions.
        """)
    }
}
