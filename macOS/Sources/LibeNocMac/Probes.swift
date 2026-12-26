import Darwin
import Foundation
import Network
import Security

enum Probes {
    // All commands use a fixed executable and argv, never a shell or a user-supplied flag.
    static func valid(_ target: String) -> Bool {
        guard !target.isEmpty, target.utf8.count <= 253,
              target.utf8.allSatisfy({ (33...126).contains($0) }) else { return false }
        if numeric(target) { return true }
        let name = target.hasSuffix(".") ? target.dropLast() : target[...]
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last, last.contains(where: \.isLetter) else { return false }
        // Do not let legacy numeric spellings such as 0xffffffff go through DNS.
        if labels.allSatisfy({ part in
            part.allSatisfy(\.isNumber) ||
                (part.lowercased().hasPrefix("0x") && part.dropFirst(2).allSatisfy(\.isHexDigit))
        }) { return false }
        return labels.allSatisfy { label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }

    private static func numeric(_ raw: String) -> Bool {
        guard !raw.utf8.contains(0), raw.utf8.count <= 64 else { return false }
        if !raw.contains(":") {
            guard raw.split(separator: ".", omittingEmptySubsequences: false).count == 4,
                  raw.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
                  let ip = IPv4Address(raw) else { return false }
            return ip.rawValue.first != 0 && (ip.rawValue.first ?? 255) < 224
        }
        let parts = raw.split(separator: "%", omittingEmptySubsequences: false)
        if parts.count == 2 {
            guard !parts[1].isEmpty, parts[1].count < Int(IFNAMSIZ),
                  parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return false }
        } else if parts.count != 1 { return false }
        guard let ip = IPv6Address(String(parts[0])) else { return false }
        if ip.rawValue.prefix(10).allSatisfy({ $0 == 0 }),
           ip.rawValue[10] == 255, ip.rawValue[11] == 255 {
            return (1...223).contains(ip.rawValue[12])
        }
        return ip.rawValue.first != 255 && ip.rawValue.contains(where: { $0 != 0 })
    }

    static func ping(_ ip: String) async -> Double? {
        guard numeric(ip) else { return nil }
        let path = ip.contains(":") ? "/sbin/ping6" : "/sbin/ping"
        guard let text = try? await run(path, ["-n", "-c", "1", ip], timeout: 1.8) else { return nil }
        return pingTime(text)
    }

    static func pingTime(_ text: String) -> Double? {
        for word in text.split(whereSeparator: \.isWhitespace) where word.hasPrefix("time=") {
            if let value = Double(word.dropFirst(5)), value.isFinite, value >= 0 { return value }
        }
        return nil
    }

