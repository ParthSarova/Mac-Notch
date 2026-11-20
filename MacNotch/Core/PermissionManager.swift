// PermissionManager.swift
// Centralised permission requests — always explains why before asking.

import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import CoreLocation
import EventKit
import Contacts
import UserNotifications

@MainActor
final class PermissionManager: ObservableObject {
    static let shared = PermissionManager()

    @Published var microphoneStatus: AVAuthorizationStatus = .notDetermined
    @Published var cameraStatus: AVAuthorizationStatus = .notDetermined
    @Published var calendarStatus: EKAuthorizationStatus = .notDetermined
    @Published var remindersStatus: EKAuthorizationStatus = .notDetermined
    @Published var accessibilityGranted: Bool = false
    @Published var screenRecordingGranted: Bool = false
    @Published var locationStatus: CLAuthorizationStatus = .notDetermined
    @Published var notificationsStatus: UNAuthorizationStatus = .notDetermined

    private let eventStore = EKEventStore()
    private let locationManager = CLLocationManager()

    private init() { refresh() }

    func refresh() {
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        if microphoneStatus != microphone { microphoneStatus = microphone }
        if cameraStatus != camera { cameraStatus = camera }
        let calendar = EKEventStore.authorizationStatus(for: .event)
        let reminders = EKEventStore.authorizationStatus(for: .reminder)
        if calendarStatus != calendar { calendarStatus = calendar }
        if remindersStatus != reminders { remindersStatus = reminders }
        // AXIsProcessTrusted can return a false negative on macOS 27 even while
        // Device Control and Data Access is enabled. The live event tap verifies
        // the capability MacNotch actually needs for its global hotkeys.
        let accessibility = AXIsProcessTrusted() || GlobalHotKeyService.shared.hasWorkingEventTap
        let screenRecording = CGPreflightScreenCaptureAccess()
        let location = locationManager.authorizationStatus
        if accessibilityGranted != accessibility { accessibilityGranted = accessibility }
        if screenRecordingGranted != screenRecording { screenRecordingGranted = screenRecording }
        if locationStatus != location { locationStatus = location }
    }

    func refreshNotifications() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if notificationsStatus != settings.authorizationStatus {
            notificationsStatus = settings.authorizationStatus
        }
    }

    // MARK: - Request helpers

    func requestAccessibility() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        GlobalHotKeyService.shared.register()
        refresh()
        if !accessibilityGranted {
            openSystemSettings(for: .accessibility)
        }
    }

    func requestScreenRecording() {
        screenRecordingGranted = CGRequestScreenCaptureAccess()
        if !screenRecordingGranted {
            openSystemSettings(for: .screenRecording)
        }
    }

    func requestLocation() {
        locationManager.requestWhenInUseAuthorization()
        refresh()
    }

    func requestNotifications() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            print("[Permissions] Notification authorization failed: \(error)")
        }
        await refreshNotifications()
        return notificationsStatus == .authorized || notificationsStatus == .provisional
    }

    func requestCamera() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        return granted
    }

    func requestMicrophone() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        return granted
    }

    func requestCalendar() async -> Bool {
        do {
            if #available(macOS 14.0, *) {
                let granted = try await eventStore.requestFullAccessToEvents()
                calendarStatus = EKEventStore.authorizationStatus(for: .event)
                return granted
            } else {
                let granted = try await eventStore.requestAccess(to: .event)
                calendarStatus = EKEventStore.authorizationStatus(for: .event)
                return granted
            }
        } catch {
            refresh()
            return false
        }
    }

    func requestReminders() async -> Bool {
        do {
            if #available(macOS 14.0, *) {
                let granted = try await eventStore.requestFullAccessToReminders()
                remindersStatus = EKEventStore.authorizationStatus(for: .reminder)
                return granted
            } else {
                let granted = try await eventStore.requestAccess(to: .reminder)
                remindersStatus = EKEventStore.authorizationStatus(for: .reminder)
                return granted
            }
        } catch {
            refresh()
            return false
        }
    }

    /// Open System Settings to the relevant pane when permission is denied.
    func openSystemSettings(for pane: SettingsPane) {
        let url: URL
        switch pane {
        case .accessibility:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .screenRecording:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .camera:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!
        case .microphone:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        case .calendar:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!
        case .reminders:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!
        case .notifications:
            url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        case .location:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
        case .automation:
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
        }
        NSWorkspace.shared.open(url)
    }

    enum SettingsPane {
        case accessibility, screenRecording, camera, microphone, calendar, reminders, notifications, location, automation
    }
}
