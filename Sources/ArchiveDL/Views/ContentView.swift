import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var manager: DownloadManager
    @State private var selection: UUID?
    @State private var newLinkText = ""
    @State private var autoFetch = false
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView {
            TransferSidebar(selection: $selection)
                .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 380)
        } detail: {
            ZStack {
                if let id = selection, manager.transfers.contains(where: { $0.id == id }) {
                    TransferDetailView(transferID: id)
                } else {
                    NewDownloadView(linkText: $newLinkText, autoFetch: $autoFetch)
                }
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                        .background(Color.accentColor.opacity(0.08).clipShape(RoundedRectangle(cornerRadius: 12)))
                        .overlay {
                            Label("Drop an archive.org link or .webloc file", systemImage: "arrow.down.doc")
                                .font(.headline)
                                .padding(12)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .frame(minWidth: 620, minHeight: 480)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    selection = nil
                } label: {
                    Label("New Download", systemImage: "plus")
                }
                .help("Add a new archive.org download")
            }
        }
        .onChange(of: manager.incomingLink?.id) { _ in
            if let link = manager.incomingLink {
                selection = nil
                newLinkText = link.text
                autoFetch = true
                manager.incomingLink = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .newDownloadRequested)) { _ in
            selection = nil
        }
        .onDrop(of: [.url, .fileURL, .plainText, .utf8PlainText], isTargeted: $isDropTargeted) { providers in
            Task {
                if let text = await DroppedLinkReader.read(from: providers) {
                    manager.handleIncoming(text)
                }
            }
            return true
        }
    }
}
