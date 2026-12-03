// ExpandedView.swift
// The full expanded panel with tab bar and module views.

import SwiftUI

struct ExpandedView: View {
    @EnvironmentObject var appState: AppState
    @State private var searchText = ""
    @StateObject private var media = MediaRemoteService.shared
    @StateObject private var timer = TimerViewModel.shared
    @StateObject private var clipboard = ClipboardStore.shared
    @StateObject private var callActivity = CallActivityService.shared

    private var visibleTabs: [NotchTab] { appState.visibleTabs }

    var body: some View {
        VStack(spacing: 0) {
            // Spacer to clear the physical notch on MacBooks
            if appState.hasPhysicalNotch {
                Color.clear
                    .frame(height: NotchDetector.notchHeight() + 12)
            } else {
                Color.clear
                    .frame(height: 8)
            }

            // Tab bar — fully visible below the notch!
            TabBarView(tabs: visibleTabs, selected: $appState.activeTab)
                .padding(.top, 2)

            ActivityAndActionBar(
                appState: appState,
                media: media,
                timer: timer,
                clipboard: clipboard,
                callActivity: callActivity
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            Divider()
                .background(Color.white.opacity(0.15))
                .padding(.horizontal, 16)

            // Module content
            ZStack {
                switch appState.activeTab {
                case .music:     MusicView()
                case .clipboard: ClipboardView()
                case .shelf:     ShelfView()
                case .timers:    TimersView()
                case .calendar:  CalendarView()
                case .system:    SystemView()
                case .notes:     NotesView()
                case .weather:   WeatherView()
                case .github:    GitHubView()
                case .camera:    CameraView()
                case .launcher:  LauncherView()
                case .settings:  InNotchSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(AnimationConstants.snappy, value: appState.activeTab)

            // Drag handle / close strip
            CloseStrip()
        }
        .overlay {
            CommandPaletteView()
                .zIndex(10)
        }
    }
}

// MARK: - Live glance cards and quick actions
private struct ActivityAndActionBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject var media: MediaRemoteService
    @ObservedObject var timer: TimerViewModel
    @ObservedObject var clipboard: ClipboardStore
    @ObservedObject var callActivity: CallActivityService

    private var hasTimer: Bool {
        if case .countdown = appState.currentTimerState { return true }
        if case .pomodoro = appState.currentTimerState { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 7) {
            if callActivity.isCallActive {
                let callName = callActivity.callAppName ?? "Call"
                callStatusCard(title: callName, detail: callActivity.formattedDuration)
                    .help("Active \(callName) call")
            }
            if media.trackTitle != nil {
                glanceCard(icon: "music.note", title: media.trackTitle ?? "Now Playing", detail: media.isPlaying ? "Playing" : "Paused") {
                    appState.activeTab = .music
                }
                .help("Open Now Playing")
            }
            if hasTimer {
                glanceCard(icon: "timer", title: timer.mode == .pomodoro ? "Focus" : "Timer", detail: timer.displayTime) {
                    appState.activeTab = .timers
                }
                .help("Open timer")
            }

            Spacer(minLength: 2)

            actionButton(icon: media.isPlaying ? "pause.fill" : "play.fill", label: media.isPlaying ? "Pause" : "Play") {
                media.togglePlayPause()
            }
            actionButton(icon: "timer", label: "Start focus timer") {
                if !timer.isRunning {
                    timer.mode = .pomodoro
                    timer.start()
                }
                appState.activeTab = .timers
            }
            actionButton(icon: "doc.on.clipboard", label: "Restore recent clipboard text") {
                if clipboard.restoreLatestTextToPasteboard() { appState.activeTab = .clipboard }
            }
            actionButton(icon: "square.grid.2x2.fill", label: "Open app launcher") {
                appState.activeTab = .launcher
            }
            actionButton(icon: "magnifyingglass", label: "Open command palette (⌘⇧P)") {
                CommandPaletteService.shared.show()
            }
        }
        .frame(height: 36)
    }

    private func glanceCard(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.notch(size: 10, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1)
                    Text(detail).font(.notch(size: 9)).foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                }
            }
            .font(.notch(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(notchTextOpacity(0.9)))
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    private func callStatusCard(title: String, detail: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "phone.fill")
                .font(.notch(size: 10, weight: .semibold))
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail)
                    .font(.notch(size: 9, design: .monospaced))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
            }
            .font(.notch(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(notchTextOpacity(0.9)))
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) call, \(detail)")
    }

    private func actionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.notch(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.85)))
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Tab Bar
struct TabBarView: View {
    let tabs: [NotchTab]
    @Binding var selected: NotchTab

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                    // ⌘1–⌘9 follow the order of the visible tabs.
                    TabButton(tab: tab, isSelected: selected == tab, shortcutNumber: index < 9 ? index + 1 : nil) {
                        withAnimation(AnimationConstants.snappy) {
                            selected = tab
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 46)
    }
}

struct TabButton: View {
    let tab: NotchTab
    let isSelected: Bool
    var shortcutNumber: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.15) : Color.clear)
                Image(systemName: tab.iconName)
                    .font(.notch(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.5))
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("\(tab.title) tab")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(shortcutNumber.map { "\(tab.title) (⌘\($0))" } ?? tab.title)
        .modifier(TabShortcut(number: shortcutNumber))
    }
}

private struct TabShortcut: ViewModifier {
    let number: Int?

    func body(content: Content) -> some View {
        if let number, let digit = String(number).first {
            content.keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
        } else {
            content
        }
    }
}

// MARK: - Close Strip
struct CloseStrip: View {
    var body: some View {
        HStack {
            Spacer()
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(Color.white.opacity(0.25))
                .frame(width: 36, height: 4)
            Spacer()
        }
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            NotificationCenter.default.post(name: Notification.Name("NotchShouldCollapse"), object: nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Close Mac Notch")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            NotificationCenter.default.post(name: Notification.Name("NotchShouldCollapse"), object: nil)
        }
        .help("Close (Esc)")
    }
}

// MARK: - In-Notch Quick Settings
struct InNotchSettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Quick Preferences")
                    .font(.notch(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    SettingsWindowController.shared.show()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "macwindow")
                        Text("Open Full Settings Window")
                    }
                    .font(.notch(size: 11, weight: .medium))
                    .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)

            ScrollView {
                VStack(spacing: 8) {
                    HStack {
                        Toggle("Music & Audio", isOn: $appState.musicEnabled)
                        Spacer()
                        Toggle("Clipboard History", isOn: $appState.clipboardEnabled)
                    }
                    HStack {
                        Toggle("File Shelf", isOn: $appState.shelfEnabled)
                        Spacer()
                        Toggle("Timers & Focus", isOn: $appState.timersEnabled)
                    }
                    HStack {
                        Toggle("Calendar Agenda", isOn: $appState.calendarEnabled)
                        Spacer()
                        Toggle("Weather", isOn: $appState.weatherEnabled)
                    }
                    HStack {
                        Toggle("Keep Awake", isOn: $appState.keepAwakeEnabled)
                        Spacer()
                        Toggle("System Stats", isOn: $appState.systemStatsEnabled)
                    }
                }
                .font(.notch(size: 11))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.85)))
                .padding(.horizontal, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
