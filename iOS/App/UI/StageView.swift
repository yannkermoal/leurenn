import SwiftUI

/// L'écran de scène : la diapo en cours, les notes en grand, et un grand bouton « suivante » sous le pouce.
struct StageView: View {
    @Environment(Stage.self) private var stage
    @Environment(Listening.self) private var listening
    @Environment(Rehearsal.self) private var rehearsal
    @State private var showsQuestions = false
    @State private var showsSlides = false
    @State private var asksLeave = false
    @AppStorage("notesSize") private var notesSize = 22.0

    var body: some View {
        @Bindable var rehearsal = rehearsal
        VStack(spacing: 14) {
            header
            if stage.source == .mac, stage.link != .live { warning }
            if rehearsal.state != .off { RehearsalBar() }
            if let problem { problemCard(problem) }
            if listening.isOn, let suggestion = listening.current {
                SuggestionCard(suggestion: suggestion, isLatest: true, isCompact: true).transition(.opacity)
            } else if stage.source == .phone || stage.mac != nil { slideCard }
            notes
            tools
            navigation
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
        .background(Nacre.ink.ignoresSafeArea())
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showsQuestions) { QuestionsView() }
        .fullScreenCover(isPresented: $showsSlides) { FullScreenSlides() }
        .sheet(item: $rehearsal.report) { RehearsalReport(report: $0) }
        .animation(.easeOut(duration: 0.2), value: listening.current?.id)
    }

    private var problem: String? { rehearsal.problem ?? listening.problem }

    private func problemCard(_ text: String) -> some View {
        HStack(spacing: 10) {
            Label(text, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Nacre.amber)
            Spacer(minLength: 0)
            Button("Fermer", systemImage: "xmark") {
                rehearsal.problem = nil
                listening.problem = nil
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Nacre.secondary).frame(width: 34, height: 34)
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .card(radius: 18)
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 12) {
            Button("Réduire la scène", systemImage: "chevron.down") { stage.isOpen = false }
                .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
            VStack(alignment: .leading, spacing: 1) {
                Text(stage.sourceName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(status).font(.caption).foregroundStyle(Nacre.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            timer
            Menu {
                if stage.source == .phone {
                    Picker("Durée", selection: Binding { Int((stage.clock.total ?? 0) / 60) } set: { stage.setMinutes($0) }) {
                        Text("Chronomètre").tag(0)
                        ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                }
                if rehearsal.state == .off {
                    Button("Répéter et faire le bilan", systemImage: "waveform.badge.mic") {
                        rehearsal.start(index: stage.page.map { $0.index - 1 }, title: stage.page?.title ?? "")
                    }
                }
                Button("Quitter la scène", systemImage: "xmark", role: .destructive) { asksLeave = true }.tint(.red)
            } label: {
                Label("Plus", systemImage: "ellipsis").labelStyle(.iconOnly)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
            .confirmationDialog("Quitter la scène ?", isPresented: $asksLeave, titleVisibility: .visible) {
                Button("Quitter", role: .destructive) {
                    // Le bilan s'affiche après la scène.
                    rehearsal.stop()
                    stage.leave()
                }
            } message: {
                Text(stage.source == .phone ? "Les diapos disparaissent aussi de l'écran externe." : "Le diaporama reste ouvert sur le Mac.")
            }
        }
        .padding(.top, 8)
    }

    private var status: String {
        if stage.source == .phone {
            return stage.hasExternalScreen ? String(localized: "Sur l'écran externe") : String(localized: "Aucun écran externe")
        }
        return switch stage.link {
        case .live: stage.page == nil ? String(localized: "Flèches du clavier") : String(localized: "En direct")
        case .connecting: String(localized: "Connexion…")
        case .none, .lost, .expired: String(localized: "Hors ligne")
        }
    }

    private var timer: some View {
        Button { stage.toggleTimer() } label: {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                HStack(spacing: 6) {
                    if !stage.clock.isRunning { Image(systemName: stage.clock.hasStarted ? "pause.fill" : "play.fill").font(.caption) }
                    Text(stage.clock.text(at: context.date)).font(.title2.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
                }
                .foregroundStyle(stage.clock.color(at: context.date))
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stage.clock.isRunning ? "Mettre le minuteur en pause" : "Lancer le minuteur")
        .accessibilityValue(stage.clock.text())
    }

    private var warning: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
            Text(stage.link == .expired ? "Le QR code du Mac a changé. Quittez la scène, puis scannez-le de nouveau."
                 : stage.link == .connecting ? "Connexion au Mac…" : "Le Mac ne répond plus. L'iPhone réessaie tout seul.")
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Nacre.amber)
        .padding(14)
        .card(radius: 18)
    }

    // MARK: Diapo

    private var slideCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let page = stage.page {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(page.index) sur \(page.count)").font(.subheadline.weight(.medium)).foregroundStyle(Nacre.secondary).monospacedDigit()
                        Text(page.title).font(.title2.weight(.bold)).lineLimit(3).minimumScaleFactor(0.75)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 0)
                    if let slide = page.slide {
                        SlidePage(slide: slide, index: page.index, count: page.count)
                            .frame(width: 128, height: 72)
                            .clipShape(.rect(cornerRadius: 10))
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Nacre.edge, lineWidth: 0.5) }
                            .onTapGesture { showsSlides = true }
                            .accessibilityLabel("Afficher la diapo en plein écran").accessibilityAddTraits(.isButton)
                    }
                }
                Text(page.next.map { String(localized: "Ensuite : \($0.isEmpty ? "…" : $0)") } ?? String(localized: "Dernière diapo"))
                    .font(.subheadline).foregroundStyle(Nacre.secondary).lineLimit(1)
            } else {
                Text("Keynote, PowerPoint, PDF…").font(.title3.weight(.bold))
                Text("Les deux grands boutons envoient les flèches du clavier au Mac. Pour voir vos notes ici, lancez un diaporama depuis un post-it.")
                    .font(.subheadline).foregroundStyle(Nacre.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(active: stage.page != nil && (stage.source == .phone || stage.link == .live))
        .animation(.easeOut(duration: 0.2), value: stage.page?.index)
    }

    private var notes: some View {
        ScrollView {
            Text(stage.page.map { $0.notes.isEmpty ? String(localized: "Pas de note pour cette diapo.") : $0.notes } ?? "")
                .font(.system(size: notesSize))
                .lineSpacing(notesSize * 0.25)
                .foregroundStyle(stage.page?.notes.isEmpty == false ? .white.opacity(0.92) : Nacre.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .id(stage.page?.index)
        }
        .scrollIndicators(.visible)
        .frame(maxHeight: .infinity)
        .gesture(MagnifyGesture().onEnded { notesSize = min(40, max(15, notesSize * $0.magnification)) })
        .accessibilityLabel("Notes")
        .accessibilityAction(named: "Agrandir les notes") { notesSize = min(40, notesSize + 3) }
        .accessibilityAction(named: "Réduire les notes") { notesSize = max(15, notesSize - 3) }
    }

    // MARK: Outils

    @ViewBuilder private var tools: some View {
        HStack(spacing: 10) {
            if stage.pairing != nil {
                tool("Écoute", listening.isOn ? "ear.fill" : "ear", isOn: listening.isOn) { listening.isOn ? listening.stop() : listen() }
            }
            if stage.source == .mac {
                tool("Dessin", "scribble.variable", isOn: stage.mac?.drawing == true) { Task { await stage.send(.draw) } }
                tool("Projecteur", "flashlight.on.fill") { Task { await stage.send(.spotlight) } }
                tool("Sous-titres", "captions.bubble", isOn: stage.mac?.captions == true) { Task { await stage.send(.captions) } }
                tool("Questions", "bubble.left.and.bubble.right", isOn: stage.mac?.audienceQR == true, badge: stage.openQuestions) { showsQuestions = true }
            } else {
                tool("Plein écran", "arrow.up.left.and.arrow.down.right") { showsSlides = true }
                tool("Première diapo", "backward.end") { stage.go(to: 0) }
            }
        }
    }

    /// Une réponse soufflée à chaque question du public. Un seul micro : la répétition s'arrête.
    private func listen() {
        rehearsal.cancel()
        listening.start()
    }

    private func tool(_ title: LocalizedStringKey, _ icon: String, isOn: Bool = false, badge: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(height: 22)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text("\(badge)").font(.caption2.weight(.bold)).foregroundStyle(.black).monospacedDigit()
                                .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                                .background(Nacre.amber, in: .capsule).offset(x: 16, y: -7)
                        }
                    }
                Text(title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white.opacity(isOn ? 1 : 0.8))
            .frame(maxWidth: .infinity, minHeight: 58)
            .card(active: isOn, radius: 18, fill: isOn ? Color.white.opacity(0.14) : Nacre.card)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityValue(badge > 0 ? Text("Sans réponse : \(badge)") : Text(verbatim: ""))
    }

