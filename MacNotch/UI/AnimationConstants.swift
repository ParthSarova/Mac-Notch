// AnimationConstants.swift
// Single source of truth for all animation parameters.

import SwiftUI

enum AnimationConstants {

    // MARK: - Durations
    static let expandDuration: Double = 0.38
    static let notchExpandDuration: Double = 0.27
    static let collapseDuration: Double = 0.28
    static let indicatorPulseDuration: Double = 0.6
    static let tabSwitchDuration: Double = 0.22
    static let startupIntroDuration: Double = 2.45

    // MARK: - Spring animations
    static var expand: Animation {
        .spring(response: 0.30, dampingFraction: 0.78)
    }
    static var collapse: Animation {
        .spring(response: 0.32, dampingFraction: 0.88)
    }
    static var snappy: Animation {
        .spring(response: 0.28, dampingFraction: 0.82)
    }
    static var indicator: Animation {
        .easeInOut(duration: indicatorPulseDuration).repeatForever(autoreverses: true)
    }

    // MARK: - Reduced Motion
    static func respectsReducedMotion(_ animation: Animation) -> Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .linear(duration: 0.01)
            : animation
    }
}
