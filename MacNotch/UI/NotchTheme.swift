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

// MARK: - Shared building blocks for tab content

/// Glass card used by every tab: faint fill, hairline edge, optional colour wash.
struct NotchCardModifier: ViewModifier {
    var tint: Color?
    var padding: CGFloat
    var cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(Color.white.opacity(0.055))
                    if let tint {
                        shape.fill(
                            LinearGradient(
                                colors: [tint.opacity(0.2), tint.opacity(0.04)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                    shape.stroke(Color.white.opacity(0.08), lineWidth: 0.7)
                }
            }
    }
}

extension View {
    func notchCard(tint: Color? = nil, padding: CGFloat = 12, cornerRadius: CGFloat = 16) -> some View {
        modifier(NotchCardModifier(tint: tint, padding: padding, cornerRadius: cornerRadius))
    }
}

/// Coloured rounded-square icon, like Settings app badges.
struct IconBadge: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: systemName)
            .font(.notch(size: size * 0.46, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                    .fill(tint.opacity(0.18))
            )
            .accessibilityHidden(true)
    }
}

/// Small uppercase label above a group of content.
struct SectionLabel: View {
    let text: String
    var tint: Color?

    var body: some View {
        Text(text.uppercased())
            .font(.notch(size: 10, weight: .bold, design: .rounded))
            .tracking(1.1)
            .foregroundStyle(tint ?? .white.opacity(notchTextOpacity(0.62)))
    }
}

/// Progress ring with a colour gradient and a soft glow.
struct GlowRing: View {
    let progress: Double
    let tint: Color
    var lineWidth: CGFloat = 8

    var body: some View {
        let clamped = progress.isFinite ? min(max(progress, 0), 1) : 0
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    AngularGradient(
                        colors: [tint.opacity(0.55), tint],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * max(clamped, 0.01))
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.55), radius: lineWidth)
        }
        .animation(.easeInOut(duration: 0.4), value: clamped)
    }
}

/// The main action in a tab: white circle with a dark glyph and an accent glow.
struct PrimaryCircleLabel: View {
    let systemName: String
    var tint: Color
    var size: CGFloat = 46

    var body: some View {
        Image(systemName: systemName)
            .font(.notch(size: size * 0.42, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.white))
            .shadow(color: tint.opacity(0.6), radius: 12)
            .contentTransition(.symbolEffect(.replace))
    }
}

/// Secondary round control.
struct SecondaryCircleLabel: View {
    let systemName: String
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: systemName)
            .font(.notch(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white.opacity(notchTextOpacity(0.85)))
            .frame(width: size, height: size)
            .background(Circle().fill(Color.white.opacity(0.09)))
    }
}

/// Capsule segmented control whose selection slides and takes the tab colour.
struct NotchSegmentedPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var tint: Color
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isSelected = option.value == selection
                Button {
                    withAnimation(AnimationConstants.snappy) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.notch(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? tint : .white.opacity(notchTextOpacity(0.65)))
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(tint.opacity(0.2))
                                    .matchedGeometryEffect(id: "segment", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }
}

/// Small selectable capsule, e.g. a timer preset.
struct NotchChip: View {
    let title: String
    var isSelected = false
    var tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.notch(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(isSelected ? .black : .white.opacity(notchTextOpacity(0.8)))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(isSelected ? tint : Color.white.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Friendly empty state used across tabs.
struct NotchEmptyState: View {
    let systemName: String
    let title: String
    var message: String?
    var tint: Color

    var body: some View {
        VStack(spacing: 10) {
            IconBadge(systemName: systemName, tint: tint, size: 48)
                .shadow(color: tint.opacity(0.4), radius: 14)
            Text(title)
                .font(.notch(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            if let message {
                Text(message)
                    .font(.notch(size: 12))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
