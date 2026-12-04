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
    /// Minutes until fully charged, when macOS has an estimate.
    @Published private(set) var minutesToFull: Int?
    /// Bumped on every show so one-shot effects (bolt bounce, count-up) replay.
    @Published private(set) var showGeneration = 0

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

    func showChargingHUD(batteryPercent: Int, isCharging: Bool, minutesToFull: Int? = nil) {
        guard AppState.shared.hudReplacementEnabled else { return }
        self.batteryPercent = min(max(batteryPercent, 0), 100)
        self.isCharging = isCharging
        self.minutesToFull = minutesToFull.flatMap { $0 > 0 ? $0 : nil }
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
        let kindChanged = self.kind != kind
        self.kind = kind
        hideTimer?.invalidate()
        hudWindow?.setFrame(Self.hudFrame(), display: true)

        let wasHidden = hudWindow?.isVisible != true || !isVisible
        if wasHidden || kindChanged { showGeneration &+= 1 }
        if hudWindow?.isVisible != true {
            // Start closed (notch-sized), then open on the next pass so the
            // island visibly grows out of the notch.
            isVisible = false
            hudWindow?.orderFrontRegardless()
            DispatchQueue.main.async { [weak self] in self?.isVisible = true }
        } else {
            isVisible = true
        }

        let duration: TimeInterval = kind == .charging ? 3.2 : 1.8
        hideTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hide() }
        }
    }

    private func hide() {
        isVisible = false
        // Let the island retract into the notch before removing the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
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

    /// The island hangs from the top of the screen, centred on the notch.
    /// Extra height at the bottom leaves room for its shadow.
    static let islandWidth: CGFloat = 360
    static let contentHeight: CGFloat = 54
    static let shadowRoom: CGFloat = 18

    private static func hudFrame() -> NSRect {
        let screen = NotchDetector.targetScreen()
        let topInset = NotchDetector.hasPhysicalNotch(on: screen) ? NotchDetector.notchHeight(on: screen) : 0
        let height = topInset + contentHeight + shadowRoom
        let x = NotchDetector.centerX(on: screen) - islandWidth / 2
        return NSRect(x: round(x), y: screen.frame.maxY - height, width: islandWidth, height: height)
    }

}

private extension CustomHUDKind {
    var tint: Color {
        switch self {
        case .volume: return NotchTab.clipboard.accent
        case .brightness: return NotchTab.timers.accent
        case .charging: return NotchTab.system.accent
        }
    }
}

/// The notch opens into an island, the content fades in just after, and on
/// hide the content leaves first and the island tucks back into the notch.
private struct HUDOverlayView: View {
    @ObservedObject var service: HUDService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let hasNotch = AppState.shared.hasPhysicalNotch
            let topInset = hasNotch ? NotchDetector.notchHeight() : 0
            let closed = NotchDetector.collapsedFrame().size
            let open = service.isVisible
            let islandHeight = geometry.size.height - HUDService.shadowRoom
            let width = open ? geometry.size.width : min(closed.width, geometry.size.width)
            let height = open ? islandHeight : min(closed.height, islandHeight)
            let tint = service.kind?.tint ?? .white
            let shape = NotchShape(
                shoulderRadius: open ? NotchMetrics.expandedShoulder : NotchMetrics.collapsedShoulder,
                bottomRadius: open ? 26 : NotchMetrics.collapsedBottomRadius
            )

