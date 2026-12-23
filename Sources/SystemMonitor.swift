import AppKit
import SwiftUI
import SystemConfiguration

/// Moniteur système (lanceur et barre des menus) : mémoire, processeur (par cœur), réseau et disque.
/// Les mesures ne tournent que tant qu'un client en a besoin : toutes les 1,5 s quand une vue détaillée
/// est ouverte, toutes les 3 s pour le seul résumé de la barre des menus.
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    struct Memory {
        var total: Double = 0, app: Double = 0, wired: Double = 0, compressed: Double = 0
        /// Pression mémoire (0–100), comme le Moniteur d'activité.
        var pressure: Double = 0
        var swap: Double = 0
        var used: Double { app + wired + compressed }
    }
    struct Core { var user: Double = 0, system: Double = 0 }
    struct Network {
        var connection = "—", interface = "", localIP = "—"
        /// Octets par seconde.
        var download: Double = 0, upload: Double = 0
    }
    struct Disk { var name = String(localized: "Disque"), total: Double = 0, used: Double = 0 }

    @Published private(set) var memory = Memory()
    @Published private(set) var cores: [Core] = []
    @Published private(set) var network = Network()
    @Published private(set) var disk = Disk()
    /// Demandée seulement sur un clic : elle passe par un service extérieur.
    @Published private(set) var publicIP: String?
    @Published private(set) var fetchingPublicIP = false

    private var timer: Timer?
    private var clients: [String: TimeInterval] = [:]
    private var previousTicks: [[UInt32]] = []
    private var previousBytes: (rx: UInt64, tx: UInt64, at: Date, interface: String)?
    private var lastDisk: (disk: Disk, at: Date)?
    private let queue = DispatchQueue(label: "touchpresent.monitor", qos: .utility)

    var cpuTotal: Double { cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.user + $1.system } / Double(cores.count) }

    /// « launcher », « menuBar », « popover »… chacun avec son rythme ; le plus rapide l'emporte.
    func start(_ client: String, every interval: TimeInterval = 1.5) {
        let before = clients.values.min()
        clients[client] = interval
        guard clients.values.min() != before || timer == nil else { return }
        let resuming = timer == nil
        reschedule()
        sample()
        // Le processeur se mesure entre deux relevés : le second suit de près, sans attendre le prochain tour.
        if resuming { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if self?.timer != nil { self?.sample() } } }
    }

    func stop(_ client: String) {
        guard clients.removeValue(forKey: client) != nil else { return }
        if clients.isEmpty {
            timer?.invalidate()
            timer = nil
            queue.async { [weak self] in
                self?.previousTicks = []
                self?.previousBytes = nil
            }
        } else {
            reschedule()
        }
    }

    private func reschedule() {
        timer?.invalidate()
        guard let interval = clients.values.min() else { timer = nil; return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.sample() }
        // Mode « commun » : les mesures continuent pendant qu'un menu est ouvert.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sample() {
        queue.async { [weak self] in
            guard let self else { return }
            let memory = Self.readMemory()
            let cores = self.readCores()
            let network = self.readNetwork()
            // L'espace libre coûte cher à demander et bouge peu : une lecture par demi-minute.
            if self.lastDisk.map({ Date().timeIntervalSince($0.at) > 30 }) ?? true { self.lastDisk = (Self.readDisk(), Date()) }
            let disk = self.lastDisk?.disk ?? Disk()
            DispatchQueue.main.async {
                self.memory = memory
                if !cores.isEmpty { self.cores = cores }
                self.network = network
                self.disk = disk
            }
        }
    }

    func fetchPublicIP() {
        guard !fetchingPublicIP, let url = URL(string: "https://api.ipify.org") else { return }
        fetchingPublicIP = true
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("TouchPresent", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            let text = data.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            DispatchQueue.main.async {
                self?.fetchingPublicIP = false
                self?.publicIP = (text?.isEmpty == false && text!.count < 60) ? text : String(localized: "indisponible")
            }
        }.resume()
    }

    // MARK: Mémoire

    private static func readMemory() -> Memory {
        var result = Memory(total: Double(ProcessInfo.processInfo.physicalMemory))
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            result.app = Double(Int64(stats.internal_page_count) - Int64(stats.purgeable_count)) * page
            result.wired = Double(stats.wire_count) * page
            result.compressed = Double(stats.compressor_page_count) * page
        }
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 { result.pressure = Double(100 - level) }
        var swap = xsw_usage()
        size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { result.swap = Double(swap.xsu_used) }
        return result
    }

    // MARK: Processeur

    private func readCores() -> [Core] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var ticks: [[UInt32]] = []
        for cpu in 0..<Int(cpuCount) {
            let base = cpu * Int(CPU_STATE_MAX)
            ticks.append([CPU_STATE_USER, CPU_STATE_SYSTEM, CPU_STATE_IDLE, CPU_STATE_NICE].map {
                UInt32(bitPattern: info[base + Int($0)])
            })
        }
        defer { previousTicks = ticks }
        // Premier relevé : rien à comparer, l'affichage garde ses valeurs.
        guard previousTicks.count == ticks.count else { return [] }
        return zip(ticks, previousTicks).map { now, before in
            let d = (0..<4).map { Double(now[$0] &- before[$0]) }
            let total = d.reduce(0, +)
            guard total > 0 else { return Core() }
            return Core(user: (d[0] + d[3]) / total, system: d[1] / total)
        }
    }

    // MARK: Réseau

    private func readNetwork() -> Network {
        var result = Network()
        guard let store = SCDynamicStoreCreate(nil, "TouchPresent" as CFString, nil, nil),
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let primary = global["PrimaryInterface"] as? String else {
            result.connection = String(localized: "Hors ligne")
            previousBytes = nil
            return result
        }
        result.interface = primary
        result.connection = Self.connectionName(primary)

        var rx: UInt64 = 0, tx: UInt64 = 0
        var addresses: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&addresses) == 0, let first = addresses {
            var pointer: UnsafeMutablePointer<ifaddrs>? = first
            while let entry = pointer {
                let ifa = entry.pointee
                if String(cString: ifa.ifa_name) == primary, let address = ifa.ifa_addr {
                    if address.pointee.sa_family == UInt8(AF_LINK), let data = ifa.ifa_data {
                        let stats = data.assumingMemoryBound(to: if_data.self).pointee
                        rx = UInt64(stats.ifi_ibytes)
                        tx = UInt64(stats.ifi_obytes)
                    } else if address.pointee.sa_family == UInt8(AF_INET) {
                        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                                       nil, 0, NI_NUMERICHOST) == 0 {
                            result.localIP = String(cString: host)
                        }
                    }
                }
                pointer = ifa.ifa_next
            }
            freeifaddrs(first)
        }
        let now = Date()
        if let before = previousBytes, before.interface == primary {
            let seconds = max(0.2, now.timeIntervalSince(before.at))
            // Compteurs sur 32 bits : ils repartent de zéro après 4 Go.
            func delta(_ a: UInt64, _ b: UInt64) -> Double { Double(a >= b ? a - b : a + (1 << 32) - b) }
            result.download = delta(rx, before.rx) / seconds
            result.upload = delta(tx, before.tx) / seconds
        }
        previousBytes = (rx, tx, now, primary)
        return result
    }

    private static func connectionName(_ bsdName: String) -> String {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        guard let interface = interfaces.first(where: { SCNetworkInterfaceGetBSDName($0) as String? == bsdName }) else {
            return bsdName.hasPrefix("utun") ? "VPN" : bsdName
        }
        if let type = SCNetworkInterfaceGetInterfaceType(interface) {
            if CFEqual(type, kSCNetworkInterfaceTypeIEEE80211) { return "Wi-Fi" }
            if CFEqual(type, kSCNetworkInterfaceTypeEthernet) {
                return (SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?) ?? "Ethernet"
            }
        }
        return (SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?) ?? bsdName
    }

    // MARK: Disque

    private static func readDisk() -> Disk {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeLocalizedNameKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return Disk() }
        let free = Double(values.volumeAvailableCapacityForImportantUsage ?? 0)
        return Disk(name: values.volumeLocalizedName ?? String(localized: "Disque"), total: Double(total), used: max(0, Double(total) - free))
    }

    // MARK: Formats

    /// « 8,33 Go » (mémoire en base 1024, disque en base 1000, comme macOS).
    static func bytes(_ value: Double, binary: Bool = false) -> String {
        let unit: Double = binary ? 1024 : 1000
        let names = [String(localized: "o"), String(localized: "Ko"), String(localized: "Mo"), String(localized: "Go"), String(localized: "To")]
        var v = value, i = 0
        while v >= unit && i < names.count - 1 { v /= unit; i += 1 }
        let digits = i == 0 ? 0 : (v < 10 ? 2 : v < 100 ? 1 : 0)
        return number(v, digits) + " " + names[i]
    }

    static func rate(_ bytesPerSecond: Double) -> (String, String) {
        let parts = bytes(bytesPerSecond).split(separator: " ")
        return (String(parts[0]), String(parts[1]) + "/s")
    }

    static func percent(_ fraction: Double) -> String { number(fraction * 100, 1) + (AppLanguage.isEnglish ? "%" : " %") }

    static func number(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: AppLanguage.isEnglish ? "." : ",")
    }
}

