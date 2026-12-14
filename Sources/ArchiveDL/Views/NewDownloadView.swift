import SwiftUI
import AppKit

struct NewDownloadView: View {
    @EnvironmentObject private var manager: DownloadManager
    @EnvironmentObject private var settings: AppSettings
    @Binding var linkText: String
    @Binding var autoFetch: Bool

    @State private var item: ArchiveItem?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var directFallbackURL: String?
    @State private var selectedFiles: Set<String> = []
    @State private var searchText = ""
    @State private var selectedCategory: FileCategory?
    @State private var sortOption: FileSort = .nameAscending
    @State private var imageDimensions: [String: String] = [:]
    @State private var destinationDir = ""
    @State private var connections = DownloadConstants.defaultConnections
    @State private var singleConnection = false
    @State private var addedMessage: String?
    @State private var didInit = false

    private var categoryCounts: [FileCategory: Int] {
        guard let item else { return [:] }
        var counts: [FileCategory: Int] = [:]
        for file in item.files {
            counts[file.category, default: 0] += 1
        }
        return counts
    }

    private var availableCategories: [FileCategory] {
        FileCategory.allCases.filter { (categoryCounts[$0] ?? 0) > 0 }
    }

    private var filteredFiles: [ArchiveFile] {
        guard let item else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = item.files.filter { file in
            (query.isEmpty || file.name.localizedCaseInsensitiveContains(query)) &&
            (selectedCategory == nil || file.category == selectedCategory)
        }
        return sortFiles(filtered)
    }

    private func sortFiles(_ files: [ArchiveFile]) -> [ArchiveFile] {
        files.sorted { a, b in
            switch sortOption {
            case .nameAscending:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .nameDescending:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedDescending
            case .sizeDescending:
                return a.size != b.size ? a.size > b.size : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .sizeAscending:
                return a.size != b.size ? a.size < b.size : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
    }

    private var selectedTotalBytes: Int64 {
        guard let item else { return 0 }
        return item.files.filter { selectedFiles.contains($0.name) }.reduce(0) { $0 + $1.size }
    }

    private var groupedFiles: [FileGroup] {
        let files = filteredFiles
        return FileCategory.allCases.compactMap { category in
            let matching = files.filter { $0.category == category }
            return matching.isEmpty ? nil : FileGroup(category: category, files: matching)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                linkEntry
                if isLoading { loadingIndicator }
                if let errorMessage { errorView(errorMessage) }
                if let item { itemSection(item) }
                destinationSection
                if itemSectionVisible { downloadButton }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            if !didInit {
                didInit = true
                destinationDir = settings.defaultSaveDir
                connections = settings.defaultConnections
            }
        }
        .task(id: autoFetch) {
            if autoFetch {
                autoFetch = false
                await fetch()
            }
        }
        .onChange(of: connections) { newValue in
            let clamped = max(1, min(64, newValue))
            if clamped != newValue { connections = clamped }
        }
    }

    private var itemSectionVisible: Bool { item != nil }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("New Download")
                .font(.title2.bold())
            Text("Download files from archive.org using parallel connections.")
                .foregroundStyle(.secondary)
        }
    }

