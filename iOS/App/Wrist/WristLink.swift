import Foundation
import WatchConnectivity

/// La liaison avec l'Apple Watch. iOS réveille l'app, même fermée, quand la montre parle.
final class WristLink: NSObject, WCSessionDelegate {
    static let shared = WristLink()

    @MainActor private lazy var desk = WristDesk(listening: .shared, ear: WristEar { onDownload, onText in
        try await StreamingEar.open(Microphone.locale, onDownload: onDownload, onText: onText)
    })

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
        nonisolated(unsafe) let reply = replyHandler
        // La file principale garde l'ordre d'arrivée des morceaux de son.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let call = WristCall(data) else { return reply(Data()) }
                reply(self.desk.answer(call).data)
            }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    /// Une autre montre a pris la place.
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
