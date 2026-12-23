import SwiftUI

/// Les diapos de l'iPhone sur un écran externe (AirPlay ou câble), sans les notes ni les boutons.
struct ExternalSlides: View {
    @Environment(Stage.self) private var stage

    var body: some View {
        ZStack {
            Nacre.ink
            if let page = stage.page, let slide = page.slide { SlidePage(slide: slide, index: page.index, count: page.count) }
        }
        .ignoresSafeArea()
        .onAppear { stage.externalScreens += 1 }
        .onDisappear { stage.externalScreens -= 1 }
    }
}

/// Depuis iOS 27, chaque écran de l'app déclare ce que montre l'écran externe ; le système prend celui du dessus.
struct ExternalDisplay: ViewModifier {
    @Environment(Stage.self) private var stage

    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.sceneAccessory {
                ExternalNonInteractiveAccessory(isEnabled: .constant(stage.source == .phone)) {
                    ExternalSlides().environment(stage)
                }
            }
        } else {
            content
        }
    }
}

/// iOS 26 : le système ouvre une scène pour l'écran externe. Hors présentation, elle reste cachée et l'écran
/// montre l'iPhone, comme d'habitude.
final class ExternalSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        follow()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window?.rootViewController = nil
        window = nil
    }

    private func follow() {
        guard let window else { return }
        let isPresenting = withObservationTracking {
            Stage.shared.source == .phone
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        window.rootViewController = isPresenting ? UIHostingController(rootView: ExternalSlides().environment(Stage.shared)) : nil
        window.isHidden = !isPresenting
    }
}
