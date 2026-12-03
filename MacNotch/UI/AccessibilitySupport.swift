// AccessibilitySupport.swift
// Text size, contrast and hover preferences shared by every notch view.

import AppKit
import Combine
import SwiftUI

/// User-adjustable accessibility preferences. Persisted immediately.
final class AccessibilitySettings: ObservableObject {
    static let shared = AccessibilitySettings()

    enum TextSize: String, CaseIterable, Identifiable {
        case standard, large, extraLarge

        var id: String { rawValue }

        var title: String {
            switch self {
            case .standard: return "Default"
            case .large: return "Large"
            case .extraLarge: return "Extra Large"
            }
        }

        var scale: CGFloat {
            switch self {
            case .standard: return 1
            case .large: return 1.15
            case .extraLarge: return 1.3
            }
        }
    }

    @Published var textSize: TextSize {
        didSet { defaults.set(textSize.rawValue, forKey: Keys.textSize); bumpRevision() }
    }
    /// App-level "Increase contrast", combined with the macOS setting of the same name.
    @Published var increaseContrast: Bool {
        didSet { defaults.set(increaseContrast, forKey: Keys.increaseContrast); bumpRevision() }
    }
    @Published var openOnHover: Bool {
        didSet { defaults.set(openOnHover, forKey: Keys.openOnHover) }
    }
    /// Seconds the pointer must rest on the notch before it opens.
    @Published var hoverDelay: Double {
        didSet { defaults.set(hoverDelay, forKey: Keys.hoverDelay) }
    }
    /// Changes whenever text size or contrast changes, so views built with the
    /// static helpers below can be rebuilt with `.id(revision)`.
    @Published private(set) var revision = 0

    private let defaults = UserDefaults.standard
    private var systemContrastObserver: NSObjectProtocol?

    private enum Keys {
        static let textSize = "accessibility.textSize"
        static let increaseContrast = "accessibility.increaseContrast"
        static let openOnHover = "accessibility.openOnHover"
        static let hoverDelay = "accessibility.hoverDelay"
    }

    private init() {
        textSize = TextSize(rawValue: defaults.string(forKey: Keys.textSize) ?? "") ?? .standard
        increaseContrast = defaults.bool(forKey: Keys.increaseContrast)
        openOnHover = defaults.object(forKey: Keys.openOnHover) as? Bool ?? true
        hoverDelay = defaults.object(forKey: Keys.hoverDelay) as? Double ?? 0.15
        systemContrastObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.bumpRevision()
        }
    }

    /// macOS Reduce Motion: skip decorative movement such as the song peek.
    var reduceMotionPreferred: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var effectiveIncreaseContrast: Bool {
        increaseContrast || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    private func bumpRevision() {
        revision &+= 1
    }
}

/// Smallest text size the notch uses; 8–9 pt labels were hard to read.
private let minimumNotchFontSize: CGFloat = 10

extension Font {
    /// System font scaled by the user's text size. Large display numbers grow
    /// half as much so they still fit their fixed-size layouts.
    static func notch(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let scale = AccessibilitySettings.shared.textSize.scale
        let effectiveScale = size >= 20 ? 1 + (scale - 1) / 2 : scale
        return .system(size: max(size * effectiveScale, minimumNotchFontSize), weight: weight, design: design)
    }
}

/// Opacity for white text on the dark panel. Faint secondary text is raised to a
/// readable level (≈4.5:1 against the panel) and pushed further with Increase Contrast.
func notchTextOpacity(_ requested: Double) -> Double {
    let floor = AccessibilitySettings.shared.effectiveIncreaseContrast ? 0.85 : 0.6
    return max(requested, floor)
}
