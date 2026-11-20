// HUDService.swift
// Animated volume, brightness, and charging overlays.

import AppKit
import Combine
import CoreAudio
import SwiftUI

enum CustomHUDKind: Equatable {
    case volume
    case brightness
    case charging
}

@MainActor
final class HUDService: ObservableObject {
    static let shared = HUDService()

    @Published private(set) var kind: CustomHUDKind?
    @Published private(set) var isVisible = false
    @Published private(set) var volumeLevel = 0.5
    @Published private(set) var isVolumeMuted = false
    @Published private(set) var brightnessLevel = 0.5
    @Published private(set) var batteryPercent = 0
    @Published private(set) var isCharging = false

    private var hudWindow: NSPanel?
    private var hideTimer: Timer?

    private init() {}

    func showVolumeHUD(level: Float, isMuted: Bool? = nil) {
        guard AppState.shared.hudReplacementEnabled else { return }
        volumeLevel = min(max(Double(level), 0), 1)
        isVolumeMuted = isMuted ?? (level <= 0.001)
        show(kind: .volume)
    }

    func showBrightnessHUD(level: Float) {
        guard AppState.shared.hudReplacementEnabled else { return }
        brightnessLevel = min(max(Double(level), 0), 1)
        show(kind: .brightness)
    }

    func showChargingHUD(batteryPercent: Int, isCharging: Bool) {
        guard AppState.shared.hudReplacementEnabled else { return }
        self.batteryPercent = min(max(batteryPercent, 0), 100)
        self.isCharging = isCharging
        show(kind: .charging)
    }

    func replacementSettingChanged(isEnabled: Bool) {
        guard !isEnabled else { return }
        hideTimer?.invalidate()
        hideTimer = nil
        isVisible = false
        hudWindow?.orderOut(nil)
    }

    private func show(kind: CustomHUDKind) {
        ensureWindow()
        self.kind = kind
        hideTimer?.invalidate()
        isVisible = true
        hudWindow?.setFrame(Self.hudFrame(), display: true)
        hudWindow?.orderFrontRegardless()

        hideTimer = Timer.scheduledTimer(withTimeInterval: 2.1, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hide() }
        }
    }

    private func hide() {
        isVisible = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.isVisible else { return }
            self.hudWindow?.orderOut(nil)
        }
    }

    private func ensureWindow() {
        guard hudWindow == nil else { return }
        let frame = Self.hudFrame()
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = WindowContentHost.container(
            for: HUDOverlayView(service: self),
            size: frame.size
        )
        hudWindow = panel
    }

    private static func hudFrame() -> NSRect {
        let screen = NotchDetector.targetScreen()
        let width: CGFloat = 300
        let height: CGFloat = 76
        let notchOffset = NotchDetector.hasPhysicalNotch(on: screen)
            ? NotchDetector.notchHeight(on: screen)
            : 0
        let y = screen.frame.maxY - notchOffset - height - 16
        return NSRect(
            x: round(screen.frame.midX - width / 2),
            y: round(y),
            width: width,
            height: height
        )
    }

}

private struct HUDOverlayView: View {
    @ObservedObject var service: HUDService

    var body: some View {
        ZStack {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color.black.opacity(0.72)))
            Capsule()
                .stroke(Color.white.opacity(0.13), lineWidth: 0.8)

            Group {
                switch service.kind {
                case .volume:
                    VolumeHUDView(service: service)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                case .brightness:
                    BrightnessHUDView(service: service)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                case .charging:
                    ChargingHUDView(service: service)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                case .none:
                    EmptyView()
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(width: 300, height: 76)
        .opacity(service.isVisible ? 1 : 0)
        .scaleEffect(service.isVisible ? 1 : 0.92)
        .animation(.smooth(duration: 0.24), value: service.isVisible)
        .animation(.easeInOut(duration: 0.2), value: service.kind)
    }
}

private struct VolumeHUDView: View {
    @ObservedObject var service: HUDService

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: volumeIcon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 26)
                .contentTransition(.symbolEffect(.replace))
                .animation(.smooth(duration: 0.16), value: volumeIcon)

