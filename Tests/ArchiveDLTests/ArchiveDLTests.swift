import XCTest
@testable import ArchiveDL

final class LinkParserTests: XCTestCase {
    func testIdentifiersFromCommonLinks() {
        XCTAssertEqual(LinkParser.identifier(from: "https://archive.org/details/nightofthelivingdead"), "nightofthelivingdead")
        XCTAssertEqual(LinkParser.identifier(from: "https://archive.org/download/nightofthelivingdead/video.mp4"), "nightofthelivingdead")
        XCTAssertEqual(LinkParser.identifier(from: "https://archive.org/metadata/nightofthelivingdead/files"), "nightofthelivingdead")
        XCTAssertEqual(LinkParser.identifier(from: "nightofthelivingdead"), "nightofthelivingdead")
        XCTAssertEqual(LinkParser.identifier(from: "  \"https://archive.org/details/item-1/\" "), "item-1")
        XCTAssertNil(LinkParser.identifier(from: "https://example.com/foo"))
    }

    func testDirectFilePathAndDownloadURL() {
        let direct = LinkParser.directFilePath(from: "https://archive.org/download/ident/My%20File.mp4")
        XCTAssertEqual(direct?.identifier, "ident")
        XCTAssertEqual(direct?.file, "My File.mp4")
        XCTAssertNil(LinkParser.directFilePath(from: "https://archive.org/details/ident"))

        let url = LinkParser.downloadURL(identifier: "ident", file: "sub dir/My File.mp4")
        XCTAssertEqual(url, "https://archive.org/download/ident/sub%20dir/My%20File.mp4")
    }

    func testCanonicalPathIgnoresHostAndEncoding() {
        let a = LinkParser.canonicalPath("https://ia801905.us.archive.org/1/items/ident/My%20File.mp4")
        let b = LinkParser.canonicalPath("https://ia601905.us.archive.org/1/items/ident/My File.mp4")
        XCTAssertEqual(a, b)
    }
}

final class FileCategoryTests: XCTestCase {
    func testCategorizesByExtensionCaseInsensitively() {
        XCTAssertEqual(FileCategory.category(for: "cover.JPG"), .image)
        XCTAssertEqual(FileCategory.category(for: "thumbs/poster.png"), .image)
        XCTAssertEqual(FileCategory.category(for: "track.flac"), .audio)
        XCTAssertEqual(FileCategory.category(for: "movie.MP4"), .video)
        XCTAssertEqual(FileCategory.category(for: "book.epub"), .document)
        XCTAssertEqual(FileCategory.category(for: "bundle.zip"), .archive)
        XCTAssertEqual(FileCategory.category(for: "item_meta.xml"), .data)
        XCTAssertEqual(FileCategory.category(for: "ITEM_meta.xml"), .data)
        XCTAssertEqual(FileCategory.category(for: "README"), .other)
        XCTAssertEqual(FileCategory.category(for: "no_extension"), .other)
    }
}


private actor ConcurrencyTracker {
    private var active = 0
    private var maxSeen = 0
    func enter() { active += 1; maxSeen = max(maxSeen, active) }
    func leave() { active -= 1 }
    func peak() -> Int { maxSeen }
}

final class QueueOrderTests: XCTestCase {
    private func makeTransfer(_ name: String, state: TransferState) -> Transfer {
        Transfer(id: UUID(), name: name, sourceURL: "", identifier: nil, outputPath: name,
                 state: state, phase: state.rawValue)
    }

    func testNextQueuedIsTopOfQueue() {
        let a = makeTransfer("a", state: .downloading)
        let b = makeTransfer("b", state: .queued)
        let c = makeTransfer("c", state: .queued)
        let list = [a, b, c]
        XCTAssertEqual(QueueOrder.nextQueued(in: list), b.id)
        XCTAssertEqual(QueueOrder.movingToTop(list, id: c.id).map(\.name), ["c", "a", "b"])
        XCTAssertEqual(QueueOrder.nextQueued(in: QueueOrder.movingToTop(list, id: c.id)), c.id)
    }