    private var navigation: some View {
        HStack(spacing: 12) {
            Button { Task { await stage.step(false) } } label: {
                Image(systemName: "chevron.left").font(.title.weight(.semibold))
                    .frame(width: 96, height: 116).background(Color.white.opacity(0.10), in: .rect(cornerRadius: 30, style: .continuous))
            }
            .accessibilityLabel("Diapo précédente")
            Button { Task { await stage.step(true) } } label: {
                Image(systemName: "chevron.right").font(.system(size: 40, weight: .semibold)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).frame(height: 116).background(.white, in: .rect(cornerRadius: 30, style: .continuous))
            }
            .accessibilityLabel("Diapo suivante")
        }
        .buttonStyle(PressStyle())
    }
}

/// La répétition en cours : son temps, et l'arrêt qui donne le bilan.
private struct RehearsalBar: View {
    @Environment(Rehearsal.self) private var rehearsal

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform").foregroundStyle(Nacre.glow).symbolEffect(.variableColor.iterative, isActive: rehearsal.state == .on)
            if rehearsal.state == .on {
                Text("Répétition").font(.subheadline.weight(.semibold))
                Text(rehearsal.started, style: .timer).font(.subheadline).monospacedDigit().foregroundStyle(Nacre.secondary)
            } else {
                Text(rehearsal.isDownloading ? "iOS télécharge le modèle de votre langue…" : rehearsal.state == .finishing ? "Bilan en cours…" : "Démarrage…")
                    .font(.subheadline).foregroundStyle(Nacre.secondary)
            }
            Spacer(minLength: 0)
            Button(rehearsal.state == .on ? "Terminer" : "Annuler") { rehearsal.state == .on ? rehearsal.stop() : rehearsal.cancel() }
                .font(.subheadline.weight(.semibold)).buttonStyle(.glass).disabled(rehearsal.state == .finishing)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        .card(active: rehearsal.state == .on, radius: 22)
    }
}

/// S'enfonce à peine sous le doigt.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
