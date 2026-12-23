import AppKit
import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case day, history, projects
    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: return String(localized: "Journée")
        case .history: return String(localized: "Historique")
        case .projects: return String(localized: "Projets")
        }
    }
    var icon: String {
        switch self {
        case .day: return "sun.max"
        case .history: return "calendar"
        case .projects: return "folder"
        }
    }
}

/// Données du tableau de bord « Ma journée ».
final class DashboardModel: ObservableObject {
    static let shared = DashboardModel()

    @Published var tab: DashboardTab = .day { didSet { reload() } }
    /// Jour affiché (0 = aujourd'hui, -1 = hier…).
    @Published var offset = 0 { didSet { reload() } }
    @Published var stats = DayStats(log: DayLog(day: ""), segments: [])
    @Published private(set) var date = Date()
    @Published var periodKind: PeriodKind = .week { didSet { reload() } }
    @Published var periodOffset = 0 { didSet { reload() } }
    @Published var period: PeriodStats?
    /// Projet en cours de modification (copie de travail).
    @Published var draft: Project?
    @Published var draftRate = ""
    @Published var newRule = ""
    @Published var colorByProject = false
    @Published var showAllEntries = false
    /// Segments des 30 derniers jours, lus à l'ouverture de l'éditeur de projet.
    private(set) var recentSegments: [ActivitySegment] = []
    private var observers: [Any] = []
    var isVisible = false

    init() {
        for name in [Notification.Name.activityUpdated, .settingsChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                guard let self, self.isVisible, self.draft == nil else { return }
                // Aujourd'hui change toutes les 5 s ; une période passée ne change pas.
                if self.tab == .day ? self.offset == 0 : self.periodOffset == 0 { self.reload() }
            })
        }
    }

    var isToday: Bool { offset == 0 }
    var dayID: String { ActivityStore.dayID(date) }

    func reload() {
        let tracker = ActivityTracker.shared
        date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        if tab == .day {
            if isToday {
                stats = DayStats(log: tracker.log, segments: tracker.segments)
            } else {
                let log = ActivityStore.load(ActivityStore.dayID(date))
                stats = DayStats(log: log, segments: log.segments)
            }
        } else {
            period = PeriodStats(kind: periodKind, offset: periodOffset, today: tracker.log, todaySegments: tracker.segments)
        }
    }

    func open(day: Date) {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                                   to: Calendar.current.startOfDay(for: day)).day ?? 0
        offset = min(0, days)
        tab = .day
    }

    var dayTitle: String {
        if offset == 0 { return String(localized: "Aujourd'hui") }
        if offset == -1 { return String(localized: "Hier") }
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        f.dateFormat = AppLanguage.isEnglish ? "EEEE, MMMM d" : "EEEE d MMMM"
        return f.string(from: date).capitalized(with: f.locale)
    }

    func setCategory(_ category: ActivityCategory?, for key: ActivityKey) {
        var overrides = Settings.shared.categoryOverrides
        overrides[key.id] = category?.rawValue
        Settings.shared.categoryOverrides = overrides
        reload()
    }

    /// Attribue un bloc de l'historique à un projet (nil : laisser les règles décider, « - » : aucun).
    func assign(_ entry: TimeEntry, to project: String?) {
        ActivityTracker.shared.assign(project: project, from: entry.start, to: entry.end, day: dayID)
        reload()
    }

    // MARK: Projets

    func edit(_ project: Project) {
        draft = project
        draftRate = project.hourlyRate == 0 ? "" : Billing.hours(project.hourlyRate).replacingOccurrences(of: ",00", with: "")
        newRule = ""
        recentSegments = PeriodStats.lastDays(30, today: ActivityTracker.shared.log,
                                             todaySegments: ActivityTracker.shared.segments)
        tab = .projects
    }

    func newProject(rule: String? = nil, name: String = "") {
        var project = Project(name: name, colorIndex: ProjectStore.shared.projects.count)
        if let rule { project.rules = [rule] }
        edit(project)
    }

    func addRuleToDraft(_ rule: String) {
        let r = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty, draft != nil, !(draft!.rules.contains { $0.lowercased() == r.lowercased() }) else { return }
        draft!.rules.append(r)
        newRule = ""
    }

    func saveDraft() {
        guard var project = draft else { return }
        project.name = project.name.trimmingCharacters(in: .whitespaces)
        if project.name.isEmpty { project.name = String(localized: "Projet sans nom") }
        project.hourlyRate = Double(draftRate.replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)) ?? 0
        let store = ProjectStore.shared
        // Les corrections faites dans le lanceur pendant la modification sont gardées.
        project.links = store.project(id: project.id)?.links ?? project.links
        if store.project(id: project.id) == nil { store.projects.append(project) } else { store.update(project) }
        for rule in project.rules { store.addRule(rule, to: project.id) }
        draft = nil
        reload()
    }

    func deleteDraft() {
        if let id = draft?.id { ProjectStore.shared.delete(id) }
        draft = nil
        reload()
    }

    /// Exporte le résumé Markdown du jour affiché et le montre dans le Finder.
    func exportSummary() {
        let log: DayLog
        if isToday {
            var today = ActivityTracker.shared.log
            today.segments = ActivityTracker.shared.segments
            log = today
        } else {
            log = ActivityStore.load(ActivityStore.dayID(date))
        }
        ActivityReport.write(log)
        NSWorkspace.shared.activateFileViewerSelecting([ActivityReport.folder.appendingPathComponent(log.day + ".md")])
    }

    func exportBilling() {
        guard let period else { return }
        NSWorkspace.shared.activateFileViewerSelecting([Billing.export(period)])
    }
}

