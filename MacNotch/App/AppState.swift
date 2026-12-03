// AppState.swift
// Global observable state root — shared across all modules.

import SwiftUI
import Combine
import Security

/// Centralised app state. Modules observe only the slices they need.
final class AppState: ObservableObject {

    static let shared = AppState()

    /// Developer option: `open MacNotch.app --args -MNPreviewTab music` opens the
    /// panel on that tab and keeps it open (for screenshots while designing).
    /// Launch arguments are not persisted, so normal launches are unaffected.
    /// Developer option: `--args -MNPreviewIntro YES` replays the launch intro in a loop.
    static let previewIntro = UserDefaults.standard.bool(forKey: "MNPreviewIntro")
    static let previewTab: NotchTab? = UserDefaults.standard.string(forKey: "MNPreviewTab").flatMap(NotchTab.init(rawValue:))
    private let defaults = UserDefaults.standard

    // MARK: - Notch / Pill
    @Published var hasPhysicalNotch: Bool = false
    @Published var isExpanded: Bool = false
    @Published var isShowingStartupIntro: Bool = false
    @Published var activeTab: NotchTab = .music
    @Published var expandedHeight: CGFloat = 300
    @Published var expandedWidth: CGFloat = 600
    @Published var pillCornerRadius: CGFloat = 20
    @Published var accentColor: Color = .white
    @Published var backgroundStyle: BackgroundStyle = .solidDark

    // MARK: - General
    @Published var showInDock: Bool = false
    @Published var launchAtLogin: Bool = false
    @Published var keepAwakeEnabled: Bool = false

    // MARK: - Feature Toggles (all off by default — opt-in)
    @Published var musicEnabled: Bool = true
    @Published var clipboardEnabled: Bool = true
    @Published var shelfEnabled: Bool = true
    @Published var timersEnabled: Bool = true
    @Published var calendarEnabled: Bool = true
    @Published var weatherEnabled: Bool = false  // requires location
    @Published var systemStatsEnabled: Bool = true
    @Published var notificationsEnabled: Bool = false  // requires permission
    @Published var cameraEnabled: Bool = false  // requires camera permission
    @Published var githubEnabled: Bool = false  // opt-in, network
    @Published var stocksEnabled: Bool = false   // opt-in, network
    @Published var hudReplacementEnabled: Bool = true

    // MARK: - Clipboard
    @Published var clipboardHistoryLimit: Int = 100
    @Published var clipboardPersist: Bool = true
    @Published var clipboardCaptureSound: Bool = false
    @Published var clipboardIgnoredApps: [String] = []

    // MARK: - Timers
    @Published var pomodoroDuration: Int = 25   // minutes
    @Published var pomodoroBreak: Int = 5
    @Published var currentTimerState: TimerModuleState = .idle

    // MARK: - Weather
    @Published var weatherLocation: String = ""
    @Published var weatherUnit: WeatherUnit = .celsius

    // MARK: - GitHub
    @Published var githubToken: String = ""
    @Published var githubTokenStorageError: String?
    @Published var githubRepos: [String] = []

    // MARK: - Stocks
    @Published var stockSymbols: [String] = ["AAPL", "GOOGL"]

    // MARK: - Hotkeys
    @Published var globalHotkey: HotkeyConfig = .init(key: .space, modifiers: [.control, .option])

    /// A countdown or Pomodoro is running (shown in the closed-notch pill).
    var hasActiveCountdown: Bool {
        switch currentTimerState {
        case .countdown, .pomodoro: return true
        default: return false
        }
    }

    /// Tabs enabled in settings, in display order.
    var visibleTabs: [NotchTab] {
        NotchTab.allCases.filter { tab in
            switch tab {
            case .music:     return musicEnabled
            case .clipboard: return clipboardEnabled
            case .shelf:     return shelfEnabled
            case .timers:    return timersEnabled
            case .calendar:  return calendarEnabled
            case .system:    return systemStatsEnabled
            case .notes:     return true
            case .weather:   return weatherEnabled
            case .github:    return githubEnabled
            case .camera:    return cameraEnabled
            case .launcher:  return true
            case .settings:  return true
            }
        }
    }

    // MARK: - Persistence (light UserDefaults — heavy data in dedicated stores)
    private init() { loadFromDefaults() }

