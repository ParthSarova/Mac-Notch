// ShelfView.swift
// File shelf: drag files in, drag them out. Auto-stage screenshots and downloads.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - ShelfStore

@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    @Published var items: [ShelfItem] = []
    @Published var isDragTargeted = false
    private var directoryWatchers: [DirectoryWatcher] = []

    private let storageURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MacNotch/shelf.json")

    private init() {
        load()
        observeDownloads()
        observeScreenshots()
    }

    func add(urls: [URL]) {
        for url in urls {
            guard !items.contains(where: { $0.url == url }) else { continue }
            items.append(ShelfItem(id: UUID(), url: url, addedAt: Date()))
        }
        save()
    }

    func remove(item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    // MARK: - Auto-staging
    private func observeScreenshots() {
        // Watch ~/Desktop for screenshot files
        guard AppState.shared.shelfEnabled else { return }
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        let watcher = DirectoryWatcher(url: desktop) { [weak self] urls in
            let screenshots = urls.filter { url in
                url.lastPathComponent.hasPrefix("Screenshot") && url.pathExtension == "png"
            }
            Task { @MainActor [weak self] in self?.add(urls: screenshots) }
        }
        directoryWatchers.append(watcher)
        watcher.start()
    }

    private func observeDownloads() {
        guard AppState.shared.shelfEnabled else { return }
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let watcher = DirectoryWatcher(url: downloads) { [weak self] urls in
            // Only add files that just completed (skip partial downloads)
            let completed = urls.filter { !$0.lastPathComponent.hasSuffix(".crdownload") &&
                                          !$0.lastPathComponent.hasSuffix(".part") }
            Task { @MainActor [weak self] in self?.add(urls: completed) }
        }
        directoryWatchers.append(watcher)
        watcher.start()
    }

    private func save() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: storageURL, options: .atomic)
        } catch {}
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) else { return }
        // Filter out files that no longer exist
        items = decoded.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }
}

struct ShelfItem: Identifiable, Codable, Equatable {
    let id: UUID
    let url: URL
    let addedAt: Date
}

// MARK: - DirectoryWatcher (FSEvents-based)
final class DirectoryWatcher {
    private let url: URL
    private let callback: ([URL]) -> Void
    private var stream: FSEventStreamRef?

    init(url: URL, callback: @escaping ([URL]) -> Void) {
        self.url = url
        self.callback = callback
    }

    func start() {
        guard stream == nil else { return }
        let paths = [url.path] as CFArray
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(
            nil,
            { _, info, numEvents, eventPaths, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
                guard let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] else { return }
                let urls = paths.map { URL(fileURLWithPath: $0) }
                watcher.callback(urls)
            },
            &ctx, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2.0,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        )
        if let s = stream {
            FSEventStreamScheduleWithRunLoop(s, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            FSEventStreamStart(s)
        }
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }
}

// MARK: - ShelfView

struct ShelfView: View {
    @StateObject private var store = ShelfStore.shared
    @State private var dropTargeted = false
    @State private var showClearAlert = false

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 10)]
    private var tint: Color { NotchTab.shelf.accent }

    var body: some View {
        VStack(spacing: 8) {
            // Drop zone
            HStack(spacing: 10) {
                IconBadge(systemName: "tray.and.arrow.down.fill", tint: tint, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(dropTargeted ? "Release to add" : "Drop files here")
                        .font(.notch(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Keep them handy, then drag them anywhere.")
                        .font(.notch(size: 11))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                }
                Spacer()
                if !store.items.isEmpty {
                    Button { showClearAlert = true } label: {
                        Text("Clear")
                            .font(.notch(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.8)))
                            .padding(.horizontal, 11)
                            .frame(height: 24)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(PressableButtonStyle())
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(tint.opacity(dropTargeted ? 0.22 : 0.08))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        tint.opacity(dropTargeted ? 0.9 : 0.35),
                        style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                    )
            }
            .shadow(color: dropTargeted ? tint.opacity(0.5) : .clear, radius: 14)
            .scaleEffect(dropTargeted ? 1.02 : 1)
            .animation(AnimationConstants.snappy, value: dropTargeted)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
                for provider in providers {
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let data = item as? Data,
                           let url = URL(dataRepresentation: data, relativeTo: nil) {
                            Task { @MainActor in ShelfStore.shared.add(urls: [url]) }
                        }
                    }
                }
                return true
            }

            if store.items.isEmpty {
                NotchEmptyState(systemName: "tray.2.fill", title: "Your shelf is empty", tint: tint)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(store.items) { item in
                            ShelfItemView(item: item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
            }
        }
        .alert("Clear the shelf?", isPresented: $showClearAlert) {
            Button("Clear", role: .destructive) { store.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Files stay where they are on your Mac; only the shelf is emptied.")
        }
    }
}

// MARK: - ShelfItemView

struct ShelfItemView: View {
    let item: ShelfItem
    @StateObject private var store = ShelfStore.shared
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                // File icon on a glass tile
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 44, height: 44)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .frame(width: 66, height: 60)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(isHovered ? 0.12 : 0.06))
                    )

                // Remove button on hover
                if isHovered {
                    Button {
                        store.remove(item: item)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.notch(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(NotchTab.calendar.accent))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove from Shelf")
                    .offset(x: 4, y: -4)
                }
            }

            Text(item.url.lastPathComponent)
                .font(.notch(size: 10))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(width: 84)
        .scaleEffect(isHovered ? 1.04 : 1)
        .animation(AnimationConstants.snappy, value: isHovered)
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) {
            NSWorkspace.shared.open(item.url)
        }
        .draggable(item.url)
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button("Remove from Shelf") { store.remove(item: item) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.url.lastPathComponent)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the file. Drag to move it elsewhere.")
        .accessibilityAction { NSWorkspace.shared.open(item.url) }
        .accessibilityAction(named: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        .accessibilityAction(named: "Remove from Shelf") { store.remove(item: item) }
    }
}


