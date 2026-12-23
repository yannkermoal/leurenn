import ActivityKit
import Foundation
import Observation

/// La scène : ce que l'iPhone pilote, le Mac ou ses propres diapos. Les écrans, l'écran verrouillé et l'écran
/// externe lisent tous cet objet.
@MainActor
@Observable
final class Stage {
    static let shared = Stage()

    enum Source: String, Codable { case mac, phone }

    /// État de la liaison avec le Mac.
    enum Link: Equatable { case none, connecting, live, lost, expired }

    /// Ce que l'écran de scène affiche.
    struct Page: Equatable {
        var index: Int
        var count: Int
        var title: String
        var notes: String
        /// nil : dernière diapo.
        var next: String?
        /// Le contenu, quand la diapo vient de l'iPhone.
        var slide: Slide?
    }

    private(set) var source: Source?
    /// L'écran de scène est affiché (sinon, il attend dans la barre du bas).
    var isOpen = false { didSet { if isOpen != oldValue { restartPolling() } } }

    private(set) var pairing: RemoteLink?
    private(set) var link = Link.none
    private(set) var mac: MacState?
    private(set) var macName: String?
    private var macClock = StageClock()
    private(set) var questions: [AudienceQuestion] = []

    private(set) var show: LocalShow?
    /// Écrans externes (AirPlay ou câble) qui affichent les diapos. Compté : au passage d'un écran de l'app à
    /// l'autre, le nouveau apparaît parfois avant que l'ancien ne disparaisse.
    var externalScreens = 0
    var hasExternalScreen: Bool { externalScreens > 0 }

    private var isActive = false
    private var polling: Task<Void, Never>?
    private var ticking: Task<Void, Never>?
    private var commands: Task<Void, Never>?
    private var misses = 0
    /// Compte les ordres envoyés : une réponse demandée avant un ordre ne remplace pas celle d'après.
    private var generation = 0
    private var lastRemaining: TimeInterval?
    private var activity: Activity<StageAttributes>?

    private init() {
        pairing = PairingStore.load()
        link = pairing == nil ? .none : .connecting
        macName = UserDefaults.standard.string(forKey: "macName")
        restore()
    }

    // MARK: À l'écran

    var clock: StageClock { source == .phone ? show?.clock ?? StageClock() : macClock }
    var sourceName: String { source == .phone ? String(localized: "Cet iPhone") : macName ?? String(localized: "Mon Mac") }
    var openQuestions: Int { questions.filter { !$0.answered }.count }

    var page: Page? {
        if source == .phone, let show {
            let next = show.slides.indices.contains(show.index + 1) ? show.slides[show.index + 1] : nil
            return Page(index: show.index + 1, count: show.slides.count, title: Self.title(show.current),
                        notes: show.current.notes.joined(separator: "\n"), next: next.map(Self.title), slide: show.current)
        }
        guard let mac, mac.slideshow, let index = mac.index, let count = mac.count else { return nil }
        return Page(index: index, count: count, title: mac.title ?? "", notes: mac.notes ?? "", next: mac.next)
    }

    /// Titre d'une diapo, ou sa première ligne.
    private static func title(_ slide: Slide) -> String {
        slide.title ?? PostItFile.headline(of: slide.lines.joined(separator: "\n"))
    }

    // MARK: Liaison avec le Mac

    /// Relie l'iPhone au Mac dont l'adresse est dans le QR code. Faux si ce n'est pas un QR code de Leurenn.
    func pair(address: String) -> Bool {
        guard let new = RemoteLink(address: address) else { return false }
        pairing = new
        PairingStore.save(new)
        link = .connecting
        mac = nil
        questions = []
        restartPolling()
        return true
    }

    func forgetMac() {
        if source == .mac { leave() }
        pairing = nil
        PairingStore.save(nil)
        UserDefaults.standard.removeObject(forKey: "macName")
        macName = nil
        mac = nil
        questions = []
        link = .none
        restartPolling()
    }

