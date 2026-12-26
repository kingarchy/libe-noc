import Foundation

public struct InterfaceTotals: Equatable, Sendable {
    public let name: String
    public let index: UInt32
    public let rx: UInt64
    public let tx: UInt64
    public let bitsPerSecond: UInt64

    public init(name: String, index: UInt32, rx: UInt64, tx: UInt64, bitsPerSecond: UInt64 = 0) {
        self.name = name
        self.index = index
        self.rx = rx
        self.tx = tx
        self.bitsPerSecond = bitsPerSecond
    }
}

public struct TrafficSample: Equatable, Sendable {
    public let timestamp: Date
    public let rxMbps: Double?
    public let txMbps: Double?

    public init(timestamp: Date, rxMbps: Double?, txMbps: Double?) {
        self.timestamp = timestamp
        self.rxMbps = rxMbps
        self.txMbps = txMbps
    }
}

public struct TrafficMeter: Sendable {
    private var previous: (totals: InterfaceTotals, uptime: TimeInterval)?

    public init() {}

    public mutating func reset() {
        previous = nil
    }

    /// Rates use monotonic time. The wall clock only labels samples.
    public mutating func record(
        _ totals: InterfaceTotals?, uptime: TimeInterval, timestamp: Date
    ) -> TrafficSample {
        let gap = TrafficSample(timestamp: timestamp, rxMbps: nil, txMbps: nil)
        guard let totals, uptime.isFinite, uptime >= 0 else {
            reset()
            return gap
        }

        defer { previous = (totals, uptime) }
        guard let prior = previous, prior.totals.index == totals.index,
              prior.totals.name == totals.name else { return gap }
        let elapsed = uptime - prior.uptime
        guard elapsed > 0, elapsed <= 5 else { return gap }

        func rate(_ current: UInt64, _ last: UInt64) -> Double? {
            guard current >= last else { return nil }
            // Subtract before converting so large cumulative counters keep small deltas.
            let mbps = Double(current - last) * 8 / 1_000_000 / elapsed
            return mbps.isFinite ? mbps : nil
        }

        return TrafficSample(
            timestamp: timestamp,
            rxMbps: rate(totals.rx, prior.totals.rx),
            txMbps: rate(totals.tx, prior.totals.tx)
        )
    }
}

public enum TrafficCSV {
    /// Matches the Windows FastSampler traffic file, including blank measurements.
    public static func encode(_ samples: [TrafficSample]) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        func field(_ value: Double?) -> String {
            guard let value, value.isFinite else { return "" }
            return String(format: "%.1f", locale: locale, value)
        }

        var result = "unix_ms,rx_mbps,tx_mbps\n"
        for sample in samples {
            let milliseconds = sample.timestamp.timeIntervalSince1970 * 1_000
            guard let time = Int64(exactly: milliseconds.rounded(.towardZero)) else { continue }
            result += "\(time),\(field(sample.rxMbps)),\(field(sample.txMbps))\n"
        }
        return result
    }
}
