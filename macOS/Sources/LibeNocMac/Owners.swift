import Foundation
import Network

/// Exact local matches always win. External resolution is opt-in and accepts IP literals only.
@MainActor
final class Owners {
    private struct Entry: Codable {
        let label: String
        let date: Date
    }

    private let file: URL
    private let lookup: (String) async throws -> String
    private var local: [String: String] = [:]
    private var cache: [String: Entry] = [:]
    private var worker: Task<Void, Never>?
    private var retryAfter = Date.distantPast
    private(set) var error = ""

    var labels: [String: String] {
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withFullDate]
        let origins = cache.mapValues { $0.label + " · RIPE RIS " + date.string(from: $0.date) }
        return origins.merging(local) { _, override in override }
    }

    convenience init(directory: URL) {
        self.init(directory: directory, lookup: Self.request)
    }

    init(directory: URL, lookup: @escaping (String) async throws -> String) {
        self.lookup = lookup
        file = directory.appendingPathComponent("origins-v1.json")
        let tsv = directory.appendingPathComponent("asn.tsv")
        do {
            if FileManager.default.fileExists(atPath: tsv.path) {
                let text = try String(contentsOf: tsv, encoding: .utf8)
                for row in text.split(whereSeparator: \.isNewline).prefix(50_000) {
                    let values = row.split(separator: "\t", omittingEmptySubsequences: false)
                    guard values.count == 3, !values[0].isEmpty else { continue }
                    local[String(values[0])] = "\(values[1]) · \(values[2])"
                }
            }
            if FileManager.default.fileExists(atPath: file.path) {
                cache = try JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))
                trim()
            }
        } catch { self.error = error.localizedDescription }
    }

    deinit { worker?.cancel() }

    private func trim() {
        let cutoff = Date().addingTimeInterval(-30 * 86_400)
        cache = cache.filter { $0.value.date > cutoff }
        if cache.count > 1024 {
            let recent = cache.sorted { $0.value.date > $1.value.date }.prefix(1024)
            cache = Dictionary(uniqueKeysWithValues: recent.map { ($0.key, $0.value) })
        }
    }

    func update(online: Bool, addresses: [String]) {
        guard online else {
            worker?.cancel()
            worker = nil
            return
        }
        guard worker == nil, Date() >= retryAfter else { return }
        let cutoff = Date().addingTimeInterval(-86_400)
        var pending: [String] = []
        for ip in addresses where local[ip] == nil && (cache[ip]?.date ?? .distantPast) < cutoff {
            guard Self.eligible(ip), !pending.contains(ip) else { continue }
            pending.append(ip)
            if pending.count == 20 { break }
        }
        guard !pending.isEmpty else { return }
        worker = Task { [weak self, lookup] in
            defer { if !Task.isCancelled { self?.worker = nil } }
            do {
                for ip in pending {
                    try Task.checkCancellation()
                    let label = try await lookup(ip)
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.cache[ip] = Entry(label: label, date: Date())
                    self.trim()
                    try JSONEncoder().encode(self.cache).write(to: self.file, options: .atomic)
                    self.error = ""
                    try await Task.sleep(for: .milliseconds(1500))
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = "RIPEstat · " + error.localizedDescription
                self?.retryAfter = Date().addingTimeInterval(60)
            }
        }
    }

    nonisolated static func eligible(_ ip: String) -> Bool {
        guard ip.utf8.count <= 45, ip.utf8.allSatisfy({ (33...126).contains($0) }), !ip.contains("%") else {
            return false
        }
        if ip.contains(":") {
            guard let ip6 = IPv6Address(ip) else { return false }
            let b = ip6.rawValue
            // Exclude non-global space, documentation, special assignments and 6to4.
            guard (b[0] & 0xe0) == 0x20, !(b[0] == 0x3f && b[1] == 0xff) else { return false }
            if b[0] == 0x20 && b[1] == 1 { return b[2] >= 2 && !(b[2] == 13 && b[3] == 184) }
            return !(b[0] == 0x20 && b[1] == 2)
        }
        guard ip.split(separator: ".", omittingEmptySubsequences: false).count == 4,
              ip.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
              let ip4 = IPv4Address(ip) else { return false }
        let b = ip4.rawValue
        switch (b[0], b[1], b[2]) {
        case (0, _, _), (10, _, _), (127, _, _), (224...255, _, _), (100, 64...127, _),
             (169, 254, _), (172, 16...31, _), (192, 168, _), (192, 0, _), (192, 88, 99),
             (198, 18...19, _), (198, 51, 100), (203, 0, 113): return false
        default: return true
        }
    }

    private nonisolated static func request(_ ip: String) async throws -> String {
        guard eligible(ip),
              let url = URL(string: "https://stat.ripe.net/data/prefix-overview/data.json?resource=" + ip)
        else { throw URLError(.badURL) }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 6
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("LIBE-NOC-Mac/0.2.0", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 131_072 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try parse(data)
    }

    nonisolated static func parse(_ data: Data) throws -> String {
        struct Reply: Decodable {
            struct Prefix: Decodable {
                struct Origin: Decodable {
                    let asn: UInt32
                    let holder: String?
                }
                let resource: String
                let announced: Bool
                let asns: [Origin]?
            }
            let data: Prefix
        }
        let prefix = try JSONDecoder().decode(Reply.self, from: data).data
        guard prefix.announced, let entries = prefix.asns, !entries.isEmpty else {
            return "Нет анонса в RIPE RIS"
        }
        let names = entries.prefix(8).map { "AS\($0.asn) " + ($0.holder ?? "") }
        return prefix.resource + " · " + names.joined(separator: " / ")
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