    func testMoveToTopIgnoresNonQueuedAndMissing() {
        let a = makeTransfer("a", state: .downloading)
        let b = makeTransfer("b", state: .completed)
        let list = [a, b]
        XCTAssertEqual(QueueOrder.movingToTop(list, id: b.id).map(\.name), ["a", "b"])
        XCTAssertEqual(QueueOrder.movingToTop(list, id: UUID()).map(\.name), ["a", "b"])
    }
}

final class BandwidthLimiterTests: XCTestCase {
    func testUnlimitedDoesNotSleep() {
        let limiter = BandwidthLimiter()
        limiter.setLimit(bytesPerSecond: 0)
        let start = Date()
        limiter.throttle(10_000_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.1)
    }

    func testLimitPacesBytes() {
        let limiter = BandwidthLimiter()
        limiter.setLimit(bytesPerSecond: 100_000)
        let start = Date()
        limiter.throttle(10_000)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(elapsed, 0.08)
        XCTAssertLessThan(elapsed, 0.5)
    }
}

final class ServerListTests: XCTestCase {
    func testCombinesWorkableServersAndFallbacksDeduplicated() {
        let body: [String: Any] = [
            "workable_servers": ["ia803204.us.archive.org", "ia903204.us.archive.org"],
            "d1": "ia903204.us.archive.org",
            "d2": "ia803204.us.archive.org",
            "server": "dn600308.us.archive.org",
        ]
        XCTAssertEqual(ArchiveClient.serverList(from: body),
                       ["ia803204.us.archive.org", "ia903204.us.archive.org", "dn600308.us.archive.org"])
    }

    func testFallbackOnlyServer() {
        let body: [String: Any] = ["d1": "dn600308.us.archive.org"]
        XCTAssertEqual(ArchiveClient.serverList(from: body), ["dn600308.us.archive.org"])
    }
}

final class SpeedAveragerTests: XCTestCase {
    func testAveragesRecentWindow() {
        var averager = SpeedAverager(windowSize: 4)
        XCTAssertEqual(averager.add(10), 10)
        XCTAssertEqual(averager.add(20), 15)
        XCTAssertEqual(averager.add(30), 20)
        XCTAssertEqual(averager.add(40), 25)
        // Old spike (10) drops out of the 4-sample window.
        XCTAssertEqual(averager.add(100), 47.5)
        XCTAssertEqual(averager.add(0), 42.5)
    }

    func testResetClearsSamples() {
        var averager = SpeedAverager(windowSize: 2)
        _ = averager.add(100)
        averager.reset()
        XCTAssertEqual(averager.add(8), 8)
        XCTAssertEqual(averager.add(12), 10)
    }

    func testNegativeSamplesAreClamped() {
        var averager = SpeedAverager(windowSize: 2)
        XCTAssertEqual(averager.add(-50), 0)
        XCTAssertEqual(averager.add(10), 5)
    }
}

final class RequestLimiterTests: XCTestCase {
    func testLimitsConcurrentRequests() async {
        let limiter = RequestLimiter(limit: 2)
        let tracker = ConcurrencyTracker()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await limiter.acquire()
                    await tracker.enter()
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    await tracker.leave()
                    await limiter.release()
                }
            }
        }
        let peak = await tracker.peak()
        XCTAssertEqual(peak, 2)
    }
}

final class MediaInfoTests: XCTestCase {
    func testHumanDuration() {
        XCTAssertEqual(humanDuration(59), "0:59")
        XCTAssertEqual(humanDuration(60), "1:00")
        XCTAssertEqual(humanDuration(3599), "59:59")
        XCTAssertEqual(humanDuration(3600), "1:00:00")
        XCTAssertEqual(humanDuration(3661), "1:01:01")
    }

