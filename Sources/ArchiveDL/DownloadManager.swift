import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let defaultDir = "defaultSaveDir"
        static let connections = "defaultConnections"
        static let maxActive = "maxActiveDownloads"
        static let globalConnections = "globalMaxConnections"
        static let bandwidthLimit = "bandwidthLimitMBps"
        static let dockTileMode = "dockTileMode"
        static let autoResume = "autoResumeOnLaunch"
        static let notifyOnFinish = "notifyOnFinish"
        static let checkUpdates = "checkUpdatesOnLaunch"
    }

    var onMaxActiveDownloadsChanged: (() -> Void)?
    var onGlobalConnectionsChanged: (() -> Void)?
    var onBandwidthLimitChanged: (() -> Void)?
    var onDockTileModeChanged: (() -> Void)?

    @Published var defaultSaveDir: String {
        didSet { UserDefaults.standard.set(defaultSaveDir, forKey: Keys.defaultDir) }
    }

    @Published var defaultConnections: Int {
        didSet {
            let clamped = max(1, min(64, defaultConnections))
            if clamped != defaultConnections {
                defaultConnections = clamped
                return
            }
            UserDefaults.standard.set(defaultConnections, forKey: Keys.connections)
        }
    }

    @Published var maxActiveDownloads: Int {
        didSet {
            let clamped = max(1, min(8, maxActiveDownloads))
            if clamped != maxActiveDownloads {
                maxActiveDownloads = clamped
                return
            }
            UserDefaults.standard.set(maxActiveDownloads, forKey: Keys.maxActive)
            onMaxActiveDownloadsChanged?()
        }
    }

    @Published var globalMaxConnections: Int {
        didSet {
            let clamped = max(1, min(128, globalMaxConnections))
            if clamped != globalMaxConnections {
                globalMaxConnections = clamped
                return
            }
            UserDefaults.standard.set(globalMaxConnections, forKey: Keys.globalConnections)
            onGlobalConnectionsChanged?()
        }
    }

    @Published var bandwidthLimitMBps: Double {
        didSet {
            let clamped = max(0, min(1000, bandwidthLimitMBps))
            if clamped != bandwidthLimitMBps {
                bandwidthLimitMBps = clamped
                return
            }
            UserDefaults.standard.set(bandwidthLimitMBps, forKey: Keys.bandwidthLimit)
            onBandwidthLimitChanged?()
        }
    }

    @Published var dockTileMode: DockTileMode {
        didSet {
            UserDefaults.standard.set(dockTileMode.rawValue, forKey: Keys.dockTileMode)
            onDockTileModeChanged?()
        }
    }

    @Published var autoResumeOnLaunch: Bool {
        didSet { UserDefaults.standard.set(autoResumeOnLaunch, forKey: Keys.autoResume) }
    }

    @Published var notifyOnFinish: Bool {
        didSet { UserDefaults.standard.set(notifyOnFinish, forKey: Keys.notifyOnFinish) }
    }

    @Published var checkUpdatesOnLaunch: Bool {
        didSet { UserDefaults.standard.set(checkUpdatesOnLaunch, forKey: Keys.checkUpdates) }
    }

    init() {
        let defaults = UserDefaults.standard
        var dir = defaults.string(forKey: Keys.defaultDir)
        if let d = dir, !FileManager.default.fileExists(atPath: d) {
            dir = nil
        }
        if dir == nil {
            dir = AppSettings.legacyDefaultDir()
        }
        if dir == nil || !FileManager.default.fileExists(atPath: dir ?? "") {
            dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
                ?? NSHomeDirectory()
        }
        self.defaultSaveDir = dir ?? NSHomeDirectory()
        let savedConnections = defaults.integer(forKey: Keys.connections)
        self.defaultConnections = savedConnections > 0 ? max(1, min(64, savedConnections)) : DownloadConstants.defaultConnections
        let savedMaxActive = defaults.integer(forKey: Keys.maxActive)
        self.maxActiveDownloads = savedMaxActive > 0 ? max(1, min(8, savedMaxActive)) : DownloadConstants.defaultMaxActiveDownloads
        let savedGlobal = defaults.integer(forKey: Keys.globalConnections)
        self.globalMaxConnections = savedGlobal > 0 ? max(1, min(128, savedGlobal)) : DownloadConstants.defaultGlobalConnections
        let savedBandwidth = defaults.object(forKey: Keys.bandwidthLimit) as? NSNumber
        self.bandwidthLimitMBps = savedBandwidth.map { max(0, min(1000, $0.doubleValue)) } ?? DownloadConstants.defaultBandwidthLimitMBps
        let savedDockMode = defaults.string(forKey: Keys.dockTileMode).flatMap(DockTileMode.init(rawValue:))
        self.dockTileMode = savedDockMode ?? .progress
        if defaults.object(forKey: Keys.autoResume) == nil {
            self.autoResumeOnLaunch = true
        } else {
            self.autoResumeOnLaunch = defaults.bool(forKey: Keys.autoResume)
        }
        if defaults.object(forKey: Keys.notifyOnFinish) == nil {
            self.notifyOnFinish = true
        } else {
            self.notifyOnFinish = defaults.bool(forKey: Keys.notifyOnFinish)
        }
        if defaults.object(forKey: Keys.checkUpdates) == nil {
            self.checkUpdatesOnLaunch = true
        } else {
            self.checkUpdatesOnLaunch = defaults.bool(forKey: Keys.checkUpdates)
        }
    }

    private static func legacyDefaultDir() -> String? {
        let candidates = [
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("settings.json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("settings.json"),
        ]
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let raw = obj["default_dir"] as? String else { continue }
            let expanded = (raw as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) { return expanded }
        }
        return nil
    }
}

