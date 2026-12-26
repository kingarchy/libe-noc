import AppKit
import Network
import NocCore
import SwiftUI

@MainActor
final class Monitor: ObservableObject {
    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LIBE NOC", isDirectory: true)
    }

    let defaults: UserDefaults
    let log: Observations
    let sessions: Recordings
    let owners: Owners
    let sockets = FlowMonitor()
    var post: ((Fields) -> Void)?
    @Published private(set) var monitoring = false
    @Published private(set) var recording = false
    @Published private(set) var showingTrace = false
    var english = false
    var networkPanel: (() -> Void)?
    private var traffic = TrafficSession()
    private var pings = [[Any]]()
    private var system = [String: String]()
    private var gameAdapter = ""
    private var defaultAdapter: String { system["interface"] ?? "" }
    private var gateway: String { defaults.string(forKey: "gateway").flatMap { $0.isEmpty ? nil : $0 } ?? system["gateway"] ?? "" }
    private var upstream: String { defaults.string(forKey: "upstream") ?? "" }
    private var ttl: Int { defaults.integer(forKey: "ttl") }
    private var tries: Int { defaults.integer(forKey: "tries") }
    private var online: Bool { defaults.bool(forKey: "online") }
    private var epoch = 0
    private var flow: Fields = [:], route: Fields = [:], probe: Fields = [:]
    private var manual = "", target = ""
    private var started: Int64 = 0
    private var lastGameTrace: Int64 = 0
    private var lastPeer: Int64 = 0
    private var telemetry: Fields?
    var telemetryFile: URL? { didSet { telemetry = nil } }
    private var traceTask: Task<Void, Never>?, gameTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?, pingTask: Task<Void, Never>?
    private var tlsTask: Task<Void, Never>?, flowTask: Task<Void, Never>?
    private var lastRoute: Int64 = 0, lastSlow: Int64 = 0, lastFlush: Int64 = 0, lastNeighbors: Int64 = 0
    private var context = ""

    init(directory: URL = Monitor.folder, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["ttl": 32, "tries": 2, "days": 7])
        log = Observations(directory: directory)
        sessions = Recordings(directory: directory)
        owners = Owners(directory: directory)
        log.days = defaults.integer(forKey: "days")
        log.trim(now: milliseconds())
        log.notify = { [weak self] message in self?.notify(message) }
    }

    func tr(_ ru: String, _ en: String) -> String { english ? en : ru }
    func toast(_ message: String) { post?(["type": "toast", "text": message]) }
    func setMonitoring(_ enabled: Bool) {
        monitoring = enabled
        resetProbes()
    }

    private func resetProbes() {
        pingTask?.cancel()
        tlsTask?.cancel()
        lastSlow = 0
        pings.removeAll()
        log.reset()
    }

    func tick(_ session: TrafficSession) {
        traffic = session
        let now = milliseconds()
        if now - lastRoute >= 5_000 || now < lastRoute || traffic.name.isEmpty {
            refreshRoutes(now)
        }
        if log.dirty && now - lastFlush >= 60_000 {
            lastFlush = now
            log.persist()
        }
        if recording && flowTask == nil { sampleFlow() }
        guard lastRoute > 0 else { return }
        let key = [session.name, defaultAdapter, gateway, upstream].joined(separator: " / ")
        if context != key {
            context = key
            log.setContext(key)
            resetProbes()
            if recording { setTarget(target, force: true) }
        }
        guard monitoring || recording else { return }
        let rates = ratesAt(now)
        log.rates(rx: rates?.rxMbps, tx: rates?.txMbps, now: now)
        if recording && !target.isEmpty && route["busy"] as? Bool != true && now - lastGameTrace >= 90_000 {
            trace(target, game: true)
        }
        if pingTask == nil { samplePings(now) }
        if monitoring && tlsTask == nil && (now - lastSlow >= 10_000 || now < lastSlow) {
            lastSlow = now
            sampleOverview(now)
        }
    }

    private func refreshRoutes(_ now: Int64) {
        guard routeTask == nil else { return }
        routeTask = Task {
            defer { routeTask = nil }
            let info = await Probes.route("default")
            guard !Task.isCancelled else { return }
            system = info
            lastRoute = now
            let ip = target
            if recording && !ip.isEmpty {
                let current = await Probes.route(ip)["interface"] ?? ""
                guard !Task.isCancelled, recording, ip == target else { return }
                if !current.isEmpty && current != gameAdapter {
                    let changed = !gameAdapter.isEmpty
                    gameAdapter = current
                    if changed { setTarget(ip, force: true) }
                }
            }
            if now - lastNeighbors >= 60_000 && (monitoring || recording || showingTrace) {
                lastNeighbors = now
                let neighbors = await Probes.neighbors()
                guard !Task.isCancelled else { return }
                for entry in neighbors {
                    if let ip = entry["address"], let source = entry["source"] {
                        log.record(source, ip, [hop(ip, state: entry["state"] ?? source)])
                    }
                }
            }
        }
    }

    private func hop(_ address: String, state: String, ms: Double? = nil) -> Fields {
        ["ttl": 1, "address": address, "status": state, "ms": nullable(ms)]
    }

    private func sampleFlow() {
        flowTask = Task {
            defer { flowTask = nil }
            var result = await sockets.sample(english: english)
            guard !Task.isCancelled, recording else { return }
            if !manual.isEmpty, let found = result["address"] as? String, found != manual {
                result = ["found": false, "state": tr("Ручная цель · совпадений UDP нет", "Manual target · no matching UDP peer")]
            }
            let priorPeer = flow["endpoint"] as? String
            flow = result
            let ip = result["address"] as? String ?? ""
            let endpoint = result["endpoint"] as? String ?? ""
            if !ip.isEmpty && (priorPeer != endpoint || milliseconds() - lastPeer >= 60_000) {
                lastPeer = milliseconds()
                log.record("UDP", ip, [hop(ip, state: endpoint)])
            }
            if manual.isEmpty && ip != target { setTarget(ip) }
            if let file = telemetryFile {
                let name = result["process"] as? String ?? ""
                let since = started, now = milliseconds()
                let source = manual.isEmpty ? endpoint : manual
                let sample = await Task.detached(priority: .utility) {
                    FlowMonitor.telemetry(file, since: since, now: now, game: name, endpoint: source)
                }.value
                guard !Task.isCancelled, file == telemetryFile, recording else { return }
                if let sample { telemetry = sample }
            }
        }
    }

    private func samplePings(_ now: Int64) {
        let version = epoch, ip = target, active = recording, router = gateway
        let testGame = active && !ip.isEmpty
        pingTask = Task {
            defer { pingTask = nil }
            async let lan = Probes.ping(router)
            async let tcp: Double? = active ? Probes.connect("1.1.1.1", tls: false) : nil
            async let server: Double? = testGame ? Probes.ping(ip) : nil
            let (gw, ref, result) = await (lan, tcp, server)
            guard !Task.isCancelled, epoch == version, active == recording else { return }
            let tunnel = Self.tunnel(gameAdapter)
            let waiting = Self.isPublic(ip) && route["busy"] as? Bool == true
            let attempted = testGame && !waiting && route["suspicious"] as? Bool != true
                && !(tunnel && (result ?? 99) < 1)
            let game = attempted ? result : nil
            pings.append([now, nullable(gw), nullable(ref), nullable(game), active, attempted, ip, version, !router.isEmpty])
            pings.removeAll { now - ($0[0] as? Int64 ?? 0) > 180_000 }
            if !router.isEmpty { log.check("LAN ms", gw, local: true) }
            guard active else { return }
            log.check("TCP ms", ref)
            if attempted { log.check(ip, game) }
            sessions.sample(time: now, gateway: gw, reference: ref, game: game, attempted: attempted,
                            epoch: version, target: ip, adapter: gameAdapter, tunnel: tunnel,
                            flow: flow, telemetry: telemetry, gatewayAttempted: !router.isEmpty,
                            defaultAdapter: defaultAdapter)
        }
    }

    private func ratesAt(_ now: Int64) -> TrafficSample? {
        guard !traffic.paused, let sample = traffic.samples.last,
              (0...3500).contains(now - milliseconds(sample.timestamp)) else { return nil }
        return sample
    }

    private func sampleOverview(_ now: Int64) {
        let router = gateway, extra = upstream
        let rates = ratesAt(now)
        tlsTask = Task {
            defer { tlsTask = nil }
            async let local = Probes.ping(router)
            async let upstreamPing = Probes.ping(extra)
            async let cloudflare = Probes.connect("1.1.1.1", tls: true)
            async let google = Probes.connect("8.8.8.8", tls: true)
            async let yandex = Probes.connect("ya.ru", tls: true)
            let (gw, up, cf, g, y) = await (local, upstreamPing, cloudflare, google, yandex)
            guard !Task.isCancelled, monitoring else { return }
            log.sample([now, nullable(gw), nullable(up), nullable(cf), nullable(g), nullable(y),
                        nullable(rates?.rxMbps), nullable(rates?.txMbps), true, !extra.isEmpty, !router.isEmpty])
            if !router.isEmpty { log.record("Gateway", router, [hop(router, state: "Gateway", ms: gw)]) }
        }
    }

    func toggleSession(_ entry: String) {
        if recording {
            gameTask?.cancel()
            pingTask?.cancel()
            flowTask?.cancel()
            sockets.reset()
            sessions.stop()
            recording = false
            if let error = sessions.saveError { toast(error.localizedDescription) }
            log.note("Session", sessions.id + " · Stop")
            log.persist()
            flow = [:]
            route = [:]
            target = ""
            gameAdapter = ""
            epoch += 1
            return
        }
        let ip = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ip.isEmpty || (IPv4Address(ip) != nil && Probes.valid(ip)) else {
            toast("Введите IPv4 игрового узла или оставьте поле пустым.")
            return
        }
        manual = ip
        started = milliseconds()
        telemetry = nil
        sessions.start(target: ip)
        recording = true
        resetProbes()
        log.note("Session", sessions.id + " · Start")
        setTarget(ip, force: true)
        toast("Сеанс начат. Переключись в игру для автоопределения UDP.")
    }

    private func setTarget(_ ip: String, force: Bool = false) {
        guard ip != target || force else { return }
        gameTask?.cancel()
        if ip != target { gameAdapter = ""; telemetry = nil }
        target = ip
        epoch += 1
        route = [:]
        if !ip.isEmpty { trace(ip, game: true) }
    }

    // IPv4-mapped addresses need the same first-hop warning as native IPv4.
    // Keep this separate from the stricter allow-list for external ASN requests.
    static func isPublic(_ ip: String) -> Bool {
        if let bytes = IPv6Address(ip)?.rawValue, bytes.prefix(10).allSatisfy({ $0 == 0 }),
           bytes[10] == 255, bytes[11] == 255 {
            return Owners.eligible(bytes.suffix(4).map { String($0) }.joined(separator: "."))
        }
        return Owners.eligible(ip)
    }

    static func suspicious(_ hops: [Fields]) -> Bool {
        hops.contains { hop in
            hop["ttl"] as? Int == 1 && (hop["status"] as? String)?.hasPrefix("Достигнут") == true
                && isPublic(hop["address"] as? String ?? "")
        }
    }

    func trace(_ ip: String, game: Bool) {
        guard Probes.valid(ip) else { toast("Введите IP или домен"); return }
        let initial: Fields = ["address": ip, "busy": true, "hops": [Fields](),
                               "state": "Трассировка ICMP (не UDP-маршрут)"]
        if game { gameTask?.cancel(); route = initial }
        else { traceTask?.cancel(); probe = initial; showingTrace = true }
        let task = Task {
            var result = initial
            if game {
                let adapter = await Probes.route(ip)["interface"] ?? ""
                guard !Task.isCancelled else { return }
                gameAdapter = adapter
                result["adapter"] = adapter
            }
            do {
                let hops = try await Probes.trace(ip, ttl: ttl, tries: tries)
                guard !Task.isCancelled else { return }
                let complete = hops.contains { ($0["status"] as? String)?.hasPrefix("Достигнут") == true }
                result["state"] = complete ? "ICMP-маршрут получен" : "ICMP-маршрут неполный"
                result["hops"] = hops
                if Self.suspicious(hops) {
                    result["suspicious"] = true
                    result["warning"] = "Внешний адрес ответил при TTL=1: возможно, VPN/TUN или локальный ICMP-ответ. Это не подтверждённая сквозная задержка."
                }
                log.record("ICMP", ip, hops)
                log.note("ICMP", ip + " · " + String(hops.count))
                owners.update(online: online, addresses: hops.compactMap { $0["address"] as? String })
            } catch {
                guard !Task.isCancelled else { return }
                result["state"] = error.localizedDescription
                log.note("ICMP", ip + " · " + error.localizedDescription)
            }
            result["busy"] = false
            if game { route = result; lastGameTrace = milliseconds() }
            else { probe = result; showingTrace = false; post?(intel()) }
        }
        if game { gameTask = task } else { traceTask = task }
    }

    func explore(_ command: Fields) {
        if command["stop"] as? Bool == true {
            traceTask?.cancel()
            showingTrace = false
            probe["state"] = "Остановлено"
            probe["busy"] = false
        }
        if let text = command["target"] as? String {
            trace(text.trimmingCharacters(in: .whitespacesAndNewlines), game: false)
        }
        if let days = command["days"] as? Int, let hops = command["ttl"] as? Int,
           let attempts = command["tries"] as? Int, let lookup = command["online"] as? Bool {
            guard (1...365).contains(days), (1...255).contains(hops), (1...5).contains(attempts) else {
                toast("TTL 1–255 · пробы 1–5 · дни 1–365")
                return
            }
            defaults.set(days, forKey: "days")
            defaults.set(hops, forKey: "ttl")
            defaults.set(attempts, forKey: "tries")
            defaults.set(lookup, forKey: "online")
            log.days = days
            log.persist()
            owners.update(online: lookup, addresses: log.paths.filter { $0["source"] as? String == "ICMP" }.flatMap { path in
                (path["hops"] as? [Fields] ?? []).compactMap { $0["address"] as? String }
            })
            toast(tr("Сохранено", "Saved"))
        }
        if let entry = command["note"] as? String, !entry.isEmpty {
            log.note("Mark", String(entry.prefix(256)))
            log.persist()
        }
        post?(intel())
    }

    func intel() -> Fields {
        var result = log.snapshot()
        let visible = Set(log.paths.flatMap {
            ($0["hops"] as? [Fields] ?? []).compactMap { $0["address"] as? String }
        })
        result["owners"] = owners.labels.filter { visible.contains($0.key) }
        result["online"] = online
        result["tries"] = tries
        result["ttl"] = ttl
        result["probe"] = probe
        if !owners.error.isEmpty { result["error"] = owners.error }
        return result
    }

    static func tunnel(_ name: String) -> Bool {
        ["utun", "tun", "tap", "ppp", "ipsec"].contains { name.hasPrefix($0) }
    }

    func overview(minutes: Int) -> Fields {
        var data = log.overview(minutes: minutes, now: milliseconds())
        data["monitoring"] = monitoring
        data["config"] = ["gateway": gateway, "upstream": upstream, "adapter": traffic.name]
        return data
    }

    func fast() -> Fields {
        let tunnels = traffic.names.filter(Self.tunnel)
        let gameVPN = Self.tunnel(gameAdapter), systemVPN = Self.tunnel(defaultAdapter)
        var state = defaultAdapter.isEmpty ? "Системный маршрут неизвестен"
            : systemVPN ? "Системный маршрут через VPN/TUN"
            : tunnels.isEmpty ? "VPN/TUN не обнаружен" : "VPN/TUN обнаружен; системный маршрут другой"
        if !target.isEmpty {
            state = gameAdapter.isEmpty ? "Маршрут игры неизвестен"
                : gameVPN ? "Игра через VPN/TUN" : "Маршрут игры без обнаруженного TUN"
        }
        let vpn: Fields = ["state": state, "vpnDetected": !tunnels.isEmpty, "gameVpn": gameVPN,
                           "defaultVpn": systemVPN, "gameAdapter": gameAdapter,
                           "defaultAdapter": defaultAdapter, "vpnAdapters": tunnels]
        let rates: [[Any]] = traffic.samples.suffix(180).map {
            [milliseconds($0.timestamp), nullable($0.rxMbps), nullable($0.txMbps)]
        }
        var result: Fields = ["now": milliseconds(), "active": recording, "manualTarget": manual,
                              "target": target, "pings": pings, "traffic": rates, "vpn": vpn, "flow": flow,
                              "routeEpoch": epoch, "route": route, "capacity": nullable(traffic.capacity),
                              "sessionGraph": sessions.graph, "elapsed": sessions.elapsed, "markers": sessions.markers]
        result["session"] = sessions.saveError == nil ? sessions.id : ""
        result["telemetry"] = nullable(telemetry)
        result["telemetryFile"] = telemetryFile?.lastPathComponent ?? ""
        return result
    }

    func close() {
        if recording { toggleSession("") }
        monitoring = false
        showingTrace = false
        for task in [traceTask, gameTask, routeTask, pingTask, tlsTask, flowTask] { task?.cancel() }
        owners.update(online: false, addresses: [])
        if log.dirty { log.persist() }
    }
}
