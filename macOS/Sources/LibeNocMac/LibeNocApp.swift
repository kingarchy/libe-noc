import AppKit
import SwiftUI
import NocCore
import Network
import UniformTypeIdentifiers

@main
@MainActor
struct LibeNocApp: App {
    @AppStorage("english") private var english = Locale.preferredLanguages.first?.hasPrefix("ru") != true
    @AppStorage("light") private var light = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
    @AppStorage("adapter") private var adapter = ""
    @StateObject private var monitor = Monitor()
    @State private var compact = false
    @State private var networkSheet = false
    @State private var session = TrafficSession()
    @State private var saveError: String?
    @State private var seconds = 60

    var body: some Scene {
        Window("LIBE NOC", id: "monitor") {
            VStack(spacing: 0) {
                HStack(spacing: 18) {
                    Picker("", selection: $compact) {
                        Text(english ? "Diagnostics" : "Диагностика").tag(false)
                        Text(english ? "Traffic" : "Трафик").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 228)
                    if monitor.recording {
                        Label(english ? "Recording" : "Запись", systemImage: "record.circle").foregroundColor(.red)
                    }
                    Spacer()
                    Button(session.name.isEmpty ? "—" : session.name) { networkSheet = true }
                        .buttonStyle(.borderless)
                    Toggle(english ? "Background probes" : "Фоновые пробы", isOn: Binding(
                        get: { monitor.monitoring },
                        set: { enabled in
                            monitor.setMonitoring(enabled)
                            monitor.post?(["type": "refresh"])
                        }))
                        .toggleStyle(.switch).controlSize(.small)
                        .help("ICMP · TLS 1.1.1.1 / 8.8.8.8 / ya.ru")
                }
                .padding(.horizontal, 22).padding(.vertical, 10)
                Divider()
                ZStack {
                    WebPanel(monitor: monitor, english: english, light: light)
                        .opacity(compact ? 0 : 1)
                        .allowsHitTesting(!compact)
                        .accessibilityHidden(compact)
                    if compact {
                        Dashboard(session: session, english: $english, light: $light, seconds: $seconds,
                                  select: choose, pause: togglePause, export: export)
                    }
                }
            }
                .frame(minWidth: 860, minHeight: 660)
                .onChange(of: compact) { small in
                    if !small && session.paused { togglePause() }
                }
                .onAppear { monitor.networkPanel = { networkSheet = true } }
                .onDisappear {
                    monitor.networkPanel = nil
                    monitor.close()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    monitor.close()
                }
                .sheet(isPresented: $networkSheet) {
                    NetworkSettings(english: english, names: session.names, selection: session.name) { choice in
                        choose(choice)
                        monitor.setMonitoring(monitor.monitoring)
                        monitor.post?(["type": "refresh"])
                    }
                }
                .preferredColorScheme(light ? .light : .dark)
                .task {
                    while !Task.isCancelled {
                        tick()
                        monitor.tick(session)
                        do { try await Task.sleep(for: .seconds(1)) }
                        catch { return }
                    }
                }
                .alert(english ? "Could not save CSV" : "Не удалось сохранить CSV",
                       isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                    Button("OK") { saveError = nil }
                } message: { Text(saveError ?? "") }
        }
        .defaultSize(width: 1240, height: 840)
    }

    private func tick() {
        guard !session.paused else { return }
        // The local read is a bounded snapshot of interface counters, without DNS or probes.
        let totals = try? LocalInterfaces.read()
        session.update(totals, preferred: adapter, uptime: ProcessInfo.processInfo.systemUptime, now: Date())
    }

    private func choose(_ name: String) {
        adapter = name
        guard name != session.name else { return }
        session.select(name)
        tick()
    }

    private func togglePause() {
        session.togglePause()
        if !session.paused { tick() }
    }

    private func export() {
        let csv = TrafficCSV.encode(session.samples)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "LIBE-NOC-traffic.csv"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try csv.write(to: url, atomically: true, encoding: .utf8) }
            catch { saveError = error.localizedDescription }
        }
    }
}

