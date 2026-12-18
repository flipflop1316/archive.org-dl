import XCTest
@testable import ArchiveDL

final class NetworkIntegrationTests: XCTestCase {
    private let identifier = "yume-nikki-ost-fc-castle-extended"

    private func requireNetwork() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RUN_NETWORK_TESTS"] == "1",
                          "Set RUN_NETWORK_TESTS=1 to run archive.org integration tests")
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-dl-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testFetchItemMetadata() async throws {
        try requireNetwork()
        let item = try await ArchiveClient.fetchItem(identifier: identifier)
        XCTAssertFalse(item.files.isEmpty)
        let video = try XCTUnwrap(item.files.first { $0.name.hasSuffix(".mp4") })
        XCTAssertNotNil(video.format)
        XCTAssertNotNil(video.width)
        XCTAssertGreaterThan(video.height ?? 0, 0)
        XCTAssertNotNil(video.length)
        XCTAssertNotNil(video.md5)
        XCTAssertNotNil(item.thumbnailURL)
    }

    func testSpeedLimiterPacesDownload() async throws {
        try requireNetwork()
        let item = try await ArchiveClient.fetchItem(identifier: identifier)
        let file = try XCTUnwrap(item.files.first { $0.name.hasSuffix(".mp4") })
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = dir.appendingPathComponent(file.baseName).path
        let url = LinkParser.downloadURL(identifier: identifier, file: file.name)
        let limitBytesPerSecond = 4_000_000.0
        BandwidthLimiter.shared.setLimit(bytesPerSecond: limitBytesPerSecond)
        defer { BandwidthLimiter.shared.setLimit(bytesPerSecond: 0) }
        let engine = DownloadEngine(sourceURL: url, outputPath: output, connections: 4,
                                    singleConnection: false, expectedMD5: file.md5)
        let start = Date()
        let result = try await engine.run()
        let elapsed = Date().timeIntervalSince(start)
        let expectedMinimum = Double(file.size) / limitBytesPerSecond * 0.9
        XCTAssertEqual(result.checksumVerified, true)
        XCTAssertGreaterThan(elapsed, expectedMinimum)
        BandwidthLimiter.shared.setLimit(bytesPerSecond: 0)
    }

    func testMultiChunkDownloadVerifiesMD5() async throws {
        try requireNetwork()
        let item = try await ArchiveClient.fetchItem(identifier: identifier)
        let file = try XCTUnwrap(item.files.first { $0.name.hasSuffix(".mp4") })
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = dir.appendingPathComponent(file.baseName).path
        let url = LinkParser.downloadURL(identifier: identifier, file: file.name)
        let engine = DownloadEngine(sourceURL: url, outputPath: output, connections: 4,
                                    singleConnection: false, expectedMD5: file.md5)
        let result = try await engine.run()
        XCTAssertEqual(result.checksumVerified, true)
        XCTAssertEqual(fileSize(atPath: output), file.size)
    }

    func testImageDimensionProbe() async throws {
        try requireNetwork()
        let item = try await ArchiveClient.fetchItem(identifier: "CarnivalofSouls")
        let image = try XCTUnwrap(item.files.first { $0.name.hasSuffix(".png") })
        let url = LinkParser.downloadURL(identifier: "CarnivalofSouls", file: image.name)
        let dims = await ImageProbe.dimensions(urlString: url)
        XCTAssertNotNil(dims)
        XCTAssertGreaterThan(dims?.width ?? 0, 0)
        XCTAssertGreaterThan(dims?.height ?? 0, 0)
    }

    func testSingleConnectionDownload() async throws {
        try requireNetwork()
        let item = try await ArchiveClient.fetchItem(identifier: "derdiamantdesgei07859gut")
        let file = try XCTUnwrap(item.files.first { $0.name == "7diam10.zip" })
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = dir.appendingPathComponent(file.baseName).path
        let url = LinkParser.downloadURL(identifier: "derdiamantdesgei07859gut", file: file.name)
        let engine = DownloadEngine(sourceURL: url, outputPath: output, connections: 1, singleConnection: true)
        let result = try await engine.run()
        XCTAssertEqual(result.size, file.size)
        XCTAssertEqual(fileSize(atPath: output), file.size)
        XCTAssertFalse(FileManager.default.fileExists(atPath: DownloadPlanner.singlePartPath(for: output)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: DownloadPlanner.stagingDirectory(for: output)))
    }

    func testMultiChunkCancelAndResume() async throws {
        try requireNetwork()
        let item = try await ArchiveClient.fetchItem(identifier: identifier)
        let file = try XCTUnwrap(item.files.first { $0.name.hasSuffix(".mp4") })
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = dir.appendingPathComponent(file.baseName).path
        let url = LinkParser.downloadURL(identifier: identifier, file: file.name)

        let engine1 = DownloadEngine(sourceURL: url, outputPath: output, connections: 8, singleConnection: false)
        let task = Task { try await engine1.run() }
        var sawProgress = false
        for _ in 0..<150 {
            try await Task.sleep(nanoseconds: 100_000_000)
            let stats = engine1.snapshot()
            if stats.total > 0 && stats.done > 0 && stats.done < stats.total {
                sawProgress = true
                engine1.cancel()
                break
            }
        }
        if sawProgress {
            do {
                _ = try await task.value
                XCTFail("Expected cancellation")
            } catch let error as ArchiveError {
                XCTAssertTrue(error.isCancelled, "Expected cancellation, got \(error)")
            }
            let ctrl = DownloadPlanner.controlPath(for: output)
            XCTAssertTrue(FileManager.default.fileExists(atPath: ctrl))
            XCTAssertFalse(FileManager.default.fileExists(atPath: output))
        } else {
            _ = try? await task.value
        }

        let engine2 = DownloadEngine(sourceURL: url, outputPath: output, connections: 8, singleConnection: false)
        let result = try await engine2.run()
        XCTAssertEqual(result.size, file.size)
        XCTAssertEqual(fileSize(atPath: output), file.size)
        XCTAssertFalse(FileManager.default.fileExists(atPath: DownloadPlanner.controlPath(for: output)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: DownloadPlanner.stagingDirectory(for: output)))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".part") || $0.hasSuffix(".assembling") }
        XCTAssertTrue(leftovers.isEmpty, "Leftover temp files: \(leftovers)")
    }
}
