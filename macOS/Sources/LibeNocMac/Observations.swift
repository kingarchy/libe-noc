import Foundation

typealias Fields = [String: Any]
func nullable(_ value: Any?) -> Any { value ?? NSNull() }
func milliseconds(_ date: Date = Date()) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

/// Keep consecutive samples from different routes separate. Missing values are not zeroes.
struct Watch {
    var values: [Double] = []
    var failures = 0, successes = 0
    var down = false
    var spike = false

    mutating func update(_ sample: Double?) -> String? {
        guard let sample else {
            successes = 0
            failures += 1
            if !down && failures >= 3 { down = true; return "Нет ответа" }
            return nil
        }
        failures = 0
        successes += 1
        defer {
            values.append(sample)
            if values.count > 30 { values.removeFirst() }
        }
        if down && successes >= 2 { down = false; return "Восстановлено" }
        guard !down, values.count >= 8 else { return nil }
        let median = values.sorted()[values.count / 2]
        let high = sample > max(median * 2, median + 25)
        defer { spike = high }
        return high && !spike ? "Рост задержки" : nil
    }
}

private struct TrafficWatch {
    private var values: [Double] = []
    private var previous: Int64?
    private var lastAlert: Int64?

    mutating func update(_ rate: Double?, now: Int64) -> String? {
        guard let rate, rate.isFinite, rate >= 0 else {
            self = TrafficWatch()
            return nil
        }
        if let previous, now <= previous || now - previous > 5_000 { self = TrafficWatch() }
        previous = now
        defer {
            values.append(rate)
            if values.count > 30 { values.removeFirst() }
        }
        guard values.count >= 8 else { return nil }
        let median = values.sorted()[values.count / 2]
        guard median > 2, rate < median * 0.1 else { return nil }
        if let lastAlert, now - lastAlert < 30_000 { return nil }
        lastAlert = now
        return String(format: "%.1f → %.1f", locale: Locale(identifier: "en_US_POSIX"), median, rate)
    }
}

