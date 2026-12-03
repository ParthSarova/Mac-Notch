// ClipboardView.swift
// Clipboard history panel: search, pin, paste, delete.

import SwiftUI

struct ClipboardView: View {
    @StateObject private var store = ClipboardStore.shared
    @State private var showClearAlert = false

    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                TextField("Search clipboard…", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .foregroundStyle(.white)
                    .font(.notch(size: 13))
                if !store.searchQuery.isEmpty {
                    Button { store.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 10)

            // Item list
            if store.visibleItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.notch(size: 36))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.2)))
                    Text("No clipboard history yet")
                        .font(.notch(size: 13))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(store.visibleItems) { item in
                            ClipboardItemRow(item: item, store: store)
                        }
                    }
                    .padding(8)
                }
            }

            // Footer
            HStack {
                Text("\(store.items.count) items")
                    .font(.notch(size: 11))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
                Spacer()
                Button("Clear") { showClearAlert = true }
                    .font(.notch(size: 11))
                    .foregroundStyle(.red.opacity(0.8))
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .alert("Clear clipboard history?", isPresented: $showClearAlert) {
            Button("Clear", role: .destructive) { store.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pinned items will not be deleted.")
        }
    }
}

// MARK: - ClipboardItemRow

struct ClipboardItemRow: View {
    let item: ClipboardItem
    let store: ClipboardStore
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            // Kind icon
            kindIcon
                .frame(width: 28, height: 28)
                .background(Circle().fill(kindColor.opacity(0.2)))

            // Content preview
            VStack(alignment: .leading, spacing: 2) {
                contentPreview
                Text(item.timestamp, style: .relative)
                    .font(.notch(size: 10))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.35)))
            }

            Spacer()

            // Actions (visible on hover)
            if isHovered {
                HStack(spacing: 6) {
                    // Pin
                    Button {
                        store.pin(item: item)
                    } label: {
                        Image(systemName: item.isPinned ? "pin.fill" : "pin")
                            .font(.notch(size: 12))
                            .foregroundStyle(item.isPinned ? .yellow : .white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .help(item.isPinned ? "Unpin" : "Pin")
                    .accessibilityLabel(item.isPinned ? "Unpin" : "Pin")

                    // Delete
                    Button {
                        store.delete(item: item)
                    } label: {
                        Image(systemName: "trash")
                            .font(.notch(size: 12))
                            .foregroundStyle(.red.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                    .help("Delete")
                    .accessibilityLabel("Delete")
                }
                .transition(.opacity)
            }

            // Pin badge
            if item.isPinned && !isHovered {
                Image(systemName: "pin.fill")
                    .font(.notch(size: 10))
                    .foregroundStyle(.yellow.opacity(0.7))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.1) : Color.clear)
        )
        .onHover { isHovered = $0 }
        .onTapGesture { store.paste(item: item) }
        .animation(.easeInOut(duration: 0.15), value: isHovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Pastes into the frontmost app")
        // Pin and delete only appear on hover; expose them to VoiceOver and Full Keyboard Access too.
        .accessibilityAction { store.paste(item: item) }
        .accessibilityAction(named: item.isPinned ? "Unpin" : "Pin") { store.pin(item: item) }
        .accessibilityAction(named: "Delete") { store.delete(item: item) }
        .help("Click to paste")
    }

    @ViewBuilder
    private var kindIcon: some View {
        switch item.kind {
        case .image:
            if let data = item.imageData, let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .clipShape(Circle())
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(kindColor)
            }
        default:
            Image(systemName: kindSymbol)
                .font(.notch(size: 14))
                .foregroundStyle(kindColor)
        }
    }

    @ViewBuilder
    private var contentPreview: some View {
        switch item.kind {
        case .image:
            Text("Image")
                .font(.notch(size: 13, weight: .medium))
                .foregroundStyle(.white)
        case .file:
            Text(item.fileURLs?.first?.lastPathComponent ?? "File")
                .font(.notch(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
        case .url:
            Text(item.text ?? "")
                .font(.notch(size: 12))
                .foregroundStyle(.blue.opacity(0.9))
                .lineLimit(1)
        case .color:
            HStack(spacing: 6) {
                if let hex = item.text, let color = Color(hex: hex) {
                    Circle().fill(color).frame(width: 14, height: 14)
                }
                Text(item.text ?? "")
                    .font(.notch(size: 13, design: .monospaced))
                    .foregroundStyle(.white)
            }
        default:
            Text(item.text ?? "")
                .font(.notch(size: 12))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.9)))
                .lineLimit(2)
        }
    }

    private var kindSymbol: String {
        switch item.kind {
        case .text:  return "doc.text"
        case .url:   return "link"
        case .color: return "paintpalette"
        case .email: return "envelope"
        case .image: return "photo"
        case .file:  return "doc"
        }
    }

    private var kindColor: Color {
        switch item.kind {
        case .text:  return .white
        case .url:   return .blue
        case .color: return .purple
        case .email: return .orange
        case .image: return .green
        case .file:  return .yellow
        }
    }

    private var accessibilityDescription: String {
        switch item.kind {
        case .text, .url, .color, .email:
            return item.text ?? "Clipboard item"
        case .image:
            return "Clipboard image"
        case .file:
            return item.fileURLs?.first?.lastPathComponent ?? "Clipboard file"
        }
    }
}

// MARK: - Color hex extension
extension Color {
    init?(hex: String) {
        let h = hex.trimmingCharacters(in: .init(charactersIn: "#"))
        guard h.count == 6 else { return nil }
        var rgb: UInt64 = 0
        guard Scanner(string: h).scanHexInt64(&rgb) else { return nil }
        self = Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
