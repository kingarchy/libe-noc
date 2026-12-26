import Foundation
import NocCore
import XCTest

final class TrafficMeterTests: XCTestCase {
    private let time = Date(timeIntervalSince1970: 1_700_000_000.125)
    private let start = InterfaceTotals(name: "en0", index: 1, rx: 100, tx: 200)

    private func assertGap(_ sample: TrafficSample, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(sample.rxMbps, file: file, line: line)
        XCTAssertNil(sample.txMbps, file: file, line: line)
    }

    func testMonotonicRatesAndIdleCounters() {
        var meter = TrafficMeter()
        assertGap(meter.record(start, uptime: 0, timestamp: time))
        let next = InterfaceTotals(name: "en0", index: 1, rx: 1_250_100, tx: 125_200)
        let earlier = time.addingTimeInterval(-60)
        let result = meter.record(next, uptime: 0.5, timestamp: earlier)
        XCTAssertEqual(result, TrafficSample(timestamp: earlier, rxMbps: 20, txMbps: 2))
        let idle = meter.record(next, uptime: 5.5, timestamp: time)
        XCTAssertEqual(idle, TrafficSample(timestamp: time, rxMbps: 0, txMbps: 0))
    }

    func testPausesAndTimeDiscontinuitiesStartNewIntervals() {
        for jump in [10.0, 9.0, 15.001] {
            var meter = TrafficMeter()
            assertGap(meter.record(start, uptime: 10, timestamp: time))
            assertGap(meter.record(start, uptime: jump, timestamp: time))
            XCTAssertEqual(meter.record(start, uptime: jump + 1, timestamp: time).rxMbps, 0)
        }
    }

    func testMissingInterfaceInvalidUptimeAndExplicitReset() {
        var meter = TrafficMeter()
        assertGap(meter.record(start, uptime: 1, timestamp: time))
        assertGap(meter.record(nil, uptime: 2, timestamp: time))
        assertGap(meter.record(start, uptime: 3, timestamp: time))
        assertGap(meter.record(start, uptime: .nan, timestamp: time))
        assertGap(meter.record(start, uptime: 4, timestamp: time))
        meter.reset()
        assertGap(meter.record(start, uptime: 5, timestamp: time))
    }

    func testInterfaceIdentityUsesBothIndexAndName() {
        var meter = TrafficMeter()
        let renamed = InterfaceTotals(name: "en1", index: 1, rx: 500, tx: 600)
        let replaced = InterfaceTotals(name: "en1", index: 2, rx: 700, tx: 800)
        assertGap(meter.record(start, uptime: 1, timestamp: time))
        assertGap(meter.record(renamed, uptime: 2, timestamp: time))
        assertGap(meter.record(replaced, uptime: 3, timestamp: time))
        XCTAssertEqual(meter.record(replaced, uptime: 4, timestamp: time).txMbps, 0)
    }

    func testIndependentResetsAndLargeCounters() {
        var meter = TrafficMeter()
        let first = InterfaceTotals(name: "en0", index: 1, rx: UInt64.max - 1, tx: 100)
        let second = InterfaceTotals(name: "en0", index: 1, rx: .max, tx: 0)
        assertGap(meter.record(first, uptime: 1, timestamp: time))
        let txReset = meter.record(second, uptime: 2, timestamp: time)
        XCTAssertEqual(txReset.rxMbps, 0.000008)
        XCTAssertNil(txReset.txMbps)
        let rxReset = meter.record(start, uptime: 3, timestamp: time)
        XCTAssertNil(rxReset.rxMbps)
        XCTAssertEqual(rxReset.txMbps, 0.0016)
        XCTAssertEqual(meter.record(start, uptime: 4, timestamp: time).rxMbps, 0)
    }

    func testCSVIncludesGapsAndUsesDecimalPoint() {
        let header = "unix_ms,rx_mbps,tx_mbps\n"
        XCTAssertEqual(TrafficCSV.encode([]), header)
        let samples = [
            TrafficSample(timestamp: time, rxMbps: nil, txMbps: nil),
            TrafficSample(timestamp: time.addingTimeInterval(1), rxMbps: 10.36, txMbps: 0),
            TrafficSample(timestamp: time.addingTimeInterval(2), rxMbps: nil, txMbps: 1.24)
        ]
        XCTAssertEqual(
            TrafficCSV.encode(samples),
            header + "1700000000125,,\n1700000001125,10.4,0.0\n1700000002125,,1.2\n"
        )
    }
}
