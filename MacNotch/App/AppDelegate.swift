// AppDelegate.swift
// NSApplication lifecycle, window bootstrap, and global hotkey registration.

import AppKit
import SwiftUI
import Combine
import CoreText

final class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: - Owned objects
    private var notchWindowController: NotchWindowController?
    private var nowPlayingOverlayController: NowPlayingOverlayWindowController?
    private var pillWindowController: PillWindowController?
    private var statusItem: NSStatusItem?
    private var cancelBag = Set<AnyCancellable>()
    private var workspaceObservers: [NSObjectProtocol] = []

    // MARK: - applicationDidFinishLaunching
    func applicationDidFinishLaunching(_ notification: Notification) {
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
        DispatchQueue.main.asyncAfter(
            deadline: .now() + AnimationConstants.startupIntroDuration + 0.1
        ) { [weak self] in
            self?.notchWindowController?.expand()
            AppState.shared.isShowingStartupIntro = false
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

    @objc private func handleToggle() {
        if AppState.shared.isExpanded {
            handleCollapse()
        } else {
            handleExpand()
        }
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
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "circle.dotted", accessibilityDescription: "Mac Notch")
            button.action = #selector(statusItemClicked)
            button.target = self
        }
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
        menu.addItem(NSMenuItem(title: "Quit Mac Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        // Make all menu items use self as target
        for item in menu.items { item.target = self }

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil  // Reset so next click shows menu fresh
    }

    @objc private func openNotch() {
        notchWindowController?.expand()
    }

    @MainActor @objc private func openCommandPalette() {
        notchWindowController?.expand()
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
