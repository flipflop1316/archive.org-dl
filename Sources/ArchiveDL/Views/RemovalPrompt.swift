import SwiftUI
import AppKit

@MainActor
enum RemovalPrompt {
    static func confirm(transfer: Transfer, manager: DownloadManager) {
        guard manager.hasPartialFiles(for: transfer.id) else {
            manager.remove(transfer.id)
            return
        }
        let size = manager.partialFilesSize(for: transfer.id)
        let alert = NSAlert()
        alert.messageText = "Remove “\(transfer.name)”?"
        alert.informativeText = "Partial download files (\(humanBytes(size))) are stored on disk. Delete them as well?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove and Delete Partial Files")
        alert.addButton(withTitle: "Remove and Keep Partial Files")
        alert.addButton(withTitle: "Cancel")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            manager.remove(transfer.id, deletePartialFiles: true)
        } else if response == .alertSecondButtonReturn {
            manager.remove(transfer.id, deletePartialFiles: false)
        }
    }
}
