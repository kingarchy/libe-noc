import AppKit
import SwiftUI
import XCTest
import NocCore
@testable import LibeNocMac

final class DashboardTests: XCTestCase {
    func testReusedInterfaceNameStartsNewBuffer() {
        var session = TrafficSession()
        for i in 0...3 {
            let totals = InterfaceTotals(name: "demo0", index: i == 3 ? 9 : 1,
                                         rx: UInt64(i * 500_000), tx: 0)
            session.update(i == 2 ? [] : [totals], preferred: "", uptime: Double(i),
                           now: Date(timeIntervalSince1970: Double(i)))
        }
        XCTAssertEqual(session.samples.count, 1)
        XCTAssertNil(session.samples.last?.rxMbps)
    }

    func testSleepDoesNotInflateRate() {
        var session = TrafficSession()
        for i in 0...2 {
            let totals = InterfaceTotals(name: "demo0", index: 1, rx: UInt64(i * 500_000), tx: 0)
            session.update([totals], preferred: "", uptime: Double(i),
                           now: Date(timeIntervalSince1970: [0.0, 3600.0, 3601.0][i]))
        }
        XCTAssertEqual(session.samples.count, 2)
        XCTAssertNil(session.samples.first?.rxMbps)
        XCTAssertEqual(session.samples.last?.rxMbps, 4)
    }

    func testPauseDisconnectAndSwitch() {
        var session = TrafficSession()
        func tick(_ second: Int, up: Bool = true) {
            let item = InterfaceTotals(name: "demo0", index: 1, rx: UInt64(second * 1_000_000), tx: 0)
            session.update(up ? [item] : [], preferred: "", uptime: Double(second),
                           now: Date(timeIntervalSince1970: Double(second)))
        }
        tick(1)
        tick(2)
        XCTAssertEqual(session.samples.last?.rxMbps, 8)
        session.togglePause()
        tick(3)
        XCTAssertEqual(session.samples.count, 2)
        session.togglePause()
        tick(4)
        XCTAssertNil(session.samples.last?.rxMbps)
        tick(5, up: false)
        XCTAssertTrue(session.unavailable)
        tick(6)
        XCTAssertNil(session.samples.last?.rxMbps)
        tick(7)
        XCTAssertEqual(session.samples.last?.rxMbps, 8)
        tick(1000)
        XCTAssertEqual(session.samples.count, 1)
        session.select("demo1")
        XCTAssertTrue(session.samples.isEmpty)
    }

    // Render the actual view with deterministic synthetic values, never host data.
    @MainActor
    func testDashboardVariants() throws {
        _ = NSApplication.shared
        var session = TrafficSession()
        var rx: UInt64 = 0, tx: UInt64 = 0
        for i in 0...60 {
            let phase = Double(i)
            let burst = i > 24 && i < 40 ? 51.0 : 0.0
            let down = 40 + sin(phase * 0.27) * 13 + cos(phase * 1.3) * 7 + burst
            let up = 10 + cos(phase * 0.55) * 5 + sin(phase * 1.8) * 3 + burst / 5
            rx += UInt64(down * 125_000)
            tx += UInt64(up * 125_000)
            let totals = InterfaceTotals(name: "en0", index: 1, rx: rx, tx: tx)
            session.update([totals], preferred: "en0", uptime: phase, now: Date(timeIntervalSince1970: phase))
        }
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/previews")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for english in [false, true] {
            for light in [false, true] {
                let name = (english ? "en" : "ru") + (light ? "-light" : "-dark")
                let view = Dashboard(session: session, english: .constant(english), light: .constant(light),
                                     seconds: .constant(60), select: { _ in }, pause: {}, export: {})
                    .frame(width: 1000, height: 660)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.cgImage)
                XCTAssertEqual(image.width, 2000)
                XCTAssertEqual(image.height, 1320)
                let bitmap = NSBitmapImageRep(cgImage: image)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                XCTAssertGreaterThan(png.count, 20000)
                try png.write(to: folder.appendingPathComponent(name + ".png"))
            }
        }
    }
}
