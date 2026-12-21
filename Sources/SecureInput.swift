import AppKit
import Carbon

/// Quand une app active la « saisie sécurisée » de macOS (champ de mot de passe, option de Terminal,
/// ou fenêtre de connexion restée active après un déverrouillage), macOS bloque tous les raccourcis
/// globaux. Touch Present le détecte et dit qui en est la cause, au lieu de sembler ne plus répondre.
final class SecureInputWatcher {
    static let shared = SecureInputWatcher()

    private var timer: Timer?
    private var since: Date?
    private var warned = false

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
    }

    private func check() {
        guard IsSecureEventInputEnabled() else {
            since = nil
            warned = false
            return
        }
        // Un champ de mot de passe ouvert quelques secondes est normal : on attend avant d'avertir.
        let start = since ?? Date()
        since = start
        guard !warned, Date().timeIntervalSince(start) >= 8 else { return }
        warned = true
        let owner = Self.ownerPID()
        if owner == ProcessInfo.processInfo.processIdentifier { return }
        let name = owner.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? owner.flatMap(Self.processName)
        if name == nil || name == "loginwindow" {
            Toast.show(icon: "lock.trianglebadge.exclamationmark", title: String(localized: "Raccourcis bloqués par macOS"),
                       message: String(localized: "La saisie sécurisée est restée active après le déverrouillage. Verrouillez l'écran (⌃⌘Q) puis déverrouillez-le."), autoHide: 15)
        } else if let name {
            Toast.show(icon: "lock.trianglebadge.exclamationmark", title: String(localized: "Raccourcis bloqués par « \(name) »"),
                       message: String(localized: "Cette app a activé la saisie sécurisée (champ de mot de passe ou option « Saisie sécurisée »). Fermez ce champ ou désactivez l'option pour retrouver les raccourcis."), autoHide: 15)
        }
    }

    /// Le processus qui tient la saisie sécurisée (lu dans le registre d'entrée-sortie de macOS).
    private static func ownerPID() -> pid_t? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-l", "-w", "0", "-d", "1"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard let range = text.range(of: #""kCGSSessionSecureInputPID"=(\d+)"#, options: .regularExpression) else { return nil }
        return pid_t(text[range].split(separator: "=").last.map(String.init) ?? "")
    }

    private static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 1024)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}
