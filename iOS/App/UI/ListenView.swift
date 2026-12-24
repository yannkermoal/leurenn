import SwiftUI

/// Le mode écoute : chaque question entendue, et une réponse à dire.
struct ListenView: View {
    @Environment(Stage.self) private var stage
    @Environment(Listening.self) private var listening
    @Environment(Vault.self) private var vault
    @Environment(PhoneAI.self) private var ai
    @State private var showsScanner = false
    @AppStorage(AnswerThrift.key) private var thrift = AnswerThrift.off.rawValue

    var body: some View {
        @Bindable var listening = listening
        NavigationStack {
            Group {
                if listening.suggestions.isEmpty { idle } else { list }
            }
            .background(Nacre.ink)
            .navigationTitle("Écoute")
            .navigationDestination(for: VaultFile.self) { DocumentView(file: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Réglages de l'écoute", systemImage: "slider.horizontal.3") {
                        ListeningOptions()
                        Divider()
                        Button("Effacer les réponses", systemImage: "trash", role: .destructive) { listening.clear() }.tint(.red)
                            .disabled(listening.suggestions.isEmpty)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if stage.pairing != nil || ai.hasKey { ListeningBar() } }
        }
        .fullScreenCover(isPresented: $showsScanner) { PairView() }
        .task(id: stage.link) { if stage.link == .live { await vault.loadLibraries() } }
    }

    private var idle: some View {
        ScrollView {
            VStack(spacing: 14) {
                ListeningPulse(isOn: listening.state == .on).frame(width: 132, height: 132).padding(.top, 36)
                Text(listening.isOn ? "En attente d'une question" : "Une réponse à chaque question")
                    .font(.title2.weight(.bold)).multilineTextAlignment(.center)
                Text(listening.isOn ? (listening.place == .watch ? "Votre montre écoute. La réponse s'affichera ici et à votre poignet, à vous de la dire."
                                       : listening.place == .phone ? "Posez l'iPhone près de la personne qui parle. La réponse s'affichera ici, à vous de la dire."
                                       : "Le Mac écoute. La réponse s'affichera ici et sur son écran, à vous de la dire.")
                     : "En réunion ou devant votre public, Leurenn repère les questions et vous souffle quoi répondre, d'après vos bibliothèques.")
                    .foregroundStyle(Nacre.secondary).multilineTextAlignment(.center)
                if stage.pairing == nil, !ai.hasKey {
                    Button("Relier votre Mac") { showsScanner = true }.buttonStyle(.glass).padding(.top, 6)
                } else if stage.pairing != nil, !listening.isOn {
                    ListeningPlace().padding(.top, 10)
                }
                Text(ai.hasKey && listening.place != .mac && thrift != AnswerThrift.off.rawValue
                     ? "La conversation n'est pas enregistrée : seules les réponses appuyées sur vos documents restent en mémoire sur l'iPhone. La question, les dernières phrases et quelques passages partent à Claude, avec votre clé, quand il doit rédiger. Prévenez les personnes présentes."
                     : ai.hasKey && listening.place != .mac
                     ? "Rien n'est enregistré. La parole devient du texte sur l'iPhone ; seules la question, les dernières phrases et quelques passages de vos documents partent à Claude, avec votre clé. Prévenez les personnes présentes."
                     : "Rien n'est enregistré. La parole devient du texte sur l'appareil qui écoute ; seules la question et les dernières phrases partent à l'IA réglée sur votre Mac. Prévenez les personnes présentes.")
                    .font(.footnote).foregroundStyle(Nacre.secondary).multilineTextAlignment(.center).padding(.top, 10)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(listening.suggestions.reversed()) { suggestion in
                    SuggestionCard(suggestion: suggestion, isLatest: suggestion.id == listening.latest?.id)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .animation(.easeOut(duration: 0.25), value: listening.suggestions.map(\.id))
        }
    }
}

/// Qui écoute : l'iPhone ou le Mac.
private struct ListeningPlace: View {
    @Environment(Listening.self) private var listening

    var body: some View {
        VStack(spacing: 8) {
            Picker("Qui écoute", selection: Binding { listening.place } set: { listening.choose($0) }) {
                Text("Cet iPhone").tag(Listening.Place.phone)
                Text("Le Mac").tag(Listening.Place.mac)
            }
            .pickerStyle(.segmented)
            Text(listening.place == .phone ? "Le micro de l'iPhone, pour une salle ou une réunion."
                 : "Le micro du Mac, ou le son d'une visio : à choisir dans la fenêtre Écoute du Mac.")
                .font(.footnote).foregroundStyle(Nacre.secondary).multilineTextAlignment(.center)
        }
    }
}

private struct ListeningOptions: View {
    @Environment(Listening.self) private var listening
    @Environment(Vault.self) private var vault
    @Environment(PhoneAI.self) private var ai

    var body: some View {
        @Bindable var listening = listening
        if listening.place != .mac {
            Toggle("Répondre dès qu'une question est entendue", isOn: $listening.automatic)
            if vault.libraries.count > 1 {
                Picker("Chercher dans", selection: $listening.library) {
                    Text("Toutes les bibliothèques").tag(VaultLibrary?.none)
                    ForEach(vault.libraries) { Text($0.name).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
            }
            if ai.hasKey { ThriftChoices().pickerStyle(.menu) }
        }
    }
}

/// Quand l'IA rédige pendant une écoute, et avec quel modèle.
struct ThriftChoices: View {
    @AppStorage(AnswerThrift.key) private var thrift = AnswerThrift.off.rawValue
    @AppStorage(ListeningModel.key) private var model = ""

    var body: some View {
        Picker("Économiser l'IA", selection: $thrift) {
            ForEach(AnswerThrift.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
        Picker("Modèle de l'écoute", selection: $model) {
            Text("Le même que pour les autres réponses").tag("")
            ForEach(ClaudeWire.models) { model in
                VStack(alignment: .leading) {
                    Text(model.name)
                    Text(model.note).font(.footnote).foregroundStyle(Nacre.secondary)
                }
                .tag(model.id)
            }
        }
    }
}

/// En bas de l'écran : ce qui est entendu, écouter ou arrêter, et « répondre maintenant ».
private struct ListeningBar: View {
    @Environment(Listening.self) private var listening

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let problem = listening.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Nacre.amber)
            } else if listening.isOn {
                Text(status).font(.footnote).foregroundStyle(Nacre.secondary).lineLimit(1).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button { listening.isOn ? listening.stop() : listening.start() } label: {
                    Label(listening.isOn ? "Arrêter" : "Écouter", systemImage: listening.isOn ? "stop.fill" : "ear")
                        .font(.headline).foregroundStyle(listening.isOn ? .white : .black)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(listening.isOn ? Color.white.opacity(0.14) : .white, in: .capsule)
                }
                .buttonStyle(PressStyle())
                if listening.isOn {
                    Button { listening.answerNow() } label: {
                        Text("Répondre maintenant").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                            .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, minHeight: 48).background(.white.opacity(listening.words.isEmpty ? 0.3 : 1), in: .capsule)
                    }
                    .buttonStyle(PressStyle())
                    .disabled(listening.words.isEmpty)
                    .accessibilityHint("Répond à ce qui vient d'être dit, même sans question repérée")
                }
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    private var status: String {
        if listening.isDownloading { return String(localized: "iOS télécharge le modèle de votre langue…") }
        if listening.state == .starting { return String(localized: "Démarrage…") }
        return listening.words.isEmpty ? String(localized: "À l'écoute…") : "… " + listening.words
    }
}

/// Trois cercles qui respirent pendant l'écoute.
struct ListeningPulse: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isOn || reduceMotion)) { context in
            let t = isOn && !reduceMotion ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600) : 0
            ZStack {
                ForEach(0..<3) { ring in
                    Circle().strokeBorder(AngularGradient(colors: Nacre.spectrumColors, center: .center, angle: .degrees(t * 40)), lineWidth: 1)
                        .opacity(isOn ? 0.75 - Double(ring) * 0.22 : 0.22 - Double(ring) * 0.06)
                        .scaleEffect(0.56 + Double(ring) * 0.2 + (isOn ? 0.03 * sin(t * 2.2 - Double(ring)) : 0))
                }
                Image(systemName: "ear").font(.system(size: 34, weight: .medium)).foregroundStyle(isOn ? .white : Nacre.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Une question entendue et sa réponse. `isCompact` : sur scène, l'essentiel seulement.
struct SuggestionCard: View {
    @Environment(Listening.self) private var listening
    @Environment(Notebook.self) private var notebook
    let suggestion: Suggestion
    var isLatest = false
    var isCompact = false
    @State private var isKept = false

    private static let violet = Color(red: 0.78, green: 0.72, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(suggestion.question.isEmpty ? String(localized: "Ce qui vient d'être dit") : suggestion.question)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Self.violet).lineLimit(isCompact ? 2 : nil)
                Spacer(minLength: 0)
                if isCompact {
                    Button("Masquer", systemImage: "xmark") { listening.hide() }
                        .labelStyle(.iconOnly).font(.footnote.weight(.semibold)).foregroundStyle(Nacre.secondary)
                        .frame(width: 34, height: 28).contentShape(.rect)
                } else {
                    Text(suggestion.date, style: .time).font(.caption).monospacedDigit().foregroundStyle(Nacre.secondary)
                }
            }
            if !suggestion.answer.isEmpty {
                if isCompact {
                    ScrollView { answer }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 150).fixedSize(horizontal: false, vertical: true)
                } else { answer.textSelection(.enabled) }
            }
            detail
        }
        .buttonStyle(.plain)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(active: isLatest && suggestion.state != .failed, radius: 22)
        .contextMenu {
            if !suggestion.answer.isEmpty { ShareLink(item: suggestion.question + "\n\n" + suggestion.answer) }
            Button("Retirer", systemImage: "trash", role: .destructive) { listening.dismiss(suggestion.id) }.tint(.red)
        }
    }

    private var answer: some View {
        Text(suggestion.answer).font(isLatest ? .title3.weight(.semibold) : .body).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var detail: some View {
        switch suggestion.state {
        case .heard:
            Button("Proposer une réponse") { listening.answer(suggestion.id) }.buttonStyle(.glass)
        case .searching, .writing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(suggestion.state == .searching ? "Recherche dans vos bibliothèques…" : "Rédaction de la réponse…")
                    .font(.subheadline).foregroundStyle(Nacre.secondary)
            }
        case .done, .failed, .dismissed:
            if let message = suggestion.message {
                Text(message).font(.subheadline).foregroundStyle(suggestion.state == .failed ? Nacre.amber : Nacre.secondary)
            }
            origin
            if !isCompact, suggestion.state == .failed || suggestion.prepared || suggestion.saved != nil || (!suggestion.answer.isEmpty && (isLatest || isKept)) { actions }
        }
    }

    @ViewBuilder private var origin: some View {
        if suggestion.prepared {
            tag("Préparée dans le prompteur", "checkmark.seal", .green)
        } else if suggestion.answer.isEmpty {
            ForEach(suggestion.sources) { source in
                VStack(alignment: .leading, spacing: 4) {
                    place(source)
                    Text(MarkdownText.plain(source.text)).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(isCompact ? 2 : 4)
                }
            }
        } else if let source = suggestion.sources.first {
            place(source)
        } else if suggestion.state == .done {
            tag("Réponse de l'IA, sans document à l'appui", "sparkles", Nacre.amber)
        }
    }

    @ViewBuilder private func place(_ source: VaultAnswer.Source) -> some View {
        // Sur scène, pas de lien : un appui de trop masquerait les notes.
        if let file = source.file, !isCompact {
            NavigationLink(value: file) {
                HStack(spacing: 6) {
                    Label(source.place, systemImage: "doc.text").lineLimit(1)
                    Image(systemName: "chevron.right").imageScale(.small)
                }
                .font(.footnote.weight(.medium)).foregroundStyle(.green).frame(minHeight: 32).contentShape(.rect)
            }
            .accessibilityHint("Ouvre le document")
        } else {
            Label(source.place, systemImage: "doc.text").font(.footnote.weight(.medium)).foregroundStyle(.green).lineLimit(1)
        }
    }

    private func tag(_ title: LocalizedStringKey, _ icon: String, _ color: Color) -> some View {
        Label(title, systemImage: icon).font(.footnote.weight(.medium)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 10) {
            if suggestion.saved == .extract {
                Button("Rédiger la réponse") { listening.answer(suggestion.id, fresh: true) }
            } else if suggestion.state == .failed || suggestion.prepared || suggestion.saved != nil {
                let isOther = suggestion.prepared || suggestion.saved != nil
                Button(isOther ? "Autre réponse" : "Réessayer") { listening.answer(suggestion.id, fresh: isOther) }
            }
            if !suggestion.answer.isEmpty, isLatest || isKept {
                Button(isKept ? "Dans le carnet" : "Garder en post-it") {
                    _ = notebook.add(text: "# \(suggestion.question)\n\n\(suggestion.answer)")
                    isKept = true
                }
                .disabled(isKept)
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.glass)
    }
}
