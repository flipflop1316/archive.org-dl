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
    static func paths(for outputPath: String) -> [String] {
        let dir = (outputPath as NSString).deletingLastPathComponent
        let base = (outputPath as NSString).lastPathComponent
        var matches: [String] = []
        for suffix in [".parts.json", ".part", ".assembling"] {
            let candidate = outputPath + suffix
            if FileManager.default.fileExists(atPath: candidate) { matches.append(candidate) }
        }
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.isEmpty ? "." : dir) {
            for entry in entries where entry.hasPrefix(base + ".part") {
                let path = (dir as NSString).appendingPathComponent(entry)
                if !matches.contains(path), FileManager.default.fileExists(atPath: path) {
                    matches.append(path)
                }
            }
        }
        return matches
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
