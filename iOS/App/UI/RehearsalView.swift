import SwiftUI

/// Le bilan d'une répétition.
struct RehearsalReport: View {
    @Environment(Notebook.self) private var notebook
    @Environment(\.dismiss) private var dismiss
    let report: Rehearsal.Report
    @State private var isKept = false

    var body: some View {
        let stats = report.stats
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    LazyVGrid(columns: [GridItem(spacing: 10), GridItem()], spacing: 10) {
                        figure(RehearsalStats.clock(stats.duration), "Durée")
                        figure("\(stats.wordsPerMinute)", "mots par minute", color: stats.pace == .good ? .green : Nacre.amber)
                        figure("\(stats.fillerTotal)", "mots de remplissage")
                        figure("\(stats.pauses)", "longs silences")
                    }
                    if stats.slides.count > 1 { slides(stats) }
                    section("Conseils") {
                        ForEach(stats.advice, id: \.self) { Label($0, systemImage: "lightbulb").font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                    }
                    section("Transcription") {
                        Text(stats.transcript).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineSpacing(3).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(Nacre.ink)
            .navigationTitle("Bilan de la répétition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Fermer", systemImage: "xmark") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(isKept ? "Dans le carnet" : "Garder en post-it", systemImage: isKept ? "checkmark" : "note.text.badge.plus") {
                        _ = notebook.add(text: stats.markdown(report.date))
                        isKept = true
                    }
                    .disabled(isKept)
                    ShareLink(item: stats.markdown(report.date))
                }
            }
        }
    }

    private func figure(_ value: String, _ title: LocalizedStringKey, color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(color)
            Text(title).font(.footnote).foregroundStyle(Nacre.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).card(radius: 20)
        .accessibilityElement(children: .combine)
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// Une barre par diapo, à l'échelle de la plus longue.
    private func slides(_ stats: RehearsalStats) -> some View {
        let longest = max(1, stats.slides.map(\.seconds).max() ?? 1)
        return section("Temps par diapo") {
            ForEach(stats.slides, id: \.index) { slide in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(slide.index + 1). \(slide.title)").font(.subheadline).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(RehearsalStats.clock(slide.seconds)).font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.08))
                        Capsule().fill(Nacre.glow).frame(width: max(4, geo.size.width * slide.seconds / longest))
                    }
                    .frame(height: 5)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
