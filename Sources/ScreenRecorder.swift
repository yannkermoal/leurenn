import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// Enregistrement vidéo de l'écran : l'écran de la souris, avec les touches, le curseur mis en valeur et les dessins
/// de Touch Present, le son de l'ordinateur et votre micro (macOS 15 et plus). La bulle de la caméra, si vous
/// la demandez, est une fenêtre à l'écran : elle est filmée avec le reste. Vidéo MP4 dans Vidéos › Touch Present.
final class ScreenRecorder: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var startedAt: Date?
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var systemAudio: AVAssetWriterInput?
    private var micAudio: AVAssetWriterInput?
    private var sessionStarted = false
    private var output: URL?
    private let queue = DispatchQueue(label: "TouchPresent.recorder")
    private var pill: NSPanel?

    static var folder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Touch Present", isDirectory: true)
    }

    func toggle(camera: Bool = false) { isRecording ? stop() : start(camera: camera) }

    func start(camera: Bool = false) {
        guard !isRecording else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen, let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        let displayID = CGDirectDisplayID(number.uint32Value)
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    throw Transcriber.Failure.unavailable(String(localized: "Écran introuvable."))
                }
                let withMic: Bool
                if #available(macOS 15.0, *) { withMic = await MicRecorder.permission() } else { withMic = false }
                if camera { await CameraBubble.shared.show(on: screen) }
                try self.begin(display: display, scale: screen.backingScaleFactor, mic: withMic)
                RecordingTracker.shared.start(screenFrame: screen.frame)
            } catch {
                CameraBubble.shared.hide()
                Toast.show(icon: "record.circle", title: String(localized: "Enregistrement impossible"),
                           message: String(localized: "Autorisez « Enregistrement de l'écran » pour Touch Present dans Réglages Système › Confidentialité. (\(error.localizedDescription))"),
                           autoHide: 8)
            }
        }
    }

    @MainActor
    private func begin(display: SCDisplay, scale: CGFloat, mic: Bool) throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "yyyy-MM-dd 'à' HH.mm.ss"
        let url = Self.folder.appendingPathComponent("Enregistrement \(formatter.string(from: Date())).mp4")

        // Taille en pixels, plafonnée à 4K de large (fichiers raisonnables, encodage fluide).
        var width = Int(CGFloat(display.width) * scale), height = Int(CGFloat(display.height) * scale)
        if width > 3840 { height = height * 3840 / width; width = 3840 }
        width -= width % 2; height -= height % 2

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 6
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        if #available(macOS 15.0, *), mic { config.captureMicrophone = true }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: width * height * 4,
                                              AVVideoExpectedSourceFrameRateKey: 30,
                                              AVVideoMaxKeyFrameIntervalKey: 60],
        ])
        video.expectsMediaDataInRealTime = true
        let audioSettings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                                            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000]
        let system = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        system.expectsMediaDataInRealTime = true
        writer.add(video)
        writer.add(system)
        var micInput: AVAssetWriterInput?
        if mic {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            micInput = input
        }
        guard writer.startWriting() else { throw writer.error ?? Transcriber.Failure.empty }

        // Les fenêtres de commande de Touch Present (pastille d'arrêt) ne sont pas filmées ; le reste de l'app l'est.
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        if #available(macOS 15.0, *), mic { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }

        queue.sync {
            self.writer = writer
            self.video = video
            self.systemAudio = system
            self.micAudio = micInput
            self.sessionStarted = false
        }
        output = url
        self.stream = stream
        stream.startCapture { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async { self?.fail(error) }
        }
        isRecording = true
        startedAt = Date()
        showPill()
        NotificationCenter.default.post(name: .screenRecordingChanged, object: nil)
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        startedAt = nil
        pill?.orderOut(nil)
        pill = nil
        CameraBubble.shared.hide()
        NotificationCenter.default.post(name: .screenRecordingChanged, object: nil)
        let stream = self.stream
        self.stream = nil
        let url = output
        let track = RecordingTracker.shared.stop()
        Task { @MainActor in
            try? await stream?.stopCapture()
            let writer: AVAssetWriter? = self.queue.sync {
                self.video?.markAsFinished()
                self.systemAudio?.markAsFinished()
                self.micAudio?.markAsFinished()
                let w = self.writer
                self.writer = nil
                return w
            }
            guard let writer, self.sessionStarted else {
                writer?.cancelWriting()
                if let url { try? FileManager.default.removeItem(at: url) }
                Toast.show(icon: "record.circle", title: String(localized: "Enregistrement vide"), message: String(localized: "Aucune image n'a été reçue."), autoHide: 5)
                return
            }
            await writer.finishWriting()
            guard writer.status == .completed, let url else {
                Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Vidéo non enregistrée"),
                           message: writer.error?.localizedDescription ?? String(localized: "Erreur inconnue."), autoHide: 8)
                return
            }
            // Clics et curseur à côté de la vidéo : zoom automatique et version verticale.
            track.save(for: url)
            Toast.show(icon: "film", title: String(localized: "Vidéo enregistrée"), message: url.deletingPathExtension().lastPathComponent,
                       primary: (String(localized: "Ouvrir"), { NSWorkspace.shared.open(url) }),
                       secondary: track.clicks.isEmpty ? (String(localized: "Afficher"), { NSWorkspace.shared.activateFileViewerSelecting([url]) })
                                                       : (String(localized: "Zoom auto"), { VideoStudio.makeZoom(url) }), autoHide: 12)
        }
    }

    private func fail(_ error: Error) {
        guard isRecording else { return }
        stop()
        Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Enregistrement interrompu"), message: error.localizedDescription, autoHide: 8)
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let writer, writer.status == .writing, sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            // Seules les images complètes (les autres signalent un écran inchangé).
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]],
                  let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
            if !sessionStarted {
                writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
                sessionStarted = true
            }
            if video?.isReadyForMoreMediaData == true { video?.append(sampleBuffer) }
        case .audio:
            if sessionStarted, systemAudio?.isReadyForMoreMediaData == true { systemAudio?.append(sampleBuffer) }
        default:
            if sessionStarted, micAudio?.isReadyForMoreMediaData == true { micAudio?.append(sampleBuffer) }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.fail(error) }
    }

    // MARK: Pastille d'arrêt (jamais filmée)

    private func showPill() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let size = NSSize(width: 150, height: 40)
        let frame = NSRect(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        // Invisible pour les captures et le partage d'écran : elle n'apparaît pas dans la vidéo.
        panel.sharingType = .none
        panel.contentView = NSHostingView(rootView: RecordingPill(recorder: self).environment(\.colorScheme, .dark))
        panel.orderFrontRegardless()
        pill = panel
    }
}

