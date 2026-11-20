// SettingsWindowController.swift
// Dedicated native settings window controller.
// Prevents unrecognized selector crashes and provides a polished native macOS Preferences window.

import AppKit
import SwiftUI

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "Mac Notch Settings"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let settingsView = SettingsView()
            .environmentObject(AppState.shared)
        window.contentView = WindowContentHost.container(
            for: settingsView,
            size: NSSize(width: 700, height: 480),
            ignoringSafeArea: false
        )

        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        guard let window = window else { return }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
