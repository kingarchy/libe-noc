import AppKit
import Darwin
import Foundation

/// A connected UDP socket identifies a possible peer, not proof of game traffic.
final class FlowMonitor {
    private var foreground: NSRunningApplication?
    private var generation: UInt64 = 0
    private var rates = SocketRates()

    @MainActor
    func reset() {
        generation &+= 1
        foreground = nil
        rates = SocketRates()
    }

    @MainActor
    func sample(english: Bool = false) async -> [String: Any] {
        generation &+= 1
        let tick = generation
        // Keep observing the game while its user returns to the dashboard.
        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            foreground = app.activationPolicy == .regular && app.bundleIdentifier != "com.apple.finder"
                ? app : nil
        }
        let waiting = Self.observation(nil, pid: 0, name: "", english: english)
        guard let app = foreground, !app.isTerminated, app.processIdentifier > 0 else {
            rates = SocketRates()
            foreground = nil
            return waiting
        }

        let pid = app.processIdentifier
        // Numeric addresses only. Only one connected socket may contribute counters.
        let output = await Task.detached(priority: .utility) {
            Self.read("/usr/sbin/lsof", ["-nP", "-a", "-p", String(pid), "-iUDP", "-Fpn"])
        }.value
        guard tick == generation, !Task.isCancelled, !app.isTerminated else { return waiting }
        var result = Self.observation(output, pid: pid, name: app.localizedName ?? "PID \(pid)", english: english)
        guard result["found"] as? Bool == true, let endpoint = result["endpoint"] as? String, let output else {
            rates = SocketRates()
            return result
        }
        let sockets = output.split(whereSeparator: \.isNewline).filter {
            $0.first == "n" && $0.hasSuffix("->" + endpoint)
        }
        guard sockets.count == 1 else { rates = SocketRates(); return result }
        let socket = String(sockets[0].dropFirst())
        let snapshot = await Task.detached(priority: .utility) { () -> SocketRates.Snapshot? in
            // Discard the system snapshot on this worker. Only the matching counters leave it.
            guard let text = Self.read("/usr/sbin/netstat", ["-anlvv", "-p", "udp"]) else { return nil }
            return SocketRates.parse(text, socket: socket, pid: pid, uptime: ProcessInfo.processInfo.systemUptime)
        }.value
        guard tick == generation, !Task.isCancelled, !app.isTerminated else { return waiting }
        if let values = rates.update(snapshot) {
            for (key, value) in values { result[key] = value }
            result["state"] = english
                ? "Connected UDP socket candidate. Average rates between samples. Packet gaps unavailable."
                : "Кандидат по подключённому UDP-сокету. Скорости усреднены между замерами. Интервалы пакетов недоступны."
        }
        return result
    }

    private static func read(_ executable: String, _ arguments: [String]) -> String? {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        do {
            try task.run()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(850)) {
                if task.isRunning { task.terminate() }
            }
            var data = Data()
            while let chunk = try pipe.fileHandleForReading.read(upToCount: 65_536), !chunk.isEmpty {
                guard data.count + chunk.count <= 2_097_152 else {
                    if task.isRunning { task.terminate() }
                    return nil
                }
                data.append(chunk)
            }
            task.waitUntilExit()
            guard task.terminationReason == .exit else { return nil }
            if task.terminationStatus == 1 && data.isEmpty { return "" }
            guard task.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            if task.isRunning { task.terminate() }
            return nil
        }
    }

    private static func eligible(_ host: String) -> Bool {
        guard !host.utf8.contains(0) else { return false }
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        func unicast(_ first: UInt8) -> Bool { first != 0 && first != 127 && first < 224 }
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            return withUnsafeBytes(of: ipv4) { unicast($0[0]) }
        }
        guard inet_pton(AF_INET6, host, &ipv6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
        if bytes.prefix(10).allSatisfy({ $0 == 0 }) && bytes[10] == 255 && bytes[11] == 255 {
            return unicast(bytes[12])
        }
        return bytes[0] != 255 && !(bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] <= 1)
    }

    // Only the remote side of a connected UDP socket can be a candidate.
    static func observation(_ output: String?, pid: Int32, name: String, english: Bool) -> [String: Any] {
        func tr(_ ru: String, _ en: String) -> String { english ? en : ru }
        var result: [String: Any] = [
            "found": false, "process": "", "address": "", "endpoint": "",
            "state": tr("Переключись в окно игры.", "Switch to the game window."),
            "rxPps": NSNull(), "txPps": NSNull(), "rxKbps": NSNull(), "txKbps": NSNull(),
            "rxGapMs": NSNull(), "txGapMs": NSNull()
        ]
        guard pid > 0 else { return result }
        guard let output else {
            result["state"] = tr("Метаданные UDP недоступны.", "UDP socket metadata unavailable.")
            return result
        }
        var matchesPID = false
        var peers = [String: String]()
        let ignoredPorts: Set<UInt16> = [0, 53, 67, 68, 5353]
        for line in output.split(whereSeparator: \.isNewline) {
            if line.first == "p" {
                matchesPID = Int32(line.dropFirst()) == pid
                continue
            }
            guard matchesPID, line.first == "n", let arrow = line.range(of: "->") else { continue }
            let remote = line[arrow.upperBound...].prefix { !$0.isWhitespace }
            guard let colon = remote.lastIndex(of: ":"), let port = UInt16(remote[remote.index(after: colon)...]),
                  !ignoredPorts.contains(port) else { continue }
            var host = String(remote[..<colon])
            if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
            guard eligible(host) else { continue }
            let endpoint = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
            peers[endpoint] = host
        }
        guard peers.count == 1, let peer = peers.first else {
            result["state"] = peers.isEmpty
                ? tr("Нет видимых подключённых UDP-сокетов.", "No connected UDP sockets visible.")
                : tr("Несколько UDP-узлов. Укажи адрес вручную.", "Multiple UDP peers. Enter the address manually.")
            return result
        }
        result["found"] = true
        result["address"] = peer.value
        result["endpoint"] = peer.key
        result["process"] = name
        result["state"] = tr(
            "Кандидат по подключённому UDP-сокету. Скорость, пакеты/с и интервалы недоступны.",
            "Connected UDP socket candidate. Bitrate, packet rates and gaps are unavailable."
        )
        return result
    }

    static let header = "unix_ms,game,endpoint,rtt_ms,rx_jitter_ms,tx_jitter_ms,rx_loss_pct,tx_loss_pct,rx_missed_pct,tx_missed_pct"

    /// Mirror GameTelemetry.Read for an explicitly selected CSV. Bound work for large live files.
    static func telemetry(_ url: URL, since: Int64, now: Int64, game: String, endpoint: String) -> [String: Any]? {
        guard url.isFileURL, now > 0,
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        do {
            guard let prefix = try file.read(upToCount: 4096) else { return nil }
            let first = prefix.prefix { $0 != 10 }
            let line = String(decoding: first, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
            guard line == header else { return nil }

            let size = try file.seekToEnd()
            // Include one preceding byte so a complete row on the 64 KiB boundary survives.
            try file.seek(toOffset: size > 65537 ? size - 65537 : 0)
            guard let tail = try file.read(upToCount: 65537) else { return nil }
            let rows = Array(tail).split(separator: 10, omittingEmptySubsequences: false).dropFirst()
            let keys = ["rtt", "rxJitter", "txJitter", "rxLoss", "txLoss", "rxMiss", "txMiss"]
            var latest: [String: Any]?
            var latestTime: Int64 = 0
            row: for bytes in rows {
                guard let text = String(bytes: bytes, encoding: .utf8) else { continue }
                let fields = text.trimmingCharacters(in: .newlines)
                    .components(separatedBy: ",")
                guard fields.count == 10, let time = Int64(fields[0]), time > latestTime,
                      time >= since, time - now <= 5000, now - time <= 60000,
                      fields[1].utf16.count <= 80, fields[2].utf16.count <= 100,
                      game.isEmpty || fields[1].caseInsensitiveCompare(game) == .orderedSame,
                      endpoint.isEmpty || fields[2].isEmpty || fields[2].caseInsensitiveCompare(endpoint) == .orderedSame
                else { continue }
                var sample: [String: Any] = [
                    "unix_ms": time, "source": "CSV", "game": fields[1], "endpoint": fields[2]
                ]
                var populated = false
                for (i, key) in keys.enumerated() {
                    let raw = fields[i + 3].trimmingCharacters(in: .whitespaces)
                    if raw.isEmpty {
                        sample[key] = NSNull()
                    } else {
                        guard let value = Double(raw), value.isFinite, value >= 0,
                              value <= (i < 3 ? 100000 : 100) else { continue row }
                        sample[key] = value
                        populated = true
                    }
                }
                if populated {
                    latestTime = time
                    latest = sample
                }
            }
            return latest
        } catch {
            return nil
        }
    }
}
