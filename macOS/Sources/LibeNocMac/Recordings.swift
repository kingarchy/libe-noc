import Foundation

/// Accessed serially by the dashboard bridge. No network activity or background timers.
final class Recordings {
    private typealias Object = [String: Any]
    private static let maxRows = 7_200
    private static let maxFiles = 100
    private static let maxBytes = 8 * 1_024 * 1_024

    private struct Route: Equatable {
        let epoch: Int
        let target: String
        let adapter: String
        let defaultAdapter: String
        let tunnel: Bool
    }

    private struct Row {
        let time: Int64
        let route: Route
        let attempted: Bool
        let gatewayAttempted: Bool
        let flow: Bool
        let endpoint: String
        let process: String
        var probes: [Double?]
        let udp: [Double?]
        let telemetryTime: Int64?
        let telemetry: [Double?]
    }

    private struct Measure {
        var count = 0
        var values: [Double] = []
        var difference = 0.0
        var pairs = 0

        var failed: Int { count - values.count }
        var jitter: Double? { pairs == 0 ? nil : difference / Double(pairs) }
        var loss: Double? { count == 0 ? nil : 100 * Double(failed) / Double(count) }

        func json(probe: Bool) -> Object {
            let sorted = values.sorted()
            func quantile(_ p: Double) -> Any {
                guard !sorted.isEmpty else { return NSNull() }
                return sorted[Int(ceil(p * Double(sorted.count))) - 1]
            }
            let mean = sorted.isEmpty ? nil : sorted.reduce(0, +) / Double(sorted.count)
            return [
                "count": count, "ok": sorted.count, "failed": probe ? failed : 0,
                "avg": box(mean), "max": box(sorted.last),
                "p50": quantile(0.5), "p95": quantile(0.95), "p99": quantile(0.99),
                "jitter": box(jitter), "failedPct": box(probe ? loss : nil)
            ]
        }
    }

    private let directory: URL
    private let clock: () -> Int64
    private let fm = FileManager.default
    private var startTime: Int64 = 0
    private var stopTime: Int64 = 0
    private var initialTarget = ""
    private var rows: [Row] = []
    private var marks: [Int64] = []
    private var lastTelemetry: Int64 = 0
    private var snapshot: Object?
    private var lastSave: Int64 = 0
    private(set) var saveError: Error?
    private(set) var active = false
    private(set) var id = ""
    private(set) var markers: [String] = []

    var elapsed: Int {
        guard startTime > 0 else { return 0 }
        return max(0, Int(((active ? clock() : stopTime) - startTime) / 1_000))
    }

    convenience init(directory: URL) {
        self.init(directory: directory, clock: { Int64(Date().timeIntervalSince1970 * 1_000) })
    }

    init(directory: URL, clock: @escaping () -> Int64) {
        self.directory = directory.appendingPathComponent("Recordings", isDirectory: true)
        self.clock = clock
        id = list().first?["id"] as? String ?? ""
    }

    func start(target: String) {
        guard !active else { return }
        startTime = clock()
        stopTime = 0
        initialTarget = String(target.prefix(256))
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "'game-'yyyyMMdd-HHmmssSSS"
        var stamp = startTime
        repeat {
            id = format.string(from: Date(timeIntervalSince1970: Double(stamp) / 1_000))
            stamp += 1
        } while fm.fileExists(atPath: file(id).path)
        active = true
        rows.removeAll()
        marks.removeAll()
        markers.removeAll()
        lastTelemetry = 0
        snapshot = nil
        save()
    }

    func stop() {
        guard active else { return }
        stopTime = max(clock(), rows.last?.time ?? startTime)
        active = false
        snapshot = nil
        save()
    }

    func mark() {
        guard active else { return }
        let time = clock()
        marks.append(time)
        if marks.count > 200 { marks.removeFirst() }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm:ss"
        markers.append(format.string(from: Date(timeIntervalSince1970: Double(time) / 1_000)))
        if markers.count > 50 { markers.removeFirst() }
        save()
    }

