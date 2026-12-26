import XCTest
@testable import LibeNocMac

final class SocketRatesTests: XCTestCase {
    private let header = "Proto Recv-Q Send-Q Local Address Foreign Address (state) rxbytes/packets txbytes/packets rhiwat shiwat process:pid eprocess:epid state options gencnt flags flags1 usecnt rtncnt fltrs"
    private let socket = "192.0.2.10:50001->198.51.100.1:8000"
    private let row = "udp4 0 0 192.0.2.10.50001 198.51.100.1.8000 1000/10 250/5 9216 9216 Example Game:42     :      00102 00000000 00000000000000ab 00000000 00000000 1 0 000000"

    private func parse(_ line: String, _ time: Double = 1) -> SocketRates.Snapshot? {
        SocketRates.parse(header + "\n" + line, socket: socket, pid: 42, uptime: time)
    }

    func testUsesMatchingPIDAndBothAddresses() throws {
        for other in [row.replacingOccurrences(of: "Game:42", with: "Game:142"),
                      row.replacingOccurrences(of: "50001", with: "50002"),
                      row.replacingOccurrences(of: "8000", with: "8001"),
                      row.replacingOccurrences(of: " : ", with: " Helper:50 "),
                      row.replacingOccurrences(of: "1000/10", with: "1000/"),
                      row.replacingOccurrences(of: "00000000000000ab", with: "unknown")] {
            XCTAssertNil(parse(other))
        }
        let observation = try XCTUnwrap(parse(row.replacingOccurrences(of: "Game:42", with: "Game:142") + "\n" + row))
        XCTAssertEqual(observation.generation, 171)
        XCTAssertEqual(observation.rxPackets, 10)
        XCTAssertEqual(observation.txBytes, 250)
        XCTAssertNil(parse(row + "\n" + row))
        XCTAssertNil(SocketRates.parse(row, socket: socket, pid: 42, uptime: 1))
        XCTAssertNil(SocketRates.parse(header.replacingOccurrences(of: "/packets", with: "") + "\n" + row,
                                       socket: socket, pid: 42, uptime: 1))
    }

    func testIPv6AndEffectivePID() {
        let v6 = row.replacingOccurrences(of: "udp4", with: "udp6")
            .replacingOccurrences(of: "192.0.2.10", with: "2001:db8::1")
            .replacingOccurrences(of: "198.51.100.1", with: "2001:db8::2")
            .replacingOccurrences(of: " : ", with: " Example Game:42 ")
        let endpoint = "[2001:db8::1]:50001->[2001:db8::2]:8000"
        let snapshot = SocketRates.parse(header + "\n" + v6, socket: endpoint, pid: 42, uptime: 1)
        XCTAssertEqual(snapshot?.txPackets, 5)
    }

    func testReportsOnlyAverageRatesOverElapsedTime() throws {
        var meter = SocketRates()
        XCTAssertNil(meter.update(parse(row)))
        let next = row.replacingOccurrences(of: "1000/10 250/5", with: "3000/50 750/25")
        let values = try XCTUnwrap(meter.update(parse(next, 3)))
        XCTAssertEqual(values, ["rxPps": 20, "txPps": 10, "rxKbps": 8, "txKbps": 2])
        XCTAssertEqual(meter.update(parse(next, 4))?["rxPps"], 0)
        XCTAssertNil(meter.update(parse(row, 5)))
    }

    func testTimeGapsResetsAndNewSocketsInvalidateBaseline() {
        var meter = SocketRates()
        let next = row.replacingOccurrences(of: "00000000000000ab", with: "00000000000000ac")
        XCTAssertNil(meter.update(parse(row)))
        XCTAssertNil(meter.update(parse(next, 2)))
        XCTAssertNil(meter.update(parse(next, 10)))
        XCTAssertNil(meter.update(parse(next, 10)))
        XCTAssertNil(meter.update(nil))
        XCTAssertNil(meter.update(parse(next, 11)))
        let zero = row.replacingOccurrences(of: "1000/10 250/5", with: "0/0 0/0")
        XCTAssertNil(meter.update(parse(zero, 12)))
        XCTAssertNil(meter.update(parse(zero, 13)))
    }
}
