// ClipboardStore.swift
// Local clipboard history — text, images, files. Pinning, search, limits.
// Privacy: all data stays on-device. Stored in ~/Library/Application Support/MacNotch/.

import Foundation
import AppKit
import Combine
import CryptoKit

// MARK: - ClipboardItem

struct ClipboardItem: Identifiable, Codable, Equatable {
    let id: UUID
    var kind: Kind
    var text: String?          // for text/url/color/email kinds
    var fileURLs: [URL]?       // for file kind
    var imageData: Data?       // for image kind
    var timestamp: Date
    var isPinned: Bool
    var appBundleID: String?   // source app

    enum Kind: String, Codable {
        case text, url, color, email, image, file
    }

    static func == (lhs: ClipboardItem, rhs: ClipboardItem) -> Bool { lhs.id == rhs.id }

    /// Matches search query (text or pseudo-OCR placeholder)
    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let q = query.lowercased()
        if let t = text, t.lowercased().contains(q) { return true }
        if let urls = fileURLs, urls.contains(where: { $0.path.lowercased().contains(q) }) { return true }
        return false
    }
}

// MARK: - ClipboardStore

@MainActor
final class ClipboardStore: ObservableObject {
    static let shared = ClipboardStore()

    @Published var items: [ClipboardItem] = []
    @Published var searchQuery: String = ""

    private var changeCount: Int = NSPasteboard.general.changeCount
    private var timer: AnyCancellable?
    private let storageURL: URL
    private let ignoredMarkers = ["com.agilebits.1password", "com.apple.security.scep"] // transient pasteboard markers

    var visibleItems: [ClipboardItem] {
        let filtered = searchQuery.isEmpty ? items : items.filter { $0.matches(searchQuery) }
        return filtered
    }

    /// Restore the latest text entry to the system clipboard for a quick paste.
    func restoreLatestTextToPasteboard() -> Bool {
        guard let text = items.first(where: { $0.text != nil })?.text else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }

    private init() {
        storageURL = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacNotch/clipboard.json")
        load()
        startWatching()
    }

    // MARK: - Watching
    func startWatching() {
        // NSPasteboard has no change notification; a 1s tick with tolerance
        // lets macOS coalesce the wakeups.
        timer = Timer.publish(every: 1, tolerance: 0.3, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.checkPasteboard() }
    }

    private func checkPasteboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != changeCount else { return }
        changeCount = pb.changeCount

        // Respect ignore list
        let frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if AppState.shared.clipboardIgnoredApps.contains(frontApp) { return }

        // Check for transient/concealed markers (e.g., 1Password)
        if let types = pb.types, types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) { return }
        if let types = pb.types, types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) { return }

        captureFromPasteboard(pb, sourceApp: frontApp)
    }

    private func captureFromPasteboard(_ pb: NSPasteboard, sourceApp: String) {
        var item: ClipboardItem?

        // Priority: image > files > string
        if let data = pb.data(forType: .tiff) ?? pb.data(forType: .png) {
            item = ClipboardItem(
                id: UUID(), kind: .image, text: nil, fileURLs: nil,
                imageData: data, timestamp: Date(), isPinned: false, appBundleID: sourceApp
            )
        } else if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            let fileURLs = urls.filter { $0.isFileURL }
            if !fileURLs.isEmpty {
                item = ClipboardItem(
                    id: UUID(), kind: .file, text: nil, fileURLs: fileURLs,
                    imageData: nil, timestamp: Date(), isPinned: false, appBundleID: sourceApp
                )
            }
        }
        
        if item == nil, let str = pb.string(forType: .string), !str.isEmpty {
            let kind = Self.kind(for: str)
            // Don't duplicate the most recent item
            if items.first?.text == str { return }
            item = ClipboardItem(
                id: UUID(), kind: kind, text: str, fileURLs: nil,
                imageData: nil, timestamp: Date(), isPinned: false, appBundleID: sourceApp
            )
        }

        guard let newItem = item else { return }
        prepend(newItem)

        if AppState.shared.clipboardCaptureSound {
            NSSound(named: "Pop")?.play()
        }
    }

    private func prepend(_ item: ClipboardItem) {
        items.insert(item, at: 0)
        enforceLimit()
        save()
    }

    private func enforceLimit() {
        items = Self.limitedItems(items, limit: AppState.shared.clipboardHistoryLimit)
    }

    static func limitedItems(_ items: [ClipboardItem], limit: Int) -> [ClipboardItem] {
        let pinned = items.filter { $0.isPinned }
        let unpinned = Array(items.filter { !$0.isPinned }.prefix(max(0, limit)))
        return (pinned + unpinned).sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return a.timestamp > b.timestamp
        }
    }

    static func kind(for text: String) -> ClipboardItem.Kind {
        if text.hasPrefix("http://") || text.hasPrefix("https://") || text.hasPrefix("www.") {
            return .url
        } else if text.contains("@") && text.contains(".") {
            return .email
        } else if text.hasPrefix("#") && (text.count == 7 || text.count == 4) {
            return .color
        }
        return .text
    }

    // MARK: - Actions

    func paste(item: ClipboardItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let text = item.text {
            pb.setString(text, forType: .string)
        } else if let data = item.imageData {
            pb.setData(data, forType: .tiff)
        } else if let urls = item.fileURLs {
            pb.writeObjects(urls.map { $0 as NSURL })
        }
        // Simulate paste via CGEvent
        simulatePaste()
    }

    private func simulatePaste() {
        let src = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true) // V
        let keyUp   = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags   = .maskCommand
        keyDown?.post(tap: .cgSessionEventTap)
        keyUp?.post(tap: .cgSessionEventTap)
    }

    func pin(item: ClipboardItem) {
        if let idx = items.firstIndex(of: item) {
            items[idx].isPinned.toggle()
            enforceLimit()
            save()
        }
    }

    func delete(item: ClipboardItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll { !$0.isPinned }
        save()
    }

    // MARK: - Persistence (Codable JSON, local only)

    private func save() {
        guard AppState.shared.clipboardPersist else { return }
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: storageURL, options: .atomic)
        } catch { print("[Clipboard] Save error: \(error)") }
    }

    private func load() {
        guard AppState.shared.clipboardPersist,
              let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: data) else { return }
        items = decoded
    }
}
