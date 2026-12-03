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
struct NowPlayingActivityView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var accessibility = AccessibilitySettings.shared
    @StateObject private var media = MediaRemoteService.shared
    @StateObject private var callActivity = CallActivityService.shared

    private var progress: CGFloat {
        guard media.trackDuration > 0 else { return 0 }
        let value = media.playbackPosition / media.trackDuration
        return value.isFinite ? min(max(CGFloat(value), 0), 1) : 0
    }

    private var callLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "phone.fill")
                .font(.notch(size: 11, weight: .semibold))
                .foregroundStyle(.green)
            Text(callActivity.callAppName ?? "Call")
                .font(.notch(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.85)))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
    }

    private var callDuration: some View {
        Text(callActivity.formattedDuration)
            .font(.notch(size: 10, weight: .medium, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    var body: some View {
        GeometryReader { geometry in
            if appState.isShowingStartupIntro {
                StartupBrandView()
                    .frame(width: geometry.size.width, height: geometry.size.height)
            } else {
                Capsule()
                    .fill(Color.black)
                    .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.7))
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .overlay {
                        if callActivity.isCallActive {
                            if appState.hasPhysicalNotch {
                                // Keep the live duration in the visible area to the right
                                // of the hardware notch instead of drawing it underneath.
                                let notchWidth = NotchDetector.notchWidth()
                                let sideWidth = max(0, (geometry.size.width - notchWidth - 16) / 2)
                                HStack(spacing: 0) {
                                    callLabel
                                        .frame(width: sideWidth, alignment: .leading)
                                    Color.clear.frame(width: notchWidth)
                                    callDuration
                                        .frame(width: sideWidth, alignment: .trailing)
                                }
                                .padding(.horizontal, 8)
                            } else {
                                HStack(spacing: 8) {
                                    callLabel
                                    Spacer(minLength: 4)
                                    callDuration
                                }
                                .padding(.horizontal, 8)
                            }
                        } else {
                            HStack(spacing: 8) {
                                NowPlayingArtworkView(
                                    artwork: media.artwork,
                                    progress: progress,
                                    palette: media.artworkPalette
                                )
                                Spacer(minLength: 4)
                                if media.isPlaying {
                                    AudioWaveformView(isPlaying: true, palette: media.artworkPalette)
                                }
                            }
                            .padding(.horizontal, 8)
                        }
                    }
            }
        }
        .id(accessibility.revision)
    }
}

struct StartupBrandView: View {
    var body: some View {
        BrushScriptTitle()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

/// Draws the shaped script glyph outlines, then fills them after the stroke pass.
/// This mirrors the Framer component's SVG text stroke and delayed fill animation.
private struct BrushScriptTitle: NSViewRepresentable {
    func makeNSView(context: Context) -> MacNotchTextAnimationView {
        MacNotchTextAnimationView(frame: .zero)
    }

    func updateNSView(_ nsView: MacNotchTextAnimationView, context: Context) {}
}

/// Native equivalent of the Framer SVG text using the bundled Alex Brush font.
private final class MacNotchTextAnimationView: NSView {
    private let fillLayer = CAShapeLayer()
    private let strokeLayer = CAShapeLayer()
    private var hasStarted = false
    private var lastSize: CGSize = .zero

    private static let viewBoxSize = CGSize(width: 800, height: 300)
    private static let svgTextPath = makeTextPath()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(fillLayer)
        layer?.addSublayer(strokeLayer)
        configureLayers()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layout() {
        super.layout()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        configureLayers()
        if !hasStarted, bounds.width > 0, bounds.height > 0 {
            startAnimation()
        }
    }

    private func configureLayers() {
        let scale = min(bounds.width / Self.viewBoxSize.width, bounds.height / Self.viewBoxSize.height)
        guard scale > 0 else { return }

        let x = (bounds.width - Self.viewBoxSize.width * scale) / 2
        let y = (bounds.height - Self.viewBoxSize.height * scale) / 2
        var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y)
        let path = Self.svgTextPath.copy(using: &transform) ?? Self.svgTextPath

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = bounds
        fillLayer.path = path
        fillLayer.fillColor = NSColor.white.cgColor
        fillLayer.strokeColor = nil
        fillLayer.opacity = hasStarted ? 1 : 0

        strokeLayer.frame = bounds
        strokeLayer.path = path
        strokeLayer.fillColor = nil
        strokeLayer.strokeColor = NSColor.white.cgColor
        strokeLayer.lineWidth = 1.5 * scale
        strokeLayer.lineCap = .round
        strokeLayer.lineJoin = .round
        strokeLayer.strokeStart = 0
        strokeLayer.strokeEnd = hasStarted ? 1 : 0

        let displayScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        fillLayer.contentsScale = displayScale
        strokeLayer.contentsScale = displayScale
        CATransaction.commit()
    }

    private func startAnimation() {
        hasStarted = true
        let startTime = CACurrentMediaTime()

        let stroke = CABasicAnimation(keyPath: "strokeEnd")
        stroke.fromValue = 0
        stroke.toValue = 1
        stroke.duration = AnimationConstants.startupIntroDuration
        stroke.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.0, 0.15, 1.0)
        strokeLayer.strokeEnd = 1
        strokeLayer.add(stroke, forKey: "framerStrokeDraw")

        let fill = CABasicAnimation(keyPath: "opacity")
        fill.fromValue = 0
        fill.toValue = 1
        fill.beginTime = startTime + 2.2
        fill.duration = 0.8
        fill.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fill.fillMode = .backwards
        fill.isRemovedOnCompletion = false
        fillLayer.opacity = 1
        fillLayer.add(fill, forKey: "framerFillIn")
    }

