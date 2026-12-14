import Foundation

struct ProbeResult {
    let finalURL: String
    let size: Int64?
    let rangesOK: Bool
    let lastModified: String?
}

enum ArchiveClient {
    private static func makeSession(timeout: TimeInterval = 30) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 4
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    static func fetchItem(identifier: String, timeout: TimeInterval = 30) async throws -> ArchiveItem {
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
        let rawTitle = metadata?["title"] as? String ?? body["title"] as? String
        let title: String?
        if let rawTitle, !rawTitle.isEmpty { title = rawTitle } else { title = nil }
        let servers = body["workable_servers"] as? [String] ?? []
        return ArchiveItem(identifier: identifier, title: title, files: files, workableServers: servers)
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
        let encoded = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? identifier
        guard let url = URL(string: "https://archive.org/metadata/\(encoded)") else { return [] }
        var request = URLRequest(url: url)
        request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
        let session = makeSession(timeout: timeout)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, _) = try await session.data(for: request)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
            return root["workable_servers"] as? [String] ?? []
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
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ArchiveError.message("Unexpected response for \(urlString)")
            }
            if http.statusCode >= 400 {
                throw ArchiveError.http(status: http.statusCode, retryAfter: nil, url: urlString)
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
            throw ArchiveError.message("Cannot reach \(urlString): \(error.localizedDescription)")
        }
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
