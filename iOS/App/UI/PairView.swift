import AVFoundation
import SwiftUI

/// Lecture du QR code du Mac. Sans appareil photo, l'adresse se colle depuis le presse-papiers.
struct PairView: View {
    @Environment(Stage.self) private var stage
    @Environment(\.dismiss) private var dismiss
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var isWrong = false

    private var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                viewfinder
                VStack(spacing: 8) {
                    Text("Affichez le QR code sur le Mac").font(.title3.weight(.semibold))
                    Text("Leurenn › « Télécommande sur iPhone ». Le Mac et l'iPhone doivent être sur le même Wi-Fi, ou tous deux sur Tailscale.")
                        .font(.subheadline).foregroundStyle(Nacre.secondary)
                }
                .multilineTextAlignment(.center)
                if isWrong {
                    Text("Ce n'est pas le code de la télécommande. Mettez à jour Leurenn sur le Mac si besoin.")
                        .font(.subheadline).foregroundStyle(Nacre.amber).multilineTextAlignment(.center)
                }
                Spacer(minLength: 0)
                PasteButton(payloadType: String.self) { strings in
                    if let text = strings.first { Task { @MainActor in read(text) } }
                }
                .buttonBorderShape(.capsule)
                .tint(Color.white.opacity(0.16))
                .accessibilityHint("Colle l'adresse affichée sous le QR code")
                Text("Ou copiez l'adresse affichée sous le QR code.").font(.footnote).foregroundStyle(Nacre.secondary)
            }
            .padding(24)
            .background(Nacre.ink.ignoresSafeArea())
            .navigationTitle("Relier votre Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
        }
        .modifier(ExternalDisplay())
        .task {
            guard hasCamera, access == .notDetermined else { return }
            _ = await AVCaptureDevice.requestAccess(for: .video)
            access = AVCaptureDevice.authorizationStatus(for: .video)
        }
    }

    private var viewfinder: some View {
        ZStack {
            if hasCamera, access == .authorized {
                QRScanner(found: read)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "qrcode.viewfinder").font(.system(size: 54, weight: .light)).foregroundStyle(Nacre.secondary)
                    if hasCamera, access == .denied || access == .restricted {
                        Text("L'appareil photo est désactivé pour Leurenn.").font(.subheadline).multilineTextAlignment(.center)
                        if let url = URL(string: UIApplication.openSettingsURLString) { Link("Ouvrir Réglages", destination: url).font(.subheadline.weight(.semibold)) }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: 320).aspectRatio(1, contentMode: .fit)
        .background(Nacre.card)
        .clipShape(.rect(cornerRadius: 32, style: .continuous))
        .overlay { IridescentRim(radius: 32).allowsHitTesting(false) }
    }

    private func read(_ text: String) {
        if stage.pair(address: text) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } else {
            isWrong = true
        }
    }
}

private struct QRScanner: UIViewRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = context.coordinator.session
        context.coordinator.start()
        return view
    }

    func updateUIView(_ view: Preview, context: Context) { context.coordinator.found = found }

    static func dismantleUIView(_ view: Preview, coordinator: Coordinator) { coordinator.stop() }

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        var found: (String) -> Void
        private var last: String?
        private let queue = DispatchQueue(label: "TouchPresent.camera")

        init(found: @escaping (String) -> Void) { self.found = found }

        func start() {
            queue.async { [self] in
                guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                      session.canAddInput(input) else { return }
                let output = AVCaptureMetadataOutput()
                session.addInput(input)
                guard session.canAddOutput(output) else { return }
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
                session.startRunning()
            }
        }

        func stop() { queue.async { [session] in session.stopRunning() } }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let text = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first, text != last else { return }
            last = text
            found(text)
        }
    }
}