extension Notification.Name {
    static let screenRecordingChanged = Notification.Name("screenRecordingChanged")
}

private struct RecordingPill: View {
    @ObservedObject var recorder: ScreenRecorder

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                    .opacity(Int(context.date.timeIntervalSince1970) % 2 == 0 ? 1 : 0.4)
                Text(PresentationTimer.format(Int(recorder.startedAt.map { context.date.timeIntervalSince($0) } ?? 0)))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                Spacer(minLength: 0)
                Button { recorder.stop() } label: {
                    Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold))
                        .frame(width: 26, height: 26).background(Circle().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .named("Arrêter l'enregistrement")
            }
            .padding(.leading, 14).padding(.trailing, 7)
            .frame(width: 150, height: 40)
            .background(Capsule().fill(Color.black.opacity(0.78)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
        }
    }
}

/// Bulle ronde de la caméra, déplaçable, filmée avec l'écran.
final class CameraBubble {
    static let shared = CameraBubble()
    private var window: NSPanel?
    private var session: AVCaptureSession?

    @MainActor
    func show(on screen: NSScreen) async {
        guard window == nil else { return }
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
        default: granted = false
        }
        guard granted, let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            Toast.show(icon: "video.slash", title: String(localized: "Caméra indisponible"),
                       message: String(localized: "Autorisez la caméra pour Touch Present dans Réglages Système › Confidentialité."), autoHide: 6)
            return
        }
        let session = AVCaptureSession()
        session.sessionPreset = .high
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        let side: CGFloat = 210
        let frame = NSRect(x: screen.visibleFrame.maxX - side - 90, y: screen.visibleFrame.minY + 30, width: side, height: side)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.cornerRadius = side / 2
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 3
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        // Effet miroir, comme dans FaceTime.
        preview.connection?.automaticallyAdjustsVideoMirroring = false
        preview.connection?.isVideoMirrored = true
        view.layer?.addSublayer(preview)
        panel.contentView = view
        panel.orderFrontRegardless()
        window = panel
        self.session = session
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }

    func hide() {
        let session = self.session
        DispatchQueue.global(qos: .userInitiated).async { session?.stopRunning() }
        self.session = nil
        window?.orderOut(nil)
        window = nil
    }
}
