// SettingsView.swift
// Full settings panel exposed via macOS Settings scene and the settings tab.

import SwiftUI
import AppKit
import Combine
import AVFoundation
import CoreLocation
import EventKit
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedSection: SettingsSection = .general

    enum SettingsSection: String, CaseIterable, Identifiable {
        case general, features, appearance, permissions, about
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .general: return "gear"
            case .features: return "square.grid.2x2"
            case .appearance: return "paintbrush"
            case .permissions: return "lock.shield"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selectedSection) { section in
                Label(section.title, systemImage: section.icon)
                    .tag(section)
            }
            .navigationTitle("Settings")
        } detail: {
            Group {
                switch selectedSection {
                case .general:     GeneralSettingsView()
                case .features:    FeaturesSettingsView()
                case .appearance:  AppearanceSettingsView()
                case .permissions: PermissionsSettingsView()
                case .about:       AboutView()
                }
            }
            .environmentObject(appState)
            .frame(minWidth: 400)
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

// MARK: - General Settings

struct GeneralSettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Form {
            Section("Behaviour") {
                Toggle("Show in Dock", isOn: $appState.showInDock)
                Toggle("Launch at Login", isOn: $appState.launchAtLogin)
                    .onChange(of: appState.launchAtLogin) { enabled in
                        LaunchAtLoginHelper.setEnabled(enabled)
                    }
            }

            AccessibilitySettingsSection()

            UpdateSettingsSection()
            Section("Clipboard") {
                Stepper("History limit: \(appState.clipboardHistoryLimit)", value: $appState.clipboardHistoryLimit, in: 10...1000, step: 10)
                Toggle("Persist history between launches", isOn: $appState.clipboardPersist)
                Toggle("Play capture sound", isOn: $appState.clipboardCaptureSound)
            }
            Section("Timers") {
                Stepper("Pomodoro focus: \(appState.pomodoroDuration) min", value: $appState.pomodoroDuration, in: 1...90)
                Stepper("Pomodoro break: \(appState.pomodoroBreak) min", value: $appState.pomodoroBreak, in: 1...30)
            }
            Section {
                Button("Save") { appState.save() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}

// MARK: - Features Settings

struct FeaturesSettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Form {
            Section("Core Modules") {
                Toggle("Music & Audio", isOn: $appState.musicEnabled)
                Toggle("Clipboard History", isOn: $appState.clipboardEnabled)
                Toggle("File Shelf", isOn: $appState.shelfEnabled)
                Toggle("Timers & Pomodoro", isOn: $appState.timersEnabled)
                Toggle("Calendar & Events", isOn: $appState.calendarEnabled)
                Toggle("System Stats", isOn: $appState.systemStatsEnabled)
                Toggle("Camera Mirror", isOn: $appState.cameraEnabled)
            }
            Section("Network Features (opt-in)") {
                Toggle("Weather (Open-Meteo, no tracking)", isOn: $appState.weatherEnabled)
                Toggle("GitHub PR Status", isOn: $appState.githubEnabled)
                Toggle("Stock Watchlist (Yahoo Finance)", isOn: $appState.stocksEnabled)
            }
            Section("System Enhancements") {
                Toggle("Custom HUDs (replace volume HUD)", isOn: $appState.hudReplacementEnabled)
                    .onChange(of: appState.hudReplacementEnabled) { _, enabled in
                        UserDefaults.standard.set(enabled, forKey: "hudReplacementEnabled")
                        HUDService.shared.replacementSettingChanged(isEnabled: enabled)
                    }
                Text("Requires Accessibility to replace the keyboard volume and mute HUDs. Other volume controls may still show macOS’s HUD. When off, macOS handles the keys normally and Mac Notch’s custom HUDs are hidden.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Keystroke HUD and Window Snapping aren’t available yet and can’t be enabled from Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Features")
    }
}

// MARK: - Appearance Settings

struct AppearanceSettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Form {
            Section("Panel") {
                Picker("Background style", selection: $appState.backgroundStyle) {
                    ForEach(BackgroundStyle.allCases, id: \.self) { s in
                        Text(s.title).tag(s)
                    }
                }
                Slider(value: $appState.expandedWidth, in: 400...900, step: 10) {
                    Text("Width: \(Int(appState.expandedWidth))pt")
                }
                Slider(value: $appState.expandedHeight, in: 240...600, step: 10) {
                    Text("Height: \(Int(appState.expandedHeight))pt")
                }
                Slider(value: $appState.pillCornerRadius, in: 8...30) {
                    Text("Corner radius: \(Int(appState.pillCornerRadius))pt")
                }
            }
            Section("Weather") {
                Picker("Temperature unit", selection: $appState.weatherUnit) {
                    Text("Celsius (°C)").tag(WeatherUnit.celsius)
                    Text("Fahrenheit (°F)").tag(WeatherUnit.fahrenheit)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Appearance")
    }
}

// MARK: - Permissions Settings

struct PermissionsSettingsView: View {
    @StateObject private var pm = PermissionManager.shared

    var body: some View {
        Form {
            Section {
                Text("After enabling access, return to Mac Notch; it retries the global hotkey. If access still shows as unavailable, quit and reopen Mac Notch.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            PermRow(title: "Accessibility",
                    subtitle: "Required for global hotkeys and the custom volume HUD. On macOS 27, this is called Device Control and Data Access.",
                    icon: "accessibility",
                    statusText: pm.accessibilityGranted ? "Granted" : "Not granted",
                    granted: pm.accessibilityGranted,
                    actionTitle: pm.accessibilityGranted ? nil : "Grant Access",
                    action: { pm.requestAccessibility() })

            PermRow(title: "Microphone",
                    subtitle: "Used only by audio input features.",
                    icon: "mic.fill",
                    statusText: captureStatusText(pm.microphoneStatus),
                    granted: pm.microphoneStatus == .authorized,
                    actionTitle: captureActionTitle(pm.microphoneStatus),
                    action: {
                        if pm.microphoneStatus == .notDetermined {
                            Task { await pm.requestMicrophone() }
                        } else {
                            pm.openSystemSettings(for: .microphone)
                        }
                    })

            PermRow(title: "Screen Recording",
                    subtitle: "Required for the screenshot capture feature.",
                    icon: "video.fill",
                    statusText: pm.screenRecordingGranted ? "Granted" : "Not granted",
                    granted: pm.screenRecordingGranted,
                    actionTitle: pm.screenRecordingGranted ? nil : "Grant Access",
                    action: { pm.requestScreenRecording() })

            PermRow(title: "Camera",
                    subtitle: "Used only for the camera mirror view.",
                    icon: "camera.fill",
                    statusText: captureStatusText(pm.cameraStatus),
                    granted: pm.cameraStatus == .authorized,
                    actionTitle: captureActionTitle(pm.cameraStatus),
                    action: {
                        if pm.cameraStatus == .notDetermined {
                            Task { await pm.requestCamera() }
                        } else {
                            pm.openSystemSettings(for: .camera)
                        }
                    })

            PermRow(title: "Calendar",
                    subtitle: "Reads today's events for the agenda view.",
                    icon: "calendar",
                    statusText: eventStatusText(pm.calendarStatus),
                    granted: hasFullEventAccess(pm.calendarStatus),
                    actionTitle: eventActionTitle(pm.calendarStatus),
                    action: {
                        if pm.calendarStatus == .notDetermined || isWriteOnly(pm.calendarStatus) {
                            Task { await pm.requestCalendar() }
                        } else {
                            pm.openSystemSettings(for: .calendar)
                        }
                    })

            PermRow(title: "Reminders",
                    subtitle: "Reads and creates reminders.",
                    icon: "checkmark.circle.fill",
                    statusText: eventStatusText(pm.remindersStatus),
                    granted: hasFullEventAccess(pm.remindersStatus),
                    actionTitle: eventActionTitle(pm.remindersStatus),
                    action: {
                        if pm.remindersStatus == .notDetermined || isWriteOnly(pm.remindersStatus) {
                            Task { await pm.requestReminders() }
                        } else {
                            pm.openSystemSettings(for: .reminders)
                        }
                    })

            PermRow(title: "Location",
                    subtitle: "Used for local weather.",
                    icon: "location.fill",
                    statusText: locationStatusText(pm.locationStatus),
                    granted: hasLocationAccess(pm.locationStatus),
                    actionTitle: locationActionTitle(pm.locationStatus),
                    action: {
                        if pm.locationStatus == .notDetermined {
                            pm.requestLocation()
                        } else {
                            pm.openSystemSettings(for: .location)
                        }
                    })

            PermRow(title: "Notifications",
                    subtitle: "Used for timer alerts.",
                    icon: "bell.fill",
                    statusText: notificationStatusText(pm.notificationsStatus),
                    granted: hasNotificationAccess(pm.notificationsStatus),
                    actionTitle: notificationActionTitle(pm.notificationsStatus),
                    action: {
                        if pm.notificationsStatus == .notDetermined {
                            Task { await pm.requestNotifications() }
                        } else {
                            pm.openSystemSettings(for: .notifications)
                        }
                    })

            PermRow(title: "Automation",
                    subtitle: "Allow MacNotch in System Settings → Privacy & Security → Automation. Chrome and Chromium browsers need View → Developer → Allow JavaScript from Apple Events; Safari needs the same option under Develop.",
                    icon: "applescript.fill",
                    statusText: "Managed per app",
                    granted: false,
                    actionTitle: "Open Settings",
                    action: { pm.openSystemSettings(for: .automation) })
        }
        .formStyle(.grouped)
        .navigationTitle("Permissions")
        .onAppear { pm.refresh() }
        .task { await pm.refreshNotifications() }
        // TCC permissions can be changed in System Settings while this window is open.
        // Re-query when MacNotch becomes active again so the Grant button doesn't stay stale.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            pm.refresh()
            Task { await pm.refreshNotifications() }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            pm.refresh()
        }
    }
}

private func captureStatusText(_ status: AVAuthorizationStatus) -> String {
    switch status {
    case .authorized: return "Granted"
    case .notDetermined: return "Not requested"
    case .denied: return "Denied"
    case .restricted: return "Restricted"
    @unknown default: return "Unknown"
    }
}

private func captureActionTitle(_ status: AVAuthorizationStatus) -> String? {
    switch status {
    case .notDetermined: return "Request"
    case .denied: return "Open Settings"
    case .authorized, .restricted: return nil
    @unknown default: return "Open Settings"
    }
}

private func isWriteOnly(_ status: EKAuthorizationStatus) -> Bool {
    if #available(macOS 14.0, *) { return status == .writeOnly }
    return false
}

private func hasFullEventAccess(_ status: EKAuthorizationStatus) -> Bool {
    if #available(macOS 14.0, *) {
        return status == .fullAccess || status == .authorized
    }
    return status == .authorized
}

private func eventStatusText(_ status: EKAuthorizationStatus) -> String {
    if hasFullEventAccess(status) { return "Full access" }
    if isWriteOnly(status) { return "Write only" }
    switch status {
    case .notDetermined: return "Not requested"
    case .denied: return "Denied"
    case .restricted: return "Restricted"
    default: return "Unavailable"
    }
}

private func eventActionTitle(_ status: EKAuthorizationStatus) -> String? {
    if status == .notDetermined { return "Request" }
    if isWriteOnly(status) { return "Allow Full Access" }
    if status == .denied { return "Open Settings" }
    return nil
}

private func hasLocationAccess(_ status: CLAuthorizationStatus) -> Bool {
    status == .authorizedAlways
}

private func locationStatusText(_ status: CLAuthorizationStatus) -> String {
    switch status {
    case .authorizedAlways: return "Granted"
    case .notDetermined: return "Not requested"
    case .denied: return "Denied"
    case .restricted: return "Restricted"
    @unknown default: return "Unknown"
    }
}

private func locationActionTitle(_ status: CLAuthorizationStatus) -> String? {
    switch status {
    case .notDetermined: return "Request"
    case .denied: return "Open Settings"
    case .authorizedAlways, .restricted: return nil
    @unknown default: return "Open Settings"
    }
}

private func hasNotificationAccess(_ status: UNAuthorizationStatus) -> Bool {
    status == .authorized || status == .provisional
}

private func notificationStatusText(_ status: UNAuthorizationStatus) -> String {
    switch status {
    case .authorized, .provisional: return "Granted"
    case .notDetermined: return "Not requested"
    case .denied: return "Denied"
    @unknown default: return "Unavailable"
    }
}

private func notificationActionTitle(_ status: UNAuthorizationStatus) -> String? {
    switch status {
    case .notDetermined: return "Request"
    case .denied: return "Open Settings"
    case .authorized, .provisional: return nil
    @unknown default: return "Open Settings"
    }
}

struct PermRow: View {
    let title: String
    let subtitle: String
    let icon: String
    let statusText: String
    let granted: Bool
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label(statusText, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    Text(statusText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    if let actionTitle {
                        Button(actionTitle, action: action)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

// MARK: - About

struct AboutView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "circle.dotted")
                .font(.system(size: 64))
                .foregroundStyle(.white.opacity(0.7))
            Text("Mac Notch")
                .font(.system(size: 24, weight: .bold))
            Text("Version 1.0.0")
                .foregroundStyle(.secondary)
            Text("A Dynamic Island for macOS.\nBuilt with SwiftUI. Requires macOS 13+.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.system(size: 12))
            Divider()
            Text("Open-source libraries: none. Uses only Apple frameworks.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("Weather data: Open-Meteo.com (open source, no tracking, no API key).")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("About")
    }
}

// MARK: - LaunchAtLoginHelper

enum LaunchAtLoginHelper {
    static func setEnabled(_ enabled: Bool) {
        // SMAppService (macOS 13+) — preferred approach
        if #available(macOS 13.0, *) {
            let service = ServiceManagement.SMAppService.mainApp
            do {
                if enabled { try service.register() } else { try service.unregister() }
            } catch {
                print("[LaunchAtLogin] Error: \(error)")
            }
        }
    }
}

// ServiceManagement import shim
import ServiceManagement

// MARK: - Updates

private struct UpdateSettingsSection: View {
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $updates.automaticChecksEnabled)
                .disabled(updates.status == .unsupported)
            HStack {
                Text(statusText)
                    .foregroundStyle(.secondary)
                    .font(.caption)
                Spacer()
                if case .available = updates.status {
                    Button("Install Update") { updates.install() }
                } else {
                    Button("Check Now") { updates.check(userInitiated: true) }
                        .disabled(updates.status == .checking || updates.status == .installing
                            || updates.status == .unsupported)
                }
            }
            Text("Checks only ask api.github.com whether \(UpdateService.repository) has new commits. Nothing about you or your Mac is sent.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var statusText: String {
        let build = updates.shortCommit.map { "Build \($0)" } ?? "Unknown build"
        switch updates.status {
        case .idle: return build
        case .checking: return "\(build) · Checking…"
        case .upToDate: return "\(build) · Up to date"
        case .available(let count): return "\(build) · \(count) new change\(count == 1 ? "" : "s") available"
        case .installing: return "Installing update… the app will relaunch."
        case .failed(let message): return message
        case .unsupported: return "Updates work for builds made with build_and_run.sh."
        }
    }
}

// MARK: - Accessibility

private struct AccessibilitySettingsSection: View {
    @ObservedObject private var settings = AccessibilitySettings.shared

    var body: some View {
        Section("Accessibility") {
            Picker("Text size", selection: $settings.textSize) {
                ForEach(AccessibilitySettings.TextSize.allCases) { size in
                    Text(size.title).tag(size)
                }
            }
            Toggle("Increase contrast", isOn: $settings.increaseContrast)
            Text("Also follows Increase contrast in System Settings → Accessibility → Display.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Open the notch when the pointer rests on it", isOn: $settings.openOnHover)
            if settings.openOnHover {
                Slider(value: $settings.hoverDelay, in: 0.05...1.0, step: 0.05) {
                    Text("Hover delay: \(String(format: "%.2f", settings.hoverDelay)) s")
                }
                .accessibilityValue("\(String(format: "%.2f", settings.hoverDelay)) seconds")
            }
            Text("Keyboard: open with ⌃⌥Space or double-tap Shift. Then ← → switch tabs, ⌘1–⌘9 jump to a tab, Space plays or pauses on Music, and Esc closes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