// MARK: - Vue

struct SystemMonitorView: View {
    @ObservedObject var monitor: SystemMonitor

    private static let app = Color(red: 0.42, green: 0.40, blue: 1.0)
    private static let wired = Color(red: 0.36, green: 0.66, blue: 1.0)
    private static let compressed = Color(red: 0.36, green: 0.85, blue: 0.80)
    private static let track = Color.white.opacity(0.08)

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                memoryCard
                cpuCard
            }
            HStack(spacing: 10) {
                networkCard
                diskCard
            }
        }
        .padding(12)
    }

    // MARK: Cartes

    private var memoryCard: some View {
        let m = monitor.memory
        return card("memorychip", String(localized: "Mémoire")) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    big(m.total > 0 ? SystemMonitor.percent(m.used / m.total) : "—")
                    detail(SystemMonitor.bytes(m.used, binary: true) + " / " + SystemMonitor.bytes(m.total, binary: true))
                    Spacer(minLength: 6)
                    HStack(spacing: 6) {
                        chip("gauge.with.dots.needle.33percent", SystemMonitor.number(m.pressure, 0) + (AppLanguage.isEnglish ? "%" : " %"), help: String(localized: "Pression mémoire"))
                        chip("arrow.left.arrow.right", SystemMonitor.bytes(m.swap, binary: true), help: String(localized: "Mémoire d'échange (swap)"))
                    }
                }
                Spacer()
                Donut(parts: m.total > 0 ? [(m.app / m.total, Self.app), (m.wired / m.total, Self.wired),
                                            (m.compressed / m.total, Self.compressed)] : [])
                    .help("Apps · Mémoire réservée · Compressée")
            }
        }
    }

    private var cpuCard: some View {
        let cores = monitor.cores
        let user = cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.user } / Double(cores.count)
        let system = cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.system } / Double(cores.count)
        return card("cpu", String(localized: "Processeur")) {
            VStack(alignment: .leading, spacing: 4) {
                big(SystemMonitor.percent(user + system))
                HStack(spacing: 10) {
                    legend(Self.app, String(localized: "Utilisateur \(SystemMonitor.number(user * 100, 0)) %"))
                    legend(Self.wired, String(localized: "Système \(SystemMonitor.number(system * 100, 0)) %"))
                }
                Spacer(minLength: 6)
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(cores.enumerated()), id: \.offset) { _, core in
                        GeometryReader { geo in
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Self.track)
                                VStack(spacing: 0) {
                                    Rectangle().fill(Self.wired).frame(height: geo.size.height * min(1, core.system))
                                    Rectangle().fill(Self.app).frame(height: geo.size.height * min(1, core.user))
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                    }
                }
                .frame(minHeight: 30, maxHeight: 62)
                .animation(.easeOut(duration: 0.5), value: monitor.cpuTotal)
            }
        }
    }

    private var networkCard: some View {
        let n = monitor.network
        let down = SystemMonitor.rate(n.download), up = SystemMonitor.rate(n.upload)
        return card("network", String(localized: "Réseau")) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    detail(String(localized: "Connexion"))
                    Text(n.connection).font(Nacre.display(15, .semibold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    speed("arrowtriangle.down.fill", Self.app, down)
                    speed("arrowtriangle.up.fill", Self.wired, up)
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 12) {
                Label(n.localIP, systemImage: "desktopcomputer").help("Adresse locale")
                if let ip = monitor.publicIP {
                    Label(ip, systemImage: "globe").help("Adresse publique")
                } else {
                    Button { monitor.fetchPublicIP() } label: {
                        Label(monitor.fetchingPublicIP ? "…" : String(localized: "IP publique"), systemImage: "globe")
                    }
                    .buttonStyle(.plain)
                    .help("Demande l'adresse publique au service ipify.org (une requête, sur demande seulement).")
                }
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
        }
    }

    private var diskCard: some View {
        let d = monitor.disk
        return card("internaldrive", String(localized: "Disque")) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    big(d.total > 0 ? SystemMonitor.percent(d.used / d.total) : "—")
                    detail(SystemMonitor.bytes(d.used) + " / " + SystemMonitor.bytes(d.total))
                    Spacer(minLength: 6)
                    chip("internaldrive.fill", d.name, help: String(localized: "Disque de démarrage"))
                }
                Spacer()
                Donut(parts: d.total > 0 ? [(d.used / d.total, Self.app)] : [])
            }
        }
    }

    // MARK: Éléments

    private func card<Content: View>(_ symbol: String, _ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }

    private func big(_ text: String) -> some View {
        Text(text).font(Nacre.display(30)).monospacedDigit().contentTransition(.numericText())
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
    }

    private func chip(_ symbol: String, _ text: String, help: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
            Text(text).font(.system(size: 12, weight: .semibold).monospacedDigit())
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .help(help)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func speed(_ symbol: String, _ color: Color, _ value: (String, String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(color)
            Text(value.0).font(Nacre.display(20)).monospacedDigit()
            Text(value.1).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

/// Anneau à plusieurs parts (fractions de 0 à 1).
private struct Donut: View {
    let parts: [(Double, Color)]

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 15)
            ForEach(Array(starts.enumerated()), id: \.offset) { i, start in
                Circle()
                    .trim(from: start, to: start + max(0, parts[i].0 - 0.004))
                    .stroke(parts[i].1, style: StrokeStyle(lineWidth: 15, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 86, height: 86)
        .padding(8)
        .animation(.easeOut(duration: 0.5), value: parts.map(\.0))
    }

    private var starts: [Double] {
        var total = 0.0
        return parts.map { part in defer { total += part.0 }; return total }
    }
}