    func testVideoQualityLabel() {
        XCTAssertEqual(videoQualityLabel(width: 3840, height: 2160), "4K")
        XCTAssertEqual(videoQualityLabel(width: 1920, height: 1080), "1080p")
        XCTAssertEqual(videoQualityLabel(width: 1280, height: 720), "720p")
        XCTAssertEqual(videoQualityLabel(width: 640, height: 480), "480p")
        XCTAssertEqual(videoQualityLabel(width: 320, height: 240), "240p")
        XCTAssertEqual(videoQualityLabel(width: 176, height: 120), "120p")
        XCTAssertNil(videoQualityLabel(width: 0, height: 480))
    }

    func testPNGDimensions() {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
                              0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
                              0, 0, 0x03, 0x20, 0, 0, 0x02, 0x58]
        bytes += [UInt8](repeating: 0, count: 4)
        XCTAssertEqual(ImageProbe.parseDimensions(Data(bytes)), ImageDimensions(width: 800, height: 600))
    }

    func testGIFDimensions() {
        let bytes: [UInt8] = Array("GIF89a".utf8) + [0x40, 0x01, 0xC8, 0x00, 0, 0, 0, 0]
        XCTAssertEqual(ImageProbe.parseDimensions(Data(bytes)), ImageDimensions(width: 320, height: 200))
    }

    func testJPEGDimensions() {
        let bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08,
                              0x01, 0xE0, 0x02, 0x80, 0, 0, 0, 0, 0, 0, 0, 0]
        XCTAssertEqual(ImageProbe.parseDimensions(Data(bytes)), ImageDimensions(width: 640, height: 480))
    }

    func testWebPVP8XDimensions() {
        var bytes: [UInt8] = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WEBP".utf8) + Array("VP8X".utf8)
        bytes += [0, 0, 0, 0, 0, 0, 0, 0]
        // width - 1 = 1919 (0x00077F), height - 1 = 1079 (0x000437)
        bytes += [0x7F, 0x07, 0x00, 0x37, 0x04, 0x00]
        XCTAssertEqual(bytes.count, 30)
        XCTAssertEqual(ImageProbe.parseDimensions(Data(bytes)), ImageDimensions(width: 1920, height: 1080))
    }

    func testUnknownDataHasNoDimensions() {
        XCTAssertNil(ImageProbe.parseDimensions(Data("not an image".utf8)))
    }
}

final class PathSafetyTests: XCTestCase {
    func testSanitizedFilenameRejectsTraversal() {
        XCTAssertEqual(PathSafety.sanitizedFilename("../../tmp/pwn"), "pwn")
        XCTAssertEqual(PathSafety.sanitizedFilename("..\\..\\evil"), "evil")
        XCTAssertEqual(PathSafety.sanitizedFilename("..", fallback: "download"), "download")
        XCTAssertEqual(PathSafety.sanitizedFilename(".", fallback: "download"), "download")
        XCTAssertEqual(PathSafety.sanitizedFilename("  ", fallback: "download"), "download")
        XCTAssertEqual(PathSafety.sanitizedFilename("normal file.mp4"), "normal file.mp4")
        XCTAssertEqual(PathSafety.sanitizedFilename(".hidden"), "hidden")
    }

    func testFilenameFromURLDecodesOnceAndStaysSafe() {
        XCTAssertEqual(LinkParser.filenameFromURL("https://archive.org/download/id/My%20File.mp4"), "My File.mp4")
        XCTAssertEqual(LinkParser.filenameFromURL("https://evil.example/download/item/..%2F..%2F..%2Ftmp%2Fpwn"), "pwn")
        XCTAssertEqual(LinkParser.filenameFromURL("https://evil.example/download/item/..%252F..%252Ftmp%252Fpwn"), "%2F..%2Ftmp%2Fpwn")
        XCTAssertEqual(LinkParser.filenameFromURL("https://archive.org/details/id"), "id")
    }

    func testSafeOutputPathIsContainedInDirectory() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let safe = PathSafety.safeOutputPath(directory: dir, filename: "file.mp4")
        XCTAssertEqual(safe, URL(fileURLWithPath: dir).appendingPathComponent("file.mp4").standardizedFileURL.path)

