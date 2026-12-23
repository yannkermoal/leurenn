import AppKit
import SwiftUI

/// Les tâches dans le lanceur : « + » en ajoute une, « Mes tâches » les cherche et les coche.
enum LauncherTasks {
    static let addID = "task:add"
    private static let idPrefix = "todo:"

    static func id(of item: LauncherItem) -> UUID? {
        item.id.hasPrefix(idPrefix) ? UUID(uuidString: String(item.id.dropFirst(idPrefix.count))) : nil
    }

    static func row(_ item: TodoItem, keepsOpen: Bool = false, now: Date = Date(), run: @escaping () -> Void) -> LauncherItem {
        let info = item.info, project = ProjectStore.shared.project(tag: info.tag)
        let late = info.isLate(now: now)
        return LauncherItem(id: idPrefix + item.id.uuidString, title: info.title, subtitle: details(info, project: project, now: now), kind: "Tâche",
                            icon: .symbol(late ? "exclamationmark.circle" : "circle", late ? .red : project?.color ?? .green),
                            keepsOpen: keepsOpen, run: run)
    }

    /// « Demain à 14 h · Refonte · chaque semaine »
    private static func details(_ info: TaskInfo, project: Project?, now: Date) -> String {
        [info.when(now: now), project?.name ?? info.tag, info.priority == .normal ? nil : info.priority.label, info.repeats?.label]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// La ligne qui ajoute ce qu'on tape : elle montre ce qui a été compris.
    static func addRow(_ text: String, now: Date = Date(), run: @escaping () -> Void) -> LauncherItem {
        let info = TaskEntry(text, now: now).info
        let understood = details(info, project: ProjectStore.shared.project(tag: info.tag), now: now)
        return LauncherItem(id: addID, title: String(localized: "Ajouter « \(info.title) »"),
                            subtitle: understood.isEmpty ? String(localized: "Sans échéance") : understood,
                            kind: "Tâche", icon: .symbol("plus.circle.fill", .green), keepsOpen: true, run: run)
    }

    static func matching(_ q: String) -> [TodoItem] {
        TodoStore.shared.items.filter { item in
            guard !item.done else { return false }
            let words = Fuzzy.fold(item.info.title + " " + (ProjectStore.shared.project(tag: item.info.tag)?.name ?? item.info.tag ?? ""))
            return q.split(separator: " ").allSatisfy { words.contains($0) }
        }
    }

    /// Ce que l'écran vide du lanceur rappelle : le retard, puis le jour même.
    static func pressing(now: Date = Date()) -> [TodoItem] {
        TodoStore.shared.sections(.all, now: now).filter { [.late, .today].contains($0.group) }.flatMap(\.items)
    }
}
