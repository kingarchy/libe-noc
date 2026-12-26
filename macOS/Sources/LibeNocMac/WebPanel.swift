import SwiftUI
import WebKit
import UserNotifications
import UniformTypeIdentifiers

/// A self-contained copy of the Windows front end, never a remote site.
@MainActor
struct WebPanel: NSViewRepresentable {
    let monitor: Monitor
    let english: Bool
    let light: Bool

    static func html(english: Bool, light: Bool) throws -> String {
        var url = Bundle.main.url(forResource: "dashboard", withExtension: "html")
        #if DEBUG
        if url == nil {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            url = root.appendingPathComponent("dashboard.html")
        }
        #endif
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let source = try String(contentsOf: url, encoding: .utf8)
        let language = english ? "en" : "ru"
        let theme = light ? "light" : "dark"
        let labels = [
            ("<html lang=\"ru\" data-theme=\"dark\">", "<html lang=\"\(language)\" data-theme=\"\(theme)\">"),
            ("0.10.0", "0.2.0 Preview"),
            ("В трей", "Свернуть"), ("Minimize to tray", "Minimize"),
            ("ETW / UDP", "UDP"), ("ETW", "UDP"), ("LIBE-NOC.exe", "LIBE NOC"),
            ("Уведомления остаются активны в Windows.", "Уведомления можно включить кнопкой «Тест»."),
            ("Windows notifications are still enabled.", "Use Test to enable notifications."),
            ("Windows", "macOS"), ("macOS with UDP gaps", "Windows with UDP gaps"),
            ("RX/TX выбранного процесса и удалённого узла.", "Средняя частота по счётчикам сокета, если доступны."),
            ("RX/TX for the selected process and remote endpoint.", "Average packet rates from socket counters when available."),
            ("Максимальный наблюдаемый интервал RX/TX за 3 секунды; не односторонний джиттер.", "Интервалы пакетов недоступны на Mac."),
            ("Largest observed RX/TX gap over 3 seconds. One-way jitter cannot be inferred.", "Packet gaps are unavailable on Mac."),
            ("в папке data", "в папке Recordings"), ("in the data folder", "in the Recordings folder"),
            ("в локальные CSV", "в локальный архив"), ("to local CSV files", "to the local archive"),
            ("RX/TX и шлюз уже измеряются каждую секунду. Запусти сеанс перед игрой.", "Сеанс включает ICMP, TCP и автоматическую трассировку игрового узла."),
            ("RX/TX and gateway probes run every second. Start a session before playing.", "Sessions enable ICMP, TCP and automatic game endpoint tracing."),
            ("Перед матчем нажми «Начать сеанс». IP знать не нужно.", "Сеанс включает ICMP, TCP и трассировку. Укажи IP или переключись в игру."),
            ("Click “Start session” before the match. No IP address needed.", "Sessions enable ICMP, TCP and tracing. Enter an IP or switch to the game."),
            ("--sans:", "--sans:-apple-system,"), ("--mono:", "--mono:Menlo,")
        ]
        return labels.reduce(source) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    func makeCoordinator() -> Bridge { Bridge(monitor) }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.makeView(english: english, light: light)
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let language = english ? "en" : "ru"
        let theme = light ? "light" : "dark"
        guard context.coordinator.appearance != language + theme else { return }
        context.coordinator.appearance = language + theme
        view.callAsyncJavaScript("""
            if (document.documentElement.lang !== language || document.documentElement.dataset.theme !== theme) {
                document.documentElement.lang = language;
                document.documentElement.dataset.theme = theme;
                localize();
                window.dispatchEvent(new Event('libe-language'));
            }
            """, arguments: ["language": language, "theme": theme], in: nil, in: .page, completionHandler: nil)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Bridge) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "noc")
        coordinator.monitor.post = nil
    }

    @MainActor
    final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let monitor: Monitor
        weak var view: WKWebView?
        var appearance = ""
        init(_ monitor: Monitor) { self.monitor = monitor }

        func makeView(english: Bool, light: Bool) -> WKWebView {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.userContentController.add(self, name: "noc")
            let script = """
                window.chrome = {webview: {
                    postMessage: value => window.webkit.messageHandlers.noc.postMessage(value),
                    addEventListener: (type, handler) => {
                        if (type === 'message') window.addEventListener('libe-native', handler);
                    }
                }};
                window.addEventListener('libe-refresh', () => { refresh(true); requestFast(); });
                """
            config.userContentController.addUserScript(WKUserScript(source: script,
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let web = WKWebView(frame: .zero, configuration: config)
            view = web
            web.navigationDelegate = self
            appearance = (english ? "en" : "ru") + (light ? "light" : "dark")
            monitor.english = english
            monitor.post = { [weak self] value in self?.deliver(value) }
            do {
                web.loadHTMLString(try WebPanel.html(english: english, light: light), baseURL: nil)
            } catch {
                web.loadHTMLString("<h2>LIBE NOC · dashboard.html unavailable</h2>", baseURL: nil)
            }
            return web
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let local = action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank"
            decisionHandler(local ? .allow : .cancel)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "noc", message.webView === view, message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.absoluteString == "about:blank",
                  let command = message.body as? Fields else { return }
            monitor.handle(command)
        }

        func deliver(_ value: Fields) {
            guard JSONSerialization.isValidJSONObject(value) else { return }
            view?.callAsyncJavaScript("""
                if (payload.type === 'refresh') window.dispatchEvent(new Event('libe-refresh'));
                else window.dispatchEvent(new MessageEvent('libe-native', {data:payload}));
                """, arguments: ["payload": value], in: nil, in: .page, completionHandler: nil)
        }
    }
}