            VStack(alignment: .leading, spacing: 7) {
                Text("VOLUME")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.5)
                    .foregroundStyle(.white.opacity(0.55))
                HUDLevelBar(
                    value: service.volumeLevel,
                    tint: .white,
                    animation: .interactiveSpring(response: 0.22, dampingFraction: 0.96, blendDuration: 0.12)
                )
            }

            Text("\(Int(service.volumeLevel * 100))%")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 42, alignment: .trailing)
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.16), value: service.volumeLevel)
        }
    }

    private var volumeIcon: String {
        if service.isVolumeMuted || service.volumeLevel <= 0.001 { return "speaker.slash.fill" }
        switch service.volumeLevel {
        case 0..<0.34: return "speaker.wave.1.fill"
        case 0.34..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}

private struct ChargingHUDView: View {
    @ObservedObject var service: HUDService

    var body: some View {
        HStack(spacing: 13) {
            ChargingBadge(
                isCharging: service.isCharging,
                isVisible: service.isVisible
            )
            .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 7) {
                Text(service.isCharging ? "CHARGING" : "POWER CONNECTED")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.62))
                HUDLevelBar(
                    value: Double(service.batteryPercent) / 100,
                    tint: .green,
                    animation: .spring(response: 0.28, dampingFraction: 0.78)
                )
            }

            Text("\(service.batteryPercent)%")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 42, alignment: .trailing)
        }
    }
}

private struct ChargingBadge: View {
    let isCharging: Bool
    let isVisible: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isCharging || !isVisible)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let pulse = (sin(time * 2.4) + 1) * 0.5
            let ringSize = 38 + 10 * pulse

            ZStack {
                if isCharging {
                    Circle()
                        .fill(RadialGradient(
                            colors: [.green.opacity(0.32 + 0.18 * pulse), .green.opacity(0)],
                            center: .center,
                            startRadius: 2,
                            endRadius: 30
                        ))
                        .frame(width: 54, height: 54)
                        .blur(radius: 4)

                    Circle()
                        .stroke(Color.green.opacity(0.5 * (1 - pulse)), lineWidth: 1)
                        .frame(width: ringSize, height: ringSize)

                    Circle()
                        .trim(from: 0.04, to: 0.28)
                        .stroke(
                            AngularGradient(
                                colors: [.green.opacity(0.08), .green.opacity(0.9), .green.opacity(0.08)],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                        )
                        .frame(width: 44, height: 44)
                        .rotationEffect(.degrees(time * 82))
                }

                Circle()
                    .fill(Color.green.opacity(isCharging ? 0.16 : 0.12))
                    .overlay(Circle().stroke(Color.green.opacity(0.24), lineWidth: 0.8))
                    .frame(width: 40, height: 40)

                Image(systemName: isCharging ? "bolt.fill" : "powerplug.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.green)
                    .scaleEffect(isCharging ? 0.97 + 0.08 * pulse : 1)
                    .shadow(color: .green.opacity(isCharging ? 0.42 : 0), radius: 5 + 4 * pulse)
            }
            .frame(width: 54, height: 54)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isCharging ? "Charging" : "Power connected")
    }
}

private struct BrightnessHUDView: View {
    @ObservedObject var service: HUDService

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.yellow)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 7) {
                Text("BRIGHTNESS")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.5)
                    .foregroundStyle(.white.opacity(0.55))
                HUDLevelBar(
                    value: service.brightnessLevel,
                    tint: .yellow,
                    animation: .spring(response: 0.28, dampingFraction: 0.78)
                )
            }
            Text("\(Int(service.brightnessLevel * 100))%")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 42, alignment: .trailing)
        }
    }
}

private struct HUDLevelBar: View {
    let value: Double
    let tint: Color
    let animation: Animation

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(Color.white.opacity(0.17))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(
                            colors: [tint.opacity(0.72), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: geometry.size.width * min(max(value, 0), 1))
                        .animation(animation, value: value)
                }
        }
        .frame(height: 5)
        .accessibilityLabel("Level \(Int(value * 100)) percent")
    }
}
