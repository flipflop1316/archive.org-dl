import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var manager: DownloadManager

    var body: some View {
        Form {
            Section("Downloads") {
                HStack(spacing: 8) {
                    Text(settings.defaultSaveDir)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Choose…") { chooseFolder() }
                    Button("Downloads") { setDownloadsFolder() }
                }
                Stepper(value: $settings.defaultConnections, in: 1...64) {
                    Text("Default connections: \(settings.defaultConnections)")
                        .monospacedDigit()
                }
            }
            Section("History") {
                HStack {
                    Button("Reveal history folder") {
                        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
                        NSWorkspace.shared.activateFileViewerSelecting([support.appendingPathComponent("ArchiveDL")])
                    }
                    Spacer()
                    Button("Clear completed history") {
                        manager.clearHistory()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 280)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: settings.defaultSaveDir)
        if panel.runModal() == .OK, let url = panel.url {
            settings.defaultSaveDir = url.path
        }
    }

    private func setDownloadsFolder() {
        if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            settings.defaultSaveDir = downloads.path
        }
    }
}