    func sample(time: Int64, gateway: Double?, reference: Double?, game: Double?,
                attempted: Bool, epoch: Int, target: String, adapter: String, tunnel: Bool,
                flow: [String: Any], telemetry: [String: Any]?, gatewayAttempted: Bool = true,
                defaultAdapter: String = "") {
        guard active, time > 0, time <= 253_402_300_799_999,
              time > (rows.last?.time ?? 0) else { return }
        let route = Route(epoch: epoch, target: String(target.prefix(256)),
                          adapter: String(adapter.prefix(64)), defaultAdapter: String(defaultAdapter.prefix(64)),
                          tunnel: tunnel)
        let found = flow["found"] as? Bool == true
        let udp = ["rxPps", "txPps", "rxGapMs", "txGapMs"].map { found ? number(flow[$0]) : nil }
        var telemetryTime: Int64?
        var values: [Double?] = []
        if let telemetry, let ts = (telemetry["unix_ms"] as? NSNumber)?.int64Value,
           ts > lastTelemetry, ts >= startTime, ts <= time + 5_000 {
            let keys = ["rtt", "rxJitter", "txJitter", "rxLoss", "txLoss", "rxMiss", "txMiss"]
            values = keys.map { number(telemetry[$0]) }
            if values.contains(where: { $0 != nil }) {
                lastTelemetry = ts
                telemetryTime = ts
            }
        }
        let valid = attempted && game != 0
        var row = Row(time: time, route: route, attempted: valid, gatewayAttempted: gatewayAttempted, flow: found,
                      endpoint: found ? String((flow["endpoint"] as? String ?? "").prefix(256)) : "",
                      process: found ? String((flow["process"] as? String ?? "").prefix(96)) : "",
                      probes: [gatewayAttempted ? number(gateway) : nil, number(reference), valid ? number(game) : nil],
                      udp: udp, telemetryTime: telemetryTime, telemetry: values)
        var window = Array(rows.suffix(29).reversed().prefix { $0.route == route }.reversed())
        window.append(row)
        let metrics = (0..<3).map { probe(window, $0) }
        row.probes.append(contentsOf: metrics.map(\.jitter))
        row.probes.append(contentsOf: metrics.map(\.loss))
        rows.append(row)
        if rows.count > Self.maxRows {
            rows.removeFirst()
            let oldest = rows[0].time
            marks.removeAll { $0 < oldest }
            if markers.count > marks.count { markers.removeFirst(markers.count - marks.count) }
        }
        snapshot = nil
        if time - lastSave >= 60_000 { save() }
    }

    private func number(_ input: Any?) -> Double? {
        guard let value = (input as? NSNumber)?.doubleValue,
              value.isFinite, value >= 0, value < 1e15 else { return nil }
        return value
    }

    private func probe(_ input: [Row], _ index: Int) -> Measure {
        var result = Measure()
        var prior: Row?
        for row in input {
            guard index != 0 || row.gatewayAttempted, index != 2 || row.attempted else {
                prior = nil
                continue
            }
            result.count += 1
            guard let value = row.probes[index] else { prior = nil; continue }
            result.values.append(value)
            if let prior, prior.route == row.route, row.time - prior.time <= 3_500,
               let previous = prior.probes[index] {
                result.pairs += 1
                result.difference += abs(value - previous)
            }
            prior = row
        }
        return result
    }

    /// Keep extrema, discontinuities and route changes when sending long sessions to WebKit.
    private func compact(_ input: [Row], _ fields: KeyPath<Row, [Double?]>) -> [Row] {
        guard input.count > 1_200 else { return input }
        let stride = (input.count + 119) / 120
        var result: [Row] = []
        for start in Swift.stride(from: 0, to: input.count, by: stride) {
            let end = min(start + stride, input.count)
            var keep: Set<Int> = [start, end - 1]
            for i in start..<end where i > 0 {
                let prior = input[i - 1], row = input[i]
                if row.route != prior.route || row.time - prior.time > 3_500 {
                    if i > start { keep.insert(i - 1) }
                    keep.insert(i)
                }
            }
            for column in input[start][keyPath: fields].indices {
                var low: Int?, high: Int?
                for i in start..<end {
                    let value = input[i][keyPath: fields][column]
                    if i > start, (value == nil) != (input[i - 1][keyPath: fields][column] == nil) {
                        keep.insert(i - 1)
                        keep.insert(i)
                    }
                    guard let value else { continue }
                    if value < (low.flatMap { input[$0][keyPath: fields][column] } ?? .infinity) { low = i }
                    if value > (high.flatMap { input[$0][keyPath: fields][column] } ?? -.infinity) { high = i }
                }
                if let low { keep.insert(low) }
                if let high { keep.insert(high) }
            }
            result.append(contentsOf: keep.sorted().map { input[$0] })
        }
        return result
    }

