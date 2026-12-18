import Foundation

func fileSize(atPath path: String) -> Int64? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
          let n = attrs[.size] as? NSNumber else { return nil }
    return n.int64Value
}

final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _done: Int64 = 0

    func reset(_ value: Int64) {
        lock.lock()
        _done = value
        lock.unlock()
    }

    func add(_ n: Int64) {
        lock.lock()
        _done += n
        lock.unlock()
    }

    var value: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return _done
    }
}

enum FileAssembler {
    static func assemble(output: String, parts: [String], size: Int64, expectedMD5: String? = nil,
                         blockSize: Int = 1 << 20) throws {
        let tmp = DownloadPlanner.assemblingPath(for: output)
        try? FileManager.default.createDirectory(
            atPath: DownloadPlanner.stagingDirectory(for: output),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(atPath: tmp)
        guard FileManager.default.createFile(atPath: tmp, contents: nil) else {
            throw ArchiveError.message("Cannot create \(tmp)")
        }
        let dst = try FileHandle(forWritingTo: URL(fileURLWithPath: tmp))
        var total: Int64 = 0
        do {
            for part in parts {
                let src = try FileHandle(forReadingFrom: URL(fileURLWithPath: part))
                do {
                    while let data = try src.read(upToCount: blockSize), !data.isEmpty {
                        try dst.write(contentsOf: data)
                        total += Int64(data.count)
                    }
                    try src.close()
                } catch {
                    try? src.close()
                    throw error
                }
            }
            try dst.synchronize()
            try dst.close()
        } catch {
            try? dst.close()
            try? FileManager.default.removeItem(atPath: tmp)
            PartialFiles.removeStagingDirectoryIfEmpty(for: output)
            throw error
        }
        guard total == size else {
            try? FileManager.default.removeItem(atPath: tmp)
            PartialFiles.removeStagingDirectoryIfEmpty(for: output)
            throw ArchiveError.message("Assembled size mismatch (expected \(size) bytes, got \(total)); parts kept")
        }
        if let expectedMD5, !expectedMD5.isEmpty {
            let actual = (try? Checksum.md5(ofFileAt: tmp)) ?? ""
            if actual.caseInsensitiveCompare(expectedMD5) != .orderedSame {
                try? FileManager.default.removeItem(atPath: tmp)
                PartialFiles.removeStagingDirectoryIfEmpty(for: output)
                throw ArchiveError.message("Checksum mismatch — the download did not match archive.org's MD5; parts kept for a retry.")
            }
        }
        if FileManager.default.fileExists(atPath: output) {
            try FileManager.default.removeItem(atPath: output)
        }
        try FileManager.default.moveItem(atPath: tmp, toPath: output)
        for part in parts {
            try? FileManager.default.removeItem(atPath: part)
        }
        PartialFiles.removeStagingDirectoryIfEmpty(for: output)
    }
}

final class SegmentFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Outcome {
        case success(Int64)
        case failure(error: Error, written: Int64, status: Int?, retryAfter: Double?)
    }

    private let fileHandle: FileHandle
    private let onBytes: (Int64) -> Void
    private let deadline: TimeInterval
    private let expectRange: Bool
    private let delegateQueue: OperationQueue

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<Outcome, Never>?
    private var written: Int64 = 0
    private var started = false
    private var finished = false
    private var pendingCancel = false
    private var timer: DispatchSourceTimer?

    init(fileHandle: FileHandle, onBytes: @escaping (Int64) -> Void, deadline: TimeInterval, expectRange: Bool) {
        self.fileHandle = fileHandle
        self.onBytes = onBytes
        self.deadline = deadline
        self.expectRange = expectRange
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        self.delegateQueue = q
        super.init()
    }

