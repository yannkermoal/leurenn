import AppKit
import SwiftUI

/// Moniteur système en bulle, ouvert depuis le bouton du dock : les quatre cartes (mémoire, processeur,
/// réseau, disque), à gauche du rail. Les mesures ne tournent que tant que la bulle est ouverte.
final class MonitorPopover: NSObject, NSPopoverDelegate {
    static let shared = MonitorPopover()

    private let popover = NSPopover()
    private var closedAt = Date.distantPast

    var isShown: Bool { popover.isShown }

    /// Ouvre la bulle contre `rect` (coordonnées de `view`), ou la ferme si elle est ouverte.
    func toggle(relativeTo rect: NSRect, of view: NSView) {
        if popover.isShown { popover.performClose(nil); return }
        // Le clic sur le bouton ferme d'abord la bulle (comportement « transient ») : ne pas la rouvrir aussitôt.
        guard Date().timeIntervalSince(closedAt) > 0.3 else { return }
        let root = MonitorPopoverView(monitor: SystemMonitor.shared) { [weak self] action in
            self?.popover.performClose(nil)
            switch action {
            case .processes: LauncherController.shared.showProcesses()
            case .activityMonitor:
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
        }
        let hosting = NSHostingController(rootView: root.environment(\.colorScheme, .dark))
        hosting.view.frame.size = NSSize(width: 600, height: 420)
        popover.contentViewController = hosting
        popover.contentSize = NSSize(width: 600, height: 420)
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.behavior = .transient
        popover.delegate = self
        SystemMonitor.shared.start("popover", every: 1.5)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: rect, of: view, preferredEdge: .minX)
        DockController.shared.model.monitorOpen = true
    }

    func popoverDidClose(_ notification: Notification) {
        closedAt = Date()
        SystemMonitor.shared.stop("popover")
        popover.contentViewController = nil
        DockController.shared.model.monitorOpen = false
    }
}

private struct MonitorPopoverView: View {
    enum Action { case processes, activityMonitor }
    @ObservedObject var monitor: SystemMonitor
    let perform: (Action) -> Void

    var body: some View {
        VStack(spacing: 0) {
            SystemMonitorView(monitor: monitor)
            HStack(spacing: 8) {
                Text("Mis à jour toutes les 1,5 s").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Processus…") { perform(.processes) }
                Button("Moniteur d'activité") { perform(.activityMonitor) }
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(width: 600, height: 420)
    }
}