    private func loadFromDefaults() {
        if let tab = defaults.string(forKey: "activeTab"),
           let t = NotchTab(rawValue: tab) { activeTab = t }
        showInDock = defaults.bool(forKey: "showInDock")
        keepAwakeEnabled = defaults.bool(forKey: "keepAwakeEnabled")
        hudReplacementEnabled = defaults.object(forKey: "hudReplacementEnabled") as? Bool ?? true
        musicEnabled = defaults.object(forKey: "musicEnabled") as? Bool ?? true
        clipboardEnabled = defaults.object(forKey: "clipboardEnabled") as? Bool ?? true
        clipboardHistoryLimit = defaults.integer(forKey: "clipboardHistoryLimit").nonZero ?? 100
        pomodoroBreak = defaults.integer(forKey: "pomodoroBreak").nonZero ?? 5
        pomodoroDuration = defaults.integer(forKey: "pomodoroDuration").nonZero ?? 25
        let legacyGitHubToken = defaults.string(forKey: "githubToken") ?? ""
        if let keychainToken = GitHubCredentialStore.load() {
            githubToken = keychainToken
            defaults.removeObject(forKey: "githubToken")
        } else if !legacyGitHubToken.isEmpty {
            if GitHubCredentialStore.store(legacyGitHubToken) {
                githubToken = legacyGitHubToken
                defaults.removeObject(forKey: "githubToken")
            } else {
                githubTokenStorageError = "Could not move the saved GitHub token into Keychain. Re-enter it in GitHub settings."
            }
        }
        githubRepos = defaults.stringArray(forKey: "githubRepos") ?? []
        stockSymbols = defaults.stringArray(forKey: "stockSymbols") ?? ["AAPL", "GOOGL"]
        weatherEnabled = defaults.bool(forKey: "weatherEnabled")
        weatherLocation = defaults.string(forKey: "weatherLocation") ?? ""
    }

    func save() {
        defaults.set(activeTab.rawValue, forKey: "activeTab")
        defaults.set(showInDock, forKey: "showInDock")
        defaults.set(keepAwakeEnabled, forKey: "keepAwakeEnabled")
        defaults.set(hudReplacementEnabled, forKey: "hudReplacementEnabled")
        defaults.set(musicEnabled, forKey: "musicEnabled")
        defaults.set(clipboardEnabled, forKey: "clipboardEnabled")
        defaults.set(clipboardHistoryLimit, forKey: "clipboardHistoryLimit")
        defaults.set(pomodoroBreak, forKey: "pomodoroBreak")
        defaults.set(pomodoroDuration, forKey: "pomodoroDuration")
        defaults.set(githubRepos, forKey: "githubRepos")
        defaults.set(stockSymbols, forKey: "stockSymbols")
        defaults.set(weatherEnabled, forKey: "weatherEnabled")
        defaults.set(weatherLocation, forKey: "weatherLocation")
    }

    @discardableResult
    func storeGitHubToken(_ token: String) -> Bool {
        guard GitHubCredentialStore.store(token) else {
            githubTokenStorageError = "Could not save the GitHub token to Keychain. No token was saved."
            return false
        }
        githubToken = token
        githubTokenStorageError = nil
        defaults.removeObject(forKey: "githubToken")
        return true
    }
}

private enum GitHubCredentialStore {
    private static let service = "com.macnotch.app.github"
    private static let account = "personal-access-token"

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func store(_ token: String) -> Bool {
        let key: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        guard !token.isEmpty else {
            let status = SecItemDelete(key as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }

        let value: [String: Any] = [kSecValueData as String: Data(token.utf8)]
        let updateStatus = SecItemUpdate(key as CFDictionary, value as CFDictionary)
        guard updateStatus == errSecItemNotFound else { return updateStatus == errSecSuccess }

        var item = key
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: - Supporting Types

enum NotchTab: String, CaseIterable, Identifiable {
    case music, clipboard, shelf, timers, calendar, system, notes, weather, github, camera, launcher, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .music: return "Music"
        case .clipboard: return "Clipboard"
        case .shelf: return "Shelf"
        case .timers: return "Timers"
        case .calendar: return "Calendar"
        case .system: return "System"
        case .notes: return "Notes"
        case .weather: return "Weather"
        case .github: return "GitHub"
        case .camera: return "Camera"
        case .launcher: return "Launcher"
        case .settings: return "Settings"
        }
    }
    var iconName: String {
        switch self {
        case .music: return "music.note"
        case .clipboard: return "doc.on.clipboard"
        case .shelf: return "tray.2"
        case .timers: return "timer"
        case .calendar: return "calendar"
        case .system: return "cpu"
        case .notes: return "note.text"
        case .weather: return "cloud.sun"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .camera: return "camera"
        case .launcher: return "square.grid.2x2.fill"
        case .settings: return "gear"
        }
    }
}

enum BackgroundStyle: String, CaseIterable {
    case vibrancy, solidDark, solidLight, custom
    var title: String { rawValue.capitalized }
}

enum WeatherUnit: String, CaseIterable {
    case celsius = "C"
    case fahrenheit = "F"
}

struct HotkeyConfig {
    var key: HotkeyKey
    var modifiers: NSEvent.ModifierFlags
}

enum HotkeyKey: String {
    case space = "Space"
    case f1 = "F1"
    case backslash = "\\"
}

enum TimerModuleState {
    case idle, countdown(end: Date), stopwatch(start: Date), pomodoro(end: Date, phase: PomodoroPhase)
}

enum PomodoroPhase {
    case focus, shortBreak, longBreak
}

// MARK: - Helpers
private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
