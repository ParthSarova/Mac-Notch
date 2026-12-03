// CommandPalette.swift
// Global command palette: search tabs, tools, actions, app launcher, calculator.

import SwiftUI
import AppKit

// MARK: - CommandPaletteService

@MainActor
final class CommandPaletteService: ObservableObject {
    static let shared = CommandPaletteService()

    @Published var isVisible = false
    @Published var query = ""
    @Published var results: [PaletteItem] = []
    @Published var selectedIndex: Int = 0

    private init() {
        setupNotifications()
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(show),
            name: Notification.Name("ShowCommandPalette"),
            object: nil
        )
    }

    @objc func show() {
        isVisible = true
        query = ""
        search("")
    }

    func dismiss() {
        isVisible = false
        query = ""
    }

    func search(_ q: String) {
        let query = q.lowercased().trimmingCharacters(in: .whitespaces)
        var items: [PaletteItem] = []

        // Tab navigation
        for tab in NotchTab.allCases {
            if query.isEmpty || tab.title.lowercased().contains(query) {
                items.append(PaletteItem(
                    id: "tab-\(tab.rawValue)",
                    title: tab.title,
                    subtitle: "Open tab",
                    icon: tab.iconName,
                    action: { AppState.shared.activeTab = tab }
                ))
            }
        }

        // Quick actions
        let actions: [(String, String, String, () -> Void)] = [
            ("Keep Awake", "Toggle keep awake", "cup.and.saucer", { AppState.shared.keepAwakeEnabled.toggle() }),
            ("Expand Notch", "Open the panel", "arrow.up.left.and.arrow.down.right", {
                NotificationCenter.default.post(name: .init("NotchShouldExpand"), object: nil)
            }),
            ("Clipboard History", "Show clipboard", "doc.on.clipboard", {
                AppState.shared.activeTab = .clipboard
            }),
            ("Start Pomodoro", "Begin focus session", "timer", {
                AppState.shared.activeTab = .timers
                TimerViewModel.shared.mode = .pomodoro
                TimerViewModel.shared.start()
            }),
            ("Take Screenshot", "Capture screen region", "camera.viewfinder", {
                let task = Process()
                task.launchPath = "/usr/sbin/screencapture"
                task.arguments = ["-i", "-c"]  // interactive, to clipboard
                task.launch()
            }),
        ]

        for (title, subtitle, icon, action) in actions {
            if query.isEmpty || title.lowercased().contains(query) {
                items.append(PaletteItem(id: "action-\(title)", title: title, subtitle: subtitle, icon: icon, action: action))
            }
        }

        // Calculator
        if !query.isEmpty, let result = evaluate(expression: query) {
            items.insert(PaletteItem(
                id: "calc",
                title: result,
                subtitle: "= \(query)",
                icon: "function",
                action: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(result, forType: .string) }
            ), at: 0)
        }

        // App launcher
        if !query.isEmpty {
            let apps = NSWorkspace.shared.runningApplications
                .filter { !($0.localizedName ?? "").isEmpty }
            for app in apps {
                guard let name = app.localizedName, name.lowercased().contains(query) else { continue }
                items.append(PaletteItem(
                    id: "app-\(app.processIdentifier)",
                    title: name,
                    subtitle: "Switch to app",
                    icon: nil,
                    nsImage: app.icon,
                    action: { app.activate(options: .activateIgnoringOtherApps) }
                ))
            }
        }

        results = Array(items.prefix(12))
        selectedIndex = 0
    }

    func executeSelected() {
        guard selectedIndex < results.count else { return }
        results[selectedIndex].action()
        dismiss()
    }

    func moveUp() {
        if selectedIndex > 0 { selectedIndex -= 1 }
    }

    func moveDown() {
        if selectedIndex < results.count - 1 { selectedIndex += 1 }
    }

    // MARK: - Simple expression evaluator (for calculator)
    private func evaluate(expression: String) -> String? {
        // Only evaluate if it looks like a math expression
        let allowedChars = CharacterSet(charactersIn: "0123456789+-*/()., ")
        guard expression.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else { return nil }
        let expr = NSExpression(format: expression.replacingOccurrences(of: "x", with: "*"))
        if let result = expr.expressionValue(with: nil, context: nil) as? NSNumber {
            let d = result.doubleValue
            if d == d.rounded() { return String(Int(d)) }
            return String(format: "%.4g", d)
        }
        return nil
    }
}

struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String?
    var nsImage: NSImage? = nil
    let action: () -> Void
}

// MARK: - CommandPaletteView

struct CommandPaletteView: View {
    @StateObject private var service = CommandPaletteService.shared
    @FocusState private var searchFieldFocused: Bool

    var body: some View {
        Group {
            if service.isVisible {
                ZStack {
                    // Backdrop
                    Color.black.opacity(0.4)
                        .ignoresSafeArea()
                        .onTapGesture { service.dismiss() }

                    // Panel
                    VStack(spacing: 0) {
                        // Search field
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search tabs, actions, apps…", text: $service.query)
                                .textFieldStyle(.plain)
                                .font(.notch(size: 16))
                                .focused($searchFieldFocused)
                                .onChange(of: service.query) { service.search($0) }
                                .onSubmit { service.executeSelected() }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)

                        if !service.results.isEmpty {
                            Divider()

                            ScrollView {
                                VStack(spacing: 2) {
                                    ForEach(Array(service.results.enumerated()), id: \.element.id) { idx, item in
                                        PaletteRow(item: item, isSelected: idx == service.selectedIndex)
                                            .onTapGesture {
                                                service.selectedIndex = idx
                                                service.executeSelected()
                                            }
                                            .onHover { h in if h { service.selectedIndex = idx } }
                                            .accessibilityElement(children: .combine)
                                            .accessibilityAddTraits(isSelectedTraits(idx == service.selectedIndex))
                                            .accessibilityAction {
                                                service.selectedIndex = idx
                                                service.executeSelected()
                                            }
                                    }
                                }
                                .padding(6)
                            }
                            .frame(maxHeight: 320)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
                    )
                    .frame(width: 500)
                    .fixedSize(horizontal: false, vertical: true)
                    .onKeyPress(.upArrow) { service.moveUp(); return .handled }
                    .onKeyPress(.downArrow) { service.moveDown(); return .handled }
                    .onKeyPress(.escape) { service.dismiss(); return .handled }
                }
            }
        }
        .onAppear { searchFieldFocused = service.isVisible }
        .onChange(of: service.isVisible) { _, visible in
            searchFieldFocused = visible
        }
    }
}

private func isSelectedTraits(_ selected: Bool) -> AccessibilityTraits {
    selected ? [.isButton, .isSelected] : .isButton
}

struct PaletteRow: View {
    let item: PaletteItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let img = item.nsImage {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                } else if let iconName = item.icon {
                    Image(systemName: iconName).font(.notch(size: 15))
                }
            }
            .frame(width: 24, height: 24)
            .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.notch(size: 13, weight: .medium))
                Text(item.subtitle).font(.notch(size: 11)).foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "return").font(.notch(size: 11)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
        )
        .contentShape(Rectangle())
    }
}
