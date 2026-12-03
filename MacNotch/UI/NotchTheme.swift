// NotchTheme.swift
// Colour identity for the panel: per-tab accents, the artwork palette, and
// the ambient glow behind the expanded notch.

import SwiftUI

extension NotchTab {
    /// Each tab has its own hue so the selected tab, its glow and its
    /// controls read at a glance instead of as ten identical grey icons.
    var accent: Color {
        switch self {
        case .music:     return Color(red: 1.00, green: 0.33, blue: 0.52)
        case .clipboard: return Color(red: 0.36, green: 0.62, blue: 1.00)
        case .shelf:     return Color(red: 1.00, green: 0.62, blue: 0.26)
        case .timers:    return Color(red: 1.00, green: 0.76, blue: 0.20)
        case .calendar:  return Color(red: 1.00, green: 0.38, blue: 0.34)
        case .system:    return Color(red: 0.30, green: 0.88, blue: 0.56)
        case .notes:     return Color(red: 1.00, green: 0.86, blue: 0.30)
        case .weather:   return Color(red: 0.34, green: 0.84, blue: 1.00)
        case .github:    return Color(red: 0.68, green: 0.52, blue: 1.00)
        case .camera:    return Color(red: 0.26, green: 0.86, blue: 0.80)
        case .launcher:  return Color(red: 0.50, green: 0.56, blue: 1.00)
        case .settings:  return Color(red: 0.72, green: 0.76, blue: 0.84)
        }
    }
}

extension MediaArtworkColor {
    var color: Color { Color(red: red, green: green, blue: blue) }
}

private struct NotchAccentKey: EnvironmentKey {
    static let defaultValue: Color = NotchTab.music.accent
}

extension EnvironmentValues {
    /// Accent of the tab being shown; module views use it for highlights.
    var notchAccent: Color {
        get { self[NotchAccentKey.self] }
        set { self[NotchAccentKey.self] = newValue }
    }
}

/// Dark panel with two soft colour pools, like light spilling from the content.
struct NotchAmbientBackground: View {
    let primary: Color
    let secondary: Color
    var useMaterial = false

    var body: some View {
        ZStack {
            if useMaterial {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.45)
            } else {
                Color.black
            }
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    RadialGradient(
                        colors: [primary.opacity(0.34), primary.opacity(0)],
                        center: UnitPoint(x: 0.12, y: 1.0),
                        startRadius: 0,
                        endRadius: max(size.width, size.height) * 0.62
                    )
                    RadialGradient(
                        colors: [secondary.opacity(0.22), secondary.opacity(0)],
                        center: UnitPoint(x: 0.95, y: 0.05),
                        startRadius: 0,
                        endRadius: max(size.width, size.height) * 0.5
                    )
                }
            }
            // A faint top sheen gives the black some depth.
            LinearGradient(
                colors: [.white.opacity(0.06), .clear],
                startPoint: .top,
                endPoint: .center
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The notch outline: a straight top edge flush with the screen, small concave
/// "shoulders" where it meets the menu bar, and rounded bottom corners — so the
/// open panel reads as the hardware notch stretching down, not a floating card.
struct NotchShape: Shape {
    /// Radius of the inward curves at the top corners (0 for none).
    var shoulderRadius: CGFloat
    /// Radius of the bottom corners.
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(shoulderRadius, bottomRadius) }
        set {
            shoulderRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let shoulder = min(max(shoulderRadius, 0), rect.width / 4, rect.height / 2)
        let bottom = min(max(bottomRadius, 0), (rect.width - shoulder * 2) / 2, rect.height - shoulder)
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Left shoulder curves inward from the screen edge into the body.
        path.addQuadCurve(
            to: CGPoint(x: left, y: rect.minY + shoulder),
            control: CGPoint(x: left, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: left, y: rect.maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: left + bottom, y: rect.maxY),
            control: CGPoint(x: left, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: right - bottom, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: right, y: rect.maxY - bottom),
            control: CGPoint(x: right, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: right, y: rect.minY + shoulder))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: right, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

enum NotchMetrics {
    static let expandedShoulder: CGFloat = 14
    static let expandedBottomRadius: CGFloat = 28
    static let collapsedShoulder: CGFloat = 6
    static let collapsedBottomRadius: CGFloat = 12
}