    func retry() {
        guard pairing != nil else { return }
        link = .connecting
        restartPolling()
    }

    /// L'app passe au premier plan ou le quitte : iOS suspend le réseau, on s'arrête proprement.
    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        restartPolling()
    }

    private func restartPolling() {
        polling?.cancel()
        polling = nil
        ticking?.cancel()
        ticking = nil
        guard isActive else { return }
        if source != nil {
            lastRemaining = nil
            ticking = Task { [weak self] in
                while !Task.isCancelled {
                    self?.checkTime()
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
        guard pairing != nil, source != .phone else { return }
        polling = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                await refresh(withQuestions: round % 3 == 0)
                round += 1
                try? await Task.sleep(for: .seconds(isOpen ? 1 : 3))
            }
        }
    }

    private func refresh(withQuestions: Bool) async {
        guard let pairing else { return }
        let client = MacClient(link: pairing), asked = generation
        do {
            let state = try await client.state()
            guard !Task.isCancelled, asked == generation else { return }
            receive(state)
            if withQuestions { receive(try await client.questions()) }
        } catch {
            guard !Task.isCancelled else { return }
            miss(error)
        }
        await publish()
    }

    private func receive(_ state: MacState) {
        misses = 0
        link = .live
        mac = state
        if let name = state.mac, name != macName {
            macName = name
            UserDefaults.standard.set(name, forKey: "macName")
        }
        // L'adresse change d'un Wi-Fi à l'autre : on retient la dernière qui marche, et le nom qui la remplace.
        if var known = pairing {
            known.host = state.host ?? known.host
            known.name = state.name ?? known.name
            // Une adresse connue reste bonne à essayer : Tailscale peut être coupé sur le Mac pour un moment.
            if let routes = state.routes {
                known.others = (routes + (known.others ?? []).filter { RemoteLink.isTailscale($0) && !routes.contains(where: RemoteLink.isTailscale) })
                    .filter { $0 != known.host }
            }
            if known != pairing {
                pairing = known
                PairingStore.save(known)
            }
        }
        macClock = macClock.following(StageClock(elapsed: Double(state.elapsed), remaining: state.remaining.map(Double.init),
                                                 running: state.timerRunning))
    }

    private func receive(_ list: [AudienceQuestion]) {
        let top = list.first { !$0.answered }, before = questions.first { !$0.answered }
        if isOpen, let top, top.id != before?.id, top.votes >= (before?.votes ?? 0) { Haptics.play(.question) }
        questions = list
    }

    /// Une demande perdue n'inquiète pas ; deux de suite, si.
    private func miss(_ error: Error) {
        misses += 1
        if error as? MacClient.Failure == .expired { link = .expired } else if misses >= 2 { link = .lost }
    }

    // MARK: Entrer en scène, sortir

    func takeMac() {
        guard pairing != nil else { return }
        source = .mac
        isOpen = true
        begin()
    }

    /// Présente ce texte depuis l'iPhone. Faux s'il est vide.
    @discardableResult
    func present(_ markdown: String) -> Bool {
        guard let new = LocalShow(markdown: markdown, minutes: UserDefaults.standard.integer(forKey: "stageMinutes")) else { return false }
        show = new
        source = .phone
        isOpen = true
        begin()
        return true
    }

    private func begin() {
        restartPolling()
        remember()
        Task { await publish() }
    }

    func leave() {
        source = nil
        show = nil
        isOpen = false
        remember()
        restartPolling()
        Task { await endActivity() }
    }

    // MARK: Ordres

    /// Diapo suivante ou précédente, depuis l'app ou l'écran verrouillé.
    func step(_ forward: Bool) async {
        if source == .phone {
            guard var show else { return }
            let moved = show.go(to: show.index + (forward ? 1 : -1))
            self.show = show
            Haptics.play(moved ? .step : .refused)
            remember()
            await publish()
        } else {
            Haptics.play(.step)
            await send(forward ? .next : .prev)
        }
    }

    func go(to index: Int) {
        guard var show, show.go(to: index) else { return }
        self.show = show
        remember()
        Task { await publish() }
    }

    func toggleTimer() {
        if source == .phone {
            show?.clock.toggle()
            lastRemaining = nil
            remember()
            Task { await publish() }
        } else {
            Task { await send(.timer) }
        }
    }

    /// Durée du compte à rebours de l'iPhone (0 : chronomètre). Repart de zéro.
    func setMinutes(_ minutes: Int) {
        UserDefaults.standard.set(minutes, forKey: "stageMinutes")
        show?.clock = StageClock(minutes: minutes)
        remember()
        Task { await publish() }
    }

    /// Envoie les ordres un par un, dans l'ordre des appuis.
    func send(_ command: MacCommand) async {
        guard let pairing else { return }
        generation += 1
        let before = commands
        let task = Task {
            await before?.value
            do {
                receive(try await MacClient(link: pairing).send(command))
                generation += 1
                await publish()
            } catch {
                miss(error)
                Haptics.play(.refused)
                await publish(reachable: false)
            }
        }
        commands = task
        await task.value
    }

    func toggleAnswered(_ question: AudienceQuestion) async {
        guard let pairing else { return }
        if let index = questions.firstIndex(of: question) { questions[index].answered.toggle() }
        do { receive(try await MacClient(link: pairing).toggleAnswered(question.id)) } catch { miss(error) }
    }

    // MARK: Temps

    /// Vibre à une minute de la fin, puis à la fin.
    private func checkTime() {
        let remaining = clock.isRunning ? clock.remaining() : nil
        defer { lastRemaining = remaining }
        guard let remaining, let last = lastRemaining else { return }
        if last > 60, remaining <= 60 { Haptics.play(.lastMinute) }
        if last > 0, remaining <= 0 { Haptics.play(.timeUp) }
    }

    // MARK: Écran verrouillé

    private func publish(reachable: Bool = true) async {
        guard let source else { return }
        let page = page
        let state = StageAttributes.ContentState(index: page?.index ?? 0, count: page?.count ?? 0, title: page?.title ?? "",
                                                 next: page?.next, clock: clock, questions: source == .mac ? openQuestions : 0,
                                                 reachable: reachable && (source == .phone || link == .live || link == .connecting))
        activity = activity ?? Activity<StageAttributes>.activities.first { $0.activityState == .active }
        if let activity, activity.attributes.source == sourceName {
            if activity.content.state != state { await activity.update(ActivityContent(state: state, staleDate: nil)) }
            return
        }
        // Une activité ne démarre que l'app ouverte. Refusée dans Réglages : la scène marche sans elle.
        guard isActive, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        await endActivity()
        activity = try? Activity.request(attributes: StageAttributes(source: sourceName),
                                         content: ActivityContent(state: state, staleDate: nil))
    }

    private func endActivity() async {
        for running in Activity<StageAttributes>.activities { await running.end(nil, dismissalPolicy: .immediate) }
        activity = nil
    }

    // MARK: Reprise

    private struct Session: Codable {
        var source: Source
        var show: LocalShow?
    }

    private static var sessionFile: URL { .applicationSupportDirectory.appending(path: "Scene.json") }

    /// Garde la présentation en cours : iOS peut fermer l'app en arrière-plan, les boutons de l'écran verrouillé la relancent.
    private func remember() {
        guard let source, let data = try? JSONEncoder().encode(Session(source: source, show: show)) else {
            try? FileManager.default.removeItem(at: Self.sessionFile)
            return
        }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.sessionFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Self.sessionFile),
              let session = try? JSONDecoder().decode(Session.self, from: data) else { return }
        // Sans carte d'écran verrouillé en cours, la présentation d'hier est finie.
        guard Activity<StageAttributes>.activities.contains(where: { $0.activityState == .active }) else {
            try? FileManager.default.removeItem(at: Self.sessionFile)
            return
        }
        source = session.source == .mac && pairing == nil ? nil : session.source
        show = session.show
    }
}