/// Fenêtre flottante du tableau de bord.
final class DashboardController {
    static let shared = DashboardController()
    private var panel: FloatingPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        let model = DashboardModel.shared
        model.isVisible = true
        model.offset = 0
        model.periodOffset = 0
        model.reload()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func hide() {
        DashboardModel.shared.isVisible = false
        panel?.orderOut(nil)
    }

    private func makePanel() -> FloatingPanel {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 640, height: min(820, screen.height - 40))
        let frame = NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                           width: size.width, height: size.height)
        let panel = FloatingPanel(contentRect: frame)
        panel.minSize = NSSize(width: 560, height: 480)
        panel.level = .normal
        panel.setFrameAutosaveName("TouchPresentDashboard2")
        panel.contentView = Self.makeContent(model: .shared, onClose: { [weak self] in self?.hide() })
        return panel
    }

    static func makeContent(model: DashboardModel, onClose: @escaping () -> Void) -> NSView {
        let glass = GlassView(cornerRadius: 24, tint: Nacre.smoke,
                              fill: NSColor.black.withAlphaComponent(0.42))
        let hosting = NSHostingView(rootView: DashboardView(model: model, focus: .shared, projects: .shared, onClose: onClose))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        return glass
    }
}

// MARK: - Vue principale

struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var focus: FocusController
    @ObservedObject var projects: ProjectStore
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 14) {
                    switch model.tab {
                    case .day: DayTab(model: model, focus: focus)
                    case .history: HistoryTab(model: model)
                    case .projects:
                        if model.draft != nil { ProjectEditor(model: model) } else { ProjectsTab(model: model) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.never)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(brandColor.gradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ma journée").font(.system(size: 16, weight: .semibold))
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                trackingPill
                GlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        if model.draft == nil {
                            NavButton(icon: "chevron.left", help: String(localized: "Précédent")) { step(-1) }
                            NavButton(icon: "chevron.right", help: String(localized: "Suivant")) { step(1) }
                                .disabled(isCurrent).opacity(isCurrent ? 0.4 : 1)
                        }
                        NavButton(icon: "xmark", help: String(localized: "Fermer"), action: onClose)
                    }
                }
            }
            .background(WindowDragArea())
            HStack(spacing: 8) {
                TabPicker(selection: $model.tab)
                Spacer()
                if model.tab != .day && model.draft == nil {
                    Picker("", selection: $model.periodKind) {
                        ForEach(PeriodKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
            }
        }
    }

    private var subtitle: String {
        if model.tab == .day { return model.dayTitle }
        return model.period?.title ?? ""
    }

    private var isCurrent: Bool { model.tab == .day ? model.isToday : model.periodOffset == 0 }

    private func step(_ delta: Int) {
        if model.tab == .day { model.offset = min(0, model.offset + delta) } else {
            model.periodOffset = min(0, model.periodOffset + delta)
        }
    }

    private var trackingPill: some View {
        let on = Settings.shared.trackTime
        return Button { Settings.shared.trackTime.toggle() } label: {
            HStack(spacing: 5) {
                Circle().fill(on ? Color.green : Color.orange).frame(width: 6, height: 6)
                Text(on ? String(localized: "Suivi actif") : String(localized: "Suivi en pause"))
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(on ? String(localized: "Mettre le suivi en pause") : String(localized: "Reprendre le suivi"))
    }
}

// MARK: - Onglet Journée

private struct DayTab: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var focus: FocusController
    private var stats: DayStats { model.stats }

    var body: some View {
        let entries = DayStats.entries(stats.segments)
        let byProject = DayStats.byProject(stats.segments)
        tiles
        if model.isToday {
            focusCard
            Card(title: String(localized: "À faire aujourd'hui"), icon: "checklist") { TodayTasks() }
        }
        Card(title: String(localized: "Chronologie"), icon: "calendar.day.timeline.left") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("", selection: $model.colorByProject) {
                    Text("Catégories").tag(false)
                    Text("Projets").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.mini)
                TimelineBar(segments: stats.segments, blocks: stats.blocks, color: { seg in
                    model.colorByProject
                        ? (ProjectStore.shared.project(for: seg)?.color ?? Color.white.opacity(0.18))
                        : seg.key.category.color
                })
            }
        }
        if byProject.contains(where: { $0.project != nil }) || !ProjectStore.shared.active.isEmpty {
            ProjectsCard(model: model, lines: byProject.map { BillingLine(project: $0.project, time: $0.time) },
                         total: stats.activeTime)
        }
        if !stats.byCategory.isEmpty { CategoriesCard(byCategory: stats.byCategory, total: stats.activeTime) }
        if !stats.byItem.isEmpty { AppsCard(model: model, items: Array(stats.byItem.prefix(12))) }
        if !entries.isEmpty { entriesCard(entries) }
        if stats.activeTime == 0 { emptyState }
        footer
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            ScoreTile(score: stats.score, hasData: stats.activeTime >= 300)
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    StatTile(icon: "clock", color: .blue, title: String(localized: "Temps actif"), value: DayStats.format(stats.activeTime),
                             detail: goalText(stats.activeTime, Settings.shared.workGoalHours) ?? rangeText,
                             progress: goal(stats.activeTime, Settings.shared.workGoalHours))
                    StatTile(icon: "scope", color: brandColor, title: String(localized: "Concentration"), value: DayStats.format(stats.focusTime),
                             detail: goalText(stats.focusTime, Settings.shared.focusGoalHours) ?? String(localized: "\(percent(stats.focusTime)) du temps"),
                             progress: goal(stats.focusTime, Settings.shared.focusGoalHours))
                }
                HStack(spacing: 10) {
                    StatTile(icon: "arrow.triangle.swap", color: .orange, title: String(localized: "Changements"),
                             value: "\(stats.switches)", detail: String(localized: "\(stats.switchesPerHour) par heure"))
                    StatTile(icon: "hand.raised", color: .pink, title: String(localized: "Distractions"),
                             value: DayStats.format(stats.distractionTime), detail: String(localized: "\(percent(stats.distractionTime)) du temps"))
                }
            }
        }
    }

    /// Avancement vers l'objectif du jour (réglages › Suivi du temps), nil sans objectif.
    private func goal(_ t: TimeInterval, _ hours: Double) -> Double? {
        hours > 0 ? min(1, t / (hours * 3600)) : nil
    }

    private func goalText(_ t: TimeInterval, _ hours: Double) -> String? {
        guard hours > 0 else { return nil }
        let goal = hours.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(hours)) h" : String(format: "%.1f h", hours).replacingOccurrences(of: ".", with: AppLanguage.isEnglish ? "." : ",")
        return t >= hours * 3600 ? String(localized: "Objectif de \(goal) atteint") : String(localized: "\(Int(t / (hours * 36))) % de \(goal)")
    }

    private func percent(_ t: TimeInterval) -> String {
        stats.activeTime > 0 ? "\(Int(t / stats.activeTime * 100)) %" : "—"
    }

    private var rangeText: String {
        guard let first = stats.first, let last = stats.last else { return "—" }
        return "\(DayStats.hourFormatter.string(from: first)) → \(DayStats.hourFormatter.string(from: last))"
    }

    private var focusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: focus.isOnBreak ? "cup.and.saucer.fill" : "scope")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill((focus.isOnBreak ? Color.teal : brandColor).gradient))
            if focus.isInSession {
                VStack(alignment: .leading, spacing: 2) {
                    Text(focus.task ?? String(localized: "Session en cours")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(PresentationTimer.format(Int(focus.sessionRemaining.rounded(.up)))) restantes sur \(focus.sessionMinutes) min")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Pause") { focus.startBreak() }.modifier(FocusButton(prominent: false))
                Button("Arrêter") { focus.stopSession() }.modifier(FocusButton(prominent: true))
            } else if focus.isOnBreak {
                VStack(alignment: .leading, spacing: 2) {
                    Text("En pause").font(.system(size: 13, weight: .semibold))
                    Text("\(PresentationTimer.format(Int(focus.breakRemaining.rounded(.up)))) restantes")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Reprendre") { focus.endBreak(early: true) }.modifier(FocusButton(prominent: true))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Session de concentration").font(.system(size: 13, weight: .semibold))
                    Text(Settings.shared.blockDistractions ? String(localized: "Les distractions seront interceptées") : String(localized: "Minuteur dans la barre des menus"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                ForEach([25, 50, 90], id: \.self) { minutes in
                    Button("\(minutes) min") { focus.startSession(minutes: minutes) }
                        .modifier(FocusButton(prominent: minutes == Settings.shared.focusMinutes))
                }
            }
        }
        .padding(12)
        .modifier(GroupFill(cornerRadius: 18, color: Color.white.opacity(0.06)))
    }

    // Chronologie détaillée, comme l'historique de Rize : blocs, fenêtres, projet de chaque bloc.
    private func entriesCard(_ entries: [TimeEntry]) -> some View {
        let shown = model.showAllEntries ? entries.reversed() : Array(entries.reversed().prefix(15))
        return Card(title: String(localized: "Historique détaillé"), icon: "list.bullet.rectangle",
                    trailing: String(localized: "Cliquez sur un projet pour le changer")) {
            VStack(spacing: 2) {
                ForEach(shown) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(DayStats.hourFormatter.string(from: entry.start))\n\(DayStats.hourFormatter.string(from: entry.end))")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: 36, alignment: .leading)
                        ItemIcon(key: entry.key)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.key.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                if let domain = entry.domain, domain != entry.key.title {
                                    Text(domain).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                                }
                            }
                            if let title = entry.titles.first {
                                Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 6)
                        ProjectChip(project: entry.project, manual: entry.manual) { choice in model.assign(entry, to: choice) }
                        Text(DayStats.format(entry.duration))
                            .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .padding(.vertical, 5)
                    Divider().opacity(0.4)
                }
                if entries.count > 15 {
                    Button(model.showAllEntries ? String(localized: "Afficher moins") : String(localized: "Afficher les \(entries.count) blocs")) {
                        model.showAllEntries.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .padding(.top, 6)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "hourglass").font(.system(size: 26)).foregroundStyle(.secondary)
            Text(model.isToday ? String(localized: "La journée commence") : String(localized: "Aucune activité ce jour-là"))
                .font(.system(size: 13, weight: .semibold))
            Text(model.isToday
                 ? String(localized: "Leurenn note automatiquement le temps passé dans chaque app. Revenez dans quelques minutes.")
                 : String(localized: "Le suivi n'était pas actif."))
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock")
            Text(Settings.shared.dailySummary
                 ? String(localized: "Détails gardés sur ce Mac · synthèse dans \(NotesStorage.cloudName) › Journal")
                 : String(localized: "Tout reste sur ce Mac"))
            Spacer()
            Button { model.exportSummary() } label: { Label("Synthèse Markdown", systemImage: "square.and.arrow.up") }
                .buttonStyle(.borderless)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

// MARK: - Onglet Historique

private struct HistoryTab: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        if let period = model.period {
            HStack(spacing: 10) {
                StatTile(icon: "clock", color: .blue, title: String(localized: "Temps actif"), value: DayStats.format(period.activeTime),
                         detail: period.activeDays > 0
                            ? String(localized: "\(DayStats.format(period.activeTime / Double(period.activeDays))) par jour") : "—")
                StatTile(icon: "scope", color: brandColor, title: String(localized: "Concentration"), value: DayStats.format(period.focusTime),
                         detail: period.activeTime > 0 ? String(localized: "\(Int(period.focusTime / period.activeTime * 100)) % du temps") : "—")
                StatTile(icon: "gauge.with.dots.needle.67percent", color: .green, title: String(localized: "Score moyen"),
                         value: period.score > 0 ? "\(period.score)" : "—", detail: String(localized: "sur 100"))
                StatTile(icon: "calendar", color: .orange, title: String(localized: "Jours actifs"), value: "\(period.activeDays)",
                         detail: String(localized: "sur \(period.days.count)"))
            }
            Card(title: String(localized: "Jour par jour"), icon: "chart.bar", trailing: String(localized: "Cliquez sur un jour pour l'ouvrir")) {
                DayBars(period: period) { model.open(day: $0) }
            }
            let segments = period.segments
            let lines = Billing.lines(segments)
            if lines.contains(where: { $0.project != nil }) || !ProjectStore.shared.active.isEmpty {
                ProjectsCard(model: model, lines: lines, total: period.activeTime)
            }
            let stats = DayStats(log: DayLog(day: ""), segments: segments)
            if !stats.byCategory.isEmpty { CategoriesCard(byCategory: stats.byCategory, total: stats.activeTime) }
            if !stats.byItem.isEmpty { AppsCard(model: model, items: Array(stats.byItem.prefix(12))) }
            if period.activeTime == 0 {
                Text("Aucune activité enregistrée sur cette période.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(24)
            }
        }
    }
}

/// Barres du temps actif par jour, avec la part de concentration.
private struct DayBars: View {
    let period: PeriodStats
    let open: (Date) -> Void

    var body: some View {
        let maxTime = max(3600, period.days.map(\.stats.activeTime).max() ?? 0)
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        f.dateFormat = period.kind == .week ? "EEE d" : "d"
        return HStack(alignment: .bottom, spacing: period.kind == .week ? 10 : 3) {
            ForEach(Array(period.days.enumerated()), id: \.offset) { _, day in
                Button { open(day.date) } label: {
                    VStack(spacing: 5) {
                        if period.kind == .week {
                            Text(day.stats.activeTime >= 60 ? DayStats.format(day.stats.activeTime) : "")
                                .font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.06))
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(0.22))
                                .frame(height: 120 * CGFloat(day.stats.activeTime / maxTime))
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(brandColor.gradient)
                                .frame(height: 120 * CGFloat(day.stats.focusTime / maxTime))
                        }
                        .frame(height: 120)
                        Text(f.string(from: day.date))
                            .font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(f.string(from: day.date)) · \(DayStats.format(day.stats.activeTime)) actives · score \(day.stats.score)")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 20)
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 12) {
                Legend(color: brandColor, text: String(localized: "Concentration"))
                Legend(color: Color.white.opacity(0.22), text: String(localized: "Temps actif"))
            }
        }
    }
}

private struct Legend: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 6)
            Text(text).font(.system(size: 10)).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Onglet Projets

