import SwiftUI
import AppKit

struct TransferDetailView: View {
    @EnvironmentObject private var manager: DownloadManager
    let transferID: UUID

    private var transfer: Transfer? {
        manager.transfers.first { $0.id == transferID }
    }

    var body: some View {
        if let transfer {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(transfer)
                    progressSection(transfer)
                    SpeedGraphView(samples: transfer.samples)
                    infoSection(transfer)
                    actions(transfer)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "tray")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Transfer not found")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func statusColor(_ state: TransferState) -> Color {
        switch state {
        case .queued: return Color(nsColor: .secondaryLabelColor)
        case .downloading: return .accentColor
        case .paused: return .orange
        case .failed: return .red
        case .completed: return .green
        }
    }

    private func header(_ transfer: Transfer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(transfer.name)
                    .font(.title2.bold())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                statusBadge(transfer)
            }
            if let identifier = transfer.identifier {
                Text(identifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func statusBadge(_ transfer: Transfer) -> some View {
        let label: String
        let icon: String
        switch transfer.state {
        case .queued: label = "Queued"; icon = "clock.fill"
        case .downloading: label = transfer.phase; icon = "arrow.down.circle.fill"
        case .paused: label = "Paused"; icon = "pause.circle.fill"
        case .failed: label = "Failed"; icon = "exclamationmark.triangle.fill"
        case .completed: label = "Completed"; icon = "checkmark.circle.fill"
        }
        return Label(label, systemImage: icon)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(statusColor(transfer.state).opacity(0.15), in: Capsule())
            .foregroundStyle(statusColor(transfer.state))
    }

    private func progressSection(_ transfer: Transfer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: transfer.progressFraction)
                .progressViewStyle(.linear)
                .tint(statusColor(transfer.state))
                .help("Overall download progress for this file.")
            HStack(spacing: 14) {
                Text(String(format: "%.1f%%", transfer.progressFraction * 100))
                    .font(.headline.monospacedDigit())
                Text("\(humanBytes(transfer.doneBytes)) of \(humanBytes(transfer.totalBytes))")
                    .foregroundStyle(.secondary)
                    .font(.callout.monospacedDigit())
                Spacer()
                if transfer.state == .downloading {
                    Text(humanRate(transfer.speed))
                        .font(.callout.monospacedDigit().weight(.medium))
                    if let eta = transfer.etaSeconds {
                        Text("ETA \(formatETA(eta))")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let error = transfer.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if transfer.state == .queued {
                let position = manager.queuePosition(of: transfer.id)
                Text(position == 1
                     ? "Next in queue — starts as soon as an active download slot opens."
                     : "Waiting in queue — \(manager.settings.maxActiveDownloads) download\(manager.settings.maxActiveDownloads == 1 ? "" : "s") can run at once.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if transfer.state == .paused {
                Text("Partial data is kept on disk. Press Resume to continue where it stopped.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if transfer.state == .completed, let completedAt = transfer.completedAt {
                Text("Finished \(completedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func infoSection(_ transfer: Transfer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            infoRow("Source", transfer.sourceURL)
            infoRow("Destination", transfer.outputPath)
            infoRow("Connections", transfer.singleConnection ? "1 (single connection)" : "\(transfer.connections)")
            if let server = transfer.serverDescription {
                infoRow("Server", server)
            }
            if transfer.state == .queued {
                let position = manager.queuePosition(of: transfer.id) ?? 1
                infoRow("Queue", "Position \(position) of \(manager.queuedCount) — max \(manager.settings.maxActiveDownloads) active at once")
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
                .lineLimit(3)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func actions(_ transfer: Transfer) -> some View {
        HStack(spacing: 10) {
            switch transfer.state {
            case .queued:
                Button {
                    manager.moveToTopOfQueue(transfer.id)
                } label: {
                    Label("Move to Top", systemImage: "arrow.up.to.line")
                }
                .buttonStyle(.borderedProminent)
                .disabled(manager.isFirstInQueue(transfer.id))
                .help("Move this download to the top of the queue so it starts next.")
                Button {
                    manager.pause(transfer.id)
                } label: {
                    Label("Remove from Queue", systemImage: "pause.fill")
                }
                .help("Take this download out of the queue. You can resume it later.")
            case .downloading:
                Button {
                    manager.pause(transfer.id)
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .help("Stop this download. Partial data is kept so you can resume later.")
            case .paused, .failed:
                Button {
                    manager.resume(transfer.id)
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .help("Continue downloading from the saved partial data.")
            case .completed:
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: transfer.outputPath)])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                .buttonStyle(.borderedProminent)
                .help("Show the saved file in Finder.")
            }
            Button(role: .destructive) {
                manager.remove(transfer.id)
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .help("Remove this entry from the list and stop it if running.")
            Spacer()
        }
    }

    private func formatETA(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total >= 3600 {
            return String(format: "%dh %02dm", total / 3600, (total % 3600) / 60)
        }
        if total >= 60 {
            return String(format: "%dm %02ds", total / 60, total % 60)
        }
        return "\(total)s"
    }
}