    var graph: [String: Any] {
        if let snapshot { return snapshot }
        let telemetry = rows.filter { $0.telemetryTime != nil }
        let probes: [[Any]] = compact(rows, \.probes).map { row in
            [row.time as Any] + row.probes.map(box) + [row.route.epoch]
        }
        let udp: [[Any]] = compact(rows, \.udp).map { row in
            [row.time as Any] + row.udp.map(box) + [row.route.epoch, row.endpoint]
        }
        let game: [[Any]] = compact(telemetry, \.telemetry).map { row in
            [(row.telemetryTime ?? row.time) as Any] + row.telemetry.map(box)
        }
        let result: Object = [
            "start": startTime, "end": stopTime, "probes": probes, "udp": udp, "telemetry": game,
            "probeCount": rows.count, "udpCount": rows.count, "telemetryCount": telemetry.count
        ]
        snapshot = result
        return result
    }

    private var info: Object {
        let latest = rows.last { $0.flow }
        let modes = Set(rows.filter { !$0.route.target.isEmpty && !$0.route.adapter.isEmpty }.map { $0.route.tunnel })
        let vpn: String
        if modes.count > 1 { vpn = "смешанный" }
        else if let value = modes.first { vpn = value ? "VPN/TUN" : "без обнаруженного TUN" }
        else { vpn = "неизвестно" }
        let endpoint = latest?.endpoint ?? rows.last?.route.target ?? initialTarget
        return ["id": id, "start": startTime, "end": active ? (rows.last?.time ?? startTime) : stopTime,
                "active": active, "game": latest?.process ?? "", "endpoint": endpoint,
                "marks": marks.count, "vpn": vpn]
    }

    private func report() -> Object {
        let overview = info
        let gateway = probe(rows, 0), reference = probe(rows, 1)
        var output: Object = ["info": overview, "graph": graph, "gateway": gateway.json(probe: true),
                              "reference": reference.json(probe: true), "gameProbe": probe(rows, 2).json(probe: true)]
        let flows = rows.filter(\.flow)
        let telemetry = rows.filter { $0.telemetryTime != nil }
        for (index, key) in ["rxPps", "txPps", "rxGap", "txGap"].enumerated() {
            let values = flows.compactMap { $0.udp[index] }
            output[key] = Measure(count: flows.count, values: values).json(probe: false)
        }
        for (index, key) in ["gameRtt", "gameRxJitter", "gameTxJitter", "gameRxLoss", "gameTxLoss"].enumerated() {
            let values = telemetry.compactMap { $0.telemetry[index] }
            output[key] = Measure(count: telemetry.count, values: values).json(probe: false)
        }
        let spikes = gateway.values.filter { $0 >= 10 }.count
        let external = reference.values.filter { $0 >= 40 }.count
        let rx = flows.filter { ($0.udp[2] ?? 0) >= 100 }.count
        let tx = flows.filter { ($0.udp[3] ?? 0) >= 100 }.count
        output["gatewaySpikes"] = spikes
        output["referenceSpikes"] = external
        output["rxStalls"] = rx
        output["txStalls"] = tx
        var conclusions: [String] = []
        if gateway.count == 0 {
            conclusions.append("Нет проб шлюза.")
        } else if gateway.failed > 0 || spikes > 0 {
            conclusions.append("Зафиксированы аномалии проб шлюза. Проверь локальный линк, роутер и нагрузку.")
        } else {
            conclusions.append("Шлюз: неудачных проб нет, пиков ≥10 мс нет. Локальный участок по этим пробам выглядит стабильным.")
        }
        if reference.failed > 0 || external > 0 {
            conclusions.append("Внешний TCP-ориентир: \(reference.failed) неудачных проб, \(external) проб ≥40 мс. Это наблюдение общего маршрута, не игровой RTT.")
        } else if reference.count > 0 {
            conclusions.append("Внешние TCP-пробы без заметных всплесков по выбранному порогу.")
        }
        if rx > 0 || tx > 0 {
            conclusions.append("Окна с UDP-интервалом ≥100 мс: RX \(rx), TX \(tx). Это интервалы на ПК, не доказанные потери пакетов.")
        } else if flows.contains(where: { $0.udp[2] != nil || $0.udp[3] != nil }) {
            conclusions.append("В записанных окнах UDP не обнаружено интервалов ≥100 мс.")
        }
        if rows.contains(where: { $0.route.tunnel }) {
            conclusions.append("Туннель/локальный ICMP-ответ может скрывать удалённый маршрут. Нулевые ответы не использованы как настоящий RTT.")
        }
        if telemetry.isEmpty {
            conclusions.append("RTT, потери и односторонний джиттер игры неизвестны: источник игровой телеметрии не подключён.")
        }
        if marks.isEmpty { conclusions.append("Пользователь не отметил лаги; сопоставление конкретных ощущаемых лагов невозможно.") }
        output["conclusions"] = conclusions

        var routes: [Object] = [], peaks: [Object] = []
        var previous: Route?
        for row in rows {
            let route = row.route
            if previous != route {
                routes.append(["t": row.time, "epoch": route.epoch, "target": route.target,
                               "adapter": route.adapter, "defaultAdapter": route.defaultAdapter, "tun": route.tunnel])
                previous = route
            }
            if peaks.count < 100 && isProbeSpike(row) {
                peaks.append(["t": row.time, "metric": "Сетевые пробы", "gateway": box(row.probes[0]),
                              "reference": box(row.probes[1])])
            }
            if peaks.count < 100 && isStall(row) {
                peaks.append(["t": row.time, "metric": "UDP-интервал", "rxGap": box(row.udp[2]), "txGap": box(row.udp[3])])
            }
        }
        output["routeSegments"] = routes
        output["peaks"] = peaks
        output["lagEvents"] = marks.map { mark -> Object in
            let nearby = rows.filter { abs($0.time - mark) <= 3_000 }
            return ["t": mark,
                    "gateway": box(nearby.compactMap { $0.probes[0] }.max()),
                    "reference": box(nearby.compactMap { $0.probes[1] }.max()),
                    "rxGap": box(nearby.compactMap { $0.udp[2] }.max()),
                    "txGap": box(nearby.compactMap { $0.udp[3] }.max()),
                    "observed": nearby.contains { isProbeSpike($0) || isStall($0) }]
        }
        return output
    }

