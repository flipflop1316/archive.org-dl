import Foundation
import AppKit

struct UpdateInfo: Sendable {
    let version: String
    let releaseURL: URL
    let notes: String?
}

enum UpdateChecker {
    static let repository = "flipflop1316/archive.org-dl"

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 }
        let b = current.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func checkForUpdate() async -> UpdateInfo? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("ArchiveDL/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let html = json["html_url"] as? String,
                  let releaseURL = URL(string: html) else { return nil }
            guard isNewer(tag, than: currentVersion) else { return nil }
            return UpdateInfo(version: tag, releaseURL: releaseURL, notes: json["body"] as? String)
        } catch {
            return nil
        }
    }

    @MainActor
    static func present(_ info: UpdateInfo) {
        let alert = NSAlert()
        alert.messageText = "ArchiveDL \(info.version) is available"
        alert.informativeText = "You are running \(currentVersion). Would you like to open the release page?"
        alert.addButton(withTitle: "Open Release")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(info.releaseURL)
        }
    }

    @MainActor
    static func checkAndPresent(interactive: Bool) async {
        let info = await checkForUpdate()
        if let info {
            present(info)
        } else if interactive {
            let alert = NSAlert()
            alert.messageText = "You're up to date"
            alert.informativeText = "ArchiveDL \(currentVersion) is the latest version."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        } else if interactive {
            return
        }
    }
}
