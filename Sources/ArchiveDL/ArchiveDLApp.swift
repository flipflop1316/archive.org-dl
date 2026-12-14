import SwiftUI
import AppKit
import UniformTypeIdentifiers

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
        }

        Settings {
            SettingsView()
                .environmentObject(manager.settings)
                .environmentObject(manager)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let text: String?
            if url.isFileURL {
                text = DroppedLinkReader.readFile(url)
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
