import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TouchPresentWidgets: WidgetBundle {
    var body: some Widget { StageLiveActivity() }
}

/// La présentation sur l'écran verrouillé et dans la Dynamic Island.
struct StageLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StageAttributes.self) { context in
            LockScreenCard(source: context.attributes.source, state: context.state)
                .activityBackgroundTint(Nacre.ink.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Place(state: context.state).padding(.leading, 6) }
                DynamicIslandExpandedRegion(.trailing) { Clock(clock: context.state.clock).padding(.trailing, 6) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Heading(source: context.attributes.source, state: context.state)
                        Buttons()
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Text(verbatim: context.state.index > 0 ? "\(context.state.index)/\(context.state.count)" : "▶︎").monospacedDigit().foregroundStyle(Nacre.glow)
            } compactTrailing: {
                Clock(clock: context.state.clock, isCompact: true)
            } minimal: {
                Text(verbatim: context.state.index > 0 ? "\(context.state.index)" : "▶︎").monospacedDigit().foregroundStyle(Nacre.glow)
            }
            .keylineTint(Nacre.glow)
        }
    }
}

private struct LockScreenCard: View {
    let source: String
    let state: StageAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Place(state: state)
                if state.questions > 0 {
                    Label("\(state.questions)", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Nacre.amber)
                        .accessibilityLabel("Questions sans réponse : \(state.questions)")
                }
                Spacer()
                Clock(clock: state.clock)
            }
            Heading(source: source, state: state)
            Buttons()
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}

private struct Place: View {
    let state: StageAttributes.ContentState

    var body: some View {
        Group {
            if state.index > 0 { Text("\(state.index) sur \(state.count)") } else { Text("Télécommande") }
        }
        .font(.subheadline.weight(.medium)).foregroundStyle(Nacre.secondary).monospacedDigit()
    }
}

private struct Heading: View {
    let source: String
    let state: StageAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.title.isEmpty ? source : state.title).font(.headline).lineLimit(1)
            Group {
                if !state.reachable {
                    Text("Le Mac n'a pas répondu").foregroundStyle(Nacre.amber)
                } else if let next = state.next, !next.isEmpty {
                    Text("Ensuite : \(next)")
                } else if state.index > 0 {
                    Text("Dernière diapo")
                } else {
                    Text("Flèches du clavier")
                }
            }
            .font(.subheadline).foregroundStyle(Nacre.secondary).lineLimit(1)
        }
    }
}

/// Le temps avance tout seul : c'est le système qui le dessine.
private struct Clock: View {
    let clock: StageClock
    var isCompact = false

    var body: some View {
        Group {
            if let anchor = clock.anchor {
                Text(anchor, style: .timer).multilineTextAlignment(.trailing)
            } else {
                Text(verbatim: clock.text())
            }
        }
        .font(isCompact ? .body : .title3.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
        .frame(maxWidth: isCompact ? 52 : 90, alignment: .trailing)
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

private struct Buttons: View {
    var body: some View {
        HStack(spacing: 10) {
            Button(intent: StageStepIntent(forward: false)) {
                Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 76, height: 46)
                    .background(.white.opacity(0.16), in: .capsule)
            }
            .accessibilityLabel("Diapo précédente")
            Button(intent: StageStepIntent(forward: true)) {
                Image(systemName: "chevron.right").font(.title3.weight(.semibold)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).frame(height: 46).background(.white, in: .capsule)
            }
            .accessibilityLabel("Diapo suivante")
        }
        .buttonStyle(.plain)
    }
}
