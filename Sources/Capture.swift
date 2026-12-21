import AppKit

/// Explique comment donner l'autorisation « Enregistrement de l'écran » (loupe et capture).
func showScreenRecordingAlert() {
    AppFront.activate()
    let alert = NSAlert()
    alert.messageText = String(localized: "Autorisation « Enregistrement de l'écran » nécessaire")
    alert.informativeText = String(localized: "La loupe et la capture annotée ont besoin de voir l'écran.\n\nDans Réglages Système › Confidentialité et sécurité › Enregistrement de l'écran, activez Touch Present, puis quittez et rouvrez l'app.")
    alert.addButton(withTitle: String(localized: "Ouvrir Réglages Système"))
    alert.addButton(withTitle: String(localized: "Plus tard"))
    if alert.runModal() == .alertFirstButtonReturn,
       let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
        NSWorkspace.shared.open(url)
    }
}

extension OverlayManager {
    /// Nouveau fichier de capture sur le Bureau.
    static func newCaptureURL() -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'à' HH.mm.ss"
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        return desktop.appendingPathComponent("Capture \(formatter.string(from: Date())).png")
    }

    private func screenRecordingAllowed() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        if !CGRequestScreenCaptureAccess() { showScreenRecordingAlert() }
        return false
    }

    /// Cache la barre d'outils, les bulles et l'anneau du curseur pendant une capture.
    private func setCaptureChromeHidden(_ hidden: Bool) {
        for view in overlays.map(\.overlayView) {
            view.toolbar.isHidden = hidden || !isDrawing
            view.hud.isHidden = hidden
            view.cursor.isHidden = hidden
        }
        PinnedCapture.setChromeHidden(hidden)
    }

    /// Lance /usr/sbin/screencapture puis appelle `done` sur le fil principal.
    private func runScreencapture(_ arguments: [String], done: @escaping () -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.terminationHandler = { _ in DispatchQueue.main.async(execute: done) }
        do { try process.run() } catch { DispatchQueue.main.async(execute: done) }
    }

    /// screencapture -R : coordonnées en points, origine en haut à gauche de l'écran principal.
    private func regionArgument(_ rect: CGRect) -> String {
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? rect.maxY
        return "\(Int(rect.minX)),\(Int(mainHeight - rect.maxY)),\(Int(rect.width)),\(Int(rect.height))"
    }

    /// Enregistre une image de tout l'écran (avec les dessins) sur le Bureau et la copie.
    func captureScreen() {
        guard screenRecordingAllowed() else { return }
        let mouse = NSEvent.mouseLocation
        guard let target = overlays.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? overlays.first else { return }
        let url = Self.newCaptureURL()
        setCaptureChromeHidden(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.runScreencapture(["-x", "-R", self.regionArgument(target.frame), url.path]) {
                self.setCaptureChromeHidden(false)
                let saved = FileManager.default.fileExists(atPath: url.path)
                if saved, let image = NSImage(contentsOf: url) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    NSSound(named: "Tink")?.play()
                }
                target.overlayView.hud.add(KeyStroke(
                    display: saved ? String(localized: "Capture sur le Bureau · copiée") : String(localized: "La capture a échoué"),
                    isText: false, hasModifiers: true))
            }
        }
    }

    /// Capture d'une zone, façon CleanShot : on sélectionne, la capture est copiée
    /// et reste épinglée à l'écran, prête à être annotée.
    func captureSelection() {
        let previousApp = NSWorkspace.shared.frontmostApplication
        captureRegion { [weak self] image, rect in
            guard let image, let rect else { self?.reactivate(previousApp); return }
            NSSound(named: "Tink")?.play()
            let pin = PinnedCapture.pin(image, at: rect)
            pin.copyToClipboard()
            self?.reactivate(previousApp)
        }
    }

    /// Sélection d'une zone puis capture, sans rien garder sur le disque : l'image et la zone choisie,
    /// ou nil si l'on annule (Échap, clic droit) ou si l'autorisation manque.
    func captureRegion(_ done: @escaping (CGImage?, CGRect?) -> Void) {
        guard screenRecordingAllowed() else { done(nil, nil); return }
        setCaptureChromeHidden(true)
        AreaSelector.select { [weak self] rect in
            guard let self else { return }
            guard let rect else {
                self.setCaptureChromeHidden(false)
                done(nil, nil)
                return
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("touchpresent-\(UUID().uuidString).png")
            // Petite pause : le sélecteur doit avoir disparu de l'écran.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.runScreencapture(["-x", "-R", self.regionArgument(rect), file.path]) {
                    self.setCaptureChromeHidden(false)
                    defer { try? FileManager.default.removeItem(at: file) }
                    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { done(nil, nil); return }
                    done(image, rect)
                }
            }
        }
    }

    private func reactivate(_ app: NSRunningApplication?) {
        guard !isDrawing, let app, app != NSRunningApplication.current else { return }
        app.activate(options: [])
    }
}
