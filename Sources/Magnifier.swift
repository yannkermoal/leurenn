import AppKit
import CoreImage
import ScreenCaptureKit

/// Loupe : filme l'écran sous le curseur (sans les fenêtres de Touch Present) et en affiche un zoom.
/// Nécessite l'autorisation « Enregistrement de l'écran ».
final class Magnifier: NSObject, SCStreamOutput, SCStreamDelegate {
    static let lensSize: CGFloat = 240

    private(set) var isActive = false
    private var stream: SCStream?
    private var screen: NSScreen?
    private var starting = false
    private let queue = DispatchQueue(label: "touchpresent.loupe")
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var framePending = false

    /// Image zoomée autour du curseur, et l'écran concerné.
    var onFrame: ((CGImage, NSScreen) -> Void)?
    var onStop: ((Error?) -> Void)?

    func start() {
        guard !isActive else { return }
        isActive = true
        startStream(on: screenUnderMouse())
    }

    func stop() {
        isActive = false
        stream?.stopCapture { _ in }
        stream = nil
        screen = nil
    }

    /// Change d'écran si le curseur passe sur un autre moniteur.
    func mouseMoved() {
        guard isActive, !starting else { return }
        let target = screenUnderMouse()
        if target != screen {
            stream?.stopCapture { _ in }
            stream = nil
            startStream(on: target)
        }
    }

    private func screenUnderMouse() -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    private func startStream(on screen: NSScreen?) {
        guard let screen,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        starting = true
        self.screen = screen
        let displayID = CGDirectDisplayID(number.uint32Value)

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.starting = false
                guard self.isActive else { return }
                guard let content, let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    self.fail(error)
                    return
                }
                let pid = ProcessInfo.processInfo.processIdentifier
                let mine = content.applications.filter { $0.processID == pid }
                let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
                let config = SCStreamConfiguration()
                let scale = screen.backingScaleFactor
                config.width = Int(CGFloat(display.width) * scale)
                config.height = Int(CGFloat(display.height) * scale)
                config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                config.showsCursor = false
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.queueDepth = 3

                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                do {
                    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                } catch {
                    self.fail(error)
                    return
                }
                self.stream = stream
                stream.startCapture { [weak self] error in
                    if let error { DispatchQueue.main.async { self?.fail(error) } }
                }
            }
        }
    }

    private func fail(_ error: Error?) {
        guard isActive else { return }
        stop()
        onStop?(error)
    }

    // MARK: SCStreamOutput / SCStreamDelegate

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        let busy = framePending
        framePending = true
        lock.unlock()
        guard !busy else { return } // on saute l'image si la précédente n'est pas encore affichée
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        DispatchQueue.main.async { [weak self] in
            self?.render(image, from: stream)
            self?.lock.lock()
            self?.framePending = false
            self?.lock.unlock()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            if self?.stream === stream { self?.fail(error) }
        }
    }

    private func render(_ image: CIImage, from stream: SCStream) {
        guard isActive, stream === self.stream, let screen else { return }
        let mouse = NSEvent.mouseLocation
        guard NSMouseInRect(mouse, screen.frame, false) else { return }
        let scale = image.extent.width / screen.frame.width
        let side = Self.lensSize / Settings.shared.magnifierZoom * scale
        let cx = (mouse.x - screen.frame.minX) * scale
        let cy = (mouse.y - screen.frame.minY) * scale
        let rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
        guard let cropped = ciContext.createCGImage(image.clampedToExtent(), from: rect) else { return }
        onFrame?(cropped, screen)
    }
}
