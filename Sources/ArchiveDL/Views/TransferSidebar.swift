import SwiftUI
import AppKit

struct TransferSidebar: View {
    @EnvironmentObject private var manager: DownloadManager
    @Binding var selection: UUID?

    private var downloading: [Transfer] {
        manager.transfers.filter { $0.state == .downloading }
    }

    private var queued: [Transfer] {
        manager.transfers.filter { $0.state == .queued }
    }

    private var pausedOrFailed: [Transfer] {
        manager.transfers.filter { $0.state == .paused || $0.state == .failed }
    }

    private var history: [Transfer] {
        manager.transfers
            .filter { $0.state == .completed }
            .sorted { ($0.completedAt ?? $0.addedAt) > ($1.completedAt ?? $1.addedAt) }
    }

    var body: some View {
        List(selection: $selection) {
            if manager.transfers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("No downloads yet")
                        .foregroundStyle(.secondary)
                    Text("Paste an archive.org link to get started.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .listRowSeparator(.hidden)
            }
            if !downloading.isEmpty {
                Section("Downloading") {
                    ForEach(downloading) { transfer in
                        TransferRow(transfer: transfer)
                            .tag(transfer.id)
                            .contextMenu { contextMenu(for: transfer) }
                    }
                }
            }
            if !queued.isEmpty {
                Section("Queue") {
                    ForEach(Array(queued.enumerated()), id: \.element.id) { index, transfer in
                        TransferRow(transfer: transfer, queuePosition: index + 1)
                            .tag(transfer.id)
                            .contextMenu { contextMenu(for: transfer) }
                    }
                }
            }
            if !pausedOrFailed.isEmpty {
                Section("Paused & Failed") {
                    ForEach(pausedOrFailed) { transfer in
                        TransferRow(transfer: transfer)
                            .tag(transfer.id)
                            .contextMenu { contextMenu(for: transfer) }
                    }
                }
            }
            if !history.isEmpty {
                Section("History") {
                    ForEach(history) { transfer in
                        TransferRow(transfer: transfer)
                            .tag(transfer.id)
                            .contextMenu { contextMenu(for: transfer) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                Text(manager.queuedCount > 0
                     ? "\(manager.queuedCount) queued · \(manager.transfers.count) total"
                     : "\(manager.transfers.count) total")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu("Actions") {
                    Button("Pause All") { manager.pauseAll() }
                        .disabled(!manager.transfers.contains { $0.state == .downloading || $0.state == .queued })
                    Button("Resume All") { manager.resumeAll() }
                        .disabled(!manager.transfers.contains { $0.state == .paused || $0.state == .failed })
                    Button("Retry Failed") { manager.retryFailed() }
                        .disabled(!manager.transfers.contains { $0.state == .failed })
                    Divider()
                    Button("Clear Completed History") { manager.clearHistory() }
                        .disabled(history.isEmpty)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Bulk actions for downloads and history.")
                Button("Clear History") {
                    manager.clearHistory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(history.isEmpty)
                .help("Remove completed downloads from the list. Files on disk are kept.")
                .accessibilityLabel("Clear History")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    @ViewBuilder
    private func contextMenu(for transfer: Transfer) -> some View {
        switch transfer.state {
        case .queued:
            Button("Move to Top of Queue") { manager.moveToTopOfQueue(transfer.id) }
                .disabled(manager.isFirstInQueue(transfer.id))
            Button("Remove from Queue") { manager.pause(transfer.id) }
        case .downloading:
            Button("Pause") { manager.pause(transfer.id) }
        case .paused, .failed:
            Button("Resume") { manager.resume(transfer.id) }
        case .completed:
            Button("Open") {
                NSWorkspace.shared.open(URL(fileURLWithPath: transfer.outputPath))
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: transfer.outputPath)])
            }
        }
        Divider()
        Button("Remove", role: .destructive) { RemovalPrompt.confirm(transfer: transfer, manager: manager) }
    }
}

struct TransferRow: View {
    let transfer: Transfer
    var queuePosition: Int? = nil

    private var iconName: String {
        switch transfer.state {
        case .queued: return "clock.fill"
        case .downloading: return "arrow.down.circle.fill"
        case .paused: return "pause.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .completed: return "checkmark.circle.fill"
        }
    }

    private var iconColor: Color {
        switch transfer.state {
        case .queued: return .secondary
        case .downloading: return .accentColor
        case .paused: return .orange
        case .failed: return .red
        case .completed: return .green
        }
    }

    private var subtitle: String {
        switch transfer.state {
        case .queued:
            if let queuePosition {
                return queuePosition == 1 ? "Next in queue" : "Queue position \(queuePosition)"
            }
            return "Queued"
        case .downloading:
            let pct = String(format: "%.1f%%", transfer.progressFraction * 100)
            return "\(pct)  \(humanRate(transfer.speed))"
        case .paused:
            return "Paused at \(String(format: "%.1f%%", transfer.progressFraction * 100))"
        case .failed:
            return "Failed"
        case .completed:
            return humanBytes(transfer.totalBytes)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .foregroundStyle(iconColor)
                .font(.title3)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(transfer.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if transfer.state == .downloading {
                    ProgressView(value: transfer.progressFraction)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
        .help(helpText)
    }

    private var helpText: String {
        switch transfer.state {
        case .queued: return "Waiting in the queue. Right-click to move it to the top."
        case .downloading: return "Active download. Click for details and controls."
        case .paused: return "Paused. Partial data is kept for resume. Click for details."
        case .failed: return "Download failed. Click to see the error and retry."
        case .completed: return "Completed. Click to reveal the file."
        }
    }
}
