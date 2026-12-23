import AppKit
import Combine
import UserNotifications

/// Rappelle une tâche à son heure, par une notification du Mac. Pendant une présentation, le rappel attend la fin.
final class TaskReminders {
    static let shared = TaskReminders()
    static let category = "task"

    /// Remplace la notification dans les essais.
    static var deliver: ((TodoItem) -> Void)?
    /// Rien ne doit apparaître à l'écran devant un public.
    static var isBusy: () -> Bool = {
        SlideShow.shared.isOn || OverlayManager.shared.isDrawing || OverlayManager.shared.timer.isRunning || DemoMode.shared.isOn
    }

    private var timer: Timer?
    private var watch: AnyCancellable?
    private static let checkedKey = "taskRemindersChecked"
    /// Jusqu'où les rappels ont été donnés. Retenu : une tâche dont l'heure est passée Mac éteint est rappelée au retour.
    private var checked: Date {
        get { UserDefaults.standard.object(forKey: Self.checkedKey) as? Date ?? Date() }
        set { UserDefaults.standard.set(newValue, forKey: Self.checkedKey) }
    }

    func start() {
        if UserDefaults.standard.object(forKey: Self.checkedKey) == nil { checked = Date() }
        watch = TodoStore.shared.$items.debounce(for: .seconds(1), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.schedule() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.schedule() }
    }

    static var categories: Set<UNNotificationCategory> {
        [UNNotificationCategory(identifier: category, actions: TaskAnswer.allCases.map { UNNotificationAction(identifier: $0.rawValue, title: $0.title) },
                                intentIdentifiers: [])]
    }

    /// Donne les rappels dus, puis attend le prochain.
    func schedule(now: Date = Date()) {
        timer?.invalidate()
        timer = nil
        guard Settings.shared.taskReminders else { checked = now; return }
        let open = TodoStore.shared.items.filter { !$0.done && $0.info.moment != nil }
        let due = Self.due(open, since: checked, now: now)
        if Self.isBusy(), !due.isEmpty { return wait(until: now.addingTimeInterval(30)) }
        checked = now
        due.forEach(notify)
        guard let next = open.compactMap(\.info.moment).filter({ $0 > now }).min() else { return }
        askOnce()
        // Au plus une heure à la fois : l'horloge a pu changer (voyage, heure d'été).
        wait(until: min(next, now.addingTimeInterval(3600)))
    }

    /// Les tâches dont l'heure est passée depuis la dernière fois, sans remonter à plus de douze heures.
    static func due(_ items: [TodoItem], since: Date, now: Date) -> [TodoItem] {
        let start = max(since, now.addingTimeInterval(-12 * 3600))
        return items.filter { item in item.info.moment.map { $0 > start && $0 <= now } == true }
    }

    private func wait(until date: Date) {
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in self?.schedule() }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// macOS demande l'autorisation dès qu'une tâche a une heure, pas au moment du premier rappel, qui serait perdu.
    private func askOnce() {
        guard Self.deliver == nil, !UserDefaults.standard.bool(forKey: "taskRemindersAsked") else { return }
        UserDefaults.standard.set(true, forKey: "taskRemindersAsked")
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(_ item: TodoItem) {
        if let deliver = Self.deliver { return deliver(item) }
        let info = item.info, project = ProjectStore.shared.project(tag: info.tag)?.name ?? info.tag
        let content = UNMutableNotificationContent()
        content.title = info.title
        content.body = [info.when(), project].compactMap { $0 }.joined(separator: " · ")
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.userInfo = ["task": item.text]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "task-" + item.text, content: content, trigger: nil)) { error in
            guard error != nil else { return }
            // Notifications refusées : la petite notification en verre de Leurenn.
            DispatchQueue.main.async {
                Toast.show(icon: "bell.fill", title: content.title, message: content.body,
                           primary: (TaskAnswer.done.title, { Self.answer(TaskAnswer.done.rawValue, item.text) }),
                           secondary: (TaskAnswer.hour.title, { Self.answer(TaskAnswer.hour.rawValue, item.text) }), autoHide: 60)
            }
        }
    }

    /// Réponse à une notification. Un simple clic ouvre la liste.
    static func answer(_ action: String, _ text: String, now: Date = Date()) {
        TodoStore.shared.refresh()
        let store = TodoStore.shared
        guard let answer = TaskAnswer(rawValue: action) else { return TodoPanelController.shared.show(.today) }
        guard let item = store.items.first(where: { $0.text == text && !$0.done }) else { return }
        if let moved = answer.moved(item.info, now: now) { store.edit(item.id) { $0 = moved } } else { store.toggle(item.id) }
        store.save()
    }
}