        let escaped = PathSafety.safeOutputPath(directory: dir, filename: "../../../../tmp/pwn")
        XCTAssertEqual(URL(fileURLWithPath: escaped).deletingLastPathComponent().standardizedFileURL.path,
                       URL(fileURLWithPath: dir).standardizedFileURL.path)
        XCTAssertEqual(URL(fileURLWithPath: escaped).lastPathComponent, "pwn")
    }
}

final class ChecksumTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testMD5KnownVector() throws {
        let url = tempDir.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: url)
        XCTAssertEqual(try Checksum.md5(ofFileAt: url.path), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertTrue(Checksum.verify(fileAt: url.path, expectedMD5: "900150983cd24fb0d6963f7d28e17f72"))
        XCTAssertTrue(Checksum.verify(fileAt: url.path, expectedMD5: nil))
        XCTAssertFalse(Checksum.verify(fileAt: url.path, expectedMD5: "deadbeef"))
    }

    func testAssemblerChecksumMismatchKeepsParts() throws {
        let part = tempDir.appendingPathComponent("out.part0000")
        try Data("abc".utf8).write(to: part)
        let output = tempDir.appendingPathComponent("out.bin").path
        XCTAssertThrowsError(try FileAssembler.assemble(output: output, parts: [part.path], size: 3,
                                                        expectedMD5: "00000000000000000000000000000000"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output))
        XCTAssertTrue(FileManager.default.fileExists(atPath: part.path))
    }

    func testPartialFilesDiscoveryAndDeletion() throws {
        let output = tempDir.appendingPathComponent("movie.mp4").path
        let staging = DownloadPlanner.stagingDirectory(for: output)
        let p0 = DownloadPlanner.partPath(for: output, index: 0)
        let ctrl = DownloadPlanner.controlPath(for: output)
        try FileManager.default.createDirectory(atPath: staging, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10).write(to: URL(fileURLWithPath: p0))
        try Data("{}".utf8).write(to: URL(fileURLWithPath: ctrl))
        XCTAssertTrue(PartialFiles.exists(for: output))
        XCTAssertEqual(Set(PartialFiles.paths(for: output)), Set([p0, ctrl]))
        XCTAssertEqual(PartialFiles.totalSize(for: output), 12)
        PartialFiles.delete(for: output)
        XCTAssertFalse(PartialFiles.exists(for: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: p0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging))
    }

    func testPartialFilesMigratesLegacySiblingParts() throws {
        let output = tempDir.appendingPathComponent("movie.mp4").path
        let legacyPart = output + ".part0000"
        let legacyCtrl = output + ".parts.json"
        try Data(repeating: 1, count: 4).write(to: URL(fileURLWithPath: legacyPart))
        try Data("{}".utf8).write(to: URL(fileURLWithPath: legacyCtrl))
        XCTAssertEqual(Set(PartialFiles.legacyPaths(for: output)), Set([legacyPart, legacyCtrl]))

        PartialFiles.migrateLegacy(for: output)

        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyPart))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyCtrl))
        let stagedPart = DownloadPlanner.partPath(for: output, index: 0)
        let stagedCtrl = DownloadPlanner.controlPath(for: output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagedPart))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagedCtrl))
        XCTAssertEqual(Set(PartialFiles.paths(for: output)), Set([stagedPart, stagedCtrl]))
    }

    func testDiskSpaceReportsAvailableCapacity() {
        let available = DiskSpace.availableBytes(forDirectory: tempDir.path)
        XCTAssertNotNil(available)
        XCTAssertGreaterThan(available ?? 0, 0)
        XCTAssertTrue(DiskSpace.hasSpace(forDirectory: tempDir.path, needed: 1024))
    }
}

final class MetadataAndUpdatesTests: XCTestCase {
    func testCleanDescriptionStripsHTMLAndEntities() {
        let raw = "<p>Hello &amp; welcome</p>\n\n  <b>world</b> &#39;test&#39;"
        XCTAssertEqual(ArchiveClient.cleanDescription(raw), "Hello & welcome world 'test'")
    }