    private var linkEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Link or identifier")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField("https://archive.org/details/… or identifier", text: $linkText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await fetch() } }
                    .help("Paste an archive.org item link, file link, or identifier.")
                Button {
                    Task { await fetch() }
                } label: {
                    if isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Fetch")
                    }
                }
                .disabled(linkText.trimmingCharacters(in: .whitespaces).isEmpty || isLoading)
                .help("Look up the item on archive.org and list its files.")
            }
            Text("You can also drag a link, .webloc or text file onto the window.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var loadingIndicator: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Fetching item listing…")
                .foregroundStyle(.secondary)
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .textSelection(.enabled)
            if let fallback = directFallbackURL {
                Button("Download direct file link") {
                    startDirect(urlString: fallback)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func itemSection(_ item: ArchiveItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                AsyncImage(url: item.thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    default:
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: 96, height: 96)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                .help("Item thumbnail from archive.org.")

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title ?? item.identifier)
                        .font(.headline)
                        .lineLimit(2)
                    Text(item.identifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if let meta = metadataLine(for: item) {
                        Text(meta)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let description = item.itemDescription, !description.isEmpty {
                        Text(description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .help(description)
                    }
                }
                Spacer(minLength: 8)
                Text("\(item.files.count) files")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter files", text: $searchText)
                    .textFieldStyle(.plain)
                    .help("Filter the file list by name.")
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear file filter")
                    .help("Clear the file name filter.")
                }
                Divider().frame(height: 16)
                Button("Select All") {
                    selectedFiles = Set(filteredFiles.map(\.name))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Select every file currently shown in the current filter.")
                Button("Clear") {
                    selectedFiles.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(selectedFiles.isEmpty)
                .help("Clear the current file selection.")
            }
            .padding(8)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))

            HStack(spacing: 8) {
                Text("Sort")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Sort files", selection: $sortOption) {
                    ForEach(FileSort.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 170)
                .help("Choose how files are ordered within each file type.")
                Spacer()
                Text(selectedFiles.isEmpty
                     ? "Nothing selected"
                     : "\(selectedFiles.count) selected · \(humanBytes(selectedTotalBytes))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryChip(nil, title: "All", icon: "square.grid.2x2", count: item.files.count)
                    ForEach(availableCategories) { category in
                        categoryChip(category, title: category.title, icon: category.icon,
                                     count: categoryCounts[category] ?? 0)
                    }
                }
                .padding(.vertical, 1)
            }

            ScrollView {
                if groupedFiles.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Text("No matching files")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                } else {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(groupedFiles) { group in
                            Section {
                                ForEach(group.files) { file in
                                    fileRow(file)
                                        .task(id: file.name) { await probeImageIfNeeded(file) }
                                    Divider()
                                }
                            } header: {
                                sectionHeader(group.category, count: group.files.count)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 140, idealHeight: 240, maxHeight: 300)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
    }

    private func categoryChip(_ category: FileCategory?, title: String, icon: String, count: Int) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption)
                Text(title)
                    .font(.caption)
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .opacity(isSelected ? 0.85 : 0.6)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor), in: Capsule())
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .overlay(Capsule().stroke(isSelected ? Color.clear : Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(category == nil ? "Show all file types." : "\(categoryDescription(category!)) (\(count) files)")
    }

    private func metadataLine(for item: ArchiveItem) -> String? {
        var parts: [String] = []
        if let creator = item.creator, !creator.isEmpty { parts.append(creator) }
        if let date = item.date, !date.isEmpty { parts.append(date) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func categoryDescription(_ category: FileCategory) -> String {
        switch category {
        case .image: return "Photos, covers, and thumbnails"
        case .audio: return "Music, recordings, and sound files"
        case .video: return "Movies, clips, and video files"
        case .document: return "Books, PDFs, subtitles, and text files"
        case .archive: return "ZIP, RAR, and other compressed archives"
        case .data: return "Metadata, XML, JSON, and torrent files"
        case .other: return "Other file types"
        }
    }

    private func sectionHeader(_ category: FileCategory, count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: category.icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(category.title)
                .font(.caption.weight(.semibold))
            Text("\(count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
        .help(categoryDescription(category))
    }

    private func fileRow(_ file: ArchiveFile) -> some View {
        let isSelected = selectedFiles.contains(file.name)
        let details = detailText(for: file)
        return Button {
            if isSelected { selectedFiles.remove(file.name) } else { selectedFiles.insert(file.name) }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.primary)
                    if let details {
                        Text(details)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 8)
                Text(humanBytes(file.size))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        }
        .buttonStyle(.plain)
        .help(isSelected ? "Click to deselect this file." : "Click to select this file.")
    }

    private func detailText(for file: ArchiveFile) -> String? {
        var parts: [String] = []
        if let format = file.format, !format.isEmpty {
            parts.append(format)
        }
        if let width = file.width, let height = file.height, width > 0, height > 0 {
            if file.category == .video, let quality = videoQualityLabel(width: width, height: height) {
                parts.append("\(width)×\(height) (\(quality))")
            } else {
                parts.append("\(width)×\(height)")
            }
        } else if let probed = imageDimensions[file.name], !probed.isEmpty {
            parts.append(probed)
        }
        if let length = file.length, length > 0 {
            parts.append(humanDuration(length))
        }
        if let bitrate = file.bitrate, bitrate > 0 {
            parts.append("\(bitrate) kb/s")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @MainActor
    private func probeImageIfNeeded(_ file: ArchiveFile) async {
        guard let item, file.category == .image, !file.hasDimensions,
              imageDimensions[file.name] == nil else { return }
        let urlString = LinkParser.downloadURL(identifier: item.identifier, file: file.name)
        let dims = await ImageProbe.dimensions(urlString: urlString)
        guard !Task.isCancelled else { return }
        if let dims {
            imageDimensions[file.name] = "\(dims.width)×\(dims.height)"
        } else {
            imageDimensions[file.name] = ""
        }
    }

    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Download options")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("Save to")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    Text(destinationDir.isEmpty ? "—" : destinationDir)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help("Downloaded files are saved in this folder.")
                    Button("Default") {
                        destinationDir = settings.defaultSaveDir
                    }
                    .disabled(destinationDir == settings.defaultSaveDir)
                    .help("Use the default save folder from Settings.")
                    Button("Choose…") { chooseFolder() }
                        .help("Pick a different folder for this download.")
                }
            }

            Divider()

            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connections")
                        .font(.subheadline.weight(.medium))
                    HStack(spacing: 8) {
                        TextField("", value: $connections, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 48)
                            .monospacedDigit()
                            .help("Type how many parallel connections to use (1–64).")
                        Stepper("", value: $connections, in: 1...64)
                            .labelsHidden()
                            .help("Adjust parallel connections with the arrows (1–64).")
                        Text("parallel connections")
                            .foregroundStyle(.secondary)
                    }
                    .help("Parallel connections for this download (1–64). More is faster but puts more load on archive.org.")
                    Text("More connections are faster but heavier on archive.org.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Connection mode")
                        .font(.subheadline.weight(.medium))
                    Toggle("Single connection", isOn: $singleConnection)
                        .help("Use one connection instead of parallel chunks. Slower, and interrupted downloads cannot resume.")
                    Text("Single connection is slower and cannot resume.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }

    private var downloadButton: some View {
        HStack(spacing: 12) {
            Button(selectedFiles.isEmpty ? "Download Selected" : "Download Selected (\(selectedFiles.count))") {
                downloadSelected()
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedFiles.isEmpty || isLoading)
            .keyboardShortcut(.defaultAction)
            .help("Add the selected files to the download list. Extra downloads wait in the queue.")
            Button("Download All") {
                downloadFiles(item?.files ?? [])
            }
            .disabled((item?.files.isEmpty ?? true) || isLoading)
            .help("Add every file in this item to the download queue.")
            if let addedMessage {
                Text(addedMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if !destinationDir.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: destinationDir)
        }
        if panel.runModal() == .OK, let url = panel.url {
            destinationDir = url.path
        }
    }

    private func downloadSelected() {
        guard let item else { return }
        let selectedSet = selectedFiles
        downloadFiles(item.files.filter { selectedSet.contains($0.name) })
        selectedFiles.removeAll()
    }

    private func downloadFiles(_ files: [ArchiveFile]) {
        guard let item, !files.isEmpty else { return }
        let dest = destinationDir.isEmpty ? settings.defaultSaveDir : destinationDir
        let selected = FileCategory.allCases.flatMap { category in
            sortFiles(files.filter { $0.category == category })
        }
        guard !selected.isEmpty else { return }
        for file in selected {
            manager.addItemDownload(item: item, file: file, destination: dest,
                                    connections: connections, single: singleConnection)
        }
        addedMessage = selected.count == 1 ? "Added to downloads" : "\(selected.count) downloads added"
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if addedMessage != nil { addedMessage = nil }
        }
    }

    private func startDirect(urlString: String) {
        let dest = destinationDir.isEmpty ? settings.defaultSaveDir : destinationDir
        if manager.addDirectDownload(urlString: urlString, destination: dest,
                                     connections: connections, single: singleConnection) != nil {
            addedMessage = "Added to downloads"
        }
    }

    @MainActor
    private func fetch() async {
        let raw = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        directFallbackURL = nil
        item = nil
        selectedFiles = []
        selectedCategory = nil
        imageDimensions = [:]
        addedMessage = nil
        defer { isLoading = false }

        guard let identifier = LinkParser.identifier(from: raw) else {
            errorMessage = "That doesn't look like an archive.org item link or identifier."
            return
        }
        do {
            let fetched = try await ArchiveClient.fetchItem(identifier: identifier)
            item = fetched
            if let direct = LinkParser.directFilePath(from: raw) {
                let wantedBase = (direct.file as NSString).lastPathComponent
                if let match = fetched.files.first(where: { $0.name == direct.file || $0.baseName == wantedBase }) {
                    selectedFiles = [match.name]
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            if LinkParser.directFilePath(from: raw) != nil {
                directFallbackURL = LinkParser.normalizedURL(from: raw)
            }
        }
    }
}

private struct FileGroup: Identifiable {
    let category: FileCategory
    let files: [ArchiveFile]
    var id: FileCategory { category }
}

enum FileSort: String, CaseIterable, Identifiable {
    case nameAscending, nameDescending, sizeDescending, sizeAscending

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nameAscending: return "Name (A–Z)"
        case .nameDescending: return "Name (Z–A)"
        case .sizeDescending: return "Size (largest first)"
        case .sizeAscending: return "Size (smallest first)"
        }
    }
}
