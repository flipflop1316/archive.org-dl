import Foundation

enum DownloadConstants {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) archive-dl/1.0"
    static let segmentSize: Int64 = 2 << 20
    static let minChunk: Int64 = 8 << 20
    static let maxChunks = 128
    static let defaultConnections = 8
    static let defaultMaxActiveDownloads = 2
    static let defaultGlobalConnections = 24
    static let defaultBandwidthLimitMBps = 0.0
    static let maxTries = 12
    static let segmentDeadline: TimeInterval = 25
    static let probeBytes: Int64 = 256 * 1024
    static let readBlock = 64 * 1024
}

enum LinkParser {
    static func normalizedURL(from raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2, let first = s.first, let last = s.last,
           (first == "\"" && last == "\"") || (first == "'" && last == "'") {
            s = String(s.dropFirst().dropLast())
        }
        guard !s.isEmpty else { return nil }
        if s.contains("://") { return s }
        let allowed = CharacterSet.urlPathAllowed
        let encoded = s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
        return "https://archive.org/details/" + encoded
    }

    static func identifier(from raw: String) -> String? {
        guard let normalized = normalizedURL(from: raw), let comps = URLComponents(string: normalized) else {
            return nil
        }
        let path = comps.path
        for marker in ["/details/", "/download/", "/metadata/"] {
            if let range = path.range(of: marker) {
                let rest = path[range.upperBound...]
                let ident = rest.split(separator: "/", maxSplits: 1).first.map(String.init)
                if let ident, !ident.isEmpty {
                    return ident.removingPercentEncoding ?? ident
                }
            }
        }
        return nil
    }

    static func directFilePath(from raw: String) -> (identifier: String, file: String)? {
        guard let normalized = normalizedURL(from: raw), let comps = URLComponents(string: normalized) else {
            return nil
        }
        let path = comps.path
        guard let range = path.range(of: "/download/") else { return nil }
        let rest = String(path[range.upperBound...])
        let parts = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return nil }
        let ident = (String(parts[0])).removingPercentEncoding ?? String(parts[0])
        let file = (String(parts[1])).removingPercentEncoding ?? String(parts[1])
        return (ident, file)
    }

    static func downloadURL(identifier: String, file: String) -> String {
        let ident = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? identifier
        let path = file.split(separator: "/").map { component -> String in
            String(component).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(component)
        }.joined(separator: "/")
        return "https://archive.org/download/\(ident)/\(path)"
    }

    static func canonicalPath(_ urlString: String?) -> String {
        guard let urlString, let comps = URLComponents(string: urlString) else { return "" }
        return comps.path.removingPercentEncoding ?? comps.path
    }

    static func filenameFromURL(_ raw: String, fallback: String = "download") -> String {
        guard let url = URL(string: raw),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return fallback }
        let encodedPath = comps.percentEncodedPath
        guard let lastEncoded = encodedPath.split(separator: "/").last else { return fallback }
        let decodedOnce = String(lastEncoded).removingPercentEncoding ?? String(lastEncoded)
        return PathSafety.sanitizedFilename(decodedOnce, fallback: fallback)
    }
}

enum PathSafety {
    static func sanitizedFilename(_ raw: String, fallback: String = "download") -> String {
        let unified = raw.replacingOccurrences(of: "\\", with: "/")
        var name = unified.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? ""
        name = name.components(separatedBy: CharacterSet.controlCharacters).joined()
        name = name.replacingOccurrences(of: ":", with: "-")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") && name != "." {
            name.removeFirst()
        }
        if name.isEmpty || name == "." || name == ".." { return fallback }
        return name
    }

    static func safeOutputPath(directory: String, filename: String, fallback: String = "download") -> String {
        let dir = (directory as NSString).expandingTildeInPath
        let standardizedDir = URL(fileURLWithPath: dir, isDirectory: true).standardizedFileURL
        let name = sanitizedFilename(filename, fallback: fallback)
        let candidate = standardizedDir.appendingPathComponent(name).standardizedFileURL
        guard candidate.deletingLastPathComponent().path == standardizedDir.path else {
            return standardizedDir.appendingPathComponent(fallback).path
        }
        return candidate.path
    }
}

