import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let defaultDir = "defaultSaveDir"
        static let connections = "defaultConnections"
        static let maxActive = "maxActiveDownloads"
    }

    var onMaxActiveDownloadsChanged: (() -> Void)?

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
    private var pollTimer: Timer?

    private let historyURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("ArchiveDL", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        historyURL = dir.appendingPathComponent("history.json")
        loadHistory()
        settings.onMaxActiveDownloadsChanged = { [weak self] in
            self?.scheduleNext()
        }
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
                              size: Int64, connections: Int, single: Bool) -> Transfer {
        Transfer(id: UUID(), name: name, sourceURL: sourceURL, identifier: identifier,
                 outputPath: outputPath, totalBytes: size, doneBytes: 0, state: .queued,
                 connections: max(1, min(64, connections)), singleConnection: single, phase: "Queued")
    }

    @discardableResult
    func addItemDownload(item: ArchiveItem, file: ArchiveFile, destination: String,
                         connections: Int, single: Bool = false) -> UUID {
        let dir = (destination as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let proposed = (dir as NSString).appendingPathComponent(file.baseName)
        let output = uniqueOutputPath(for: proposed)
        let url = LinkParser.downloadURL(identifier: item.identifier, file: file.name)
        let name = (output as NSString).lastPathComponent
        let transfer = makeTransfer(name: name, sourceURL: url, identifier: item.identifier,
                                    outputPath: output, size: file.size, connections: connections, single: single)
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
        var name = URL(string: normalized)?.lastPathComponent.removingPercentEncoding ?? ""
        if name.isEmpty || name == "/" { name = "download" }
        let proposed = (dir as NSString).appendingPathComponent(name)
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
                                    connections: transfer.connections, singleConnection: transfer.singleConnection)
        engines[id] = engine
        lastDone[id] = nil
        var updated = transfer
        updated.state = .downloading
        updated.errorMessage = nil
        updated.speed = 0
        updated.samples = []
        updated.phase = "Probing"
        updated.serverDescription = nil
        updated.completedAt = nil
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

    func remove(_ id: UUID) {
        engines[id]?.cancel()
        tasks[id]?.cancel()
        engines[id] = nil
        tasks[id] = nil
        lastDone[id] = nil
        transfers.removeAll { $0.id == id }
        if engines.isEmpty { stopTimer() }
        saveHistory()
        scheduleNext()
    }

    func clearHistory() {
        transfers.removeAll { $0.state == .completed }
        saveHistory()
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
            transfers[i] = t
        }
        cleanupTask(id)
        saveHistory()
        scheduleNext()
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
        if engines.isEmpty { stopTimer() }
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
                t.speed = t.speed == 0 ? instant : 0.5 * t.speed + 0.5 * instant
                t.samples.append(instant)
                if t.samples.count > 240 {
                    t.samples.removeFirst(t.samples.count - 240)
                }
            }
            lastDone[id] = stats.done
            transfers[i] = t
        }
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL),
              let decoded = try? JSONDecoder().decode([Transfer].self, from: data) else { return }
        transfers = decoded.map { original in
            var t = original
            t.samples = []
            t.speed = 0
            if t.state == .downloading || t.state == .queued {
                t.state = .paused
                t.phase = "Paused"
            }
            if t.state == .paused || t.state == .failed {
                t.doneBytes = max(t.doneBytes, partialBytes(for: t))
            }
            return t
        }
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
    }
}
