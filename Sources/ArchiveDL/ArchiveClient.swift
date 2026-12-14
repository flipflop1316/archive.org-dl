import Foundation

struct ProbeResult {
    let finalURL: String
    let size: Int64?
    let rangesOK: Bool
    let lastModified: String?
}

private actor MetadataCache {
    private var items: [String: ArchiveItem] = [:]
    private var servers: [String: [String]] = [:]
    private var itemOrder: [String] = []

    func item(_ id: String) -> ArchiveItem? { items[id] }
    func servers(_ id: String) -> [String]? { servers[id] }
    func store(_ item: ArchiveItem) {
        items[item.identifier] = item
        itemOrder.removeAll { $0 == item.identifier }
        itemOrder.append(item.identifier)
        if itemOrder.count > 20 {
            let old = itemOrder.removeFirst()
            items.removeValue(forKey: old)
        }
    }
    func storeServers(_ id: String, _ list: [String]) { servers[id] = list }
    func clear() { items.removeAll(); servers.removeAll(); itemOrder.removeAll() }
}

enum ArchiveClient {
    private static let cache = MetadataCache()

    static func clearCache() async { await cache.clear() }

    private static func makeSession(timeout: TimeInterval = 30) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 4
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    static func fetchItem(identifier: String, timeout: TimeInterval = 30) async throws -> ArchiveItem {
        if let cached = await cache.item(identifier) { return cached }
        let encoded = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? identifier
        guard let url = URL(string: "https://archive.org/metadata/\(encoded)") else {
            throw ArchiveError.message("Invalid identifier")
        }
        var request = URLRequest(url: url)
        request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
        let session = makeSession(timeout: timeout)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ArchiveError.http(status: http.statusCode, retryAfter: nil, url: url.absoluteString)
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ArchiveError.message("Unexpected metadata response")
        }
        let body: [String: Any] = (root["result"] as? [String: Any]) ?? root
        let rawFiles = body["files"] as? [[String: Any]] ?? []
        let files: [ArchiveFile] = rawFiles.compactMap { entry in
            guard let name = entry["name"] as? String, !name.isEmpty else { return nil }
            let size: Int64
            if let n = entry["size"] as? NSNumber { size = n.int64Value }
            else if let s = entry["size"] as? String { size = Int64(s) ?? 0 }
            else { size = 0 }
            let md5 = entry["md5"] as? String
            let format = (entry["format"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let width = intValue(entry["width"])
            let height = intValue(entry["height"])
            let length = durationValue(entry["length"])
            let bitrate = intValue(entry["bitrate"])
            return ArchiveFile(name: name, size: size, md5: md5, format: format,
                               width: width, height: height, length: length, bitrate: bitrate)
        }
        guard !files.isEmpty else {
            throw ArchiveError.message("Item '\(identifier)' lists no files")
        }
        let metadata = body["metadata"] as? [String: Any]
        let rawTitle = textValue(metadata?["title"]) ?? textValue(body["title"])
        let title: String?
        if let rawTitle, !rawTitle.isEmpty { title = rawTitle } else { title = nil }
        let creator = textValue(metadata?["creator"]) ?? textValue(body["creator"])
        let date = textValue(metadata?["date"]) ?? textValue(body["date"])
        let rawDescription = textValue(metadata?["description"]) ?? textValue(body["description"])
        let description = rawDescription.map(cleanDescription)
        let license = textValue(metadata?["licenseurl"]) ?? textValue(metadata?["license"])
        let servers = serverList(from: body)
        let item = ArchiveItem(identifier: identifier, title: title, files: files, workableServers: servers,
                               creator: creator, date: date, itemDescription: description, licenseURL: license)
        await cache.store(item)
        await cache.storeServers(identifier, servers)
        return item
    }

    private static func textValue(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let list = raw as? [Any] {
            let joined = list.compactMap { $0 as? String }.joined(separator: ", ")
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    static func cleanDescription(_ raw: String) -> String {
        let withoutTags = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let decoded = withoutTags
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        return decoded.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func serverList(from body: [String: Any]) -> [String] {
        var list: [String] = []
        func add(_ host: String?) {
            guard let host = host?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !host.isEmpty, !list.contains(host) else { return }
            list.append(host)
        }
        if let workable = body["workable_servers"] as? [String] {
            workable.forEach(add)
        }
        let metadata = body["metadata"] as? [String: Any]
        for key in ["d1", "d2", "server"] {
            add(body[key] as? String)
            add(metadata?[key] as? String)
        }
        return list
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func durationValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        guard let s = raw as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if let d = Double(trimmed) { return d }
        let parts = trimmed.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return nil
    }

    static func workableServers(identifier: String, timeout: TimeInterval = 15) async -> [String] {
        if let cached = await cache.servers(identifier) { return cached }
        let encoded = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? identifier
        guard let url = URL(string: "https://archive.org/metadata/\(encoded)") else { return [] }
        var request = URLRequest(url: url)
        request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
        let session = makeSession(timeout: timeout)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, _) = try await session.data(for: request)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
            let servers = serverList(from: root)
            await cache.storeServers(identifier, servers)
            return servers
        } catch {
            return []
        }
    }

    static func probe(urlString: String) async throws -> ProbeResult {
        guard let url = URL(string: urlString) else {
            throw ArchiveError.message("Invalid URL: \(urlString)")
        }
        var request = URLRequest(url: url)
        request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let session = makeSession(timeout: 30)
        defer { session.finishTasksAndInvalidate() }

        var lastError: Error = ArchiveError.message("Cannot reach \(urlString)")
        for attempt in 1...3 {
            do {
                let (_, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ArchiveError.message("Unexpected response for \(urlString)")
                }
                if http.statusCode >= 400 {
                    let error = ArchiveError.http(status: http.statusCode, retryAfter: nil, url: urlString)
                    if (http.statusCode == 429 || http.statusCode >= 500) && attempt < 3 {
                        lastError = error
                        await GlobalBackoff.shared.trigger(seconds: Double(attempt) * 1.5)
                        try? await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000)
                        continue
                    }
                    throw error
                }
                let finalURL = http.url?.absoluteString ?? urlString
                if http.statusCode == 206,
                   let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
                   let totalPart = contentRange.split(separator: "/").last,
                   let total = Int64(totalPart.trimmingCharacters(in: .whitespaces)) {
                    return ProbeResult(finalURL: finalURL, size: total, rangesOK: true,
                                       lastModified: http.value(forHTTPHeaderField: "Last-Modified"))
                }
                let length = http.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
                return ProbeResult(finalURL: finalURL, size: length, rangesOK: false,
                                   lastModified: http.value(forHTTPHeaderField: "Last-Modified"))
            } catch let error as ArchiveError {
                throw error
            } catch {
                lastError = error
                if attempt < 3 {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000)
                    continue
                }
                throw ArchiveError.message("Cannot reach \(urlString): \(error.localizedDescription)")
            }
        }
        throw lastError
    }