private struct NetworkSettings: View {
    let english: Bool
    let names: [String]
    @State var selection: String
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var gateway = UserDefaults.standard.string(forKey: "gateway") ?? ""
    @State private var upstream = UserDefaults.standard.string(forKey: "upstream") ?? ""

    private func valid(_ value: String) -> Bool {
        value.isEmpty || (Probes.valid(value) && (IPv4Address(value) != nil || IPv6Address(value) != nil))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(english ? "Network" : "Сеть").font(.title2.bold())
            Form {
                Picker(english ? "Traffic interface" : "Интерфейс трафика", selection: $selection) {
                    ForEach(names.contains(selection) ? names : [selection] + names, id: \.self) { name in
                        Text(name.isEmpty ? "—" : name).tag(name)
                    }
                }
                TextField(english ? "Gateway" : "Шлюз", text: $gateway, prompt: Text(english ? "Automatic" : "Автоматически"))
                TextField(english ? "Upstream gateway" : "Верхний шлюз", text: $upstream, prompt: Text(english ? "Optional" : "Необязательно"))
            }
            Text(english
                 ? "Enter IP addresses or leave blank. Probes use the system route. Background probes check gateways and TLS to 1.1.1.1, 8.8.8.8 and ya.ru."
                 : "Укажи IP-адреса или оставь поля пустыми. Пробы идут по системному маршруту. Фоновые пробы проверяют шлюзы и TLS до 1.1.1.1, 8.8.8.8 и ya.ru.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(english ? "Cancel" : "Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(english ? "Save" : "Сохранить") {
                    UserDefaults.standard.set(gateway, forKey: "gateway")
                    UserDefaults.standard.set(upstream, forKey: "upstream")
                    save(selection)
                    dismiss()
                }
                .disabled(!valid(gateway) || !valid(upstream))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 450)
    }
}

struct TrafficSession {
    private var meter = TrafficMeter()
    private var interfaceIndex: UInt32?
    private(set) var capacity: Double?
    private(set) var samples: [TrafficSample] = []
    private(set) var names: [String] = []
    private(set) var name = ""
    private(set) var paused = false
    private(set) var unavailable = false
    private(set) var readError = false

    mutating func select(_ value: String) {
        name = value
        interfaceIndex = nil
        samples.removeAll(keepingCapacity: true)
        meter.reset()
    }

    mutating func togglePause() {
        paused.toggle()
        meter.reset()
    }

    mutating func update(_ totals: [InterfaceTotals]?, preferred: String, uptime: TimeInterval, now: Date) {
        guard !paused else { return }
        readError = totals == nil
        if let totals {
            names = totals.map(\.name)
            if name.isEmpty {
                name = names.contains(preferred) ? preferred : names.first ?? ""
            }
        }
        // Retain a selected but disconnected adapter. Never combine two devices in one export.
        let current = totals?.first { $0.name == name }
        unavailable = current == nil
        let bps = current?.bitsPerSecond ?? 0
        capacity = bps > 0 ? Double(bps) / 1_000_000 : nil
        guard !name.isEmpty else { return }
        // A reconnected tunnel can reuse the same name with a new interface index.
        if let current {
            if let interfaceIndex, current.index != interfaceIndex {
                samples.removeAll(keepingCapacity: true)
                meter.reset()
            }
            interfaceIndex = current.index
        }
        // systemUptime may exclude sleep. Never charge the whole gap to a short interval.
        if let last = samples.last {
            let elapsed = now.timeIntervalSince(last.timestamp)
            if elapsed <= 0 || elapsed > 5 { meter.reset() }
            if elapsed <= 0 { samples.removeAll() }
        }
        let sample = meter.record(current, uptime: uptime, timestamp: now)
        samples.removeAll { now.timeIntervalSince($0.timestamp) >= 900 }
        samples.append(sample)
        if samples.count > 900 { samples.removeFirst(samples.count - 900) }
    }
}