enum FileCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case image, audio, video, document, archive, data, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .image: return "Images"
        case .audio: return "Audio"
        case .video: return "Video"
        case .document: return "Documents"
        case .archive: return "Archives"
        case .data: return "Data & Metadata"
        case .other: return "Other"
        }
    }

    var icon: String {
        switch self {
        case .image: return "photo"
        case .audio: return "music.note"
        case .video: return "film"
        case .document: return "doc.text"
        case .archive: return "archivebox"
        case .data: return "curlybraces"
        case .other: return "questionmark.folder"
        }
    }

    static func category(for filename: String) -> FileCategory {
        let ext = (filename as NSString).pathExtension.lowercased()
        return categoryByExtension[ext] ?? .other
    }

    private static let categoryByExtension: [String: FileCategory] = {
        var map: [String: FileCategory] = [:]
        for ext in ["jpg", "jpeg", "png", "gif", "bmp", "tif", "tiff", "webp", "heic", "svg", "ico", "jxl", "avif"] {
            map[ext] = .image
        }
        for ext in ["mp3", "ogg", "oga", "flac", "wav", "m4a", "aac", "opus", "wma", "aiff", "aif", "ape", "mid", "midi"] {
            map[ext] = .audio
        }
        for ext in ["mp4", "m4v", "mkv", "avi", "mov", "webm", "mpg", "mpeg", "wmv", "flv", "ogv", "ts", "3gp"] {
            map[ext] = .video
        }
        for ext in ["pdf", "txt", "epub", "mobi", "azw", "azw3", "djvu", "doc", "docx", "ppt", "pptx",
                    "xls", "xlsx", "rtf", "csv", "tsv", "md", "html", "htm", "odt", "ods", "odp", "tex", "nfo", "log",
                    "srt", "vtt", "ass", "ssa"] {
            map[ext] = .document
        }
        for ext in ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "iso", "dmg", "cpio", "cab", "zst"] {
            map[ext] = .archive
        }
        for ext in ["xml", "json", "torrent", "sql", "sqlite", "db", "bin", "dat", "yaml", "yml", "toml",
                    "parquet", "afpk", "abi", "gzip", "sig", "asc", "manifest", "js", "css"] {
            map[ext] = .data
        }
        return map
    }()
}

struct ArchiveFile: Identifiable, Hashable, Codable, Sendable {
    let name: String
    let size: Int64
    let md5: String?
    let format: String?
    let width: Int?
    let height: Int?
    let length: Double?
    let bitrate: Int?

    init(name: String, size: Int64, md5: String?, format: String? = nil,
         width: Int? = nil, height: Int? = nil, length: Double? = nil, bitrate: Int? = nil) {
        self.name = name
        self.size = size
        self.md5 = md5
        self.format = format
        self.width = width
        self.height = height
        self.length = length
        self.bitrate = bitrate
    }

    var id: String { name }
    var baseName: String { (name as NSString).lastPathComponent }
    var category: FileCategory { FileCategory.category(for: name) }

    var hasDimensions: Bool {
        if let width, let height, width > 0, height > 0 { return true }
        return false
    }
}

func humanDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

func videoQualityLabel(width: Int, height: Int) -> String? {
    guard width > 0, height > 0 else { return nil }
    if height >= 4320 { return "8K" }
    if height >= 2160 { return "4K" }
    if height >= 1080 { return "1080p" }
    if height >= 720 { return "720p" }
    if height >= 480 { return "480p" }
    if height >= 360 { return "360p" }
    if height >= 240 { return "240p" }
    return "\(height)p"
}

struct ArchiveItem: Sendable {
    let identifier: String
    let title: String?
    let files: [ArchiveFile]
    let workableServers: [String]
    var creator: String? = nil
    var date: String? = nil
    var itemDescription: String? = nil
    var licenseURL: String? = nil
    var thumbnailURL: URL? { URL(string: "https://archive.org/services/img/\(identifier)") }
}

struct SpeedAverager {
    let windowSize: Int
    private var samples: [Double] = []

    init(windowSize: Int) {
        self.windowSize = max(1, windowSize)
    }

    mutating func reset() {
        samples.removeAll()
    }

    mutating func add(_ instant: Double) -> Double {
        samples.append(max(0, instant))
        if samples.count > windowSize {
            samples.removeFirst(samples.count - windowSize)
        }
        return samples.reduce(0, +) / Double(samples.count)
    }
}

struct ByteRange: Equatable, Codable {
    let start: Int64
    let end: Int64
    var length: Int64 { end - start + 1 }
}

enum DownloadPlanner {
    static func planChunks(size: Int64) -> [ByteRange] {
        guard size > 0 else { return [ByteRange(start: 0, end: -1)] }
        let n = max(1, min((size + DownloadConstants.minChunk - 1) / DownloadConstants.minChunk, Int64(DownloadConstants.maxChunks)))
        let base = size / n
        let extra = size % n
        var chunks: [ByteRange] = []
        chunks.reserveCapacity(Int(n))
        var offset: Int64 = 0
        for i in 0..<n {
            let length = base + (i < extra ? 1 : 0)
            chunks.append(ByteRange(start: offset, end: offset + length - 1))
            offset += length
        }
        return chunks
    }

    /// Hidden folder beside the output that holds all in-progress files, so
    /// downloads never leave a pile of .partNNNN files in the destination.
    static let stagingFolderName = ".archive-dl"

