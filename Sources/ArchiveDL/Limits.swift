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
