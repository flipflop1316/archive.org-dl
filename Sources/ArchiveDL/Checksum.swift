import Foundation
import CryptoKit

enum Checksum {
    static func md5(ofFileAt path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func verify(fileAt path: String, expectedMD5: String?) -> Bool {
        guard let expectedMD5, !expectedMD5.isEmpty else { return true }
        guard let actual = try? md5(ofFileAt: path) else { return false }
        return actual.caseInsensitiveCompare(expectedMD5) == .orderedSame
    }
}

enum PartialFiles {
    static func stagedPaths(for outputPath: String) -> [String] {
        let staging = DownloadPlanner.stagingDirectory(for: outputPath)
        let base = (outputPath as NSString).lastPathComponent
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: staging) else {
            return []
        }
        return entries
            .filter { $0.hasPrefix(base + ".part") || $0 == base + ".assembling" }
            .map { (staging as NSString).appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// Part files written next to the output by older versions, before the
    /// hidden staging folder existed.
    static func legacyPaths(for outputPath: String) -> [String] {
        let dir = (outputPath as NSString).deletingLastPathComponent
        let dirPath = dir.isEmpty ? "." : dir
        let base = (outputPath as NSString).lastPathComponent
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dirPath) else {
            return []
        }
        return entries
            .filter { $0.hasPrefix(base + ".part") || $0 == base + ".assembling" }
            .map { (dirPath as NSString).appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    static func paths(for outputPath: String) -> [String] {
        stagedPaths(for: outputPath) + legacyPaths(for: outputPath)
    }

    static func exists(for outputPath: String) -> Bool {
        !paths(for: outputPath).isEmpty
    }

    static func totalSize(for outputPath: String) -> Int64 {
        paths(for: outputPath).reduce(0) { sum, path in
            sum + ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    static func delete(for outputPath: String) {
        for path in paths(for: outputPath) {
            try? FileManager.default.removeItem(atPath: path)
        }
        removeStagingDirectoryIfEmpty(for: outputPath)
    }

    static func removeStagingDirectoryIfEmpty(for outputPath: String) {
        let staging = DownloadPlanner.stagingDirectory(for: outputPath)
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: staging), entries.isEmpty {
            try? FileManager.default.removeItem(atPath: staging)
        }
    }

    /// Moves pre-staging part files next to the output into the hidden
    /// staging folder so an interrupted download can resume after updating.
    static func migrateLegacy(for outputPath: String) {
        let legacy = legacyPaths(for: outputPath)
        guard !legacy.isEmpty else { return }
        let staging = DownloadPlanner.stagingDirectory(for: outputPath)
        try? FileManager.default.createDirectory(atPath: staging, withIntermediateDirectories: true)
        let base = (outputPath as NSString).lastPathComponent
        for oldPath in legacy {
            let name = (oldPath as NSString).lastPathComponent
            guard name.hasPrefix(base) else { continue }
            let suffix = String(name.dropFirst(base.count))
            if suffix == ".assembling" {
                try? FileManager.default.removeItem(atPath: oldPath)
                continue
            }
            let newPath = (staging as NSString).appendingPathComponent(base + suffix)
            if FileManager.default.fileExists(atPath: newPath) {
                try? FileManager.default.removeItem(atPath: oldPath)
            } else {
                try? FileManager.default.moveItem(atPath: oldPath, toPath: newPath)
            }
        }
    }
}

enum DiskSpace {
    static func availableBytes(forDirectory path: String) -> Int64? {
        let url = URL(fileURLWithPath: path.isEmpty ? NSHomeDirectory() : path)
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else {
            return nil
        }
        return values.volumeAvailableCapacityForImportantUsage
    }

    static func hasSpace(forDirectory path: String, needed: Int64) -> Bool {
        guard needed > 0, let available = availableBytes(forDirectory: path) else { return true }
        let margin: Int64 = 32 << 20
        return available >= needed + margin
    }
}
