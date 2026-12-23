import AppKit
import SwiftUI

struct TodoItem: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var done: Bool
}

/// La liste de tâches, enregistrée dans « Tâches.md » (cases à cocher Markdown).
final class TodoStore: ObservableObject {
    static let shared = TodoStore()

    @Published var items: [TodoItem] = [] { didSet { if !loading { scheduleSave() } } }
    @Published var newText = ""
    private var loading = false
    private var saveWork: DispatchWorkItem?

    var remaining: Int { items.filter { !$0.done }.count }

    /// Relit le fichier (il a pu changer depuis un autre Mac).
    func load() {
        saveWork?.cancel()
        saveWork = nil
        loading = true
        defer { loading = false }
        guard let content = try? String(contentsOf: NotesStorage.todoFile, encoding: .utf8) else {
            items = []
            return
        }
        items = content.components(separatedBy: .newlines).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for (prefix, done) in [("- [ ] ", false), ("- [x] ", true), ("- [X] ", true), ("* [ ] ", false), ("* [x] ", true)]
            where trimmed.hasPrefix(prefix) {
                return TodoItem(text: String(trimmed.dropFirst(prefix.count)), done: done)
            }
            return nil
        }
    }

    /// Relit le fichier, sauf si une modification attend d'être écrite ou si la liste est ouverte (on y tape peut-être).
    func refresh() {
        if saveWork == nil, !TodoPanelController.shared.isVisible { load() }
    }

    func add() {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        items.insert(TodoItem(text: text, done: false), at: 0)
        newText = ""
    }

    func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    func clearDone() { items.removeAll { $0.done } }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func save() {
        saveWork?.cancel()
        saveWork = nil
        var lines = ["# Tâches", ""]
        lines += items.map { "- [\($0.done ? "x" : " ")] \($0.text.replacingOccurrences(of: "\n", with: " "))" }
        NotesStorage.write(lines.joined(separator: "\n") + "\n", to: NotesStorage.todoFile)
    }
}

/// Fenêtre flottante de la liste de tâches.
final class TodoPanelController {
    static let shared = TodoPanelController()
    private var panel: FloatingPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        TodoStore.shared.load()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.focusFirstTextView()
        notify()
    }

    func hide() {
        TodoStore.shared.save()
        panel?.orderOut(nil)
        notify()
    }

    private func makePanel() -> FloatingPanel {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(x: screen.maxX - 360, y: screen.maxY - 500, width: 330, height: 440)
        let panel = FloatingPanel(contentRect: frame)
        panel.minSize = NSSize(width: 260, height: 220)
        panel.setFrameAutosaveName("TouchPresentTasks")

        let glass = GlassView(cornerRadius: 18, tint: Nacre.smoke,
                              fill: NSColor.black.withAlphaComponent(0.35))
        let hosting = NSHostingView(rootView: TodoView(store: .shared, onClose: { [weak self] in self?.hide() }))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        panel.contentView = glass
        return panel
    }

    private func notify() {
        NotificationCenter.default.post(name: .drawingStateChanged, object: nil)
    }
}

// MARK: - Vue

private let todoAccent = Color(red: 0.62, green: 0.60, blue: 1.0)

struct TodoView: View {
    @ObservedObject var store: TodoStore
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checklist").foregroundStyle(todoAccent)
                Text("Tâches").font(.system(size: 15, weight: .semibold))
                (store.remaining == 0 ? Text("tout est fait") : Text("\(store.remaining) à faire"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if store.items.contains(where: \.done) {
                    Button { store.clearDone() } label: { Image(systemName: "checkmark.circle.badge.xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .named("Retirer les tâches terminées")
                }
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .named("Fermer (la liste reste sauvegardée)")
            }
            .font(.system(size: 12, weight: .semibold))
            .background(WindowDragArea())

            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").foregroundStyle(todoAccent)
                TextField("Nouvelle tâche, puis ↩", text: $store.newText)
                    .textFieldStyle(.plain)
                    .onSubmit { store.add() }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))

            if store.items.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "checkmark.seal").font(.system(size: 26)).foregroundStyle(.secondary)
                        Text("Aucune tâche").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach($store.items) { $item in
                            TodoRow(item: $item) { store.remove(item.id) }
                        }
                    }
                }
            }

            HStack(spacing: 5) {
                Image(systemName: "icloud")
                Text("Tâches.md · \(NotesStorage.cloudName)")
            }
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
        }
        .padding(16)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

private struct TodoRow: View {
    @Binding var item: TodoItem
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Button { item.done.toggle() } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(item.done ? todoAccent : Color.secondary)
            }
            .buttonStyle(.plain).named(item.done ? "Rouvrir la tâche" : "Marquer comme faite")
            TextField("", text: $item.text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .strikethrough(item.done)
                .foregroundStyle(item.done ? Color.secondary : Color.primary)
            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tertiary)
            .named("Supprimer")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }
}