    func testVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewer("v1.2.0", than: "1.1.0"))
        XCTAssertTrue(UpdateChecker.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertFalse(UpdateChecker.isNewer("v1.1.0", than: "1.1.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0.9", than: "1.1.0"))
    }

    func testCustomSchemeLinkExtraction() {
        let link = URL(string: "archivedl://open?url=https%3A%2F%2Farchive.org%2Fdetails%2Fdemo")!
        XCTAssertEqual(AppDelegate.linkFromCustomScheme(link), "https://archive.org/details/demo")
        XCTAssertNil(AppDelegate.linkFromCustomScheme(URL(string: "archivedl://open")!))
    }
}

final class ChunkPlannerTests: XCTestCase {
    func testSmallFileIsSingleChunk() {
        let chunks = DownloadPlanner.planChunks(size: 1024)
        XCTAssertEqual(chunks, [ByteRange(start: 0, end: 1023)])
    }

    func testChunksCoverEntireFileWithoutGaps() {
        let size: Int64 = 59 * 1024 * 1024
        let chunks = DownloadPlanner.planChunks(size: size)
        XCTAssertEqual(chunks.count, 8)
        XCTAssertEqual(chunks.first?.start, 0)
        XCTAssertEqual(chunks.last?.end, size - 1)
        for (a, b) in zip(chunks, chunks.dropFirst()) {
            XCTAssertEqual(a.end + 1, b.start)
        }
        XCTAssertEqual(chunks.reduce(0) { $0 + $1.length }, size)
    }

    func testChunkCountIsCapped() {
        let size: Int64 = 10 * 1024 * 1024 * 1024
        let chunks = DownloadPlanner.planChunks(size: size)
        XCTAssertEqual(chunks.count, DownloadConstants.maxChunks)
        XCTAssertLessThanOrEqual(chunks.first!.length - chunks.last!.length, 1)
        XCTAssertEqual(chunks.reduce(0) { $0 + $1.length }, size)
    }

    func testResumeStateIgnoresHostButNotPath() {
        let state = ResumeState(size: 100, chunks: 2,
                                url: "https://ia801905.us.archive.org/items/ident/file.mp4", lm: nil)
        XCTAssertTrue(state.isReusable(size: 100, chunks: 2,
                                       canonicalPath: "/items/ident/file.mp4"))
        XCTAssertFalse(state.isReusable(size: 100, chunks: 3,
                                        canonicalPath: "/items/ident/file.mp4"))
        XCTAssertFalse(state.isReusable(size: 100, chunks: 2,
                                        canonicalPath: "/items/ident/other.mp4"))
        XCTAssertFalse(state.isReusable(size: 101, chunks: 2,
                                        canonicalPath: "/items/ident/file.mp4"))
    }
}

final class FileAssemblerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testAssemblesPartsInOrderAndRemovesThem() throws {
        let part0 = tempDir.appendingPathComponent("out.part0000")
        let part1 = tempDir.appendingPathComponent("out.part0001")
        let payload0 = Data(repeating: 1, count: 4096)
        let payload1 = Data(repeating: 2, count: 3000)
        try payload0.write(to: part0)
        try payload1.write(to: part1)
        let output = tempDir.appendingPathComponent("out.bin").path

        try FileAssembler.assemble(output: output, parts: [part0.path, part1.path],
                                   size: Int64(payload0.count + payload1.count), blockSize: 512)

        let assembled = try Data(contentsOf: URL(fileURLWithPath: output))
        XCTAssertEqual(assembled, payload0 + payload1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: part0.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: part1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: DownloadPlanner.stagingDirectory(for: output)))
    }

    func testSizeMismatchKeepsPartsAndDoesNotCreateOutput() throws {
        let part = tempDir.appendingPathComponent("out.part0000")
        try Data(repeating: 7, count: 100).write(to: part)
        let output = tempDir.appendingPathComponent("out.bin").path

        XCTAssertThrowsError(try FileAssembler.assemble(output: output, parts: [part.path], size: 200))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: DownloadPlanner.assemblingPath(for: output)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: part.path))
    }
}
