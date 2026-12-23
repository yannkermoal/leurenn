import AVFoundation
import Observation
import WatchConnectivity
import WatchKit

/// L'écoute au poignet : le micro de la montre part vers l'iPhone, qui transcrit et renvoie les réponses à dire.
/// watchOS n'a pas de reconnaissance vocale ouverte aux apps : l'iPhone doit être à portée.
@MainActor
@Observable
final class Wrist: NSObject {
    private(set) var news = WristNews()
    private(set) var isListening = false
    private(set) var isNear = false
    private(set) var problem: String?

    private let microphone = WristMicrophone()
    private var work: Task<Void, Never>?
    private var watching: Task<Void, Never>?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Écouter

    func start() {
        guard !isListening else { return }
        isListening = true
        problem = nil
        work = Task {
            do { try await listen() } catch is CancellationError {} catch { problem = error.localizedDescription }
            microphone.stop()
            isListening = false
            watch()
        }
    }

    func stop() {
        work?.cancel()
        tell(.stop)
    }

    private func listen() async throws {
        var session = try await open(), number = 0, reopened = 0
        while !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(500))
            // Rien à envoyer quand l'iPhone ou le Mac écoute lui-même : la montre demande seulement les nouvelles.
            let packets = news.ear == .elsewhere ? Data() : microphone.take()
            number += 1
            try await persist(packets.isEmpty ? .news : .sound(session: session, number: number, packets: packets))
            try Task.checkCancellation()
            guard news.ear == .off else { continue }
            if let reason = news.problem { throw Problem(reason) }
            // L'écoute de l'iPhone ou du Mac est finie, ou iOS a fermé l'app : la montre prend la suite.
            reopened += 1
            guard reopened < 5 else { throw Problem(String(localized: "L'iPhone n'arrive pas à écouter. Ouvrez Leurenn dessus.")) }
            session = try await open()
            number = 0
        }
    }

    /// Ouvre l'écoute sur l'iPhone, et le micro de la montre si personne n'écoute déjà.
    private func open() async throws -> UUID {
        let session = UUID()
        if !microphone.isOn { try await microphone.start() }
        try await persist(.start(session: session, cookie: microphone.cookie))
        if news.ear == .elsewhere { microphone.stop() }
        return session
    }

    /// Insiste une dizaine de secondes : le lien se coupe quand on s'éloigne un instant.
    private func persist(_ call: WristCall) async throws {
        for attempt in 0..<8 {
            do { return try await send(call) } catch {
                try Task.checkCancellation()
                guard attempt < 7 else { throw error }
                try await Task.sleep(for: .milliseconds(1200))
            }
        }
    }

    // MARK: Parler à l'iPhone

    func tell(_ call: WristCall) {
        problem = nil
        Task {
            do { try await send(call) } catch { problem = error.localizedDescription }
            watch()
        }
    }

    func refresh() {
        isNear = WCSession.default.isReachable
        guard isNear, !isListening else { return }
        tell(.news)
    }

    /// Une réponse se rédige alors que le micro est coupé : la montre l'attend.
    private func watch() {
        guard watching == nil else { return }
        watching = Task {
            while !isListening, news.isWorking {
                try? await Task.sleep(for: .milliseconds(700))
                do { try await send(.news) } catch { break }
            }
            watching = nil
        }
    }

    private func send(_ call: WristCall) async throws {
        let session = WCSession.default
        isNear = session.isReachable
        guard session.isReachable else { throw Problem(String(localized: "iPhone hors de portée.")) }
        let data: Data = try await withCheckedThrowingContinuation { done in
            session.sendMessageData(call.data) { done.resume(returning: $0) } errorHandler: { done.resume(throwing: $0) }
        }
        guard let fresh = WristNews(data) else { throw Problem(String(localized: "Mettez à jour Leurenn sur l'iPhone.")) }
        receive(fresh)
    }

    private func receive(_ fresh: WristNews) {
        let known = Dictionary(news.answers.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        // Deux signaux : un petit coup quand une question est entendue, un vrai quand la réponse est là.
        if fresh.answers.contains(where: { $0.state == .done && known[$0.id] != .done }) {
            WKInterfaceDevice.current().play(.notification)
        } else if isListening, fresh.answers.contains(where: { known[$0.id] == nil }) {
            WKInterfaceDevice.current().play(.click)
        }
        news = fresh
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}

extension Wrist: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in refresh() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in refresh() }
    }
}
