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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.green)
            Text(callActivity.callAppName ?? "Call")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
    }

    private var callDuration: some View {
        Text(callActivity.formattedDuration)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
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
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.white.opacity(0.12))
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(Circle())
        }
        .frame(width: 34, height: 34)
        .animation(.linear(duration: 0.25), value: progress)
        .accessibilityLabel("Track artwork and playback progress")
    }
}

private struct AudioWaveformView: View {
    let isPlaying: Bool
    let palette: MediaArtworkPalette
    private let phases: [Double] = [0, 1.4, 2.8, 4.2]

    var body: some View {
        // 20 fps is visually smooth for four tiny bars; 60 fps kept the CPU/GPU
        // busy the whole time music played, even with the notch collapsed.
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isPlaying)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4) { index in
                    let wave = CGFloat((sin(time * 5.2 + phases[index]) + 1) / 2)
                    Capsule()
                        .fill(LinearGradient(
                            colors: [palette.secondary.color.opacity(0.9), palette.primary.color],
                            startPoint: .bottom, endPoint: .top
                        ))
                        .frame(width: 2.5, height: isPlaying ? 4 + wave * 12 : 4)
                }
            }
            .frame(width: 18, height: 18)
            .shadow(color: palette.primary.color.opacity(0.42), radius: 3)
        }
        .allowsHitTesting(false)
        .accessibilityLabel(isPlaying ? "Audio playing" : "Audio paused")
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
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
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
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.green)
            Text(service.formattedDuration)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.9))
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
                    .font(.system(size: 11))
                    .foregroundStyle(sysService.isCharging ? .green : (pct < 20 ? .red : .white.opacity(0.7)))
                Text("\(pct)%")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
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
                .font(.system(size: 11))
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
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.7))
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
