import SwiftUI
import UserNotifications

@main
struct TouchPresentApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Stage.shared)
                .environment(Notebook.shared)
                .environment(Vault.shared)
                .environment(Listening.shared)
                .environment(Documents.shared)
                .environment(Rehearsal.shared)
                .environment(Shelf.shared)
                .environment(PhoneAI.shared)
                .environment(Talks.shared)
                .environment(Router.shared)
                .preferredColorScheme(.dark)
                .tint(Nacre.glow)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Orientations permises : portrait, ou paysage quand une diapo occupe tout l'écran de l'iPhone.
    static var orientations: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Les boutons de l'écran verrouillé peuvent lancer l'app en arrière-plan : la scène doit être prête tout de suite.
        StageRelay.handler = { await Stage.shared.step($0) }
        WristLink.shared.activate()
        // Avant la fin du lancement : c'est ainsi qu'iOS remet la réponse donnée à un rappel, app fermée.
        UNUserNotificationCenter.current().delegate = self
        TaskAlarms.shared.setUp()
        // La montre peut ouvrir l'app en arrière-plan : la copie des bibliothèques doit être prête sans attendre un écran.
        Task { await Shelf.shared.load() }
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientations
    }

    /// Avant iOS 27, le système propose l'écran externe comme une scène. Ensuite, `ExternalDisplay` le déclare.
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowExternalDisplayNonInteractive { configuration.delegateClass = ExternalSceneDelegate.self }
        return configuration
    }

    static func rotate(_ orientations: UIInterfaceOrientationMask) {
        self.orientations = orientations
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes where scene.session.role == .windowApplication {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Un appui sur le rappel d'une tâche ouvre la liste du jour ; ses boutons répondent sans ouvrir l'app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let line = response.notification.request.content.userInfo["task"] as? String else { return }
        guard let answer = TaskAnswer(rawValue: response.actionIdentifier) else { return Router.shared.show(.today) }
        let notebook = Notebook.shared
        await TaskAlarms.answer(answer, line: line, in: notebook)
        await TaskAlarms.shared.refresh(notebook)
        // Le Mac n'a pas à rappeler ce qui vient d'être fait.
        await MacSync.shared.run(notebook)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // En scène ou en pleine écoute, le rappel se range sans rien afficher.
        Stage.shared.isOpen || Listening.shared.isOn ? [.list] : [.banner, .list, .sound]
    }
}
