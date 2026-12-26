import Foundation
import XCTest
@testable import LibeNocMac

final class MonitorTests: XCTestCase {
    // All tests drive the model synchronously. No timer, probes, or network-facing commands.
    @MainActor
    private func fixture() throws -> Monitor {
        let suite = "io.github.libe-noc.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: directory)
        }
        let source = "192.0.2.1\tLAN\tGateway\n192.0.2.2\tLAN\tUnobserved\n"
        try source.write(to: directory.appendingPathComponent("asn.tsv"), atomically: true, encoding: .utf8)
        return Monitor(directory: directory, defaults: defaults)
    }

    private func roundTrip(_ payload: Fields) throws -> Fields {
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Fields)
    }

    private func hop(_ ttl: Int, _ ip: String, _ status: String = "TTL") -> Fields {
        ["ttl": ttl, "address": ip, "status": status, "ms": NSNull()]
    }

    private func row(_ time: Int64) -> [Any] {
        [time, NSNull(), NSNull(), 8.0, 10.0, 11.0, 0.0, NSNull(), true, false, false]
    }

    @MainActor
    func testDashboardPayloadsPreserveGapsAndLimitLabelsToVisibleNodes() async throws {
        let monitor = try fixture()
        let now = milliseconds()
        monitor.log.sample(row(now - 30 * 60_000))
        monitor.log.sample(row(now))
        monitor.log.record("Gateway", "192.0.2.1", [hop(1, "192.0.2.1", "Gateway")])
        let data = try roundTrip(monitor.overview(minutes: 15))
        XCTAssertEqual(data["monitoring"] as? Bool, false)
        let rows = try XCTUnwrap(data["rows"] as? [[Any]])
        XCTAssertEqual(rows.count, 1)
        let last = try XCTUnwrap(rows.last)
        XCTAssertEqual(last.first as? Int64, now)
        XCTAssertTrue(last[1] is NSNull)
        XCTAssertEqual(last[6] as? Double, 0)
        XCTAssertTrue(last[7] is NSNull)
        XCTAssertEqual(last[10] as? Bool, false)
        let fast = try roundTrip(monitor.fast())
        XCTAssertEqual(fast["active"] as? Bool, false)
        XCTAssertTrue(fast["telemetry"] is NSNull)
        XCTAssertTrue(fast["capacity"] is NSNull)
        XCTAssertEqual((fast["traffic"] as? [[Any]])?.count, 0)
        let intel = try roundTrip(monitor.intel())
        XCTAssertEqual(intel["type"] as? String, "intel")
        XCTAssertEqual(intel["online"] as? Bool, false)
        XCTAssertEqual(intel["owners"] as? [String: String], ["192.0.2.1": "LAN · Gateway"])
        XCTAssertEqual((intel["links"] as? [Fields])?.first?["from"] as? String, "LOCAL")
    }

    @MainActor
    func testPreferencesAndBoundedNoteSurviveRelaunch() async throws {
        let monitor = try fixture()
        var replies = [Fields]()
        monitor.post = { replies.append($0) }
        monitor.explore(["ttl": 21, "tries": 3, "days": 4, "online": false])
        monitor.explore(["ttl": 256, "tries": 4, "days": 5, "online": false])
        XCTAssertEqual(replies.last?["type"] as? String, "toast")
        let note = String(repeating: "я", count: 300)
        monitor.explore(["note": note])
        XCTAssertEqual(replies.last?["type"] as? String, "intel")
        let restored = Monitor(directory: monitor.log.directory, defaults: monitor.defaults)
        let intel = try roundTrip(restored.intel())
        XCTAssertEqual(intel["ttl"] as? Int, 21)
        XCTAssertEqual(intel["tries"] as? Int, 3)
        XCTAssertEqual(intel["days"] as? Int, 4)
        let mark = try XCTUnwrap((intel["events"] as? [Fields])?.first)
        XCTAssertEqual(mark["kind"] as? String, "Mark")
        XCTAssertEqual(mark["text"] as? String, String(note.prefix(256)))
    }

    @MainActor
    func testNoTargetSessionFinalizesOnCloseAndRestoresMarkers() async throws {
        let monitor = try fixture()
        monitor.toggleSession("  ")
        XCTAssertTrue(monitor.recording)
        XCTAssertFalse(monitor.monitoring)
        monitor.sessions.mark()
        let live = try roundTrip(monitor.fast())
        let id = try XCTUnwrap(live["session"] as? String)
        XCTAssertFalse(id.isEmpty)
        XCTAssertEqual(live["target"] as? String, "")
        XCTAssertEqual((live["markers"] as? [String])?.count, 1)
        monitor.close()
        XCTAssertFalse(monitor.recording)
        let archive = Recordings(directory: monitor.log.directory)
        let report = try roundTrip(archive.load(id))
        let info = try XCTUnwrap(report["info"] as? Fields)
        XCTAssertEqual(info["active"] as? Bool, false)
        XCTAssertEqual(info["marks"] as? Int, 1)
        let graph = try XCTUnwrap(report["graph"] as? Fields)
        XCTAssertEqual((graph["probes"] as? [[Any]])?.count, 0)
    }

    @MainActor
    func testOnlyFirstHopPublicDestinationRepliesAreSuspicious() async {
        XCTAssertTrue(Monitor.suspicious([hop(1, "1.1.1.1", "Достигнут")]))
        XCTAssertFalse(Monitor.suspicious([hop(1, "1.1.1.1"), hop(2, "1.1.1.1", "Достигнут")]))
        XCTAssertFalse(Monitor.suspicious([hop(1, "192.168.1.1", "Достигнут")]))
        XCTAssertTrue(Monitor.tunnel("utun4"))
        XCTAssertFalse(Monitor.tunnel("en0"))
    }

    func testAlertsDebounceAndSkipUnconfiguredNodes() throws {
        let log = try temporaryLog()
        var messages = [String]()
        log.notify = { messages.append($0) }
        for i in 1...4 { log.sample(row(Int64(i) * 10_000)) }
        XCTAssertTrue(messages.isEmpty)
        for _ in 1...4 { log.check("TCP", nil) }
        XCTAssertEqual(messages.count, 1)
        log.check("TCP", 10)
        XCTAssertEqual(messages.count, 1)
        log.check("TCP", 10)
        XCTAssertEqual(messages.count, 2)
        for _ in 1...6 { log.check("TCP", 10) }
        log.check("TCP", 80)
        log.check("TCP", 90)
        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual((log.snapshot()["alerts"] as? [Fields])?.count, 2)
        XCTAssertEqual(log.events.count, 3)
    }

    func testRouteChangesIgnoreReplyOrderButDetectMissingTTL() throws {
        let log = try temporaryLog()
        let end = "203.0.113.8"
        let a = hop(1, "192.0.2.1"), b = hop(1, "192.0.2.2"), c = hop(2, "198.51.100.1")
        let destination = hop(3, end, "Достигнут")
        log.record("ICMP", end, [a, b, c, destination])
        log.record("ICMP", end, [b, a, a, c, destination])
        XCTAssertTrue(log.events.isEmpty)
        log.record("ICMP", end, [a, b, hop(2, "*", "Нет ответа"), destination])
        let intel = try roundTrip(log.snapshot())
        XCTAssertEqual((intel["alerts"] as? [Fields])?.count, 1)
        let links = try XCTUnwrap(intel["links"] as? [Fields])
        XCTAssertFalse(links.contains { $0["to"] as? String == "*" })
        let old = try XCTUnwrap(links.first { $0["from"] as? String == "198.51.100.1" })
        XCTAssertEqual(old["current"] as? Bool, false)
        XCTAssertEqual(old["count"] as? Int, 2)
        let current = try XCTUnwrap(links.first {
            $0["to"] as? String == end && $0["current"] as? Bool == true
        })
        XCTAssertEqual(current["reason"] as? String, "TTL gap")
    }

    func testContextChangeClearsMeasurementsWithoutDiscardingJournal() throws {
        let log = try temporaryLog()
        log.setContext("en0")
        log.sample(row(milliseconds()))
        log.record("ARP", "192.0.2.1", [hop(1, "192.0.2.1")])
        log.note("Mark", "offline sample")
        log.persist()
        XCTAssertTrue(log.error.isEmpty)
        let restored = Observations(directory: log.directory)
        restored.setContext("en0")
        XCTAssertEqual(restored.rows.count, 1)
        restored.setContext("utun0")
        XCTAssertTrue(restored.rows.isEmpty)
        XCTAssertEqual(restored.events.count, 2)
        XCTAssertEqual(restored.paths.count, 1)
        restored.trim(now: milliseconds() + 8 * 86_400_000)
        XCTAssertTrue(restored.events.isEmpty)
        XCTAssertTrue(restored.paths.isEmpty)
    }

    private func temporaryLog() throws -> Observations {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let log = Observations(directory: directory)
        XCTAssertTrue(log.error.isEmpty)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return log
    }
}