extension Monitor {
    func handle(_ command: Fields) {
        guard let cmd = command["cmd"] as? String else { return }
        let token = command["token"] as? Int ?? 0
        do {
            switch cmd {
            case "appearance":
                guard let language = command["language"] as? String, ["ru", "en"].contains(language),
                      let theme = command["theme"] as? String, ["light", "dark"].contains(theme) else { return }
                english = language == "en"
                defaults.set(english, forKey: "english")
                defaults.set(theme == "light", forKey: "light")
            case "intel": explore(command)
            case "data":
                guard let minutes = command["minutes"] as? Int, [15, 60, 360, 1440].contains(minutes) else { return }
                post?(["type": cmd, "token": token, "data": overview(minutes: minutes)])
            case "fast": post?(["type": cmd, "token": token, "data": fast()])
            case "historyList": post?(["type": cmd, "items": sessions.list()])
            case "historyGet":
                guard let id = command["id"] as? String else { return }
                post?(["type": cmd, "token": token, "archive": try sessions.load(id)])
            case "historyCompare":
                guard let a = command["a"] as? String, let b = command["b"] as? String else { return }
                let pair = try [a, b].map { id -> Fields in
                    var report = try sessions.load(id)
                    report.removeValue(forKey: "graph")
                    return report
                }
                post?(["type": cmd, "token": token, "pair": pair])
            case "session":
                toggleSession(command["target"] as? String ?? "")
                post?(["type": "refresh"])
            case "mark":
                guard recording else { toast("Для отметки сначала запустите сеанс."); return }
                sessions.mark()
                log.note("Mark", sessions.id + " · LAG")
                if let error = sessions.saveError { toast(error.localizedDescription) }
            case "trace":
                guard recording, let ip = fast()["target"] as? String, !ip.isEmpty else { return }
                trace(ip, game: true)
            case "telemetryFile":
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.commaSeparatedText]
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                panel.begin { [weak self] result in
                    if result == .OK { self?.telemetryFile = panel.url; self?.toast("Источник игровой телеметрии подключён.") }
                }
            case "telemetryUnlink": telemetryFile = nil; toast("Импорт CSV отключён.")
            case "settings": networkPanel?()
            case "minimize": NSApp.keyWindow?.miniaturize(nil)
            case "logs": NSWorkspace.shared.open(log.directory)
            case "test": notify(tr("Тестовое уведомление", "Test notification"), test: true)
            case "copy":
                guard let value = command["value"] as? String, value.count < 20_000 else { return }
                NSPasteboard.general.clearContents()
                if NSPasteboard.general.setString(value, forType: .string) { toast("Отчёт скопирован") }
            case "csv":
                guard let value = command["value"] as? String, value.count < 3_000_000 else { return }
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.commaSeparatedText]
                panel.nameFieldStringValue = "LIBE-NOC.csv"
                panel.begin { [weak self] response in
                    guard response == .OK, let url = panel.url else { return }
                    do {
                        try value.write(to: url, atomically: true, encoding: .utf8)
                        self?.toast("CSV сохранён")
                    } catch { self?.toast(error.localizedDescription) }
                }
            default: break
            }
        } catch { toast(error.localizedDescription) }
    }

    func notify(_ message: String, test: Bool = false) {
        toast(message)
        guard Bundle.main.bundleIdentifier == "io.github.kingarchy.libe-noc" else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            do {
                if test {
                    let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                    guard allowed else { toast(tr("Уведомления выключены в macOS", "macOS notifications disabled")); return }
                } else {
                    let settings = await center.notificationSettings()
                    guard settings.authorizationStatus == .authorized else { return }
                }
                let content = UNMutableNotificationContent()
                content.title = "LIBE NOC"
                content.body = english ? message.replacingOccurrences(of: "Нет ответа:", with: "No reply:")
                    .replacingOccurrences(of: "Восстановлено:", with: "Restored:")
                    .replacingOccurrences(of: "Рост задержки:", with: "Latency increased:") : message
                content.sound = .default
                try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            } catch { toast(error.localizedDescription) }
        }
    }
}