    func fetch(_ request: URLRequest) async -> Outcome {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                delegateQueue.addOperation { [weak self] in
                    guard let self else {
                        continuation.resume(returning: .failure(error: ArchiveError.cancelled, written: 0, status: nil, retryAfter: nil))
                        return
                    }
                    self.continuation = continuation
                    if self.pendingCancel {
                        self.finish(.failure(error: ArchiveError.cancelled, written: 0, status: nil, retryAfter: nil))
                    } else {
                        self.start(request)
                    }
                }
            }
        } onCancel: { [weak self] in
            self?.cancel()
        }
    }

    func cancel() {
        delegateQueue.addOperation { [weak self] in
            guard let self else { return }
            if !self.started {
                self.pendingCancel = true
                return
            }
            guard !self.finished else { return }
            self.task?.cancel()
            self.finish(.failure(error: ArchiveError.cancelled, written: self.written, status: nil, retryAfter: nil))
        }
    }

    private func start(_ request: URLRequest) {
        started = true
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 1
        config.waitsForConnectivity = false
        if deadline > 0 {
            config.timeoutIntervalForRequest = deadline + 5
        } else {
            config.timeoutIntervalForRequest = 60
        }
        config.timeoutIntervalForResource = 7200
        let session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
        self.session = session
        let task = session.dataTask(with: request)
        self.task = task
        if deadline > 0 {
            let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            t.schedule(deadline: .now() + deadline)
            t.setEventHandler { [weak self] in self?.timeout() }
            t.resume()
            timer = t
        }
        task.resume()
    }

    private func timeout() {
        delegateQueue.addOperation { [weak self] in
            guard let self, !self.finished else { return }
            self.task?.cancel()
            let err = URLError(.timedOut)
            self.finish(.failure(error: err, written: self.written, status: nil, retryAfter: nil))
        }
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        timer?.cancel()
        timer = nil
        let cont = continuation
        continuation = nil
        session?.invalidateAndCancel()
        session = nil
        if let cont { cont.resume(returning: outcome) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !finished else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(error: ArchiveError.message("Unexpected response"), written: written, status: nil, retryAfter: nil))
            return
        }
        let ok = http.statusCode == 206 || (!expectRange && http.statusCode == 200)
        if ok {
            completionHandler(.allow)
            return
        }
        completionHandler(.cancel)
        var retryAfter: Double?
        if let raw = http.value(forHTTPHeaderField: "Retry-After") {
            if let secs = Double(raw) {
                retryAfter = secs
            } else if let secs = Int(raw) {
                retryAfter = Double(secs)
            }
        }
        let urlString = response.url?.absoluteString ?? ""
        finish(.failure(error: ArchiveError.http(status: http.statusCode, retryAfter: retryAfter, url: urlString),
                        written: written, status: http.statusCode, retryAfter: retryAfter))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !finished else { return }
        do {
            try fileHandle.write(contentsOf: data)
            written += Int64(data.count)
            onBytes(Int64(data.count))
        } catch {
            task?.cancel()
            finish(.failure(error: error, written: written, status: nil, retryAfter: nil))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished else { return }
        if let error {
            finish(.failure(error: error, written: written, status: nil, retryAfter: nil))
        } else {
            finish(.success(written))
        }
    }
}

struct EngineStats: Sendable {
    var total: Int64
    var initial: Int64
    var done: Int64
    var server: String?
    var phase: String
    var rangesSupported: Bool?
}

private actor ChunkQueue {
    private var indices: [Int]
    init(indices: [Int]) { self.indices = indices }
    func next() -> Int? {
        if indices.isEmpty { return nil }
        return indices.removeFirst()
    }
}

private actor ErrorBox {
    private var errors: [String] = []
    func record(_ message: String) {
        if errors.count < 20 { errors.append(message) }
    }
    var first: String? { errors.first }
}

final class DownloadEngine: @unchecked Sendable {
    let sourceURL: String
    let outputPath: String
    let connections: Int
    let singleConnection: Bool
    let expectedMD5: String?

    private let progress = ProgressCounter()
    private let stateLock = NSLock()
    private var _total: Int64 = 0
    private var _initial: Int64 = 0
    private var _server: String?
    private var _phase = "Probing"
    private var _rangesSupported: Bool?
    private var _cancelled = false
    private var activeFetchers: [ObjectIdentifier: SegmentFetcher] = [:]

    init(sourceURL: String, outputPath: String, connections: Int, singleConnection: Bool,
         expectedMD5: String? = nil) {
        self.sourceURL = sourceURL
        self.outputPath = outputPath
        self.connections = max(1, connections)
        self.singleConnection = singleConnection
        self.expectedMD5 = expectedMD5
    }