    static func stagingDirectory(for output: String) -> String {
        let parent = (output as NSString).deletingLastPathComponent
        return parent.isEmpty
            ? stagingFolderName
            : (parent as NSString).appendingPathComponent(stagingFolderName)
    }

    private static func stagedPath(for output: String, suffix: String) -> String {
        let base = (output as NSString).lastPathComponent
        return (stagingDirectory(for: output) as NSString).appendingPathComponent(base + suffix)
    }

    static func partPath(for output: String, index: Int) -> String {
        stagedPath(for: output, suffix: String(format: ".part%04d", index))
    }

    static func controlPath(for output: String) -> String {
        stagedPath(for: output, suffix: ".parts.json")
    }

    static func singlePartPath(for output: String) -> String {
        stagedPath(for: output, suffix: ".part")
    }

    static func assemblingPath(for output: String) -> String {
        stagedPath(for: output, suffix: ".assembling")
    }
}

struct ResumeState: Codable, Equatable {
    var size: Int64
    var chunks: Int
    var url: String
    var lm: String?

    func isReusable(size: Int64, chunks: Int, canonicalPath: String) -> Bool {
        self.size == size && self.chunks == chunks && LinkParser.canonicalPath(url) == canonicalPath
    }
}

func humanBytes(_ n: Int64) -> String {
    let f = Double(n)
    var value = f
    for unit in ["B", "KiB", "MiB", "GiB", "TiB"] {
        if value < 1024 || unit == "TiB" {
            if unit == "B" { return String(format: "%.0f %@", value, unit) }
            return String(format: "%.1f %@", value, unit)
        }
        value /= 1024
    }
    return String(format: "%.1f TiB", value)
}

func humanRate(_ bytesPerSecond: Double) -> String {
    if bytesPerSecond >= 1_000_000 { return String(format: "%.1f MB/s", bytesPerSecond / 1_000_000) }
    if bytesPerSecond >= 1_000 { return String(format: "%.1f KB/s", bytesPerSecond / 1_000) }
    return String(format: "%.0f B/s", bytesPerSecond)
}

struct TransferResult {
    let finalURL: String
    let outputPath: String
    let size: Int64
    let alreadyDownloaded: Bool
    var checksumVerified: Bool? = nil
}

enum TransferState: String, Codable {
    case queued
    case downloading
    case paused
    case completed
    case failed
}

struct Transfer: Identifiable, Codable {
    let id: UUID
    var name: String
    var sourceURL: String
    var identifier: String?
    var outputPath: String
    var totalBytes: Int64 = 0
    var doneBytes: Int64 = 0
    var state: TransferState = .downloading
    var errorMessage: String?
    var addedAt: Date = Date()
    var completedAt: Date?
    var connections: Int = DownloadConstants.defaultConnections
    var singleConnection: Bool = false
    var expectedMD5: String? = nil
    var checksumVerified: Bool? = nil
    var serverDescription: String?
    var phase: String = "Probing"
    var samples: [Double] = []
    var speed: Double = 0

    var progressFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(doneBytes) / Double(totalBytes)))
    }

    var etaSeconds: Double? {
        guard totalBytes > doneBytes, speed > 1 else { return nil }
        return Double(totalBytes - doneBytes) / speed
    }
}

enum QueueOrder {
    static func nextQueued(in transfers: [Transfer]) -> UUID? {
        transfers.first { $0.state == .queued }?.id
    }

    static func movingToTop(_ transfers: [Transfer], id: UUID) -> [Transfer] {
        guard let index = transfers.firstIndex(where: { $0.id == id }),
              transfers[index].state == .queued else { return transfers }
        var copy = transfers
        let item = copy.remove(at: index)
        copy.insert(item, at: 0)
        return copy
    }
}

enum ArchiveError: LocalizedError {
    case message(String)
    case http(status: Int, retryAfter: Double?, url: String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .http(let status, _, _):
            switch status {
            case 401: return "This item requires sign-in or is restricted (HTTP 401)."
            case 403: return "Access to this item was denied (HTTP 403). It may be restricted or unavailable in your region."
            case 404: return "The file was not found on archive.org (HTTP 404). It may have been removed."
            case 429: return "archive.org is rate-limiting requests (HTTP 429). Please try again shortly."
            case 500...599: return "archive.org had a server error (HTTP \(status)). Please try again later."
            default: return "archive.org returned HTTP \(status)."
            }
        case .cancelled:
            return "Cancelled"
        }
    }
}

enum DockTileMode: String, CaseIterable, Identifiable {
    case progress, speed, both, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .progress: return "Percent"
        case .speed: return "Speed"
        case .both: return "Percent + Speed"
        case .off: return "Off"
        }
    }
}
