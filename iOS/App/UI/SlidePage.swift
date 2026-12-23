import SwiftUI

/// Une diapo entière, dessinée comme sur le Mac.
struct SlidePage: View {
    let slide: Slide
    let index: Int
    let count: Int

    var body: some View {
        GeometryReader { geo in
            let unit = min(geo.size.height / 30, geo.size.width / 48)
            ZStack {
                SlideBackground(reach: unit * 30)
                SlideView(slide: slide, unit: unit)
                    .padding(.horizontal, unit * 4.5)
                    .padding(.vertical, unit * 3)
                    .id(index)
                    .transition(.opacity)
            }
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: unit * 1.1) {
                    Text("\(index) / \(count)")
                        .font(.system(size: unit * 0.7, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.horizontal, unit * 1.6)
                    LinearGradient(colors: Nacre.spectrumColors, startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * CGFloat(count > 1 ? Double(index - 1) / Double(count - 1) : 1), height: max(1, unit * 0.1))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.06))
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .animation(.easeInOut(duration: 0.28), value: index)
        }
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
        .accessibilityElement(children: .combine)
    }
}

/// Les diapos en plein écran sur l'iPhone : à droite, suivante ; à gauche, précédente.
struct FullScreenSlides: View {
    @Environment(Stage.self) private var stage
    @Environment(\.dismiss) private var dismiss
    @State private var showsClose = true

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let page = stage.page, let slide = page.slide {
                SlidePage(slide: slide, index: page.index, count: page.count).ignoresSafeArea()
            }
            HStack(spacing: 0) {
                zone(forward: false).frame(maxWidth: 220)
                zone(forward: true)
            }
            .ignoresSafeArea()
            if showsClose {
                Button("Fermer le plein écran", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                    .padding(20)
                    .transition(.opacity)
            }
        }
        .background(Nacre.ink.ignoresSafeArea())
        .modifier(ExternalDisplay())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { AppDelegate.rotate(.landscape) }
        .onDisappear { AppDelegate.rotate(.portrait) }
        .task(id: showsClose) {
            guard showsClose else { return }
            try? await Task.sleep(for: .seconds(3))
            withAnimation { showsClose = UIAccessibility.isVoiceOverRunning }
        }
    }

    private func zone(forward: Bool) -> some View {
        Color.clear.contentShape(.rect)
            .onTapGesture { Task { await stage.step(forward) } }
            // Un appui long ramène le bouton de fermeture.
            .onLongPressGesture { withAnimation { showsClose = true } }
            .accessibilityLabel(forward ? "Diapo suivante" : "Diapo précédente").accessibilityAddTraits(.isButton)
    }
}
