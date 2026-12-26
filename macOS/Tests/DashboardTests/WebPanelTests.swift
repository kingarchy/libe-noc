import AppKit
import WebKit
import XCTest
@testable import LibeNocMac

final class WebPanelTests: XCTestCase {
    @MainActor
    func testOfflineDashboardRoundTrip() async throws {
        _ = NSApplication.shared
        let suite = "io.github.libe-noc.webtest.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        // No app timer or network probes. Only the dashboard's own bridge handles messages.
        let monitor = Monitor(directory: directory, defaults: defaults)
        monitor.log.record("ICMP", "192.0.2.1", [
            ["ttl": 1, "address": "192.0.2.1", "status": "Достигнут", "ms": 4.5]
        ])
        let bridge = WebPanel.Bridge(monitor)
        let view = bridge.makeView(english: false, light: false)
        view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let ready = expectation(description: "WKWebView loaded data and fast, then rendered the submitted note")
        var stage = "load"
        let check = Task { @MainActor in
            while !Task.isCancelled {
                if !view.isLoading {
                    do {
                        let value = try await view.evaluateJavaScript(Self.exercise)
                        guard !Task.isCancelled else { return }
                        stage = value as? String ?? "invalid JavaScript response"
                        if stage == "done" {
                            ready.fulfill()
                            return
                        }
                    } catch {
                        guard !Task.isCancelled else { return }
                        // Keep browser error messages, filesystem paths and host data out of CI.
                        stage = "WebKit error \((error as NSError).code)"
                    }
                }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
        defer {
            check.cancel()
            view.stopLoading()
            WebPanel.dismantleNSView(view, coordinator: bridge)
            monitor.close()
        }
        await fulfillment(of: [ready], timeout: 12)
        XCTAssertEqual(stage, "done")
        XCTAssertTrue(defaults.bool(forKey: "english"))
        XCTAssertTrue(defaults.bool(forKey: "light"))
        XCTAssertFalse(monitor.monitoring)
        XCTAssertFalse(monitor.recording)
        XCTAssertEqual(monitor.log.events.count, 1)
        XCTAssertEqual(monitor.log.events.first?["text"] as? String, "Метка <b>offline</b> & test")
    }

    // Poll rendered output, advancing each user action only once. The marker must round-trip
    // through the Swift log, and markup in it must be displayed as plain text.
    private static let exercise = """
        (() => {
            const find = selector => document.querySelector(selector);
            const tabs = document.querySelectorAll('#tabs button');
            if (document.readyState !== 'complete' || tabs.length !== 7) return 'dashboard';
            if (!window.testStep) {
                if (find('#cards').children.length !== 7 || find('#stats').children.length !== 5) return 'data';
                if (find('#gRefMeta')?.textContent !== 'Запусти игровой сеанс') return 'fast';
                if (document.documentElement.lang !== 'ru' || document.documentElement.dataset.theme !== 'dark')
                    return 'initial appearance';
                window.testStep = 'map';
                find('.languages [value="en"]').click();
                find('#themeSwitch').click();
                tabs[2].click();
            }
            if (window.testStep === 'map') {
                if (find('#module').textContent !== 'Network Explorer' ||
                    document.documentElement.dataset.theme !== 'light') return 'appearance';
                if (!find('#map').textContent.includes('192.0.2.1')) return 'intel map';
                window.testStep = 'marker';
                tabs[4].click();
                find('#note').value = 'Метка <b>offline</b> & test';
                find('#addNote button').click();
            }
            if (find('#module').textContent !== 'Blackbox') return 'journal';
            const note = find('#feed strong');
            if (!note || note.textContent !== 'Метка <b>offline</b> & test' || note.childElementCount) return 'note';
            return 'done';
        })()
        """
}
