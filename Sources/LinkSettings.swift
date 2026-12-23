import SwiftUI

/// Réglages de la liaison avec l'app iPhone : rester relié, et par quel réseau.
struct LinkSettings: View {
    @ObservedObject private var remote = RemoteControl.shared

    var body: some View {
        Toggle("Rester relié à mon iPhone", isOn: Binding { remote.staysLinked } set: { remote.setStaysLinked($0) })
        Toggle("Passer aussi par Tailscale", isOn: Binding { remote.usesTailscale } set: { remote.setUsesTailscale($0) })
        LabeledContent("Tailscale sur ce Mac") {
            HStack(spacing: 7) {
                Circle().fill(remote.onTailscale ? Color.green : Color.white.opacity(0.25)).frame(width: 7, height: 7)
                Text(remote.onTailscale ? String(localized: "Connecté") : String(localized: "Non connecté"))
            }
        }
        .onAppear { remote.refreshTailscale() }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in remote.refreshTailscale() }
        if let call = remote.lastCall { LabeledContent("Dernier passage de l'iPhone", value: Self.describe(call)) }
        Button("Afficher le QR code…") { remote.start() }
            .buttonStyle(.link)
    }

    static func describe(_ call: (tailscale: Bool, time: Date)) -> String {
        let time = call.time.formatted(date: Calendar.current.isDateInToday(call.time) ? .omitted : .abbreviated, time: .shortened)
        return call.tailscale ? String(localized: "Tailscale, \(time)") : String(localized: "Réseau local, \(time)")
    }
}