    static func rankServers(_ urls: [String]) async -> [String] {
        guard urls.count > 1 else { return urls }
        let probeBytes = DownloadConstants.probeBytes
        var speeds: [String: Double] = [:]
        await withTaskGroup(of: (String, Double).self) { group in
            for urlString in urls {
                group.addTask {
                    guard let url = URL(string: urlString) else { return (urlString, 0) }
                    var request = URLRequest(url: url)
                    request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
                    request.setValue("bytes=0-\(probeBytes - 1)", forHTTPHeaderField: "Range")
                    let session = makeSession(timeout: 4)
                    defer { session.finishTasksAndInvalidate() }
                    let start = Date()
                    do {
                        let (data, _) = try await session.data(for: request)
                        let elapsed = max(Date().timeIntervalSince(start), 0.000001)
                        return (urlString, Double(data.count) / elapsed)
                    } catch {
                        return (urlString, 0)
                    }
                }
            }
            for await (urlString, speed) in group {
                speeds[urlString] = speed
            }
        }
        return urls.sorted { (speeds[$0] ?? 0) > (speeds[$1] ?? 0) }
    }

    static func serverURLs(finalURL: String) async -> [String] {
        var urls = [finalURL]
        guard let comps = URLComponents(string: finalURL) else { return urls }
        let parts = comps.path.split(separator: "/").map(String.init)
        if let idx = parts.firstIndex(of: "items"), idx + 1 < parts.count {
            let identifier = parts[idx + 1].removingPercentEncoding ?? parts[idx + 1]
            let hosts = await workableServers(identifier: identifier)
            for host in hosts where !host.isEmpty && host != comps.host {
                if var newComps = comps as URLComponents? {
                    newComps.host = host
                    newComps.scheme = comps.scheme ?? "https"
                    if let u = newComps.url?.absoluteString, !urls.contains(u) {
                        urls.append(u)
                    }
                }
            }
        }
        return await rankServers(urls)
    }
}
