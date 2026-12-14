import Foundation

actor GlobalConnectionLimiter {
    static let shared = GlobalConnectionLimiter()

    private var limit = DownloadConstants.defaultGlobalConnections
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func setLimit(_ newLimit: Int) {
        limit = max(1, min(256, newLimit))
        pump()
    }

    func currentLimit() -> Int { limit }

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        active = max(0, active - 1)
        pump()
    }

    private func pump() {
        while active < limit, !waiters.isEmpty {
            let next = waiters.removeFirst()
            active += 1
            next.resume()
        }
    }
}

actor GlobalBackoff {
    static let shared = GlobalBackoff()

    private var cooldownUntil = Date.distantPast

    func trigger(seconds: Double) {
        let candidate = Date().addingTimeInterval(max(0, seconds))
        if candidate > cooldownUntil { cooldownUntil = candidate }
    }

    func waitIfNeeded() async {
        let remaining = cooldownUntil.timeIntervalSinceNow
        guard remaining > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(min(remaining, 120) * 1_000_000_000))
    }
}

final class BandwidthLimiter: @unchecked Sendable {
    static let shared = BandwidthLimiter()
    private let lock = NSLock()
    private var bytesPerSecond: Double = 0
    private var nextAvailable: Double = 0

    init() {}

    func setLimit(bytesPerSecond: Double) {
        lock.lock()
        let value = max(0, bytesPerSecond)
        if value != self.bytesPerSecond {
            nextAvailable = CFAbsoluteTimeGetCurrent()
        }
        self.bytesPerSecond = value
        lock.unlock()
    }

    var limit: Double {
        lock.lock()
        defer { lock.unlock() }
        return bytesPerSecond
    }

    func throttle(_ bytes: Int64) {
        guard bytes > 0 else { return }
        var wait: TimeInterval = 0
        lock.lock()
        let rate = bytesPerSecond
        if rate > 0 {
            let now = CFAbsoluteTimeGetCurrent()
            let start = max(now, nextAvailable)
            let duration = Double(bytes) / rate
            nextAvailable = start + duration
            wait = nextAvailable - now
        }
        lock.unlock()
        if wait > 0 {
            Thread.sleep(forTimeInterval: wait)
        }
    }
}
