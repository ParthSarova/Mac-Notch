// KeepAwakeService.swift
// Prevents sleep using IOKit power assertions (public API).

import Foundation
import IOKit.pwr_mgt

final class KeepAwakeService {
    static let shared = KeepAwakeService()

    private var assertionID: IOPMAssertionID = 0
    private var shutoffTimer: Timer?

    private init() {}

    /// Enable keep-awake. Pass `duration` in seconds, or `nil` for indefinite.
    func enable(duration: TimeInterval?) {
        disable() // Clear any existing assertion
        let reason = "Mac Notch Keep Awake" as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &assertionID
        )
        guard result == kIOReturnSuccess else {
            print("[KeepAwake] Failed to create assertion: \(result)")
            return
        }
        if let duration {
            shutoffTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
                self?.disable()
                DispatchQueue.main.async { AppState.shared.keepAwakeEnabled = false }
            }
        }
    }

    func disable() {
        if assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
        shutoffTimer?.invalidate()
        shutoffTimer = nil
    }
}
