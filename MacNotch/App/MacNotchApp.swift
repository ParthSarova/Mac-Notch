// MacNotchApp.swift
// Entry point for Mac Notch — Dynamic Island for macOS
// Supports macOS 13 Ventura and later

import SwiftUI
import AppKit

@main
struct MacNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // We manage our own NSWindows in AppDelegate; no default window scene needed.
        if #available(macOS 15.0, *) {
            return Settings {
                SettingsView()
                    .environmentObject(AppState.shared)
            }
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
        } else {
            return Settings {
                SettingsView()
                    .environmentObject(AppState.shared)
            }
        }
    }
}