struct IncomingLink: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    let settings = AppSettings()
    @Published var transfers: [Transfer] = []
    @Published var incomingLink: IncomingLink?

    private var engines: [UUID: DownloadEngine] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var lastDone: [UUID: Int64] = [:]
    private var speedAveragers: [UUID: SpeedAverager] = [:]
    private var pollTimer: Timer?
    private let dockTile = DockTileController()
    private var activityToken: NSObjectProtocol?

    private let historyURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("ArchiveDL", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        historyURL = dir.appendingPathComponent("history.json")
        let activeIDs = loadHistory()
        settings.onMaxActiveDownloadsChanged = { [weak self] in
            self?.scheduleNext()
        }
        settings.onGlobalConnectionsChanged = { [weak self] in
            guard let self else { return }
            let limit = self.settings.globalMaxConnections
            Task { await GlobalConnectionLimiter.shared.setLimit(limit) }
        }
        settings.onBandwidthLimitChanged = { [weak self] in
            guard let self else { return }
            BandwidthLimiter.shared.setLimit(bytesPerSecond: self.settings.bandwidthLimitMBps * 1_000_000)
        }
        settings.onDockTileModeChanged = { [weak self] in
            self?.updateDockTile()
        }
        let limit = settings.globalMaxConnections
        Task { await GlobalConnectionLimiter.shared.setLimit(limit) }
        BandwidthLimiter.shared.setLimit(bytesPerSecond: settings.bandwidthLimitMBps * 1_000_000)
        if settings.autoResumeOnLaunch, !activeIDs.isEmpty {
            for idx in transfers.indices where activeIDs.contains(transfers[idx].id) {
                transfers[idx].state = .queued
                transfers[idx].phase = "Queued"
            }
            scheduleNext()
        }
        updateDockTile()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.persistBeforeTermination() }
        }
    }

    private func index(of id: UUID) -> Int? {
        transfers.firstIndex { $0.id == id }
    }

    private func uniqueOutputPath(for proposed: String) -> String {
        let dir = (proposed as NSString).deletingLastPathComponent
        let filename = (proposed as NSString).lastPathComponent
        let ext = (filename as NSString).pathExtension
        let stem = (filename as NSString).deletingPathExtension
        var candidate = proposed
        var n = 2
        while transfers.contains(where: { $0.outputPath == candidate && $0.state != .completed }) {
            let name = ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)"
            candidate = (dir as NSString).appendingPathComponent(name)
            n += 1
        }
        return candidate
    }

    private func makeTransfer(name: String, sourceURL: String, identifier: String?, outputPath: String,
                              size: Int64, connections: Int, single: Bool, expectedMD5: String? = nil) -> Transfer {
        Transfer(id: UUID(), name: name, sourceURL: sourceURL, identifier: identifier,
                 outputPath: outputPath, totalBytes: size, doneBytes: 0, state: .queued,
                 connections: max(1, min(64, connections)), singleConnection: single,
                 expectedMD5: expectedMD5, phase: "Queued")
    }

    @discardableResult
    func addItemDownload(item: ArchiveItem, file: ArchiveFile, destination: String,
                         connections: Int, single: Bool = false) -> UUID {
        let dir = (destination as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let filename = PathSafety.sanitizedFilename(file.baseName, fallback: "download")
        let proposed = PathSafety.safeOutputPath(directory: dir, filename: filename)
        let output = uniqueOutputPath(for: proposed)
        let url = LinkParser.downloadURL(identifier: item.identifier, file: file.name)
        let name = (output as NSString).lastPathComponent
        let transfer = makeTransfer(name: name, sourceURL: url, identifier: item.identifier,
                                    outputPath: output, size: file.size, connections: connections, single: single,
                                    expectedMD5: file.md5)
        transfers.append(transfer)
        saveHistory()
        scheduleNext()
        return transfer.id
    }

    @discardableResult
    func addDirectDownload(urlString: String, destination: String, connections: Int, single: Bool = false) -> UUID? {
        guard let normalized = LinkParser.normalizedURL(from: urlString) else { return nil }
        let dir = (destination as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let name = LinkParser.filenameFromURL(normalized, fallback: "download")
        let proposed = PathSafety.safeOutputPath(directory: dir, filename: name)
        let output = uniqueOutputPath(for: proposed)
        let finalName = (output as NSString).lastPathComponent
        let identifier = LinkParser.identifier(from: normalized)
        let transfer = makeTransfer(name: finalName, sourceURL: normalized, identifier: identifier,
                                    outputPath: output, size: 0, connections: connections, single: single)
        transfers.append(transfer)
        saveHistory()
        scheduleNext()
        return transfer.id
    }

    func handleIncoming(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        incomingLink = IncomingLink(text: trimmed)
    }

    func scheduleNext() {
        let maxActive = max(1, min(8, settings.maxActiveDownloads))
        while engines.count < maxActive {
            guard let next = QueueOrder.nextQueued(in: transfers),
                  tasks[next] == nil else { break }
            begin(next)
        }
    }

    func moveToTopOfQueue(_ id: UUID) {
        guard let i = index(of: id), transfers[i].state == .queued else { return }
        transfers = QueueOrder.movingToTop(transfers, id: id)
        saveHistory()
        scheduleNext()
    }

    func isFirstInQueue(_ id: UUID) -> Bool {
        QueueOrder.nextQueued(in: transfers) == id
    }

    func queuePosition(of id: UUID) -> Int? {
        let queuedIDs = transfers.filter { $0.state == .queued }.map(\.id)
        guard let idx = queuedIDs.firstIndex(of: id) else { return nil }
        return idx + 1
    }

    var queuedCount: Int {
        transfers.filter { $0.state == .queued }.count
    }

    private func begin(_ id: UUID) {
        guard tasks[id] == nil, let i = index(of: id) else { return }
        let transfer = transfers[i]
        guard transfer.state == .queued || transfer.state == .paused || transfer.state == .failed else { return }
        let engine = DownloadEngine(sourceURL: transfer.sourceURL, outputPath: transfer.outputPath,
                                    connections: transfer.connections, singleConnection: transfer.singleConnection,
                                    expectedMD5: transfer.expectedMD5)
        engines[id] = engine
        lastDone[id] = nil
        speedAveragers[id] = SpeedAverager(windowSize: 16)
        var updated = transfer
        updated.state = .downloading
        updated.errorMessage = nil
        updated.speed = 0
        updated.samples = []
        updated.phase = "Probing"
        updated.serverDescription = nil
        updated.completedAt = nil
        updated.checksumVerified = nil
        transfers[i] = updated

        tasks[id] = Task.detached(priority: .utility) { [engine] in
            do {
                let result = try await engine.run()
                await MainActor.run { self.didFinish(id, result: result) }
            } catch {
                await MainActor.run { self.didStop(id, error: error, engine: engine) }
            }
        }
        ensureTimer()
        beginActivityIfNeeded()
        updateDockTile()
    }

    func pause(_ id: UUID) {
        if engines[id] != nil {
            engines[id]?.cancel()
        } else if let i = index(of: id), transfers[i].state == .queued {
            var t = transfers[i]
            t.state = .paused
            t.phase = "Paused"
            transfers[i] = t
            saveHistory()
        }
    }

    func resume(_ id: UUID) {
        guard let i = index(of: id) else { return }
        if transfers[i].state == .paused || transfers[i].state == .failed {
            var t = transfers.remove(at: i)
            t.state = .queued
            t.phase = "Queued"
            t.errorMessage = nil
            t.speed = 0
            transfers.insert(t, at: 0)
            saveHistory()
            scheduleNext()
        }
    }

    func remove(_ id: UUID, deletePartialFiles: Bool = false) {
        if let i = index(of: id), deletePartialFiles {
            PartialFiles.delete(for: transfers[i].outputPath)
        }
        engines[id]?.cancel()
        tasks[id]?.cancel()
        engines[id] = nil
        tasks[id] = nil
        lastDone[id] = nil
        speedAveragers[id] = nil
        transfers.removeAll { $0.id == id }
        if engines.isEmpty { stopTimer(); endActivityIfNeeded() }
        saveHistory()
        scheduleNext()
        updateDockTile()
    }

    func hasPartialFiles(for id: UUID) -> Bool {
        guard let i = index(of: id) else { return false }
        return PartialFiles.exists(for: transfers[i].outputPath)
    }

    func partialFilesSize(for id: UUID) -> Int64 {
        guard let i = index(of: id) else { return 0 }
        return PartialFiles.totalSize(for: transfers[i].outputPath)
    }

    func clearHistory() {
        transfers.removeAll { $0.state == .completed }
        saveHistory()
    }

    func pauseAll() {
        for t in transfers where t.state == .downloading || t.state == .queued {
            pause(t.id)
        }
    }

    func resumeAll() {
        let resumable = transfers.filter { $0.state == .paused || $0.state == .failed }
        guard !resumable.isEmpty else { return }
        let resumed = resumable.map { t -> Transfer in
            var c = t
            c.state = .queued
            c.phase = "Queued"
            c.errorMessage = nil
            c.speed = 0
            return c
        }
        let rest = transfers.filter { !($0.state == .paused || $0.state == .failed) }
        transfers = resumed + rest
        saveHistory()
        scheduleNext()
    }

    func retryFailed() {
        let failed = transfers.filter { $0.state == .failed }
        guard !failed.isEmpty else { return }
        let retried = failed.map { t -> Transfer in
            var c = t
            c.state = .queued
            c.phase = "Queued"
            c.errorMessage = nil
            c.speed = 0
            return c
        }
        let rest = transfers.filter { $0.state != .failed }
        transfers = retried + rest
        saveHistory()
        scheduleNext()
    }

    var hasActiveDownloads: Bool {
        transfers.contains { $0.state == .downloading }
    }

    private func didFinish(_ id: UUID, result: TransferResult) {
        if let i = index(of: id) {
            var t = transfers[i]
            t.state = .completed
            t.totalBytes = result.size
            t.doneBytes = result.size
            t.completedAt = Date()
            t.phase = "Done"
            t.speed = 0
            t.errorMessage = nil
            t.checksumVerified = result.checksumVerified
            transfers[i] = t
            if settings.notifyOnFinish {
                Notifier.downloadCompleted(name: t.name, destination: t.outputPath)
            }
        }
        cleanupTask(id)
        saveHistory()
        scheduleNext()
        updateDockTile()
        NSApp.requestUserAttention(.informationalRequest)
    }

    private func didStop(_ id: UUID, error: Error, engine: DownloadEngine) {
        let stats = engine.snapshot()
        let wasCancelled = engine.isCancelled || Task.isCancelled ||
            ((error as? ArchiveError)?.isCancelled ?? false)
        if let i = index(of: id) {
            var t = transfers[i]
            t.doneBytes = max(t.doneBytes, stats.done)
            t.totalBytes = max(t.totalBytes, stats.total)
            t.speed = 0
            if wasCancelled {
                t.state = .paused
                t.phase = "Paused"
                t.errorMessage = nil
            } else {
                t.state = .failed
                t.phase = "Failed"
                t.errorMessage = error.localizedDescription
            }
            transfers[i] = t
        }
        cleanupTask(id)
        saveHistory()
        scheduleNext()
    }

    private func cleanupTask(_ id: UUID) {
        engines[id] = nil
        tasks[id] = nil
        lastDone[id] = nil
        speedAveragers[id] = nil
        if engines.isEmpty {
            stopTimer()
            endActivityIfNeeded()
        }
        updateDockTile()
    }

    private func beginActivityIfNeeded() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "Downloading files from archive.org")
    }

    private func endActivityIfNeeded() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    private func updateDockTile() {
        let active = transfers.filter { $0.state == .downloading }
        let total = active.reduce(Int64(0)) { $0 + $1.totalBytes }
        let done = active.reduce(Int64(0)) { $0 + $1.doneBytes }
        let speed = active.reduce(0.0) { $0 + $1.speed }
        let progress = total > 0 ? Double(done) / Double(total) : 0
        dockTile.update(mode: settings.dockTileMode, progress: progress, speed: speed,
                        hasActive: !active.isEmpty)
    }

    private func ensureTimer() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopTimer() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func poll() {
        for id in Array(engines.keys) {
            guard let engine = engines[id], let i = index(of: id) else { continue }
            let stats = engine.snapshot()
            var t = transfers[i]
            if stats.total > 0 { t.totalBytes = stats.total }
            t.doneBytes = max(t.doneBytes, stats.done)
            if let server = stats.server { t.serverDescription = server }
            if !stats.phase.isEmpty { t.phase = stats.phase }
            if let previous = lastDone[id] {
                let instant = max(0, Double(stats.done - previous)) / 0.25
                var averager = speedAveragers[id] ?? SpeedAverager(windowSize: 16)
                let smoothed = averager.add(instant)
                speedAveragers[id] = averager
                t.speed = smoothed
                t.samples.append(smoothed)
                if t.samples.count > 240 {
                    t.samples.removeFirst(t.samples.count - 240)
                }
            }
            lastDone[id] = stats.done
            transfers[i] = t
        }
        updateDockTile()
    }

    private func loadHistory() -> [UUID] {
        guard let data = try? Data(contentsOf: historyURL),
              let decoded = try? JSONDecoder().decode([Transfer].self, from: data) else { return [] }
        var activeIDs: [UUID] = []
        transfers = decoded.map { original in
            var t = original
            t.samples = []
            t.speed = 0
            if t.state == .downloading || t.state == .queued {
                activeIDs.append(t.id)
                t.state = .paused
                t.phase = "Paused"
            }
            if t.state == .paused || t.state == .failed {
                t.doneBytes = max(t.doneBytes, partialBytes(for: t))
            }
            return t
        }
        return activeIDs
    }

    private func partialBytes(for transfer: Transfer) -> Int64 {
        if let total = Optional(transfer.totalBytes), total > 0,
           let existing = fileSize(atPath: transfer.outputPath), existing == total {
            return total
        }
        let ctrlURL = URL(fileURLWithPath: DownloadPlanner.controlPath(for: transfer.outputPath))
        guard let data = try? Data(contentsOf: ctrlURL),
              let state = try? JSONDecoder().decode(ResumeState.self, from: data) else {
            return transfer.doneBytes
        }
        let chunks = DownloadPlanner.planChunks(size: state.size)
        var sum: Int64 = 0
        for (i, range) in chunks.enumerated() {
            let part = DownloadPlanner.partPath(for: transfer.outputPath, index: i)
            if let s = fileSize(atPath: part) { sum += min(s, range.length) }
        }
        return sum
    }

    private func saveHistory() {
        let snapshot = transfers.map { t -> Transfer in
            var c = t
            c.samples = []
            c.speed = 0
            if c.state == .downloading || c.state == .queued {
                c.state = .paused
                c.phase = "Paused"
            }
            return c
        }
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: historyURL, options: .atomic)
        }
    }

    private func persistBeforeTermination() {
        for (id, engine) in engines {
            let stats = engine.snapshot()
            engine.cancel()
            if let i = index(of: id) {
                var t = transfers[i]
                t.doneBytes = max(t.doneBytes, stats.done)
                t.totalBytes = max(t.totalBytes, stats.total)
                t.state = .paused
                t.phase = "Paused"
                t.speed = 0
                transfers[i] = t
            }
        }
        saveHistory()
        endActivityIfNeeded()
    }
}
