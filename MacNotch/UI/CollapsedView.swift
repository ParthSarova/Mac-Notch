// CollapsedView.swift
// Compact pill shown when the notch is not expanded.
// Shows live activity indicators: music, timer, focus, charging, etc.

import SwiftUI
import AppKit
import CoreText
import QuartzCore

struct CollapsedView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var timerVM = TimerViewModel.shared
    @StateObject private var callActivity = CallActivityService.shared

    var body: some View {
        HStack(spacing: 10) {
            // Left: dynamic indicators
            HStack(spacing: 6) {
                if case .countdown(let end) = appState.currentTimerState {
                    TimerIndicator(end: end)
                }
                if case .pomodoro(let end, _) = appState.currentTimerState {
                    TimerIndicator(end: end)
                }
            }

            Spacer()

            // Replace the idle clock with the current call duration while a call is active.
            if callActivity.isCallActive {
                CallDurationIndicator(service: callActivity)
            } else {
                ClockView()
            }

            Spacer()

            // Right: quick glance icons
            HStack(spacing: 6) {
                BatteryIndicator()
                KeepAwakeIndicator()
            }
        }
        .padding(.horizontal, appState.hasPhysicalNotch ? 8 : 14)
        .frame(height: appState.hasPhysicalNotch ? NotchDetector.notchHeight() : 36)
    }
}

// MARK: - Sub-indicators

/// Click-through visual pill; playback controls remain in the expanded notch.
/// Shared state between the pill window controller and its view.
@MainActor
final class PillPresentation: ObservableObject {
    static let shared = PillPresentation()
    /// True while the pill drops down to show the new song's title.
    @Published var isPeeking = false
    /// Full screen on a notched Mac: only the wings beside the notch show, inside
    /// the black strip apps don't draw into, so nothing covers the content.
    @Published var isSlim = false
    /// Width of the area left of the notch that holds the pill's content,
    /// shortened only if the front app's menus reach toward the notch.
    @Published var leftWing: CGFloat = PillMetrics.wingWidth
    /// True when the area right of the notch is free (full screen, or no status
    /// icons close by): content is then split either side of the notch.
    /// False when icons pack up against the notch: everything stays left.
    @Published var isBalanced = false
}

enum PillMetrics {
    /// On notched Macs everything sits LEFT of the notch: the right side is where
    /// status icons pack up against the notch (a full menu bar leaves no free
    /// space there), while app menus normally stop well short of it.
    static let wingWidth: CGFloat = 72
    static let minimumWingWidth: CGFloat = 54
    /// Each side's width when the pill is balanced around the notch.
    static let balancedWingWidth: CGFloat = 52
    /// Space kept between a wing and the nearest menu or icon.
    static let wingClearance: CGFloat = 4
    /// Extra height below the notch row (none: progress is drawn around the thumbnail).
    static let stripHeight: CGFloat = 0
    /// Extra height while peeking at a new song.
    static let peekHeight: CGFloat = 50
    static let rowHeightWithoutNotch: CGFloat = 30
}

