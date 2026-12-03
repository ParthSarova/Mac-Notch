// ExpandedView.swift
// The full expanded panel with tab bar and module views.

import SwiftUI


struct ExpandedView: View {
    @EnvironmentObject var appState: AppState

    private var visibleTabs: [NotchTab] { appState.visibleTabs }

    var body: some View {
        VStack(spacing: 0) {
            // Spacer to clear the physical notch on MacBooks
            Color.clear
                .frame(height: appState.hasPhysicalNotch ? NotchDetector.notchHeight() + 8 : 8)

            NotchHeader(tabs: visibleTabs, selected: $appState.activeTab)
                .padding(.horizontal, 14)
                .padding(.bottom, 4)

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
            .transition(.opacity)
            .animation(AnimationConstants.snappy, value: appState.activeTab)

            // Drag handle / close strip
            CloseStrip()
        }
        .environment(\.notchAccent, appState.activeTab.accent)
        .tint(appState.activeTab.accent)
        .overlay {
            CommandPaletteView()
                .zIndex(10)
        }
    }
}

// MARK: - Header: tabs, live status chips, search
private struct NotchHeader: View {
    let tabs: [NotchTab]
    @Binding var selected: NotchTab

    var body: some View {
        HStack(spacing: 8) {
            TabBarView(tabs: tabs, selected: $selected)
            LiveStatusChips(selected: $selected)
            Button {
                CommandPaletteService.shared.show()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.notch(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.8)))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Search (⌘⇧P)")
            .accessibilityLabel("Open command palette")
        }
        .frame(height: 40)
    }
}

/// Small chips for things happening outside the current tab: a call, music
/// playing while you're elsewhere, a running timer. Hidden when not relevant.
private struct LiveStatusChips: View {
    @Binding var selected: NotchTab
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var media = MediaRemoteService.shared
    @ObservedObject private var timer = TimerViewModel.shared
    @ObservedObject private var callActivity = CallActivityService.shared

    private var hasTimer: Bool {
        switch appState.currentTimerState {
        case .countdown, .pomodoro: return true
        default: return false
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            if callActivity.isCallActive {
                chip(
                    tint: .green,
                    label: "\(callActivity.callAppName ?? "Call") call, \(callActivity.formattedDuration)"
                ) {
                    Image(systemName: "phone.fill")
                    Text(callActivity.formattedDuration).monospacedDigit()
                }
            }
            if hasTimer && selected != .timers {
                Button { selected = .timers } label: {
                    chip(tint: NotchTab.timers.accent, label: "Timer, \(timer.displayTime)") {
                        Image(systemName: "timer")
                        Text(timer.displayTime).monospacedDigit()
                    }
                }
                .buttonStyle(.plain)
                .help("Open timer")
            }
            if media.trackTitle != nil && selected != .music {
                Button { media.togglePlayPause() } label: {
                    chip(
                        tint: media.artworkPalette.primary.color,
                        label: media.isPlaying ? "Pause \(media.trackTitle ?? "")" : "Play \(media.trackTitle ?? "")"
                    ) {
                        if let artwork = media.artwork {
                            Image(nsImage: artwork)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 18, height: 18)
                                .clipShape(Circle())
                        }
                        Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                    }
                }
                .buttonStyle(.plain)
                .help(media.trackTitle ?? "Now Playing")
            }
        }
        .animation(AnimationConstants.snappy, value: selected)
    }

    private func chip<Content: View>(tint: Color, label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 5) { content() }
            .font(.notch(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Capsule().fill(tint.opacity(0.16)))
            .overlay(Capsule().stroke(tint.opacity(0.3), lineWidth: 0.6))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}

// MARK: - Tab Bar
struct TabBarView: View {
    let tabs: [NotchTab]
    @Binding var selected: NotchTab
    @Namespace private var selection

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                        // ⌘1–⌘9 follow the order of the visible tabs.
                        TabButton(
                            tab: tab,
                            isSelected: selected == tab,
                            shortcutNumber: index < 9 ? index + 1 : nil,
                            selection: selection
                        ) {
                            withAnimation(AnimationConstants.snappy) {
                                selected = tab
                            }
                        }
                        .id(tab)
                    }
                }
                .padding(3)
            }
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .clipShape(Capsule())
            .onChange(of: selected) { tab in
                withAnimation(AnimationConstants.snappy) { proxy.scrollTo(tab, anchor: .center) }
            }
        }
    }
}

struct TabButton: View {
    let tab: NotchTab
    let isSelected: Bool
    var shortcutNumber: Int?
    let selection: Namespace.ID
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tab.iconName)
                    .font(.notch(size: 13, weight: .semibold))
                if isSelected {
                    Text(tab.title)
                        .font(.notch(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .foregroundStyle(isSelected ? tab.accent : .white.opacity(notchTextOpacity(isHovered ? 0.9 : 0.6)))
            .padding(.horizontal, isSelected ? 12 : 9)
            .frame(height: 32)
            .background {
                if isSelected {
                    Capsule()
                        .fill(tab.accent.opacity(0.2))
                        .overlay(Capsule().stroke(tab.accent.opacity(0.35), lineWidth: 0.7))
                        .matchedGeometryEffect(id: "selectedTab", in: selection)
                } else if isHovered {
                    Capsule().fill(Color.white.opacity(0.07))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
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

    private var tint: Color { NotchTab.settings.accent }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                IconBadge(systemName: "gearshape.fill", tint: tint)
                Text("Quick Settings")
                    .font(.notch(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    SettingsWindowController.shared.show()
                } label: {
                    Label("All Settings", systemImage: "macwindow")
                        .font(.notch(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(PressableButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    FeatureToggleTile(title: "Music", systemName: "music.note", tint: NotchTab.music.accent, isOn: $appState.musicEnabled)
                    FeatureToggleTile(title: "Clipboard", systemName: "doc.on.clipboard", tint: NotchTab.clipboard.accent, isOn: $appState.clipboardEnabled)
                    FeatureToggleTile(title: "File Shelf", systemName: "tray.2", tint: NotchTab.shelf.accent, isOn: $appState.shelfEnabled)
                    FeatureToggleTile(title: "Timers", systemName: "timer", tint: NotchTab.timers.accent, isOn: $appState.timersEnabled)
                    FeatureToggleTile(title: "Calendar", systemName: "calendar", tint: NotchTab.calendar.accent, isOn: $appState.calendarEnabled)
                    FeatureToggleTile(title: "Weather", systemName: "cloud.sun.fill", tint: NotchTab.weather.accent, isOn: $appState.weatherEnabled)
                    FeatureToggleTile(title: "System Stats", systemName: "cpu", tint: NotchTab.system.accent, isOn: $appState.systemStatsEnabled)
                    FeatureToggleTile(title: "Keep Awake", systemName: "cup.and.saucer.fill", tint: NotchTab.notes.accent, isOn: $appState.keepAwakeEnabled)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FeatureToggleTile: View {
    let title: String
    let systemName: String
    let tint: Color
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(systemName: systemName, tint: isOn ? tint : .white.opacity(0.6), size: 26)
            Text(title)
                .font(.notch(size: 12, weight: .semibold))
                .foregroundStyle(isOn ? .white : .white.opacity(notchTextOpacity(0.65)))
                .lineLimit(1)
            Spacer(minLength: 4)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(tint)
        }
        .notchCard(tint: isOn ? tint : nil, padding: 9, cornerRadius: 14)
        .animation(.easeInOut(duration: 0.2), value: isOn)
    }
}
