import SwiftUI

@main
struct WatchApp: App {
    @State private var wrist = Wrist()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WristScreen(news: wrist.news, isListening: wrist.isListening, isNear: wrist.isNear, problem: wrist.problem,
                        toggle: { wrist.isListening ? wrist.stop() : wrist.start() }, answerNow: { wrist.tell(.answerNow) },
                        ask: { wrist.tell(.ask($0)) })
        }
        .onChange(of: phase, initial: true) { _, phase in if phase == .active { wrist.refresh() } }
    }
}
