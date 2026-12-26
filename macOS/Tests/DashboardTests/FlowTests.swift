import XCTest
@testable import LibeNocMac

final class FlowTests: XCTestCase {
    private func flow(_ output: String?, english: Bool = false) -> [String: Any] {
        FlowMonitor.observation(output, pid: 42, name: "Example", english: english)
    }

    func testConnectedPeerAndUnknownMetrics() {
        let output = """
        p13
        n*:1234->192.0.2.4:89
        p42
        n*:7777
        n192.0.2.2:40000->192.0.2.10:27015
        n192.0.2.2:40001->192.0.2.10:27015
        n192.0.2.2:40002->192.0.2.3:53
        """
        let candidate = flow(output)
        XCTAssertEqual(candidate["found"] as? Bool, true)
        XCTAssertEqual(candidate["address"] as? String, "192.0.2.10")
        XCTAssertEqual(candidate["endpoint"] as? String, "192.0.2.10:27015")
        XCTAssertEqual(candidate["process"] as? String, "Example")
        for key in ["rxPps", "txPps", "rxKbps", "txKbps", "rxGapMs", "txGapMs"] {
            XCTAssertTrue(candidate[key] is NSNull)
        }
        XCTAssertTrue(JSONSerialization.isValidJSONObject(candidate))
        XCTAssertNotEqual(candidate["state"] as? String, flow(output, english: true)["state"] as? String)
    }

    func testIPv6AndAmbiguousPeer() {
        let output = "p42\nn[2001:db8::1]:4200->[2001:db8::7]:6100\n"
        XCTAssertEqual(flow(output)["address"] as? String, "2001:db8::7")
        XCTAssertEqual(flow(output)["endpoint"] as? String, "[2001:db8::7]:6100")
        let ambiguous = flow(output + "n*:1234->198.51.100.1:6100")
        XCTAssertEqual(ambiguous["found"] as? Bool, false)
        XCTAssertEqual(ambiguous["endpoint"] as? String, "")
    }

    func testIgnoresUnconnectedLocalAndInvalidPeers() {
        for remote in ["127.0.0.1:42", "0.0.0.0:42", "224.1.1.1:42", "[::]:42", "[::1]:42",
                       "[::ffff:127.0.0.1]:42", "[ff02::1]:42", "bad.example:1234", "192.0.2.1:0",
                       "192.0.2.1:70000", "192.0.2.1:5353", "*:*"] {
            XCTAssertEqual(flow("p42\nn*:4321->" + remote)["found"] as? Bool, false, remote)
        }
        XCTAssertEqual(flow("p42\nn*:4000\np2\nn*:4000->203.0.113.1:8000")["found"] as? Bool, false)
        XCTAssertEqual(flow(nil)["found"] as? Bool, false)
    }

    private func read(_ rows: String, header: String = FlowMonitor.header, since: Int64 = 1) throws -> [String: Any]? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try (header + "\r\n" + rows).write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        return FlowMonitor.telemetry(file, since: since, now: 100000, game: "example", endpoint: "192.0.2.1:90")
    }

    func testCSVChoosesNewestCompatibleRowAndPreservesMissingFields() throws {
        let rows = [
            "99999,ExAmPlE,192.0.2.1:90,25.5,2,,0,0.5,,100",
            "100000,other,192.0.2.1:90,10,,,,,,",
            "100001,example,192.0.2.2:90,11,,,,,,",
            "99998,example,,99,,,,,,"
        ].joined(separator: "\r\n")
        let sample = try XCTUnwrap(read(rows, header: "\u{feff}" + FlowMonitor.header))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(sample))
        XCTAssertEqual(sample["unix_ms"] as? Int64, 99999)
        XCTAssertEqual(sample["source"] as? String, "CSV")
        XCTAssertEqual(sample["rtt"] as? Double, 25.5)
        XCTAssertEqual(sample["rxLoss"] as? Double, 0)
        XCTAssertEqual(sample["txLoss"] as? Double, 0.5)
        XCTAssertEqual(sample["txMiss"] as? Double, 100)
        XCTAssertTrue(sample["txJitter"] is NSNull)
        XCTAssertTrue(sample["rxMiss"] is NSNull)
    }

    func testCSVValidationAndTimeWindow() throws {
        for metrics in ["NaN,,,,,,", "inf,,,,,,", "100001,,,,,,", "1,2,3,101,,,", ",,,,,,", "3,-1,,,,,"] {
            XCTAssertNil(try read("100000,example,," + metrics), metrics)
        }
        XCTAssertNil(try read("99999,example,,25,,,,,,", since: 100000))
        XCTAssertNil(try read("39999,example,,25,,,,,,"))
        XCTAssertNil(try read("105001,example,,25,,,,,,"))
        XCTAssertNil(try read("100000,example,,25,,,,,,", header: "wrong"))
        XCTAssertNotNil(try read("40000,example,,25,,,,,,"))
        XCTAssertNotNil(try read("105000,example,,25,,,,,,"))
    }

    func testLargeCSVReadsOnlyTail() throws {
        let rows = "100000,example,,1,,,,,,\n" + String(repeating: "empty\n", count: 12000)
        XCTAssertNil(try read(rows))
        let sample = try XCTUnwrap(read(rows + "99000,example,,27,,,,,,"))
        XCTAssertEqual(sample["rtt"] as? Double, 27)
    }
}
