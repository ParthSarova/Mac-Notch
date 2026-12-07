// AppDelegate.swift
// NSApplication lifecycle, window bootstrap, and global hotkey registration.

import AppKit
import SwiftUI
import Combine
import CoreText

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// SwiftUI's delegate adaptor means `NSApp.delegate` isn't this class, so
    /// keep a direct reference for the few places that need it.
    private(set) static weak var current: AppDelegate?

    // MARK: - Owned objects
    private var notchWindowController: NotchWindowController?
    private var nowPlayingOverlayController: NowPlayingOverlayWindowController?
    private var pillWindowController: PillWindowController?
    private var statusItem: NSStatusItem?
    private var cancelBag = Set<AnyCancellable>()
    private var workspaceObservers: [NSObjectProtocol] = []

    // MARK: - applicationDidFinishLaunching
    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.current = self
        // Prevent the app from showing a dock icon by default (can be toggled in settings)
        applyActivationPolicy()
        // Always start in Now Playing, regardless of the last tab used.
        AppState.shared.activeTab = .music

        // Detect whether this Mac has a physical notch
        let hasNotch = NotchDetector.hasPhysicalNotch()
        AppState.shared.hasPhysicalNotch = hasNotch
        _ = AudioService.shared // Observe system output changes for the animated volume HUD.
        Task { @MainActor in
            MediaRemoteService.shared.startMonitoring()
        }
        registerStartupFont()
        AppState.shared.isShowingStartupIntro = true

        // Initialize Dynamic Island
        notchWindowController = NotchWindowController()
        notchWindowController?.showWindow(nil)
        notchWindowController?.window?.orderFrontRegardless()
        nowPlayingOverlayController = NowPlayingOverlayWindowController()
        if let previewHUD = UserDefaults.standard.string(forKey: "MNPreviewHUD") {
            // Developer option: `--args -MNPreviewHUD volume|charging` replays that
            // overlay with sample values, for screenshots while designing.
            var step = 0
            Timer.scheduledTimer(withTimeInterval: previewHUD == "charging" ? 4.5 : 0.9, repeats: true) { _ in
                MainActor.assumeIsolated {
                    step += 1
                    if previewHUD == "charging" {
                        HUDService.shared.showChargingHUD(batteryPercent: 46, isCharging: true, minutesToFull: 84)
                    } else {
                        let levels: [Float] = [0.5, 0.5625, 0.625, 0.6875, 0.625, 0.5625, 0]
                        HUDService.shared.showVolumeHUD(level: levels[step % levels.count])
                    }
                }
            }
        }
        if AppState.previewIntro {
            // Developer option: replay the intro every few seconds for screenshots.
            Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { _ in
                AppState.shared.isShowingStartupIntro = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    AppState.shared.isShowingStartupIntro = true
                }
            }
        } else {
        DispatchQueue.main.asyncAfter(
            deadline: .now() + AnimationConstants.startupIntroDuration + 0.1
        ) { [weak self] in
            self?.notchWindowController?.expand()
            AppState.shared.isShowingStartupIntro = false
            if let previewTab = AppState.previewTab { AppState.shared.activeTab = previewTab }
        }
        }

        // Status-bar item for quick access and settings
        setupStatusItem()

        // Global hotkey (default: ⌃⌥Space) to open/close
        GlobalHotKeyService.shared.register()

        // Wire up expand/collapse notifications from NotchViewModel
        NotificationCenter.default.addObserver(self, selector: #selector(handleExpand),
                                               name: Notification.Name("NotchShouldExpand"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleCollapse),
                                               name: Notification.Name("NotchShouldCollapse"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleToggle),
                                               name: Notification.Name("NotchToggle"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKnock),
                                               name: Notification.Name("NotchKnock"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyboardExpand),
                                               name: Notification.Name("NotchShouldExpandWithFocus"), object: nil)

        // Observe AppState for dock-icon toggle
        AppState.shared.$showInDock
            .dropFirst()
            .sink { [weak self] show in
                self?.applyActivationPolicy(forceDock: show)
            }
            .store(in: &cancelBag)

        // Keep Awake auto-restore
        if AppState.shared.keepAwakeEnabled {
            KeepAwakeService.shared.enable(duration: nil)
        }

        installWorkspaceLifecycleObservers()
        Task { @MainActor in UpdateService.shared.start() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Accessibility may be granted in System Settings while MacNotch is
        // running. Re-read the state and retry the event tap when the user returns.
        GlobalHotKeyService.shared.register()
        PermissionManager.shared.refresh()
        Task { @MainActor in
            MediaRemoteService.shared.refresh()
        }
    }

    private func registerStartupFont() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let fontURL = bundle.url(
            forResource: "AlexBrush-Regular",
            withExtension: "ttf",
            subdirectory: "Fonts"
        ) else { return }
        CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
    }

    @objc private func handleExpand() {
        notchWindowController?.expand()
    }

    @objc private func handleCollapse() {
        notchWindowController?.collapse()
    }

    /// Hotkey, double-Shift and menu opens come from the keyboard: take focus.
    @objc private func handleToggle() {
        if AppState.shared.isExpanded {
            handleCollapse()
        } else {
            notchWindowController?.expand(focus: true)
        }
    }

    @objc private func handleKeyboardExpand() {
        notchWindowController?.expand(focus: true)
    }

    @objc private func handleKnock() {
        handleToggle()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Passing through volume keys again restores the native macOS HUD.
        GlobalHotKeyService.shared.unregister()
        let workspaceNotificationCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspaceNotificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
    }

    private func installWorkspaceLifecycleObservers() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                GlobalHotKeyService.shared.unregister()
            }
        )
        workspaceObservers.append(
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self else { return }
                    self.notchWindowController?.resynchronizeGeometry()
                    self.nowPlayingOverlayController?.resynchronizeGeometry()
                    GlobalHotKeyService.shared.register()
                }
            }
        )
    }

    // MARK: - Activation Policy
    private func applyActivationPolicy(forceDock: Bool? = nil) {
        let show = forceDock ?? AppState.shared.showInDock
        NSApp.setActivationPolicy(show ? .regular : .accessory)
    }

    // MARK: - Status Bar
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // macOS remembers a hidden status item; it is only hidden while the pill
        // shows, so always start visible (e.g. if the app quit mid-pill).
        statusItem?.isVisible = true
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "circle.dotted", accessibilityDescription: "Mac Notch")
            button.action = #selector(statusItemClicked)
            button.target = self
        }
    }

    /// Hidden while the closed-notch pill covers the spot beside the notch.
    func setStatusItemVisible(_ visible: Bool) {
        guard let statusItem, statusItem.isVisible != visible else { return }
        statusItem.isVisible = visible
    }

    @objc private func statusItemClicked() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open Mac Notch", action: #selector(openNotch), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Command Palette…", action: #selector(openCommandPalette), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        let keepAwakeItem = NSMenuItem(
            title: AppState.shared.keepAwakeEnabled ? "Disable Keep Awake" : "Enable Keep Awake",
            action: #selector(toggleKeepAwake),
            keyEquivalent: ""
        )
        menu.addItem(keepAwakeItem)
        menu.addItem(.separator())
        for item in updateMenuItems() { menu.addItem(item) }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Mac Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        // Make all menu items use self as target
        for item in menu.items { item.target = self }

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil  // Reset so next click shows menu fresh
    }

    private func updateMenuItems() -> [NSMenuItem] {
        let updates = MainActor.assumeIsolated { UpdateService.shared }
        let status = MainActor.assumeIsolated { updates.status }
        func item(_ title: String, _ action: Selector?) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.isEnabled = action != nil
            return item
        }
        switch status {
        case .available(let newCommits):
            let noun = newCommits == 1 ? "change" : "changes"
            return [item("Install Update (\(newCommits) new \(noun))…", #selector(installUpdate))]
        case .checking:
            return [item("Checking for Updates…", nil)]
        case .installing:
            return [item("Installing Update…", nil)]
        case .upToDate:
            return [item("Mac Notch is up to date", nil), item("Check for Updates…", #selector(checkForUpdates))]
        case .failed(let message):
            let failure = item("Update check failed", nil)
            failure.toolTip = message
            return [failure, item("Check for Updates…", #selector(checkForUpdates)), item("Show Update Log", #selector(showUpdateLog))]
        case .unsupported:
            return [item("Updates: build with build_and_run.sh", nil)]
        case .idle:
            return [item("Check for Updates…", #selector(checkForUpdates))]
        }
    }

    @MainActor @objc private func checkForUpdates() {
        UpdateService.shared.check(userInitiated: true)
    }

    @MainActor @objc private func installUpdate() {
        UpdateService.shared.install()
    }

    @MainActor @objc private func showUpdateLog() {
        UpdateService.shared.revealLog()
    }

    @objc private func openNotch() {
        notchWindowController?.expand(focus: true)
    }

    @MainActor @objc private func openCommandPalette() {
        notchWindowController?.expand(focus: true)
        CommandPaletteService.shared.show()
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    @objc private func toggleKeepAwake() {
        AppState.shared.keepAwakeEnabled.toggle()
        if AppState.shared.keepAwakeEnabled {
            KeepAwakeService.shared.enable(duration: nil)
        } else {
            KeepAwakeService.shared.disable()
        }
    }
}