private struct ProjectsTab: View {
    @ObservedObject var model: DashboardModel
    /// Liste « Temps sans projet » dépliée au-delà des premières lignes.
    @ViewState private var showAllUnassigned = false
    /// Lignes montrées d'emblée dans « Temps sans projet ».
    static let unassignedShown = 8

    var body: some View {
        let lines = model.period.map { Billing.lines($0.segments) } ?? []
        let total = lines.reduce(0.0) { $0 + $1.amount }
        let billedTime = lines.filter { $0.project?.billable == true }.reduce(0.0) { $0 + $1.time }
        HStack(spacing: 10) {
            StatTile(icon: "eurosign.circle", color: .green, title: String(localized: "Facturable"), value: Billing.money(total),
                     detail: String(localized: "sur la période"))
            StatTile(icon: "clock.badge.checkmark", color: brandColor, title: String(localized: "Temps facturable"),
                     value: DayStats.format(billedTime), detail: String(localized: "\(ProjectStore.shared.active.count) projet(s)"))
            StatTile(icon: "questionmark.folder", color: .orange, title: String(localized: "Sans projet"),
                     value: DayStats.format(lines.first { $0.project == nil }?.time ?? 0), detail: String(localized: "à attribuer"))
        }
        let projects = ProjectStore.shared.projects
        if projects.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "folder.badge.plus").font(.system(size: 28)).foregroundStyle(.secondary)
                Text("Créez votre premier projet").font(.system(size: 13, weight: .semibold))
                Text("Ajoutez des règles (site, app ou mot du titre de la fenêtre) : le temps correspondant sera compté et facturé automatiquement.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                Button("Nouveau projet") { model.newProject() }.modifier(FocusButton(prominent: true))
            }
            .padding(28)
            .frame(maxWidth: .infinity)
            .modifier(GroupFill(cornerRadius: 18, color: Color.white.opacity(0.06)))
        } else {
            VStack(spacing: 8) {
                ForEach(projects.sorted { !$0.archived && $1.archived }) { project in
                    ProjectRow(project: project, line: lines.first { $0.project?.id == project.id }) { model.edit(project) }
                }
            }
            HStack {
                Button { model.newProject() } label: { Label("Nouveau projet", systemImage: "plus") }
                    .modifier(FocusButton(prominent: false))
                Spacer()
                Button { model.exportBilling() } label: { Label("Exporter la facturation", systemImage: "square.and.arrow.up") }
                    .modifier(FocusButton(prominent: true))
                    .help("Synthèse Markdown et relevé détaillé CSV dans \(NotesStorage.cloudName) › Facturation")
            }
        }
        if let all = model.period.map({ DayStats.unassigned($0.segments) }), !all.isEmpty, !projects.isEmpty {
            // Tout ce qui reste à attribuer : la somme des lignes et du reliquat égale la tuile « Sans projet ».
            let split = DayStats.splitUnassigned(all)
            let unassigned = showAllUnassigned ? split.listed : Array(split.listed.prefix(Self.unassignedShown))
            Card(title: String(localized: "Temps sans projet"), icon: "questionmark.folder", trailing: String(localized: "Attribuez un site ou une app à un projet")) {
                VStack(spacing: 6) {
                    ForEach(unassigned, id: \.rule) { item in
                        HStack(spacing: 10) {
                            ItemIcon(key: item.key)
                            Text(ProjectStore.label(for: item.rule)).font(.system(size: 12)).lineLimit(1)
                            Spacer()
                            Text(DayStats.format(item.time)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                            Menu {
                                ForEach(ProjectStore.shared.active) { p in
                                    Button(p.name) { ProjectStore.shared.addRule(item.rule, to: p.id); model.reload() }
                                }
                                Divider()
                                Button("Nouveau projet…") { model.newProject(rule: item.rule, name: item.key.title) }
                            } label: {
                                Text("Attribuer").font(.system(size: 11, weight: .semibold))
                            }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                    if split.listed.count > Self.unassignedShown {
                        let rest = split.listed.dropFirst(Self.unassignedShown)
                        let restTime = DayStats.format(rest.reduce(0) { $0 + $1.time })
                        Button(showAllUnassigned ? String(localized: "Afficher moins")
                               : String(localized: "Afficher les \(rest.count) autres · \(restTime)")) {
                            showAllUnassigned.toggle()
                        }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(brandColor)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
                    }
                    if split.small.count > 0 {
                        Text(split.small.count > 1
                             ? String(localized: "\(split.small.count) autres de moins d'une minute : \(DayStats.format(split.small.time)) en tout.")
                             : String(localized: "1 autre de moins d'une minute."))
                            .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

extension DayStats {
    typealias Unassigned = (rule: String, key: ActivityKey, time: TimeInterval)

    /// Sites (domaines) et apps qui ne comptent pour aucun projet, du plus long au plus court : tous,
    /// pour que rien de ce qui reste à attribuer ne soit caché.
    static func unassigned(_ segments: [ActivitySegment]) -> [Unassigned] {
        var times: [String: (ActivityKey, TimeInterval)] = [:]
        for seg in segments where ProjectStore.shared.project(for: seg) == nil {
            let rule = ProjectStore.rule(for: seg.key, domain: seg.domain)
            times[rule, default: (seg.key, 0)].1 += seg.duration
        }
        return times.map { ($0.key, $0.value.0, $0.value.1) }.filter { $0.2 > 0 }
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
    }

    /// Les lignes à montrer (une minute ou plus) et le reliquat des passages plus brefs, résumé en une ligne.
    static func splitUnassigned(_ all: [Unassigned]) -> (listed: [Unassigned], small: (count: Int, time: TimeInterval)) {
        let small = all.filter { $0.time < 60 }
        return (all.filter { $0.time >= 60 }, (small.count, small.reduce(0) { $0 + $1.time }))
    }
}

private struct ProjectRow: View {
    let project: Project
    let line: BillingLine?
    let edit: () -> Void

    var body: some View {
        Button(action: edit) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(project.color.gradient)
                    .frame(width: 30, height: 30)
                    .overlay(Text(String(project.name.prefix(1)).uppercased())
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(project.name).font(.system(size: 13, weight: .semibold))
                        if !project.client.isEmpty {
                            Text(project.client).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        if project.archived {
                            Text("archivé").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.white.opacity(0.1)))
                        }
                    }
                    Text(project.rules.isEmpty ? String(localized: "Aucune règle : attribuez des blocs à la main")
                         : project.rules.map(ProjectStore.label(for:)).joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DayStats.format(line?.time ?? 0)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                    Text(project.billable && project.hourlyRate > 0
                         ? "\(Billing.money(line?.amount ?? 0)) · \(Billing.money(project.hourlyRate))/h" : String(localized: "non facturé"))
                        .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .contentShape(Rectangle())
            .modifier(GroupFill(cornerRadius: 16, color: Color.white.opacity(0.06)))
            .opacity(project.archived ? 0.6 : 1)
        }
        .buttonStyle(.plain)
    }
}

/// Création ou modification d'un projet : nom, client, taux, règles.
private struct ProjectEditor: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        if let draft = model.draft {
            let binding = Binding(get: { model.draft ?? draft }, set: { model.draft = $0 })
            let isNew = ProjectStore.shared.project(id: draft.id) == nil
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button { model.draft = nil } label: { Label("Projets", systemImage: "chevron.left") }
                        .buttonStyle(.borderless).font(.system(size: 12))
                    Spacer()
                    Text(isNew ? String(localized: "Nouveau projet") : String(localized: "Modifier le projet")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Enregistrer") { model.saveDraft() }.modifier(FocusButton(prominent: true))
                        .keyboardShortcut(.defaultAction)
                }
                Card(title: String(localized: "Projet"), icon: "folder") {
                    VStack(alignment: .leading, spacing: 10) {
                        Field(label: String(localized: "Nom")) { TextField("Site de Dupont & Fils", text: binding.name) }
                        Field(label: String(localized: "Client")) { TextField("Dupont & Fils (facultatif)", text: binding.client) }
                        Field(label: String(localized: "Taux horaire")) {
                            HStack(spacing: 4) {
                                TextField("0", text: $model.draftRate).frame(width: 70)
                                Text("€ / h").foregroundStyle(.secondary)
                                Spacer()
                                Toggle("Facturable", isOn: binding.billable).toggleStyle(.switch).controlSize(.mini)
                            }
                        }
                        Field(label: String(localized: "Couleur")) {
                            HStack(spacing: 8) {
                                ForEach(Project.colors.indices, id: \.self) { i in
                                    Button { model.draft?.colorIndex = i } label: {
                                        Circle().fill(Project.colors[i]).frame(width: 16, height: 16)
                                            .padding(3)
                                            .overlay(Circle().stroke(Color.white.opacity(draft.colorIndex == i ? 0.9 : 0), lineWidth: 1.5))
                                    }
                                    .buttonStyle(.plain).named("Couleur \(i + 1)")
                                }
                            }
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                }
                rulesCard(draft)
                foldersCard(draft)
                HStack {
                    if !isNew {
                        Button(draft.archived ? String(localized: "Désarchiver") : String(localized: "Archiver")) { model.draft?.archived.toggle() }
                            .modifier(FocusButton(prominent: false))
                        Button("Supprimer le projet", role: .destructive) { model.deleteDraft() }
                            .buttonStyle(.borderless).font(.system(size: 12)).foregroundStyle(.red)
                    }
                    Spacer()
                    Text("Le temps déjà attribué à la main reste attribué.")
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func rulesCard(_ draft: Project) -> some View {
        Card(title: String(localized: "Ce qui compte pour ce projet"), icon: "line.3.horizontal.decrease.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Un site (« github.com/dupont »), une app (« Figma ») ou un mot présent dans le titre de la fenêtre (nom du dossier, du dépôt, du document…).")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(draft.rules, id: \.self) { rule in
                    HStack {
                        Image(systemName: rule.contains(".") && !rule.contains(" ") ? "globe" : "textformat")
                            .foregroundStyle(.secondary).frame(width: 16)
                        Text(ProjectStore.label(for: rule)).font(.system(size: 12))
                        if ProjectStore.label(for: rule) != rule {
                            Text(rule).font(.system(size: 10)).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button { model.draft?.rules.removeAll { $0 == rule } } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain).named("Retirer « \(rule) »")
                    }
                }
                HStack(spacing: 8) {
                    TextField("Ajouter une règle, puis ↩", text: $model.newRule)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.addRuleToDraft(model.newRule) }
                    Button("Ajouter") { model.addRuleToDraft(model.newRule) }.modifier(FocusButton(prominent: false))
                }
                let suggestions = self.suggestions(draft)
                if !suggestions.isEmpty {
                    Text("Sites et apps récents").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    FlowChips(items: suggestions) { model.addRuleToDraft($0) }
                }
                let matched = matchedTime(draft)
                Text(matched > 0 ? String(localized: "Ces règles correspondent à \(DayStats.format(matched)) sur les 30 derniers jours.")
                     : String(localized: "Aucune activité ne correspond encore sur les 30 derniers jours."))
                    .font(.system(size: 11)).foregroundStyle(matched > 0 ? Color.green : Color.secondary)
            }
        }
    }

    private func foldersCard(_ draft: Project) -> some View {
        Card(title: String(localized: "Documents, réunions et tâches"), icon: "link") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Tapez le nom du projet dans le lanceur : tout ce qui lui est rattaché s'affiche. Rien n'est envoyé, sauf si vous interrogez l'IA sur ce projet.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(draft.folders, id: \.self) { path in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary).frame(width: 16)
                        Text((path as NSString).lastPathComponent).font(.system(size: 12)).lineLimit(1)
                        Text((path as NSString).abbreviatingWithTildeInPath).font(.system(size: 10)).foregroundStyle(.tertiary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { model.draft?.folders.removeAll { $0 == path } } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain).named("Retirer « \((path as NSString).lastPathComponent) »")
                    }
                }
                Button {
                    let chosen = ProjectLinks.chooseFolders(for: draft.name)
                    model.draft?.folders += chosen.filter { !draft.folders.contains($0) }
                } label: { Label("Ajouter un dossier…", systemImage: "folder.badge.plus") }
                    .modifier(FocusButton(prominent: false))
                let words = ProjectLinks.terms(of: draft).map { "« \($0.shown) »" }.joined(separator: ", ")
                Text(words.isEmpty ? String(localized: "Donnez au projet un nom d'au moins trois lettres pour y rattacher ce qui le cite.")
                     : String(localized: "Réunions, tâches, post-it, rendez-vous et documents des bibliothèques y vont aussi quand ils citent \(words)."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recentSegments: [ActivitySegment] { model.recentSegments }

    private func suggestions(_ draft: Project) -> [String] {
        var times: [String: TimeInterval] = [:]
        for seg in recentSegments {
            times[ProjectStore.rule(for: seg.key, domain: seg.domain), default: 0] += seg.duration
        }
        let existing = Set(draft.rules.map { $0.lowercased() })
        return times.filter { $0.value >= 120 && !existing.contains($0.key) }
            .sorted { $0.value > $1.value }.prefix(14).map(\.key)
    }

    private func matchedTime(_ draft: Project) -> TimeInterval {
        recentSegments.reduce(0) { total, seg in
            total + (draft.matches(seg.haystack) ? seg.duration : 0)
        }
    }
}

private struct Field<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 10) {
            Text(label).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            content
        }
    }
}

/// Puces cliquables qui passent à la ligne.
private struct FlowChips: View {
    let items: [String]
    let action: (String) -> Void

    var body: some View {
        // Rangées de 3 à 4 puces selon la longueur (sans mise en page personnalisée pour rester compatible macOS 13).
        let rows = items.reduce(into: [[String]]()) { rows, item in
            let label = ProjectStore.label(for: item)
            if let last = rows.last, last.map(ProjectStore.label(for:)).joined().count + label.count < 52, last.count < 4 {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 6) {
                    ForEach(rows[i], id: \.self) { item in
                        Button { action(item) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                                Text(ProjectStore.label(for: item)).lineLimit(1)
                            }
                            .font(.system(size: 11))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - Cartes partagées

/// Temps et montant par projet.
private struct ProjectsCard: View {
    @ObservedObject var model: DashboardModel
    let lines: [BillingLine]
    let total: TimeInterval

    var body: some View {
        let amount = lines.reduce(0.0) { $0 + $1.amount }
        Card(title: String(localized: "Projets"), icon: "folder", trailing: amount > 0 ? String(localized: "Facturable : \(Billing.money(amount))") : nil) {
            VStack(spacing: 8) {
                ForEach(lines.filter { $0.time >= 60 }) { line in
                    HStack(spacing: 10) {
                        Circle().fill(line.project?.color ?? Color.white.opacity(0.25)).frame(width: 9, height: 9)
                        Text(line.project?.name ?? String(localized: "Sans projet")).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(line.project == nil ? .secondary : .primary)
                        if let client = line.project?.client, !client.isEmpty {
                            Text(client).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        if line.amount > 0 {
                            Text(Billing.money(line.amount)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.green)
                        }
                        Text(DayStats.format(line.time)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 60, alignment: .trailing)
                    }
                    GeometryReader { geo in
                        Capsule().fill((line.project?.color ?? Color.white.opacity(0.25)).opacity(0.85))
                            .frame(width: max(4, geo.size.width * CGFloat(line.time / max(total, 1))))
                    }
                    .frame(height: 4)
                }
                HStack {
                    Spacer()
                    Button { model.tab = .projects } label: { Label("Gérer les projets", systemImage: "folder.badge.gearshape") }
                        .buttonStyle(.borderless).font(.system(size: 11))
                }
            }
        }
    }
}

private struct CategoriesCard: View {
    let byCategory: [(category: ActivityCategory, time: TimeInterval)]
    let total: TimeInterval

    var body: some View {
        Card(title: String(localized: "Catégories"), icon: "square.stack.3d.up") {
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(byCategory, id: \.category) { entry in
                            Rectangle().fill(entry.category.color)
                                .frame(width: max(2, (geo.size.width - CGFloat(byCategory.count) * 2)
                                    * CGFloat(entry.time / max(total, 1))))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    ForEach(byCategory, id: \.category) { entry in
                        HStack(spacing: 7) {
                            Circle().fill(entry.category.color).frame(width: 8, height: 8)
                            Text(entry.category.title).font(.system(size: 12))
                            if entry.category.kind == .distraction {
                                Image(systemName: "hand.raised.fill").font(.system(size: 8)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Text(DayStats.format(entry.time)).font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct AppsCard: View {
    @ObservedObject var model: DashboardModel
    let items: [UsageItem]

    var body: some View {
        let top = items.first?.time ?? 1
        Card(title: String(localized: "Apps et sites"), icon: "app.badge", trailing: String(localized: "Clic sur la catégorie : catégorie et projet")) {
            VStack(spacing: 6) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        ItemIcon(key: item.key)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.key.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                menu(item)
                                Spacer(minLength: 4)
                                Text(DayStats.format(item.time)).font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { geo in
                                Capsule().fill(item.category.color.opacity(0.85))
                                    .frame(width: max(4, geo.size.width * CGFloat(item.time / top)))
                            }
                            .frame(height: 4)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func menu(_ item: UsageItem) -> some View {
        Menu {
            Section("Catégorie") {
                ForEach(ActivityCategory.allCases) { category in
                    Button {
                        model.setCategory(category, for: item.key)
                    } label: {
                        Label(category.title + (category.kind == .distraction ? " (distraction)" : ""),
                              systemImage: category == item.category ? "checkmark" : category.icon)
                    }
                }
                if Settings.shared.categoryOverrides[item.key.id] != nil {
                    Button("Classement automatique") { model.setCategory(nil, for: item.key) }
                }
            }
            Section("Compter pour un projet") {
                let rule = ProjectStore.rule(for: item.key)
                ForEach(ProjectStore.shared.active) { project in
                    Button {
                        ProjectStore.shared.addRule(rule, to: project.id)
                        model.reload()
                    } label: {
                        Label(project.name, systemImage: project.rules.contains { $0.lowercased() == rule } ? "checkmark" : "folder")
                    }
                }
                Button("Nouveau projet…") { model.newProject(rule: rule, name: item.key.title) }
            }
        } label: {
            Text(item.category.title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(item.category.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(item.category.color.opacity(0.16)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Pastille du projet d'un bloc, avec le menu pour le changer.
private struct ProjectChip: View {
    let project: Project?
    let manual: Bool
    let choose: (String?) -> Void

    var body: some View {
        Menu {
            ForEach(ProjectStore.shared.active) { p in
                Button { choose(p.id) } label: { Label(p.name, systemImage: p.id == project?.id ? "checkmark" : "folder") }
            }
            Divider()
            Button("Aucun projet") { choose("-") }
            if manual { Button("Selon les règles") { choose(nil) } }
        } label: {
            HStack(spacing: 4) {
                Circle().fill(project?.color ?? Color.white.opacity(0.3)).frame(width: 6, height: 6)
                Text(project?.name ?? String(localized: "Projet ?")).lineLimit(1)
                if manual { Image(systemName: "hand.point.up.left.fill").font(.system(size: 7)) }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(project == nil ? Color.secondary : Color.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill((project?.color ?? Color.white).opacity(project == nil ? 0.06 : 0.2)))
            .frame(maxWidth: 130)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

// MARK: - Éléments

private struct TabPicker: View {
    @Binding var selection: DashboardTab

    var body: some View {
        GlassGroup(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(DashboardTab.allCases) { tab in
                    Button { selection = tab } label: {
                        Label(tab.title, systemImage: tab.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .foregroundStyle(selection == tab ? Color.white : Color.secondary)
                            .contentShape(Capsule())
                            .modifier(GlassCard(cornerRadius: 14, tint: selection == tab ? brandColor.opacity(0.55) : nil,
                                                interactive: true, active: selection == tab))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct NavButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28)
                .contentShape(Circle())
                .modifier(GlassCard(cornerRadius: 14, tint: nil, interactive: true))
        }
        .buttonStyle(.plain)
        .named(help)
    }
}

private struct Card<Content: View>: View {
    let title: String
    let icon: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                if let trailing { Text(trailing).font(.system(size: 10)).foregroundStyle(.tertiary) }
            }
            .font(.system(size: 12))
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GroupFill(cornerRadius: 18, color: Color.white.opacity(0.06)))
    }
}

private struct ScoreTile: View {
    let score: Int
    let hasData: Bool

    private var color: Color { score >= 70 ? .green : score >= 45 ? .orange : .pink }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.1), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: hasData ? CGFloat(score) / 100 : 0)
                    .stroke(AngularGradient(colors: [color.opacity(0.6), color], center: .center),
                            style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(hasData ? "\(score)" : "—")
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    Text("/ 100").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, height: 96)
            Text("Score de concentration").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(14)
        .frame(width: 150)
        .frame(maxHeight: .infinity)
        .modifier(GroupFill(cornerRadius: 18, color: Color.white.opacity(0.06)))
        .help(String(localized: "Part du temps passé en blocs de concentration (60 %), peu de distractions (25 %), peu de changements d'app (15 %)."))
    }
}

private struct StatTile: View {
    let icon: String
    let color: Color
    let title: String
    let value: String
    let detail: String
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium))
            Text(value).font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
            if let progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(color.gradient).frame(width: max(4, geo.size.width * progress))
                    }
                }
                .frame(height: 4)
                .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GroupFill(cornerRadius: 16, color: Color.white.opacity(0.06)))
    }
}

/// Barre horaire : chaque segment coloré (catégorie ou projet), blocs de concentration au-dessus.
private struct TimelineBar: View {
    let segments: [ActivitySegment]
    let blocks: [FocusBlock]
    let color: (ActivitySegment) -> Color

    private var range: (start: Date, end: Date)? {
        guard let first = segments.first?.start, let last = segments.last?.end else { return nil }
        let cal = Calendar.current
        let start = cal.date(bySettingHour: cal.component(.hour, from: first), minute: 0, second: 0, of: first) ?? first
        var end = cal.date(bySettingHour: cal.component(.hour, from: last), minute: 0, second: 0, of: last) ?? last
        end = end.addingTimeInterval(3600)
        if end.timeIntervalSince(start) < 4 * 3600 { end = start.addingTimeInterval(4 * 3600) }
        return (start, end)
    }

    var body: some View {
        if let range {
            let total = range.end.timeIntervalSince(range.start)
            VStack(spacing: 6) {
                GeometryReader { geo in
                    let w = geo.size.width
                    let x: (Date) -> CGFloat = { CGFloat($0.timeIntervalSince(range.start) / total) * w }
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                            Capsule().fill(brandColor)
                                .frame(width: max(3, x(block.end) - x(block.start)), height: 4)
                                .offset(x: x(block.start), y: 0)
                        }
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .frame(height: 28)
                            .offset(y: 10)
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                            Rectangle().fill(color(seg))
                                .frame(width: max(1, x(seg.end) - x(seg.start)), height: 28)
                                .offset(x: x(seg.start), y: 10)
                        }
                    }
                    .clipShape(Rectangle())
                }
                .frame(height: 38)
                GeometryReader { geo in
                    ForEach(hours(range), id: \.self) { step in
                        Text("\((Calendar.current.component(.hour, from: range.start) + step) % 24) h")
                            .fixedSize()
                            .offset(x: geo.size.width * CGFloat(Double(step) * 3600 / total))
                    }
                }
                .frame(height: 12)
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                HStack(spacing: 5) {
                    Capsule().fill(brandColor).frame(width: 14, height: 4)
                    Text("Blocs de concentration (15 min ou plus)").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Spacer()
                }
            }
        } else {
            Text("Pas encore d'activité enregistrée.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func hours(_ range: (start: Date, end: Date)) -> [Int] {
        let count = Int((range.end.timeIntervalSince(range.start) / 3600).rounded())
        return Array(stride(from: 0, to: count, by: count > 8 ? 2 : 1))
    }
}

private struct ItemIcon: View {
    let key: ActivityKey
    var body: some View {
        Group {
            if key.site == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key.bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: key.category.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(key.category.color.gradient))
            }
        }
        .frame(width: 24, height: 24)
    }
}
