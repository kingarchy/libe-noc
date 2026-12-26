import Foundation
import XCTest
@testable import LibeNocMac

final class OwnersTests: XCTestCase {
    func testOnlyPublicLiteralsAreEligible() {
        let blocked = [
            "", "*", "host.example", "1.1.1.1\0test", "1.1.1.1&x=1", "1.1.1.1:443", "127.1",
            "0.0.0.0", "10.1.2.3", "100.64.0.1", "100.127.255.255", "127.0.0.1", "169.254.0.1",
            "172.16.0.1", "172.31.0.1", "192.0.2.1", "192.168.0.1", "198.18.0.1", "198.51.100.1",
            "203.0.113.1", "224.1.2.3", "255.255.255.255", "::1", "::ffff:192.168.1.1",
            "fd00::1", "fe80::1%en0", "ff02::1", "2001:db8::1", "3fff::1", "2002:a00::1",
            "2606:4700:4700::1111%en0"
        ]
        for address in blocked { XCTAssertFalse(Owners.eligible(address), address) }
        for address in ["1.1.1.1", "8.8.8.8", "2606:4700:4700::1111", "2001:4860:4860::8888"] {
            XCTAssertTrue(Owners.eligible(address), address)
        }
    }

    func testRipeFixtureAndUnannouncedPrefix() throws {
        let reply = """
        {"data":{"resource":"203.0.113.0/24","announced":true,"asns":[
          {"asn":64496,"holder":"Example A"},{"asn":64497,"holder":"Example B"}]}}
        """
        XCTAssertEqual(try Owners.parse(Data(reply.utf8)), "203.0.113.0/24 · AS64496 Example A / AS64497 Example B")
        let unannounced = #"{"data":{"resource":"203.0.113.0/24","announced":false}}"#
        XCTAssertEqual(try Owners.parse(Data(unannounced.utf8)), "Нет анонса в RIPE RIS")
        XCTAssertThrowsError(try Owners.parse(Data("{}".utf8)))
    }

    @MainActor
    func testLocalOverridesAndOptInCache() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("asn.tsv")
        let tsv = "malformed\r\n10.0.0.1\tLAN\tШлюз\r\n1.1.1.1\tAS64496\tLocal\r\n"
        try tsv.write(to: source, atomically: true, encoding: .utf8)
        let addresses = ["host.example", "10.0.0.1", "1.1.1.1", "8.8.8.8", "8.8.8.8"]
        var requested = [String]()
        let owners = Owners(directory: dir) { ip in
            requested.append(ip)
            return "AS64497 · Example"
        }
        XCTAssertEqual(owners.labels["10.0.0.1"], "LAN · Шлюз")
        XCTAssertEqual(owners.labels["1.1.1.1"], "AS64496 · Local")
        owners.update(online: false, addresses: addresses)
        await Task.yield()
        XCTAssertTrue(requested.isEmpty)
        owners.update(online: true, addresses: addresses)
        for _ in 0..<100 {
            if owners.labels["8.8.8.8"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        owners.update(online: false, addresses: [])
        XCTAssertEqual(requested, ["8.8.8.8"])
        XCTAssertTrue(owners.labels["8.8.8.8"]?.hasPrefix("AS64497 · Example · RIPE RIS ") == true)
        let cached = Owners(directory: dir) { _ in XCTFail("Should use cache"); return "" }
        XCTAssertEqual(cached.labels, owners.labels)
        cached.update(online: true, addresses: addresses)
        await Task.yield()
        cached.update(online: false, addresses: [])
        try "8.8.8.8\tAS64498\tLocal".write(to: source, atomically: true, encoding: .utf8)
        let local = Owners(directory: dir) { _ in XCTFail("Should use local labels"); return "" }
        XCTAssertEqual(local.labels["8.8.8.8"], "AS64498 · Local")
    }

    @MainActor
    func testDisablingCancelsPendingWork() async {
        let owners = Owners(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) { _ in
            XCTFail("Cancelled work must not perform a lookup")
            return ""
        }
        owners.update(online: true, addresses: ["1.1.1.1"])
        owners.update(online: false, addresses: [])
        await Task.yield()
        XCTAssertTrue(owners.labels.isEmpty)
        XCTAssertEqual(owners.error, "")
    }
}
