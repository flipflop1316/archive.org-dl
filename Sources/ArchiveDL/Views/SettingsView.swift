import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var manager: DownloadManager

    var body: some View {
        Form {
            Section("Downloads") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Default save folder")
                            .frame(width: 160, alignment: .leading)
                        Text(settings.defaultSaveDir)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help("New downloads start with this folder preselected.")
                        Button("Choose…") { chooseFolder() }
                            .help("Pick the default folder where downloaded files are saved.")
                        Button("Downloads") { setDownloadsFolder() }
                            .help("Use your macOS Downloads folder as the default.")
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Connections per download")
                            .frame(width: 180, alignment: .leading)
                        TextField("", value: $settings.defaultConnections, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52)
                            .monospacedDigit()
                            .help("Type the number of parallel connections per download (1–64).")
                        Stepper("", value: $settings.defaultConnections, in: 1...64)
                            .labelsHidden()
                            .help("Adjust connections per download with the arrows.")
                    }
                    Text("More connections download faster but put more load on archive.org.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Max active downloads at once")
                            .frame(width: 180, alignment: .leading)
                        TextField("", value: $settings.maxActiveDownloads, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52)
                            .monospacedDigit()
                            .help("Type how many downloads may run at the same time (1–8).")
                        Stepper("", value: $settings.maxActiveDownloads, in: 1...8)
                            .labelsHidden()
                            .help("Adjust max active downloads with the arrows.")
                    }
                    Text("Extra downloads wait in the queue. Lower values are gentler on archive.org.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("History") {
                HStack {
                    Button("Reveal history folder") {
                        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
                        NSWorkspace.shared.activateFileViewerSelecting([support.appendingPathComponent("ArchiveDL")])
                    }
                    .help("Show the folder containing your download history file.")
                    Spacer()
                    Button("Clear completed history") {
                        manager.clearHistory()
                    }
                    .help("Remove completed downloads from the list. Files on disk are kept.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 380)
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