final class Observations {
    let directory: URL
    private var file: URL { directory.appendingPathComponent("monitor.json") }
    private(set) var paths: [Fields] = [], events: [Fields] = []
    private(set) var rows: [[Any]] = []
    private var watches = [String: Watch]()
    private var traffic = [String: TrafficWatch]()
    private var context = ""
    var error = ""
    var days = 7
    private(set) var dirty = false
    var notify: ((String) -> Void)?
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    init(directory: URL) {
        self.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            let state = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? Fields
            paths = state?["paths"] as? [Fields] ?? []
            events = state?["events"] as? [Fields] ?? []
            context = state?["context"] as? String ?? ""
            rows = (state?["rows"] as? [[Any]] ?? []).filter { $0.count == 11 }
        } catch { self.error = error.localizedDescription }
    }

    private func time(_ value: Any?) -> Int64 { (value as? NSNumber)?.int64Value ?? 0 }

    func trim(now: Int64) {
        let cutoff = now - Int64(days) * 86_400_000
        events = Array(events.filter { time($0["time"]) >= cutoff }.prefix(4096))
        paths = Array(paths.filter { time($0["time"]) >= cutoff }.prefix(256))
        rows = Array(rows.filter { time($0.first) > now - 86_700_000 }.suffix(8670))
    }

    func persist() {
        trim(now: milliseconds())
        let state: Fields = ["events": events, "paths": paths, "rows": rows, "context": context]
        do {
            try JSONSerialization.data(withJSONObject: state).write(to: file, options: .atomic)
            dirty = false
            error = ""
        } catch { self.error = error.localizedDescription }
    }

    func setContext(_ value: String) {
        guard context != value else { return }
        if !context.isEmpty { note("Контекст сети", context + " → " + value) }
        context = value
        rows.removeAll()
        reset()
        dirty = true
    }

    func reset() {
        watches.removeAll()
        traffic.removeAll()
    }

    func rates(rx: Double?, tx: Double?, now: Int64) {
        for (key, rate) in [("RX Mbps", rx), ("TX Mbps", tx)] {
            guard let evidence = traffic[key, default: TrafficWatch()].update(rate, now: now) else { continue }
            note("Detective", "Спад трафика / \(key) · медиана \(evidence)", details: [
                "scope": "Компьютер / адаптер", "cause": "Снижение активности",
                "alternative": "Изменение нагрузки, VPN или асимметрия",
                "action": "Сравнить с LAN и отметками сеанса", "confidence": "низкая"
            ])
        }
    }

    func sample(_ row: [Any]) {
        guard row.count == 11 else { return }
        rows.append(row)
        dirty = true
        // The gateway is checked by the one-second sampler, even in a session without TLS.
        if row[9] as? Bool == true { check("Upstream", row[2] as? Double, local: true) }
        for (index, key) in ["Cloudflare", "Google", "Yandex"].enumerated() {
            check(key, row[index + 3] as? Double)
        }
    }

    func check(_ key: String, _ value: Double?, local: Bool = false) {
        guard let change = watches[key, default: Watch()].update(value) else { return }
        let text = change + ": " + key
        if change == "Восстановлено" {
            note("Monitor", text)
        } else {
            let spike = change == "Рост задержки"
            note("Detective", text, details: [
                "scope": local ? "Локальная сеть / маршрутизатор" : "Удалённый сервер или путь к нему",
                "cause": spike ? "Очереди или смена пути" : "Проба не получила ответа",
                "alternative": spike ? "Изменение нагрузки, VPN или асимметрия" : "Фильтрация, ICMP rate limiting или VPN",
                "action": "Сравнить с LAN и отметками сеанса", "confidence": "низкая"
            ])
        }
        notify?(text)
    }

    func note(_ kind: String, _ text: String, details: Fields = [:]) {
        var entry = details
        entry["time"] = milliseconds()
        entry["kind"] = kind
        entry["text"] = String(text.prefix(1024))
        events.insert(entry, at: 0)
        if events.count > 4096 { events.removeLast() }
        dirty = true
    }

    func overview(minutes: Int, now: Int64) -> Fields {
        let cutoff = now - Int64(minutes + 5) * 60_000
        let lines = events.prefix(100).map { e in
            formatter.string(from: Date(timeIntervalSince1970: Double(time(e["time"])) / 1000))
                + " " + (e["text"] as? String ?? "")
        }
        return ["now": now, "rows": rows.filter { time($0.first) >= cutoff }, "events": lines]
    }

    // Compare sets within each TTL. A different order of the same replies isn't a route change.
    static func signature(_ hops: [Fields]) -> [Int: Set<String>] {
        var result = [Int: Set<String>]()
        for hop in hops {
            guard let ttl = hop["ttl"] as? Int, let ip = hop["address"] as? String, ip != "*" else { continue }
            result[ttl, default: []].insert(ip)
        }
        return result
    }

    func record(_ source: String, _ address: String, _ hops: [Fields]) {
        guard !hops.isEmpty, !address.isEmpty else { return }
        if source == "ICMP", let previous = paths.first(where: {
            $0["source"] as? String == source && $0["text"] as? String == address
        })?["hops"] as? [Fields], Self.signature(previous) != Self.signature(hops) {
            note("Detective", "Изменение пути · " + address, details: [
                "scope": "Недостаточно данных", "cause": "Изменился набор ответов TTL",
                "alternative": "ECMP, VPN или пропуск ответа", "confidence": "низкая",
                "action": "Повторить трассировку"
            ])
        }
        paths.insert(["time": milliseconds(), "source": source, "text": address, "hops": hops], at: 0)
        // Frequent local snapshots must not evict the trace history.
        if source != "ICMP" {
            var count = 0
            paths.removeAll { item in
                guard item["source"] as? String == source, item["text"] as? String == address else { return false }
                count += 1
                return count > 4
            }
        }
        if paths.count > 256 { paths.removeLast() }
        dirty = true
    }

    // Scores describe the quality of the observation, not delivery probabilities.
    // Repeated traces cannot confirm a physical link or a two-way UDP exchange.
    private struct Link {
        let source: String
        let from: String
        let to: String
        var current = false
        var count = 0
        var history: [Int64] = []
        var score = 0
        var reason = ""
        var state = ""

        mutating func observe(time: Int64, recent: Bool, status: String, gap: Bool, ambiguous: Bool) {
            count += 1
            if history.count < 32 { history.append(time) }
            // Paths arrive newest first. An older sample may add evidence, but must
            // not replace the status of the most recent active path using this edge.
            guard count == 1 || (recent && !current) else { return }
            current = recent
            state = "Предполагаемая"
            switch source {
            case "ARP", "NDP":
                reason = status
                if status.hasPrefix("Reachable") { score = 95; state = "Подтверждённая" }
                else if status.hasPrefix("Permanent") { score = 70 }
                else if status.hasPrefix("Stale") { score = 40 }
                else { score = 15; state = "Неизвестная" }
            case "Gateway":
                score = 60
                reason = "Настроенный шлюз"
            case "UDP":
                score = 35
                reason = "UDP"
            default:
                if gap {
                    score = 10
                    reason = "Пропуск TTL"
                    state = "Неизвестная"
                } else {
                    score = ambiguous ? 35 : 55
                    reason = ambiguous ? "ECMP / несколько ответов" : "Смежные TTL"
                }
            }
        }

        var fields: Fields {
            let bonus = source == "ICMP" && score >= 35 ? min(10, 2 * (count - 1)) : 0
            return ["source": source, "from": from, "to": to, "count": count, "history": history,
                    "current": current, "score": current ? score + bonus : min(25, score),
                    "state": current ? state : "Историческая", "reason": reason]
        }
    }

    func snapshot(now: Int64 = milliseconds()) -> Fields {
        var links = [String: Link](), seen = Set<String>()
        var visible: [Fields] = []
        for path in paths {
            guard let source = path["source"] as? String, let dest = path["text"] as? String,
                  let hops = path["hops"] as? [Fields] else { continue }
            let neighbor = source == "ARP" || source == "NDP"
            let latest = seen.insert(source + "/" + dest).inserted
            let stamp = time(path["time"])
            let lifetime: Int64 = neighbor ? 150_000 : 600_000
            let current = latest && stamp >= now - lifetime && stamp <= now
            // Never expose an older "Reachable" row after a peer has become stale.
            if !neighbor || latest { visible.append(path) }
            let status = hops.first?["status"] as? String ?? ""
            let groups = Self.signature(hops)
            var previous: Set<String> = ["LOCAL"], last = 0
            for ttl in groups.keys.sorted() {
                let addresses = groups[ttl] ?? []
                for a in previous {
                    for b in addresses where a != b {
                        let key = source + "|" + a + ">" + b
                        links[key, default: Link(source: source, from: a, to: b)].observe(
                            time: stamp, recent: current, status: status, gap: ttl > last + 1,
                            ambiguous: previous.count > 1 || addresses.count > 1)
                    }
                }
                last = ttl
                previous = addresses
            }
        }
        let alerts = events.filter { $0["kind"] as? String == "Detective" }
        return ["type": "intel", "paths": visible, "links": links.values.map(\.fields),
                "days": days, "error": error, "events": Array(events.prefix(200)),
                "alerts": Array(alerts.prefix(100))]
    }
}
