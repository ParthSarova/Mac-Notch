// ClipboardView.swift
// Clipboard history panel: search, pin, paste, delete.

import SwiftUI

struct ClipboardView: View {
    @StateObject private var store = ClipboardStore.shared
    @State private var showClearAlert = false
    @FocusState private var searchFocused: Bool

    private var tint: Color { NotchTab.clipboard.accent }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.notch(size: 12, weight: .semibold))
                        .foregroundStyle(searchFocused ? tint : .white.opacity(notchTextOpacity(0.6)))
                    TextField("Search clipboard", text: $store.searchQuery)
                        .textFieldStyle(.plain)
                        .foregroundStyle(.white)
                        .font(.notch(size: 13))
                        .focused($searchFocused)
                    if !store.searchQuery.isEmpty {
                        Button { store.searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .overlay(Capsule().stroke(searchFocused ? tint.opacity(0.6) : Color.white.opacity(0.08), lineWidth: 0.8))

                Text("\(store.items.count)")
                    .font(.notch(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Capsule().fill(tint.opacity(0.16)))
                    .accessibilityLabel("\(store.items.count) items")

                Button { showClearAlert = true } label: {
                    Text("Clear")
                        .font(.notch(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.8)))
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(store.items.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            if store.visibleItems.isEmpty {
                NotchEmptyState(
                    systemName: store.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                    title: store.searchQuery.isEmpty ? "Nothing copied yet" : "No matches",
                    message: store.searchQuery.isEmpty ? "Text, links, images and files you copy will show up here." : nil,
                    tint: tint
                )
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(store.visibleItems) { item in
                            ClipboardItemRow(item: item, store: store)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                }
            }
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
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(kindColor.opacity(0.18))
                )
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            // Content preview
            VStack(alignment: .leading, spacing: 2) {
                contentPreview
                Text(item.timestamp, style: .relative)
                    .font(.notch(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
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
                            .foregroundStyle(item.isPinned ? NotchTab.notes.accent : .white.opacity(notchTextOpacity(0.7)))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(0.08)))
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
                            .foregroundStyle(NotchTab.calendar.accent)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(0.08)))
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
                    .foregroundStyle(NotchTab.notes.accent)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.08) : Color.clear)
        )
        .contentShape(Rectangle())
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
                .foregroundStyle(NotchTab.clipboard.accent)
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
        case .text:  return NotchTab.settings.accent
        case .url:   return NotchTab.clipboard.accent
        case .color: return NotchTab.github.accent
        case .email: return NotchTab.shelf.accent
        case .image: return NotchTab.system.accent
        case .file:  return NotchTab.timers.accent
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
