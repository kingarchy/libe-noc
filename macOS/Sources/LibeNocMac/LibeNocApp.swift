import AppKit
import SwiftUI
import NocCore
import UniformTypeIdentifiers

@main
struct LibeNocApp: App {
    @AppStorage("english") private var english = Locale.preferredLanguages.first?.hasPrefix("ru") != true
    @AppStorage("light") private var light = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
    @AppStorage("adapter") private var adapter = ""
    @State private var session = TrafficSession()
    @State private var saveError: String?
    @State private var seconds = 60

    var body: some Scene {
        Window("LIBE NOC", id: "monitor") {
            Dashboard(session: session, english: $english, light: $light, seconds: $seconds,
                      select: choose, pause: togglePause, export: export)
                .frame(minWidth: 810, minHeight: 610)
                .preferredColorScheme(light ? .light : .dark)
                .task {
                    while !Task.isCancelled {
                        tick()
                        do { try await Task.sleep(for: .seconds(1)) }
                        catch { return }
                    }
                }
                .alert(english ? "Could not save CSV" : "Не удалось сохранить CSV",
                       isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                    Button("OK") { saveError = nil }
                } message: { Text(saveError ?? "") }
        }
        .defaultSize(width: 1000, height: 660)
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

struct TrafficSession {
    private var meter = TrafficMeter()
    private var interfaceIndex: UInt32?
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
