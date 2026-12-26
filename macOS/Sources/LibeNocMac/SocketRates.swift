import Foundation

/// Some Darwin versions expose cumulative per-socket counters in netstat -vv.
/// A snapshot cannot tell when individual packets arrived.
struct SocketRates {
    struct Snapshot: Sendable {
        let pid: Int32
        let local: String
        let remote: String
        let generation: UInt64
        let rxBytes: UInt64
        let txBytes: UInt64
        let rxPackets: UInt64
        let txPackets: UInt64
        let uptime: TimeInterval
    }

    private var previous: Snapshot?

    mutating func update(_ sample: Snapshot?) -> [String: Double]? {
        defer { previous = sample }
        guard let old = previous, let new = sample, old.pid == new.pid, old.local == new.local,
              old.remote == new.remote, old.generation == new.generation,
              new.rxBytes >= old.rxBytes, new.txBytes >= old.txBytes,
              new.rxPackets >= old.rxPackets, new.txPackets >= old.txPackets,
              new.rxPackets > 0 || new.txPackets > 0 else { return nil }
        let seconds = new.uptime - old.uptime
        guard seconds >= 0.25, seconds <= 3 else { return nil }
        return ["rxPps": Double(new.rxPackets - old.rxPackets) / seconds,
                "txPps": Double(new.txPackets - old.txPackets) / seconds,
                "rxKbps": Double(new.rxBytes - old.rxBytes) * 0.008 / seconds,
                "txKbps": Double(new.txBytes - old.txBytes) * 0.008 / seconds]
    }

    /// Convert lsof's [address]:port to netstat's address.port without DNS.
    private static func numeric(_ endpoint: Substring) -> String? {
        guard let colon = endpoint.lastIndex(of: ":"),
              let port = UInt16(endpoint[endpoint.index(after: colon)...]), port > 0 else { return nil }
        var host = endpoint[..<colon]
        if host.hasPrefix("[") && host.hasSuffix("]") { host = host.dropFirst().dropLast() }
        guard !host.isEmpty, host != "*" else { return nil }
        return "\(host).\(port)"
    }

    static func parse(_ output: String, socket: String, pid: Int32, uptime: TimeInterval) -> Snapshot? {
        let parts = socket.components(separatedBy: "->")
        guard pid > 0, parts.count == 2, let local = numeric(parts[0][...]),
              let remote = numeric(parts[1][...]) else { return nil }
        var enabled = false
        var match: Snapshot?
        for line in output.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("Proto") {
                enabled = line.contains("rxbytes/packets") && line.contains("txbytes/packets")
                    && line.contains("process:pid") && line.contains("eprocess:epid") && line.contains("gencnt")
                continue
            }
            guard enabled, line.hasPrefix("udp"), line.contains(remote) else { continue }
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 19, fields[3] == local, fields[4] == remote else { continue }
            // Apple network_cmds netstat.tproj/main.c, print_socket_stats_data:
            // names can contain spaces. Parse the two PID columns between queue limits and flags.
            let flags = fields.count - 8
            let identity = fields[9..<flags].joined(separator: " ").split(separator: ":", omittingEmptySubsequences: false)
            guard identity.count == 3, let first = identity[1].split(separator: " ").first,
                  Int32(first) == pid, identity[2].isEmpty || Int32(identity[2]) == pid,
                  fields[flags + 2].count == 16,
                  let generation = UInt64(fields[flags + 2], radix: 16), generation != 0 else { continue }
            let rx = fields[5].split(separator: "/", omittingEmptySubsequences: false)
            let tx = fields[6].split(separator: "/", omittingEmptySubsequences: false)
            guard match == nil, rx.count == 2, tx.count == 2,
                  let rb = UInt64(rx[0]), let rp = UInt64(rx[1]),
                  let tb = UInt64(tx[0]), let tp = UInt64(tx[1]) else { return nil }
            match = Snapshot(pid: pid, local: local, remote: remote, generation: generation,
                             rxBytes: rb, txBytes: tb, rxPackets: rp, txPackets: tp, uptime: uptime)
        }
        return match
    }
}