/// The closed notch while something is going on: wings either side of the
/// hardware notch, a glowing progress strip along the bottom edge, and a brief
/// drop-down peek when the song changes. Shows a call, else music, else a timer.
struct NowPlayingActivityView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var accessibility = AccessibilitySettings.shared
    @StateObject private var media = MediaRemoteService.shared
    @StateObject private var callActivity = CallActivityService.shared
    @ObservedObject private var pill = PillPresentation.shared

    private var progress: CGFloat {
        guard media.trackDuration > 0 else { return 0 }
        let value = media.playbackPosition / media.trackDuration
        return value.isFinite ? min(max(CGFloat(value), 0), 1) : 0
    }

    private var timerEnd: Date? {
        switch appState.currentTimerState {
        case .countdown(let end), .pomodoro(let end, _): return end
        default: return nil
        }
    }

    private enum Mode { case call, music, timer, idle }

    private var mode: Mode {
        if callActivity.isCallActive { return .call }
        if media.trackTitle != nil && media.isPlaying { return .music }
        if timerEnd != nil { return .timer }
        return .idle
    }

    var body: some View {
        GeometryReader { geometry in
            if appState.isShowingStartupIntro {
                StartupBrandView(
                    notchSize: NotchDetector.collapsedFrame().size,
                    topInset: appState.hasPhysicalNotch ? NotchDetector.notchHeight() : 0
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
            } else {
                pillBody(size: geometry.size)
            }
        }
        .id(accessibility.revision)
    }

    private func pillBody(size: CGSize) -> some View {
        let hasNotch = appState.hasPhysicalNotch
        let rowHeight = hasNotch ? NotchDetector.notchHeight() : PillMetrics.rowHeightWithoutNotch
        let peeking = pill.isPeeking && mode == .music && !pill.isSlim
        let shape = NotchShape(
            shoulderRadius: NotchMetrics.collapsedShoulder,
            bottomRadius: peeking ? 22 : min(size.height / 2, pill.isSlim ? 10 : 16)
        )
        let inset = NotchMetrics.collapsedShoulder + 6
        let notchGap = hasNotch ? NotchDetector.notchWidth() : 0

        return ZStack(alignment: .top) {
            shape.fill(Color.black)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if hasNotch && pill.isBalanced {
                        // Room on both sides: one item either side of the notch.
                        leftWing
                            .frame(width: PillMetrics.balancedWingWidth - 10, alignment: .leading)
                        Spacer(minLength: 0)
                        Color.clear.frame(width: notchGap)
                        Spacer(minLength: 0)
                        rightWing
                            .frame(width: PillMetrics.balancedWingWidth - 10, alignment: .trailing)
                    } else if hasNotch {
                        // Icons right of the notch: both items share the left side.
                        HStack(spacing: 8) {
                            leftWing
                            Spacer(minLength: 4)
                            rightWing
                        }
                        .frame(width: max(pill.leftWing - 10, 0))
                        Spacer(minLength: 0)
                        Color.clear.frame(width: notchGap)
                    } else {
                        leftWing
                        Spacer(minLength: 0)
                        rightWing
                    }
                }
                .frame(height: rowHeight)

                if peeking {
                    peekContent
                        .padding(.top, 4)
                        .padding(.trailing, hasNotch && !pill.isBalanced ? 14 : 0)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, inset)
            .padding(.trailing, hasNotch && !pill.isBalanced ? 0 : inset)

        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: peeking)
        .animation(.easeInOut(duration: 0.3), value: mode)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: Wings

    @ViewBuilder
    private var leftWing: some View {
        switch mode {
        case .call:
            Image(systemName: "phone.fill")
                .font(.notch(size: 12, weight: .bold))
                .foregroundStyle(NotchTab.system.accent)
                .shadow(color: NotchTab.system.accent.opacity(0.6), radius: 5)
        case .music:
            // Progress runs around the thumbnail; while peeking the larger artwork below takes over.
            PillArtwork(artwork: media.artwork, palette: media.artworkPalette, size: 20)
                .padding(3.5)
                .overlay {
                    ArtworkProgressBorder(progress: progress, palette: media.artworkPalette, cornerRadius: 7.5)
                }
                .opacity(pill.isPeeking ? 0 : 1)
        case .timer:
            Image(systemName: "timer")
                .font(.notch(size: 12, weight: .bold))
                .foregroundStyle(NotchTab.timers.accent)
                .shadow(color: NotchTab.timers.accent.opacity(0.6), radius: 5)
        case .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private var rightWing: some View {
        switch mode {
        case .call:
            Text(callActivity.formattedDuration)
                .font(.notch(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchTab.system.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        case .music:
            AudioWaveformView(isPlaying: media.isPlaying, palette: media.artworkPalette)
        case .timer:
            if let timerEnd {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.remaining(until: timerEnd, now: context.date))
                        .font(.notch(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(NotchTab.timers.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        case .idle:
            EmptyView()
        }
    }

    // MARK: Peek and progress

    private var peekContent: some View {
        HStack(spacing: 10) {
            PillArtwork(artwork: media.artwork, palette: media.artworkPalette, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(media.trackTitle ?? "")
                    .font(.notch(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(media.artistName ?? media.appName ?? "")
                    .font(.notch(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 38)
    }

    private var accessibilityText: String {
        switch mode {
        case .call: return "\(callActivity.callAppName ?? "Call") call, \(callActivity.formattedDuration)"
        case .music: return "Playing \(media.trackTitle ?? "")\(media.artistName.map { " by \($0)" } ?? "")"
        case .timer: return timerEnd.map { "Timer, \(Self.remaining(until: $0, now: Date())) left" } ?? "Timer"
        case .idle: return "Mac Notch"
        }
    }

    private static func remaining(until end: Date, now: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// Rounded-square outline that starts at the top centre and runs clockwise, so
/// trimming it shows playback progress around the thumbnail.
private struct RoundedSquareTrack: Shape {
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}

private struct ArtworkProgressBorder: View {
    let progress: CGFloat
    let palette: MediaArtworkPalette
    let cornerRadius: CGFloat

    var body: some View {
        let track = RoundedSquareTrack(cornerRadius: cornerRadius)
        ZStack {
            track.stroke(Color.white.opacity(0.16), lineWidth: 2)
            track
                .trim(from: 0, to: max(progress, 0.01))
                .stroke(
                    LinearGradient(
                        colors: [palette.primary.color, palette.secondary.color],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
                .shadow(color: palette.primary.color.opacity(0.8), radius: 2.5)
        }
        .padding(1)
        .accessibilityHidden(true)
    }
}

/// Rounded-square album art with a soft glow in its own colours.
private struct PillArtwork: View {
    let artwork: NSImage?
    let palette: MediaArtworkPalette
    let size: CGFloat

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                LinearGradient(
                    colors: [palette.primary.color, palette.secondary.color],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    Image(systemName: "music.note")
                        .font(.notch(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        .shadow(color: palette.primary.color.opacity(0.55), radius: size * 0.25)
    }
}

/// Launch intro: the notch springs open into an island, a slow aurora of the
/// tab colours blooms inside, "Mac Notch" resolves letter by letter with a
/// colour shine, then the island pulls back into the notch just before the
/// panel opens out of it.
struct StartupBrandView: View {
    /// Size of the closed notch the island grows from and returns to.
    let notchSize: CGSize
    /// Height hidden behind the hardware notch; content starts below it.
    let topInset: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false
    @State private var isRetracting = false
    @State private var showsGlow = false
    @State private var showsLetters = false
    @State private var showsTagline = false
    @State private var auroraTurn = 0.0
    @State private var shinePosition: CGFloat = -0.6

    private static let word = Array("Mac Notch")
    private static let auroraColors: [Color] = [
        NotchTab.music.accent, NotchTab.timers.accent, NotchTab.system.accent,
        NotchTab.clipboard.accent, NotchTab.github.accent, NotchTab.music.accent
    ]

    var body: some View {
        GeometryReader { geometry in
            let full = geometry.size
            let expanded = isOpen && !isRetracting
            let width = expanded ? full.width : min(notchSize.width, full.width)
            // Leave room under the island for its drop shadow.
            let height = expanded ? full.height - 18 : min(notchSize.height, full.height)

            ZStack(alignment: .top) {
                island(width: width, height: height, expanded: expanded)
                    .frame(width: full.width, height: full.height, alignment: .top)

                VStack(spacing: 4) {
                    wordmark
                    Text("Your notch, alive.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.62))
                        .opacity(showsTagline && !isRetracting ? 1 : 0)
                        .offset(y: showsTagline ? 0 : 4)
                }
                .padding(.top, topInset + 10)
                .opacity(isRetracting ? 0 : 1)
                .scaleEffect(isRetracting ? 0.92 : 1, anchor: .top)
            }
            .frame(width: full.width, height: full.height, alignment: .top)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mac Notch")
        .task { await play() }
    }

    private func island(width: CGFloat, height: CGFloat, expanded: Bool) -> some View {
        let shape = NotchShape(
            shoulderRadius: expanded ? NotchMetrics.expandedShoulder : NotchMetrics.collapsedShoulder,
            bottomRadius: expanded ? 30 : NotchMetrics.collapsedBottomRadius
        )
        return ZStack(alignment: .bottom) {
            Color.black
            // A turning, heavily blurred colour wheel blooming up behind the wordmark.
            Ellipse()
                .fill(AngularGradient(colors: Self.auroraColors, center: .center, angle: .degrees(auroraTurn)))
                .frame(width: width * 0.85, height: max(height * 0.9, 1))
                .blur(radius: 26)
                .offset(y: height * 0.42)
                .opacity(showsGlow ? 0.8 : 0)
            // Keep the top black so the island stays seamless with the notch.
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .center)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(
            shape.stroke(
                LinearGradient(colors: [.clear, .white.opacity(0.18)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
            .opacity(showsGlow ? 1 : 0)
        )
        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
    }

    private var wordmark: some View {
        let letters = HStack(spacing: 0.5) {
            ForEach(Array(Self.word.enumerated()), id: \.offset) { index, character in
                Text(String(character))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .opacity(showsLetters ? 1 : 0)
                    .blur(radius: showsLetters ? 0 : 9)
                    .offset(y: showsLetters ? 0 : 10)
                    .animation(
                        reduceMotion
                            ? .easeOut(duration: 0.2)
                            : .spring(response: 0.55, dampingFraction: 0.78).delay(Double(index) * 0.05),
                        value: showsLetters
                    )
            }
        }
        return letters
            .foregroundStyle(.white)
            // A coloured shine sweeps across the letters once.
            .overlay {
                GeometryReader { geometry in
                    LinearGradient(
                        colors: [.clear, NotchTab.music.accent, NotchTab.clipboard.accent, .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geometry.size.width * 0.55)
                    .offset(x: shinePosition * geometry.size.width)
                }
                .mask(letters)
                .allowsHitTesting(false)
            }
    }

    @MainActor
    private func play() async {
        func wait(_ seconds: Double) async {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }

        if reduceMotion {
            isOpen = true
            withAnimation(.easeOut(duration: 0.3)) {
                showsGlow = true
                showsLetters = true
                showsTagline = true
            }
            await wait(1.9)
            withAnimation(.easeIn(duration: 0.3)) { isRetracting = true }
            return
        }

        withAnimation(.spring(response: 0.6, dampingFraction: 0.72)) { isOpen = true }
        withAnimation(.easeOut(duration: 0.9)) { showsGlow = true }
        withAnimation(.linear(duration: 2.6)) { auroraTurn = 200 }

        await wait(0.28)
        showsLetters = true

        await wait(0.55)
        withAnimation(.easeOut(duration: 0.45)) { showsTagline = true }
        withAnimation(.easeInOut(duration: 1.0)) { shinePosition = 1.3 }

        await wait(1.05)
        // The developer intro preview holds the open state so it can be inspected.
        guard !AppState.previewIntro else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { isRetracting = true }
    }
}

/// Bars animate with Core Animation, which runs in the render server: the app does
/// no per-frame work. A SwiftUI TimelineView re-ran layout and CPU rasterisation of
/// the whole pill every frame for as long as music played.
private struct AudioWaveformView: NSViewRepresentable {
    let isPlaying: Bool
    let palette: MediaArtworkPalette

    func makeNSView(context: Context) -> WaveformLayerView {
        WaveformLayerView(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    }

    func updateNSView(_ view: WaveformLayerView, context: Context) {
        view.update(isPlaying: isPlaying, palette: palette)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WaveformLayerView, context: Context) -> CGSize? {
        CGSize(width: 18, height: 18)
    }
}

final class WaveformLayerView: NSView {
    private static let barCount = 4
    private static let barWidth: CGFloat = 2.5
    private static let barSpacing: CGFloat = 2.5
    private static let minHeight: CGFloat = 4
    private static let maxHeight: CGFloat = 16
    private static let animationKey = "macnotch.wave"

    private var bars: [CAGradientLayer] = []
    private var isAnimating = false
    private var palette: MediaArtworkPalette?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in 0..<Self.barCount {
            let bar = CAGradientLayer()
            bar.startPoint = CGPoint(x: 0.5, y: 0)
            bar.endPoint = CGPoint(x: 0.5, y: 1)
            bar.cornerRadius = Self.barWidth / 2
            bar.shadowOpacity = 0.42
            bar.shadowRadius = 3
            bar.shadowOffset = .zero
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 18) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let totalWidth = CGFloat(Self.barCount) * Self.barWidth + CGFloat(Self.barCount - 1) * Self.barSpacing
        var x = (bounds.width - totalWidth) / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars {
            // Full height with a vertical scale animation keeps the bars centred.
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: Self.maxHeight)
            bar.position = CGPoint(x: x + Self.barWidth / 2, y: bounds.midY)
            x += Self.barWidth + Self.barSpacing
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Animations are removed when a layer leaves the window; re-add on return.
        if window != nil, isAnimating { startAnimations() }
    }

    func update(isPlaying: Bool, palette: MediaArtworkPalette) {
        if self.palette != palette {
            self.palette = palette
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let colors = [
                NSColor(srgbRed: palette.secondary.red, green: palette.secondary.green,
                        blue: palette.secondary.blue, alpha: 0.9).cgColor,
                NSColor(srgbRed: palette.primary.red, green: palette.primary.green,
                        blue: palette.primary.blue, alpha: 1).cgColor
            ]
            for bar in bars {
                bar.colors = colors
                bar.shadowColor = colors[1]
            }
            CATransaction.commit()
        }
        setAccessibilityLabel(isPlaying ? "Audio playing" : "Audio paused")
        guard isPlaying != isAnimating else { return }
        isAnimating = isPlaying
        if isPlaying { startAnimations() } else { stopAnimations() }
    }

    private func startAnimations() {
        let restingScale = Self.minHeight / Self.maxHeight
        // Durations and offsets match the old sine wave (period ~1.2s, 1.4 rad apart).
        let period = 2 * Double.pi / 5.2
        for (index, bar) in bars.enumerated() {
            bar.removeAnimation(forKey: Self.animationKey)
            let animation = CABasicAnimation(keyPath: "transform.scale.y")
            animation.fromValue = restingScale
            animation.toValue = 1.0
            animation.duration = period / 2
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.timeOffset = period * Double(index) * 1.4 / (2 * Double.pi)
            bar.transform = CATransform3DMakeScale(1, restingScale, 1)
            bar.add(animation, forKey: Self.animationKey)
        }
    }

    private func stopAnimations() {
        let restingScale = Self.minHeight / Self.maxHeight
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars {
            bar.removeAnimation(forKey: Self.animationKey)
            bar.transform = CATransform3DMakeScale(1, restingScale, 1)
        }
        CATransaction.commit()
    }
}


struct TimerIndicator: View {
    let end: Date
    @State private var remaining: String = ""
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Text(remaining)
            .font(.notch(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(.orange)
            .onAppear { updateRemaining() }
            .onReceive(timer) { _ in updateRemaining() }
            .accessibilityLabel("Timer: \(remaining)")
    }

    private func updateRemaining() {
        let secs = max(0, end.timeIntervalSinceNow)
        let m = Int(secs) / 60, s = Int(secs) % 60
        remaining = String(format: "%d:%02d", m, s)
    }
}

struct CallDurationIndicator: View {
    @ObservedObject var service: CallActivityService

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "phone.fill")
                .font(.notch(size: 9, weight: .semibold))
                .foregroundStyle(.green)
            Text(service.formattedDuration)
                .font(.notch(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(notchTextOpacity(0.9)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(service.callAppName ?? "Call") call duration, \(service.formattedDuration)")
    }
}

struct BatteryIndicator: View {
    @StateObject private var sysService = SystemStatsService.shared

    var body: some View {
        if let pct = sysService.batteryPercent {
            HStack(spacing: 2) {
                Image(systemName: batteryIcon(pct: pct, charging: sysService.isCharging))
                    .font(.notch(size: 11))
                    .foregroundStyle(sysService.isCharging ? .green : (pct < 20 ? .red : .white.opacity(0.7)))
                Text("\(pct)%")
                    .font(.notch(size: 10))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
            }
            .accessibilityLabel("Battery \(pct) percent\(sysService.isCharging ? ", charging" : "")")
        }
    }

    private func batteryIcon(pct: Int, charging: Bool) -> String {
        if charging { return "battery.100.bolt" }
        switch pct {
        case 76...100: return "battery.100"
        case 51...75:  return "battery.75"
        case 26...50:  return "battery.50"
        case 11...25:  return "battery.25"
        default:       return "battery.0"
        }
    }
}

struct KeepAwakeIndicator: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        if appState.keepAwakeEnabled {
            Image(systemName: "cup.and.saucer.fill")
                .font(.notch(size: 11))
                .foregroundStyle(.yellow)
                .accessibilityLabel("Keep Awake enabled")
        }
    }
}

struct ClockView: View {
    var body: some View {
        // The clock shows hours and minutes, so redraw once a minute instead of every second.
        TimelineView(.everyMinute) { context in
            Text(context.date, style: .time)
                .font(.notch(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                .accessibilityLabel("Current time")
        }
    }
}

struct MarqueeText: View {
    let text: String
    let font: Font
    @State private var offset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            Text(text)
                .font(font)
                .fixedSize()
                .offset(x: offset)
                .onAppear { startScrolling(containerWidth: geo.size.width) }
                .onChange(of: text) { _ in offset = 0; startScrolling(containerWidth: geo.size.width) }
        }
        .clipped()
    }

    private func startScrolling(containerWidth: CGFloat) {
        // Only scroll if text is wider than container
        let textWidth = text.size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
        guard textWidth > containerWidth else { return }
        withAnimation(.linear(duration: Double(textWidth) / 30).repeatForever(autoreverses: false)) {
            offset = -(textWidth - containerWidth)
        }
    }
}
