import AppKit
import SwiftUI

/// Données du tableau de bord « Ma journée ».
final class DashboardModel: ObservableObject {
    static let shared = DashboardModel()

    /// Jour affiché (0 = aujourd'hui, -1 = hier…).
    @Published var offset = 0 { didSet { reload() } }
    @Published var stats = DayStats(log: DayLog(day: ""), segments: [])
    @Published private(set) var date = Date()
    private var observers: [Any] = []
    var isVisible = false

    init() {
        for name in [Notification.Name.activityUpdated, .settingsChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                guard let self, self.isVisible, self.offset == 0 else { return }
                self.reload()
            })
        }
    }

    var isToday: Bool { offset == 0 }

    func reload() {
        date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        if isToday {
            let tracker = ActivityTracker.shared
            stats = DayStats(log: tracker.log, segments: tracker.segments)
        } else {
            let log = ActivityStore.load(ActivityStore.dayID(date))
            stats = DayStats(log: log, segments: log.segments)
        }
    }

    var dayTitle: String {
        if offset == 0 { return "Aujourd'hui" }
        if offset == -1 { return "Hier" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM"
        return f.string(from: date).capitalized(with: Locale(identifier: "fr_FR"))
    }

    func setCategory(_ category: ActivityCategory?, for key: ActivityKey) {
        var overrides = Settings.shared.categoryOverrides
        overrides[key.id] = category?.rawValue
        Settings.shared.categoryOverrides = overrides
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
        let url = ActivityReport.folder.appendingPathComponent(log.day + ".md")
        NSWorkspace.shared.activateFileViewerSelecting([url])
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
        model.offset = 0
        model.isVisible = true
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
        let size = NSSize(width: 560, height: min(720, screen.height - 40))
        let frame = NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                           width: size.width, height: size.height)
        let panel = FloatingPanel(contentRect: frame)
        panel.minSize = NSSize(width: 480, height: 420)
        panel.level = .normal
        panel.setFrameAutosaveName("TouchPresentDashboard")

        let glass = GlassView(cornerRadius: 24, tint: NSColor.black.withAlphaComponent(0.2),
                              fill: NSColor.black.withAlphaComponent(0.42))
        let hosting = NSHostingView(rootView: DashboardView(
            model: .shared, focus: .shared, onClose: { [weak self] in self?.hide() }))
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
}

// MARK: - Vue

struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var focus: FocusController
    let onClose: () -> Void

    private var stats: DayStats { model.stats }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 14) {
                    tiles
                    if model.isToday { focusCard }
                    timelineCard
                    if !stats.byCategory.isEmpty { categoriesCard }
                    if !stats.byItem.isEmpty { appsCard }
                    if stats.activeTime == 0 { emptyState }
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.never)
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(brandColor.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text("Ma journée").font(.system(size: 16, weight: .semibold))
                Text(model.dayTitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            trackingPill
            GlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    navButton("chevron.left", help: "Jour précédent") { model.offset -= 1 }
                    navButton("chevron.right", help: "Jour suivant") { model.offset += 1 }
                        .disabled(model.isToday)
                        .opacity(model.isToday ? 0.4 : 1)
                    navButton("xmark", help: "Fermer", action: onClose)
                }
            }
        }
        .background(WindowDragArea())
    }

    private var trackingPill: some View {
        let on = Settings.shared.trackTime
        return Button { Settings.shared.trackTime.toggle() } label: {
            HStack(spacing: 5) {
                Circle().fill(on ? Color.green : Color.orange).frame(width: 6, height: 6)
                Text(on ? "Suivi actif" : "Suivi en pause")
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(on ? "Mettre le suivi en pause" : "Reprendre le suivi")
    }

    private func navButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28)
                .contentShape(Circle())
                .modifier(GlassCard(cornerRadius: 14, tint: nil, interactive: true))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Chiffres clés

    private var tiles: some View {
        HStack(spacing: 10) {
            ScoreTile(score: stats.score, hasData: stats.activeTime >= 300)
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    StatTile(icon: "clock", color: .blue, title: "Temps actif", value: DayStats.format(stats.activeTime),
                             detail: rangeText)
                    StatTile(icon: "scope", color: brandColor, title: "Concentration", value: DayStats.format(stats.focusTime),
                             detail: stats.activeTime > 0 ? "\(Int(stats.focusTime / stats.activeTime * 100)) % du temps" : "—")
                }
                HStack(spacing: 10) {
                    StatTile(icon: "arrow.triangle.swap", color: .orange, title: "Changements",
                             value: "\(stats.switches)", detail: "\(stats.switchesPerHour) par heure")
                    StatTile(icon: "hand.raised", color: .pink, title: "Distractions",
                             value: DayStats.format(stats.distractionTime),
                             detail: stats.activeTime > 0 ? "\(Int(stats.distractionTime / stats.activeTime * 100)) % du temps" : "—")
                }
            }
        }
    }

    private var rangeText: String {
        guard let first = stats.first, let last = stats.last else { return "—" }
        return "\(DayStats.hourFormatter.string(from: first)) → \(DayStats.hourFormatter.string(from: last))"
    }

    // MARK: Session

    private var focusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: focus.isOnBreak ? "cup.and.saucer.fill" : "scope")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill((focus.isOnBreak ? Color.teal : brandColor).gradient))
            if focus.isInSession {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Session en cours").font(.system(size: 13, weight: .semibold))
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
                    Text(Settings.shared.blockDistractions ? "Les distractions seront interceptées" : "Minuteur dans la barre des menus")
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

    // MARK: Chronologie

    private var timelineCard: some View {
        Card(title: "Chronologie", icon: "calendar.day.timeline.left") {
            TimelineBar(stats: stats)
        }
    }

    private var categoriesCard: some View {
        Card(title: "Catégories", icon: "square.stack.3d.up") {
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(stats.byCategory, id: \.category) { entry in
                            Rectangle().fill(entry.category.color)
                                .frame(width: max(2, (geo.size.width - CGFloat(stats.byCategory.count) * 2)
                                    * CGFloat(entry.time / max(stats.activeTime, 1))))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    ForEach(stats.byCategory, id: \.category) { entry in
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

    // MARK: Apps et sites

    private var appsCard: some View {
        let items = Array(stats.byItem.prefix(10))
        let top = items.first?.time ?? 1
        return Card(title: "Apps et sites", icon: "app.badge", trailing: "Cliquez sur une catégorie pour la changer") {
            VStack(spacing: 6) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        ItemIcon(key: item.key)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.key.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                categoryMenu(item)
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

    private func categoryMenu(_ item: UsageItem) -> some View {
        Menu {
            ForEach(ActivityCategory.allCases) { category in
                Button {
                    model.setCategory(category, for: item.key)
                } label: {
                    Label(category.title + (category.kind == .distraction ? " (distraction)" : ""),
                          systemImage: category == item.category ? "checkmark" : category.icon)
                }
            }
            if Settings.shared.categoryOverrides[item.key.id] != nil {
                Divider()
                Button("Classement automatique") { model.setCategory(nil, for: item.key) }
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

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "hourglass").font(.system(size: 26)).foregroundStyle(.secondary)
            Text(model.isToday ? "La journée commence" : "Aucune activité ce jour-là")
                .font(.system(size: 13, weight: .semibold))
            Text(model.isToday
                 ? "Touch Present note automatiquement le temps passé dans chaque app. Revenez dans quelques minutes."
                 : "Le suivi n'était pas actif.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock")
            Text(Settings.shared.dailySummary
                 ? "Détails gardés sur ce Mac · résumé dans \(NotesStorage.cloudName) › Journal"
                 : "Tout reste sur ce Mac")
            Spacer()
            Button { model.exportSummary() } label: { Label("Résumé Markdown", systemImage: "square.and.arrow.up") }
                .buttonStyle(.borderless)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

// MARK: - Éléments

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
        .modifier(GroupFill(cornerRadius: 18, color: Color.white.opacity(0.06)))
    }
}

private struct ScoreTile: View {
    let score: Int
    let hasData: Bool

    private var color: Color {
        score >= 70 ? .green : score >= 45 ? .orange : .pink
    }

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
        .help("Part du temps passé en blocs de concentration (60 %), peu de distractions (25 %), peu de changements d'app (15 %).")
    }
}

private struct StatTile: View {
    let icon: String
    let color: Color
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).foregroundStyle(.secondary)
            }
            .font(.system(size: 11, weight: .medium))
            Text(value).font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
            Text(detail).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GroupFill(cornerRadius: 16, color: Color.white.opacity(0.06)))
    }
}

/// Barre horaire : chaque segment coloré selon sa catégorie, sessions de concentration au-dessus.
private struct TimelineBar: View {
    let stats: DayStats

    private var range: (start: Date, end: Date)? {
        guard let first = stats.first, let last = stats.last else { return nil }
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
                        // Blocs de concentration détectés
                        ForEach(Array(stats.blocks.enumerated()), id: \.offset) { _, block in
                            Capsule().fill(brandColor)
                                .frame(width: max(3, x(block.end) - x(block.start)), height: 4)
                                .offset(x: x(block.start), y: 0)
                        }
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .frame(height: 28)
                            .offset(y: 10)
                        ForEach(Array(stats.segments.enumerated()), id: \.offset) { _, seg in
                            Rectangle().fill(seg.key.category.color)
                                .frame(width: max(1, x(seg.end) - x(seg.start)), height: 28)
                                .offset(x: x(seg.start), y: 10)
                        }
                    }
                    .clipShape(Rectangle())
                }
                .frame(height: 38)
                // Heures placées exactement sous la barre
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
