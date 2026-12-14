import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var manager: DownloadManager

    var body: some View {
        Form {
            Section("Downloads") {
                HStack(spacing: 8) {
                    Text("Default save folder")
                        .frame(width: 190, alignment: .leading)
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

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Connections per download")
                            .frame(width: 190, alignment: .leading)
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
                            .frame(width: 190, alignment: .leading)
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

            Section("Archive.org limits") {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Global max connections")
                            .frame(width: 190, alignment: .leading)
                        TextField("", value: $settings.globalMaxConnections, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52)
                            .monospacedDigit()
                            .help("Hard cap on simultaneous connections across all active downloads (1–128).")
                        Stepper("", value: $settings.globalMaxConnections, in: 1...128)
                            .labelsHidden()
                            .help("Adjust the overall connection cap with the arrows.")
                    }
                    Text("Total connections shared by every running download. Lower is gentler on archive.org.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Speed limiter (MB/s)")
                            .frame(width: 190, alignment: .leading)
                        TextField("0", value: $settings.bandwidthLimitMBps, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64)
                            .monospacedDigit()
                            .help("Maximum combined download speed across all active downloads in MB/s. Set 0 for unlimited.")
                        Text("0 = unlimited")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Caps total download speed across all active downloads. Leave at 0 for full speed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Dock icon") {
                Picker("Show in Dock icon", selection: $settings.dockTileMode) {
                    ForEach(DockTileMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .help("Choose what appears at the top of the Dock icon while downloading. Percent is the default.")
                Text("Percent shows overall progress of active downloads as a number at the top of the icon. Speed shows combined download speed. Percent + Speed shows both.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Behavior") {
                Toggle("Resume active downloads when the app opens", isOn: $settings.autoResumeOnLaunch)
                    .help("Automatically requeue downloads that were active when you last quit.")
                Toggle("Notify when a download finishes", isOn: $settings.notifyOnFinish)
                    .help("Show a macOS notification when a file completes.")
                Toggle("Check for updates on launch", isOn: $settings.checkUpdatesOnLaunch)
                    .help("Ask GitHub for a newer release when ArchiveDL starts.")
                HStack {
                    Text("Version \(UpdateChecker.currentVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Check for Updates…") {
                        Task { await UpdateChecker.checkAndPresent(interactive: true) }
                    }
                    .help("Check GitHub for a newer version of ArchiveDL.")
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
        .frame(width: 640, height: 700)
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