    private func isProbeSpike(_ row: Row) -> Bool {
        (row.gatewayAttempted && (row.probes[0] ?? 10) >= 10) || (row.probes[1] ?? 40) >= 40
    }

    private func isStall(_ row: Row) -> Bool {
        (row.udp[2] ?? 0) >= 100 || (row.udp[3] ?? 0) >= 100
    }

    // The first JSON line is a small, independently readable index entry. The second
    // contains the full dashboard report. Atomic replacement keeps both in sync.
    private func file(_ id: String) -> URL {
        directory.appendingPathComponent(id + ".jsonl")
    }

    private func valid(_ name: String) -> Bool {
        name.utf8.count == 23 && name.range(of: #"^game-[0-9]{8}-[0-9]{9}$"#, options: .regularExpression) != nil
    }

    private func regular(_ url: URL) -> Bool {
        guard let attributes = try? fm.attributesOfItem(atPath: url.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeRegular
    }

    private func files() -> [URL] {
        guard (try? fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType) == .typeDirectory,
              let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return urls.filter {
            $0.pathExtension == "jsonl" && valid($0.deletingPathExtension().lastPathComponent) && regular($0)
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func save() {
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            guard try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let payload = report()
            var data = try JSONSerialization.data(withJSONObject: info)
            data.append(0x0a)
            data.append(try JSONSerialization.data(withJSONObject: payload))
            guard data.count <= Self.maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: file(id), options: .atomic)
            lastSave = clock()
            saveError = nil
            let old = files().filter { $0.lastPathComponent != id + ".jsonl" }.dropFirst(Self.maxFiles - 1)
            for url in old { try fm.removeItem(at: url) }
        } catch { saveError = error }
    }

    func list() -> [[String: Any]] {
        var entries: [Object] = []
        if startTime != 0 { entries.append(info) }
        for url in files().prefix(Self.maxFiles) {
            let name = url.deletingPathExtension().lastPathComponent
            guard startTime == 0 || name != id, let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 8192), let split = data.firstIndex(of: 0x0a),
                  let entry = try? JSONSerialization.jsonObject(with: data.prefix(upTo: split)) as? Object,
                  entry["id"] as? String == name else { continue }
            entries.append(entry)
        }
        return Array(entries.prefix(Self.maxFiles))
    }

    func load(_ id: String) throws -> [String: Any] {
        guard valid(id) else { throw CocoaError(.fileReadNoSuchFile) }
        if id == self.id && startTime != 0 { return report() }
        // Directory enumeration can return a URL relative to its containing
        // directory. Use that exact regular file, matching the validated basename.
        guard let url = files().first(where: { $0.lastPathComponent == id + ".jsonl" }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Self.maxBytes + 1), data.count <= Self.maxBytes,
              let split = data.firstIndex(of: 0x0a),
              let payload = try JSONSerialization.jsonObject(with: data.suffix(from: split + 1)) as? Object,
              let entry = payload["info"] as? Object, entry["id"] as? String == id,
              payload["graph"] is Object else { throw CocoaError(.fileReadCorruptFile) }
        return payload
    }
}

private func box(_ value: Double?) -> Any {
    if let value { return value }
    return NSNull()
}
