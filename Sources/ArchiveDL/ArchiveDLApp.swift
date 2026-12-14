import SwiftUI
import AppKit
import UniformTypeIdentifiers
import UserNotifications

extension Notification.Name {
    static let newDownloadRequested = Notification.Name("ArchiveDLNewDownloadRequested")
}

@main
struct ArchiveDLApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var manager = DownloadManager.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(manager)
                .environmentObject(manager.settings)
        }
        .defaultSize(width: 1000, height: 660)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Download") {
                    NotificationCenter.default.post(name: .newDownloadRequested, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Task { await UpdateChecker.checkAndPresent(interactive: true) }
                }
            }
            CommandMenu("Downloads") {
                Button("Pause All") { DownloadManager.shared.pauseAll() }
                Button("Resume All") { DownloadManager.shared.resumeAll() }
                Button("Retry Failed") { DownloadManager.shared.retryFailed() }
                Divider()
                Button("Clear Completed History") { DownloadManager.shared.clearHistory() }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(manager.settings)
                .environmentObject(manager)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in
            let settings = DownloadManager.shared.settings
            if settings.notifyOnFinish { Notifier.requestAuthorizationIfNeeded() }
            if settings.checkUpdatesOnLaunch {
                await UpdateChecker.checkAndPresent(interactive: false)
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let text: String?
            if url.isFileURL {
                text = DroppedLinkReader.readFile(url)
            } else if url.scheme?.lowercased() == "archivedl" {
                text = AppDelegate.linkFromCustomScheme(url)
            } else if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                text = url.absoluteString
            } else {
                text = nil
            }
            if let text {
                Task { @MainActor in
                    DownloadManager.shared.handleIncoming(text)
                }
            }
        }
    }

    static func linkFromCustomScheme(_ url: URL) -> String? {
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let value = comps.queryItems?.first(where: { $0.name == "url" || $0.name == "link" })?.value,
           !value.isEmpty {
            return value
        }
        let raw = url.absoluteString
        if let range = raw.range(of: "url=") {
            let rest = String(raw[range.upperBound...]).components(separatedBy: "&").first
            if let rest, let decoded = rest.removingPercentEncoding, !decoded.isEmpty {
                return decoded
            }
        }
        return nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.windows.first?.makeKeyAndOrderFront(nil)
        }
        return true
    }
}

enum DroppedLinkReader {
    static func read(from providers: [NSItemProvider]) async -> String? {
        for provider in providers {
            if let text = await readOne(provider) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func readOne(_ provider: NSItemProvider) async -> String? {
        if provider.canLoadObject(ofClass: NSURL.self) {
            let nsURL: NSURL? = await withCheckedContinuation { continuation in
                provider.loadObject(ofClass: NSURL.self) { object, _ in
                    continuation.resume(returning: object as? NSURL)
                }
            }
            if let url = nsURL as URL? {
                if url.isFileURL, let text = readFile(url) { return text }
                if !url.isFileURL { return url.absoluteString }
            }
        }
        if provider.canLoadObject(ofClass: NSString.self) {
            let nsString: NSString? = await withCheckedContinuation { continuation in
                provider.loadObject(ofClass: NSString.self) { object, _ in
                    continuation.resume(returning: object as? NSString)
                }
            }
            if let text = nsString as String?, !text.isEmpty { return text }
        }
        return nil
    }

    static func readFile(_ url: URL) -> String? {
        if url.pathExtension.lowercased() == "webloc" {
            if let data = try? Data(contentsOf: url),
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
               let link = plist["URL"] as? String {
                return link
            }
            return nil
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        if let first = lines.first(where: { !$0.isEmpty }) { return first }
        return nil
    }
}