    static func connect(_ host: String, tls: Bool) async -> Double? {
        guard valid(host), !Task.isCancelled else { return nil }
        let parameters: NWParameters
        if tls {
            let options = NWProtocolTLS.Options()
            let identity = ["1.1.1.1": "cloudflare-dns.com", "8.8.8.8": "dns.google"][host] ?? host
            sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, identity)
            parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        } else {
            parameters = .tcp
        }
        let link = NWConnection(host: NWEndpoint.Host(host), port: 443, using: parameters)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                let attempt = Handshake(link, reply)
                attempt.start()
            }
        } onCancel: { link.cancel() }
    }

    static func trace(_ target: String, ttl: Int, tries: Int) async throws -> [[String: Any]] {
        guard valid(target), (1...255).contains(ttl), (1...5).contains(tries) else {
            throw URLError(.badURL)
        }
        let path = target.contains(":") ? "/usr/sbin/traceroute6" : "/usr/sbin/traceroute"
        let args = ["-n", "-I", "-w", "1", "-m", String(ttl), "-q", String(tries), target]
        let text = try await run(path, args, timeout: min(120, Double(ttl * tries) + 6))
        let rows = hops(text, target: target)
        guard !rows.isEmpty else { throw URLError(.cannotConnectToHost) }
        return rows
    }

    // With -n, repeated probes for a single responder omit the address. A '*'
    // is one missing sample, never the end of the trace.
    static func hops(_ text: String, target: String) -> [[String: Any]] {
        var destination = target
        var results: [[String: Any]] = []
        var seen = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let first = words.first else { continue }
            if first == "traceroute" || first == "traceroute6" {
                if let resolved = words.dropFirst().map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: "(),")) })
                    .first(where: numeric) { destination = resolved }
                continue
            }
            guard let ttl = Int(first), (1...255).contains(ttl) else { continue }
            var responder: String?
            var current = Set<String>()
            for i in words.indices.dropFirst() {
                let word = words[i]
                if word == "*" {
                    results.append(["ttl": ttl, "address": "*", "status": "Нет ответа", "ms": NSNull()])
                } else if i + 1 < words.count, words[i + 1] == "ms", let ms = Double(word),
                          ms.isFinite, ms >= 0, let address = responder {
                    let marker = i + 2 < words.count ? words[i + 2] : ""
                    let same = sameHost(address, destination)
                    var status = same ? "Достигнут" : "TTL"
                    if marker.hasPrefix("!"), marker != "!" { status = unreachable(marker) }
                    if seen.contains(address) { status += " · повтор" }
                    current.insert(address)
                    results.append(["ttl": ttl, "address": address, "status": status, "ms": ms])
                } else if numeric(word) {
                    responder = word
                }
            }
            seen.formUnion(current)
        }
        return results
    }

    private static func sameHost(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        guard lhs.contains(":"), rhs.contains(":"),
              let a = IPv6Address(lhs), let b = IPv6Address(rhs) else { return false }
        return a.rawValue == b.rawValue
    }

    private static func unreachable(_ marker: String) -> String {
        switch marker {
        case "!H": return "DestinationHostUnreachable"
        case "!N": return "DestinationNetworkUnreachable"
        case "!P": return "DestinationProtocolUnreachable"
        case "!X", "!A": return "DestinationProhibited"
        default: return "DestinationUnreachable"
        }
    }

    static func route(_ target: String) async -> [String: String] {
        guard target == "default" || numeric(target) else { return [:] }
        let args = ["-n", "get"] + (target.contains(":") ? ["-inet6"] : []) + [target]
        guard let text = try? await run("/sbin/route", args, timeout: 2) else { return [:] }
        return routeFields(text)
    }

    static func routeFields(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            if parts[0] == "gateway", numeric(parts[1]) { result["gateway"] = parts[1] }
            if parts[0] == "interface", !parts[1].isEmpty { result["interface"] = parts[1] }
        }
        return result
    }

    static func neighbors() async -> [[String: String]] {
        async let arp = try? run("/usr/sbin/arp", ["-an"], timeout: 3)
        async let ndp = try? run("/usr/sbin/ndp", ["-an"], timeout: 3)
        return await neighborRows(arp: arp ?? "", ndp: ndp ?? "")
    }

    static func neighborRows(arp: String, ndp: String) -> [[String: String]] {
        var rows: [[String: String]] = []
        for line in arp.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count >= 4, words[2] == "at", words[1].first == "(", words[1].last == ")" else { continue }
            let ip = String(words[1].dropFirst().dropLast())
            guard numeric(ip), !ip.contains(":") else { continue }
            // An ARP cache entry alone cannot establish that the peer is online.
            let state = words[3] == "(incomplete)" ? "Incomplete" : words.contains("permanent") ? "Permanent" : "Cached"
            rows.append(["source": "ARP", "address": ip, "state": state])
            if rows.count == 32 { break }
        }
        let limit = rows.count + 32
        let states = ["I": "Incomplete", "R": "Reachable", "S": "Stale", "D": "Delay", "P": "Probe"]
        for line in ndp.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count >= 5, words[0].contains(":"), numeric(String(words[0])) else { continue }
            let state = words[3] == "permanent" ? "Permanent" : states[String(words[4])] ?? "Cached"
            rows.append(["source": "NDP", "address": String(words[0]), "state": state])
            if rows.count == limit { break }
        }
        return rows
    }

    private static func run(_ path: String, _ arguments: [String], timeout: TimeInterval) async throws -> String {
        try Task.checkCancellation()
        let child = Process()
        let pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = arguments
        child.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = pipe
        child.standardError = pipe // traceroute writes its resolved destination to stderr
        try child.run()
        let deadline = DispatchWorkItem {
            if child.isRunning { child.terminate() }
        }
        let queue = DispatchQueue.global(qos: .utility)
        queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }
        let output: Data = await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                // Drain before waiting for exit. Large neighbor tables can fill a pipe.
                queue.async {
                    var bytes = Data()
                    let handle = pipe.fileHandleForReading
                    while true {
                        let chunk = handle.readData(ofLength: 8192)
                        if chunk.isEmpty { break }
                        if bytes.count + chunk.count > 1_048_576 {
                            if child.isRunning { child.terminate() }
                            break
                        }
                        bytes.append(chunk)
                    }
                    try? handle.close()
                    child.waitUntilExit()
                    reply.resume(returning: bytes)
                }
            }
        } onCancel: {
            if child.isRunning { child.terminate() }
        }
        try Task.checkCancellation()
        return String(decoding: output, as: UTF8.self)
    }
}

// NWConnection state transitions and deadline run on one serial queue. Only the
// first terminal event is allowed to complete the Swift continuation.
private final class Handshake {
    private let connection: NWConnection
    private var reply: CheckedContinuation<Double?, Never>?
    private let queue = DispatchQueue(label: "libe-noc.probe")
    private let startTime = DispatchTime.now()

    init(_ connection: NWConnection, _ reply: CheckedContinuation<Double?, Never>) {
        self.connection = connection
        self.reply = reply
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                let elapsed = DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds
                finish(Double(elapsed) / 1_000_000)
            case .failed, .cancelled: finish(nil)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) { self.finish(nil) }
    }

    private func finish(_ value: Double?) {
        guard let reply else { return }
        self.reply = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        reply.resume(returning: value)
    }
}
