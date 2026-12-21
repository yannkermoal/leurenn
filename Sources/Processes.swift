import AppKit
import SwiftUI

/// Processus de l'utilisateur, pour le mode « Arrêter un processus » du lanceur (comme Kill Process
/// dans Raycast). La liste n'est lue que pendant que ce mode est ouvert.
enum ProcessList {
    struct Entry {
        let pid: pid_t
        let name: String
        let cpu: Double
        /// Mémoire résidente, en Ko.
        let memory: Int
        /// Paquet .app pour les applications (icône), sinon nil.
        let appPath: String?
        let isApp: Bool
    }

    /// Jamais proposés : les arrêter fermerait la session ou Touch Present lui-même.
    private static let protected: Set<String> = ["loginwindow", "launchd"]

    /// Lit la liste (à appeler hors du fil principal).
    static func snapshot() -> [Entry] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-x", "-o", "pid=,pcpu=,rss=,comm="]
        process.environment = ["LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }) { a, _ in a }
        var list: [Entry] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = pid_t(parts[0]), pid != me,
                  let cpu = Double(parts[1]), let rss = Int(parts[2]) else { continue }
            let command = String(parts[3])
            let base = (command as NSString).lastPathComponent
            guard !protected.contains(base) else { continue }
            let app = apps[pid]
            let bundle = app?.bundleURL?.path
                ?? command.range(of: ".app/Contents/MacOS/").map { String(command[..<$0.lowerBound]) + ".app" }
            let isApp = app?.activationPolicy == .regular
            list.append(Entry(pid: pid, name: app?.localizedName ?? base, cpu: cpu, memory: rss,
                              appPath: bundle, isApp: isApp))
        }
        return list.sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.memory > $1.memory }
    }

    /// ↩ : demande à quitter (une app peut proposer d'enregistrer). ⌘↩ : force l'arrêt.
    static func stop(_ entry: Entry, force: Bool) {
        let result: Bool
        if entry.isApp, let app = NSRunningApplication(processIdentifier: entry.pid) {
            result = force ? app.forceTerminate() : app.terminate()
        } else {
            result = kill(entry.pid, force ? SIGKILL : SIGTERM) == 0
        }
        Toast.show(icon: result ? "xmark.circle.fill" : "exclamationmark.triangle.fill",
                   title: result ? (force ? String(localized: "Arrêt forcé") : String(localized: "Arrêt demandé")) : String(localized: "Impossible d'arrêter"),
                   message: result ? String(localized: "« \(entry.name) » (PID \(Int(entry.pid)))") : String(localized: "macOS refuse d'arrêter « \(entry.name) »."),
                   autoHide: 2.5)
    }

    static func describe(_ entry: Entry) -> String {
        let mb = Double(entry.memory) / 1024
        let memory = mb >= 1024 ? String(format: String(localized: "%.1f Go"), mb / 1024) : String(format: String(localized: "%.0f Mo"), mb)
        let point = String(format: "%.1f", entry.cpu)
        let cpu = AppLanguage.isEnglish ? point : point.replacingOccurrences(of: ".", with: ",")
        return String(localized: "PID \(Int(entry.pid)) · \(cpu) % CPU · \(memory)")
    }
}
