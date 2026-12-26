import Foundation
import XCTest
@testable import LibeNocMac

final class ProbeTests: XCTestCase {
    @MainActor
    func testMappedFirstHopDoesNotExpandSharingPermissions() async {
        let address = "::ffff:1.1.1.1"
        XCTAssertTrue(Monitor.suspicious([["ttl": 1, "address": address, "status": "Достигнут"]]))
        XCTAssertFalse(Monitor.isPublic("::ffff:192.168.1.1"))
        XCTAssertFalse(Owners.eligible(address))
    }

    // All fixtures are local text. None of the live probe methods run in these tests.
    func testSingleTargetValidation() {
        for target in ["192.0.2.1", "2001:db8::1", "fe80::1%en0", "client-2.example", "localhost"] {
            XCTAssertTrue(Probes.valid(target), target)
        }
        for target in ["", "-n", "-I", "example.com -m 100", "8.8.8.8/8", "one,two", "host;uname",
                       "bad\nname", "https://example.com", "host:443", "127.0.0.1\0-x", "fe80::1%-i",
                       "foo..bar", "bad-.name", "999.1.1.1", "0.0.0.0", "224.0.0.1", "::", "ff02::1",
                       "::ffff:224.0.0.1", "0xffffffff", "224.0.0.0x1",
                       String(repeating: "a", count: 64) + ".example"] {
            XCTAssertFalse(Probes.valid(target), target)
        }
    }

    func testPingAndRoutes() {
        XCTAssertEqual(Probes.pingTime("64 bytes from 192.0.2.1: icmp_seq=0 ttl=64 time=1.042 ms"), 1.042)
        XCTAssertNil(Probes.pingTime("Request timeout for icmp_seq 0"))
        XCTAssertNil(Probes.pingTime("time=nan ms"))
        XCTAssertEqual(Probes.routeFields("  gateway: 192.0.2.1\ninterface: en0"),
                       ["interface": "en0", "gateway": "192.0.2.1"])
        XCTAssertEqual(Probes.routeFields("gateway: fe80::1%en0\ninterface: utun3")["gateway"], "fe80::1%en0")
        XCTAssertNil(Probes.routeFields("gateway: link#11\ninterface: en0")["gateway"])
    }

    func testHostTraceWithSilentHopAndSeveralResponders() {
        let rows = Probes.hops("""
        traceroute to game.example (203.0.113.2), 32 hops max, 52 byte packets
         1  192.0.2.1  1.024 ms  0.991 ms
         2  * *
         3  192.0.2.1  3.534 ms  198.51.100.1  3.211 ms
         4  * 203.0.113.2  8.001 ms
        """, target: "game.example")
        XCTAssertEqual(rows.compactMap { $0["ttl"] as? Int }, [1, 1, 2, 2, 3, 3, 4, 4])
        XCTAssertEqual(rows.compactMap { $0["address"] as? String },
                       ["192.0.2.1", "192.0.2.1", "*", "*", "192.0.2.1", "198.51.100.1", "*", "203.0.113.2"])
        XCTAssertEqual(rows.compactMap { $0["status"] as? String },
                       ["TTL", "TTL", "Нет ответа", "Нет ответа", "TTL · повтор", "TTL", "Нет ответа", "Достигнут"])
        XCTAssertEqual(rows.first?["ms"] as? Double, 1.024)
        XCTAssertTrue(rows.first(where: { $0["address"] as? String == "*" })?["ms"] is NSNull)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(rows))
    }

    func testIPv6AndUnreachableResponses() {
        let rows = Probes.hops("1  2001:db8::2  0.311 ms\n2  2001:db8::1  2.003 ms", target: "2001:db8:0:0::1")
        XCTAssertEqual(rows.last?["status"] as? String, "Достигнут")
        let blocked = Probes.hops("1  192.0.2.1  1.110 ms !H", target: "192.0.2.1")
        XCTAssertEqual(blocked.first?["status"] as? String, "DestinationHostUnreachable")
        XCTAssertTrue(Probes.hops("traceroute: unknown host", target: "game.example").isEmpty)
    }

    func testLocalCachesContainOnlyIPsAndStatus() {
        let rows = Probes.neighborRows(arp: """
        ? (192.0.2.1) at 00:11:22:33:44:55 on en0 ifscope [ethernet]
        ? (192.0.2.2) at (incomplete) on en0 ifscope [ethernet]
        ? (224.0.0.1) at 01:00:5e:00:00:01 on en0 ifscope permanent [ethernet]
        """, ndp: """
        Neighbor Linklayer Address Netif Expire St Flgs Prbs
        fe80::1%en0 00:11:22:33:44:55 en0 23h56m4s R R
        2001:db8::3 00:11:22:33:44:55 en0 expired S
        """)
        XCTAssertEqual(rows, [
            ["source": "ARP", "address": "192.0.2.1", "state": "Cached"],
            ["source": "ARP", "address": "192.0.2.2", "state": "Incomplete"],
            ["source": "NDP", "address": "fe80::1%en0", "state": "Reachable"],
            ["source": "NDP", "address": "2001:db8::3", "state": "Stale"]
        ])
    }
}
