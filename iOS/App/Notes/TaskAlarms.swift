import Foundation
import UserNotifications

/// Rappelle une tâche à son heure. iOS garde les rappels : ils arrivent même app fermée et loin du Mac.
@MainActor
final class TaskAlarms {
    static let shared = TaskAlarms()

    static let key = "taskReminders"
    static var isAllowed: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    private static let category = "task"
    private nonisolated static let prefix = "task-"

    struct Alarm: Equatable {
        /// La ligne de la tâche. Elle change avec sa date : le rappel d'avant est alors retiré.
        var line: String
        var title: String
        var detail: String
        var date: Date
        var id: String { TaskAlarms.prefix + line }
    }

    /// Les prochains rappels. iOS en garde 64 par app : les plus proches passent d'abord.
    static func plan(_ tasks: [TaskItem], projects: [ProjectTag], now: Date = .now) -> [Alarm] {
        var seen = Set<String>()
        return tasks.compactMap { task -> Alarm? in
            guard !task.line.done, let date = task.info.moment, date > now, seen.insert(task.line.text).inserted else { return nil }
            let project = projects.first { TaskInfo.sameTag($0.tag, task.info.tag) }?.name ?? task.info.tag
            return Alarm(line: task.line.text, title: task.info.title,
                         detail: [task.info.time.map(TaskInfo.clock), project].compactMap { $0 }.joined(separator: " · "), date: date)
        }
        .sorted { $0.date < $1.date }.prefix(60).map { $0 }
    }

    func setUp() {
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(
            identifier: Self.category, actions: TaskAnswer.allCases.map { UNNotificationAction(identifier: $0.rawValue, title: $0.title) }, intentIdentifiers: [])])
    }

    /// Met les rappels d'accord avec la liste. `asks` : iOS peut demander l'autorisation, parce qu'une tâche a une heure.
    func refresh(_ notebook: Notebook, asks: Bool = false) async {
        guard notebook.isLoaded else { return }
        let center = UNUserNotificationCenter.current()
        let alarms = Self.isAllowed ? Self.plan(notebook.tasks, projects: notebook.projects) : []
        let wanted = Set(alarms.map(\.id)), open = Set(notebook.tasks.filter { !$0.line.done }.map { Self.prefix + $0.line.text })
        let waiting = Set(await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) })
        center.removePendingNotificationRequests(withIdentifiers: Array(waiting.subtracting(wanted)))
        // Déjà affichée, mais faite ou reportée depuis : elle n'a plus rien à dire.
        let shown = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(Self.prefix) && !open.contains($0) }
        center.removeDeliveredNotifications(withIdentifiers: shown)
        let new = alarms.filter { !waiting.contains($0.id) }
        guard !new.isEmpty else { return }
        if asks, await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        for alarm in new {
            let content = UNMutableNotificationContent()
            content.title = alarm.title
            content.body = alarm.detail
            content.sound = .default
            content.categoryIdentifier = Self.category
            content.userInfo = ["task": alarm.line]
            let date = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: alarm.date)
            try? await center.add(UNNotificationRequest(identifier: alarm.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: date, repeats: false)))
        }
    }

    /// Un bouton du rappel, app ouverte ou non.
    static func answer(_ answer: TaskAnswer, line: String, in notebook: Notebook, now: Date = .now) async {
        await notebook.load()
        guard let item = notebook.tasks.first(where: { !$0.line.done && $0.line.text == line }) else { return }
        if let moved = answer.moved(item.info, now: now) { await notebook.edit(item) { $0 = moved } } else { await notebook.toggle(item) }
    }
}
