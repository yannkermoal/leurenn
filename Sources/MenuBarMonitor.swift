import AppKit
import Combine
import SwiftUI

/// Moniteur dans la barre des menus : processeur et mémoire en direct à côté de l'icône de Touch Present ;
/// un clic ouvre les quatre cartes (mémoire, processeur, réseau, disque). Désactivable dans les réglages.
final class MenuBarMonitor: NSObject, NSPopoverDelegate {
    static let shared = MenuBarMonitor()

    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var subscription: AnyCancellable?
    private var observer: Any?

    func start() {
        observer = NotificationCenter.default.addObserver(forName: .settingsChanged, object: nil, queue: .main) {
            [weak self] _ in self?.apply()
        }
        apply()
    }

    private func apply() {
        let monitor = SystemMonitor.shared
        if Settings.shared.menuBarMonitor {
            guard item == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.target = self
            item.button?.action = #selector(toggle)
            item.button?.toolTip = "Moniteur système"
            self.item = item
            subscription = monitor.$memory.combineLatest(monitor.$cores)
                .receive(on: RunLoop.main)
                .sink { [weak self] _, _ in self?.updateTitle() }
            monitor.start("menuBar", every: 3)
            updateTitle()
        } else if let item {
            popover.performClose(nil)
            subscription = nil
            monitor.stop("menuBar")
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    private func updateTitle() {
        guard let button = item?.button else { return }
        let monitor = SystemMonitor.shared
        let memory = monitor.memory.total > 0 ? monitor.memory.used / monitor.memory.total : 0
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        let title = NSMutableAttributedString()
        func symbol(_ name: String) {
            let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            else { return }
            image.isTemplate = true
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = CGRect(x: 0, y: -2, width: image.size.width, height: image.size.height)
            title.append(NSAttributedString(attachment: attachment))
        }
        func text(_ string: String) { title.append(NSAttributedString(string: string, attributes: [.font: font])) }
        symbol("cpu")
        text(" " + SystemMonitor.number(monitor.cpuTotal * 100, 0).leftPadded(to: 3) + " %  ")
        symbol("memorychip")
        text(" " + SystemMonitor.number(memory * 100, 0).leftPadded(to: 3) + " %")
        button.attributedTitle = title
        button.setAccessibilityLabel("Processeur \(Int(monitor.cpuTotal * 100)) %, mémoire \(Int(memory * 100)) %")
    }

    @objc private func toggle() {
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        let root = MenuBarMonitorView(monitor: SystemMonitor.shared) { [weak self] action in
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
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        SystemMonitor.shared.stop("popover")
        popover.contentViewController = nil
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: "\u{2007}", count: width - count) + self
    }
}

private struct MenuBarMonitorView: View {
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