            ZStack(alignment: .top) {
                ZStack(alignment: .bottom) {
                    Color.black
                    // Colour glow rising from the bottom edge.
                    Ellipse()
                        .fill(tint)
                        .frame(width: width * 0.8, height: 40)
                        .blur(radius: 26)
                        .offset(y: 26)
                        .opacity(open ? 0.45 : 0)
                }
                .frame(width: width, height: height)
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(colors: [.clear, .white.opacity(0.14)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
                )
                .shadow(color: .black.opacity(open ? 0.45 : 0), radius: 14, y: 6)
                .animation(
                    reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.78),
                    value: open
                )

                Group {
                    switch service.kind {
                    case .volume: VolumeHUDView(service: service)
                    case .brightness: BrightnessHUDView(service: service)
                    case .charging: ChargingHUDView(service: service)
                    case .none: EmptyView()
                    }
                }
                .frame(height: HUDService.contentHeight)
                .padding(.top, topInset)
                .padding(.horizontal, NotchMetrics.expandedShoulder + 18)
                .opacity(open ? 1 : 0)
                .offset(y: open ? 0 : -8)
                .scaleEffect(open ? 1 : 0.94, anchor: .top)
                .animation(
                    open ? .easeOut(duration: 0.25).delay(reduceMotion ? 0 : 0.1) : .easeIn(duration: 0.12),
                    value: open
                )
                .animation(.easeInOut(duration: 0.2), value: service.kind)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Volume

private struct VolumeHUDView: View {
    @ObservedObject var service: HUDService

    private var tint: Color { CustomHUDKind.volume.tint }
    private var isMuted: Bool { service.isVolumeMuted || service.volumeLevel <= 0.001 }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: volumeIcon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isMuted ? .white.opacity(0.6) : .white)
                .frame(width: 26)
                .contentTransition(.symbolEffect(.replace))
                .animation(.smooth(duration: 0.18), value: volumeIcon)

            SegmentedLevel(value: isMuted ? 0 : service.volumeLevel, segments: 16, tint: tint)

            Text(isMuted ? "Off" : "\(Int((service.volumeLevel * 100).rounded()))")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 36, alignment: .trailing)
                .contentTransition(.numericText(value: service.volumeLevel))
                .animation(.smooth(duration: 0.2), value: service.volumeLevel)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMuted ? "Volume muted" : "Volume \(Int((service.volumeLevel * 100).rounded())) percent")
    }

    private var volumeIcon: String {
        if isMuted { return "speaker.slash.fill" }
        switch service.volumeLevel {
        case 0..<0.34: return "speaker.wave.1.fill"
        case 0.34..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}

/// One segment per volume-key step; lit segments grow slightly and glow.
private struct SegmentedLevel: View {
    let value: Double
    let segments: Int
    let tint: Color

    var body: some View {
        let lit = Int((min(max(value, 0), 1) * Double(segments)).rounded())
        HStack(spacing: 3) {
            ForEach(0..<segments, id: \.self) { index in
                let isLit = index < lit
                Capsule()
                    .fill(isLit
                        ? AnyShapeStyle(LinearGradient(
                            colors: [tint.opacity(0.75), tint],
                            startPoint: .bottom,
                            endPoint: .top
                        ))
                        : AnyShapeStyle(Color.white.opacity(0.14)))
                    .frame(height: isLit ? 12 : 7)
                    .shadow(color: isLit ? tint.opacity(0.7) : .clear, radius: 4)
                    .animation(
                        .spring(response: 0.3, dampingFraction: 0.62).delay(Double(index) * 0.008),
                        value: isLit
                    )
            }
        }
        .frame(height: 14)
    }
}

// MARK: - Charging

private struct ChargingHUDView: View {
    @ObservedObject var service: HUDService

    private var tint: Color {
        service.batteryPercent < 20 ? NotchTab.timers.accent : CustomHUDKind.charging.tint
    }

    private var subtitle: String {
        guard service.isCharging else { return "Power connected · not charging" }
        guard let minutes = service.minutesToFull else {
            return service.batteryPercent >= 100 ? "Fully charged" : "Estimating time to full…"
        }
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "Full in \(rest) min" }
        return rest == 0 ? "Full in \(hours) hr" : "Full in \(hours) hr \(rest) min"
    }

    var body: some View {
        HStack(spacing: 14) {
            BatteryGlyph(
                level: Double(service.batteryPercent) / 100,
                isCharging: service.isCharging,
                tint: tint,
                replay: service.showGeneration
            )
            .frame(width: 50, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(service.isCharging ? "Charging" : "Connected to Power")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            CountingPercent(target: service.batteryPercent, tint: tint, replay: service.showGeneration)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(service.isCharging ? "Charging" : "Connected to power"), \(service.batteryPercent) percent. \(subtitle)")
    }
}

/// Battery outline whose fill sweeps up to the level, with a shimmer and a
/// bolt that bounces in while charging.
private struct BatteryGlyph: View {
    let level: Double
    let isCharging: Bool
    let tint: Color
    let replay: Int
    @State private var shownLevel = 0.0
    @State private var shimmer: CGFloat = -1

    var body: some View {
        HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.white.opacity(0.55), lineWidth: 1.5)
                GeometryReader { geometry in
                    let inner = geometry.size.width - 6
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.8), tint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(inner * shownLevel, 3))
                        .overlay {
                            // A light band that sweeps across the fill.
                            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 18)
                                .offset(x: shimmer * inner)
                                .blendMode(.plusLighter)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                        .shadow(color: tint.opacity(0.7), radius: 5)
                        .padding(3)
                }
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1.5)
                        .frame(maxWidth: .infinity)
                        .symbolEffect(.bounce, value: replay)
                }
            }
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.white.opacity(0.55))
                .frame(width: 3, height: 8)
        }
        .onAppear { play() }
        .onChange(of: replay) { _ in play() }
        .onChange(of: level) { newLevel in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { shownLevel = newLevel }
        }
    }

    private func play() {
        shownLevel = 0
        shimmer = -1
        withAnimation(.easeOut(duration: 0.9).delay(0.15)) { shownLevel = level }
        withAnimation(.easeInOut(duration: 1.1).delay(0.6)) { shimmer = 1.2 }
    }
}

/// Large percentage that counts up from 0 to the battery level.
private struct CountingPercent: View {
    let target: Int
    let tint: Color
    let replay: Int
    @State private var shown = 0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text("\(shown)")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(shown)))
            Text("%")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
        }
        .foregroundStyle(.white)
        .onAppear { play() }
        .onChange(of: replay) { _ in play() }
        .onChange(of: target) { value in withAnimation(.smooth) { shown = value } }
    }

    private func play() {
        shown = max(target - 18, 0)
        withAnimation(.easeOut(duration: 0.9).delay(0.15)) { shown = target }
    }
}

// MARK: - Brightness

private struct BrightnessHUDView: View {
    @ObservedObject var service: HUDService

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(CustomHUDKind.brightness.tint)
                .frame(width: 26)
            SegmentedLevel(value: service.brightnessLevel, segments: 16, tint: CustomHUDKind.brightness.tint)
            Text("\(Int((service.brightnessLevel * 100).rounded()))")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 36, alignment: .trailing)
                .contentTransition(.numericText(value: service.brightnessLevel))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Brightness \(Int((service.brightnessLevel * 100).rounded())) percent")
    }
}