    private static func makeTextPath() -> CGPath {
        let font = scriptFont()
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Mac Notch", attributes: attributes))
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        let glyphPath = CGMutablePath()

        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)

            let runAttributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = runAttributes[kCTFontAttributeName as String] as! CTFont
            for index in 0..<count {
                guard let path = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
                glyphPath.addPath(path, transform: CGAffineTransform(
                    translationX: positions[index].x,
                    y: positions[index].y
                ))
            }
        }

        let bounds = glyphPath.boundingBoxOfPath
        var centerInViewBox = CGAffineTransform(
            a: 1,
            b: 0,
            c: 0,
            d: 1,
            tx: (viewBoxSize.width - bounds.width) / 2 - bounds.minX,
            ty: (viewBoxSize.height - bounds.height) / 2 - bounds.minY
        )
        return glyphPath.copy(using: &centerInViewBox) ?? glyphPath
    }

    private static func scriptFont() -> CTFont {
        let candidates: [(String, String)] = [
            ("AlexBrush-Regular", "Alex Brush"),
            ("Brush Script MT", "Brush Script"),
            ("BrushScriptMT", "Brush Script"),
            ("Apple-Chancery", "Apple Chancery"),
            ("SnellRoundhand-Bold", "Snell Roundhand"),
            ("SignPainter-HouseScript", "SignPainter")
        ]
        for (name, familyFragment) in candidates {
            let font = CTFontCreateWithName(name as CFString, 130, nil)
            let family = CTFontCopyFamilyName(font) as String
            if family.localizedCaseInsensitiveContains(familyFragment) { return font }
        }
        return CTFontCreateWithName("SnellRoundhand-Bold" as CFString, 130, nil)
    }
}

private struct NowPlayingArtworkView: View {
    let artwork: NSImage?
    let progress: CGFloat
    let palette: MediaArtworkPalette

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.38), lineWidth: 2)
                .frame(width: 30, height: 30)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(
                        colors: [palette.primary.color, palette.secondary.color],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .frame(width: 30, height: 30)
                .rotationEffect(.degrees(-90))
            Group {
                if let artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.notch(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.9)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.white.opacity(0.12))
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(Circle())
        }
        // No implicit animation: progress moves once a second, and animating each
        // tick kept SwiftUI rendering frames for a quarter of every second.
        .frame(width: 34, height: 34)
        .accessibilityLabel("Track artwork and playback progress")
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

private extension MediaArtworkColor {
    var color: Color {
        Color(red: red, green: green, blue: blue)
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
