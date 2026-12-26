import Foundation
import XCTest
@testable import LibeNocMac

final class RecordingsTests: XCTestCase {
    private typealias Object = [String: Any]
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let begin: Int64 = 1_700_000_000_000
    private let destination = "203.0.113.42"

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func tick(_ archive: Recordings, _ offset: Int64, gateway: Double? = 1,
                      reference: Double? = 20, game: Double? = 15, attempted: Bool = true,
                      epoch: Int = 1, tunnel: Bool = false, flow: Object = [:], telemetry: Object? = nil) {
        archive.sample(time: begin + offset, gateway: gateway, reference: reference, game: game,
                       attempted: attempted, epoch: epoch, target: destination, adapter: "en0",
                       tunnel: tunnel, flow: flow, telemetry: telemetry)
    }

    func testRollingGraphWindowRouteChangeAndMissingAttempts() throws {
        let start = begin
        let archive = Recordings(directory: directory, clock: { start })
        tick(archive, 0)
        XCTAssertEqual(archive.graph["probeCount"] as? Int, 0)
        archive.start(target: destination)
        tick(archive, 0, reference: 10, game: nil)
        tick(archive, 1_000, reference: 30, game: 20)
        tick(archive, 2_000, game: nil, attempted: false)
        tick(archive, 3_000, game: 0, epoch: 2, tunnel: true)
        tick(archive, 4_000, game: 30, epoch: 2, tunnel: true)
        tick(archive, 8_000, game: 40, epoch: 2, tunnel: true)
        let graph = archive.graph
        XCTAssertTrue(JSONSerialization.isValidJSONObject(graph))
        let rows = try XCTUnwrap(graph["probes"] as? [[Any]])
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows[1].count, 11)
        XCTAssertEqual(rows[1][5] as? Double, 20)
        XCTAssertEqual(rows[1][9] as? Double, 50)
        XCTAssertEqual(rows[2][9] as? Double, 50)
        XCTAssertTrue(rows[3][3] is NSNull)
        XCTAssertTrue(rows[3][5] is NSNull)
        XCTAssertTrue(rows[3][9] is NSNull)
        XCTAssertEqual(rows[4][9] as? Double, 0)
        XCTAssertTrue(rows[5][6] is NSNull)
        let report = try archive.load(archive.id)
        XCTAssertEqual((report["gameProbe"] as? Object)?["count"] as? Int, 4)
        XCTAssertEqual((report["routeSegments"] as? [Object])?.count, 2)
        XCTAssertEqual((report["info"] as? Object)?["vpn"] as? String, "смешанный")
    }

    func testLagWindowDeduplicationAndReopen() throws {
        var now = begin
        let archive = Recordings(directory: directory, clock: { now })
        archive.start(target: destination)
        let first = archive.id
        tick(archive, 0, gateway: 100, reference: 200)
        now += 4_000
        archive.mark()
        let flow: Object = ["found": true, "endpoint": "203.0.113.42:1234", "process": "Example",
                            "rxPps": 60, "txPps": 18, "rxGapMs": 140, "txGapMs": NSNull()]
        let game: Object = ["unix_ms": now, "rtt": 42.5, "txMiss": 0.5]
        tick(archive, 4_000, gateway: 2, reference: 30, flow: flow, telemetry: game)
        tick(archive, 7_000, gateway: 3, reference: nil, telemetry: game)
        tick(archive, 7_001, gateway: 99)
        XCTAssertEqual(archive.elapsed, 4)
        XCTAssertEqual(archive.markers.count, 1)
        now += 4_000
        archive.stop()
        XCTAssertNil(archive.saveError)
        archive.mark()
        tick(archive, 9_000)
        let restored = Recordings(directory: directory)
        XCTAssertEqual(restored.id, first)
        XCTAssertFalse(restored.active)
        XCTAssertEqual(restored.list().count, 1)
        let overview = try XCTUnwrap(restored.list().first)
        XCTAssertEqual(overview["game"] as? String, "Example")
        XCTAssertEqual(overview["marks"] as? Int, 1)
        XCTAssertEqual(overview["active"] as? Bool, false)
        let report = try restored.load(first)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(report))
        let graph = try XCTUnwrap(report["graph"] as? Object)
        XCTAssertEqual(graph["probeCount"] as? Int, 4)
        XCTAssertEqual(graph["telemetryCount"] as? Int, 1)
        XCTAssertEqual((graph["telemetry"] as? [[Any]])?.first?.count, 8)
        XCTAssertEqual((report["gameRtt"] as? Object)?["p95"] as? Double, 42.5)
        XCTAssertEqual((report["reference"] as? Object)?["failedPct"] as? Double, 25)
        XCTAssertEqual((report["gateway"] as? Object)?["p50"] as? Double, 3)
        XCTAssertEqual((report["rxPps"] as? Object)?["ok"] as? Int, 1)
        let lag = try XCTUnwrap((report["lagEvents"] as? [Object])?.first)
        XCTAssertEqual(lag["gateway"] as? Double, 3)
        XCTAssertEqual(lag["reference"] as? Double, 30)
        XCTAssertEqual(lag["rxGap"] as? Double, 140)
        XCTAssertTrue(lag["txGap"] is NSNull)
        XCTAssertEqual(lag["observed"] as? Bool, true)
    }

    func testUnmeasuredGatewayAndUDPDoNotImplyFailuresOrSuccesses() throws {
        let start = begin
        let archive = Recordings(directory: directory, clock: { start })
        archive.start(target: destination)
        archive.mark()
        archive.sample(time: begin, gateway: nil, reference: 10, game: nil, attempted: false,
                       epoch: 1, target: destination, adapter: "en0", tunnel: false,
                       flow: ["found": true, "rxGapMs": NSNull(), "txGapMs": NSNull()],
                       telemetry: nil, gatewayAttempted: false)
        let rows = try XCTUnwrap(archive.graph["probes"] as? [[Any]])
        XCTAssertTrue(rows[0][7] is NSNull)
        let report = try archive.load(archive.id)
        let gateway = try XCTUnwrap(report["gateway"] as? Object)
        XCTAssertEqual(gateway["count"] as? Int, 0)
        XCTAssertTrue(gateway["failedPct"] is NSNull)
        XCTAssertEqual((report["peaks"] as? [Object])?.count, 0)
        XCTAssertEqual((report["lagEvents"] as? [Object])?.first?["observed"] as? Bool, false)
        let findings = try XCTUnwrap(report["conclusions"] as? [String])
        XCTAssertTrue(findings.contains("Нет проб шлюза."))
        XCTAssertFalse(findings.contains { $0.contains("UDP") })
    }

    func testReopenedSessionKeepsGameAndSystemAdaptersSeparate() throws {
        let start = begin
        let archive = Recordings(directory: directory, clock: { start })
        archive.start(target: destination)
        archive.sample(time: begin, gateway: 1, reference: 10, game: 42, attempted: true,
                       epoch: 1, target: destination, adapter: "utun4", tunnel: true,
                       flow: [:], telemetry: nil, defaultAdapter: "en0")
        archive.stop()
        let reopened = Recordings(directory: directory)
        let report = try reopened.load(archive.id)
        let segment = try XCTUnwrap((report["routeSegments"] as? [Object])?.first)
        XCTAssertEqual(segment["adapter"] as? String, "utun4")
        XCTAssertEqual(segment["defaultAdapter"] as? String, "en0")
        XCTAssertEqual(segment["tun"] as? Bool, true)
    }

    func testIndependentReportsAndInterruptedRecording() throws {
        var now = begin
        let archive = Recordings(directory: directory, clock: { now })
        archive.start(target: destination)
        let first = archive.id
        tick(archive, 0, reference: 80)
        archive.stop()
        now += 1_000
        archive.start(target: destination)
        XCTAssertNotEqual(first, archive.id)
        XCTAssertEqual(archive.graph["probeCount"] as? Int, 0)
        tick(archive, 1_000, reference: 10)
        archive.mark()
        let reopened = Recordings(directory: directory)
        XCTAssertEqual(reopened.list().count, 2)
        XCTAssertEqual(reopened.list().first?["active"] as? Bool, true)
        let a = try reopened.load(first)
        let b = try reopened.load(archive.id)
        XCTAssertEqual((a["reference"] as? Object)?["p95"] as? Double, 80)
        XCTAssertEqual((b["reference"] as? Object)?["p95"] as? Double, 10)
        XCTAssertTrue(JSONSerialization.isValidJSONObject([a, b]))
    }

    func testCompactionPreservesExtremaAndGaps() throws {
        let start = begin
        let archive = Recordings(directory: directory, clock: { start })
        archive.start(target: destination)
        for i in 0...1_200 {
            tick(archive, Int64(i) * 1_000, gateway: i == 22 ? nil : (i == 88 ? 500 : 1))
        }
        let rows = try XCTUnwrap(archive.graph["probes"] as? [[Any]])
        XCTAssertLessThan(rows.count, 1_201)
        XCTAssertTrue(rows.contains { $0[1] as? Double == 500 })
        XCTAssertTrue(rows.contains { $0[1] is NSNull })
        XCTAssertEqual(rows.last?[7] as? Double, 0)
        XCTAssertEqual(archive.graph["probeCount"] as? Int, 1_201)
    }

    func testRejectsTraversalInvalidFilesAndSymlinks() throws {
        let archive = Recordings(directory: directory)
        XCTAssertThrowsError(try archive.load("../settings"))
        XCTAssertThrowsError(try archive.load("game-20250101-010101000/.."))
        let root = directory.appendingPathComponent("Recordings")
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let name = "game-20250101-010101000"
        let file = root.appendingPathComponent(name + ".jsonl")
        try Data("invalid".utf8).write(to: file)
        XCTAssertTrue(archive.list().isEmpty)
        XCTAssertThrowsError(try archive.load(name))
        let linked = "game-20250101-010101001"
        try manager.createSymbolicLink(at: root.appendingPathComponent(linked + ".jsonl"), withDestinationURL: file)
        XCTAssertTrue(archive.list().isEmpty)
        XCTAssertThrowsError(try archive.load(linked))
        archive.start(target: destination)
        tick(archive, 0, gateway: .nan, reference: .infinity)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(try archive.load(archive.id)))
    }
}