    var isCancelled: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _cancelled
    }

    func cancel() {
        stateLock.lock()
        _cancelled = true
        let fetchers = Array(activeFetchers.values)
        stateLock.unlock()
        for fetcher in fetchers { fetcher.cancel() }
    }

    func snapshot() -> EngineStats {
        stateLock.lock()
        let total = _total
        let initial = _initial
        let server = _server
        let phase = _phase
        let ranges = _rangesSupported
        stateLock.unlock()
        return EngineStats(total: total, initial: initial, done: progress.value,
                           server: server, phase: phase, rangesSupported: ranges)
    }

    private func register(_ fetcher: SegmentFetcher) {
        stateLock.lock()
        activeFetchers[ObjectIdentifier(fetcher)] = fetcher
        let cancelled = _cancelled
        stateLock.unlock()
        if cancelled { fetcher.cancel() }
    }

    private func unregister(_ fetcher: SegmentFetcher) {
        stateLock.lock()
        activeFetchers.removeValue(forKey: ObjectIdentifier(fetcher))
        stateLock.unlock()
    }

    private func setPhase(_ phase: String) {
        stateLock.lock()
        _phase = phase
        stateLock.unlock()
    }

    private func setTotal(_ total: Int64) {
        stateLock.lock()
        _total = total
        stateLock.unlock()
    }

    private func setInitial(_ initial: Int64) {
        stateLock.lock()
        _initial = initial
        stateLock.unlock()
    }

    private func setRangesSupported(_ value: Bool) {
        stateLock.lock()
        _rangesSupported = value
        stateLock.unlock()
    }

    private func setServer(_ server: String?) {
        stateLock.lock()
        _server = server
        stateLock.unlock()
    }

    func run() async throws -> TransferResult {
        let probed = try await ArchiveClient.probe(urlString: sourceURL)
        if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
        let finalURL = probed.finalURL
        let totalSize = probed.size
        setTotal(totalSize ?? 0)
        setRangesSupported(probed.rangesOK)
        if let size = totalSize, let existing = fileSize(atPath: outputPath), existing == size {
            if expectedMD5 == nil || Checksum.verify(fileAt: outputPath, expectedMD5: expectedMD5) {
                progress.reset(size)
                setInitial(size)
                setPhase("Done")
                return TransferResult(finalURL: finalURL, outputPath: outputPath, size: size,
                                      alreadyDownloaded: true, checksumVerified: expectedMD5 != nil ? true : nil)
            }
            try? FileManager.default.removeItem(atPath: outputPath)
        }
        let parent = (outputPath as NSString).deletingLastPathComponent
        if !parent.isEmpty {
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        }
        if let size = totalSize, !DiskSpace.hasSpace(forDirectory: parent, needed: size) {
            let available = DiskSpace.availableBytes(forDirectory: parent).map(humanBytes) ?? "unknown"
            throw ArchiveError.message("Not enough disk space — need \(humanBytes(size)) but only \(available) is available.")
        }
        try FileManager.default.createDirectory(
            atPath: DownloadPlanner.stagingDirectory(for: outputPath),
            withIntermediateDirectories: true
        )
        PartialFiles.migrateLegacy(for: outputPath)
        guard let size = totalSize, probed.rangesOK, !singleConnection else {
            setPhase("Downloading")
            return try await runSingle(finalURL: finalURL, knownSize: totalSize)
        }

        let chunks = DownloadPlanner.planChunks(size: size)
        let parts = chunks.indices.map { DownloadPlanner.partPath(for: outputPath, index: $0) }
        let ctrl = DownloadPlanner.controlPath(for: outputPath)
        let canonical = LinkParser.canonicalPath(finalURL)

        var reusable = false
        if let data = try? Data(contentsOf: URL(fileURLWithPath: ctrl)),
           let state = try? JSONDecoder().decode(ResumeState.self, from: data) {
            reusable = state.isReusable(size: size, chunks: chunks.count, canonicalPath: canonical)
        }
        if !reusable {
            for part in parts { try? FileManager.default.removeItem(atPath: part) }
            let state = ResumeState(size: size, chunks: chunks.count, url: finalURL, lm: probed.lastModified)
            if let data = try? JSONEncoder().encode(state) {
                try? data.write(to: URL(fileURLWithPath: ctrl), options: .atomic)
            }
        }

        var initial: Int64 = 0
        for (i, range) in chunks.enumerated() {
            if let existing = fileSize(atPath: parts[i]) {
                initial += min(existing, range.length)
            }
        }
        progress.reset(initial)
        setInitial(initial)
        setPhase("Ranking servers")

        let urls = await ArchiveClient.serverURLs(finalURL: finalURL)
        if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
        if let first = urls.first, let host = URL(string: first)?.host {
            if urls.count > 1 {
                setServer("\(host) (fastest of \(urls.count))")
            } else {
                setServer(host)
            }
        }
        setPhase("Downloading")

        let queue = ChunkQueue(indices: Array(chunks.indices))
        let errorBox = ErrorBox()
        let workerCount = max(1, min(connections, chunks.count))

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<workerCount {
                group.addTask { [self] in
                    while true {
                        if self.isCancelled || Task.isCancelled { return }
                        guard let idx = await queue.next() else { return }
                        var rounds = 0
                        while true {
                            if self.isCancelled || Task.isCancelled { return }
                            do {
                                try await self.fetchChunk(urls: urls, range: chunks[idx], partPath: parts[idx])
                                break
                            } catch {
                                if self.isCancelled || Task.isCancelled { return }
                                rounds += 1
                                await errorBox.record("\(parts[idx]): \(error.localizedDescription)")
                                if rounds >= 20 {
                                    self.cancel()
                                    return
                                }
                                let delay = min(30, 5 * rounds)
                                try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                            }
                        }
                    }
                }
            }
            await group.waitForAll()
        }

        if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
        if let first = await errorBox.first {
            throw ArchiveError.message("Download failed: \(first) (parts kept for resume)")
        }
        setPhase("Assembling")
        try FileAssembler.assemble(output: outputPath, parts: parts, size: size, expectedMD5: expectedMD5)
        try? FileManager.default.removeItem(atPath: ctrl)
        PartialFiles.removeStagingDirectoryIfEmpty(for: outputPath)
        setPhase("Done")
        return TransferResult(finalURL: finalURL, outputPath: outputPath, size: size,
                              alreadyDownloaded: false, checksumVerified: expectedMD5 != nil ? true : nil)
    }

    private func runSingle(finalURL: String, knownSize: Int64?) async throws -> TransferResult {
        let part = DownloadPlanner.singlePartPath(for: outputPath)
        guard let url = URL(string: finalURL) else {
            throw ArchiveError.message("Invalid URL: \(finalURL)")
        }
        var request = URLRequest(url: url)
        request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
        var lastError: Error = ArchiveError.message("Download failed")

        for attempt in 1...DownloadConstants.maxTries {
            if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
            try? FileManager.default.removeItem(atPath: part)
            guard FileManager.default.createFile(atPath: part, contents: nil) else {
                throw ArchiveError.message("Cannot create \(part)")
            }
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: part))
            let fetcher = SegmentFetcher(fileHandle: handle, onBytes: { [progress] n in
                progress.add(n)
                BandwidthLimiter.shared.throttle(n)
            }, deadline: 0, expectRange: false)
            register(fetcher)
            await GlobalBackoff.shared.waitIfNeeded()
            await GlobalConnectionLimiter.shared.acquire()
            let outcome = await fetcher.fetch(request)
            await GlobalConnectionLimiter.shared.release()
            unregister(fetcher)
            try? handle.close()

            switch outcome {
            case .success(let written):
                if isCancelled || Task.isCancelled {
                    try? FileManager.default.removeItem(atPath: part)
                    PartialFiles.removeStagingDirectoryIfEmpty(for: outputPath)
                    throw ArchiveError.cancelled
                }
                if let expectedMD5, !expectedMD5.isEmpty,
                   !Checksum.verify(fileAt: part, expectedMD5: expectedMD5) {
                    try? FileManager.default.removeItem(atPath: part)
                    PartialFiles.removeStagingDirectoryIfEmpty(for: outputPath)
                    throw ArchiveError.message("Checksum mismatch — the download did not match archive.org's MD5.")
                }
                if FileManager.default.fileExists(atPath: outputPath) {
                    try? FileManager.default.removeItem(atPath: outputPath)
                }
                try FileManager.default.moveItem(atPath: part, toPath: outputPath)
                PartialFiles.removeStagingDirectoryIfEmpty(for: outputPath)
                setPhase("Done")
                return TransferResult(finalURL: finalURL, outputPath: outputPath,
                                      size: written > 0 ? written : (knownSize ?? 0), alreadyDownloaded: false,
                                      checksumVerified: expectedMD5 != nil ? true : nil)
            case .failure(let error, _, let status, let retryAfter):
                try? FileManager.default.removeItem(atPath: part)
                PartialFiles.removeStagingDirectoryIfEmpty(for: outputPath)
                if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
                lastError = error
                if attempt >= DownloadConstants.maxTries { throw error }
                let hint = (status == 429 || status == 503) ? retryAfter : nil
                if status == 429 || status == 503 {
                    await GlobalBackoff.shared.trigger(seconds: hint ?? min(pow(2.0, Double(attempt)), 30.0))
                }
                try await sleepBackoff(attempt: attempt, retryAfter: hint)
            }
        }
        throw lastError
    }

    private func fetchChunk(urls: [String], range: ByteRange, partPath: String) async throws {
        let expected = range.length
        var have = fileSize(atPath: partPath) ?? 0
        if have > expected {
            if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: partPath)) {
                try? handle.truncate(atOffset: UInt64(expected))
                try? handle.close()
            }
            have = expected
        }
        if have == expected { return }
        if !FileManager.default.fileExists(atPath: partPath) {
            FileManager.default.createFile(atPath: partPath, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: partPath))
        defer { try? handle.close() }
        try handle.seekToEnd()
        var pos = range.start + have
        var idx = 0
        var attempt = 0
        let progress = self.progress

        while pos <= range.end {
            if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
            let segEnd = min(pos + DownloadConstants.segmentSize - 1, range.end)
            let urlString = urls[idx % urls.count]
            guard let url = URL(string: urlString) else {
                throw ArchiveError.message("Bad server URL: \(urlString)")
            }
            var request = URLRequest(url: url)
            request.setValue(DownloadConstants.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("bytes=\(pos)-\(segEnd)", forHTTPHeaderField: "Range")
            let fedBytes = segEnd - pos + 1
            let rate = BandwidthLimiter.shared.limit
            let deadline = rate > 0
                ? max(DownloadConstants.segmentDeadline, Double(fedBytes) / rate * 1.5 + 10)
                : DownloadConstants.segmentDeadline
            let fetcher = SegmentFetcher(fileHandle: handle, onBytes: { n in
                progress.add(n)
                BandwidthLimiter.shared.throttle(n)
            }, deadline: deadline, expectRange: true)
            await GlobalBackoff.shared.waitIfNeeded()
            if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
            await GlobalConnectionLimiter.shared.acquire()
            if isCancelled || Task.isCancelled {
                await GlobalConnectionLimiter.shared.release()
                throw ArchiveError.cancelled
            }
            register(fetcher)
            let outcome = await fetcher.fetch(request)
            unregister(fetcher)
            await GlobalConnectionLimiter.shared.release()

            switch outcome {
            case .success(let bytes):
                pos += bytes
                if pos <= segEnd {
                    attempt += 1
                    idx += 1
                    if attempt >= DownloadConstants.maxTries {
                        throw ArchiveError.message("Connection closed early")
                    }
                    try await sleepBackoff(attempt: attempt, retryAfter: nil)
                } else {
                    attempt = 0
                }
            case .failure(let error, let written, let status, let retryAfter):
                pos += written
                if isCancelled || Task.isCancelled { throw ArchiveError.cancelled }
                if let archiveError = error as? ArchiveError, archiveError.isCancelled {
                    throw ArchiveError.cancelled
                }
                attempt += 1
                idx += 1
                if attempt >= DownloadConstants.maxTries { throw error }
                let hint = (status == 429 || status == 503) ? retryAfter : nil
                if status == 429 || status == 503 {
                    await GlobalBackoff.shared.trigger(seconds: hint ?? min(pow(2.0, Double(attempt)), 30.0))
                }
                try await sleepBackoff(attempt: attempt, retryAfter: hint)
            }
        }
        try? handle.synchronize()
    }

    private func sleepBackoff(attempt: Int, retryAfter: Double?) async throws {
        var delay = min(pow(2.0, Double(attempt)), 30.0) * Double.random(in: 0.85...1.15)
        if let retryAfter {
            delay = max(delay, min(retryAfter, 120.0))
        }
        do {
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        } catch {
            throw ArchiveError.cancelled
        }
    }
}

extension ArchiveError {
    var isCancelled: Bool {
        if case .cancelled = self { return true }
        return false
    }
}
